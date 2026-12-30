{
  lib,
  pkgs,
  inputs,
  ...
}:

# AI エージェント向けの headless ブラウザ。RAM 4GB の機体なので既定は軽量な
# Lightpanda、Chromium は動かないサイト用の逃げ道にする。
#
# - 既定: agent-browser (CLI) + Lightpanda。AGENT_BROWSER_ENGINE=lightpanda を
#   システム環境変数に入れてあるので `agent-browser open ...` は Lightpanda で動く。
#   メモリは Chromium の 1/10 以下。拡張・永続プロファイル・--state は使えない。
# - Chromium に切り替える: `AGENT_BROWSER_ENGINE=chrome agent-browser --executable-path
#   $AGENT_BROWSER_CHROMIUM open ...`。起動のたびに数百 MB 使うので使い終わったら close。
# - playwright-mcp (Chromium, HTTP 8931) はリモートのエージェント共有用。メモリを
#   食うので自動起動はせず、必要なときだけ `systemctl start playwright-mcp`。
#   firewall は tailscale0 のみ許可。認証は無いので LAN には開けないこと。
# - browser-use (Python 製 CLI/ライブラリ, pkgs/browser-use)。Chrome が無いので
#   BH_CHROME_PATH で Nix の Chromium を使わせる。1 回の起動で数百 MB 使う。
#   更新は Nix で行うので、上流の更新チェック (BROWSER_USE_NO_UPDATE_CHECK) は止める。
# - Chromium の sandbox は DynamicUser + systemd hardening 下では userns が使えない
#   ため --no-sandbox にし、代わりに systemd 側で隔離・メモリ上限をかける。
let
  port = 8931;
  chromium = "${pkgs.chromium}/bin/chromium";
  lightpanda = pkgs.callPackage ../pkgs/lightpanda { };
  browser-use = pkgs.callPackage ../pkgs/browser-use/package.nix { };
  agent-browser = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.agent-browser;
  # AGENT_BROWSER_EXECUTABLE_PATH 環境変数や config.json の経路では agent-browser が
  # Lightpanda を選ばず Chrome を探しに行って失敗する (aarch64 実機で確認)。
  # --executable-path をフラグで渡すと動くので、ラッパーで補う。
  # AGENT_BROWSER_ENGINE=lightpanda のときだけ付けるので、Chromium に切り替える
  # ときは AGENT_BROWSER_ENGINE=chrome を付けて実行すれば素通しになる。
  agent-browser-wrapped = pkgs.writeShellScriptBin "agent-browser" ''
    if [ "''${AGENT_BROWSER_ENGINE:-}" = lightpanda ]; then
      exec ${agent-browser}/bin/agent-browser --executable-path ${lightpanda}/bin/lightpanda "$@"
    fi
    exec ${agent-browser}/bin/agent-browser "$@"
  '';
in
{
  systemd.services.playwright-mcp = {
    description = "Playwright MCP server (headless Chromium for AI agents)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];

    environment.HOME = "/var/lib/playwright-mcp";

    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      StateDirectory = "playwright-mcp";
      WorkingDirectory = "/var/lib/playwright-mcp";
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.playwright-mcp}/bin/playwright-mcp"
        "--headless"
        "--isolated"
        "--no-sandbox"
        "--browser chromium"
        "--executable-path ${chromium}"
        "--host 0.0.0.0"
        "--port ${toString port}"
      ];
      Restart = "on-failure";
      RestartSec = 5;

      # 4GB 機で Chromium が暴走しても他サービスを巻き込まない。
      MemoryHigh = "800M";
      MemoryMax = "1200M";
      TasksMax = 512;

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
    };
  };

  environment.systemPackages = [
    agent-browser-wrapped
    lightpanda
    browser-use
  ];

  environment.variables = {
    AGENT_BROWSER_ENGINE = "lightpanda";
    AGENT_BROWSER_CHROMIUM = chromium;
    # browser-use (browser-harness) が起動する Chromium。
    BH_CHROME_PATH = chromium;
    BROWSER_USE_NO_UPDATE_CHECK = "1";
    # browser-use は既定で訪問 URL を含む利用統計を送るので止める。
    ANONYMIZED_TELEMETRY = "false";
  };

  # 4GB 機の保険。Chromium や Node の一時的な膨らみを圧縮メモリで吸収する。
  zramSwap.enable = true;

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
}
