# AI-DLC and Spec-Driven Development

Kiro-style Spec Driven Development implementation on AI-DLC (AI Development Life
Cycle)

## Project Context

### Paths

- Steering: `.kiro/steering/`
- Specs: `.kiro/specs/`

### Current Environment

- **Desktop**: [niri](https://github.com/YaLTeR/niri) (Wayland compositor)
- **Second session**: [ShojiWM](https://github.com/bea4dev/ShojiWM) with DMS
  as the shell and niri-compatible key bindings / scrollable column tiling,
  selectable in SDDM as "ShojiWM (systemd)". niri stays the default session.
  See "ShojiWM セッション" below.
- Hyprland and Sway are retired. Their configuration files have been deleted and
  neither compositor is enabled in the NixOS or home-manager configuration. Do
  not reintroduce them or assume either is available on this machine.

### Steering vs Specification

**Steering** (`.kiro/steering/`) - Guide AI with project-wide rules and context
**Specs** (`.kiro/specs/`) - Formalize development process for individual
features

### Active Specifications

- Check `.kiro/specs/` for active specifications
- Use `/kiro:spec-status [feature-name]` to check progress

## Development Guidelines

- Think in English, generate responses in Japanese. All Markdown content written
  to project files (e.g., requirements.md, design.md, tasks.md, research.md,
  validation reports) MUST be written in the target language configured for this
  specification (see spec.json.language).

## Minimal Workflow

- Phase 0 (optional): `/kiro:steering`, `/kiro:steering-custom`
- Phase 1 (Specification):
  - `/kiro:spec-init "description"`
  - `/kiro:spec-requirements {feature}`
  - `/kiro:validate-gap {feature}` (optional: for existing codebase)
  - `/kiro:spec-design {feature} [-y]`
  - `/kiro:validate-design {feature}` (optional: design review)
  - `/kiro:spec-tasks {feature} [-y]`
- Phase 2 (Implementation): `/kiro:spec-impl {feature} [tasks]`
  - `/kiro:validate-impl {feature}` (optional: after implementation)
- Progress check: `/kiro:spec-status {feature}` (use anytime)

## Development Rules

- 3-phase approval workflow: Requirements → Design → Tasks → Implementation
- Human review required each phase; use `-y` only for intentional fast-track
- Keep steering current and verify alignment with `/kiro:spec-status`
- Follow the user's instructions precisely, and within that scope act
  autonomously: gather the necessary context and complete the requested work
  end-to-end in this run, asking questions only when essential information is
  missing or the instructions are critically ambiguous.

## Steering Configuration

- Load entire `.kiro/steering/` as project memory
- Default files: `product.md`, `tech.md`, `structure.md`
- Custom files are supported (managed via `/kiro:steering-custom`)

## Project-Specific Tooling Rules

### oh-my-openagent (opencode) Configuration

- **The active oh-my-openagent config is `~/.omo/omo.jsonc`**, sourced from
  `config/omo/omo.jsonc` in this repo. `~/.omo/omo.jsonc` is an out-of-store
  symlink, so edits apply without `home-manager switch`.
- The legacy `~/.config/opencode/oh-my-opencode.json` (sourced from
  `config/opencode/oh-my-opencode.json`) predates the 2026-07 opencode config
  unification. **Do not edit it for model changes** — edit
  `config/omo/omo.jsonc` instead, otherwise changes will not take effect.
- Agent models are overridden per-harness under the `"[opencode]"` section of
  `omo.jsonc`. `agents.<name>.model` sets the primary model; `fallback_models`
  is only the runtime failover chain and does **not** determine the primary
  model.
- Model changes require restarting opencode (new session) to take effect.

### DeepSeek Harness (dsh) Permission Mode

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

### OmniRoute Model Lists (opencode / vix / droid / jcode)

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

### DMS (DankMaterialShell) + niri の自動生成 kdl

- `config/niri/` は `mkOutOfStoreSymlink` で `~/.config/niri`
  にリンクしている。DMS は `~/.config/niri/dms/*.kdl`（= リポジトリの
  `config/niri/dms/`、トラッキング済み）を 自動生成する。ヘッダに `DO NOT EDIT`
  がある通り手で編集しても上書きされる。 連鎖は `~/.config/niri` →
  `/nix/store/<hash>-home-manager-files/.config/niri` →
  `/nix/store/<hash>-hm_niri` → **リポジトリの `config/niri/`
  ディレクトリ**（最後の 1 段が ディレクトリ symlink）。つまり store は
  read-only ではなく、DMS の `cp` / `touch` は
  リポジトリの作業ツリーに直接落ちる（`test -w ~/.config/niri/dms`
  が真、`readlink -f` がリポジトリを返す）。そのため DMS の `.backup<epoch>`
  もリポジトリ側に出る。 `config.kdl.backup` と `config.kdl.backup1789124269`
  は過去に生成されたまま **git 追跡されている**ので、`git status`
  には出てこない。
- `config/niri/config.kdl` 末尾の include ブロックは**必須**。niri が
  `dms/*.kdl` を 読まないと `ConfigLoaded` が発火せず、DMS の
  `FrameTransitionState` が
  「レイアウト適用待ち」のままラッチして、通常バーの代わりに画面全周の角丸フレームを
  描画し続ける。削除・整理しないこと。
- `dms/input.kdl` `binds.kdl` `outputs.kdl` `cursor.kdl` は意図的に include
  しない。 公式仕様では include
  した設定は「それより前に書かれた設定を上書きする」ため、 config.kdl 末尾の
  include ブロックに入れると DMS 生成値が `config.kdl` の `input` / `cursor` /
  `outputs` / `binds` を上書きしてしまう。**エラーにはならず
  黙って上書きされる**（26.04 で実測: 4 本とも include しても
  `config is valid`）。
- niri の `include` は glob 非対応（`include "dms/*.kdl"` は exit
  1、`optional=true` 付きなら `optional include not found: ".../dms/*.kdl"` の
  WARN だけで exit 0 = `*` はリテラル文字として扱われる）。パスは `config.kdl`
  からの相対、または絶対で 1 ファイルずつ書く。宣言は niri 26.04 で実測した 5 本
  （`colors` `alttab` `windowrules` `wpblur` `layout`）で固定。
- include のネストは **9 段まで**。10 段で
  `reached the recursion limit; includes cannot be 10 levels deep` になり、
  `niri validate` は exit 1（26.04 実測: 9 段は exit 0、10 段と 20 段は失敗）。
  現構成は 1 段なので余裕があるが、include
  を連鎖させる仕組みを足すときは注意する。
- すべての include に `optional=true`
  を付けている。`include "x.kdl" optional=true` はファイル欠落時
  `optional include not found` の WARN を出して続行する（niri 26.04
  で確認）。これが無いと 1 ファイル欠落で `niri validate` が exit 1 になり
  **設定全体**が parse error になる。include を足すときは `optional=true`
  を忘れない。 optional でも補間先の内容が壊れていれば
  `failed to parse included config` で
  エラーになるため、生成ミスの検出は効いたまま。欠落した optional ファイルも
  watch 対象なので、後から生成されれば自動 reload される。 仕様:
  https://niri-wm.github.io/niri/Configuration:-Include.html
  （`Since: 26.04`）。 ドキュメント表記は `include optional=true "x.kdl"`
  だが、KDL として正しい `include "x.kdl" optional=true`
  でも同じように動く（実測）。
- `optional` は **boolean
  プロパティ必須**。`include "x.kdl" optional`（値なし）は
  `identifiers cannot be used as arguments`、`optional="true"`（文字列）は
  `expected boolean scalar, found string` でどちらもエラー（26.04 実測）。
  `optional=false` は通常 include と同じ扱い。
- optional が許すのは「ファイルが無い」場合だけ。ディレクトリを指すと
  `Is a directory (os error 21)` でエラーになる。
- 相対パスは **その include を書いたファイルのディレクトリ**基準で解決される
  （realpath 基準でも cwd 基準でもない）。ネストした include も同じ規則
  （`a.kdl` が `include "b.kdl"` と書けば `a.kdl` と同じディレクトリの `b.kdl`
  を読む）。 `~/.config/niri` ディレクトリごと symlink
  している現構成なら問題ないが、 `config.kdl` だけを別ディレクトリへ symlink
  すると include が壊れるので、 ファイル単体の symlink 化はしない。
- 起動時に設定が壊れていると niri は WARN
  を出して**デフォルト設定で起動を続ける** （プロセスは落ちない）。reload
  時は旧設定を維持したまま同じ WARN を出す。
- `include` はトップレベル専用。ブロック内に書くと
  `unexpected node \`include\``。
- 自己 include・相互 include は `recursive include (file includes itself)`
  でエラーに なる（ハングしない）。パスは trim
  されないので末尾スペースは別ファイル扱い。
- 自分自身を指す symlink を include すると
  `Too many levels of symbolic links
  (os error 40)` でエラー（`optional`
  では救えない）。壊れた symlink（リンク先が 存在しない）は ENOENT なので
  optional で WARN 済み、と挙動が分かれる。
- optional が救えるのは ENOENT だけ。権限エラーは
  `Permission denied (os error 13)`、 非 UTF-8 は
  `stream did not contain valid UTF-8` でどちらもエラーになる。
  空ファイル・コメントのみ・CRLF 改行は valid。
- 欠落ディレクトリや壊れた symlink を指す場合も ENOENT なので optional で WARN
  済み。 rename による原子的置換や「削除 → 再作成」でも reload される（DMS
  の書き方に追随できる）。
- gaps は DMS の `niriLayoutGapsOverride` が制御する。`-2` = Off で layout.kdl
  に `gaps` を書かず `config.kdl` の値が有効。`0` 以上だと `gaps N`
  で上書きされる。 `border` / `focus-ring` の幅は `niriLayoutBorderSize`
  由来（layout.kdl に反映）。
- 検証は `niri msg layers` に `dms:bar`
  が出ること、`dms ipc call settings set
  frameEnabled true/false` で
  `dms:frame` ⇄ `dms:bar` が入れ替わること。負値の設定は
  `dms ipc call settings set niriLayoutGapsOverride -- -2` のように `--`
  を挟む。

#### niri include のマージ仕様（26.04 実測）

- 単一セクション（`layout` `input` `cursor` `binds` `animations` など）は
  **プロパティ単位でマージ**され、後から現れた指定が勝つ（位置依存）。実測:
  `config.kdl` に `layout { gaps 0 }` を書いて末尾で include した `gaps 40`
  が勝ち （`layout.tile_size` の高さ 1306px）、2 行の順序を入れ替えると `gaps 0`
  が勝った （1390px）。指定しなかったプロパティは上書きされず残る（`merge_with`
  は `Some` のフィールドだけコピーする）。
- 同一ファイル内で同じ単一セクションを 2 回書くと `duplicate node`
  でエラーになる。 別ファイル（include
  先）ならエラーにならずマージされる。同じファイルを 2 回 include
  してもエラーにならない（重複検出は無く、単に 2 回評価されて後勝ち）。
  違うファイルから同じプロパティ（例 `layout { gaps }`）を与えても同様に exit 0
  で、 後に include した方が勝つ。**include の重複は niri
  では検出できない**ので、 気付くには `grep -n '^include'`
  で一覧を目視するしかない。
- **`output` だけは例外**。multipart として `Vec` に積まれ、検索が
  `Outputs::find`（`iter().find()`）なので
  **最初にマッチしたブロックだけが有効**で マージされない。実測:
  `output "winit" { scale 4.0 }` の次に `output "winit" { position x=30 y=40 }`
  を書くと scale=4.0、position は既定の 0,0。 同一ファイル内の重複も許容され、2
  個目以降は黙って無視される。したがって `output` の設定は 1
  か所にまとめ、include より前に置く。 `window-rule` `workspace`
  `spawn-at-startup` も multipart だが、こちらは全件が 適用され、include
  の位置が評価順になる。
- `binds` は「新しい定義が競合する既存定義を置き換える」実装なので、include を
  後ろに置くと include 側の bind が勝つ。だから `dms/binds.kdl` は include
  しない。
- `layout` の `border` / `focus-ring` は `off` と `on` が独立したフラグで、
  `off |= part.off`、`on` が来たら `off = false` という単調なマージ。include
  先の `layout { border { width 4 } }` は `off` も `on` も書かないので、こちらの
  `border { off }` は保持される（border は描かれない。focus-ring
  は別セクションなので `width 4` のリングはそのまま出る）。なお
  `layout { border {} }` が border
  を有効化するのは最上位ファイル（`recursion == 0`）だけで、include 先では
  その特別扱いが効かない。
- 前段の「include
  した設定はそれより前の設定を上書きする」は単一セクションの話で、 `output`
  には当てはまらない。混同しないこと。

#### DMS の include 自動修復（`ConfigInclude.fix()`）の危険

- DMS 設定 UI は `dms config resolve-include niri <kind>.kdl`（Go 側）の結果で
  `included` を判定し、欠けている kind があるとバナーを出す。kind は 6 個
  （`outputs` `layout` `input` `windowrules` `cursor` `binds`）。2026-10
  時点の実測は `layout` と `windowrules` が `true`、`outputs` `input` `cursor`
  `binds` が `false`。 DMS が生成する 9 kind（上記 + `colors` `alttab`
  `wpblur`）で現在の値を引くと `alttab` `colors` `layout` `windowrules` `wpblur`
  が `included:true`、 `binds` `cursor` `input` `outputs` が `included:false`（=
  意図通り）。 このコマンドは 1 行
  JSON（`{"exists":true,"included":true}`）を返すので
  スクリプトからも判定できる。**`exists:true` でも `included:false` なら設定は
  効いていない**（`dms/input.kdl` は DMS に書かれても include
  していないので無効）。
- バナーの「fix」を押すと `ConfigInclude.fix()` が
  `Common/ConfigIncludeResolve.js` の repair script を `sh -c` で実行し、
  `config.kdl` を `.backup<epoch>` に `cp` したうえで **include
  行をファイル末尾に 追記**する（`mkdir -p dms` と `touch dms/*.kdl`
  も同時に行う）。
- 追記される行は `include "dms/<name>.kdl"` で、**`optional=true` が付かない**。
  我々の手書き行と違い、対応する `dms/*.kdl` が後で消えると `niri validate` が
  exit 1 になり設定全体が parse error になる（niri
  はデフォルト設定で起動を続ける）。
- 追記前の重複判定は「コメント行を除いた本文に `include.*"dms/<name>.kdl"`
  があるか」 の grep。我々の `include "dms/layout.kdl" optional=true`
  も一致するので `layout` と `windowrules` は追記されない。残り 4
  本が追記される。
- `// DMS Include Configs` のバナー行が付くのは「`dms/` への include が 1
  本も無い」 ときだけ。既に 5 本あるのでバナーは付かず、**末尾に 4
  行だけ静かに増える**。 そのため diff を見るまで追記に気付きにくい。
- 末尾追記 = 後勝ちなので、追記された `dms/input.kdl` などの値が `config.kdl` の
  `input` / `cursor` を黙って上書きする。後勝ちのマージ順自体は `layout.gaps` で
  実測済み。`dms/input.kdl` は `mouse.accel-speed 0.0` と
  `touchpad.accel-speed 0.0` を書くので、末尾に追記されると `config.kdl` の
  `0.5` / `0.4` は `0.0` になる（accel-speed は IPC に出ないため値の変化は
  ファイルと実装から判断する）。エラーも通知も出ない。
- `binds` `cursor` `outputs` は現在 0 バイトなので追記されても実害は出ないが、
  DMS の設定 UI を触って値が書き込まれた時点で上書きが始まる。
- **結論: DMS の include バナーでは fix を押さない。** include は `config.kdl`
  の
  ブロックを唯一の正とする。追記された場合はその行を消して戻す（消すとバナーが
  再び出るだけで実害はない）。検出は
  `dms config resolve-include niri <kind>.kdl` （Go 側の実装）で、grep
  を使うのは repair script の重複判定だけ。

#### include とマージ仕様の再検証手順

- 検証用の config を手で書くときは KDL v2 の構文に注意。**1 行ブロックは不可**で
  `layout { gaps 3 }` は `found`}`, expected ...` で exit 1 になる。`}`
  の前に改行が 必要（`layout {\n    gaps 3\n}\n`）。include 先でこれをやると
  `failed to parse included config` になり、原因が include
  側に見えて紛らわしい。
- ネスト niri を `WAYLAND_DISPLAY=wayland-1 niri -c /tmp/x/config.kdl`
  で起動すると 次の空き socket 名（`wayland-2`）を取り、IPC は
  `niri.wayland-2.<pid>.sock` になる。 クライアントは
  `WAYLAND_DISPLAY=wayland-2` で接続する。起動ログの `IPC listening on:` 行から
  socket を特定できる。
- 設定の反映は `touch <config>`（`reload-config` action は 26.04
  に存在しない）。 反映は journal の `loaded config from` で確認する。
- `layout` の値は `foot` を `WAYLAND_DISPLAY=wayland-2` で起動し、
  `niri msg --json windows` の `layout.tile_size` で読める（gaps
  差が高さにそのまま出る）。
- `output` の scale / position は `niri msg --json outputs` で読める。ただし
  winit バックエンドは `transform` を反映しない（実測: `transform "90"`
  を書いても `Flipped180` のまま）ので、transform を観測値に使わない。

### ShojiWM セッション

- 構成: `shojiwm.nix`（`configuration.nix` から import）が上流の
  `inputs.shojiwm.nixosModules.default`（`programs.shojiwm`）を読み込む。設定は
  `config/shojiwm/`（`~/.config/shojiwm` へ out-of-store symlink、home.nix）。
  上流の既定の設定（`packages/config`）をコピーして、出力・入力・キー・起動
  プロセスをこのマシン向けに書き換えてある（`src/index.tsx` 冒頭のコメント）。
  編集は `Super+Shift+R`（または `shoji_wm --reload`）で反映され、switch は不要。
- シェルは niri と同じ DMS（`dms.service`、graphical-session.target から起動）。
  shoji-bar-4 は 2026-12-24 にやめて flake input も外した。DMS は ShojiWM を
  コンポジタとして認識しない（`CompositorService: No compositor detected`）ので、
  `index.tsx` の `systemd-session` が `DMS_FORCE_EXTWS=1` を systemd の環境に渡し、
  ext-workspace（`COMPOSITOR.workspace.configure`）でワークスペースを表示させる。
  セッションスクリプトが終了時にこの変数も消す（niri では DMS は niri の IPC を使う）。
- **DMS からのログアウトは `loginctl.terminate` に落ちる**（ShojiWM を認識しないため）。
  DMS の Go 側 loginctl マネージャは起動時に `XDG_SESSION_ID` からセッションを
  解決し、journal に `loginctl: using XDG_SESSION_ID=N` を出す。niri-session は
  `systemctl --user import-environment` でログインマネージャの環境を丸ごと
  取り込むので、user manager には前の niri セッションの `XDG_SESSION_ID` /
  `XDG_SESSION_PATH` / `XDG_VTNR` が残っている。ShojiWM の `systemd-session` は
  これら（`XDG_SESSION_ID` `XDG_SESSION_PATH` `XDG_SEAT` `XDG_SEAT_PATH`
  `XDG_VTNR` `XDG_SESSION_CLASS`）も `dbus-update-activation-environment --systemd`
  で渡し、セッションスクリプトが終了時に unset する。これを忘れると DMS は古い
  （すでに closing の）セッションを終了しに行き、ログアウトボタンが効かない
  （2026-12-26 実測: `XDG_SESSION_ID=9` のまま active な session 15 を
  終了できなかった）。既存セッションで手当てするときは
  `systemctl --user set-environment XDG_SESSION_ID=<active> ...` してから
  `systemctl --user restart dms.service`。確認は journal の
  `loginctl: using XDG_SESSION_ID=` と `loginctl list-sessions` の Active な
  ShojiWM セッション ID を見比べる。
- キーバインドは niri と同じ（`src/niri-binds.ts`、niri のアクション名ごとに
  対応を書いてある）。タイルは niri 風の横スクロールで、カラムへの縦積み
  （consume / expel、focus/move-window-up/down、高さの比率）は
  `src/window-manager.ts` の "dotfiles: niri 風カラム" に足した（上流に無い）。
  ワークスペースは最初からタイル（`Workspace.isTiled = true`、`Super+S` で
  上流のフローティングモード）。ホットリロードは前の状態を引き継ぐので、
  フローティングで保存されたワークスペースはフローティングのまま戻る。
  上流の `window-manager.ts` を取り込み直すときは `dotfiles:` の箇所を移植する。
- `Print` は DMS の screenshot UI（`dms screenshot`、既定は region 選択）を開く。
  ShojiWM は wlr-screencopy と wlr-layer-shell を持つので動く（2026-12-30 実測。
  選択レイヤーは `keyboard_interactivity=exclusive` で開き、Escape で取り消せる）。
  保存先・クリップボード・通知は DMS の設定（既定は
  `~/Pictures/Screenshots` とクリップボード）に従う。`Alt+Print`
  （niri の screenshot-window）は `dms screenshot window` が Hyprland / Mango /
  niri 専用で `window capture requires Hyprland, Mango, or niri` になるので、
  フォーカス中の窓の矩形を grim で撮る（`src/niri-binds.ts` の
  screenshot-window）。
- オーバービュー (niri と同じく全ワークスペースを縦に並べて引いた視点) は
  上流の既定の設定に含まれている。`src/overview.tsx` の `createOverview` を
  `index.tsx` が `COMPOSITOR.rendering.composition` の最初に見る
  (`OVERVIEW.compose(output) ?? WINDOW_SWITCHER.compose(output) ?? ...`)。
  上流のキーは `Super+O` だが、このマシンの niri は `Mod+O` を scratchpad に
  使っているので `Super+Shift+O` にしてある (`niri-binds.ts`)。4 本指スワイプ
  でも開く。窓を選んで `Return` / クリックで移動、`Escape` / もう一度
  `Super+Shift+O` / 窓の外をクリックで元の場所へ戻る。操作一覧は上流の
  `docs/docs/configuration/default-config.md` の Overview。
  検証はコントロールソケットのキー注入が使える:
  `shoji_wm --key "Super+Shift+O"` (入れ子なら `SHOJIWM_SOCKET` を入れ子の
  ソケット `/run/user/1000/shojiwm.wayland-2.sock` に向ける)。`--key` の
  1 文字キーは大文字だと `resolve_chord` が Shift を足すので、Shift 無しの
  バインドを試すときは小文字で書く (`Super+M` ではなく `Super+m`)。
  入れ子は実デスクトップに窓が出て、実際のマウス操作も拾ってしまう。画面に
  触れずに試すには、ヘッドレスの cage の中で入れ子を動かす
  (`WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 cage -- <スクリプト>`)。
  ポインタは入れ子の `WAYLAND_DISPLAY` に向けた `wlrctl pointer move <dx> <dy>`
  で動かせる。開閉はログの `input grab started` / `ended` で分かる。
- ホットコーナー: カーソルを画面の左上の角 (1px) に当てるとオーバービューが
  開き、もう一度当てると閉じる (niri の既定と同じ)。`overview.tsx` の
  `bindHotCorner` (`dotfiles:` の箇所、上流に無い) を `index.tsx` が呼ぶ。
  開くときは ShojiWM の `COMPOSITOR.pointer.bindHotCorner` を使うが、入力グラブ中
  (= オーバービュー表示中) はコンポジタが領域を判定しないので、閉じる側は
  `onPointerMotion` で判定している。全画面の窓の上とボタンを押している間は
  開かない。niri と違い、ドラッグ＆ドロップ中も開かない。
- オーバービューの窓の間隔は `overview.tsx` の `COLUMN_GAP` (横、画面幅に対する割合) と
  `STACK_GAP` (縦積み、画面上の px) で決める (`dotfiles:` の箇所)。
  タイルの隙間 (`TILE_GAP`) の縮小分に足す値で、
  ズームに応じて 0 になるので、閉じた後の実際の配置は変わらない。
  縦積みのカラムは、隣のワークスペースに届かないよう `STACK_GAP` を窓の数で分け合う。
  フローティングの窓は動かさない。
- オーバービューのワークスペースの外側には、画面に固定した壁紙をぼかして出す
  (`overview.tsx` の `blurredWallpaper`、`dotfiles:` の箇所、上流は単色)。
  ぼかしの強さと暗さは `BACKDROP` の `halvings` (1 増やすと倍ぼける) と `dim`。
  合成 API にはぼかしが無いので、壁紙のテクスチャを半分ずつ縮めてから戻している。
  端には反対側の色が回り込むので、`BACKDROP_BLEED` ぶん画面の外へはみ出させる。
  テクスチャは 1 つの合成で 64 枚までなので、`MAX_WINDOWS` をその分減らしてある。
- `Super+Shift+R`（リロード）と `Super+Shift+Q`（終了）は ShojiWM 本体が持つ
  キーで上書きできない。niri の `Mod+Shift+R`（switch-preset-window-height）は
  使えない。
- 入力イベントの外（IPC、タイマー、`await` の後）からの `window.focus()` は、
  ShojiWM のフォーカス横取り防止で拒否されることがある。ユーザーが選んだ窓には
  `focusOnRequest()` を使う（`niri-binds.ts` の Mod+W）。
- SDDM には「ShojiWM」（上流）と「ShojiWM (systemd)」（自前）の 2 つが出る。
  **使うのは「ShojiWM (systemd)」**。上流のセッションは
  `graphical-session.target` を起動も停止もしない。このマシンは `Linger=yes`
  なので、停止しないと user manager に古い `WAYLAND_DISPLAY` が残る。
- systemd 連携: `config/shojiwm/src/index.tsx` の `systemd-session` が
  アクティベーション環境（セッション識別子の `XDG_SESSION_ID` 等を含む）を
  渡してから `shojiwm-session.target`（home.nix、`BindsTo=graphical-session.target`）
  を start する。セッションスクリプト（`shojiwm.nix` の
  `shojiwm-systemd-session`）がコンポジタ終了後に target を stop し、ShojiWM が
  publish した変数（`activationEnvKeys`）を unset する。
- `niri-scratchpad-daemon.service` は `ConditionEnvironment=NIRI_SOCKET` で
  niri 専用にしてある。graphical-session.target 配下に niri 専用ユニットを
  足すときも同じ条件を付ける。
- **エージェントのシェルから `shoji_wm` を素で起動しない**（`--help` も
  コンポジタを起動する）。niri の上では入れ子（winit）で立ち上がり、実際の設定の
  起動プロセスが走る。古いビルドはさらに systemd のアクティベーション環境を
  入れ子の `WAYLAND_DISPLAY=wayland-2` / `XDG_CURRENT_DESKTOP=ShojiWM` で
  上書きした（2026-12-23 実測、手で niri の値に戻した）。今のビルドは入れ子だと
  `SHOJI_PUBLISH_ACTIVATION_ENV=off` を自分で入れて publish を止め、
  `index.tsx` はこの値を見てセッション用のプロセス（target の start、
  wlsunset）を起動しない。入れ子で試すときは次のように明示する。

  ```sh
  env -u SHOJIWM_SOCKET SHOJI_PUBLISH_ACTIVATION_ENV=off \
    HOME=/tmp/shoji-nested XDG_CONFIG_HOME=$HOME/.config XDG_STATE_HOME=/tmp/shoji-nested/state \
    timeout -s INT 20 shoji_wm --config ~/.config/shojiwm/src/index.tsx
  ```

  設定の読み込み失敗はログ（`$XDG_STATE_HOME/shoji_wm/logs/latest.log`）に
  `failed to preload TypeScript config` として出る。終了後は
  `/run/user/1000/{wayland-2,wayland-2.lock,shojiwm.wayland-2.sock,shojiwm-wayland-2.sock}`
  が残ることがある。`fuser` で誰も使っていないことを確かめてから消す。
  入れ子のときだけ IPC（`$XDG_RUNTIME_DIR/shojiwm-wayland-N.sock`、1 行 JSON）に
  `debug.windows`（窓の rect）、`debug.action {name, args}`（HybridWindowManager
  のメソッドを呼ぶ）、`debug.focus {appId}`（`focusOnRequest()`）が生える。
  キーを送らずに `niri-binds.ts` の操作を検証できる。入れ子の窓は IPC からの
  `focus()` が拒否されるので、先に `debug.focus` で全部の窓を「使った」扱いにする。
  ホットリロード後の入れ子では、描画し直すまで窓が WM に戻らないことがある
  （検証は入れ子を起動し直してから）。
- 型検査: `node_modules/shoji_wm`（activation が張るストアへのリンク、gitignore 済み）
  がある状態で、`tsc` を `jsx: react-jsx` / `jsxImportSource: shoji_wm` /
  `lib: [ES2022, DOM]` で `src/index.tsx` に掛ける（`nix run nixpkgs#typescript`）。
- 更新: 上流は 1 日に何度もコミットされる。`nix flake update shojiwm`
  で意図して上げ、ShojiWM (systemd) セッションで確認する。ビルドは nixbuild.net
  でも 30 分前後かかる（キャッシュなし、2026-12-23 実測）。
- **タブレット（Wacom Intuos S）は上流 ShojiWM では動かない**（2026-12-26 実測）。
  カーネル側は正常（`wacom` ドライバが `Wacom Intuos S Pen` =
  `/dev/input/eventN` と `Wacom Intuos S Pad` を作る）が、
  `src/shojiwm_lib/src/input.rs` の `process_input_event_inner` が
  `Keyboard` / `Pointer*` / `Gesture*` / `DeviceAdded` / `SwitchToggle` だけを
  match し、`_ => {}` で `TabletToolProximity` / `TabletToolAxis` /
  `TabletToolTip` / `TabletToolButton` を捨てる。`TabletSeatHandler` は
  実装してあるが seat にイベントが渡らず、`TabletManagerState` も作っていない
  ので `zwp_tablet_v2` の global 自体が出ていない。flake.lock の `2e04dd5` と
  上流 main の時点でも未対応。
- そのためこのリポジトリでは `pkgs/shojiwm/tablet-input.patch` を当てた
  パッケージを `shojiwm.nix` の `programs.shojiwm.package` で使っている。
  パッチは (1) `TabletManagerState::new` の登録、(2) `DeviceAdded` /
  `DeviceRemoved` での `add_wp_tablet` / `remove_tablet`、(3)
  `TabletToolProximity` / `Axis` / `Tip` / `Button` の seat への配送、(4)
  座標変換と pointer 追従（カーソルと XWayland 用）、(5) ペン先の tip を
  `BTN_LEFT` の `wl_pointer` button としても配送（押したウィンドウへ
  キーボードフォーカスも移す）。ペンの座標は全画面の
  `output_layout_bounds` ではなく**カーソルが今ある出力 1 枚**に割り当てるので、
  ペンを当ててもカーソルとフォーカスは別の画面へ移らない（出力の移動はマウスで行う）。
  描いている間は始めた出力とウィンドウに留まり、またいだ窓へフォーカスは移らない。
  画面ロックと入力グラブ（オーバービューなど）はストロークを終わらせ、その間の
  ペンは窓に届かない（グラブ中のタップは config の `onPointerButton` に届く）。
- パッチの元は ShojiWM の `feat/tablet-input` ブランチ。パッチを直接書き換えず、
  ブランチを直して `git diff d869cda -- src/shojiwm_lib/src` を flake.lock の rev に
  当て直して作る。ブランチには回帰テスト（`src/shojiwm_rs/tests/tablet_*.rs`）がある。Quint の
  モデルは PR に含めず手元だけに置く（`specs/quint/`、`check.sh` で検査）。
  `pkgs/shojiwm/default.nix` は上流 `nix/package.nix` の結果に
  `overrideAttrs` でパッチを足すだけで、`.override` を保つ（上流モジュールの
  `xwayland` 上書きが通る）。ビルドは nixbuild.net で 15 分。
  上流が対応したら `programs.shojiwm.package` の行と `pkgs/shojiwm/` を消す。
  制限: tablet pad (`zwp_tablet_pad_v2`) は smithay 0.7 に pad イベント型が無いので
  未対応（ExpressKeys は input-remapper 経由のまま）。
  (5) が無いと、Qt (Krita) はキャンバスの描画 (`QTabletEvent`) にしか反応せず、
  レイヤードッカーの `+` やメニューのクリックは `wl_pointer` の button を待つので
  何も起きない（描けるのにボタンだけ押せない状態になる）。

#### 画面全体が固まったとき（2026-12-28 実測）

- 2026-12-28 20 時ごろ、ShojiWM のメインスレッドが止まり、描画も入力も新規の
  Wayland 接続も受け付けなくなった。稼働中の版（`2e04dd5`）には、ポップアップの
  グラブが終わるときに `focus_changed` がポインタの mutex を二重に取って固まる
  バグがある（上流 PR #252）。`kill -ABRT` で残した coredump のスタックで確認済み:
  `tablet_pointer_motion` → `PointerHandle::motion` → `PopupPointerGrab::unset` →
  `focus_changed` → `PointerHandle::current_location` の mutex 待ち。ペンの移動で
  起きたが、マウスの移動でも同じ経路を通る。
- 修正は `pkgs/shojiwm/popup-ungrab-deadlock.patch` で当てている。`shojiwm` の
  input を `05edb9a1` 以降に上げたら、パッチと `pkgs/shojiwm/default.nix` の行を消す。
- 見分け方: SSH で入り、`/proc/<pid>/status` の `voluntary_ctxt_switches` を
  数秒おきに 2 回読む。増えなければコンポジタが止まっている。`grim` も返ってこない。
  Krita などのアプリは生きているので、アプリ側の故障と間違えない。
- 復旧: 自然には戻らない。`kill -ABRT <pid>` でセッションを終わらせると SDDM に戻る
  （セッション内のアプリは閉じる）。スタックは `coredumpctl info <pid>` で見る。
  このとき `shojiwm-systemd-session` の後始末は走らなかったので、次のログイン前に
  `shojiwm-session.target` の stop と、`shojiwm.nix` の `activationEnvKeys` の
  `unset-environment` を手で行う。
  Krita は固まった後も自動保存を続けるので、先に `.<名前>.kra-autosave.kra` を
  コピーしておく。

#### クリップボード（2026-12-28 実測）

- Wayland 同士のコピー＆ペーストは動く。`wl-copy` で入れた内容を Firefox に
  貼れるし、Firefox でコピーした内容も `wl-paste` で読める。
- **X11 ⇔ Wayland の橋渡しは両方向とも動かない。** `xsel -ib` で X11 の
  CLIPBOARD に入れた内容は `wl-paste` に出てこないし、`wl-copy` で入れた
  内容は `xsel -ob` に出てこない。X11 のアプリ（Wine の honto ビューアなど）と
  Firefox の間でコピペすると何も貼れない。
- 原因は埋め込みの xwayland-satellite（`bea4dev/xwayland-satellite`、
  `src/server/selection.rs`）。Wayland の selection を張る `set_selection` は
  smithay 側が「キーボードフォーカスを持っているクライアント」しか通さない
  （`src/wayland/selection/data_device/device.rs` の
  `client_of_object_has_focus`）が、satellite は自分の窓（X11 窓の surface）が
  フォーカスされたときにしか serial を持てず、Wayland の窓がフォーカスの間は
  拒否される。逆方向（Wayland → X11）も、satellite が持つ offer が
  フォーカス前提のため同じく動かない。
- 調べるときは `WAYLAND_DEBUG=1` で Firefox 側を見ると
  `wl_data_device.selection` は届いている（compositor 側は正常）ので、
  X11 の入力が来ていないことを先に疑う。
- セッション開始直後は `wl-clip-persist` が wayland socket より先に起動して
  `start-limit-hit` で死ぬ（`home.nix` で `RestartSec` と `StartLimitBurst` を
  足してある）。死んでいるとソースのアプリが終了した時点でクリップボードが消える。

### Paseo 常駐デーモン

- `paseo.nix`(`home.nix` から import) が systemd user unit `paseo.service`
  で Paseo (https://github.com/getpaseo/paseo) のデーモンを常駐させる。
  `Install.WantedBy = [ "default.target" ]` + このマシンの `Linger=yes` で
  PC 起動時に上がる。`X-SwitchMethod = "keep-old"` なので switch では落ちない。
- 待ち受けは `127.0.0.1:16119`(dsh-web 14198 と同じ命名則、PASEO → P=16,
  A=1, S=19)。上流の既定は 6767 なので、ユニットの `PASEO_LISTEN` で必ず
  16119 を渡す。CLI は `PASEO_HOST=127.0.0.1:16119`(home.sessionVariables)
  でそのデーモンに繋がる。
- パッケージは flake input `nixpkgs-paseo`(rev 固定の nixpkgs) の 0.22.4。
  `follows` で本体の nixpkgs に揃えない (cache.nixos.org のビルド済みバイナリが
  使えなくなり、長いソースビルドになる)。更新は `flake.nix` の rev を書き換える。
- `~/.paseo/config.json` は Paseo 自身も書き換えるので、ストアへの symlink に
  しない。activation はファイルが無いときだけ実体として置く。待ち受けと Web UI
  の有効化はユニットの環境変数 (`PASEO_LISTEN` / `PASEO_WEB_UI_ENABLED`) でも
  渡してあるので、設定ファイルが既定値のままでも 16119 で上がる。
- Paseo からの jcode は ACP のカスタムプロバイダー。2 つ登録してある。
  `jcode` → `jcode-paseo.service`(`/run/user/1000/jcode-paseo.sock`、Claude 既定、
  `claude-opus-5-6`)、`jcode-fireworks` → `jcode-paseo-fireworks.service`
  (`/run/user/1000/jcode-paseo-fw.sock`、`--provider fireworks`、
  `accounts/fireworks/models/qwen4-max`)。TUI の共有サーバー (`jcode.sock`) に
  向けると別プロバイダーに送られて失敗する。
- `jcode acp` は `--provider` / `--model` を無視するので、Paseo 側でモデルを
  変えてもプロバイダーは跨げない。Claude の 5 時間枠が尽きると
  「No tokens/providers left … 429」で死ぬため、Fireworks 固定のサーバーを
  別ソケットに立てて逃げ道にしてある。jcode のモデル名単体は `auto` 解決で
  OpenRouter に化ける (`accounts/fireworks/models/...` でも 401)。
- jcode サーバーはクライアント 0 のまま 5 分で idle 終了する (exit 44、
  `IDLE_TIMEOUT_SECS` は固定)。`--debug-socket` でも止まらない。ユニットは
  `Restart=always` なので `NRestarts` が 12/時ずつ増えるが異常ではない。
  ソケットが無い瞬間は `jcode acp` が自分でサーバーを生やす。
- 詳細は `docs/paseo.md`。

### Firefox enterprise policy（Browser Agent Bridge の自動無効化防止）

- Browser Agent Bridge（外部サイドロードの
  XPI）を起動時に自動無効化させないため、 `configuration.nix` の
  `programs.firefox` で enterprise policy を locked で宣言する。

  ```nix
  preferences."extensions.autoDisableScopes" = 0;
  preferencesStatus = "locked";
  ```

  NixOS の activation がこれを `/etc/firefox/policies/policies.json`
  に配置する。 `/etc` 配下は store への symlink
  なので**このファイルを手で編集しない**。
- `extensions.autoDisableScopes` の既定値は 15（すべての
  scope）。サイドロードされた アドオンは scope 1 (sideload)
  に該当するため、既定だと起動時に `Disabling foreign installed add-on`
  で無効化される。0 で自動無効化を止める。
- locked ポリシー（`lockPref()`）は `user.js` の `user_pref()` より優先される
  （実測: user.js が 15 を書いても locked の 0 が勝つ）。
- **実プロファイル (`~/.mozilla/firefox/<profile>`) の `prefs.js` / `user.js` を
  ツールで触らない。** 変更は `configuration.nix`
  側だけで行う。実プロファイルには ユーザー自身の回避策として `user.js` の
  `extensions.autoDisableScopes = 0` がある。
- `DisableAppUpdate: true` と英語・日本語言語パックの `ExtensionSettings` は
  必ず保持する（欠けると update が再開され、言語パックが外れる）。
- 反映の確認は `jq .policies.Preferences /etc/firefox/policies/policies.json` が
  `{"Status":"locked","Value":0}` であること。反映には `nixos-rebuild switch`
  が必要で、 稼働中の Firefox は再起動するまで旧ポリシーのまま動作する。

### Emacs Lisp Evaluation

This dotfiles setup runs multiple Emacs daemons as systemd units
(`emacs@<name>.service`). When modifying Emacs configuration (`init.el`,
`emacs.d/lisp/`, etc.), configuration changes must be applied through the
running daemon.

- **Always use `emacsclient`** to evaluate or load elisp.
- **Always target the `coding` daemon** (`emacsclient -s coding -e '...'`).
- Emacs 32 (pgtk) の `server.el` は要求のたびに `pgtk-backend-display-class` を
  引数なしで呼ぶため、GUI フレームを 1 枚も持たないデーモンでは
  `Frames are not in use or not initialized` で `emacsclient -e` が必ず失敗する
  (2026-10-30 ビルドで実測)。`emacs.d/init.el` の
  `my/pgtk-backend-display-class-safe` がこの経路を潰しているので、この症状が
  出たら回避策より前の init が動いている (= デーモンの再起動が必要) と判断する。
- **Never evaluate expressions against the `main` daemon** — that is the user's
  primary session.
- The `main` daemon's unit is **`emacs-main.service`** (hand-placed, not an
  `emacs@` instance; see the comment above `emacs@coding` in `home.nix`).
  **Never suggest `systemctl --user start|restart emacs@main`**: the template
  instantiates it, it fights `emacs-main` over the `main` socket, and the loser
  restart-loops forever (2026-12-17〜24). Restart main with
  `systemctl --user restart emacs-main`.
- Do **not** start a standalone `emacs` process for evaluation.
- Do **not** leave application of changes to the user; apply them via
  `emacsclient` and verify the result.
- After changing `emacs.nix` or Nix-related Emacs package definitions, remind
  the user to run `home-manager switch --flake .#Home --impure` (or the
  equivalent NixOS rebuild) so the daemon's package set is rebuilt.

See the `emacsclient-driven-elisp` skill for detailed commands and verification
steps.

### sudo / Askpass

- `SUDO_ASKPASS` is wired to `ksshaskpass` in `home.nix`
  (`home.sessionVariables` and `systemd.user.sessionVariables`), so privileged
  commands ask the user for the password through a GUI dialog instead of
  requiring a terminal.
- An agent shell usually has no TTY, so plain `sudo <cmd>` automatically falls
  back to that dialog. Use `sudo -A <cmd>` to force it when a TTY is present.
- Never capture, store, or pipe the password yourself — let the askpass helper
  read it. Do not add `NOPASSWD` rules to skip the prompt.
