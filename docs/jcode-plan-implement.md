# jcode plan-implement (計画 → 実装の自動化)

高性能なモデルに実装計画を立てさせ、その計画を安価なモデルに実装させる流れを
`jcode-plan-implement` の 1 コマンドにまとめたもの。実体は
`bin/scripts/jcode-plan-implement/jcode-plan-implement`。

配置: `home.nix` の `home.file` (out-of-store symlink) と `home.sessionPath`、
`fish.nix` の `fish_add_path` で `jcode-plan-implement` が PATH に入る。スキルは
`skills/local/jcode-plan-implement` (agent-skills-nix が `~/.jcode/skills` などへ配る)。

## 仕組み

jcode の headless `jcode run --json` を、別々のセッションで 2 回呼ぶ。強いモデルが
読んだ大量のコードを安いモデルに引き継がせず、**計画のテキストだけ**を渡すのが
狙い。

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

## 使い方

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
| `--implementer PROVIDER[:MODEL]` | `fireworks:accounts/fireworks/models/deepseek-v4p1-flash` | 実装するモデル |
| `--effort LEVEL` | `high` | planner の reasoning effort。`""` で付けない |
| `--plan-only` | off | 計画を保存して終了 |
| `--from-plan FILE` | 空 | 既存の計画から実装だけ行う |
| `--plan-out FILE` | `~/.jcode/plans/<timestamp>-<repo>.md` | 計画の保存先 |

環境変数は `JCODE_PLAN_PLANNER`、`JCODE_PLAN_IMPLEMENTER`、`JCODE_PLAN_EFFORT`、
`JCODE_PLAN_DIR`、`JCODE_PLAN_TIMEOUT` (planner、既定 1800 秒)、
`JCODE_PLAN_IMPL_TIMEOUT` (implementer、既定 3600 秒)。フラグが優先。

## モデルの解決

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
| `fireworks:accounts/fireworks/models/deepseek-v4p1-flash` (既定) | Fireworks の flash |
| `weave:deepseek/deepseek-v4.1-flash` | $0.30 / $1.20 (per 1M, in/out) |
| `weave:z-ai/glm-5.3-flash` | $0.15 / $0.50 |
| `weave:qwen/qwen3.8-flash` | $0.15 / $0.47 |

weave router のカタログと単価は `docs/weave-router.md`。weave router は
リクエストのモデル指定を advisory として扱い、cluster スコアラーの判断で上位
tier に昇格させることがある (応答先頭の banner に `upgraded to a stronger tier`
と出る)。2026-12-31 はこの昇格先 `deepseek-v4-pro` が上流で 404 / cooling down
になっており、implementer のプロンプトを weave 経由で送ると失敗し続けた。その
ため既定は直の Fireworks にしてある。weave / omniroute は rootless docker 上の
コンテナなので、docker が落ちていると使えない
(`systemctl --user is-active docker.service weave-os.service` で確認)。

### planner が使えないとき

Claude の OAuth usage が exhausted のときは、既定の planner が
`Error: Anthropic (...) is unavailable: OAuth usage exhausted` で即座に失敗する
(2026-12-31 に実際にそうなった)。`--planner` で別の強いモデルを指定して回避する。

```sh
jcode-plan-implement --planner fireworks:accounts/fireworks/models/qwen4-max "タスク"
```

## 失敗したとき

- planner の失敗 (非 0 exit、タイムアウト、JSON でない、空の計画) では
  implementer を呼ばず、計画ファイルも作らない。エラーは stderr に出る。
- implementer の失敗では計画は残る。stderr に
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

- 2026-12-31: planner は `fireworks:accounts/fireworks/models/qwen4-max` で
  実行 (既定の claude は OAuth usage exhausted だったため)。effort 非対応の
  エラーを受けて effort なしで自動再試行し、計画を
  `~/.jcode/plans/...-repo.md` に保存できた。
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
