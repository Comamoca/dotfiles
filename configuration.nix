# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  inputs,
  config,
  pkgs,
  ...
}:
let
  xremap = import ./xremap.nix { inherit pkgs; };
  username = "coma";
  homeDirectory = config.users.users.${username}.home;

  containers = import ./containers.nix { inherit pkgs; };

  # プロンプト記号のカラーフォント (pkgs/prompt-glyphs に画像を置く)
  promptGlyphs = pkgs.callPackage ./pkgs/prompt-glyphs { };

  # Nerd Fonts のアイコン (BMP の私用領域) を 16 進のコードポイントで書く。
  # ソースに直接書くとエディタ上で見えず、どの記号か判別できないため。
  nf = hex: builtins.fromJSON ''"\u${hex}"'';

  # flake input 経由 (flake.lock で固定)。以前は可動タグ nixos-unstable.tar.gz を
  # 固定 sha256 で fetchTarball しており、上流が進むたびに hash mismatch で
  # 評価全体が壊れていた。更新は `nix flake update nixpkgs-unstable` で行う。
  unstable-pkgs = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  # ACPI EC の _Q01.CHRG が BIOS に無い機種 (Dynabook G83) では、EC イベントの
  # たびに udev の power_supply change が飛ぶ。そのまま再起動すると systemd の
  # start-limit-hit で failed になるので、3 秒後に 1 回だけ再起動するよう
  # transient timer で debounce する。同名 timer が既にあるときの systemd-run の
  # 失敗は「再起動が予約済み」の意味なので無視する。
  powerProfileAutoTrigger = pkgs.writeShellScript "power-profile-auto-trigger" ''
    ${config.systemd.package}/bin/systemd-run --quiet --collect --no-block \
      --unit=power-profile-auto-debounce --on-active=3 \
      ${config.systemd.package}/bin/systemctl --no-block restart power-profile-auto.service \
      >/dev/null 2>&1 || true
  '';
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    # ./disko.nix
    # ShojiWM セッション (niri と並ぶ別セッション。既定は niri のまま)。
    ./shojiwm.nix
  ]

  ++ (with inputs.nixos-hardware.nixosModules; [
    common-pc-ssd
  ]);

  fonts = {
    packages = with pkgs; [
      udev-gothic-nf
      noto-fonts-cjk-serif
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      twemoji-color-font
      # U+100000-U+100001。Alacritty は fontconfig のフォールバックで拾う。
      promptGlyphs
      # nerd-fonts
    ];
    fontDir.enable = true;
    fontconfig = {
      defaultFonts = {
        serif = [
          "Noto Serif CJK JP"
          "Noto Color Emoji"
        ];
        sansSerif = [
          "Noto Sans CJK JP"
          "Noto Color Emoji"
        ];
        monospace = [
          "UDEV Gothic NFLG"
          # "JetBrainsMono Nerd Font"
          "Noto Color Emoji"
        ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  };

  nix = {
    # システムレジストリの nixpkgs は既定で「このシステムをビルドした
    # nixpkgs」(nixpkgs.flake.setFlakeRegistry) に固定される。そのため
    # `nix run nixpkgs#ollama` は再ビルドするまで古い世代のパッケージ
    # (例: 0.34.0) を引き続ける。ここではグローバルレジストリと同じ
    # nixpkgs-unstable の先端を指し、常に最新の nixpkgs を使う。
    registry.nixpkgs.to = {
      type = "github";
      owner = "NixOS";
      repo = "nixpkgs";
      ref = "nixpkgs-unstable";
    };
    distributedBuilds = true;
    buildMachines = [
      {
        # nixbuild.net の新SSH実装 (port 2223)。旧実装 (port 22) は OpenSSH 10.4+ と非互換。
        # ref: https://github.com/nixbuild/feedback/issues/49
        hostName = "eu.nixbuild.net:2223";
        # アクセストークン認証では SSH ユーザは固定で "authtoken"。
        # 実際の認証情報は SSH 公開鍵ではなく、/root/.ssh/nixbuild.conf の
        # SetEnv NIXBUILDNET_TOKEN で渡す (sops テンプレートが生成)。
        # そのため sshKey は指定しない。
        sshUser = "authtoken";
        # root (nix-daemon) has no known_hosts entry for this host, so every
        # dispatch attempt hangs/fails SSH host-key verification. Pinning the
        # key inline (same key already trusted in ~/.ssh/known_hosts) lets
        # nix skip known_hosts entirely.
        # base64 は "[eu.nixbuild.net]:2223 ssh-ed25519 <key>" 形式でエンコードする必要がある。
        # 非標準ポート接続時、SSHはホスト部を "[host]:port" 表記で照合するため、
        # 角括弧+ポートを省いた形式だとホストキー照合が常に失敗する。
        publicHostKey = "W2V1Lm5peGJ1aWxkLm5ldF06MjIyMyBzc2gtZWQyNTUxOSBBQUFBQzNOemFDMWxaREkxTlRFNUFBQUFJUElRQ1pjNTRwb0o4dnFhd2Q4VHJhTnJ5UWVKbnZIMWVMcElEZ2JpcXltTQ==";
        systems = [
          "x86_64-linux"
          "aarch64-linux"
        ];
        maxJobs = 16;
        supportedFeatures = [
          "benchmark"
          "big-parallel"
          "nixos-test"
        ];
      }
    ];
    settings = {
      auto-optimise-store = true;
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "coma"
      ];
      # 素の substituters/trusted-public-keys は NixOS のデフォルト
      # (cache.nixos.org) を上書きしてしまうため、extra- を使って追加する。
      extra-substituters = [
        "https://cache.iog.io"
      ];
      extra-trusted-public-keys = [
        "hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ="
      ];
      # ローカルの並列ビルド枠を絞り、溢れた分を nixbuild.net にオフロードさせる。
      max-jobs = 2;
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 7d";
    };
    optimise = {
      automatic = true;
      dates = [ "03:00" ];
    };
  };

  # nix.buildMachines.*.publicHostKey (/etc/nix/machines field 8) doesn't
  # suppress SSH host-key checking for the legacy "ssh://" protocol used
  # above, so nix-daemon (root) still fails with "Host key verification
  # failed" since root has no known_hosts entry of its own. Registering the
  # key system-wide (/etc/ssh/ssh_known_hosts, referenced via
  # GlobalKnownHostsFile) covers root regardless of protocol.
  programs.ssh.knownHosts."eu.nixbuild.net" = {
    hostNames = [
      "eu.nixbuild.net"
      "[eu.nixbuild.net]:2223"
    ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPIQCZc54poJ8vqawd8TraNryQeJnvH1eLpIDgbiqymM";
  };

  # --- nixbuild.net アクセストークン ---------------------------------------
  #
  # SSH 公開鍵認証ではなくアクセストークンで認可する。鍵は認証(authentication)
  # には通るが認可(authorization)で弾かれていたため、必要な権限を持つトークンを
  # 使う。トークンは SetEnv NIXBUILDNET_TOKEN で渡すのが公式の方式。
  #
  # ビルドを投げるのは nix-daemon = root なので、トークンは root が読める形で
  # 配置する必要がある (ユーザの ~/.ssh/config は root には効かない)。
  #
  # 注意: この設定を /etc/ssh/ssh_config 側の Include で行ってはいけない。
  # OpenSSH は「読めない Include」を致命的エラーとして扱い、root 専用ファイルを
  # グローバル設定から include すると一般ユーザの ssh が全て起動しなくなる。
  # (「存在しない Include」は無視されるので、初回適用前でも安全。)
  # そのため root 自身の /root/.ssh/config からのみ include する。
  sops = {
    # NixOS レベル (root) での復号鍵。.sops.yaml の &main に対応する age 鍵。
    # より堅牢にするなら、このホストの ssh host key を .sops.yaml の recipient に
    # 追加して age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ] に切り替える
    # (raspi/configuration.nix と同じ方式)。その場合 sops updatekeys が必要。
    age.keyFile = "/home/coma/.config/sops/age/keys.txt";

    secrets."nixbuild-token" = {
      sopsFile = ./secrets/nixbuild.yaml;
    };

    # トークンを埋め込んだ root 専用の SSH 設定断片を生成する。
    templates."nixbuild-ssh-config" = {
      path = "/root/.ssh/nixbuild.conf";
      owner = "root";
      mode = "0400";
      # --- リモートビルドが "unexpected end-of-file" で落ちる問題への緩和 ---
      #
      # nixbuild.net から *ビルド成果物を取得する* 途中で SSH 接続が切れる
      # ことがある。ログ上は
      #   could not copy /nix/store/...-elisa-26.08.1: error: unexpected end-of-file
      #   error: Cannot build '...'. Reason: builder failed with exit code 1.
      # となり、パッケージ側の不具合に見えるが、nixbuild.net のログには
      # status 'built' が残っている (= ビルドは成功、持ち帰りに失敗)。
      # 落ちる derivation は毎回変わる。出力の多い巨大パッケージ (KDE の
      # -debug 出力など) が狙われやすい。
      #
      # ここの設定は接続を切れにくくするだけで、根治はしない。実際に詰まった
      # ときの対処は以下 (2026-09-21 に有効を確認):
      #   1. `--keep-going` を付けて丸ごと再実行する。転送できた分は store に
      #      残るので、数回で収束する。
      #   2. 特定の derivation が毎回落ちるなら、それだけローカルで作る:
      #      nix build --builders '' '/nix/store/<hash>-<name>.drv^*'
      # パッケージ定義やバージョンをいじる必要は無い。
      #
      #   ServerAliveInterval / ServerAliveCountMax / TCPKeepAlive
      #     無通信でも 60 秒ごとに probe を送り、10 回連続無応答 (= 10 分)
      #     まで接続を維持する。アイドル切断の方を防ぐ。
      #   NIXBUILDNET_KEEP_BUILDS_RUNNING=true
      #     接続が切れてもリモート側のビルドを止めない。再試行時に走行中/
      #     完了済みのビルドへ合流でき、最初からやり直しにならない。
      #   NIXBUILDNET_REUSE_BUILD_FAILURES=false
      #     nixbuild.net は既定でビルド *失敗* もキャッシュし、同じ derivation
      #     の再要求に過去の失敗を即座に返す。上記の偽の失敗が焼き付くのを防ぐ。
      #     cf. pkgs/opensrc/default.nix の "Bump to force rebuild" 回避策。
      #
      # NIXBUILDNET_* はユーザの ~/.ssh/config には既に入っているが、ビルドを
      # 投げるのは root なので root 側にも必要 (ユーザの設定は root に効かない)。
      content = ''
        Host eu.nixbuild.net
          Port 2223
          User authtoken
          PreferredAuthentications none
          SetEnv NIXBUILDNET_TOKEN=${
            config.sops.placeholder."nixbuild-token"
          } NIXBUILDNET_KEEP_BUILDS_RUNNING=true NIXBUILDNET_REUSE_BUILD_FAILURES=false
          ServerAliveInterval 60
          ServerAliveCountMax 10
          TCPKeepAlive yes
      '';
    };
  };

  # /root/.ssh/config に上記断片の Include を冪等に追加する。
  # 既存の root SSH 設定を壊さないよう、ファイルごと上書きはしない。
  system.activationScripts.nixbuildRootSshInclude = ''
    install -d -m 0700 /root/.ssh
    touch /root/.ssh/config
    chmod 0600 /root/.ssh/config
    if ! grep -qxF 'Include /root/.ssh/nixbuild.conf' /root/.ssh/config; then
      # Include はファイル先頭に置く必要がある。SSH は最初に現れた値を採用するため、
      # 後方に置くと既存の Host * ブロックに先に食われる。
      printf 'Include /root/.ssh/nixbuild.conf\n%s' "$(cat /root/.ssh/config)" \
        > /root/.ssh/config.new
      mv /root/.ssh/config.new /root/.ssh/config
      chmod 0600 /root/.ssh/config
    fi
  '';
  # -------------------------------------------------------------------------

  # Bootloader.
  boot.loader = {
    # systemd-bootを無効化してGRUBに移行
    systemd-boot.enable = false;

    # GRUB設定（UEFI対応）
    grub = {
      enable = true;
      device = "nodev"; # UEFI環境では"nodev"
      efiSupport = true;
      efiInstallAsRemovable = false;
    };

    # EFI変数設定
    efi = {
      canTouchEfiVariables = true;
      efiSysMountPoint = "/boot";
    };
  };
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  # niri外部ディスプレイのホットプラグ安定性のためのi915パラメータ
  # これらはIntel GPUの省電力機能を無効化し、ディスプレイ出力の安定性を優先する。
  # niriのバージョンアップやカーネル更新後に不要になる可能性あり。
  # 検証手順は config/niri/WORKAROUNDS.md を参照。
  boot.kernelParams = [
    "i915.enable_psr=0" # Panel Self Refreshを無効化 - 外部ディスプレイ接続/切断時の表示崩れを防止
    "i915.enable_fbc=0" # Frame Buffer Compressionを無効化 - マルチディスプレイ時のレンダリング安定性向上
    "i915.enable_dc=0" # Display C-statesを無効化 - ディスプレイの電力状態遷移によるブラックアウト防止
    "loglevel=7" # カーネルログ詳細化 - パニック調査のためデフォルト(4)から引き上げ
    "crash_kexec_post_notifiers" # パニック時にnotifier完了後にkexecを実行 - クラッシュダンプ保存を確実にする
  ];
  # カーネルパニック時のクラッシュダンプ保存
  boot.crashDump.enable = true;
  # ZFS 未使用のため明示的に false に設定 (26.11 からのデフォルト変更に備える)
  boot.zfs.forceImportRoot = false;
  # niriがDRMデバイスに早期アクセスできるよう、initrd段階でi915モジュールをロードする。
  # これにより、ディスプレイのホットプラグ検出が安定する。
  boot.initrd.kernelModules = [ "i915" ];

  # 圧縮スワップ。ディスク側 (/dev/nvme0n1p3) の swap は優先度 -2 のまま残し、
  # zram を優先度 5 (既定) で先に使う。RAM 23Gi に対して 50% を zram に割り当てる。
  # 以前は素のディスク swap だけで 19Gi 以上書き込んでいたので、まずここで圧縮して受ける。
  zramSwap = {
    enable = true;
    memoryPercent = 50;
    algorithm = "zstd";
  };

  # NOTE: 2/9 ビルドに失敗した
  # boot.kernelPackages = pkgs.linuxPackages_cachyos;

  # boot.loader.grub.catppuccin.enable = true;
  # boot.loader.grub.catppuccin.flavor = "mocha";

  catppuccin.enable = true;
  catppuccin.autoEnable = true;
  catppuccin.flavor = "mocha";
  catppuccin.accent = "mauve";
  catppuccin.sddm.enable = true;

  # GRUB用Catppuccin Mochaテーマ
  catppuccin.grub.enable = true; # boolean型
  catppuccin.grub.flavor = "mocha"; # "mocha"を指定

  networking.hostName = "comabook"; # Define your hostname.
  # networking.wireless.enable = true; # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  networking.nat = {
    enable = true;
    internalInterfaces = [ "ve-+" ];
    externalInterface = "wlo1";
  };

  # Enable networking
  networking.networkmanager.enable = true;
  # Passpoint (Hotspot 2.0) のため Wi-Fi バックエンドを iwd にする。
  # NetworkManager 自体は Passpoint を扱えないが、iwd は /var/lib/iwd/hotspot/*.conf
  # を読んで Roaming Consortium / NAI Realm で一致する AP に自動接続する
  # (NM の wifi.iwd.autoconnect 既定 = iwd 側に自動接続を任せる)。
  networking.networkmanager.wifi.backend = "iwd";
  networking.wireless.iwd.enable = true;
  # 復帰後の iwd 固着対策は下の powerManagement.resumeCommands を参照。

  # TOKYO FREE Wi-Fi (OpenRoaming) の Passpoint 資格情報。
  # 値は https://provisioning.wi2.ne.jp/account (Android 用 lo_cd=tokyoandroid2) が
  # 返したもので、EAP 設定は同 API の Android 用プロファイル
  # (FQDN eap.wi2.ne.jp / RCOI 5A03BA0000 / EAP-TTLS + MS-CHAP-V2) に合わせている。
  sops.secrets."tokyo-free-wifi-username".sopsFile = ./secrets/tokyo-free-wifi.yaml;
  sops.secrets."tokyo-free-wifi-password".sopsFile = ./secrets/tokyo-free-wifi.yaml;
  sops.templates."iwd-hotspot-tokyo-free".content = ''
    [Hotspot]
    Name=TOKYO FREE Wi-Fi (OpenRoaming)
    RoamingConsortium=5A03BA0000
    NAIRealmNames=tokyo.wi2.cityroam.jp

    [Security]
    EAP-Method=TTLS
    EAP-Identity=anonymous@tokyo.wi2.cityroam.jp
    EAP-TTLS-CACert=/etc/ssl/certs/ca-certificates.crt
    EAP-TTLS-ServerDomainMask=eap.wi2.ne.jp
    EAP-TTLS-Phase2-Method=Tunneled-MSCHAPv2
    EAP-TTLS-Phase2-Identity=${config.sops.placeholder."tokyo-free-wifi-username"}
    EAP-TTLS-Phase2-Password=${config.sops.placeholder."tokyo-free-wifi-password"}
  '';
  # sops-nix のテンプレートは symlink で置かれるが、iwd が hotspot ディレクトリの
  # symlink を拾う保証がないので、実ファイルとしてコピーする。
  system.activationScripts.iwdHotspotTokyoFree = {
    deps = [ "setupSecrets" ];
    text = ''
      install -d -m 0700 /var/lib/iwd/hotspot
      install -m 0600 ${
        config.sops.templates."iwd-hotspot-tokyo-free".path
      } /var/lib/iwd/hotspot/tokyo-free.conf
    '';
  };

  # 電源状態に合わせて power-profiles-daemon のプロファイルを自動で切り替える。
  # AC 接続中は performance、バッテリー駆動中は power-saver。
  # udev の power_supply イベント (抜き差し)、起動時、復帰時に判定し直す。
  # この機種は ACPI EC の _Q01.CHRG が BIOS に無く、EC イベントごとにカーネルが
  # AE_NOT_FOUND を出しつつ power_supply の change を連発する (2027-01-01 の 24h で
  # カーネルエラー 10,211 行、再起動要求 515 回)。udev からの再起動は debounce し、
  # ユニットの start-limit も debounce 後の最大 20 回/分に収まるよう緩める。
  services.power-profiles-daemon.enable = true;
  systemd.services.power-profile-auto = {
    description = "Switch power profile by AC adapter state";
    after = [ "power-profiles-daemon.service" ];
    wants = [ "power-profiles-daemon.service" ];
    wantedBy = [ "multi-user.target" ];
    # 既定の 5 回 / 10 秒だと burst 中に start-limit-hit で failed になり、
    # 復旧しないままイベントだけが増え続ける。
    startLimitIntervalSec = 60;
    startLimitBurst = 30;
    serviceConfig.Type = "oneshot";
    script = ''
      # EC イベントの直後は Mains の online が一瞬 0 と読める (実測: 1 秒後に 1 へ戻る)。
      # 1 秒あけて 2 回読み、一致したときだけその値を使う。
      read_online() {
        local online=0
        for ps in /sys/class/power_supply/*; do
          if [ "$(cat "$ps/type" 2>/dev/null)" = Mains ] \
            && [ "$(cat "$ps/online" 2>/dev/null)" = 1 ]; then
            online=1
          fi
        done
        echo "$online"
      }

      stable=""
      for _ in 1 2 3; do
        first=$(read_online)
        sleep 1
        second=$(read_online)
        if [ "$first" = "$second" ]; then
          stable=$second
          break
        fi
      done

      if [ -z "$stable" ]; then
        echo "AC online is unstable; leaving the power profile unchanged"
        exit 0
      fi

      if [ "$stable" = 1 ]; then profile=performance; else profile=power-saver; fi
      ${config.services.power-profiles-daemon.package}/bin/powerprofilesctl set "$profile"
      echo "AC online=$stable -> $profile"
    '';
  };
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ACTION=="change", RUN+="${powerProfileAutoTrigger}"
  '';

  services.logind.settings.Login.HandlePowerKey = "ignore";

  # systemd sleep configuration for suspend/hibernate
  systemd.sleep.settings.Sleep = {
    SuspendState = "mem";
    HibernateMode = "platform";
  };

  # Power management: Force DRM connector detection after resume
  powerManagement = {
    enable = true;

    resumeCommands = ''
      # Wait for system to stabilize
      ${pkgs.coreutils}/bin/sleep 2

      # Force DRM connector detection for all displays
      for connector in /sys/class/drm/card*/status; do
        if [ -w "$connector" ]; then
          echo detect > "$connector" || true
        fi
      done

      # Log resume event
      ${pkgs.coreutils}/bin/echo "Display resume script executed at $(${pkgs.coreutils}/bin/date)" | ${pkgs.systemd}/bin/systemd-cat -t display-resume

      # hibernate からの復帰直後に iwd の自動接続が走ると、カーネル側で
      # `aborting authentication ... by local choice (Reason: 3=DEAUTH_LEAVING)` が出て
      # 中断され、以後の iwd は Network.Connect を即 `connect-failed, status: 1` で返す
      # (AP へ auth すら送らない) 状態に固着する。nmtui で SSID を選んでも、NM の
      # プロファイル削除や `iwctl known-networks forget` をしても直らず、
      # `systemctl restart iwd NetworkManager` でのみ復旧した (2026-12-04 の障害)。
      # 復帰後に同じ再起動を自動で行う。resumeCommands は sleep-actions.service の
      # ExecStop (sleep.target 停止ジョブの最中) で走るので、ジョブ待ちで詰まらない
      # よう --no-block にする。上の sleep 2 の後なので、復帰直後の中断より後に効く。
      ${pkgs.systemd}/bin/systemctl --no-block restart iwd.service NetworkManager.service
      ${pkgs.coreutils}/bin/echo "Restarted iwd and NetworkManager after resume" | ${pkgs.systemd}/bin/systemd-cat -t wifi-resume

      # 復帰後も Bluetooth を有効にする (bluetooth-power-on.service の定義を参照)。
      ${pkgs.systemd}/bin/systemctl --no-block start bluetooth-power-on.service

      # スリープ中に AC を抜き差しした場合に備えて電源プロファイルを判定し直す。
      ${pkgs.systemd}/bin/systemctl --no-block restart power-profile-auto.service
    '';
  };

  services.gnome = {
    gnome-keyring.enable = true;
  };

  services.ollama = {
    enable = true;
    package = unstable-pkgs.ollama;
    loadModels = [
      "qwen2.5-coder:1.5b"
      "qwen2.5-coder:0.5b"
    ];
  };

  services.xremap = {
    enable = false;
    serviceMode = "user";
    userName = "coma";

    config = xremap.xremap-config;
  };

  # Wacom ペンタブの ExpressKeys をキーに変換するための input-remapper サービス。
  # プリセットは Home Manager の activation スクリプト(setupWacomInputRemapper)が
  # ~/.config/input-remapper-2/ に配置し、autoload する。
  services.input-remapper = {
    enable = true;
  };

  # Removable media (SD card, USB drive) auto-mount without root
  services.udisks2.enable = true;

  # NextDNS
  services.nextdns = {
    enable = true;
    arguments = [
      "-config"
      "10.0.3.0/24=abcdef"
      "-cache-size"
      "10MB"
    ];
  };

  # use NextDNS
  networking.nameservers = [
    "2a07:a8c0::f2:3b72"
    "2a07:a8c1::f2:3b72"
  ];

  # Set your time zone.
  time.timeZone = "Asia/Tokyo";

  # Select internationalisation properties.
  i18n.defaultLocale = "ja_JP.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # i18n.inputMethod = {
  # type = "fcitx5";
  # # waylandFrontend = true;
  # enable = false;
  # fcitx5.addons = with pkgs; [
  #   fcitx5-skk
  #   fcitx5-gtk
  #   ];
  # };

  # Keybase
  services.keybase.enable = true;

  # Enable the X11 windowing system.
  # You can disable this if you're only using the Wayland session.

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "jp";
    variant = "";
  };

  services.xserver = {
    enable = true;
    desktopManager = {
      xterm.enable = false;
    };

    windowManager.i3 = {
      enable = true;
      extraPackages = with pkgs; [
        waybar
        dmenu
        i3status
        i3lock
        xauth
      ];
    };
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Bluetooth
  hardware.bluetooth = {
    enable = true;
    # 起動時にコントローラを powered にする (main.conf の [Policy] AutoEnable)。
    # nixpkgs の既定値も true だが、意図を残すため明示する。
    powerOnBoot = true;
    # 以前ここにあった Policy.SaveOnQuit は bluez 5.87 に存在しないキーで、
    # bluetoothd が `Unknown key SaveOnQuit for group Policy` を出して無視していた。
  };

  # 起動時と hibernate/suspend 復帰時に Bluetooth を必ず有効にする。
  # AutoEnable は bluetoothd がアダプタを見つけた時にしか効かず、
  # rfkill の soft block (systemd-rfkill が前回の状態を復元する) も解除しない。
  # そこで rfkill を解除してから、アダプタが現れるのを待って power on する。
  # 復帰時は下の powerManagement.resumeCommands からこの unit を起動する
  # (復帰直後は Intel BT のファームウェア読み込みに約 2 秒かかるので待機ループで吸収する)。
  systemd.services.bluetooth-power-on = {
    description = "Unblock and power on the Bluetooth adapter";
    wants = [ "bluetooth.service" ];
    after = [ "bluetooth.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.util-linux
      pkgs.bluez
      pkgs.coreutils
      pkgs.gnugrep
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      rfkill unblock bluetooth
      for _ in $(seq 1 30); do
        if bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
          echo "Bluetooth adapter is powered on"
          exit 0
        fi
        bluetoothctl power on >/dev/null 2>&1 || true
        sleep 1
      done
      echo "Bluetooth adapter did not power on within 30s" >&2
      exit 1
    '';
  };

  # 別の BLE 機器への誤接続で HHKB の自動接続が止まったときに解く。
  # 原因と対処の詳細はスクリプト冒頭のコメントを参照。
  # テスト: bin/scripts/bt-le-unstick/test
  systemd.services.bt-le-unstick = {
    description = "Release stuck Bluetooth LE connection attempts";
    after = [ "bluetooth.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.bluez
      pkgs.gawk
      pkgs.gnugrep
    ];
    serviceConfig = {
      ExecStart = "${pkgs.bash}/bin/bash ${./bin/scripts/bt-le-unstick/bt-le-unstick}";
      Restart = "always";
      RestartSec = 5;
    };
  };

  services.blueman.enable = true;

  # Enable sound with pipewire.
  # hardware.pulseaudio.enable = false;
  services.pulseaudio.enable = false;

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    #jack.enable = true;

    # use the example session manager (no others are packaged yet so this is enabled by default,
    # no need to redefine it in your config for now)
    #media-session.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;

  # Enable the KDE Plasma Desktop Environment.
  # services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;

  # services.displayManager.ly.enable = true;

  # SDDM with Catppuccin theme (configured via catppuccin module)
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };

  # Set default session for SDDM
  services.displayManager.defaultSession = "niri";

  services.envfs.enable = true;
  # tailnet から tailscaled 自身の SSH サーバー (Tailscale SSH) で入れるようにする。
  # 認可は tailnet ポリシーの ssh ルールで決まり、鍵の配布は要らない。
  # comabook は authKeyFile を使わないので extraUpFlags (autoconnect 時のみ適用) ではなく、
  # 起動ごとに `tailscale set` を掛ける extraSetFlags を使う。
  services.tailscale = {
    enable = true;
    extraSetFlags = [ "--ssh" ];
  };

  # services.mako.enable = true;
  # services.mako.catppuccin.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.coma = {
    isNormalUser = true;
    description = "Comamoca";
    extraGroups = [
      "networkmanager"
      "wheel"
      "kvm"
      "adbusers"
      "plugdev"
      "input" # input-remapper が /dev/input を読むために必要
      "video" # Fix: Add video group for DRM device access (niri display hotplug)
      "dialout"
    ];
    packages = with pkgs; [
      #  thunderbird
    ];
    shell = pkgs.fish;
  };

  # GnuPG - Managed by home-manager (see home.nix services.gpg-agent)
  # programs.gnupg.agent = {
  #   enable = true;
  #   pinentryPackage = pkgs.pinentry-gnome3;
  # };

  # Install irefox.
  programs.firefox = {
    enable = true;
    languagePacks = [
      "ja"
      "en-US"
    ];
    # 外部サイドロードした拡張 (Browser Agent Bridge XPI) が起動時に
    # 自動無効化されないようにする。about:config からは変更できないよう
    # locked に固定する (preferencesStatus の既定も locked)。
    preferences."extensions.autoDisableScopes" = 0;
    preferencesStatus = "locked";
    # profiles = {
    #   myprofile = {
    #     settings = {
    #       "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
    #     };
    #   };
    # };
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;
  programs = {
    neovim = {
      enable = true;
      defaultEditor = true; # $EDITOR=nvimに設定
      viAlias = true;
      vimAlias = true;
    };
    # 設定は programs.starship.settings ではなく /etc/starship.toml に置く
    # (下の environment.etc を参照)。
    starship.enable = true;
    fish = {
      enable = true;
      # 固定パス化 (environment.etc."starship.toml") より前から動いているプロセス
      # (herdr のサーバーなど) はストアのパスを STARSHIP_CONFIG に持ったままで、
      # set-environment も再読込されない。その値を引き継いだら固定パスに戻す。
      interactiveShellInit = ''
        if string match -q '/nix/store/*' -- "$STARSHIP_CONFIG"
            set -gx STARSHIP_CONFIG /etc/starship.toml
        end
      '';
    };
    # kitty.enable = true;
  };

  virtualisation = {
    docker = {
      enable = true;
      rootless = {
        enable = true;
        setSocketVariable = true;
      };
    };
  };

  # services.flatpak.enable = true;
  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = true;
    # Hyprland/Sway を廃止したため wlr ポータルも不要。niri は gnome ポータルを使う。
    wlr.enable = false;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-gnome
      # xdg-desktop-portal-wlr — Niri では使わない（wlroots ベースではない）
      # xdg-desktop-portal-hyprland — REMOVED: Hyprland 用。Niri には不要。
    ];
    config = {
      niri.default = [
        "gnome"
        "gtk"
      ];
      common.default = "*";
    };
  };

  # Starship の設定。programs.starship.settings はストアのパス (ハッシュ付き) を
  # STARSHIP_CONFIG に入れるため、設定を変えるたびにパスが変わる。herdr の
  # サーバーのように長く動くプロセスは古いパスを環境変数で持ち続け、その下で開く
  # fish はそれを引き継ぐ (NixOS の fish 初期化は既存の STARSHIP_CONFIG を
  # 上書きしない) ので、変更が反映されない。固定パスにして中身だけ差し替える。
  environment.etc."starship.toml".source = (pkgs.formats.toml { }).generate "starship.toml" {
    # format は既定 ($all) のまま。character は入力行の頭 (❯ の位置) に出る。
    # 記号を pkgs/prompt-glyphs の画像にする。絵が右隣のセルへ少しはみ出すので
    # 後ろに空白を 1 つ置く。
    character = {
      success_symbol = "${promptGlyphs.success} ";
      error_symbol = "${promptGlyphs.error} ";
    };
    # 既定の [$✘!+?⇡] は種類が記号 1 文字だけで、件数も色の区別も無い。
    # 種類ごとに Nerd Fonts のアイコン・件数・色を付け、角括弧をやめる。
    # 色は端末のパレット名なので catppuccin のテーマに従う。
    git_status = {
      format = "($ahead_behind$all_status)";
      ahead = "[⇡\${count}](bold cyan) ";
      behind = "[⇣\${count}](bold purple) ";
      diverged = "[⇡\${ahead_count}⇣\${behind_count}](bold red) ";
      conflicted = "[${nf "f071"} \${count}](bold red) "; # nf-fa-warning
      stashed = "[${nf "f01c"} \${count}](blue) "; # nf-fa-inbox
      staged = "[${nf "f067"} \${count}](green) "; # nf-fa-plus
      renamed = "[${nf "f0ec"} \${count}](purple) "; # nf-fa-exchange
      modified = "[${nf "f040"} \${count}](yellow) "; # nf-fa-pencil
      deleted = "[${nf "f014"} \${count}](red) "; # nf-fa-trash_o
      untracked = "[${nf "f128"} \${count}](bright-black) "; # nf-fa-question
    };
  };
  environment.variables.STARSHIP_CONFIG = "/etc/starship.toml";

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    # XDG Desktop Portal
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    # xdg-desktop-portal-wlr — REMOVED: Niri は wlroots ベースではないため競合する。
    #   Niri のスクリーンキャストは GNOME ポータル (org.gnome.Mutter.ScreenCast) を使う。
    xdg-desktop-portal-gnome

    # xwayland-satellite — provides X11 support on pure Wayland compositors (niri).
    # Discord (and other Electron apps) still call X11 functions even when running
    # as Wayland native clients. Without XWayland, they hang on startup.
    xwayland-satellite

    # Discord wrapper:
    #   --disable-gpu: SIGSEGV 回避 (kernel 6.12+ DRM regression)
    #   --ozone-platform=wayland: Wayland ネイティブで起動
    #   --enable-features: PipeWire 経由の画面共有を有効化
    #     NOTE: NIXOS_OZONE_WL=1 だと nixpkgs 側ラッパーが先に
    #     --enable-features=WaylandWindowDecorations を付け、
    #     Chromium の --enable-features は「最後勝ち」のため
    #     両方を 1 つにマージして渡す必要がある。
    #   --enable-wayland-ime=true: 日本語 IME (Wayland) — nixpkgs ラッパーと同値だが明示。
    #   NOTE: home-manager (packages/gui-apps.nix) に生の discord を入れると
    #         ~/.nix-profile が PATH でこのラッパーを遮蔽し、画面共有が壊れる。
    #   NOTE: 2026年3月以降の Discord は Vulkan encode を使うため、
    #         Niri の dma-buf フォーマットと合わない場合がある。
    #         共有できない場合は Vesktop またはブラウザ版 Discord を試す。
    (pkgs.writeShellApplication {
      name = "discord";
      text = ''
        exec ${pkgs.discord}/bin/discord --disable-gpu \
          --enable-features=WebRTCPipeWireCapturer,WaylandWindowDecorations \
          --enable-wayland-ime=true \
          --ozone-platform=wayland "$@"
      '';
    })
    # 上のラッパーは .desktop を持たないため、生 discord の除去後も
    # ランチャーから起動できるようエントリを補う (Exec はラッパーを指す)
    (pkgs.makeDesktopItem {
      name = "discord";
      desktopName = "Discord";
      genericName = "Internet Messenger";
      exec = "discord";
      icon = "discord";
      categories = [
        "Network"
        "InstantMessaging"
      ];
      startupWMClass = "discord";
    })

    # gparted
    lan-mouse

    # showmethekey

    # gnupg
    brightnessctl

    # waybar

    # android-studio

    arduino
    arduino-cli

    kitty
    swaybg
    # swaynotificationcenter: 通知は DMS が担う。入っていると DMS が落ちた瞬間に
    # D-Bus 起動で org.freedesktop.Notifications を奪うので入れない。
    swaylock

    rofi
    # deno
    wlogout
    # wofiif

    # cursor theme
    phinger-cursors

    # Display diagnostics tool for external display issues
    (pkgs.writeShellScriptBin "display-diag" ''
      echo "=== Display Diagnostics ==="
      echo
      echo "--- Connector Status ---"
      for connector in /sys/class/drm/card*/status; do
        name=$(basename $(dirname $connector))-status
        status=$(cat $connector 2>/dev/null || echo "error")
        echo "$name: $status"
      done
      echo
      echo "--- Enabled Displays ---"
      for enabled in /sys/class/drm/card*/enabled; do
        name=$(basename $(dirname $enabled))-enabled
        status=$(cat $enabled 2>/dev/null || echo "error")
        echo "$name: $status"
      done
      echo
      echo "--- Active i915 Parameters ---"
      for param in /sys/module/i915/parameters/*; do
        name=$(basename $param)
        value=$(cat $param 2>/dev/null || echo "error")
        echo "$name: $value"
      done
      echo
      echo "--- Recent suspend/resume logs ---"
      ${pkgs.systemd}/bin/journalctl -b -n 100 | ${pkgs.gnugrep}/bin/grep -i -E "(suspend|resume|drm|i915|thunderbolt)" | ${pkgs.coreutils}/bin/tail -20
    '')
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  # リモートからのログインは Tailscale 経由を想定している。firewall は
  # tailscale0 からの着信を許可する (下の networking.firewall 側で設定)。
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
    # 既定の openFirewall = true だと 22 番が全インターフェースに開き、
    # trustedInterfaces = [ "tailscale0" ] による絞り込みが無効になる。
    # 開けるのは tailscale0 (trustedInterfaces) だけにする。
    openFirewall = false;
  };
  # pixel-9a (Termux) の herdr から `herdr --remote comabook` /
  # `herdr machine add comabook` で comabook の herdr を操作するための鍵。
  # herdr は SSH で入って PATH 上の herdr (~/.nix-profile/bin) を使うだけなので、
  # 必要なのはこの鍵の許可だけ (TCP の listen や firewall の変更は不要)。
  # u0_a588 は orangepi5 にも登録済みの鍵、u0_a610 は ~/.ssh/authorized_keys に
  # 手で入っていた鍵。どちらが現行の Termux 鍵か未確認なので両方許可している。
  users.users.coma.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGHn646g17wEv7rZoSKQCFNGGyLqVJnQ9mlEn7aQuOLj coma@comabook"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHPL4pgOxCwPRIGRDuIt7KeExLZqNdQ3VsbAqgGeaLNV u0_a588@localhost"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID/WvqcjHqtarCdEoozqpcwSG3S/Cl0nSOscGkxlFiMr u0_a610@localhost"
  ];

  # Android Debug Bridge
  # programs.adb.enable = true;

  programs.waybar.enable = false;

  programs.xwayland.enable = pkgs.lib.mkForce false;

  programs.niri = {
    enable = true;
    # niri-flake の main は 2026-08-04 から止まっており、niri-stable が v25.08 に
    # 固定されたまま。v25.08 は設定ファイルの `include` に未対応で、DMS が書き込む
    # `include "dms/*.kdl"` を読めずに niri がデフォルト設定へフォールバックする。
    # nixpkgs の niri (v26.04) を使う。cache.nixos.org のバイナリも利用できる。
    # niri-flake が追随したら (sodiboo/niri-flake#1853 等) この上書きは外してよい。
    package = pkgs.niri;
  };

  programs.nix-ld.dev.enable = true;

  containers = {
    webserver = {
      autoStart = true;
      privateNetwork = true;
      hostAddress = "192.168.100.1";
      localAddress = "192.168.100.2";

      forwardPorts = [
        {
          hostPort = 10001;
          containerPort = 80;
        }
      ];

      hostAddress6 = "fc00::1";
      localAddress6 = "fc00::2";
      config =
        {
          config,
          pkgs,
          lib,
          ...
        }:
        {
          services.httpd = {
            enable = true;
            adminAddr = "admin@example.org";
          };

          networking = {
            firewall.allowedTCPPorts = [
              22
              80
            ];
            useHostResolvConf = lib.mkForce false;
          };
          services.resolved.enable = true;
          system.stateVersion = "24.11";
        };
    };

    ai-agent = {
      autoStart = true;
      privateNetwork = true;
      hostAddress = "192.168.100.1";
      localAddress = "192.168.100.3";

      forwardPorts = [
        {
          hostPort = 10002;
          containerPort = 80;
        }
      ];

      hostAddress6 = "fc00::3";
      localAddress6 = "fc00::4";
      config =
        {
          config,
          pkgs,
          lib,
          ...
        }:
        {
          networking = {
            firewall.allowedTCPPorts = [
              22
              80
            ];
            useHostResolvConf = lib.mkForce false;
          };

          users.users.coma = {
            isNormalUser = true;
            home = "/home/coma";
            extraGroups = [ "wheel" ];
          };

          environment.systemPackages = with pkgs; [
            git
          ];

          services.resolved.enable = true;
          system.stateVersion = "24.11";
        };
    };
  };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;
  # SSH は Tailscale 経由のみ許可する。tailscale0 からの着信だけを開けるので、
  # 同一 LAN や公衆網から 22 番を晒さずに済む。
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.05"; # Did you read the comment?
}
