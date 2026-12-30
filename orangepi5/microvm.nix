# glanty-agent の run_shell を隔離する VM サンドボックス (microvm.nix, QEMU)。
#
# 構成:
#   ホスト coma --ssh--> 127.0.0.1:2222 --(QEMU user net)--> ゲスト agent@:22
#   ゲストの /workspace = ホストの glanty 作業ディレクトリ (virtiofs, rw)
#   ゲストのルート = tmpfs (再起動で初期化。SD カードへの書き込みを避ける)
#
# - glanty-env (GLANTY_ENV) はゲストへ共有する: ホストで stateDir/env にコピーし、
#   virtiofs で /run/host-env に見せる。run_shell は実行前にこれを環境変数へ読み込む。
#   ゲストで動くコマンドは全キーを読めるので、隔離としては弱くなる (意図的な選択)。
# - 外向き通信は QEMU user net (NAT)。ホストの 127.0.0.1 へはゲストから届かない
#   (restrict ではないので LAN には出られる。厳密に塞ぐなら tap+nftables へ)。
# - ssh 鍵はホストで初回生成し、公開鍵だけ virtiofs 経由でゲストが読む。
# - glanty 側は GLANTY_SHELL_WRAPPER=glanty-sandbox-sh で run_shell を転送する。
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  user = "coma";
  workspace = "/home/${user}/.local/share/glanty";
  stateDir = "/var/lib/glanty-sandbox";
  sshPort = 2222;
  haveGlantyEnv = builtins.pathExists ../secrets/orangepi5/glanty.yaml;
  envFile = "/run/host-env/glanty-env";

  # run_shell の実体。引数 1 個 (コマンド文字列) を受け取りゲストで実行する。
  sandboxSh = pkgs.writeShellScriptBin "glanty-sandbox-sh" ''
    exec ${pkgs.openssh}/bin/ssh \
      -i ${stateDir}/id_ed25519 -p ${toString sshPort} \
      -o IdentitiesOnly=yes -o BatchMode=yes \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR -o ConnectTimeout=10 \
      agent@127.0.0.1 \
      "cd /workspace && if [ -r ${envFile} ]; then set -a; . ${envFile}; set +a; fi; exec sh -c $(printf '%q' "$1")"
  '';
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  environment.systemPackages = [ sandboxSh ];

  # 鍵ペアと共有ディレクトリを VM 起動前に用意する。
  systemd.services.glanty-sandbox-prepare = {
    description = "Prepare glanty sandbox VM state (ssh key, workspace)";
    wantedBy = [ "microvm@sandbox.service" ];
    before = [ "microvm@sandbox.service" ];
    path = [
      pkgs.openssh
      pkgs.coreutils
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      install -d -m 0755 ${stateDir}
      install -d -m 0755 ${stateDir}/ssh
      install -d -o ${user} ${workspace}
      if [ ! -e ${stateDir}/id_ed25519 ]; then
        ssh-keygen -q -t ed25519 -N "" -C glanty-sandbox -f ${stateDir}/id_ed25519
      fi
      # 秘密鍵は coma だけ、公開鍵は authorized_keys としてゲストへ見せる。
      chown ${user} ${stateDir}/id_ed25519
      chmod 0600 ${stateDir}/id_ed25519
      install -m 0644 ${stateDir}/id_ed25519.pub ${stateDir}/ssh/authorized_keys
    ''
    + lib.optionalString haveGlantyEnv ''
      # sops の glanty-env (coma 専用 0400) をゲスト共有用にコピーする。
      # ゲストの agent は uid 1000 = coma なので 0400 のまま読める。更新時は sops の
      # restartUnits でこのサービスが再実行され、ssh のたびに読み直されるので VM 再起動は不要。
      install -d -m 0700 -o ${user} ${stateDir}/env
      install -m 0400 -o ${user} ${config.sops.secrets."glanty-env".path} ${stateDir}/env/glanty-env.new
      mv -f ${stateDir}/env/glanty-env.new ${stateDir}/env/glanty-env
    '';
  };

  microvm.vms.sandbox = {
    config = {
      system.stateVersion = "25.05";
      networking.hostName = "glanty-sandbox";

      microvm = {
        hypervisor = "qemu";
        vcpu = 2;
        mem = 1024;

        interfaces = [
          {
            type = "user";
            id = "sandbox0";
            mac = "02:00:00:67:6c:01";
          }
        ];
        forwardPorts = [
          {
            from = "host";
            host.address = "127.0.0.1";
            host.port = sshPort;
            guest.port = 22;
          }
        ];

        shares = [
          {
            proto = "virtiofs";
            tag = "ro-store";
            source = "/nix/store";
            mountPoint = "/nix/.ro-store";
          }
          {
            proto = "virtiofs";
            tag = "workspace";
            source = workspace;
            mountPoint = "/workspace";
          }
          {
            proto = "virtiofs";
            tag = "hostssh";
            source = "${stateDir}/ssh";
            mountPoint = "/run/host-ssh";
          }
        ]
        ++ lib.optionals haveGlantyEnv [
          {
            proto = "virtiofs";
            tag = "hostenv";
            source = "${stateDir}/env";
            mountPoint = "/run/host-env";
          }
        ];
      };

      # microvm.nix が用意する user net は DHCP/DNS を提供する。
      networking.useDHCP = true;
      services.resolved.enable = true;

      services.openssh = {
        enable = true;
        settings = {
          PasswordAuthentication = false;
          PermitRootLogin = "no";
          # 共有ディレクトリの所有者が microvm ユーザーになりゲストから見て不正なため。
          StrictModes = false;
        };
        authorizedKeysFiles = [ "/run/host-ssh/authorized_keys" ];
      };

      users.users.agent = {
        isNormalUser = true;
        # ホストの coma と同じ uid にして /workspace の所有者を揃える。
        uid = 1000;
        shell = pkgs.bashInteractive;
      };
      # sudo は与えない (ゲスト内でも root 相当にさせない)。
      security.sudo.enable = false;

      environment.systemPackages = with pkgs; [
        curl
        git
        jq
        gnugrep
        gnused
        findutils
        coreutils
      ];
    };
  };
}
