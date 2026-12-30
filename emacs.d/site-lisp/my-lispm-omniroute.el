;;; my-lispm-omniroute.el --- LispM の backend (OmniRoute / Fireworks / Ollama Cloud) -*- lexical-binding: t; -*-

;;; Commentary:

;; LispM (lispm-agent) の既定モデルを claude-opus-5-6 にし、あわせて
;; Fireworks と Ollama Cloud の backend を足す。
;;
;; 上流の既定は `lispm-backends' の 2 エントリ (openai / anthropic) で、
;; どちらも first-party API に直に繋ぎ、キーは ANTHROPIC_API_KEY などの
;; 環境変数か auth-source から探す。このマシンにはそのキーが無い
;; (jcode は Claude の OAuth を ~/.jcode/auth.json に持っていて、
;; LispM はそれを読まない) ので、既定のままでは `lispm-agent-backend*' が
;; "No model backend" で落ちる。
;;
;; そこで OmniRoute (omniroute.nix、127.0.0.1:20128) を backend にする。
;; OmniRoute は Anthropic Messages 形 (/v1/messages) も話すので、
;; `:api anthropic' のまま effort・adaptive thinking・tool の
;; is_error などを使える。キーは sops が配備する
;; /run/user/1000/omniroute.env の OMNIROUTE_API_KEY。
;; bin/scripts/omniroute-api-key (droid の apiKeyHelper と同じもの) を
;; LispM の `:key' に関数として渡して読む。systemd 起動の Emacs でも
;; シェルの export に依存しない。
;;
;; 実測 (2026-12-30、OmniRoute 経由):
;;   - モデル ID は claude/claude-opus-5-6。`claude/' の前置きでプロバイダを
;;     固定する。前置き無しの claude-opus-5-6 は OmniRoute が上流を選ぶので、
;;     同じ ID でも別の接続に行くことがある (claude-haiku-5-5 は前置き無しだと
;;     サブスク終了の opencode-go に当たって 403、claude/ 付きは 200)。
;;   - effort 接尾辞付き (claude-opus-5-6-high など) は /v1/models には
;;     出るのに live catalog に無く 400 になる。effort はモデル名では
;;     なく `lispm-effort' (output_config.effort) で渡す。
;;   - `lispm-anthropic--updates-models' は opus-5-5 までしか一致しない
;;     正規表現なので、5-6 では thinking-display-updates の beta が
;;     付かない (= 上流が 5-6 用に送っているのと同じ形)。足さない。
;;   - max_tokens 64000 (`lispm-max-tokens' の既定) は通る。
;;     OmniRoute の max_output_tokens は 128000 なので上げてもよいが、
;;     既定のままにしておく。
;;
;; Fireworks と Ollama Cloud は OmniRoute を経由せず直の API を使う
;; (2026-12-30 実測)。OmniRoute にも `fireworks/' `ollama-cloud/' の
;; 前置きはあるが、Fireworks 側のカタログが古くて 404 になる ID があり
;; (例: fireworks/deepseek-v4-pro)、直の /v1/models は最新の ID を返す。
;; どちらも OpenAI Chat Completions 形 (`:api openai') を話すので、
;; OmniRoute の Anthropic 形とは別の backend エントリにしている。
;;   - Fireworks: https://api.fireworks.ai/inference/v1
;;     キーは ~/.config/jcode/fireworks.env の FIREWORKS_API_KEY
;;   - Ollama Cloud: https://ollama.com/v1
;;     キーは ~/.config/jcode/ollama.env の OLLAMA_API_KEY
;;     どちらの env ファイルも jcode のログインが書く (sops 配備ではない)。
;;   - 両方とも streaming・tools・`reasoning_effort' (lispm-effort を
;;     xhigh/max まで含めて渡せる)・`stream_options.include_usage' が
;;     200 で通る。max_tokens 64000 も通る。
;;   - 推論テキストは Fireworks が reasoning_content、Ollama Cloud が
;;     reasoning で返す。`lispm-openai' はどちらも拾う。
;;   - モデル一覧は `:models' に静的に置く。増減は各 API の /v1/models
;;     で確認して defcustom を直す。

;;; Code:

(require 'subr-x)
(require 'lispm-core)

(defgroup my-lispm nil
  "このマシン向けの LispM 設定。"
  :group 'tools)

(defcustom my/lispm-omniroute-url "http://127.0.0.1:20128"
  "OmniRoute の base URL。
`:api anthropic' のとき LispM が /v1/messages を足すので、
末尾に /v1 は書かない (`lispm-backend-normalize-url' が剥がす)。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-model "claude/claude-opus-5-6"
  "LispM の既定モデル。`lispm-model' と backend の :model に入れる。
`claude/' は OmniRoute のプロバイダ前置き。これで接続を Claude に固定する
(前置き無しだと OmniRoute が上流を選び、別プロバイダに当たることがある)。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-effort "high"
  "LispM の既定 effort (`lispm-effort')。
jcode の既定 (docs/jcode-default-model.md) と揃えて high。"
  :type '(choice (const "low") (const "medium") (const "high")
                 (const "xhigh") (const "max"))
  :group 'my-lispm)

