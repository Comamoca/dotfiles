{
  config,
  lib,
  pkgs,
  ...
}:

# CLIProxyAPI (AI CLI subscription → OpenAI/Anthropic 互換 API) を
# systemd service として常駐させる。
#
# - ポート 10443。web 開発 (3000/8000/5173/8080 など) と衝突しない番号。
#   host を空にして全インターフェースで待ち受ける (Tailscale 100.x と
#   LAN 192.168.10.x の両方から到達可)。
# - OpenCode Go プラグイン (opencode-go-cliproxyapi.so) を plugins/linux/arm64/
#   配下に symlink して読み込ませる。
# - config.yaml は Management Center が書き戻す (ホットリロード) ので、
#   Nix は「存在しないときだけ」シードする。secret は sops のテンプレートから
#   ExecStartPre 時に注入する (Nix store に平文を置かない)。
# - プラグイン設定内の `${OPENCODE_GO_API_KEY}` は CLIProxyAPI 自身が
#   環境変数から展開する (EnvironmentFile 由来)。
let
  server = pkgs.callPackage ../pkgs/cliproxyapi { };
  plugin = pkgs.callPackage ../pkgs/cliproxyapi/plugin.nix { };

  # シードテンプレート。secret 部分はプレースホルダ (__KEY__ 形式) にしておき、
  # preStart で yq が環境変数から差し込む。https://github.com/massiveits/
  # opencode-go-cliproxyapi の README にある設定をベースにしている。
  seedTemplate = pkgs.writeText "cliproxyapi-seed.yaml" ''
    config-version: 8

    server:
      host: ""
      port: 10443

    management:
      allow-remote: true
      secret-key: __MANAGEMENT_KEY__

    access:
      api-keys:
        - __PROXY_API_KEY__

    oauth:
      auth-dir: /var/lib/cliproxyapi/auth

    plugins:
      enabled: true
      dir: "plugins"
      configs:
        opencode-go-cliproxyapi:
          enabled: true
          priority: 1
          base-url: "https://opencode.ai/zen/go/v1"
          model-prefix:
            enabled: true
            value: "opencode-go"
          # ''${OPENCODE_GO_API_KEY} は CLIProxyAPI が実行時に展開する。
          api-keys:
            - value: "''${OPENCODE_GO_API_KEY}"
              name: "Personal"
  '';

  seedScript = pkgs.writeShellScript "cliproxyapi-seed" ''
    set -eu

    cfgdir=/var/lib/cliproxyapi
    config="$cfgdir/config.yaml"

    if [ ! -e "$config" ]; then
      ${pkgs.yq-go}/bin/yq '
        .management.secret-key = strenv(CLIPROXY_MANAGEMENT_KEY) |
        .access.api-keys[0] = strenv(CLIPROXY_API_KEY)
      ' ${seedTemplate} > "$config.tmp"
      chmod 600 "$config.tmp"
      mv "$config.tmp" "$config"
      echo "cliproxyapi: seeded $config"
    else
      # 管理画面や手編集で書き換えられた config.yaml は尊重する。
      echo "cliproxyapi: keeping existing $config"
    fi

    # プラグインの discovery path: plugins/<GOOS>/<GOARCH>/<plugin>.so。
    # CLIProxyAPI 側 (internal/pluginhost/platform.go) は
    # `entry.Type().IsRegular()` で screening しているため symlink では
    # 発見されない。実ファイルとして copy する必要がある。
    mkdir -p "$cfgdir/plugins/linux/arm64"
    ${pkgs.coreutils}/bin/install -m555 \
      "${plugin}/lib/cliproxyapi/linux/arm64/opencode-go-cliproxyapi.so" \
      "$cfgdir/plugins/linux/arm64/opencode-go-cliproxyapi.so"
  '';
in
{
  systemd.services.cliproxyapi = {
    description = "CLIProxyAPI (OpenAI/Anthropic compatible proxy with OpenCode Go plugin)";
    after = [
      "network-online.target"
      "sops-nix.service"
    ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      StateDirectory = "cliproxyapi";
      ExecStartPre = seedScript;
      ExecStart = "${server}/bin/cliproxyapi --config %S/cliproxyapi/config.yaml";
      WorkingDirectory = "/var/lib/cliproxyapi";
      EnvironmentFile = config.sops.templates."cliproxyapi-env".path;
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
