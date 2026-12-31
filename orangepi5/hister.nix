{
  config,
  inputs,
  pkgs,
  ...
}:

# Hister (セルフホストの閲覧履歴検索) を orangepi5 で動かす。
#
# - hister 本体は 127.0.0.1:4433 だけで待ち受ける。認証は無いので LAN には出さない。
# - tailnet へは tailscale serve で HTTPS として出す:
#   https://orangepi5.<tailnet>.ts.net:4433/ 。 443 は owntracks が使用済み。
# - 実機のメモリは 3.8GiB で余裕が少ない (microvm sandbox が常駐 1.3GiB)。
#   ローカル版は 4.7GB のデータで常駐 約460MB・ピーク 約930MB なので、cgroup で上限を掛ける。
#   MemoryHigh を超えると reclaim で減速するだけで落ちない。MemoryMax は OOM の最終防衛線。
# - データは /var/lib/hister (StateDirectory)。ローカルの ~/.config/hister は移していない。
let
  port = 4433;
in
{
  # nixpkgs 側で services.hister は services.nogon に改名された (hister 0.21 以降の
  # 環境変数 NOGON_* を前提にしている)。ここで使う hister 0.18.0 は HISTER_* しか
  # 読まないので、モジュールが用意する config (/run/nogon/config.yml) を HISTER_*
  # にも渡す。
  services.nogon = {
    enable = true;
    # クライアント (ローカルの home-manager 版 / ブラウザ拡張) と同じ v0.18.0 に揃える。
    # nixpkgs の hister は 0.21.0 でバージョンが食い違う。
    package = inputs.hister.packages.${pkgs.stdenv.hostPlatform.system}.default;
    inherit port;
    settings.server = {
      address = "127.0.0.1:${toString port}";
      # tailscale serve 越しの Origin と一致させる。無いと /search (WebSocket) が 500 になる。
      base_url = "https://orangepi5.tailbd3ca7.ts.net:${toString port}";
    };
  };

  systemd.services.nogon = {
    environment = {
      HISTER_CONFIG = "/run/nogon/config.yml";
      HISTER_DATA_DIR = "/var/lib/hister";
      HISTER_PORT = toString port;
    };
    serviceConfig = {
      MemoryHigh = "500M";
      MemoryMax = "800M";
      # 他サービス (microvm など) より先に OOM で落とされるようにする。
      OOMScoreAdjust = 300;
    };
  };

  systemd.services.hister-tailscale-serve = {
    description = "Expose Hister over tailscale serve (HTTPS)";
    wantedBy = [ "multi-user.target" ];
    after = [
      "tailscaled.service"
      "tailscaled-autoconnect.service"
      "nogon.service"
    ];
    wants = [ "tailscaled.service" ];
    # tailscaled がまだログイン前だと失敗するので、つながるまで再試行する。
    startLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.services.tailscale.package}/bin/tailscale serve --bg --https=${toString port} http://127.0.0.1:${toString port}";
      ExecStop = "${config.services.tailscale.package}/bin/tailscale serve --https=${toString port} off";
      Restart = "on-failure";
      RestartSec = 15;
    };
  };
}
