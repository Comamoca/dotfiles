---
name: jcode-plan-implement
description: jcode で高性能モデルに実装計画を立てさせ、安価なモデルに実装させる流れ (jcode-plan-implement スクリプト) を使うとき、既定モデルやプロンプトを変えるとき、失敗したときに読む。
---

# jcode plan-implement

`bin/scripts/jcode-plan-implement/jcode-plan-implement` が、jcode の headless
`run` を 2 回呼んで「強いモデルで計画 → 安いモデルで実装」を 1 コマンドで行う。
実体は `~/.bin/scripts/jcode-plan-implement` への out-of-store symlink で、
`home.nix` の `home.file` と `home.sessionPath`、`fish.nix` の `fish_add_path` で
PATH に入る (fish はすぐ、sessionPath は再ログインから)。

## 流れ

1. planner: `jcode --quiet --no-update --no-selfdev -C <root> --tools
   read,agentgrep,webfetch,websearch run --effort high --json <prompt>` で
   計画だけを返させる。モデルは既定で `~/.jcode/config.toml` の既定
   (`claude-opus-5-6`)。
2. 返ってきた text を `~/.jcode/plans/<YYYYMMDD-HHMMSS>-<repo>.md` に保存する。
   weave router の `✦ **Weave Router** ...` 行はここで落とす。
3. implementer: `jcode ... -p fireworks --model
   accounts/fireworks/models/deepseek-v4p1-flash run --json <plan 埋め込みプロンプト>`。
   通常のツールで実装させ、commit はさせない。

## 使い方

```sh
jcode-plan-implement "認証のリトライを実装して"          # 計画 → 実装
jcode-plan-implement --plan-only "タスク"                # 計画だけ。パスを stdout に出す
jcode-plan-implement --from-plan ~/.jcode/plans/....md   # 既存の計画から実装だけ
```

計画を手で直してから安いモデルに渡すときは `--plan-only` → 編集 →
`--from-plan`。オプションと環境変数の一覧はスクリプト先頭と
`docs/jcode-plan-implement.md`。終了コードは 0 成功、2 引数エラー、
3 planner 失敗、4 implementer 失敗。

## モデルを変える

- `--planner PROVIDER[:MODEL]` / `--implementer PROVIDER[:MODEL]`、または環境変数
  `JCODE_PLAN_PLANNER` / `JCODE_PLAN_IMPLEMENTER`。
- PROVIDER が `~/.jcode/config.toml` の `[providers.<name>]` にあるなら
  `--provider-profile`、なければ `-p` として渡す。`weave` / `omniroute` は profile。
- planner は未指定が既定で、config.toml の `default_model` をそのまま使う。
  `--effort` は既定 `high` で、モデルが非対応なら外して 1 回再試行する。
- implementer の既定は `fireworks:accounts/fireworks/models/deepseek-v4p1-flash`。
  weave router は要求モデルを上位 tier に昇格させることがあり (banner に
  `upgraded to a stronger tier`)、2026-12-31 は昇格先の deepseek-v4-pro が
  上流で 404 / cooling down になって implementer が失敗し続けた。weave を
  使いたいときは `--implementer weave:deepseek/deepseek-v4.1-flash` のように明示する。

## 失敗したとき

- planner が失敗すると implementer は呼ばない (exit 3)。計画ファイルも作らない。
  `OAuth usage exhausted` や 429 なら `--planner` で別の強いモデルを指定する
  (例: `fireworks:accounts/fireworks/models/qwen4-max`)。
- implementer が失敗しても計画は残る (exit 4)。stderr の
  `--from-plan <path>` で再実行する。
- テストは `bin/scripts/jcode-plan-implement/test` (jcode をスタブに差し替える)。

## 触るときの注意

- プロンプトや引数を変えたら test も直す。
- 詳細と実機確認の記録は `docs/jcode-plan-implement.md`。
