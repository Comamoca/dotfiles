# jcode の既定モデル (Opus 5.6 high)

新しい jcode セッションの既定は **`claude-opus-5-6` / effort `high`**。
設定の正本は `~/.jcode/config.toml` の `[provider]`。このファイルは Nix 管理では
ない (jcode 自身が書き換える) ので、リポジトリ側は手順と検査だけを置く。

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

ピンはプロセス env なので、設定ファイルをいくら直しても消えない。
`jcode server reload --force` も**効かない**。reload は同じ env を引き継いで
re-exec するだけで、`prepare_server_exec` が消すのは `JCODE_READY_FD` だけ
(`server/reload.rs`)。

 therefore デーモンを綺麗な環境で起動し直す:

```sh
jcode server stop --force
env -u JCODE_ACTIVE_PROVIDER -u JCODE_INITIAL_PROVIDER_EXPLICIT \
    -u JCODE_OPENROUTER_MODEL -u JCODE_OPENROUTER_API_BASE \
    -u JCODE_OPENROUTER_CACHE_NAMESPACE -u JCODE_OPENROUTER_ENV_FILE \
    -u JCODE_OPENROUTER_STATIC_MODELS -u JCODE_OPENROUTER_TRANSPORT_STATE \
    -u JCODE_RUNTIME_PROVIDER -u JCODE_SESSION_ID \
    jcode server start
```

`server stop --force` は in-flight のセッションを落とす。jcode のセッションは
ディスクに永続化されているので `/resume` で戻れるが、走行中のターンは切れる。
**エージェントのシェルから実行すると自分自身のターンも切れる**ので、
ユーザーのターミナルで実行するか、このセッションが終わってから行う。

起動し直したら、そのターミナルで開いた新しいセッションは設定どおり
Opus 5.6 (high) になる。既存セッションは自分のルートを持ち続けるので、
必要なら `/model claude:claude-opus-5-6` で切り替える。

## 検査

```sh
bin/scripts/jcode-default-model/check
```

`~/.jcode/config.toml` の希望値と、稼働中デーモンの env ピンを両方読む。
ピンが残っていれば FAIL で直し方を出す。秘密値は出さない。

## Paseo 側は別サーバー

`jcode-paseo.service` は `--provider claude --model claude-opus-5-6` を
明示して起動している (`paseo.nix`)。こちらのピンは意図したもので、
今回の不具合とは無関係。詳細は `docs/paseo.md`。