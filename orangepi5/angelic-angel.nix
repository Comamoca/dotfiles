{
  config,
  lib,
  pkgs,
  ...
}:

# X の Web Push 通知経由で @Comamoca_ のツイートを監視する。
#
#   X ──push──▶ Mozilla AutoPush ◀──WebSocket── angelic-angel ──POST──▶ tweet-sink ──▶ JSONL
#
# 前提: 通知を受ける「別アカウント」で @Comamoca_ をフォローし、ベルをオンにする
# (自分のツイートは自分に通知されない)。認証は auth_token / ct0 の Cookie で、
# 初期登録 (init / register) のときだけ X を叩く。以降は Mozilla からの受信のみ。
#
# Cookie は sops (secrets/orangepi5/angelic-angel.yaml) で管理する。キーは 2 つ:
#   AUTH_TOKEN: <auth_token の値>
#   CT0: <ct0 の値>
# `sops secrets/orangepi5/angelic-angel.yaml` で作成し、git add してから switch する
# (ファイルが無い間は angelic-angel サービス自体を定義しない)。
# 起動前に toml を生成し、Cookie が前回と変わっていれば register をやり直す。
# Cookie を差し替えたら sops を更新して switch するだけでよい (restartUnits で再起動される)。
# 受信ログ: /var/lib/angelic-angel/tweets.jsonl
#
# Cookie が失効したら取り直して sops を更新する。X の規約上グレーなので専用アカウントを使うこと。
let
  haveSecret = builtins.pathExists ../secrets/orangepi5/angelic-angel.yaml;
  authTokenPath = config.sops.secrets."angelic-angel-auth-token".path;
  ct0Path = config.sops.secrets."angelic-angel-ct0".path;
  angelic-angel = pkgs.callPackage ../pkgs/angelic-angel { };
  stateDir = "/var/lib/angelic-angel";
  sinkPort = 18321;

  # webhook の受け皿。受けた JSON を 1 行ずつ追記するだけ (127.0.0.1 限定)。
  sink = pkgs.writers.writePython3 "tweet-sink" { } ''
    import json
    from http.server import BaseHTTPRequestHandler, HTTPServer

    OUT = "${stateDir}/tweets.jsonl"


    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            body = self.rfile.read(int(self.headers.get("content-length", 0)))
            try:
                line = json.dumps(json.loads(body), ensure_ascii=False)
            except ValueError:
                line = json.dumps({"raw": body.decode(errors="replace")})
            with open(OUT, "a") as f:
                f.write(line + "\n")
            self.send_response(204)
            self.end_headers()

        def log_message(self, *a):
            pass


    HTTPServer(("127.0.0.1", ${toString sinkPort}), H).serve_forever()
  '';

  # sops の Cookie から toml を作り、Cookie が変わっていれば register する。
  # 値は argv に出さないよう toml を直接書く。
  prepare = pkgs.writeShellScript "angelic-angel-prepare" ''
    set -euo pipefail
    export PATH=${pkgs.coreutils}/bin
    cfg=${stateDir}/angelic-angel.toml
    marker=${stateDir}/cookie.sha256
    now=$(cat ${authTokenPath} ${ct0Path} | ${pkgs.coreutils}/bin/sha256sum | cut -d' ' -f1)
    if [ -f "$cfg" ] && [ -f "$marker" ] && [ "$(cat "$marker")" = "$now" ]; then
      exit 0
    fi
    rm -f "$marker"
    umask 077
    {
      echo '[twitter]'
      printf 'auth_token = "%s"\n' "$(tr -d '\n' < ${authTokenPath})"
      printf 'ct0 = "%s"\n' "$(tr -d '\n' < ${ct0Path})"
    } > "$cfg"
    ${angelic-angel}/bin/angelic-angel -c "$cfg" register
    echo "$now" > "$marker"
  '';
in
{
  users.users.angelic-angel = {
    isSystemUser = true;
    group = "angelic-angel";
    home = stateDir;
  };
  users.groups.angelic-angel = { };

  environment.systemPackages = [ angelic-angel ];

  # glanty-watch (coma) が tweets.jsonl を読めるようにする。cookie を含む toml は 0600 のまま。
  users.users.coma.extraGroups = [ "angelic-angel" ];

  systemd.services.tweet-sink = {
    description = "Append webhook payloads to JSONL";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = sink;
      User = "angelic-angel";
      StateDirectory = "angelic-angel";
      StateDirectoryMode = "0750";
      Restart = "on-failure";
      ProtectSystem = "strict";
      ReadWritePaths = [ stateDir ];
      NoNewPrivileges = true;
    };
  };

  sops.secrets."angelic-angel-auth-token" = lib.mkIf haveSecret {
    sopsFile = ../secrets/orangepi5/angelic-angel.yaml;
    key = "AUTH_TOKEN";
    owner = "angelic-angel";
    mode = "0400";
    restartUnits = [ "angelic-angel.service" ];
  };
  sops.secrets."angelic-angel-ct0" = lib.mkIf haveSecret {
    sopsFile = ../secrets/orangepi5/angelic-angel.yaml;
    key = "CT0";
    owner = "angelic-angel";
    mode = "0400";
    restartUnits = [ "angelic-angel.service" ];
  };

  systemd.services.angelic-angel = lib.mkIf haveSecret {
    description = "angelic-angel (X Web Push listener)";
    after = [
      "network-online.target"
      "tweet-sink.service"
    ];
    wants = [ "network-online.target" ];
    requires = [ "tweet-sink.service" ];
    wantedBy = [ "multi-user.target" ];
    environment.WEBHOOK_ENDPOINT = "http://127.0.0.1:${toString sinkPort}/";
    serviceConfig = {
      ExecStartPre = prepare;
      ExecStart = "${angelic-angel}/bin/angelic-angel -c ${stateDir}/angelic-angel.toml listen";
      User = "angelic-angel";
      StateDirectory = "angelic-angel";
      StateDirectoryMode = "0750";
      Restart = "always";
      RestartSec = 30;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ stateDir ];
      NoNewPrivileges = true;
    };
  };
}
