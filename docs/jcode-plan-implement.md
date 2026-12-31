# jcode plan-implement (計画 → 実装の自動化)

高性能なモデルに実装計画を立てさせ、その計画を安価なモデルに実装させる流れ。
入口は 2 つある。

- **jcode の会話内**: スキル `/jcode-plan-implement <タスク>`。高性能モデルの
  セッションが計画を立て、安価なモデルの swarm ワーカーに実装させる。jcode の
  機能だけで完結するので普段はこちら。
- **シェル**: `jcode-plan-implement` コマンド。headless `jcode run` を 2 回呼ぶ。
  スクリプトや CI、会話内のフォールバック用。

## jcode 内: /jcode-plan-implement

スキルは `skills/local/jcode-plan-implement/SKILL.md`。agent-skills-nix が
`~/.jcode/skills` などへ配る。ユーザーが高性能モデルのセッションで
`/jcode-plan-implement <タスク>` と打つと、そのモデルが次の手順を踏む。

1. 実装はせず、コードを読んで計画を立て、
   `~/.jcode/plans/<YYYYMMDD-HHMMSS>-<repo>.md` に保存する。
2. `swarm` ツールの `action=spawn` でワーカーを 1 つ起動する。`model` に安価な
   モデルの route、`tasks` に計画の手順、`prompt` に計画と進め方を渡す。
3. `action=await_members` で待ち、ワーカーの結果を確認して報告する。
   ワーカーの最終出力は自動でコーディネーターに届く。

### 前提: config.toml の swarm モデル選択

`spawn` に `model` パラメータを出すには、`~/.jcode/config.toml` の `[agents]` に
次が要る (`~/.jcode/config.toml` は jcode 自身が書き換えるので Nix 管理外)。

```toml
[agents]
swarm_model_selection = true
swarm_model_allowlist = [
  "omniroute:auto/coding:cheap",
  "weave:deepseek/deepseek-v4.1-flash",
]
```

- `swarm_model_selection` は既定 `false`。`true` のときだけ、allowlist の
  route が `spawn` の `model` の enum として出る。route は完全一致
  (`provider:model`) で、bare なモデル名は provider 付き route を許可しない。
- 共有デーモンは config.toml の変更を検知して読み直すので、reload は要らない
  (ログに `CONFIG_RELOAD modified_changed=true` が出る。2026-12-31 に確認)。
- `agents.swarm_model` (既定 `inherit`) を設定すると、model を指定しない
  ワーカーの既定モデルになる。影響が広いので、ここでは使わず spawn の `model`
  で都度指定する。
- 安価モデルの既定は `omniroute:auto/coding:cheap`。直の Fireworks は
  2026-12-31 に月間上限に達した (429。リセットは 2027-01-25 00:00 UTC)。
- ワーカーが送信前に `failed` になることがある。ログには
  `Failover (split): skipping active provider OpenRouter` が出る。デーモンが
  OpenAI 互換プロバイダの失敗を 1 つの枠で記録し、どこかのセッションで
  fireworks が 429 になると omniroute や weave も飛ばすため、と推測している
  (jcode 1.11.7)。スキルはこのとき、同じ計画をシェル版の `--from-plan` に渡す。
  シェル版は別プロセスなので、この記録の影響を受けない。
- weave router はリクエストのモデル指定を advisory として扱い、cluster
  スコアラーの判断で上位 tier に昇格させることがある (banner に
  `upgraded to a stronger tier`)。2026-12-31 は昇格先 `deepseek-v4-pro` が上流で
  404 / cooling down になり、implementer のプロンプトを weave 経由で送ると
  失敗し続けた。そのため既定にはしていない。weave / omniroute は
  rootless docker 上のコンテナなので、docker が落ちていると使えない
  (`systemctl --user is-active docker.service weave-os.service` で確認)。

### スキーマに model が無いとき

config 未反映や古いセッションでは `swarm` の `model` パラメータが無い。そのときは
シェル版にフォールバックする (`jcode-plan-implement -C <repo> "<タスク>"`)。

## シェル: jcode-plan-implement

実体は `bin/scripts/jcode-plan-implement/jcode-plan-implement`。`home.nix` の
`home.file` (out-of-store symlink) と `home.sessionPath`、`fish.nix` の
`fish_add_path` で PATH に入る。

1. planner: `jcode --quiet --no-update --no-selfdev -C <git root> --tools
   read,agentgrep,webfetch,websearch run --effort high --json <prompt>` で
   実装計画だけを Markdown で返させる。ファイルは変更させない。
