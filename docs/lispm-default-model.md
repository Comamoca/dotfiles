# LispM (lispm-agent) の既定モデル (Opus 5.6 high)

Emacs の中のエージェント LispM (`M-x lispm`) の既定モデル。

| 項目    | 値                                     |
| ------- | -------------------------------------- |
| backend | `omniroute` (`http://127.0.0.1:20128`) |
| model   | `claude/claude-opus-5-6`               |
| effort  | `high`                                 |

`claude/` は OmniRoute のプロバイダ前置き。上流の Claude 接続に固定する。

設定の正本は `emacs.d/site-lisp/my-lispm-omniroute.el`。 `emacs.d/init.el` の
`(leaf lispm-agent ... :config ...)` が `my/lispm-setup-backends` を呼ぶ。
`lispm-backends` には OmniRoute に加えて Fireworks と Ollama Cloud の
backend も入る (下の「Fireworks と Ollama Cloud」)。

`~/.emacs.d` はリポジトリの `emacs.d/` への out-of-store symlink。 編集に
`home-manager switch` は要らない。 反映にはデーモンの再起動、または init
の再読み込みが要る。

```elisp
;; 実効値 (emacsclient -s coding -e で確認)
lispm-backend  ;; => omniroute
lispm-model    ;; => "claude/claude-opus-5-6"
lispm-effort   ;; => "high"
```

## なぜ backend を差し替える必要があるか

上流 `lispm-core.el` の `lispm-backends` は 2 エントリだけ。

| name      | api       | url                       | model           | key       |
| --------- | --------- | ------------------------- | --------------- | --------- |
| openai    | openai    | https://api.openai.com/v1 | gpt-5.5         | openai    |
| anthropic | anthropic | https://api.anthropic.com | claude-opus-5-5 | anthropic |

`:key anthropic` は `ANTHROPIC_API_KEY` か auth-source (`api.anthropic.com`)
を見る。このマシンにはどちらも無い。 jcode の Claude 資格情報は
`~/.jcode/auth.json` の OAuth で、 LispM
はそれを読まない。したがって既定のままでは次のエラーになる。

```
(lispm-agent-backend* nil)
;; => user-error "No model backend: add one to `lispm-backends', ..."
```

`lispm-model` にモデル名を書くだけでは直らない。

## 構成

```elisp
(omniroute
 :api anthropic
 :url "http://127.0.0.1:20128"    ; 末尾に /v1 は書かない (LispM が足す)
 :model "claude/claude-opus-5-6"  ; プロバイダ前置きで Claude に固定
 :max-tokens nil                  ; lispm-max-tokens (64000) を使う
 :key my/lispm-omniroute-key      ; 関数。毎リクエスト解決
 :features (streaming adaptive-thinking fallbacks eager-input tool-errors))
