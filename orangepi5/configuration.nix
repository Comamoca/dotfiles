{
  config,
  pkgs,
  lib,
  modulesPath,
  ...
}:

let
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
    # OmniRoute (rootless docker, port 20128)。
    ./omniroute.nix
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
    ];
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
    networkmanager
    gh
    opencode
    btop
    pciutils
    usbutils
    i2c-tools
    nvme-cli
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
