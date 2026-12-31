{
  config,
  pkgs,
  lib,
  modulesPath,
  inputs,
  ...
}:

let
  llm-agents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  hostname = "orangepi5";

  # ルートパーティションの UUID。イメージを焼き直しても
  # /dev/disk/by-label/NIXOS_SD で引けるよう、label と併記しておく。
  # 固定値にしておくと deploy-rs で更新するときも fileSystems が揺れない。
  rootFsUUID = "b6f0e1d3-4a94-4b34-9b6a-2a5c6f7d8e01";

  # 有線 LAN の固定 IP プロファイル。Aterm WX5400HP 配下で DHCP が取れない
  # 問題を避けるため、DHCP に依存せず 192.168.10.250/24 を直接使う。
  #
  # mainline DTS では有線 IF が eth0 / eth1 のどちらにもなり得るので、
  # 同じ内容を両方の interface-name に用意する。実在する側だけが
  # NetworkManager に自動接続される。IP は Aterm の LAN
  # (192.168.10.0/24) の DHCP 配布範囲外を想定している。重複が疑われる
  # 場合は address1 を変えること。
  mkWiredProfile = iface: uuid: {
    connection = {
      id = "orangepi5-lan-${iface}";
      inherit uuid;
      type = "ethernet";
      interface-name = iface;
      autoconnect = true;
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "manual";
      address1 = "192.168.10.250/24";
      gateway = "192.168.10.1";
      dns = "192.168.10.1;";
      ignore-auto-dns = true;
    };
    ipv6.method = "auto";
  };

  # Tailscale の auth key はユーザーが管理画面で発行する必要がある。
  # secrets/orangepi5/tailscale.yaml がまだ無い間は自動ログインを有効化せず、
  # ファイルを置いて deploy したときだけ authKeyFile を設定する。
  haveTailscaleAuthKey = builtins.pathExists ../secrets/orangepi5/tailscale.yaml;

  # glanty-agent の環境変数 (OPENAI_API_KEY など) を dotenv 形式で 1 つの secret に入れる。
  # secrets/orangepi5/glanty.yaml がまだ無い間は何も配らない。
  haveGlantyEnv = builtins.pathExists ../secrets/orangepi5/glanty.yaml;

  # glanty_connectors の設定。秘密は書かず、環境変数名 (*_env) だけを持つので store に置いてよい。
  # 値は glanty-env (sops) から渡る。GLANTY_CONNECTORS_CONFIG で glanty-telegram と
  # glanty-watch の両方に渡し、同じ設定を見る。
  # "gws": true は Google の読み取りツール (calendar_events, tasks_list) を出す。認証は gws 側。
  # control は Spotify の再生操作ツールを出す (音量の上限つき)。外すと読み取りだけになる。
  glantyConnectors = pkgs.writeText "glanty-connectors.json" (builtins.toJSON {
    gws = true;
    spotify = {
      client_id_env = "SPOTIFY_CLIENT_ID";
      client_secret_env = "SPOTIFY_CLIENT_SECRET";
      refresh_token_env = "SPOTIFY_REFRESH_TOKEN";
      control.max_volume = 60;
    };
    sources = [
        { type = "spotify"; }
        {
          type = "remo";
          token_env = "REMO_TOKEN";
          hot_above = 28;
          cold_below = 20;
        }
        {
          type = "tweets";
          path = "/var/lib/angelic-angel/tweets.jsonl";
          handles = [ "Comamoca_" ];
        }
      ];
  });

  # glanty-watch が起きた回 (新着あり、または未完了タスクの続き) のプロンプトに足す常設指示。
  # GLANTY_WATCH_BRIEF で渡す。以前は workspace に手で置いた watch-triage
  # (ユーザータイマー + tools/watch の tick/task/run-guard) が同じ役をしていたが、
  # 新着が無い回もモデルを起こしていた。いまは新着の判定・既読・タスク台帳
  # (watch/tasks.json, watch_task_* ツール) を glanty 本体が持つので、ここには
  # 作業の進め方と禁止事項だけを書く。
  glantyWatchBrief = pkgs.writeText "glanty-watch-brief.md" ''
    作業の決め方:
    - 新着のうち、実際に手を動かす価値があるものだけをタスクにする。雑談・感想・相槌・「〜きた」「〜だなぁ」「草」は作業にしない。迷ったら作らない。作業を作るための作業をしない。
    - タスクは watch_task_add で作る (1回につき最大1件、同じネタから2件目は作らない)。kind は research / reply / remind / check / note / build。title は動詞で書く。from には元の観測の id を入れる。
    - 作ったらその場で作業する。道具で自分で確かめる (URL を引く、ファイルを見る、計算する)。推測で書かない。
    - 終わったら watch_task_done に、やったことと分かったこと (作った物のパス) を書く。終わらなければ watch_task_progress に「着手。次は〜」を残して次の回に続ける。続きの回では、プロンプトに出る未完了タスクの先頭から進める。
    - tools/watch の tick / task / run-guard は旧方式なので使わない (新着の判定とタスク台帳は watcher 本体が持っている)。

    リサーチと POC:
    - 調べ物は curl で一次情報を取る。記事の要約だけで済ませず、ソースや実ファイルを見る。
    - 手を動かして確かめられるものは POC にする。成果物は /workspace/poc/<名前>/ に置き、走らせ方を /workspace/notes/ に1枚書く。
    - POC は必ず隔離した部屋で走らせる: cd /workspace && ./tools/watch/sandbox --mem 384 --cpu 240 --in 入力 --out 出力 -- コマンド
      - 中はホストの / が見えず、ネットも切れている。/nix/store は read-only で差し込まれる。/work が唯一の書き込み先。
      - この環境のメモリは実測 937MB。--mem は 256〜480 に抑え、重い処理を同時に2つ走らせない。
    - 走らせた結果は必ず自分で読む。rc だけで判断せず、ログの本文を見る。
    - /workspace/temporary/ と /tmp は他の実行と共有で、途中で消されることがある。作業場は poc/<名前>/room のように自分の名前で作り、1回の実行の中で組み立てから検算まで終わらせる。

    禁止: 返信の送信、投稿、削除、外部サービスへの書き込み。下書きまでで止める。

    報告: 作業をした回だけ、何をしたか1〜3行で書く。しなかった回は NOTHING とだけ返す。報告の文は口調ゲート printf '%s' "文" > /tmp/g.txt && /workspace/tools/jev/gate-flow /tmp/g.txt に通してから出す。口調は篠澤広 (落ち着いた中性的な語尾)。事務的な「です・ます」調にしない。
  '';
