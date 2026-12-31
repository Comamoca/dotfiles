/**
 * omniroute-combos: OmniRoute で追加した combo を opencode のモデル一覧へ
 * 自動で載せるプラグイン (opencode v2 プラグイン API)。
 *
 * OmniRoute は combo を `GET /v1/models` に `owned_by: "combo"` として出すが、
 * opencode の provider 設定 (`opencode.json`) はモデル一覧が静的で、
 * 書いていないモデルは選択できない。本プラグインは起動時に combo 一覧を
 * 取り込み、model catalog へ足す。
 *
 * 取得順:
 *   1. `~/.config/opencode/omniroute-combos.json`
 *      (`omniroute-combos` が生成 / `omniroute-combos.timer` が更新)
 *   2. 無い/壊れている場合は `GET /v1/models` を直接叩く
 *
 * combo 名 (`auto/coding:fast` 等) は opencode のモデル ID にそのまま使う。
 *
 * combo は実体が複数モデルの混合なので単価が一意に決まらない。料金を
 * 持たないままだとステータスバーのコストが常に $0 になるため、
 * `omniroute-combo-cost.json` (メンバーの料金を重み付き平均した推定値) を
 * 参照して `cost` を付ける。無い combo は従来どおり cost 無しで載せる。
 *
 * さらに `REQUIRE_API_KEY=true` の OmniRoute は Authorization が無いと 401 を
 * 返す。v2 の provider 設定には v1 の `options.apiKey` に相当する場所が無いので、
 * `provider.transform` で `headers.Authorization` に鍵を注入する (droid の
 * apiKeyHelper と同じ立ち位置。鍵は静的ファイルに置かず、
 * `/run/user/1000/omniroute.env` (sops-nix 管理の symlink) から毎回読む)。
 *
 * opencode v2 のプラグインは `export default { id, setup(ctx) }` が必須。
 * v1 の `export const Plugin = async ({ client }) => ({ config })` 形式は
 * ロード時に "Plugin must export a default definition" で失敗する。
 */
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const PROVIDER_ID = "omniroute";
const BASE_URL = process.env.OMNIROUTE_BASE_URL ?? "http://127.0.0.1:20128/v1";

type ComboCost = {
  input: number;
  output: number;
  cacheRead?: number;
  cacheWrite?: number;
};

// 推定単価は dotfiles 側 (config/opencode/omniroute-combo-cost.json) が正本。
// home-manager はこれを ~/.config/opencode/plugins/ へ symlink するので、
// まずそこを読み、無ければプラグイン自身と同じディレクトリを試す
// (dotfiles から直接読み込んでいるときは後者が効く)。
function comboCosts(): { costs: Record<string, ComboCost>; source?: string } {
  if (process.env.OPENSERVE_COMBO_COST_FILE) {
    try {
      const parsed = JSON.parse(
        readFileSync(process.env.OPENSERVE_COMBO_COST_FILE, "utf8"),
      ) as { combos?: Record<string, ComboCost> };
      return {
        costs: parsed.combos ?? {},
        source: process.env.OPENSERVE_COMBO_COST_FILE,
      };
    } catch {
      return { costs: {} };
    }
  }
  const here = dirname(fileURLToPath(import.meta.url));
  for (
    const file of [
      join(
        homedir(),
        ".config",
        "opencode",
        "plugins",
        "omniroute-combo-cost.json",
      ),
      join(here, "omniroute-combo-cost.json"),
    ]
  ) {
    try {
      const parsed = JSON.parse(readFileSync(file, "utf8")) as {
        combos?: Record<string, ComboCost>;
      };
      return { costs: parsed.combos ?? {}, source: file };
    } catch {
      // 次の候補へ
    }
  }
  return { costs: {} };
}

type ComboEntry = {
  id: string;
  name?: string;
  contextWindow?: number | null;
  maxTokens?: number | null;
};

function comboFile(): string {
  const configHome = process.env.XDG_CONFIG_HOME ?? join(homedir(), ".config");
  return join(configHome, "opencode", "omniroute-combos.json");
}

function apiKey(): string | undefined {
  if (process.env.OMNIROUTE_API_KEY) return process.env.OMNIROUTE_API_KEY;
  try {
    const env = readFileSync(
      `/run/user/${process.getuid?.() ?? 1000}/omniroute.env`,
      "utf8",
    );
    return env.match(/^OMNIROUTE_API_KEY=(.*)$/m)?.[1]?.trim();
  } catch {
    return undefined;
  }
}

function fromSnapshot(): ComboEntry[] | undefined {
  try {
    const parsed = JSON.parse(readFileSync(comboFile(), "utf8")) as {
      combos?: ComboEntry[];
    };
    if (!Array.isArray(parsed.combos) || parsed.combos.length === 0) {
      return undefined;
    }
    return parsed.combos;
  } catch {
    return undefined;
  }
}

