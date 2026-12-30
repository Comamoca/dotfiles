;;; my-lispm-omniroute.el --- LispM を OmniRoute の Opus 5.6 に向ける -*- lexical-binding: t; -*-

;;; Commentary:

;; LispM (lispm-agent) の既定モデルを claude-opus-5-6 にする。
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

(defun my/lispm-omniroute-backend ()
  "OmniRoute を指す `lispm-backends' のエントリ (NAME . PLIST)。"
  `(omniroute
    :api anthropic
    :url ,my/lispm-omniroute-url
    :model ,my/lispm-model
    :max-tokens nil
    :key my/lispm-omniroute-key
    :features (streaming adaptive-thinking fallbacks eager-input tool-errors)))

(defun my/lispm-setup-omniroute ()
  "LispM の既定を OmniRoute の `my/lispm-model' にする。冪等。
上流の openai / anthropic エントリは残す (キーを足せば使える)。
`lispm-backend' を名前で明示するのは、キーを関数で渡す backend は
`lispm-backend-key-at-hand-p' が nil を返すため、自動選択に拾われないから。"
  (let ((entry (my/lispm-omniroute-backend)))
    (setq lispm-backends
          (cons entry (assq-delete-all (car entry) lispm-backends))))
  (setq lispm-backend (car (my/lispm-omniroute-backend))
        lispm-model my/lispm-model
        lispm-effort my/lispm-effort)
  ;; タイトル生成 (lispm-title.el) とメモリ要約 (lispm-memory.el) は
  ;; 裏で走る副作用リクエスト。どちらも effort は low 固定なので、モデルは
  ;; ピンせず上の既定に従わせる (= これらも Opus 5.6)。
  lispm-model)

(provide 'my-lispm-omniroute)
;;; my-lispm-omniroute.el ends here