2. 返ってきた text を `~/.jcode/plans/<YYYYMMDD-HHMMSS>-<repo>.md` に保存する。
   weave router の `✦ **Weave Router** ...` 行はここで落とす。
3. implementer: 計画をプロンプトに埋め込み、通常のツール (full) で
   `jcode ... run --json <prompt>` を実行させる。`git commit` / `git push` は
   させない。

どちらの呼び出しも `docs/WRAPPERS.md` の推奨フラグ
(`--quiet --no-update --no-selfdev`) を付ける。作業ディレクトリは `-C` で
git のトップレベルに固定する (サブディレクトリから呼んでも同じ)。

### 使い方

```sh
jcode-plan-implement "認証のリトライを実装して"          # 計画 → 実装
jcode-plan-implement --plan-only "タスク"                # 計画だけ。パスを stdout に出す
jcode-plan-implement --from-plan ~/.jcode/plans/....md   # 既存の計画から実装だけ
```

計画を手で直してから安いモデルに渡すときは `--plan-only` → 編集 →
`--from-plan`。進捗は stderr (`[plan] ...` / `[impl] ...`)、implementer の
最終出力は stdout に出る。

終了コードは 0 成功、2 引数エラー、3 planner 失敗、4 implementer 失敗。
自動化の側で「計画で止まったのか実装で止まったのか」を区別できる。

| オプション | 既定 | 意味 |
| --- | --- | --- |
| `-C, --dir DIR` | カレント | 対象リポジトリ |
| `--planner PROVIDER[:MODEL]` | 空 (config.toml の既定) | 計画を立てるモデル |
| `--implementer PROVIDER[:MODEL]` | `omniroute:auto/coding:cheap` | 実装するモデル |
| `--effort LEVEL` | `high` | planner の reasoning effort。`""` で付けない |
| `--plan-only` | off | 計画を保存して終了 |
| `--from-plan FILE` | 空 | 既存の計画から実装だけ行う |
| `--plan-out FILE` | `~/.jcode/plans/<timestamp>-<repo>.md` | 計画の保存先 |

環境変数は `JCODE_PLAN_PLANNER`、`JCODE_PLAN_IMPLEMENTER`、`JCODE_PLAN_EFFORT`、
`JCODE_PLAN_DIR`、`JCODE_PLAN_TIMEOUT` (planner、既定 1800 秒)、
`JCODE_PLAN_IMPL_TIMEOUT` (implementer、既定 3600 秒)。フラグが優先。

### モデルの解決

- route は `provider:model` 形式 (model は省略可)。
- provider が `~/.jcode/config.toml` の `[providers.<name>]` に一致すれば
  `--provider-profile <name>` として渡し、そうでなければ `-p <provider>` を渡す。
  `weave` と `omniroute` は provider ではなく profile なので、この分岐が要る
  (`-p weave` は jcode が invalid value で拒否する)。
- planner を省略すると `-p` も `--model` も付けず、jcode の config.toml の
  `default_model` (現在 `claude-opus-5-6`) をそのまま使う。
- `--effort` はモデル依存。`Reasoning effort is not supported` で失敗したら、
  effort を外して 1 回だけ再試行する (Fireworks のモデルなどは非対応)。

### 安価モデルの候補

| route | 単価 / 備考 |
| --- | --- |
| `omniroute:auto/coding:cheap` (既定) | 実体のモデルは OmniRoute が選ぶ |
| `fireworks:accounts/fireworks/models/deepseek-v4p1-flash` | 2027-01-25 まで月間上限で使えない |
| `weave:deepseek/deepseek-v4.1-flash` | $0.30 / $1.20 (per 1M, in/out) |
| `weave:z-ai/glm-5.3-flash` | $0.15 / $0.50 |
| `weave:qwen/qwen3.8-flash` | $0.15 / $0.47 |

weave router のカタログと単価は `docs/weave-router.md`。

### planner が使えないとき

Claude の OAuth usage が exhausted のときは、既定の planner が
`Error: Anthropic (...) is unavailable: OAuth usage exhausted` で即座に失敗する
(2026-12-31 に実際にそうなった)。`--planner` で別の強いモデルを指定して回避する。

```sh
jcode-plan-implement --planner fireworks:accounts/fireworks/models/qwen4-max "タスク"
```

## 失敗したとき

- planner の失敗 (非 0 exit、タイムアウト、JSON でない、空の計画) では
  implementer を呼ばず、計画ファイルも作らない (exit 3)。
- implementer の失敗では計画は残る (exit 4)。stderr に
  `--from-plan <path>` の再実行コマンドが出る。implementer だけ別モデルに
  変えて再実行すればよい。
