{
  config,
  pkgs,
  ...
}:
# vulnix による CVE ダッシュボード。
#
# - 検査: vulnix-dashboard-scan.service (oneshot) を vulnix-dashboard-scan.timer
#   が日次で起動する。スクリプト本体は bin/scripts/vulnix-dashboard/ にあり、
#   `vulnix -C /run/current-system` (実行時クロージャ) と `vulnix --system`
#   (ビルド時依存も含む) の結果を名前でマージして report.json に書く。
#   前回の report.json と比べて新しく出た (パッケージ, CVE) に new 印を付ける。
#   NVD データは ~/.cache/vulnix にキャッシュされる (初回は取得に数分)。
# - 配信: vulnix-dashboard-web.service が python の http.server で
#   ~/.local/state/vulnix-dashboard/www を 127.0.0.1:10010 に出す。
#   index.html (config/vulnix-dashboard/index.html) は out-of-store symlink
#   なので編集は switch なしで反映される。report.json はスキャンが書く。
# - ポート 10010: 10000 番台の頭。3000/4200/5173/8000/8080 などの Web 開発用
#   ポートを避けつつ、configuration.nix のコンテナ転送 (10001, 10002) とも
#   衝突しない番号。ループバックのみで待ち受ける (外へ出すなら cloudflared
#   側で明示的にトンネルを張る)。
# - whitelist: config/vulnix-dashboard/whitelist.toml (out-of-store symlink)。
#   編集すると次回スキャンから効く。すぐ反映するなら
#   `systemctl --user start vulnix-dashboard-scan`。
let
  homeDirectory = config.home.homeDirectory;
  repo = "${homeDirectory}/.ghq/github.com/Comamoca/dotfiles";
  stateDir = "${homeDirectory}/.local/state/vulnix-dashboard";
  wwwDir = "${stateDir}/www";
  whitelist = "${homeDirectory}/.config/vulnix-dashboard/whitelist.toml";
  port = 10010;

  scan = pkgs.writeShellApplication {
    name = "vulnix-dashboard-scan";
    runtimeInputs = [
      pkgs.vulnix
      pkgs.jq
      pkgs.coreutils
      pkgs.gawk
    ];
    # 本体はリポジトリのスクリプト。shebang と set -euo pipefail は
    # writeShellApplication 側が付けるので、そのまま読み込んで問題ない。
    text = builtins.readFile ./bin/scripts/vulnix-dashboard/vulnix-dashboard-scan;
  };
in
{
  home.packages = [ scan ];

  home.file.".local/state/vulnix-dashboard/www/index.html".source =
    config.lib.file.mkOutOfStoreSymlink "${repo}/config/vulnix-dashboard/index.html";

  xdg.configFile."vulnix-dashboard/whitelist.toml".source =
    config.lib.file.mkOutOfStoreSymlink "${repo}/config/vulnix-dashboard/whitelist.toml";

  systemd.user.services.vulnix-dashboard-scan = {
    Unit = {
      Description = "Scan the NixOS system with vulnix for the CVE dashboard";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "VULNIX_DASHBOARD_DIR=${wwwDir}"
        "VULNIX_DASHBOARD_WHITELIST=${whitelist}"
      ];
      ExecStart = "${scan}/bin/vulnix-dashboard-scan";
      # 初回は NVD フィード (2002 年以降の全年分) の取得と解析で時間がかかる。
      TimeoutStartSec = "30min";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.vulnix-dashboard-scan = {
    Unit.Description = "Daily vulnix scan for the CVE dashboard";
    Timer = {
      OnBootSec = "15min";
      OnCalendar = "daily";
      RandomizedDelaySec = "30min";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };

  systemd.user.services.vulnix-dashboard-web = {
    Unit.Description = "vulnix CVE dashboard (127.0.0.1:${toString port})";
    Service = {
      ExecStart = "${pkgs.python3}/bin/python3 -m http.server ${toString port} --bind 127.0.0.1 --directory ${wwwDir}";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
