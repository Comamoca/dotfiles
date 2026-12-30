/**
 * weave-key: weave-os router (`http://127.0.0.1:18080/v1`) の API 鍵を
 * opencode の `provider.weave.options.apiKey` に注入するプラグイン。
 *
 * weave-os router は Authorization: Bearer $WEAVE_ROUTER_KEY を要求する。
 * 鍵は静的ファイルに置かず、毎回読む (omniroute-combos.ts と同じ立ち位置):
 *   1. `process.env.WEAVE_ROUTER_KEY`
 *      (systemd ユーザーユニットの EnvironmentFile= で配られる)
 *   2. 無ければ `/run/user/<uid>/weave-os.env`
 *      (sops-nix が 0400 で復号するファイル) から 1 行だけ取り出す。
 *
 * 鍵が取れないときは警告を 1 行出して静かに退く。opencode の起動を
 * 止めない。鍵の値はログにも例外にも含めない。
 */
import type { Plugin } from "@opencode-ai/plugin";
import { readFileSync } from "node:fs";

const PROVIDER_ID = "weave";

function apiKey(): string | undefined {
  if (process.env.WEAVE_ROUTER_KEY) return process.env.WEAVE_ROUTER_KEY;
  try {
    const env = readFileSync(
      `/run/user/${process.getuid?.() ?? 1000}/weave-os.env`,
      "utf8",
    );
    return env.match(/^WEAVE_ROUTER_KEY=(.*)$/m)?.[1]?.trim();
  } catch {
    return undefined;
  }
}

export const WeaveKeyPlugin: Plugin = async ({ client }) => {
  const log = async (
    level: "info" | "warn",
    message: string,
    extra?: Record<string, unknown>,
  ) => {
    try {
      await client.app.log({
        body: { service: "weave-key", level, message, extra },
      });
    } catch {
      // ログ取得に失敗しても本処理は続ける
    }
  };

  return {
    config: async (config) => {
      const provider = config.provider?.[PROVIDER_ID];
      if (!provider) return;

      const key = apiKey();
      if (!key) {
        await log(
          "warn",
          "WEAVE_ROUTER_KEY not found (checked env and /run/user/<uid>/weave-os.env); leaving provider.weave untouched",
        );
        return;
      }

      provider.options = {
        ...(provider.options ?? {}),
        apiKey: key,
      };
      await log("info", "weave router key injected into provider.weave");
    },
  };
};
