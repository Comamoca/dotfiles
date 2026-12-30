# OmniRoute deepinfra context_length 上書き (workaround)

deepinfra のモデルが OmniRoute 上で一律 128k コンテキスト扱いになる問題の
原因と対処。2026-11-07 実測・適用。

## 原因

- DeepInfra の API は正しい値を返す
  (`GET https://api.deepinfra.com/v1/openai/models` →
  `deepseek-ai/DeepSeek-V4-Flash` の `metadata.context_length: 1048576`)。
- OmniRoute (3.8.52) の `deepinfra` プロバイダ登録に per-model
  `contextLength` が無く、`deepinfra/deepseek-ai/*` 全 DeepSeek
  (V3 系の 163840 を含む) がジェネリック既定 **128000** に
  フォールバックする (`open-sse/services/contextManager.ts` の
  generic default。Qwen3.6 / GLM-5.2 / Kimi-K3 も同根、
  gpt-oss は逆に 400000 と膨張していた)。
- コンボの `context_length` は **combo-min** (メンバー最小値 / LCD)
  で計算されるため、deepinfra メンバーを 1 つでも含むコンボは
  1M でも 128k 扱いになる (クライアントで ~126k と見えた)。
- 類似 issue: #3202 (OpenRouter 全モデル同症状、#3207 で修正済)、
  #13922 / #14417 (deepseek-flash)、#4184 (theoldllm)、
  #15207 (combo 公開値と強制値)。**deepinfra 向けの修正は未出**。

## workaround の内容

OmniRoute の `model_context_overrides` テーブルに
`source='manual'` で per-model の実値を INSERT する
(#15207 記載の公認ワークアラウンド。guardrail 上は
`source=target` として有効になる)。

- 対象: omniroute `/v1/models` の `owned_by=deepinfra` かつ
  上流 `metadata.tags` に `chat` を持ち、値が一致しないモデル
  (非 chat: 埋め込み / 画像生成 / TTS / ASR / ルーラーは触らない)。
- 適用済み行数: 92 行 (provider='deepinfra')。
- DB はコンテナ内 `/app/data/storage.sqlite` (永続 volume)。
  書き込みはコンテナ内 node + better-sqlite3 を使用:

  ```sh
  docker exec -w /app omniroute node -e '
  const db = require("better-sqlite3")("/app/data/storage.sqlite", {timeout: 10000});
  db.pragma("busy_timeout = 10000");
  const rows = JSON.parse(require("fs").readFileSync("/tmp/overrides.json", "utf8"));
  const ins = db.prepare(
    "INSERT OR REPLACE INTO model_context_overrides " +
    "(provider, model_id, real_context, source, refreshed_at) " +
    "VALUES (?, ?, ?, ?, datetime(''now''))");
  const tx = db.transaction(list => { for (const r of list) ins.run(r.provider, r.modelId, r.realContext); });
  tx(rows);
  console.log(db.prepare("SELECT COUNT(*) c FROM model_context_overrides").get());
  '
  ```

  `overrides.json` は `[{provider, modelId, realContext}]` の配列。
  生成方法は「差分の取り方」参照。

## 差分の取り方 (上流が変わったときの再実行手順)

1. 上流と現在値を取得:

   ```sh
   curl -s "https://api.deepinfra.com/v1/openai/models" -o /tmp/di_full.json
   KEY=$(~/.bin/scripts/omniroute-api-key)
   curl -s -H "Authorization: Bearer $KEY" http://127.0.0.1:20128/v1/models > /tmp/om_models.json
   ```

2. jq で差分行を作る要点:
   `owned_by=="deepinfra"` の行を `id` から provider 以降を取り出し、
   上流の `metadata.context_length` と比較 → 一致しないものだけ
   `{provider:"deepinfra", modelId:<上流の id>, realContext:<上流値>}`。
3. `docker cp /tmp/overrides.json omniroute:/tmp/` して上の node で INSERT。
4. 撤去したい場合:

   ```sh
   docker exec -w /app omniroute node -e '
   const db = require("better-sqlite3")("/app/data/storage.sqlite");
   db.prepare("DELETE FROM model_context_overrides WHERE provider = ?").run("deepinfra");
   '
   ```

## 検証

- `/v1/models` で `deepinfra/deepseek-ai/DeepSeek-V4-Flash` が
  `context_length: 1048576`、`DeepSeek-V3.2` が `163840` を返すこと。
  読み取りパスはキャッシュレス (`src/lib/db/modelContextOverrides.ts`)
  のため**サーバ再起動なしで反映される**。
- guardrail: 128k 超の入力を `deepinfra/deepseek-ai/DeepSeek-V4-Flash`
  に送って 400 (`limit 128000`) にならず 200 で転送されること
  (実送信 620k token で 200 を確認)。
- クライアントへの伝播: `bin/scripts/omniroute-combos/omniroute-combos --check`
  → stale なら実行して適用。vix は静的カタログを daemon 起動時だけ読むので
  `systemctl --user restart vixd` を忘れない。

## 注意

- OmniRoute の自動 reconciler (Feature-5004, `source='auto:discovery'`)
  が将来同じテーブルに書く可能性がある。auto:discovery の値は上流
  discovery 由来なので、その値が実値なら上書きされても問題ない。
- この workaround は OmniRoute 側の穴埋め。根本修正
  (provider レジストリへの per-model `contextLength` 追加) が
  上流に入ったら撤去してよい。
