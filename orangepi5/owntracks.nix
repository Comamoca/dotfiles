{
  config,
  lib,
  pkgs,
  ...
}:

# OwnTracks の位置情報を MQTT で受けて保存する。
#
# - mosquitto (1883/tcp): 端末と recorder が接続するブローカー。
#   firewall は tailscale0 のみ許可する。Tailscale が経路を暗号化するので TLS は付けない。
#   LAN や Cloudflare Tunnel には開けないこと (平文 MQTT になる)。
# - ot-recorder: owntracks/# を購読して /var/lib/owntracks-recorder に保存する。
#   HTTP (Web UI / API) は 127.0.0.1:8083 だけで待ち受け、tailnet には tailscale serve で
#   HTTPS として出す: https://orangepi5.<tailnet>.ts.net/ 。recorder の HTTP には認証が無い。
#   ts.net は HSTS preload 済みでブラウザが http:// を https:// に書き換えるため、
#   平文 HTTP を直接開けても MagicDNS 名では見られない。
#
# ユーザーとパスワード (secrets/orangepi5/owntracks.yaml, sops):
# - coma     : 端末 (OwnTracks アプリ) 用。OWNTRACKS_PHONE_PASSWORD。
#              owntracks/# を readwrite できるので Friends 表示やコマンドも使える。
# - recorder : ot-recorder 用。OWNTRACKS_RECORDER_PASSWORD。owntracks/# の read のみ。
# 端末用パスワードの確認: `sops -d secrets/orangepi5/owntracks.yaml`
#
# アプリ側の設定 (Mode: MQTT):
#   Host: orangepi5 (tailnet の MagicDNS 名か 100.x のアドレス), Port: 1883, TLS: off
#   Username: coma, Password: 上記, Device ID: 任意 (例 phone)
#   → トピックは owntracks/coma/<Device ID> になる。
let
  mqttPort = 1883;
  httpPort = 8083;
  stateDir = "/var/lib/owntracks-recorder";
  sopsFile = ../secrets/orangepi5/owntracks.yaml;
in
{
  sops.secrets."owntracks-phone-password" = {
    inherit sopsFile;
    key = "OWNTRACKS_PHONE_PASSWORD";
    # mosquitto は LoadCredential で読むので root 所有のままでよい。
    restartUnits = [ "mosquitto.service" ];
  };
  sops.secrets."owntracks-recorder-password" = {
    inherit sopsFile;
    key = "OWNTRACKS_RECORDER_PASSWORD";
    restartUnits = [
      "mosquitto.service"
      "owntracks-recorder.service"
    ];
  };

  # ot-recorder は MQTT の認証情報を OTR_USER / OTR_PASS で受け取る。
  sops.templates."owntracks-recorder-env" = {
    restartUnits = [ "owntracks-recorder.service" ];
    content = ''
      OTR_USER=recorder
      OTR_PASS=${config.sops.placeholder."owntracks-recorder-password"}
    '';
  };

  services.mosquitto = {
    enable = true;
    listeners = [
      {
        port = mqttPort;
        users = {
          coma = {
            passwordFile = config.sops.secrets."owntracks-phone-password".path;
            acl = [ "readwrite owntracks/#" ];
          };
          recorder = {
            passwordFile = config.sops.secrets."owntracks-recorder-password".path;
            acl = [ "read owntracks/#" ];
          };
        };
      }
    ];
  };

  systemd.services.mosquitto = {
    after = [ "sops-nix.service" ];
    wants = [ "sops-nix.service" ];
  };

  systemd.services.owntracks-recorder = {
    description = "OwnTracks Recorder (MQTT subscriber)";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "mosquitto.service"
    ];
    wants = [ "network-online.target" ];
    requires = [ "mosquitto.service" ];

    environment = {
      OTR_STORAGEDIR = stateDir;
      OTR_HOST = "127.0.0.1";
      OTR_PORT = toString mqttPort;
      OTR_CLIENTID = "ot-recorder-orangepi5";
      # tailnet へは owntracks-tailscale-serve が HTTPS で中継する。
      OTR_HTTPHOST = "127.0.0.1";
      OTR_HTTPPORT = toString httpPort;
    };

    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      StateDirectory = "owntracks-recorder";
      WorkingDirectory = stateDir;
      EnvironmentFile = config.sops.templates."owntracks-recorder-env".path;
      # ghash (逆ジオコーディングのキャッシュ, LMDB) を作る。既にあれば何もしない (冪等)。
      ExecStartPre = "${pkgs.owntracks-recorder}/bin/ot-recorder --initialize";
      ExecStart = "${pkgs.owntracks-recorder}/bin/ot-recorder owntracks/#";
      Restart = "on-failure";
      RestartSec = 10;

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
    };
  };

  environment.systemPackages = [ pkgs.owntracks-recorder ]; # ocat で保存データを読む

  # recorder の Web UI を tailnet に HTTPS (443) で出す。証明書は tailscaled が取得・更新する。
  # 設定は tailscaled の状態に保存されるが、宣言どおりに戻すため起動のたびに掛け直す。
  systemd.services.owntracks-tailscale-serve = {
    description = "Expose OwnTracks Recorder over tailscale serve (HTTPS)";
    wantedBy = [ "multi-user.target" ];
    after = [
      "tailscaled.service"
      "tailscaled-autoconnect.service"
      "owntracks-recorder.service"
    ];
    wants = [ "tailscaled.service" ];
    # tailscaled がまだログイン前だと失敗するので、つながるまで再試行する。
    startLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.services.tailscale.package}/bin/tailscale serve --bg --https=443 http://127.0.0.1:${toString httpPort}";
      ExecStop = "${config.services.tailscale.package}/bin/tailscale serve --https=443 off";
      Restart = "on-failure";
      RestartSec = 15;
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ mqttPort ];
}