in
{
  nixpkgs.hostPlatform = "aarch64-linux";
  nixpkgs.config.allowUnfree = true;

  imports = [
    "${modulesPath}/profiles/minimal.nix"
    # GPT + raw U-Boot の SD イメージ (system.build.sdImage を提供)。
    # nixpkgs の sd-image.nix は MBR 固定で RK3588 の u-boot.itb が入らないため
    # 使わない。詳細は orangepi5/image.nix。
    ./image.nix
    # CLIProxyAPI (port 10443, OpenCode Go plugin 付き)。
    ./cliproxyapi.nix
    # Ollama サーバー (coma の user service, 127.0.0.1:11434)。pi の ollama provider が使う。
    ./ollama.nix
    # glanty 用 VM サンドボックス (microvm.nix)。
    ./microvm.nix
    # Playwright MCP + headless Chromium (AI agent 向けブラウザ, port 8931)。
    ./browser.nix
    # X の Web Push 通知で @Comamoca_ を監視 (angelic-angel + tweet-sink)。
    ./angelic-angel.nix
    # OwnTracks の位置情報受信 (mosquitto 1883 は tailscale0 のみ、Web UI は tailscale serve の HTTPS)。
    ./owntracks.nix
    # メトリクスとログを comabook (VictoriaMetrics / VictoriaLogs) へ出す。
    ./observability.nix
    # Hister (閲覧履歴検索)。127.0.0.1:4433 を tailscale serve の HTTPS で tailnet に出す。
    ./hister.nix
    # エージェントの成果物 (HTML 等) の静的配信。127.0.0.1:8090 を
    # cloudflared-tunnel 経由で artifacts.comamoca.dev (Cloudflare Access 付き) に出す。
    ./artifacts.nix
    # glanty の notes (md/org → HTML) と送られた HTML を artifacts.comamoca.dev/glanty/ に出す。
    ./notes.nix
    # herdr のヘッドレスサーバー (coma の user service)。SSH 越しに attach する。
    ./herdr.nix
    # Nostr リレー tasuki。127.0.0.1:7777 を cloudflared-tunnel 経由で
    # relay.comamoca.dev (Access なし) に出す。
    ./tasuki.nix
  ];

  # RK3588S は mainline Linux で動く。ベンダーカーネル (6.1) ではなく
  # 最新の mainline を使う。Orange Pi 5 の DTB は
  # rk3588s-orangepi-5.dtb として mainline に含まれる。
  boot.kernelPackages = pkgs.linuxPackages_latest;

  boot = {
    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "usbhid"
        "usb_storage"
        "sdhci_of_dwcmshc"
        "sd_mod"
        "mmc_block"
        "nvme"
        # M.2 (pcie2x1l2) の PHY。PCIe コントローラ (pcie-dw-rockchip)・
        # regulator-fixed・gpio/pinctrl-rockchip は組み込みだが、これだけは
        # モジュールなので、initrd で NVMe を見るには明示的に入れる必要がある。
        "phy_rockchip_naneng_combphy"
      ];
      kernelModules = [ ];
    };
    loader.grub.enable = false;

    # U-Boot が読む extlinux.conf を /boot に置く。sdImage 側も同じ populateCmd で
    # イメージ内の /boot/extlinux を作るので、nixos-rebuild 後の再起動でも
    # ブートローダの設定が一致する。
    loader.generic-extlinux-compatible = {
      enable = true;
      configurationLimit = 5;
    };

    # コンソールを両方有効にする。HDMI が出ないときはシリアルで原因を
    # 読めるようにしておく (Orange Pi 5 の UART は 1500000 baud)。
    kernelParams = [
      "console=tty1"
      "console=ttyS2,1500000"
      "earlycon=uart8250,mmio32,0xfeb50000"
      # M.2 NVMe (Samsung PM991a) の省電力を切る。2026-11-19 に mkfs 中の
      # 連続書き込みで I/O timeout → controller reset 失敗 (CSTS=0x1,
      # "not ready 65535ms after FLR; giving up") → デバイス dead になった。
      # その時点で APST 有効・ASPM L1 有効だったので、両方を外して切り分ける。
      "nvme_core.default_ps_max_latency_us=0"
      "pcie_aspm=off"
    ];
  };

  # M.2 (PCIe 2.0 x1, pcie2x1l2) の 3.3V 電源スイッチのピンを直す。
  # mainline の rk3588s-orangepi-5.dts は vcc3v3_pcie20 の enable を
  # GPIO0_C5 (評価ボードの配線) にしているが、実機の M.2 電源スイッチは
  # GPIO2_A1 につながっている。そのままだと SSD に電源が入らず、
  # `rockchip-dw-pcie a41000000.pcie: Device found, but not active` で
  # リンクが上がらない (lspci に NVMe が出ない)。
  # 2026-11-18 実測: GPIO2_A1 を手で High にした直後に DLActive+ (5GT/s x1)
  # になり、Samsung PM991a が nvme0 として列挙された。
  # 参考: https://forum.armbian.com/topic/61753-orangepi-5-nvme-pcie-voltage-regulator-gpio-bug/
  # 書式は <&gpio2 RK_PA1 GPIO_ACTIVE_HIGH> と同じ (RK_PA1 = 1, ACTIVE_HIGH = 0)。
  hardware.deviceTree.overlays = [
    {
      name = "orangepi5-m2-power-gpio";
      dtsText = ''
        /dts-v1/;
        /plugin/;

        / {
          compatible = "xunlong,orangepi-5";
        };

        &vcc3v3_pcie20 {
          gpios = <&gpio2 1 0>;
        };
      '';
    }
  ];

  # M.2 NVMe (Samsung PM991a 256GB) をデータ用に使う。
  # nofail なので SSD が無い・認識しない場合も起動は止まらない。
  # パーティション: nvme0n1p1 = NVME_NIX (100G, /nix 移行用), nvme0n1p2 = NVME_DATA。
  #
  # neededForBoot は /nix を NVMe に移す前の検証用に入れたもの。initrd で
  # NVMe がマウントできることを nofail 付きで確かめた (2026-11-20: 起動 4.67s、
  # switch-root 前に Mounted /sysroot/data)。
  fileSystems."/data" = {
    device = "/dev/disk/by-label/NVME_DATA";
    neededForBoot = true;
    fsType = "ext4";
    options = [
      "noatime"
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };

  # Nix ストアを NVMe (NVME_NIX, 100G) に置く。U-Boot・/boot・ルートは SD のまま。
  # /nix は stage 2 の init 自体が置かれているので nofail にはできない。NVMe が
  # 見えないと initrd の緊急シェルで止まる。その場合は U-Boot の extlinux メニュー
  # (HDMI かシリアル) でこの変更より前の世代を選ぶ。SD 側の元の /nix は消して
  # いないので、古い世代はこのマウントなしでそのまま起動する。
  # 移行手順: 稼働中に rsync -aHAX で /nix を写し、`deploy --boot` の後で
  # nix-daemon を止めて最終同期、再起動。
  fileSystems."/nix" = {
    device = "/dev/disk/by-label/NVME_NIX";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "noatime" ];
  };

  orangepi5.image = {
    enable = true;
    rootVolumeLabel = "NIXOS_SD";
    rootPartitionUUID = rootFsUUID;
  };

  fileSystems."/" = {
    device = "/dev/disk/by-label/NIXOS_SD";
    fsType = "ext4";
    options = [ "noatime" ];
  };

  networking = {
    usePredictableInterfaceNames = false;
    hostName = hostname;
    networkmanager.enable = true;
    # 有線 (stmmac) は NetworkManager に任せる。Wi-Fi (AP6275P, PCIe接続) は
    # モジュールとファームウェアが必要なので、model によっては動かない。
    # まずは有線で到達できる前提にしておく。
    #
    # 固定 IP は NetworkManager の宣言的プロファイルで設定する。dhcpcd や
    # systemd-networkd を追加すると管理方式が競合するため、既存の
    # NetworkManager から切り替えない。
    networkmanager.ensureProfiles.profiles = {
      orangepi5-lan-eth0 = mkWiredProfile "eth0" "b6f0e1d3-4a94-4b34-9b6a-2a5c6f7d8e02";
      orangepi5-lan-eth1 = mkWiredProfile "eth1" "b6f0e1d3-4a94-4b34-9b6a-2a5c6f7d8e03";
    };
  };

  environment.systemPackages = with pkgs; [
    vim
    # flake の入力に git+https (gleam2nix, hinoto など) があるので、ホストに git が
    # 無いと nixos-rebuild の評価中に取得できず失敗する。
    git
    networkmanager
    gh
    llm-agents.opencode
    llm-agents.jcode
    llm-agents.fx
    btop
    pciutils
    usbutils
    i2c-tools
    nvme-cli
    gws
    python315
  ];

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  services.tailscale = {
    enable = true;
    extraUpFlags = [ "--ssh" ];
  };
  services.tailscale.authKeyFile =
    lib.mkIf haveTailscaleAuthKey
      config.sops.secrets."orangepi5-tailscale-auth-key".path;
  # 未ログイン (NeedsLogin) のときだけ tailscaled-autoconnect が
  # この auth key で `tailscale up` する。ログイン済みなら何もしない。
  # 鍵は secrets/orangepi5/tailscale.yaml (sops) の TAILSCALE_AUTH_KEY。

  # orangepi5.comamoca.dev 用の Cloudflare Tunnel (tunnel id
  # 35d0c747-ab88-4fd4-8377-dedb92710faf)。ingress (Public Hostname →
  # ssh://127.0.0.1:22) は Cloudflare 側 (config-src cloudflare) で管理するので、
  # このホストにはトークンだけ渡す。`--token-file` で読むためトークンが ps に
  # 露出しない。
  #
  # トンネルがまだ Cloudflare 側で接続されていないときは cloudflared が
  # Restart を繰り返す (home.nix の cloudflared-* と同じ挙動)。
  #
  # トークンは sops で復号する。復号鍵はこのマシンの SSH ホスト鍵
  # (/etc/ssh/ssh_host_ed25519_key) を ssh-to-age で age に変換したもの
  # (.sops.yaml の &orangepi5)。raspi/configuration.nix と同じ方式。
  sops = {
    defaultSopsFile = ../secrets/orangepi5/cloudflared.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    secrets."orangepi5-cloudflared-token" = { };
  };
  sops.secrets."orangepi5-tailscale-auth-key" = lib.mkIf haveTailscaleAuthKey {
    sopsFile = ../secrets/orangepi5/tailscale.yaml;
    key = "TAILSCALE_AUTH_KEY";
  };

  # glanty-agent 用の env ファイル。実機の SSH ホスト鍵で復号され、/run/secrets/glanty-env
  # に coma だけが読める形で置かれる。Nix store には平文が現れない。
  # 使い方: set -a; . /run/secrets/glanty-env; set +a; glanty-agent
  # 中身は secrets/orangepi5/glanty.yaml の GLANTY_ENV キー (dotenv の複数行文字列)。
  #
  # glanty_connectors (watcher) の認証情報。名前は .glanty/connectors.json の *_env が指す。
  # `sops secrets/orangepi5/glanty.yaml` で GLANTY_ENV に次を足す (値は未設定のプレースホルダ):
  #   GITHUB_TOKEN=            # gh auth token の値 (notifications か repo スコープのクラシックトークン)
  #   REMO_TOKEN=              # home.nature.global で発行した Nature Remo の個人トークン
  #   GOOGLE_CLIENT_ID=        # Google Cloud の OAuth クライアント (Calendar / Tasks の readonly)
  #   GOOGLE_CLIENT_SECRET=
  #   GOOGLE_REFRESH_TOKEN=    # 一度だけ同意して取得
  #   SPOTIFY_CLIENT_ID=       # scope: user-read-recently-played
  #   SPOTIFY_CLIENT_SECRET=
  #   SPOTIFY_REFRESH_TOKEN=
  # Nitter は秘密なし (connectors.json にインスタンス URL)。Money Forward は CSV か MCP の Cookie
  # (MONEY_FORWARD_COOKIE) で、どちらも別経路。
  # 起動: GLANTY_TASK=watch GLANTY_WATCH=1 (GLANTY_SCHEDULE_ENV_FILE 経由でこの env を継承する)。
  sops.secrets."glanty-env" = lib.mkIf haveGlantyEnv {
    sopsFile = ../secrets/orangepi5/glanty.yaml;
    key = "GLANTY_ENV";
    owner = "coma";
    mode = "0400";
    # env が更新されたら Telegram ボットを再起動して取り込む
    restartUnits = [ "glanty-telegram.service" "glanty-sandbox-prepare.service" ];
  };

  # glanty の providers.json が Ollama Cloud を直接叩くためのキー。
  # OmniRoute (orangepi5) は 2026-11-20 に停止・2027-01-01 に構成ごと廃止したが、
  # キー自体は glanty の予備プロバイダーが使い続けるため sops の
  # omniroute.yaml から配る (ファイル名は廃止前のまま)。
  sops.secrets."OLLAMA_CLOUD_API_KEY" = {
    sopsFile = ../secrets/orangepi5/omniroute.yaml;
    owner = "coma";
  };

  # glanty-agent が使う LLM プロバイダー。上から順に試し、2 番目以降は予備
  # (前のプロバイダーが接続不能・429・5xx のときだけ使う)。秘密は書かず、キーの
  # 置き場所 (環境変数名かファイル) だけを持つので /etc に置いてよい。
  # 固定パスにしているのは、glanty-telegram が登録する定期タスクのユニットに
  # GLANTY_PROVIDERS_CONFIG がそのまま書き込まれるため (store パスだと古いまま残る)。
  # 先頭のモデルは OPENAI_MODEL があればそれで置き換わる (Telegram は kimi を使う)。
  environment.etc."glanty/providers.json".text = builtins.toJSON {
    providers = [
      {
        name = "opencode-go";
        base_url = "https://opencode.ai/zen/go/v1";
        model = "deepseek-v4.1-flash";
        api_key_env = "OPENAI_API_KEY";
      }
      {
        # Ollama Cloud を直接叩く。キーは sops secret OLLAMA_CLOUD_API_KEY (coma 0400)。
        name = "ollama-cloud";
        base_url = "https://ollama.com/v1";
        model = "deepseek-v4.1-flash";
        api_key_file = config.sops.secrets."OLLAMA_CLOUD_API_KEY".path;
      }
    ];
  };

  # glanty-telegram が登録した定期タスク (~/.config/systemd/user/glanty-sched-*.service)
  # にもプロバイダー一覧を渡す。登録時の環境に GLANTY_PROVIDERS_CONFIG があればユニットに
  # 書き込まれるが、それより前に登録したユニットには無く、予備を使えないまま落ちる
  # (2026-11-26 に OpenCode の 429 で owntracks-watch などが連続失敗した)。
  # systemd の接頭辞ドロップイン (glanty-sched-.service.d) なら、登録し直さなくても
  # 全タスクに効く。
  systemd.user.units."glanty-sched-.service.d/providers.conf".text = ''
    [Service]
    Environment=GLANTY_PROVIDERS_CONFIG=/etc/glanty/providers.json
  '';

  # glanty-agent の Telegram ボット。バイナリは glanty の flake が deploy-rs の user profile
  # (`deploy .#orangepi5` を glanty 側で実行) として coma の下に配るので、ここでは参照するだけ。
  # glanty を更新した後は `sudo systemctl restart glanty-telegram` で取り込む。
  # secret が無いか、profile がまだ配られていない間は起動をスキップする。
  systemd.services.glanty-telegram = lib.mkIf haveGlantyEnv (
    let
      home = config.users.users.coma.home;
      glantyProfile = "${home}/.local/state/nix/profiles/glanty";
    in
    {
      description = "glanty-agent Telegram frontend";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "microvm@sandbox.service" ];
      wants = [ "network-online.target" "microvm@sandbox.service" ];
      unitConfig.ConditionPathExists = "${glantyProfile}/bin/glanty-telegram";
      serviceConfig = {
        Type = "simple";
        User = "coma";
        # systemd (root) が読むので、secret の 0400 coma でも問題ない。
        EnvironmentFile = config.sops.secrets."glanty-env".path;
        ExecStart = "${glantyProfile}/bin/glanty-telegram";
        # 会話履歴 (GLANTY_HISTORY_DIR) と同じ場所。ツールの相対パスはここが基準になる。
        WorkingDirectory = "${home}/.local/share/glanty";
        Environment = [
          # run_shell は microvm サンドボックス (orangepi5/microvm.nix) の中で実行する。
          "GLANTY_SHELL_WRAPPER=/run/current-system/sw/bin/glanty-sandbox-sh"
          # schedule_task で登録するタイマーが起動する実行ファイル。
          "GLANTY_AGENT_BIN=${glantyProfile}/bin/glanty-agent"
          # 登録した実行が読む env ファイル (API キー、Telegram トークン)。
          "GLANTY_SCHEDULE_ENV_FILE=${config.sops.secrets."glanty-env".path}"
          # current_info などコネクタのツールを出す。スナップショットは watch が書く。
          "GLANTY_CONNECTORS_CONFIG=${glantyConnectors}"
          # LLM プロバイダーと予備。登録する定期タスクにも引き継がれる。
          "GLANTY_PROVIDERS_CONFIG=/etc/glanty/providers.json"
          # Telegram だけ先頭プロバイダーのモデルを kimi に差し替える。
          "OPENAI_MODEL=kimi-k2.7-code"
          # 同時に走らせる会話の数 (既定より多くする)。
          "GLANTY_MAX_PARALLEL=32"
          "GLANTY_HISTORY_DIR=${home}/.local/share/glanty"
          # ペルソナのプロンプト。中身は dotfiles に置かず、実機のファイルを参照するだけ。
          "GLANTY_SYSTEM_PROMPT_FILE=${home}/.config/glanty/system_prompt.md"
        ];
        Restart = "on-failure";
        RestartSec = 10;
        # エージェントは run_shell でコマンドを実行する。coma は sudo がパスワード不要なので、
        # setuid による昇格を止めて root 相当にならないようにする。
        NoNewPrivileges = true;
        PrivateTmp = true;
      };
    }
  );

  # コネクタを 5 分ごとに読み、結果を $GLANTY_HISTORY_DIR/watch/snapshot.json に書く。
  # エージェント (current_info ツール) は必要になったらそれを読む。新着がなければモデルは呼ばれない。
  # 作業ディレクトリは glanty-telegram と同じなので、履歴の置き場所 (.glanty) も同じになる。
  # 新着があれば、その回はモデルが起こされて動く (GLANTY_NOTIFY=result で Telegram に結果を送る)。
  # 新着が無くても、watch/tasks.json に未完了タスクがあれば (静音時間を除き) 続きのために起きる。
  # 1 タスクは作った回のあと GLANTY_WATCH_TASK_RUNS 回 (既定 3) で打ち切られる。
  systemd.services.glanty-watch = lib.mkIf haveGlantyEnv (
    let
      home = config.users.users.coma.home;
      glantyProfile = "${home}/.local/state/nix/profiles/glanty";
    in
    {
      description = "glanty watcher (connectors snapshot)";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = "${glantyProfile}/bin/glanty-agent";
      serviceConfig = {
        Type = "oneshot";
        User = "coma";
        EnvironmentFile = config.sops.secrets."glanty-env".path;
        ExecStart = "${glantyProfile}/bin/glanty-agent";
        WorkingDirectory = "${home}/.local/share/glanty";
        # POC をその場で走らせる回があるので、旧 watch-triage と同じ 30 分まで待つ。
        # oneshot なので実行中に次のタイマーが来ても重ならない。
        TimeoutStartSec = "30min";
        Environment = [
          "GLANTY_TASK=watch"
          "GLANTY_WATCH=1"
          "GLANTY_NOTIFY=result"
          "GLANTY_WATCH_BRIEF=${glantyWatchBrief}"
          "GLANTY_CONNECTORS_CONFIG=${glantyConnectors}"
          "GLANTY_SHELL_WRAPPER=/run/current-system/sw/bin/glanty-sandbox-sh"
          "GLANTY_SCHEDULE_ENV_FILE=${config.sops.secrets."glanty-env".path}"
          "GLANTY_PROVIDERS_CONFIG=/etc/glanty/providers.json"
          # token_command や gws を sh -c で探せるように。
          "PATH=/run/current-system/sw/bin"
        ];
        NoNewPrivileges = true;
        PrivateTmp = true;
      };
    }
  );

  systemd.timers.glanty-watch = lib.mkIf haveGlantyEnv {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/5";
      # 前の実行が長引いても重ならない (oneshot は実行中なら再起動されない)。
      Persistent = false;
      Unit = "glanty-watch.service";
    };
  };

  # CLIProxyAPI 向け secret。トークン類は systemd の EnvironmentFile
  # (air-gap な store path ではなく sops テンプレートが生成する /run 配下の
  # ファイル) に落ちるので、Nix store に平文が現れない。
  # - CLIPROXY_MANAGEMENT_KEY: management API / 管理画面ログイン用
  # - CLIPROXY_API_KEY: クライアントが proxy API に提示するキー
  # - OPENCODE_GO_API_KEY: プラグイン設定内 ${OPENCODE_GO_API_KEY} の展開元
  sops.secrets."cliproxyapi-management-key" = {
    sopsFile = ../secrets/orangepi5/cliproxyapi.yaml;
    restartUnits = [ "cliproxyapi.service" ];
  };
  sops.secrets."cliproxyapi-api-key" = {
    sopsFile = ../secrets/orangepi5/cliproxyapi.yaml;
    restartUnits = [ "cliproxyapi.service" ];
  };
  sops.secrets."opencode-go-api-key" = {
    sopsFile = ../secrets/orangepi5/cliproxyapi.yaml;
    restartUnits = [ "cliproxyapi.service" ];
  };

  sops.templates."cliproxyapi-env" = {
    # EnvironmentFile の中身には EnvironmentFile は読み込み時にしか反映されない
    # ため、値が更新されたら cliproxyapi を restart する必要がある。
    restartUnits = [ "cliproxyapi.service" ];
    content = ''
      CLIPROXY_MANAGEMENT_KEY=${config.sops.placeholder."cliproxyapi-management-key"}
      CLIPROXY_API_KEY=${config.sops.placeholder."cliproxyapi-api-key"}
      OPENCODE_GO_API_KEY=${config.sops.placeholder."opencode-go-api-key"}
    '';
  };

  # Google Workspace CLI (gws)。ホストと同じ OAuth クライアントと refresh token を
  # sops で共有する。gws の資格情報は 2 系統あり、
  #   1. ~/.config/gws/credentials.enc (AES-256-GCM。鍵は .encryption_key か
  #      そのマシンの keyring にあり、他ホストへは暗号文ごと持って行けない)
  #   2. ~/.config/gws/credentials.json (平文 authorized_user)
  # 2 は 1 より優先度が低いが、1 はマシン固有鍵で暗号化されているため移植できない。
  # よって 2 を sops から配置する。refresh token からアクセストークンは都度
  # 発行され、token_cache.json と .encryption_key は初回 API 呼び出しで gws が
  # 自動生成するので配らない。client_secret.json も不要 (client_id と
  # client_secret は credentials.json に含まれる)。
  # 値はホストの `gws auth export --unmasked` の出力をそのまま持っている。
  sops.secrets."gws-client-id" = {
    sopsFile = ../secrets/orangepi5/gws.yaml;
  };
  sops.secrets."gws-client-secret" = {
    sopsFile = ../secrets/orangepi5/gws.yaml;
  };
  sops.secrets."gws-refresh-token" = {
    sopsFile = ../secrets/orangepi5/gws.yaml;
  };

  # type は authorized_user 固定。JSON は gws が読む平文形式そのもの。
  # 0400 にしておく (gws は読み取りしかしない。auth logout はディレクトリの
  # 書き込み権限で削除するので 0400 でも消せる)。
  sops.templates."gws-credentials.json" = {
    path = "/home/coma/.config/gws/credentials.json";
    owner = "coma";
    mode = "0400";
    content = builtins.toJSON {
      type = "authorized_user";
      client_id = config.sops.placeholder."gws-client-id";
      client_secret = config.sops.placeholder."gws-client-secret";
      refresh_token = config.sops.placeholder."gws-refresh-token";
    };
  };

  # gws は token_cache.json / .encryption_key / cache/ を同じディレクトリへ書く。
  # coma 所有で先に作っておく (sops テンプレートは親ディレクトリの所有権まで
  # 面倒を見ないため、root 所有 0755 になると初回 API 呼び出しが失敗する)。
  systemd.tmpfiles.rules = [
    "d /home/coma/.config/gws 0700 coma users -"
  ];

  systemd.services.cloudflared-tunnel = {
    description = "Cloudflare Tunnel for orangepi5.comamoca.dev";
    after = [
      "network-online.target"
      "sops-nix.service"
    ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate run --token-file ${config.sops.secrets.orangepi5-cloudflared-token.path}";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  users.users.coma = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    # コンソール用パスワードは初回ログイン後に `sudo passwd coma` で設定する。
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGHn646g17wEv7rZoSKQCFNGGyLqVJnQ9mlEn7aQuOLj coma@comabook"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHPL4pgOxCwPRIGRDuIt7KeExLZqNdQ3VsbAqgGeaLNV u0_a588@localhost"
    ];
  };

  security.sudo.wheelNeedsPassword = false;
  time.timeZone = "Asia/Tokyo";

  console = {
    font = "Lat2-Terminus16";
    keyMap = "jp106";
  };

  i18n.defaultLocale = "ja_JP.UTF-8";

  # オンボードの Wi-Fi/Bluetooth モジュール (AP6xxx 系) のファームウェア。
  # 動かなくても有線で運用できるので、失敗しても起動は止めない。
  hardware.enableRedistributableFirmware = true;
  hardware.enableAllFirmware = true;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [
      "root"
      "coma"
    ];
    # 8 コア / 8GB (または 16GB)。ビルドマシンと揃えるため、
    # 実機でのビルドは控えめにする (deploy-rs が remote build を使う)。
    max-jobs = 4;
    cores = 8;
    substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # 省電力のため、普段はアイドル時のクロックを落とす。mainline の
  # cpufreq は schedutil が既定なので、明示しない。
  powerManagement.enable = lib.mkDefault true;

  system.stateVersion = "25.11";
}
