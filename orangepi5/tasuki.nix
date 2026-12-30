{
  pkgs,
  inputs,
  ...
}:

# tasuki (Comamoca/tasuki, Gleam + Erlang で書いた Nostr リレー) を
# wss://relay.comamoca.dev として公開する。
#
# - tasuki は 127.0.0.1:7777 だけで待ち受ける。LAN / tailnet には開けない。
# - 外部公開は既存の cloudflared-tunnel (configuration.nix) に相乗りする。
#   ingress `relay.comamoca.dev → http://127.0.0.1:7777` と DNS (CNAME → トンネル) は
#   Cloudflare 側 (config-src cloudflare) で管理しているので、このホストの設定には現れない。
#   確認: `cf zero-trust tunnels cloudflared configurations get 35d0c747-ab88-4fd4-8377-dedb92710faf`
# - Nostr クライアントが直接つなぐので Cloudflare Access は付けない (誰でも読み書きできる)。
# - イベントは SQLite (/var/lib/tasuki/tasuki.db) に保存する。
#
# パッケージは flake input `tasuki` から取る。更新は `nix flake update tasuki` して deploy。
# サービスでは Erlang ターゲットの tasuki-erlang を使う。
let
  port = 7777;
  stateDir = "/var/lib/tasuki";
  tasuki = inputs.tasuki.packages.${pkgs.stdenv.hostPlatform.system}.tasuki-erlang;
in
{
  systemd.services.tasuki = {
    description = "tasuki Nostr relay (relay.comamoca.dev)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];

    environment = {
      TASUKI_HOST = "127.0.0.1";
      TASUKI_PORT = toString port;
      TASUKI_DB = "${stateDir}/tasuki.db";
    };

    serviceConfig = {
      Type = "simple";
      ExecStart = "${tasuki}/bin/tasuki";
      DynamicUser = true;
      StateDirectory = "tasuki";
      WorkingDirectory = stateDir;
      Restart = "on-failure";
      RestartSec = 5;

      # Erlang (BEAM) も JIT を使うので MemoryDenyWriteExecute は付けない。
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
    };
  };
}
