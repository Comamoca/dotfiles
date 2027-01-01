---
name: dotfiles-agent-clients
description: Comamoca/dotfiles で AI エージェントのクライアント設定を変える前に読む。oh-my-openagent (config/omo/omo.jsonc) のモデル変更、DeepSeek Harness (dsh) の権限モード、omniroute-combos が生成する opencode / vix / droid / jcode のモデル一覧 (手で編集してはいけない)、jcode の C-y fallback (fallback_switch) の決まり方を扱う。
---

# エージェントのクライアント設定

## oh-my-openagent (opencode) Configuration

- **The active oh-my-openagent config is `~/.omo/omo.jsonc`**, sourced from
  `config/omo/omo.jsonc` in this repo. `~/.omo/omo.jsonc` is an out-of-store
  symlink, so edits apply without `home-manager switch`.
- The legacy `~/.config/opencode/oh-my-opencode.json` (sourced from
  `config/opencode/oh-my-opencode.json`) predates the 2026-07 opencode config
  unification and has been removed from both places. **Do not recreate it for
  model changes** — edit `config/omo/omo.jsonc` instead, otherwise changes will
  not take effect.
- Agent models are overridden per-harness under the `"[opencode]"` section of
  `omo.jsonc`. `agents.<name>.model` sets the primary model; `fallback_models`
  is only the runtime failover chain and does **not** determine the primary
  model.
- Model changes require restarting opencode (new session) to take effect.

## DeepSeek Harness (dsh) Permission Mode

dsh has **no `--yolo` CLI flag**. Sandbox mode and approval policy are derived
only from the `DSH_PERMISSION_MODE` environment variable in
`@deepseek-ai/dsh-base/cordis.patch.yml`:

| `DSH_PERMISSION_MODE` | sandbox              | approval | meaning   |
| --------------------- | -------------------- | -------- | --------- |
| unset                 | `workspace-write`    | `ask`    | default   |
| `read-only`           | `read-only`          | `ask`    | read-only |
| `danger-full-access`  | `danger-full-access` | `never`  | yolo      |

- **Always yolo**: `dsh-web` (`systemd.user.services.dsh-web` in `home.nix`) and
  the `dty` fish abbreviation export `DSH_PERMISSION_MODE=danger-full-access`.
  The Web instance is reachable via the `dsh.comamoca.dev` Cloudflare Tunnel, so
  it is effectively an unauthenticated-by-policy, fully privileged shell.
- Plain `dsh tui` (abbrev `dt`) keeps the defaults.
- Mid-session switching uses `/permission danger-full-access`; that changes only
  the current session, not the default for new ones.
- An explicit `sandbox-policy.mode` / `approval.policy` in a profile's
  `cordis.patch.yml` wins over the environment variable (the profile layer is
  applied after the bundle layer).

## OmniRoute Model Lists (opencode / vix / droid / jcode)

- **dsh is no longer a combo consumer.** Every `~/.dsh/profiles/*/cordis.patch.yml`
  points its `omniroute` provider at the weave-os router
  (`http://127.0.0.1:18080/v1`, `apiKeyEnv: WEAVE_ROUTER_KEY`) and lists the
  `ROUTER_MODEL_ID_MAP` catalogue IDs (`weave-os.nix`) **statically by hand**;
  no profile uses `models: !!js`. `config/dsh/omniroute-provider.yml` is the
  reference copy (see `docs/weave-router.md`). The generator still writes
  `~/.dsh/omniroute-combos.json`, but nothing reads it. The dsh profiles are not
  managed by Nix, so edit each profile's `cordis.patch.yml` directly.
