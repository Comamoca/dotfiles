# comabook 用の glanty 実行環境。orangepi5/{configuration,microvm}.nix と同じ構成を移したもの。
#
#   - run_shell を隔離する microvm サンドボックス (glanty-sandbox-sh)
#   - glanty-env (sops) : secrets/orangepi5/glanty.yaml の GLANTY_ENV キー
#   - glanty-watch      : コネクタを 5 分ごとに読む watcher
#   (glanty-telegram は常駐ボットなので orangepi5 だけで動かす)
#
# orangepi5 との違い:
#   - バイナリは deploy-rs の user profile ではなく、glanty flake (inputs.glanty) を直接参照する。
#   - 復号鍵は NixOS 側の sops.age.keyFile (.sops.yaml の &main) で足りる。
#     secrets/.*\.yaml の既存ルールが main 鍵で暗号化するので .sops.yaml の変更は要らない。
#   - tweets (angelic-angel) は orangepi5 にしか無いので、コネクタの source から外してある。
#
# secrets/orangepi5/glanty.yaml (orangepi5 と共有。main 鍵でも復号できる) がある間だけ有効になる。
# 編集: `sops secrets/orangepi5/glanty.yaml` の GLANTY_ENV (dotenv 形式)。
# 注意: env は orangepi5 と共有で Telegram トークンも同じ。watcher は結果の送信にだけ使うので
# 衝突しないが、glanty-telegram (long polling) を comabook でも動かすと衝突する。
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  user = "coma";
  home = config.users.users.${user}.home;
  workspace = "${home}/.local/share/glanty";
  stateDir = "/var/lib/glanty-sandbox";
  sshPort = 2222;
  envFile = "/run/host-env/glanty-env";

  glanty = inputs.glanty.packages.${pkgs.stdenv.hostPlatform.system}.default;
  haveGlantyEnv = builtins.pathExists ../secrets/orangepi5/glanty.yaml;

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

  # 秘密は書かず、環境変数名 (*_env) だけを持つので store に置いてよい。値は glanty-env から渡る。
  glantyConnectors = pkgs.writeText "glanty-connectors.json" (
    builtins.toJSON {
      gws = true;
      spotify = {
        client_id_env = "SPOTIFY_CLIENT_ID";
        client_secret_env = "SPOTIFY_CLIENT_SECRET";
        refresh_token_env = "SPOTIFY_REFRESH_TOKEN";
        control.max_volume = 60;
      };
      sources = [ { type = "spotify"; } ];
    }
  );

  # glanty-watch が起きた回のプロンプトに足す常設指示 (GLANTY_WATCH_BRIEF)。
  # orangepi5/configuration.nix の glantyWatchBrief と同じ内容。
  glantyWatchBrief = pkgs.writeText "glanty-watch-brief.md" ''
    作業の決め方:
    - 新着のうち、実際に手を動かす価値があるものだけをタスクにする。雑談・感想・相槌・「〜きた」「〜だなぁ」「草」は作業にしない。迷ったら作らない。作業を作るための作業をしない。
    - タスクは watch_task_add で作る (1回につき最大1件、同じネタから2件目は作らない)。kind は research / reply / remind / check / note / build。title は動詞で書く。from には元の観測の id を入れる。
    - 作ったらその場で作業する。道具で自分で確かめる (URL を引く、ファイルを見る、計算する)。推測で書かない。
    - 終わったら watch_task_done に、やったことと分かったこと (作った物のパス) を書く。終わらなければ watch_task_progress に「着手。次は〜」を残して次の回に続ける。続きの回では、プロンプトに出る未完了タスクの先頭から進める。

    リサーチと POC:
    - 調べ物は curl で一次情報を取る。記事の要約だけで済ませず、ソースや実ファイルを見る。
    - 手を動かして確かめられるものは POC にする。成果物は /workspace/poc/<名前>/ に置き、走らせ方を /workspace/notes/ に1枚書く。
    - 走らせた結果は必ず自分で読む。rc だけで判断せず、ログの本文を見る。
    - /workspace/temporary/ と /tmp は他の実行と共有で、途中で消されることがある。作業場は poc/<名前>/room のように自分の名前で作り、1回の実行の中で組み立てから検算まで終わらせる。

    禁止: 返信の送信、投稿、削除、外部サービスへの書き込み。下書きまでで止める。

    報告: 作業をした回だけ、何をしたか1〜3行で書く。しなかった回は NOTHING とだけ返す。
  '';
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  environment.systemPackages = [
    sandboxSh
    glanty
  ];

  sops.secrets."glanty-env" = lib.mkIf haveGlantyEnv {
    sopsFile = ../secrets/orangepi5/glanty.yaml;
    key = "GLANTY_ENV";
    owner = user;
    mode = "0400";
    # env が更新されたら Telegram ボットを再起動し、サンドボックスへの共有コピーも作り直す。
    restartUnits = [
      
      "glanty-sandbox-prepare.service"
    ];
  };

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
      # ゲストの agent は uid 1000 = coma なので 0400 のまま読める。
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

  # コネクタを 5 分ごとに読み、結果を $GLANTY_HISTORY_DIR/watch/snapshot.json に書く。
  # 新着があるか、未完了タスクがある回だけモデルが起こされる (結果は Telegram に送る)。
  systemd.services.glanty-watch = lib.mkIf haveGlantyEnv {
    description = "glanty watcher (connectors snapshot)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = user;
      EnvironmentFile = config.sops.secrets."glanty-env".path;
      ExecStart = "${glanty}/bin/glanty-agent";
      WorkingDirectory = workspace;
      # POC をその場で走らせる回があるので 30 分まで待つ。oneshot なので重ならない。
      TimeoutStartSec = "30min";
      Environment = [
        "GLANTY_TASK=watch"
        "GLANTY_WATCH=1"
        "GLANTY_NOTIFY=result"
        "GLANTY_WATCH_BRIEF=${glantyWatchBrief}"
        "GLANTY_CONNECTORS_CONFIG=${glantyConnectors}"
        "GLANTY_SHELL_WRAPPER=/run/current-system/sw/bin/glanty-sandbox-sh"
        "GLANTY_SCHEDULE_ENV_FILE=${config.sops.secrets."glanty-env".path}"
        # token_command や gws を sh -c で探せるように。
        "PATH=/run/current-system/sw/bin"
      ];
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };

  systemd.timers.glanty-watch = lib.mkIf haveGlantyEnv {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/5";
      Persistent = false;
      Unit = "glanty-watch.service";
    };
  };
}