- planner のプロンプトは「実装者は同じ作業ディレクトリで 1 回だけ実行される」と
  明示し、worktree の作成やコミットを計画に含めないよう指示している。
  リポジトリのグローバル指示 (`~/AGENTS.md` の `wt` や `takt -w review`) が
  混ざるのを避けるため。

## 検証

- `bin/scripts/jcode-plan-implement/test`: `jcode` をスタブに差し替えて、
  planner / implementer の引数、計画の保存、banner の除去、route の解決
  (`--provider-profile` と `-p`)、`--plan-only` / `--from-plan`、effort 再試行、
  失敗時の分岐と終了コード、git ルートの解決を検査する。
- 実機 E2E (2026-12-31、scratch の git リポジトリで `greet.sh` に `--upper` を
  追加するタスク):

  ```sh
  jcode-plan-implement -C <scratch>/repo \
    --planner fireworks:accounts/fireworks/models/qwen4-max \
    "greet.sh に --upper オプションを追加して..."
  ```

  結果は下の「実機確認の記録」に書く。

## 実機確認の記録

- 2026-12-31: シェル版の planner は
  `fireworks:accounts/fireworks/models/qwen4-max` で実行 (既定の claude は OAuth
  usage exhausted だったため)。effort 非対応のエラーを受けて effort なしで自動
  再試行し、計画を `~/.jcode/plans/...-repo.md` に保存できた。
- 同じ日の最初の実行では、implementer に `weave:deepseek/deepseek-v4.1-flash`
  を指定したところ router の昇格先で上流 404 になった
  (`[fireworks/deepseek-v4-pro] [404]`)。次の試行では
  `All credentials for model deepseek-v4-pro are cooling down`。
  `weave:z-ai/glm-5.3-flash` でも同じ昇格先で同じエラーになった。
  計画は残り、`--from-plan` の案内どおり再実行できることを確認した。
- 同じ計画を `--from-plan` と `--implementer
  fireworks:accounts/fireworks/models/deepseek-v4p1-flash-1214` で実行し、
  安いモデルが `greet.sh` の変更と `test.sh` の新規作成を完了した。
  `bash test.sh` は 48 checks / 0 failed、commit はしていない。
  これをうけて既定の implementer を Fireworks の flash にした。
- home-manager switch 後、`fish -c 'which jcode-plan-implement'` が
  `~/.bin/scripts/jcode-plan-implement/jcode-plan-implement` を返し、
  `~/.jcode/skills/jcode-plan-implement/SKILL.md` が配布され、`hmcheck fresh` が
  FRESH になった。実体は out-of-store symlink なのでスクリプトの編集は switch
  なしで届く (スキルと fish.nix は switch が要る)。
- jcode 内フロー: `~/.jcode/config.toml` の `[agents]` に
  `swarm_model_selection = true` と allowlist を入れた状態で、headless の
  `jcode run` にスキル本文とタスクを渡して `/jcode-plan-implement` を模擬した。
  コーディネーター (`fireworks:accounts/fireworks/models/qwen4-max`) が計画を
  `~/.jcode/plans/20261231-215005-repo.md` に保存し、`swarm` の `spawn` で
  `model=fireworks:accounts/fireworks/models/deepseek-v4p1-flash` のワーカー
  (`session_hog`) を同じリポジトリに起動した。ワーカーが `greet.sh` を改修し
  `test.sh` (319 checks) と `mutation-test.sh` を作成、`test.sh` は
  319 passed / 0 failed。ただしコーディネーターがグローバル指示の
  `takt -w review` を回して 600 秒の timeout に達したので、スキルに
  `wt` / `takt` を回さない指示を足した。
- 2026-12-31 22:13: `jcode run "/jcode-plan-implement ..."` でスラッシュ呼び出しを
  試した。スキルは展開され計画も保存されたが、weave と fireworks のワーカーが
  どちらも送信前に失敗した。同じ計画をシェル版の `--from-plan` に渡すと、weave は
  `deepseek-v4-pro` の cooling down で失敗し、`omniroute:auto/coding:cheap` は
  61 秒で実装を終えた。これをうけて既定を omniroute に変えた。
- 2026-12-31 22:20: 既定を変えたあと、新しいリポジトリで同じスラッシュ呼び出しが
  最後まで通った (93 秒)。`claude-opus-5-6` が計画し、omniroute のワーカーが
  `greet.sh` の変更と `test.sh` の作成を行い、`test.sh` は全件成功。送信前の失敗は
  数分で解消していて、シェル版への切り替えは起きなかった。