async function fromApi(): Promise<ComboEntry[] | undefined> {
  try {
    const key = apiKey();
    const res = await fetch(`${BASE_URL}/models`, {
      headers: key ? { Authorization: `Bearer ${key}` } : undefined,
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) return undefined;
    const body = (await res.json()) as {
      data?: Array<{
        id: string;
        owned_by?: string;
        context_length?: number;
        max_output_tokens?: number;
      }>;
    };
    const combos = (body.data ?? [])
      .filter((m) => m.owned_by === "combo")
      .map((m) => ({
        id: m.id,
        name: m.id,
        contextWindow: m.context_length ?? null,
        maxTokens: m.max_output_tokens ?? null,
      }));
    return combos.length > 0 ? combos : undefined;
  } catch {
    return undefined;
  }
}

function log(message: string): void {
  // v2 のプラグインからは client.app.log が使えないので stderr に出す
  // (--print-logs と opencode のログファイルに載る)。
  console.error(`[omniroute-combos] ${message}`);
}

type ModelRecord = {
  limit?: { context?: number; output?: number };
};

export default {
  id: "omniroute-combos",
  async setup(ctx: any): Promise<void> {
    // 鍵は毎回ファイルから読む (環境変数があればそちらを優先)。
    const key = apiKey();

    await ctx.provider.transform((draft: any) => {
      if (!key) {
        log("no OmniRoute api key; leaving provider headers untouched");
        return;
      }
      try {
        draft.update(PROVIDER_ID, (provider: any) => {
          provider.headers = {
            ...(provider.headers ?? {}),
            Authorization: `Bearer ${key}`,
          };
        });
      } catch (error) {
        log(`failed to inject Authorization header: ${String(error)}`);
      }
    });

    const combos = fromSnapshot() ?? (await fromApi());
    if (!combos || combos.length === 0) {
      log("no combos found; leaving omniroute models untouched");
      return;
    }

    const { costs, source: costSource } = comboCosts();

    await ctx.model.transform((draft: any) => {
      const record = draft.provider.get(PROVIDER_ID);
      if (!record) return;
      const added: string[] = [];
      let withCost = 0;
      for (const combo of combos) {
        // opencode.json に手書きで定義済みの id (static-* など) は上書きしない。
        // ただし limit がスナップショットと食い違う場合はユーザーに見える形で
        // 報告する (手書き値「だけ」が live から腐ると他クライアント vs
        // opencode で context window の表示が分かれる。
        // 2026-11-10: static-thrifty の limit が 65536/32768 のまま残り、
        // 実値 (1000000/131072) と大きく乖離していた実績あり)。
        const existing = record.models.get(combo.id) as ModelRecord | undefined;
        if (existing) {
          const oldCtx = existing?.limit?.context;
          const oldOut = existing?.limit?.output;
          const newCtx = combo.contextWindow ?? undefined;
          const newOut = combo.maxTokens ?? undefined;
          if (
            (newCtx && oldCtx && oldCtx !== newCtx) ||
            (newOut && oldOut && oldOut !== newOut)
          ) {
            log(
              `stale limit for ${combo.id}: config={context:${oldCtx},output:${oldOut}} ` +
                `!= snapshot={context:${newCtx},output:${newOut}}; ` +
                `fix ${comboFile()} by hand`,
            );
          }
          continue;
        }
        const limit: Record<string, number> = {};
        if (combo.contextWindow) limit.context = combo.contextWindow;
        if (combo.maxTokens) limit.output = combo.maxTokens;
        const cost = costs[combo.id];
        if (cost) withCost += 1;
        try {
          draft.update(PROVIDER_ID, combo.id, (model: any) => {
            model.name = combo.name ?? combo.id;
            if (Object.keys(limit).length > 0) {
              model.limit = { ...(model.limit ?? {}), ...limit };
            }
            if (cost) {
              model.cost = [
                {
                  input: cost.input,
                  output: cost.output,
                  cache: {
                    read: cost.cacheRead ?? 0,
                    write: cost.cacheWrite ?? 0,
                  },
                },
              ];
            }
            model.capabilities = {
              ...(model.capabilities ?? {}),
              tools: true,
              input: model.capabilities?.input ?? ["text"],
              output: model.capabilities?.output ?? ["text"],
            };
          });
          added.push(combo.id);
        } catch (error) {
          log(`failed to add combo ${combo.id}: ${String(error)}`);
        }
      }
      if (added.length > 0) {
        log(
          `omniroute combos registered (${combos.length} combos, ${added.length} new, ${withCost} with cost)` +
            (costSource ? `; cost source ${costSource}` : ""),
        );
      }
    });
  },
};
