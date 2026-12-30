# jcode の既定モデル (Opus 5.6 high)

新しい jcode セッションの既定は **`claude-opus-5-6` / effort `high`**。
設定の正本は `~/.jcode/config.toml` の `[provider]`。このファイルは Nix 管理では
ない (jcode 自身が書き換える) ので、リポジトリ側には手順だけを置く。

```toml
[provider]
default_model = "claude-oauth@claude-otter:claude-opus-5-6"
default_provider = "claude-oauth"
anthropic_reasoning_effort = "high"
```

effort は `default_model` の文字列には書けない。`anthropic_reasoning_effort`
が separate な設定で、`high` が入っていることを確認する。

## なぜ qwen4-max になっていたか (2026-12-30 実測)

設定は最初から Opus 5.6 だった。壊れていたのは**共有デーモンのプロセス環境**。

1. 共有デーモン (`forest`, `/run/user/1000/jcode.sock`) は
   `jcode --provider auto serve` で 2026-12-24 に起動した。
2. 2026-12-26 に Fireworks の API キーをログインで保存した。auth-change の
   ハンドラが OpenAI 互換プロファイルを **initial として**アクティベートし、
   デーモンのプロセス env に次を書いた
   (`~/.jcode/logs/` の `AUTH event=runtime_activation provider=openai-compatible
   selection=initial active_provider=openrouter`)。

   ```
   JCODE_ACTIVE_PROVIDER=openrouter
   JCODE_INITIAL_PROVIDER_EXPLICIT=1
   JCODE_OPENROUTER_API_BASE=https://api.fireworks.ai/inference/v1
   JCODE_OPENROUTER_CACHE_NAMESPACE=fireworks
   JCODE_OPENROUTER_MODEL=accounts/fireworks/models/qwen4-max
   ```

3. `JCODE_OPENROUTER_MODEL` の値は Fireworks カタログのランキング結果。
   jcode は組み込みプロファイルの既定を「最も強い tier のうち最も新しく
   リリースされたモデル」で上書きする (`provider_catalog/model_ranking.rs`
   の `rank_newest_released_model`)。書き換えた時点の 1 位が `qwen4-max`
   だったので、これが既定モデルとして固定された。

   ```sh
   jcode -p fireworks provider current
   # resolved_provider  Fireworks
   # selected_model     accounts/fireworks/models/qwen4-max
   ```

4. 新しいセッションは `fork_for_new_session()` を通る。ここは
   **`initial_provider` が入っているときだけ**設定を読み直さず、その initial を
   引き継ぐ。結果、`[provider] default_model` は読まれずに
   「Using initial provider 'Fireworks' from CLI/environment」で Every
   新規セッションが Fireworks/qwen4-max で始まった。

   実際に `[provider]` が効いているのは、ピンの無い別プロセスだけだった。

   ```sh
   jcode provider current            # 単発 CLI (ピン無し)
   # requested_provider  auto
   # resolved_provider   Claude
   # selected_model      claude-opus-5-6
   ```

   同じ時刻のログでも、ピンされたデーモン側は Fireworks、単発 CLI 側は
   `Using preferred provider 'claude-oauth' from config` と
   `Applied default model 'claude-oauth@claude-otter:claude-opus-5-6' from config`
   になっていた。

つまり **qwen4 は誰も選んでいない**。Fireworks ログインの副作用で
プロセス env にピンが残り、それが設定より強かっただけ。今日の Fireworks 課金は
$10.38 (`~/.jcode/provider_activity.json` の `openai-compatible:fireworks`)。

上流は direct provider 側にだけガードを入れている
(`auth/lifecycle_activation.rs` の `direct_provider_activation` →
`config_has_explicit_default_provider()` で `RuntimeSelection::Unchanged`)。
**OpenAI 互換プロファイルの分岐にはこのガードが無い**ので、そちらだけ
今も initial ピンを張る。v1.11.7 で確認。

## 直し方

ピンは稼働中デーモンのプロセス env なので、設定ファイルを直しても消えない。
デーモンを graceful reload する:

```sh
env -u JCODE_ACTIVE_PROVIDER -u JCODE_INITIAL_PROVIDER_EXPLICIT \
    jcode --no-update server reload --force
```

2026-12-31 に共有デーモンで実測した。同じデーモンに新規セッションを作ると、
reload 前は `accounts/fireworks/models/qwen4-max`、reload 後は
`claude-opus-5-6` / effort `high` だった。以前ここに「reload は効かない」と
書いていたのは誤り。`server stop --force` は要らない。

reload は走行中のターンを中断してから自動で再開させる。`nix-collect-garbage` や
`home-manager switch` を実行中のセッションがあるときは、終わるのを待つ。
既存セッションは自分のモデルを持ち続けるので、必要なら
`/model claude:claude-opus-5-6` で切り替える。

OpenAI 互換プロバイダー (Fireworks など) にログインし直すと、ピンがまた
張られることがある。そのときも同じ reload で直す。

## 検査

新しいセッションを開いてモデル表示を見る。ログでも判別できる:

```sh
grep -hE "Using initial provider|Applied default model" \
  "$(ls -t ~/.jcode/logs/jcode-*.log | head -1)" | tail
```

`Applied default model 'claude-oauth@claude-otter:claude-opus-5-6' from config`
なら設定どおり。`Using initial provider 'Fireworks' from CLI/environment` なら
ピンが残っている (`jcode-paseo-fireworks.service` のログにも出るので、
`[srv:paseo-fireworks]` の行は除いて読む)。`jcode provider current` は
デーモンを通らないので、この不具合の検査には使えない。

## Paseo 側は別サーバー

`jcode-paseo.service` は `--provider claude --model claude-opus-5-6` を
明示して起動している (`paseo.nix`)。こちらのピンは意図したもので、
今回の不具合とは無関係。詳細は `docs/paseo.md`。