- **Do not hand-edit model lists** in `~/.config/opencode/opencode.json`
  (`provider.omniroute.models`), in `~/.vix/providers.json` (the omniroute
  provider's `models` array), or in `~/.factory/settings.json` (the
  `customModels` entries whose `baseUrl` is the omniroute one) to add a combo.
  Combos are generated from OmniRoute's `GET /v1/models` by
  `bin/scripts/omniroute-combos/omniroute-combos` and consumed by
  `config/opencode/plugins/omniroute-combos.ts` (opencode), the marker block in
  `~/.jcode/config.toml`, the omniroute `models` array in
  `~/.vix/providers.json` (vix; everything else in that file — provider
  registration, `auth_logins`, other providers — is hand-maintained and the
  generator never touches it), and the omniroute `customModels` entries in
  `~/.factory/settings.json` (droid; other keys like `theme` and the user's own
  custom models — those with a different `baseUrl` — are hand-maintained and the
  generator never touches them: an omniroute entry whose `baseUrl` is edited by
  hand stops matching and becomes a protected user entry).
- The generator runs from `omniroute-combos.timer` (`omniroute.nix`). Run
  `omniroute-combos --check` to see whether the client lists are stale.
- `review` combo は takt の `rate_limit_fallback.switch_chain` 用。Claude の
  5 時間枠が尽きたときの退避先で、`~/.takt/config.yaml` から
  `provider: opencode` / `model: omniroute/review` で参照する (2026-12-31 追加)。
  中身は opencode-go / codex / ollama-cloud の reasoning 系を priority 順で
  並べたもの。fallback のトリガが Claude なので claude / anthropic は入れない。
  deepinfra はクレジット切れ、fireworks は deepseek 系が上流 404 で入れていない
  (codex は ChatGPT アカウントで使える gpt-6-luna / gpt-5.6-luna のみ。
  gpt-6.1-sol 等は 400 model not supported になる)。コンボの実体は
  OmniRoute の DB 側 (`/api/combos`) にあり、dotfiles には無い。
- opencode 2.x のプラグインは `export default { id, setup(ctx) }` が必須
  (v1 の `export const Plugin = async ({ client }) => ({ config })` 形式は
  "Plugin must export a default definition" でロードに失敗する。2026-12-31 に
  `omniroute-combos.ts` を v2 へ移植済み。`btw.ts` / `weave-key.ts` /
  `herdr-agent-state.js` はまだ v1 形式で失敗し続けている)。v2 の provider
  設定には v1 の `options.apiKey` に相当する場所が無いので、
  `omniroute-combos.ts` は `ctx.provider.transform` で
  `headers.Authorization` に鍵を注入し、`ctx.model.transform` で combo を
  catalog へ足す。この 2 つが効かないと opencode から OmniRoute は 401 に
  なる (opencode は `OMNIROUTE_API_KEY` 環境変数も `{env:...}` 補間も
  provider の apiKey には使わない)。
- vix (0.6.1, source-verified): model _selection_ is prefix-based
  (`Registry.ParseModel`), and the Models tab (F3) live-discovers `local: true`
  providers via `GET {base}/models` (`internal/daemon/local_providers.go`) —
  combos were already selectable there (omniroute is `local: true`). What the
  static `models` array actually feeds is **auto-compaction**:
  `maybeAutoCompact` reads `Registry.ContextWindow(model)`, which consults only
  the static catalogue (`internal/daemon/thread.go`,
  `internal/providers/registry.go`) — an uncatalogued model silently disables
  auto-compaction, and a stale window (the hand-written 200000 vs the real
  1050000) fires the threshold ~5x early. The generator therefore distributes
  live context windows per combo; because the registry is read only at daemon
  startup (no hot reload), an update takes effect after
  `systemctl --user restart vixd`. A missing, corrupt, or omniroute-less
  `providers.json` makes the generator skip vix with a stderr note instead of
  failing the other clients.
