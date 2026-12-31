---
name: jcode-plan-implement
description: jcode の会話内で高性能モデルが実装計画を立て、安価なモデル (swarm ワーカー) に実装させる /jcode-plan-implement。高性能モデルのセッションで使う。
---

# jcode plan-implement (jcode 内で実行)

ユーザーが `/jcode-plan-implement <タスク>` を実行したら、この手順で進める。
このセッション (高性能モデル) は計画だけを担当し、実装は安価なモデルの
swarm ワーカーに任せる。

## 前提: config.toml

`~/.jcode/config.toml` の `[agents]` に次が要る (`swarm` ツールの `spawn` に
`model` パラメータが出る)。変更はデーモンが検知して読み直すので、reload は
要らない。

```toml
[agents]
swarm_model_selection = true
swarm_model_allowlist = [
  "omniroute:auto/coding:cheap",
  "weave:deepseek/deepseek-v4.1-flash",
]
```

## 手順

1. 実装はしない。コードを読み、実装計画を立てる。
   - 計画を `~/.jcode/plans/<YYYYMMDD-HHMMSS>-<repo>.md` に write ツールで保存する
     (ディレクトリは無ければ作る)。
   - 変更するファイルパス、番号付きの手順、検証コマンドを含める。
   - worktree の作成、ブランチ操作、コミットは計画に含めない。
   - ユーザーが「計画だけ」と言ったら、保存した計画を提示して終わる。
   - グローバル指示の `wt` や `takt -w review` はこのフローでは回さない
     (会話が長引くだけなので、計画と検証は手順 3 の範囲で終える)。
2. `swarm` ツールの `action=spawn` でワーカーを 1 つ起動する。
   - `label`: `impl` などの短い名前
   - `model`: `omniroute:auto/coding:cheap` (既定の安価モデル)
   - `tasks`: 計画の手順 (todo レーンとしてワーカーに渡る)
   - `prompt`: 計画ファイルのパス、計画全文、進め方 (手順どおり実装し、テストや
     検証コマンドを実行して確認する。git commit / git push はしない。`wt` や
     `takt` も使わない。最後に変更ファイルと検証結果を短く報告する)
3. `swarm` の `action=await_members` で完了を待つ。ワーカーの最終出力は
   自動でこのセッションに届く。計画の検証コマンドを 1 回実行して確認し、
   追加のレビューワークフロー (takt など) は回さない。
   - ワーカーが `failed` になり、ファイルが変わっていなければ、ワーカーを
     起動し直さず、保存した計画をシェル版に渡す。bash ツールのバックグラウンドで
     実行して待つ。ユーザーには尋ねない。

     ```sh
     jcode-plan-implement -C <repo> --from-plan <計画ファイル>
     ```

     デーモンは OpenAI 互換プロバイダの失敗を 1 つの枠で記録するらしく、
     どこかのセッションで fireworks が 429 になると、omniroute や weave の
     ワーカーも送信前に失敗する。シェル版は別プロセスなので影響を受けない。
   - シェル版も失敗したら、このセッションで実装を肩代わりせず、計画のパスと
     エラーを報告して終わる。
4. 結果を短く報告する (計画ファイルのパス、変更ファイル、検証結果、
   シェル版に切り替えたかどうか)。

## `model` パラメータが無いとき

`swarm` ツールのスキーマに `model` が無い (config 未反映や古いセッション) ときは、
シェル版にフォールバックする:

```sh
jcode-plan-implement -C <repo> "<タスク>"
```

シェル版は headless `jcode run` を 2 回呼ぶ同じ流れの実装
(`docs/jcode-plan-implement.md`)。ワーカーが失敗したときの再実行にも使える。

## 触るときの注意

- 既定の安価モデルを変えるときは config.toml の allowlist と手順 2 の `model` を
  両方直す。
- 詳細と実機確認の記録は `docs/jcode-plan-implement.md`。