(defcustom my/lispm-omniroute-key-program
  (expand-file-name "~/.bin/scripts/omniroute-api-key")
  "OMNIROUTE_API_KEY を stdout に出すヘルパ。
omniroute.nix が配置する。`:key' に関数で渡すので起動時に読まず、
リクエストのたびに解決する (キーの差し替えに再起動が要らない)。"
  :type 'file
  :group 'my-lispm)

(defcustom my/lispm-fireworks-url "https://api.fireworks.ai/inference/v1"
  "Fireworks の OpenAI 互換 API の base URL。
`:api openai' のとき LispM が /chat/completions を足す。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-fireworks-env-file "~/.config/jcode/fireworks.env"
  "FIREWORKS_API_KEY を書いた env ファイル。
jcode の Fireworks ログインが保存する。sops 配備ではないので、
jcode でログインし直すと中身が変わる。"
  :type 'file
  :group 'my-lispm)

(defcustom my/lispm-fireworks-model "accounts/fireworks/models/qwen4-max"
  "Fireworks backend の既定モデル。
jcode の Fireworks 既定 (docs/jcode-default-model.md) と同じ ID。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-fireworks-models
  '("accounts/fireworks/models/kimi-k3p1-pro"
    "accounts/fireworks/models/glm-5p4"
    "accounts/fireworks/models/deepseek-v4p1-flash-1214"
    "accounts/fireworks/models/deepseek-v4p1-flash"
    "accounts/fireworks/models/glm-5p3"
    "accounts/fireworks/models/glm-5p3-flash"
    "accounts/fireworks/models/kimi-k3"
    "accounts/fireworks/models/minimax-m4"
    "accounts/fireworks/models/minimax-m3"
    "accounts/fireworks/models/minimax-m3p1-flash"
    "accounts/fireworks/models/gpt-oss-120b"
    "accounts/fireworks/models/qwen3p8-max")
  "Fireworks の `/model' に並べるモデル (既定モデルは除く)。
2026-12-30 に GET /v1/models で確認した serverless のテキストモデル。
routers/ の spot 系は入れていない。"
  :type '(repeat string)
  :group 'my-lispm)

(defcustom my/lispm-ollama-cloud-url "https://ollama.com/v1"
  "Ollama Cloud の OpenAI 互換 API の base URL。
`:api openai' のとき LispM が /chat/completions を足す。
ローカルの Ollama (http://localhost:11434/v1) とは別物。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-ollama-cloud-env-file "~/.config/jcode/ollama.env"
  "OLLAMA_API_KEY を書いた env ファイル。
jcode の Ollama ログインが保存する。sops 配備ではない。"
  :type 'file
  :group 'my-lispm)

(defcustom my/lispm-ollama-cloud-model "kimi-k3.1-pro"
  "Ollama Cloud backend の既定モデル。
2026-12-30 に streaming・tools・reasoning_effort を通した。"
  :type 'string
  :group 'my-lispm)

(defcustom my/lispm-ollama-cloud-models
  '("deepseek-v4.1-flash"
    "deepseek-v4-pro:0813"
    "glm-5.4"
    "glm-5.3"
    "glm-5.3-flash"
    "kimi-k2.7-code"
    "kimi-k3"
    "minimax-m3"
    "minimax-m3.1-flash"
    "gpt-oss:120b"
    "gpt-oss:20b"
    "mistral-large-4"
    "gemma4:31b"
    "nemotron-3-super"
    "mimo-v2.6-pro"
    "mimo-v2.6-flash")
  "Ollama Cloud の `/model' に並べるモデル (既定モデルは除く)。
2026-12-30 に GET /v1/models で確認した ID。"
  :type '(repeat string)
  :group 'my-lispm)

(defun my/lispm-omniroute-key ()
  "OmniRoute の API キーを返す。無ければ `user-error'。"
  (let ((program my/lispm-omniroute-key-program))
    (unless (file-executable-p program)
      (user-error "OmniRoute のキーヘルパが無い: %s (home-manager switch が必要)" program))
    (with-temp-buffer
      (let ((status (call-process program nil t nil)))
        (unless (eq status 0)
          (user-error "OmniRoute のキーを読めない (%s): %s"
                      program (string-trim (buffer-string)))))
      (let ((key (string-trim (buffer-string))))
        (when (string-empty-p key)
          (user-error "OmniRoute のキーが空 (%s)" program))
        key))))

(defun my/lispm-env-file-value (file variable)
  "FILE の `VARIABLE=VALUE' 行から VALUE を返す。
`export ' の前置きと、値全体を囲む引用符は剥がす。値が無ければ `user-error'。
秘密値はメッセージに出さない。"
  (let ((file (expand-file-name file)))
    (unless (file-readable-p file)
      (user-error "%s が読めない (jcode でログインしたか確認)" file))
    (let ((value
           (with-temp-buffer
             (insert-file-contents file)
             (goto-char (point-min))
             (let ((case-fold-search nil)
                   (pattern (format "^[ \t]*\\(?:export[ \t]+\\)?%s=\\(.*\\)$"
                                    (regexp-quote variable)))
                   found)
               (while (and (not found) (re-search-forward pattern nil t))
                 (setq found (string-trim (match-string 1))))
               found))))
      (when (string-empty-p (or value ""))
        (user-error "%s に %s が無い" file variable))
      (replace-regexp-in-string "\\`[\"']\\(.*\\)[\"']\\'" "\\1" value))))

(defun my/lispm-env-key (variable file)
  "VARIABLE の環境変数、無ければ FILE の `VARIABLE=...' からキーを返す。
デーモンの環境に export が無くても FILE から読めるようにする。"
  (or (let ((env (getenv variable)))
        (and env (not (string-empty-p env)) env))
      (my/lispm-env-file-value file variable)))

(defun my/lispm-fireworks-key ()
  "Fireworks の API キーを返す。"
  (my/lispm-env-key "FIREWORKS_API_KEY" my/lispm-fireworks-env-file))

(defun my/lispm-ollama-cloud-key ()
  "Ollama Cloud の API キーを返す。"
  (my/lispm-env-key "OLLAMA_API_KEY" my/lispm-ollama-cloud-env-file))

(defun my/lispm-omniroute-backend ()
  "OmniRoute を指す `lispm-backends' のエントリ (NAME . PLIST)。"
  `(omniroute
    :api anthropic
    :url ,my/lispm-omniroute-url
    :model ,my/lispm-model
    :max-tokens nil
    :key my/lispm-omniroute-key
    :features (streaming adaptive-thinking fallbacks eager-input tool-errors)))

(defun my/lispm-fireworks-backend ()
  "Fireworks を指す `lispm-backends' のエントリ (NAME . PLIST)。
OpenAI Chat Completions 形。`:max-tokens' は書かず `lispm-max-tokens'
(64000) を使う。Fireworks も 64000 を受け付ける (2026-12-30 実測)。"
  `(fireworks
    :api openai
    :url ,my/lispm-fireworks-url
    :model ,my/lispm-fireworks-model
    :models ,(copy-sequence my/lispm-fireworks-models)
    :key my/lispm-fireworks-key
    :features (streaming reasoning-effort stream-usage)))

(defun my/lispm-ollama-cloud-backend ()
  "Ollama Cloud を指す `lispm-backends' のエントリ (NAME . PLIST)。
OpenAI Chat Completions 形。`:max-tokens' は書かず `lispm-max-tokens'
(64000) を使う。Ollama Cloud も 64000 を受け付ける (2026-12-30 実測)。"
  `(ollama-cloud
    :api openai
    :url ,my/lispm-ollama-cloud-url
    :model ,my/lispm-ollama-cloud-model
    :models ,(copy-sequence my/lispm-ollama-cloud-models)
    :key my/lispm-ollama-cloud-key
    :features (streaming reasoning-effort stream-usage)))

(defun my/lispm-setup-backends ()
  "LispM の既定を OmniRoute の `my/lispm-model' にし、Fireworks と
Ollama Cloud を `lispm-backends' に足す。冪等。
上流の openai / anthropic エントリは残す (キーを足せば使える)。
`lispm-backend' を名前で明示するのは、キーを関数で渡す backend は
`lispm-backend-key-at-hand-p' が nil を返すため、自動選択に拾われないから。
Fireworks と Ollama Cloud も同じ理由で、`/model' の provider 選択から
明示的に選ぶ。"
  (let ((entries (list (my/lispm-omniroute-backend)
                       (my/lispm-fireworks-backend)
                       (my/lispm-ollama-cloud-backend))))
    (dolist (entry (reverse entries))
      (setq lispm-backends
            (cons entry (assq-delete-all (car entry) lispm-backends)))))
  (setq lispm-backend (car (my/lispm-omniroute-backend))
        lispm-model my/lispm-model
        lispm-effort my/lispm-effort)
  ;; タイトル生成 (lispm-title.el) とメモリ要約 (lispm-memory.el) は
  ;; 裏で走る副作用リクエスト。どちらも effort は low 固定なので、モデルは
  ;; ピンせず上の既定に従わせる (= これらも Opus 5.6)。
  lispm-model)

(defun my/lispm-setup-omniroute ()
  "`my/lispm-setup-backends' の旧名。互換のために残す。"
  (my/lispm-setup-backends))

(provide 'my-lispm-omniroute)
;;; my-lispm-omniroute.el ends here