- droid (Factory CLI, `llm-agents.droid`): custom models live in the
  `customModels` array of `~/.factory/settings.json` (BYOK, docs.factory.ai →
  Custom Models). The generator owns only the entries whose `baseUrl` is the
  omniroute one; when the file (or the `customModels` key) is missing it creates
  a minimal `{"customModels": [...]}` settings.json and droid adds its own keys
  around it. Credentials go through `apiKeyHelper` pointing at
  `~/.bin/scripts/omniroute-api-key` (deployed in `omniroute.nix`), which reads
  the sops-rendered `/run/user/1000/omniroute.env` — dsh-style
  `OMNIROUTE_API_KEY` shell export is **not** required, and no static key is
  ever written to settings.json. Entries are
  `provider: "generic-chat-completion-api"` (OpenAI Chat Completions) with
  `maxContextLimit` / `maxOutputTokens` from the combo's live context window /
  max output tokens (missing when the snapshot has none, e.g. `auto/noctx`).
  `static-thrifty` is kept even if the combo disappears (same rule as jcode's
  `$fixed`). droid reads settings.json per model resolution, so updates apply
  without a daemon restart.
- The generator writes the **home layer** (`~/.vix/providers.json`), which is
  the only layer every consumer sees: the systemd `vixd` runs with
  `WorkingDirectory=$HOME`, so its provider registry is home-only (`NewVixPaths`
  layers `[home, cwd/.vix]`, later wins — source-verified). The `vix` client
  (and an auto-spawned daemon, which inherits the client's cwd) additionally
  overlays `<workdir>/.vix/providers.json`; a project-level omniroute entry with
  its own `models` array would replace the home one wholesale for that process
  (`mergeProvider`), so do not put omniroute `models` in a project
  `.vix/providers.json` — it would fight the generator.
- If you reintroduce a `!!js` expression in a dsh patch: dsh evaluates `!!js`
  with `new Function(... "with(ctx) { eval(expr) }")` under YAML
  `JSON_SCHEMA`: no `require` (use `process.getBuiltinModule`), no object
  literals, and no colon-followed-by-space inside the expression.

## jcode の Ollama / Ollama Cloud モデル

jcode のモデルピッカーには 2 つの Ollama 欄が出る。中身の出どころが違う。

- **Ollama (ローカル)**: `http://localhost:11434/v1/models` の一覧がそのまま出る。
  `:cloud` 付きのモデルはローカル daemon が ollama.com へ中継する別名。
  ollama.com 側で引退すると **410 Gone** を返し、jcode は
  「`ollama serve` を確認して `ollama pull` しろ」という的外れなヒントを出す。
  直し方は `ollama rm <model>` で別名を消し、エラー本文が示す後継を
  `ollama pull <model>:cloud` で入れ直す。2026-12-31 に
  `kimi-k2.5:cloud` / `deepseek-v4-flash:cloud` / `gemini-3-flash-preview:latest`
  を削除し、`glm-5.3-flash:cloud` を入れた。
- **ollama-cloud (直結)**: `~/.jcode/config.toml` の `[providers.ollama-cloud]`
  (`base_url = https://ollama.com/v1`)。ピッカーに出るのは静的 `models` と
  カタログの和集合。現行 id と context window は次で取れる。

  ```sh
  curl -s -H "Authorization: Bearer $OLLAMA_API_KEY" https://ollama.com/v1/models \
    | jq -r '.models[] | [.slug, (.context_window|tostring)] | @tsv'
  ```

  2026-12-31 時点で `deepseek-v4.1-flash` / `glm-5.3-flash` / `glm-5.4` /
  `kimi-k3.2-flash` (各 1048576) と `kimi-k2.7-code` (262144) を登録済み。
  CLI からこのプロファイルを使うには `-p` ではなく
  `jcode run --provider-profile ollama-cloud -m <id> '...'`。
- `--provider` に `ollama-cloud` は渡せない (`ollama` だけが組み込み値)。
  `jcode provider-doctor ollama-cloud` も「未知の openai-compatible」で
  落ちる。検証は `jcode run --provider-profile` か実セッションで行う。

## jcode の failover が別プロバイダの古いエラーで発火する

共有デーモンの env に `JCODE_ACTIVE_PROVIDER=openrouter` (Fireworks ピン) が
残っていると、ollama-cloud など別プロバイダのモデルを選んでも、直前の
Fireworks 429 を理由に failover が走ってターンが失敗する。実際には
ollama.com へのリクエストは 1 度も送られない (`22:12` のログで確認)。
ピンの消し方は `docs/jcode-default-model.md` の
`jcode server reload --force`。

## jcode の C-y fallback (`fallback_switch`) の決まり方

- `keybindings.fallback_switch` (既定 `ctrl+y`) は「エラー後の fallback offer を
  受けて resend する」キー。offer は例えば
  `↪ Press Ctrl+Y to switch to deepseek-v4.1-flash via api key (opencode-go-deepseek) and resend.`
- **fallback 先のモデルを指定する設定キーは無い** (`[provider]` に fallback model の
  項目は無い)。候補は `~/.jcode/account-pool.json` の auto-switch pool のメンバーで、
  その中の経路を jcode が `rank_fallback_routes` (安い経路を優先) で選ぶ。
  プロバイダの既定モデルや直前に使ったモデルではない。
- 実測 (2027-01-01、Claude が usage exhausted の状態で offer を再現):
  - pool `["claude:claude-1","ollama"]` → `qwen2.5-coder:1.5b (Ollama)`
  - pool `["claude:claude-1","opencode-go"]` → `gpt-5.6-luna (OpenCode Go)`
    (組み込みの opencode-go を pool に入れても最安のモデルが勝ち、
    deepseek-v4.1-flash にはならない)
  - pool `["claude:claude-1"]` → `gpt-5.6-pro[web] via chatgpt-web (OpenAI)`
- 特定モデルに固定するには、そのモデルだけを露出する named provider profile を作って
  pool に入れる。`~/.jcode/config.toml` の `[providers.opencode-go-deepseek]` が
  opencode-go の deepseek-v4.1-flash 用 (`base_url = https://opencode.ai/zen/go/v1`、
  `api_key_env = OPENCODE_GO_API_KEY`、`models = [deepseek-v4.1-flash]`、
  `model_catalog = false`)。pool は
  `members: ["claude:claude-1","opencode-go-deepseek","ollama"]` と
  `priorities: {"claude:claude-1":0,"opencode-go-deepseek":1,"ollama":2}` で、
  これで offer が deepseek-v4.1-flash になる (ollama はより下位なので選ばれない)。
- 確認方法: 別端末で `tmux -L jcodetest new-session -d -s t -x 200 -y 50 jcode` を
  立て、`hi` を送って `↪ Press Ctrl+Y to switch to ...` を読む。Claude が
  usage exhausted なら消費なしで offer だけ再現できる。offer はクライアントが
  pool を読み直すので、`account-pool.json` の変更は新規クライアントから効く。

## jcode の計画 → 実装フロー

jcode で高性能モデルに実装計画を立てさせ、安価なモデルで実装する 2 段階の流れは
スキル `/jcode-plan-implement <タスク>` (jcode の会話内。高性能モデルが計画し、
安価モデルの swarm ワーカーが実装する) と、シェル版 `jcode-plan-implement`
コマンド (headless 版) がある (`docs/jcode-plan-implement.md`、skill
`jcode-plan-implement`)。会話内のほうは `~/.jcode/config.toml` の `[agents]` に
`swarm_model_selection = true` と `swarm_model_allowlist` (route の完全一致) が
要る。変更はデーモンが検知して読み直すので reload は要らない。
シェル版の planner は未指定なら jcode の
`[provider] default_model` をそのまま使う。implementer の既定は
`omniroute:auto/coding:cheap` (2026-12-31 に、直の Fireworks は月間上限、weave は
昇格先の cooling down で失敗したため)。