```

- **`:api anthropic` のままにできる**のが要点。 OmniRoute は OpenAI 形
  (`/v1/chat/completions`) に加えて Anthropic Messages 形 (`/v1/messages`)
  も話す。 effort、adaptive thinking、tool の `is_error` を捨てなくてよい。
  `:api openai` にすると `lispm-openai.el` が thinking ブロックを送らず、 effort
  も `reasoning_effort` に化ける。
- **キーは `bin/scripts/omniroute-api-key`**。 droid の `apiKeyHelper`
  と同じものを `:key` に関数で渡して読む。 正本は sops 配備の
  `/run/user/1000/omniroute.env`。 systemd 起動の Emacs でもシェルの `export`
  に依存しない。 キーの差し替えにも再起動が要らない。
- **`lispm-backend` を名前で明示する**。 `:key` が関数の backend は
  `lispm-backend-key-at-hand-p` が nil を返す。 `lispm-backend` が nil
  のままだと自動選択に拾われない。
- 上流の `openai` / `anthropic` エントリは消さない。
  キーを足せばそのまま使える。

## 実測 (2026-12-30、OmniRoute 経由)

### プロバイダ前置きを付ける

前置き無しの `claude-opus-5-6` も 200 を返す。 ただし上流の選択を OmniRoute
に任せることになる。 同じ無前置きで `claude-haiku-5-5` を投げたら 403 になった。
サブスクリプションが終わった opencode-go に当たったためで、
`claude/claude-haiku-5-5` は 200。 Opus でも上流の増減で同じことが起こりうるので
`claude/` を明示する。

call log は `/app/data/call_logs/<日付>/*.json` (コンテナ `omniroute` 内)。
`summary` に `provider: "claude"`、
`requestedModel: "claude/claude-opus-5-6"`、`model: "claude-opus-5-6"` が出る。
`cc/` も同じプロバイダに解決される。

### effort 接尾辞付き ID は使えない

`claude-opus-5-6-high` などは `/v1/models` には出るのに `/v1/messages` では 400
になる。 `not available in the active live catalog for provider 'claude'`。
前置き無しだと鍵切れの anthropic 接続に行って 401。

effort はモデル名ではなく `lispm-effort` (`output_config.effort`) で渡す。
low、medium、high、xhigh、max はすべて 200 で、thinking トークンが増える。 call
log の `requestBody.output_config.effort` が `high` であることも確認済み。

### その他の上限と beta

- `max_tokens` 64000 (`lispm-max-tokens` の既定) は通る。 OmniRoute の
  `max_output_tokens` は 128000。
- `lispm-anthropic--updates-models` の正規表現は `opus-5-5` までしか一致しない。
  よって 5-6 では `thinking-display-updates-2026-08-18` の beta が付かない。
  これは上流が 5-6 に送っている形そのものなので、正規表現を書き換えない。
  付けた場合も OmniRoute は 200 を返す (弾かれはしない)。

## Fireworks と Ollama Cloud

OmniRoute の既定 (Opus 5.6) はそのままに、直の API を 2 つの backend として
`lispm-backends` に足してある (2026-12-30)。

| backend        | API    | URL                                     | 既定モデル                             | キー                                                    |
| -------------- | ------ | --------------------------------------- | -------------------------------------- | ------------------------------------------------------- |
| `fireworks`    | openai | `https://api.fireworks.ai/inference/v1` | `accounts/fireworks/models/qwen4-max`  | `~/.config/jcode/fireworks.env` の `FIREWORKS_API_KEY` |
| `ollama-cloud` | openai | `https://ollama.com/v1`                 | `kimi-k3.1-pro`                        | `~/.config/jcode/ollama.env` の `OLLAMA_API_KEY`       |

```elisp
(fireworks
 :api openai
 :url "https://api.fireworks.ai/inference/v1"
 :model "accounts/fireworks/models/qwen4-max"
 :models ("accounts/fireworks/models/kimi-k3p1-pro" ...)
 :key my/lispm-fireworks-key          ; 関数。毎リクエスト解決
 :features (streaming reasoning-effort stream-usage))

(ollama-cloud
 :api openai
 :url "https://ollama.com/v1"
 :model "kimi-k3.1-pro"
 :models ("deepseek-v4.1-flash" ...)
 :key my/lispm-ollama-cloud-key       ; 関数。毎リクエスト解決
 :features (streaming reasoning-effort stream-usage))
```

- **OmniRoute は経由しない**。 OmniRoute にも `fireworks/` `ollama-cloud/` の
  前置きはあるが、Fireworks 側のカタログが古くて 404 になる ID がある
  (`fireworks/deepseek-v4-pro` を実測)。 直の `/v1/models` は最新の ID を
  返す。 どちらも OpenAI Chat Completions 形 (`:api openai`) を話すので、
  OmniRoute の Anthropic 形 (`:api anthropic`) とは別のエントリにした。
- **キーは jcode のログインが書く env ファイル**。 sops 配備ではない。
  関数で `:key` に渡すのでリクエストのたびに読む。 環境変数が
  あればそちらを優先する。 jcode でログインし直せば値が変わる。
- **`:features` は `(streaming reasoning-effort stream-usage)`**。
  `lispm-effort` は `reasoning_effort` に載る。 `low` `medium` `high`
  `xhigh` `max` は両方とも 200 (2026-12-30 実測)。 `max_tokens` は
  `lispm-max-tokens` (64000) をそのまま送り、これも両方通る。
  `:max-tokens` は書かない (書かないと `lispm-max-tokens` が使われる)。
- **推論テキストのフィールドが違う**。 Fireworks は `reasoning_content`、
  Ollama Cloud は `reasoning` で返す。 `lispm-openai` はどちらも拾って
  thinking ブロックにする。
- **モデル一覧は静的に持つ**。 `my/lispm-fireworks-models` /
  `my/lispm-ollama-cloud-models` に `:models` として置く。 増減は各 API の
  `GET /v1/models` で確認して defcustom を直す (Fireworks は `routers/` の
  spot 系を除いた serverless のテキストモデル)。

### 使い方

`M-x lispm` のチャットで `/model` を引数なしで送ると「Set Up a Model」が開く。
Provider で `fireworks` か `ollama-cloud` を選び、Model を確定すると既定が
切り替わる。 既に走っているエージェントも `lispm-model` を見るので次の
ターンから切り替わる。 個別のエージェントだけ変えるなら
`(lispm-use-model agent 'fireworks "accounts/fireworks/models/qwen4-max")`。

注意: `lispm-model` が `claude/claude-opus-5-6` のままのとき、
`(lispm-use-model agent 'fireworks nil)` のように model を nil にすると
`lispm-agent-model*` が `lispm-model` を先に返すので、Claude の ID が
Fireworks に飛ぶ。 `/model` の UI は backend の `:model` を既定値にした
文字列を返すのでこの問題は起きない。 programmatic に切り替えるときは
model を明示する。

### 実測 (2026-12-30)

`lispm-api-stream` 経由で両 backend とも streaming と tool call が通った。

- Fireworks `accounts/fireworks/models/qwen4-max` (effort low):
  `stop_reason: "tool_use"`、`add(a,b)` → `input ((a . 19) (b . 23))`。
  thinking ブロックも返る。
- Ollama Cloud `kimi-k3.1-pro` (effort low) と `glm-5.3-flash` (effort high):
  同じく `tool_use` と `input ((a . 19) (b . 23))`。
- 送信ボディは
  `{"model":...,"max_tokens":64000,"stream":true,"stream_options":{"include_usage":true},"reasoning_effort":"high",...}`。

## 検証

```sh
# 1. モジュールが読めて設定が入るか
emacsclient -s coding -e '(progn (require (quote my-lispm-omniroute))
  (my/lispm-setup-backends)
  (list lispm-backend lispm-model lispm-effort))'
# => (omniroute "claude/claude-opus-5-6" "high")

# 2. 実際のエージェントがそのモデルに解決されるか
emacsclient -s coding -e '(progn (require (quote lispm-agent))
  (let ((a (lispm-make-agent (lispm-get-role lispm-default-role)
                             default-directory :name (quote probe))))
    (prog1 (list (lispm-agent-model* a) (lispm-agent-effort* a))
      (setq lispm--agents (seq-remove (lambda (c) (eq (cdr c) a)) lispm--agents)))))'
# => ("claude/claude-opus-5-6" "high")

# 3. backend が 5 つあるか
emacsclient -s coding -e '(mapcar (function car) lispm-backends)'
# => (omniroute fireworks ollama-cloud openai anthropic)

# 4. 「Set Up a Model」の provider に 2 つが出るか
emacsclient -s coding -e '(progn (require (quote lispm-backend-form))
  (mapcar (function car) (lispm-model-setup-form--provider-choices)))'
# => (omniroute fireworks ollama-cloud openai anthropic openrouter deepseek
#     gemini ollama lm-studio custom)
```

実際に流した応答。curl ではなく LispM の `lispm-api-stream` 経由。

- テキスト: `"Say READY"` → `READY`、`model: claude-opus-5-6`
- ツール: `add(a,b)` を渡すと `stop_reason: "tool_use"` と
  `input (a . 19) (b . 23)` が返る。eager input streaming 込みで動く。
- Fireworks / Ollama Cloud の結果は「Fireworks と Ollama Cloud」の実測を参照。

生成側の確認は verify-dotfiles スキルの手順どおり。

```sh
XDG_CACHE_HOME=/tmp/nixcache .agents/skills/verify-dotfiles/scripts/hmcheck build
L=.agents/skills/verify-dotfiles/proof/result-homeConfigurations.Home.activationPackage
ls "$L/home-files/.emacs.d/site-lisp/"   # my-lispm-omniroute.el がある
```

## デーモンへの適用

coding と main の両方に適用済み (2026-12-30)。 main
は再起動せず、フレームとバッファを保ったまま次の 3 式で入れた。

```sh
emacsclient -s main -e '(progn
  (add-to-list (quote load-path) "~/.emacs.d/site-lisp")
  (require (quote my-lispm-omniroute))
  (my/lispm-setup-backends))'
```

`my/lispm-setup-backends` は再実行しても安全。backend
エントリを置き換えるだけ。 既に走っているエージェント (`assistant@dotfiles`
など) も次のターンから 新しいモデルになる。`lispm-agent-model*` が毎回
`lispm-model` を見にいくため。 main の実エージェントから `READY` が返り、 call
log も `provider: "claude"` / `effort: "high"` だった。

`~/.emacs.d/site-lisp/` に `.elc` が残っていると `load` は新しい `.el` ではなく
古い `.elc` を読む (`load-prefer-newer` が nil)。 編集後に反映されないときは
`rm ~/.emacs.d/site-lisp/my-lispm-omniroute.elc` してから load する。

Fireworks / Ollama Cloud の追加 (2026-12-30) は coding にだけ適用した。
main は次回の再起動か init の再読み込みで同じ設定になる (フレームを保ったまま
入れるなら上の式を main に対して実行する)。

init.el に配線してあるので、 次回 `systemctl --user restart emacs-main`
したあとも同じ設定で上がる。

## モデルを変えるとき

`my/lispm-model`、`my/lispm-effort`、`my/lispm-omniroute-url`、
`my/lispm-fireworks-*`、`my/lispm-ollama-cloud-*` は `defcustom`。
`M-x customize-group RET my-lispm` でも変えられる。 宣言として残すなら
`emacs.d/site-lisp/my-lispm-omniroute.el` の既定値を直す。
変更後は次のとおり再読み込みする。

```sh
emacsclient -s coding -e '(progn (load "my-lispm-omniroute" nil t) (my/lispm-setup-backends))'
```

変更の検証は coding デーモンで行う。 main
を触るのはユーザーに頼まれたときだけにする。

## 副次リクエスト

タイトル生成 (`lispm-title.el`) とメモリ要約 (`lispm-memory.el`) も
`lispm-agent-model*` を使うので Opus 5.6 になる。どちらも effort は `low` 固定。
安く抑えたければ `lispm-title-model` と `lispm-memory-model` に
`claude/claude-haiku-5-5` などをピンする (未設定。前置きは同じく付ける)。

## 自作 Elisp の置き場

`emacs.d/lisp/` は `.gitignore` 済みで個人の置き場。 宣言として残すモジュールは
**`emacs.d/site-lisp/`** に置く。 `init.el` が両方を `load-path` に足す。 `.elc`
と `.eln` は `.gitignore` で除外してある。
