;; -*- lexical-binding: t -*-

;; Nix の emacsWithPackages が全パッケージの load-path を管理しているが、
;; autoload / theme-path の設定には package-initialize が必須。
;; leaf のインストールチェックは Nix 管理のため不要（emacs.nix L517 に含まれる）。
;; treesit-ready-p の事前定義は autoload のエラー防止に必要（Emacs tree-sitter 非対応ビルド用）。
(unless (fboundp 'treesit-ready-p)
  (defalias 'treesit-ready-p (lambda (&rest _) nil)))

(customize-set-variable
 'package-archives '(("org" . "https://orgmode.org/elpa/")
                     ("melpa" . "https://melpa.org/packages/")
                     ("gnu" . "https://elpa.gnu.org/packages/")))
(package-initialize)

(leaf leaf-keywords
  :init
  :config
  (leaf-keywords-init))

;; ================================================
;; 起動時間計測
;; ================================================

(defconst my/before-load-init-time (current-time)
  "Time when init.el started loading.")

(defun my/load-init-time ()
  "Loading time of user init files including time for `after-init-hook'."
  (let ((time1 (float-time
                (time-subtract after-init-time my/before-load-init-time)))
        (time2 (float-time
                (time-subtract (current-time) my/before-load-init-time)))
        (inhibit-message nil))
    (message (concat "Loading init files: %.0f [msec], "
                     "of which %.0f [msec] for `after-init-hook'.")
             (* 1000 time1) (* 1000 (- time2 time1)))))
(add-hook 'after-init-hook #'my/load-init-time t)

(defun my/emacs-init-time ()
  "Emacs booting time in msec."
  (interactive)
  (let ((inhibit-message nil))
    (message "Emacs booting time: %.0f [msec] = `emacs-init-time'."
             (* 1000
                (float-time (time-subtract after-init-time before-init-time))))))
(add-hook 'after-init-hook #'my/emacs-init-time)



;; ================================================

;; Theme
(leaf catppuccin-theme 
  :preface
  :config
  (load-theme 'catppuccin t))

;; MiniBuffer UI
(leaf vertico
  :require orderless
  :config
  (defvar vertico-count 10)
  ;; Completion style config
  (setq completion-styles '(orderless basic)
        completion-auto-help nil
        completion-category-overrides '((file (styles basic partial-completion))))
  :init 
  (vertico-mode))

(leaf vertico-posframe
  :after (vertico posframe)
  :config
  (defun my/vertico-posframe-get-size (buffer)
    "Width: 2/3 of frame, Height: 1.5x vertico-count."
    (let* ((width (round (* (frame-width) 0.55)))
           (height (round (* (+ vertico-count 1) 1.5))))
      (list :width width :height height
            :min-width width :min-height height
            :max-width width :max-height height)))
  (setq vertico-posframe-size-function #'my/vertico-posframe-get-size)
  (vertico-posframe-mode 1)

  ;; posframe などの子フレームが surrogate minibuffer frame を作成する関係で、
  ;; delete-frame 時に "Attempt to delete a surrogate minibuffer frame"
  ;; エラーが発生するのを防ぐ。
  ;; 対象フレームの子フレームを先に削除してから本体を削除する。
  ;; それでも surrogate の関係で削除できない場合は静かにスキップする。
  (advice-add 'delete-frame :around
              (lambda (orig-fun frame &optional force)
                "Delete child frames before deleting FRAME to avoid
surrogate minibuffer frame errors."
                (let ((frame (or frame (selected-frame))))
                  ;; 対象フレームの子フレームを先に削除
                  (dolist (f (frame-list))
                    (when (and (frame-live-p f)
                               (not (eq f frame))
                               (eq (frame-parent f) frame))
                      (let ((delete-frame-functions nil))
                        (ignore-errors (delete-frame f force)))))
                  ;; 本体の削除
                  (condition-case err
                      (funcall orig-fun frame force)
                    (error
                     (unless (string-match-p "Attempt to delete a surrogate minibuffer frame"
                                             (error-message-string err))
                       (signal (car err) (cdr err)))))))))


;; Completion Styles
(leaf orderless)

(leaf hotfuzz)

;; Completing read functions
(leaf consult
  :require t
  :init
  ;; consult-buffer 等は consult ロード済みを前提とするため、
  ;; evil のキーマップが存在してからバインドする（:after evil 相当）
  (with-eval-after-load 'evil
    (define-key evil-normal-state-map (kbd "SPC i") #'consult-buffer)
    (define-key evil-normal-state-map (kbd "C-c l") #'consult-line)
    (define-key evil-normal-state-map (kbd "C-l") #'consult-line))
  :bind* (("C-." . embark-act)))

(leaf consult-dir)

;; Embark
(leaf embark
  :after evil
  :bind ((:evil-normal-state-map
          ("C-." . embark-act)
          ("C--" . embark-export))
         (:evil-insert-state-map
          ("C-." . embark-act))))

;; affe
(leaf affe)

;; For consult
(leaf embark-consult
  :bind ((:minibuffer-mode-map
          ("M-." . embark-dwin)
          ("C-." . embark-act))))

;; Vim Keybind
;; insert state の C-h はカーソル前の一文字を削除する。
;; `evil-delete-backward-char-and-join' は行頭で前の行と連結してしまうため使わない。
(defun my/evil-insert-delete-backward-char ()
  "Delete one character before point.
Do nothing at the beginning of a line, so lines are never joined."
  (interactive)
  (unless (bolp)
    (delete-region (1- (point)) (point))))

(leaf evil
  :require t
  :init
  ;; C-u を Vim と同じくスクロールアップに割り当てる。evil を読む前に設定する
  ;; 必要があるので `:init' に置く。
  (setq evil-want-C-u-scroll t)
  :bind ((:evil-normal-state-map
          ("C-j" . evil-scroll-down)
          ("C-k" . evil-scroll-up))
         (:evil-insert-state-map
	  ;; ("C-j" . newline-and-indent)
	  ("C-h" . my/evil-insert-delete-backward-char)))
  :config
  (setq evil-backspace-join-lines t)
  (evil-mode 1))

(leaf ace-window
  :bind ((:evil-normal-state-map
          ("C-w C-w" . ace-window)))
  :config
  (setq aw-keys '(?a ?s ?d ?f ?h ?j ?k ?l)))

;; ================================================
;; Evil のリーダーキー (general.el)
;; ================================================
;; `general-create-definer' で SPC リーダーを定義する。`:prefix' はキー列を
;; 前方連結するだけで独立したプレフィックスキーマップを作らないので、既存の
;; SPC バインディングはそのまま残る。
(require 'general)

(general-evil-setup t)

;; Normal / Visual state のリーダー。
(general-create-definer my/leader-keys
  :states '(normal visual)
  :prefix "SPC")

;; それ以外の state 用のリーダー。evil の state map に無いキーは global map が
;; 使われるので、M-SPC を global map に置くと Insert / Emacs state でも引ける。
(general-create-definer my/global-leader-keys
  :keymaps 'global
  :prefix "M-SPC"
  ;; M-SPC は `cycle-spacing' に割り当てられていて、そのままでは長いキー列を
  ;; 定義できない。明示的にプレフィックスコマンドにして置き換える。
  :prefix-command 'my/global-leader-prefix-command)

;; Puni (構造編集)。puni 自体の有効化は下の puni の leaf で行う。
(my/leader-keys
  "p"  '(:ignore t :which-key "puni")
  "ps" '(puni-slurp-forward :which-key "slurp forward")
  "pb" '(puni-barf-forward :which-key "barf forward")
  "pS" '(puni-slurp-backward :which-key "slurp backward")
  "pB" '(puni-barf-backward :which-key "barf backward")
  "pu" '(puni-splice :which-key "splice")
  "px" '(puni-split :which-key "split")
  "pt" '(puni-transpose :which-key "transpose")
  "pr" '(puni-raise :which-key "raise")
  "pw" '(puni-wrap-round :which-key "wrap round")
  "pc" '(puni-wrap-curly :which-key "wrap curly"))

(my/global-leader-keys
  "p"  '(:ignore t :which-key "puni")
  "ps" '(puni-slurp-forward :which-key "slurp forward")
  "pb" '(puni-barf-forward :which-key "barf forward")
  "pS" '(puni-slurp-backward :which-key "slurp backward")
  "pB" '(puni-barf-backward :which-key "barf backward")
  "pu" '(puni-splice :which-key "splice")
  "px" '(puni-split :which-key "split")
  "pt" '(puni-transpose :which-key "transpose")
  "pr" '(puni-raise :which-key "raise")
  "pw" '(puni-wrap-round :which-key "wrap round")
  "pc" '(puni-wrap-curly :which-key "wrap curly"))

;; Insert state からも構造編集できるようにする。
(general-define-key
  :states 'insert
  "M-]" #'puni-slurp-forward
  "M-[" #'puni-barf-forward
  "C-c (" #'puni-wrap-round
  "C-c {" #'puni-wrap-curly)

;; Structured editing 
(leaf puni
  :bind (("C--" . puni-expand-region)
         (:evil-insert-state-map
          ("s" . nil)
	  ;; ("sd" . puni-splice)
          ("C-p" . puni-slurp-forward)
          ("C-n" . puni-barf-forward)))
  :init
  (puni-global-mode))

;; プレフィックスキーの候補表示
;; `after-init-hook' だと init.el を読み直したときに有効にならないので、
;; ロード直後に自分で有効にする。
(leaf which-key
  :require t
  :init
  ;; 既定の 1.0 秒だと hydra に比べて表示が遅く感じるので短くする。0 は不具合の
  ;; 報告があり非推奨。ロード時に `which-key-echo-keystrokes' の計算にも使われる
  ;; ので `:init' に置く。
  (setq which-key-idle-delay 0.2)
  ;; 一度表示したあと、続きのキーの候補はほぼ待たずに出す。
  (setq which-key-idle-secondary-delay 0.05)
  :config
  (which-key-mode 1))

;; Indent guides
(leaf highlight-indent-guides)

;; Treesitter
(leaf treesit
  :custom
  ((treesit-font-lock-level . 4))
  :config
  (push '("\\.cshtml\\'" . web-mode) auto-mode-alist)
  (push '("\\.cs\\'" . csharp-ts-mode) auto-mode-alist)
  (push '("\\.ex\\'" . elixir-ts-mode) auto-mode-alist)
  (push '("\\.gleam\\'" . gleam-ts-mode) auto-mode-alist)
  (push '("\\.js\\'" . js-ts-mode) auto-mode-alist)
  (push '("\\.mjs\\'" . js-ts-mode) auto-mode-alist)
  (push '("\\.ts\\'" . typescript-ts-mode) auto-mode-alist)
  (push '("\\.tsx\\'" . tsx-ts-mode) auto-mode-alist)
  (push '("\\.rust\\'" . rust-ts-mode) auto-mode-alist)
  (push '("\\.typ\\'" . typst-ts-mode) auto-mode-alist) 
  (push '("\\.dat$" . ledger-mode) auto-mode-alist)
  (push '("\\.yaml" . yaml-ts-mode) auto-mode-alist)
  (push '("\\.html" . html-ts-mode) auto-mode-alist)
  (push '("\\.rs" . rust-ts-mode) auto-mode-alist)
  (push '("\\.yml" . yaml-ts-mode) auto-mode-alist)
  (push '("templates" . lisp-data-mode) auto-mode-alist)
  (push '(".aiderrules" . markdown-mode) auto-mode-alist)
  (push '("Dockerfile" . dockerfile-ts-mode) auto-mode-alist))

(leaf treesit-auto
  :require t
  :custom
  ((treesit-auto-install . nil)
   ;; emacs-daemon は --init-directory=/tmp/emacsd-{name} で起動するため
   ;; user-emacs-directory が /tmp 以下になり、treesit のデフォルト検索先
   ;; (user-emacs-directory/tree-sitter) が Nix 管理下の
   ;; ~/.emacs.d/tree-sitter (home.nix の createTreeSitterGrammars 参照) を
   ;; 見なくなる。ここで明示的に加える。
   (treesit-extra-load-path . `(,(expand-file-name "~/.emacs.d/tree-sitter"))))
  :config  
  (global-treesit-auto-mode)
  ;; (treesit-auto-install 'prompt)
  ;; (treesit-auto-add-to-auto-mode-alist 'all)
  )

;; Amber language (.ab) — no tree-sitter grammar / package exists yet,
;; so a minimal derived mode is enough to get lsp-mode to attach.
(define-derived-mode amber-mode prog-mode "Amber"
  "Major mode for editing Amber (.ab) source files."
  (setq-local comment-start "// ")
  (setq-local comment-end ""))

(add-to-list 'auto-mode-alist '("\\.ab\\'" . amber-mode))

;; for envrc
(leaf envrc)

;; Calendar 
(leaf calendar)

;; org-mode
(setq org-src-fontify-natively t)
;; src ブロックのフォント化を treesit ベースのモードで行う。
;; `org-src-get-lang-mode' は `major-mode-remap-alist' を参照しないため、
;; 文法がインストールされている言語は `org-src-lang-modes' で
;; 明示的に *-ts モードへマップする (対応がない言語は従来どおり)。
(with-eval-after-load 'org
  (dolist (lang '(("python" . python-ts)
                  ("bash" . bash-ts)
                  ("sh" . bash-ts)
                  ("shell" . bash-ts)
                  ("js" . js-ts)
                  ("javascript" . js-ts)
                  ("typescript" . typescript-ts)
                  ("tsx" . tsx-ts)
                  ("json" . json-ts)
                  ("yaml" . yaml-ts)
                  ("go" . go-ts)
                  ("rust" . rust-ts)
                  ("c" . c-ts)
                  ("c++" . c++-ts)
                  ("cpp" . c++-ts)
                  ("lua" . lua-ts)
                  ("nix" . nix-ts)
                  ("toml" . toml-ts)
                  ("css" . css-ts)
                  ("html" . html-ts)
                  ("gleam" . gleam-ts)
                  ("ruby" . ruby-ts)
                  ("markdown" . markdown-ts)
                  ("typst" . typst-ts)))
    (add-to-list 'org-src-lang-modes lang)))
(leaf org
  :after text-mode calendar
  :custom
  ((org-todo-keywords .
		      '((sequence "TODO(t)" "NEXT(n)" "PROG(i)" "WAIT(w@/!)" "|" "DONE(d!)" "CANCELED(c@)")))
   (org-default-notes-file . "notes.org")
   `(org-directory . ,(expand-file-name "~/.ghq/github.com/Comamoca/org"))
   `(diary-file-path . ,(format-time-string "diary/%Y/%m-%d.org"))
   `(memo-file-path . ,(format-time-string "memo/%Y/%m/%d.org"))
   `(diary-path . ,(concat org-directory "/diary"))
   (org-publish-use-timestamps-flag . nil)

   ;; org-capture
   (org-capture-templates .
			  '(("d" "Diary" plain (file diary-file-path)
			     "** 今日やったこと\n\n** 明日以降やりたいこと")
			    ("m" "Memo" plain (file memo-file-path) "")))

   (org-publish-project-alist .
			      '(("Diary"
				 :base-directory "~/.ghq/github.com/Comamoca/org/diary"
				 :base-extension "org"  
				 :recursive t
				 :publishing-directory  "~/.ghq/github.com/Comamoca/org/dist"
				 :publishing-function org-html-publish-to-html
				 :include ("index.org")
				 :exclude ())
				
				("Note"
				 :base-directory "~/.ghq/github.com/Comamoca/org/note"
				 :base-extension "org"  
				 :recursive t
				 :publishing-directory  "~/.ghq/github.com/Comamoca/org/note/dist"
				 :publishing-function org-html-publish-to-html
				 :auto-sitemap t
				 :include ("index.org")
				 :exclude ()
				 :html-head "<link rel=\"stylesheet\" href=\"https://unpkg.com/mvp.css\">"))))
  

  :hook
  (org-mode . org-nix-shell-mode)
  :config
  (set-language-environment "Japanese")
  (prefer-coding-system 'utf-8)
  (set-default 'buffer-file-coding-system 'utf-8)
  (setq org-confirm-babel-evaluate nil)

  (org-babel-do-load-languages
   'org-babel-load-languages
   '((C . t)
     (shell . t)
     (python . t)
     (clojure . t)
     (hy . t)
     (ruby . t)
     (sparql . t)
     (ledger . t)
     (verb . t)
     (gleam . t)))
  :bind ((:calendar-mode-map
          ("C-c c" . org-capture-from-calendar))))

;; org-mode の改行: electric-indent-mode によって `org-indent-line' が
;; 前の行や箇条書きの本文位置までインデントしてしまうので、
;; RET では常にインデントなし (行頭) で改行する。
;; 次の項目を作るのは org 標準の M-RET (`org-meta-return')、
;; チェックボックス付きの項目は M-S-RET (`org-insert-todo-heading')。
(defun my/org-return-no-indent ()
  "インデントせずに改行する `org-return'。
表とソースブロックの中では通常の `org-return' の挙動を保つ。"
  (interactive)
  (if (or (org-at-table-p) (org-in-src-block-p))
      (call-interactively #'org-return)
    (call-interactively #'org-return)
    (indent-line-to 0)))

(with-eval-after-load 'org
  (define-key org-mode-map (kbd "RET") #'my/org-return-no-indent)
  ;; アウトライン操作を M-矢印 から M-hjkl に置き換える。
  ;; M-h/j/k/l: 昇格・下へ・上へ・降格 (その行だけ / 項目を上下入れ替え)
  ;; M-H/J/K/L: 子ごと昇格・降格・入れ替え (M-S-矢印 相当)
  (dolist (binding '(("M-h" . org-metaleft)
                     ("M-j" . org-metadown)
                     ("M-k" . org-metaup)
                     ("M-l" . org-metaright)
                     ("M-H" . org-shiftmetaleft)
                     ("M-J" . org-shiftmetadown)
                     ("M-K" . org-shiftmetaup)
                     ("M-L" . org-shiftmetaright)))
    (define-key org-mode-map (kbd (car binding)) (cdr binding))))

(add-hook 'org-mode-hook
          (lambda ()
            (evil-define-key 'normal org-mode-map (kbd "TAB") #'org-cycle)
            (evil-define-key 'normal org-mode-map (kbd "C-<return>") (lambda ()
                                                                       (interactive)
                                                                       (vterm-toggle-insert-cd)
                                                                       (vterm-toggle-insert-cd)))))

;; org-journal
(leaf org-journal
  :after org
  :custom
  ((org-journal-time-format . "")
   (org-journal-time-prefix . "")
   `(org-journal-dir . ,(concat org-directory (format-time-string "/diary/%Y")))
   `(org-journal-file-format . ,(format-time-string "%m-%d.org"))) 
  :hook
  org-journal-after-header-create-hook
  :config
  (add-hook 'org-journal-after-header-create-hook (lambda ()
                                                    (insert-file-contents (concat org-directory "/templates/diary.org")))))


;; org-roam
(leaf org-roam
  :after org
  :custom
  (`(org-roam-directory . ,(expand-file-name "roam" org-directory))
   `(org-roam-db-location . ,(expand-file-name "~/.emacs.d/org-roam/database.db"))
   `(org-roam-index-file . ,(expand-file-name "index.org" org-roam-directory))
   (org-roam-capture-templates .
			       '(("d" "default" plain
				  "%?"
				  :if-new (file+head "%<%Y%m%d%H%M%S>-${slug}.org"
						     "#+title: ${title}\n")
				  :unnarrowed t)
				 ("r" "reference" plain
				  "%?"
				  :if-new (file+head "%<%Y%m%d%H%M%S>-${slug}.org"
						     "#+title: ${title}\n#+filetags: :reference:\n")
				  :unnarrowed t))))
  :bind (("C-c n r" . org-roam-node-find))
  :config
  (org-roam-db-autosync-mode))

;; Deft
;; For search roam files.
(leaf deft
  :after org-roam-mode
  :custom
  ((deft-extensions . '("txt" "tex" "org"))
   `(deft-directory . ,(expand-file-name "roam" org-directory)))
  :bind ("C-c n d" . deft))

(leaf org-roam-ui)

;; org-capture から org-roam ノートを作成するための設定
(with-eval-after-load 'org-roam
  (defun my/org-roam-capture-target ()
    "Create a new org-roam node file and set it as the org-capture target."
    (interactive)
    (let* ((title (read-string "Title: "))
           (slug (org-roam-node-slugify title))
           (file (expand-file-name
                  (format "%s-%s.org"
                          (format-time-string "%Y%m%d%H%M%S")
                          slug)
                  org-roam-directory)))
      (find-file file)
      (insert "#+title: " title "\n\n")
      (org-id-get-create)
      (goto-char (point-min))))

  ;; 古い "r" エントリがあれば削除してから追加
  (setq org-capture-templates
        (seq-remove (lambda (tmpl) (string= (car tmpl) "r"))
                    org-capture-templates))
  (add-to-list 'org-capture-templates
               '("r" "Roam" plain (function my/org-roam-capture-target)
                 "%?"
                 :unnarrowed t) t))

;; org-bullets
(leaf org-bullets
  :after org)

;; org-modern
(leaf org-modern
  :after org
  :config
  ;; 見出し記号は折りたたみ状態ではなく階層で決める (fold → replace)。
  ;; 記号は階層 1, 2, 3... の順に使われ、足りない階層は最後の記号を繰り返す。
  (setq org-modern-star 'replace
        org-modern-replace-stars "◉○◈◇✳")
  (setq org-modern-list '((?* . "•")
                          (?+ . "•")
                          (?- . "•")))
  :init
  (with-eval-after-load 'org (global-org-modern-mode)))

;; org-transclusion — リンク先の内容をインライン展開
(leaf org-transclusion
  :after org
  :bind (:org-mode-map
         ("C-c t" . org-transclusion-mode))
  :config
  (setq org-transclusion-exclude-elements '(property-drawer keyword))
  ;; org-roam の ID リンクに対して transclusion を有効化
  (add-to-list 'org-transclusion-extensions 'org-roam)
  :init
  (with-eval-after-load 'org
    (require 'org-transclusion)
    (require 'org-transclusion-org-roam nil t)))

;; org-kanban: TODO キーワードを列にしたカンバンボードを
;; #+BEGIN: kanban 動的ブロックとして描画する
;; https://github.com/gizmomogwai/org-kanban
(leaf org-kanban
  ;; :require はしない。leaf が各コマンドの autoload を張り、
  ;; #+BEGIN: kanban の描画関数もパッケージ側で autoload されているので、
  ;; 実際に使うまでロードしない (未インストールでも org のロードが壊れない)
  :after org
  :custom ((org-kanban/layout . '("..." . 24)))
  :bind ((:org-mode-map
          ("C-c k i" . org-kanban/initialize)
          ("C-c k c" . org-kanban/configure-block)
          ;; 以下はカンバン表の行にカーソルを置いて使う
          ("C-c k s" . org-kanban/shift)
          ("C-c k n" . org-kanban/next)
          ("C-c k p" . org-kanban/prev)
          ("C-c k K" . org-kanban/move-subtree-up)
          ("C-c k J" . org-kanban/move-subtree-down))))

;; org-babel
(leaf ob-hy)

(leaf ob-gleam)

(leaf org-nix-shell)

;; om-dash は表の列幅を `length' (文字数) で計算するため、全角文字を含む
;; 行だけ右端がずれる。表を挿入した直後に `org-table-align' で表示幅基準に
;; 揃え直す。非同期更新の子プロセス (`my/om-dash-async--child-form') にも
;; 同じ advice が要るので、定義をフォームとして保持し、親では eval し、
;; 子へは埋め込んで渡す。
(defconst my/om-dash-realign-table-def
  '(defun my/om-dash-realign-table (orig &rest args)
     "Call ORIG with ARGS, then realign the inserted table by display width."
     (let ((start (point))
           (end (copy-marker (point) t)))
       (prog1 (apply orig args)
         (save-excursion
           (goto-char start)
           (skip-chars-forward " \t\n")
           (when (org-at-table-p)
             (org-table-align)))
         (goto-char end)
         (set-marker end nil))))
  "Definition of `my/om-dash-realign-table', shared with async children.")

(eval my/om-dash-realign-table-def t)

(with-eval-after-load 'om-dash
  (advice-add 'om-dash--insert-table :around #'my/om-dash-realign-table))

(leaf om-dash
  :after org
  :config
  ;; org ファイルを開いた時に om-dash をロードして
  ;; #+BEGIN: om-dash-* 動的ブロックを解釈できるようにする
  (add-hook 'org-mode-hook #'my/om-dash-load-for-org))

;; om-dash の動的ブロック更新を非同期化するために async を使用する。
;; 関数内で require すると `async-inject-variables' がマクロ展開時に
;; 未定義になるため、トップレベルでロードしておく。
;; パッケージが無い環境（古いビルド）でも init が失敗しないよう
;; エラーを抑制する。async が無い場合は自動更新が無効になるだけ。
(require 'async nil t)

(defvar my/om-dash-auto-update-dir
  (expand-file-name "~/.ghq/github.com/Comamoca/org/project")
  "Directory whose org files get om-dash dynamic blocks refreshed on open.
Only files under this directory are refreshed automatically, so that
ordinary org files are never touched.")

(defvar my/om-dash-auto-update-delay 0.5
  "Idle seconds to wait before starting an automatic om-dash refresh.
Lets the buffer be displayed and flycheck's initial org-lint run settle
before the refresh starts.")

(defvar my/om-dash-async-timeout 120
  "Seconds after which a pending om-dash child process is abandoned.
Guards against a hung `gh' call leaving the buffer state stuck.")

(defvar-local my/om-dash-async--process nil
  "Async process currently refreshing this buffer's om-dash blocks.")

(defvar-local my/om-dash-async--flycheck-was-on nil
  "Non-nil if `flycheck-mode' was enabled before the running refresh.")

(defvar-local my/om-dash-async--watchdog nil
  "Timer that abandons a refresh that never completes.")

(defun my/om-dash-auto-update-buffer-p (&optional buf)
  "Return non-nil if BUF is an org file eligible for automatic refresh."
  (with-current-buffer (or buf (current-buffer))
    (let ((file (buffer-file-name)))
      (and file
           (derived-mode-p 'org-mode)
           (file-in-directory-p file my/om-dash-auto-update-dir)))))

(defun my/om-dash-async--collect-blocks ()
  "Return a list of om-dash dynamic blocks in the current buffer.
Each entry is a plist with :marker, :text and :level.  :level is
resolved here, in the real buffer, because `om-dash--choose-level' needs
the surrounding outline that the child process does not have."
  (let (blocks)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward org-dblock-start-re nil t)
        (beginning-of-line)
        (when-let* ((bounds (my/om-dash-async--block-bounds)))
          (push (list :marker (copy-marker (car bounds))
                      :text (buffer-substring-no-properties
                             (car bounds) (cdr bounds))
                      :level (my/om-dash-async--block-level))
                blocks))
        (forward-line 1)))
    (nreverse blocks)))

(defun my/om-dash-async--block-bounds ()
  "Return (BEGIN . END) of the om-dash block starting on the current line.
Return nil when there is none, when it is unterminated, or when it is
only quoted inside a source or example block.
This matches text instead of using `org-element-at-point': a rendered
block contains a heading, and org-element ends the section there, so it
parses the #+BEGIN: line as a plain paragraph."
  (save-excursion
    (beginning-of-line)
    (when (and (looking-at org-dblock-start-re)
               (string-prefix-p "om-dash-" (match-string-no-properties 1))
               (not (org-in-block-p '("src" "example" "export" "comment"))))
      (let ((begin (point))
            (next (save-excursion
                    (end-of-line)
                    (and (re-search-forward org-dblock-start-re nil t)
                         (match-beginning 0)))))
        (when (re-search-forward org-dblock-end-re next t)
          (goto-char (match-beginning 0))
          (cons begin (line-end-position)))))))

(defun my/om-dash-async--block-level ()
  "Return the heading level for the block starting on the current line.
A rendered block keeps its level.  `om-dash--choose-level' skips
invisible headings, so its answer would depend on what is folded."
  (save-excursion
    (forward-line 1)
    (if (looking-at org-outline-regexp-bol)
        (org-outline-level)
      (forward-line -1)
      (om-dash--choose-level))))

(defun my/om-dash-async--directory ()
  "Return the directory the om-dash commands of this buffer should run in.
`gh' falls back to the repository of its working directory when a block
says :repo \"\".  A note visited directly would then query the org
repository, so use the checkout of the note's own project instead."
  (let ((checkout (and buffer-file-name
                       (file-equal-p default-directory
                                     (file-name-directory buffer-file-name))
                       (expand-file-name
                        (my/project-index--file-slug buffer-file-name)
                        my/project-index-repos-dir))))
    (if (and checkout (file-directory-p checkout))
        (file-name-as-directory checkout)
      default-directory)))

(defun my/om-dash-async--child-form (blocks)
  "Build the lambda evaluated in the child process to render BLOCKS.
Each block is rendered in its own temp buffer and the results are
returned in the same order as BLOCKS.  A block that fails to render
yields nil, so one broken block cannot discard the whole refresh."
  (let ((jobs (mapcar (lambda (b)
                        (cons (plist-get b :text) (plist-get b :level)))
                      blocks))
        (load-path-var (async-inject-variables "\\`load-path\\'"))
        (exec-path-var (async-inject-variables "\\`exec-path\\'"))
        (todo-var (async-inject-variables "\\`org-todo-keywords\\'"))
        (om-dash-vars (async-inject-variables "\\`om-dash-"))
        (shell-file-name-var (async-inject-variables "\\`shell-file-name\\'"))
        (shell-command-switch-var
         (async-inject-variables "\\`shell-command-switch\\'"))
        (default-dir (my/om-dash-async--directory)))
    `(lambda ()
       ,load-path-var
       ;; Child processes are short lived; JIT native compilation would
       ;; cost far more than the rendering itself.
       (when (boundp 'native-comp-jit-compilation)
         (setq native-comp-jit-compilation nil))
       (require 'cl-lib)
       (require 'org)
       (require 'om-dash)
       ,my/om-dash-realign-table-def
       (advice-add 'om-dash--insert-table :around #'my/om-dash-realign-table)
       ,todo-var
       ,om-dash-vars
       ,exec-path-var
       ,shell-file-name-var
       ,shell-command-switch-var
       ;; `gh ... | jq ...' hides a failing gh behind jq's exit status, and
       ;; the block would be overwritten with an incomplete table.
       (when-let* ((bash (executable-find "bash")))
         (setq shell-file-name bash)
         (advice-add 'om-dash--shell-run :filter-args
                     (lambda (args)
                       (cons (concat "set -o pipefail; " (car args))
                             (cdr args)))))
       (let ((default-directory ,default-dir))
         (mapcar
          (lambda (job)
            (condition-case nil
                (let ((text (car job))
                      (level (cdr job)))
                  (with-temp-buffer
                    (insert text)
                    (org-mode)
                    ;; The temp buffer has no surrounding outline, so feed
                    ;; om-dash the level computed in the parent buffer.
                    (cl-letf (((symbol-function 'om-dash--choose-level)
                               (lambda () level)))
                      (goto-char (point-min))
                      (org-update-dblock))
                    (buffer-substring-no-properties (point-min) (point-max))))
              (error nil)))
          ',jobs)))))

(defun my/om-dash-async-update-dblocks (buf)
  "Refresh all om-dash dynamic blocks in BUF without blocking Emacs.
Every block is rendered by a single child Emacs process, so the
synchronous shell commands om-dash runs never stall the UI."
  (when (and (buffer-live-p buf) (fboundp 'async-start))
    (with-current-buffer buf
      ;; A refresh is already in flight; its result will be current enough.
      (unless (process-live-p my/om-dash-async--process)
        (require 'om-dash)
        (let ((blocks (my/om-dash-async--collect-blocks)))
          (when blocks
            ;; org-lint would flag the half-written blocks the child is about
            ;; to replace, so silence flycheck until the refresh lands.
            (setq my/om-dash-async--flycheck-was-on
                  (bound-and-true-p flycheck-mode))
            (when my/om-dash-async--flycheck-was-on (flycheck-mode -1))
            (setq my/om-dash-async--process
                  (async-start
                   (my/om-dash-async--child-form blocks)
                   (lambda (results)
                     (my/om-dash-async--finish buf blocks results))))
            (setq my/om-dash-async--watchdog
                  (run-with-timer
                   my/om-dash-async-timeout nil
                   (lambda () (my/om-dash-async--abandon buf))))))))))

(defun my/om-dash-async--abandon (buf)
  "Give up on the refresh running in BUF and restore its state."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (process-live-p my/om-dash-async--process)
        (delete-process my/om-dash-async--process))
      (message "om-dash: refresh of %s timed out" (buffer-name buf))
      (my/om-dash-async--cleanup buf))))

(defun my/om-dash-async--cleanup (buf)
  "Clear the refresh state of BUF and restore flycheck."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (timerp my/om-dash-async--watchdog)
        (cancel-timer my/om-dash-async--watchdog))
      (setq my/om-dash-async--watchdog nil
            my/om-dash-async--process nil)
      (when my/om-dash-async--flycheck-was-on
        (setq my/om-dash-async--flycheck-was-on nil)
        (flycheck-mode 1)
        (flycheck-buffer)))))

(defun my/om-dash-async--finish (buf blocks results)
  "Write RESULTS for BLOCKS back into BUF.
A block is replaced only when the text at its marker still matches what
was sent to the child, so edits made while the refresh ran are kept.
Blocks are applied back-to-front: a block can start exactly where the
previous one ends, and replacing the earlier block first would drag the
later block's marker onto the freshly inserted text."
  (unwind-protect
      ;; Reversing below pairs blocks with results positionally, so a
      ;; truncated result list must be rejected outright rather than
      ;; misapplied to the wrong blocks.
      (when (and (buffer-live-p buf)
                 (listp results)
                 (= (length results) (length blocks)))
        (with-current-buffer buf
          (let ((inhibit-read-only t)
                (blocks (reverse blocks))
                (results (reverse results)))
            (my/org-keep-folds
             (lambda ()
               (save-excursion
                 (while (and blocks results)
                   (my/om-dash-async--replace-block
                    (pop blocks) (pop results)))))))))
    (my/om-dash-async--cleanup buf)))

(defun my/om-dash-async--replace-block (block result)
  "Replace BLOCK with RESULT if BLOCK is still untouched in the buffer."
  (let ((marker (plist-get block :marker))
        (text (plist-get block :text)))
    ;; An unchanged result must not mark the buffer as modified.
    (when (and (stringp result)
               (marker-buffer marker)
               (not (string-equal text result)))
      (goto-char marker)
      (when-let* ((bounds (my/om-dash-async--block-bounds)))
        ;; Only touch the block if it is byte-for-byte what we rendered
        ;; from, so a concurrent edit is never clobbered.
        (when (string-equal text (buffer-substring-no-properties
                                  (car bounds) (cdr bounds)))
          ;; Edits only what differs, so point stays where the user left it.
          (replace-region-contents (car bounds) (cdr bounds) result 0.5))))))

;; 動的ブロックの更新は中身を消して書き直すため、畳んでいた見出しが開いて
;; しまう。更新の前後で見出しの折り畳みを記録・復元する。
(defun my/org-map-heading-keys (fn)
  "Call FN at each heading with a key that survives a block update.
The key is the title without its TODO keyword (om-dash flips TODO and
DONE) plus a counter that tells equal titles apart."
  (let ((seen (make-hash-table :test #'equal)))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward org-outline-regexp-bol nil t)
        (beginning-of-line)
        (let ((title (substring-no-properties
                      (or (org-get-heading t t t t) ""))))
          (save-excursion
            (funcall fn (cons title (cl-incf (gethash title seen 0))))))
        (end-of-line)))))

(defun my/org-fold-state-at-heading ()
  "Return how the visible heading at point is folded.
The value is `subtree', `entry' (child headings still show) or nil."
  (when (and (not (org-invisible-p (point)))
             (org-fold-folded-p (line-end-position)))
    (let ((level (org-outline-level)))
      (if (and (outline-next-heading)
               (> (org-outline-level) level)
               (not (org-invisible-p (point))))
          'entry
        'subtree))))

(defun my/org-keep-folds (fn &rest args)
  "Apply FN to ARGS, then fold the headings that were folded before.
Also used as :around advice for `org-update-dblock'."
  (if (not (derived-mode-p 'org-mode))
      (apply fn args)
    (let ((states (make-hash-table :test #'equal)))
      (my/org-map-heading-keys
       (lambda (key)
         (when-let* ((state (my/org-fold-state-at-heading)))
           (puthash key state states))))
      (prog1 (apply fn args)
        (unless (hash-table-empty-p states)
          (my/org-map-heading-keys
           (lambda (key)
             (pcase (gethash key states)
               ('subtree (org-fold-hide-subtree))
               ('entry (org-fold-hide-entry))))))))))

(with-eval-after-load 'org
  (advice-add 'org-update-dblock :around #'my/org-keep-folds))

(defun my/om-dash-refresh (&optional buf)
  "Refresh om-dash dynamic blocks in BUF (default: current buffer)."
  (interactive)
  (my/om-dash-async-update-dblocks (or buf (current-buffer))))

(defun my/om-dash-refresh-when-visible (buf)
  "Refresh the om-dash blocks of BUF now, or once BUF is displayed.
The dashboard agenda visits every project note in the background;
refreshing them all would start one Emacs and several `gh' per note."
  (when (buffer-live-p buf)
    (if (get-buffer-window buf t)
        (my/om-dash-async-update-dblocks buf)
      (with-current-buffer buf
        (add-hook 'window-buffer-change-functions
                  #'my/om-dash-refresh-on-display nil t)))))

(defun my/om-dash-refresh-on-display (window)
  "Run the refresh that was postponed until WINDOW showed its buffer."
  (let ((buf (window-buffer window)))
    (with-current-buffer buf
      (remove-hook 'window-buffer-change-functions
                   #'my/om-dash-refresh-on-display t))
    (run-with-idle-timer my/om-dash-auto-update-delay nil
                         #'my/om-dash-refresh-when-visible buf)))

(defun my/om-dash-load-for-org ()
  "Schedule an om-dash refresh when an org project file is opened.
Only files under `my/om-dash-auto-update-dir' are refreshed."
  (when (my/om-dash-auto-update-buffer-p)
    (let ((buf (current-buffer)))
      (run-with-idle-timer my/om-dash-auto-update-delay nil
                           #'my/om-dash-refresh-when-visible buf))))


;; om-dash の動的ブロック (#+BEGIN: om-dash-github) を org-lint の
;; invalid-block checker が「不完全なブロック」と誤検出し、
;; flycheck 経由で "Wrong type argument: number-or-marker-p" エラーになる。
;; flycheck (20260824.1106) の org-lint チェッカーは in-process でチェック時に
;; (require 'org-lint) した後、flycheck-org-lint-disabled-checkers の
;; denylist でチェッカーを絞り込む。そのため init で org-lint を
;; require する必要はなく、denylist への追加だけで同等に無効化できる。
;; (init での (require 'org-lint) は約2.7秒かかるため起動から除外)
(with-eval-after-load 'flycheck
  (add-to-list 'flycheck-org-lint-disabled-checkers 'invalid-block))

;; howm

(leaf howm
  :init
  (require 'howm-org)
  :require t
  :config
  (setq howm-file-name-format "%Y-%m-%d.org"))

;; ================================================
;; Project notes - per-file org storage
;; org-project-capture の機能をカスタムコードで置き換え
;; プロジェクトごとに org/project/<project-name>.org で管理
;; ================================================

(defvar my/project-notes-dir
  (expand-file-name "project" (expand-file-name "~/.ghq/github.com/Comamoca/org"))
  "Directory for per-project org note files.")

(defun my/worktree-main-repo-name (root)
  "If ROOT is a git worktree, return the main repo's directory name.
Otherwise return nil."
  (when-let* ((git-file (expand-file-name ".git" root))
              ((file-regular-p git-file)))
    (with-temp-buffer
      (insert-file-contents git-file)
      (goto-char (point-min))
      (when (looking-at "gitdir: \\(.+\\)$")
        (let* ((gitdir-path (match-string-no-properties 1))
               (main-repo (file-name-directory
                           (directory-file-name
                            (file-name-directory
                             (directory-file-name
                              (file-name-directory gitdir-path)))))))
          (file-name-nondirectory (directory-file-name main-repo)))))))

(defun my/project-notes-file ()
  "Return the org file path for the current projectile project.
Uses author/repo.org format (e.g. Comamoca/dotfiles.org) to avoid
collisions between forked repositories.
Git worktrees resolve to the main repo's org file."
  (when-let* ((root (projectile-project-root))
              (dir (directory-file-name root))
              (components (split-string dir "/" t))
              (repo (or (my/worktree-main-repo-name root)
                        (car (last components))))
              (author (car (last components 2))))
    (if (and author repo)
        (let ((dir-path (expand-file-name author my/project-notes-dir)))
          (make-directory dir-path t)
          (expand-file-name (concat repo ".org") dir-path))
      ;; fallback: just use basename
      (make-directory my/project-notes-dir t)
      (expand-file-name (concat repo ".org") my/project-notes-dir))))

(defun my/project-notes-slug ()
  "Return the \"owner/repo\" slug for the current project notes file.
Derived from the notes file layout <author>/<repo>.org."
  (let ((dir (directory-file-name (file-name-directory buffer-file-name))))
    (format "%s/%s"
            (file-name-nondirectory dir)
            (file-name-base buffer-file-name))))

(defun my/project-org-files ()
  "Return every org file under `my/project-notes-dir' recursively.
`org-agenda-files' does not descend into subdirectories, so the
<author>/<repo>.org layout has to be expanded by hand."
  (when (file-directory-p my/project-notes-dir)
    (directory-files-recursively my/project-notes-dir "\\.org\\'")))

(defun my/project-kanban-block ()
  "Return the org-kanban dynamic block used in project note files.
`:scope' nil restricts the board to the current file."
  "#+BEGIN: kanban :layout (\"...\" . 24) :scope nil :depth 2 :compressed t
#+END:")

(defun my/update-kanban-blocks (&optional buf)
  "Update every `kanban' dynamic block in BUF (default: current buffer).
The om-dash refresh path only touches `om-dash-*' blocks, so kanban
blocks need a pass of their own.  They only read the current file, so a
synchronous update is cheap enough.

Block positions are collected as markers up front: `org-update-dblock'
restores point to the start of the block it just rewrote, so scanning
and updating in one pass would keep re-matching the same block."
  (interactive)
  (with-current-buffer (or buf (current-buffer))
    (when (derived-mode-p 'org-mode)
      (require 'org-kanban)
      (let (markers)
        (save-excursion
          (goto-char (point-min))
          (while (re-search-forward "^[ \t]*#\\+begin:[ \t]+kanban\\b" nil t)
            (push (copy-marker (match-beginning 0)) markers)))
        (dolist (marker (nreverse markers))
          ;; org-prepare-dblock requires point at the very start of the
          ;; #+BEGIN: line, not just somewhere inside the block.
          (save-excursion
            (goto-char marker)
            (condition-case err
                (org-update-dblock)
              (error (message "kanban block update failed: %S" err))))
          (set-marker marker nil))))))

(defun my/project-dashboard-blocks (slug)
  "Return the initial om-dash-github dynamic blocks for SLUG (\"owner/repo\")."
  (format "#+BEGIN: om-dash-github :repo \"%s\" :type pullreq :open \"*\" :closed \"-1mo\"
   |-------+-----+---------------+---------------------------|
#+END:

#+BEGIN: om-dash-github :repo \"%s\" :type issue :open \"*\"
#+END:" slug slug))

(defun my/open-project-notes ()
  "Open the org file for the current projectile project.
Creates the file with default headings if it doesn't exist.
Sets `default-directory' to the projectile project root so that
subsequent operations (e.g. org-capture, compile) run in the
project context.  Refreshes om-dash dynamic blocks in the opened
file so dashboards are up to date on every project switch."
  (interactive)
  (let* ((file-path (my/project-notes-file))
         ;; Capture the project root BEFORE find-file changes the buffer context.
         ;; After find-file, projectile-project-root returns nil because
         ;; the notes file is outside any projectile project.
         (project-root (and file-path (projectile-project-root))))
    (if file-path
        (progn
          (find-file file-path)
          ;; bind current directory to projectile project root
          (when project-root
            (setq default-directory (file-name-as-directory project-root)))
          (when (= (buffer-size) 0)
            (insert (format "#+title: %s\n\n%s\n\n%s\n\n* Tasks\n\n* Notes\n\n"
                            (file-name-base (buffer-file-name))
                            (my/project-kanban-block)
                            (my/project-dashboard-blocks
                             (my/project-notes-slug)))))
          ;; kanban ブロックはこのファイルだけを参照するので同期更新で足りる
          (my/update-kanban-blocks)
          ;; バッファ表示後に非同期で om-dash ブロックを更新する。
          ;; 新規作成時はブロック挿入が org-mode-hook より後になるため、
          ;; ここで明示的にスケジュールする。
          (let ((buf (current-buffer)))
            (run-with-idle-timer my/om-dash-auto-update-delay nil
                                 #'my/om-dash-refresh-when-visible buf)))
      (message "Not in a project"))))

(defun my/capture-project-todo ()
  "Capture a TODO into the current projectile project's org file."
  (interactive)
  (let ((file-path (my/project-notes-file)))
    (if file-path
        (progn
          ;; org-capture は存在しないファイルを空のまま作るので、
          ;; 先にテンプレート (kanban / om-dash ブロック) を流し込んでおく
          (unless (file-exists-p file-path)
            (save-window-excursion (my/open-project-notes)))
          (org-capture nil "P"))
      (message "Not in a project"))))

(defun my/project-notes-agenda ()
  "Show agenda for the current project's notes file."
  (interactive)
  (let* ((file-path (my/project-notes-file))
         (org-agenda-files (if file-path (list file-path))))
    (if file-path
        (org-agenda nil "a")
      (message "Not in a project"))))

;; ================================================
;; Project index - 直近で触れた順のプロジェクト一覧
;; org/projects.org の動的ブロック `project-index' として描画する。
;; 名前を om-dash- で始めないのは、非同期更新の子プロセスがこの init を
;; 読まず、ブロックを描画できないため (ローカルの stat だけなので同期で足りる)
;; ================================================

(defvar my/project-index-file
  (expand-file-name "~/.ghq/github.com/Comamoca/org/projects.org")
  "Org file that holds the `project-index' dynamic block.")

(defvar my/project-index-repos-dir
  (expand-file-name "~/.ghq/github.com")
  "Directory with <owner>/<repo> checkouts listed in the project index.")

(defvar my/project-index-limit 30
  "Default number of projects shown by the `project-index' block.")

(defun my/project-index--latest (files)
  "Return the newest modification time among FILES as a float, or 0.0."
  (apply #'max 0.0
         (mapcar (lambda (file)
                   (if-let* ((attrs (file-attributes file)))
                       (float-time (file-attribute-modification-time attrs))
                     0.0))
                 files)))

(defun my/project-index--repo-time (root)
  "Return when the git repository at ROOT was last touched.
Looks at the index and the HEAD reflog, including those of every linked
worktree, so work done in a worktree counts for its main repository."
  (let* ((git-dir (expand-file-name ".git" root))
         (worktrees (expand-file-name "worktrees" git-dir)))
    (my/project-index--latest
     (mapcan (lambda (dir)
               (list (expand-file-name "index" dir)
                     (expand-file-name "logs/HEAD" dir)))
             (cons git-dir
                   (when (file-directory-p worktrees)
                     (directory-files worktrees t "\\`[^.]")))))))

(defun my/project-index--repos ()
  "Return an alist of (\"owner/repo\" . ROOT) for every main checkout.
Linked worktrees have a `.git' file instead of a directory and are
skipped here; `my/project-index--repo-time' accounts for them."
  (let (repos)
    (dolist (owner (directory-files my/project-index-repos-dir t "\\`[^.]"))
      (when (file-directory-p owner)
        (dolist (root (directory-files owner t "\\`[^.]"))
          (when (file-directory-p (expand-file-name ".git" root))
            (push (cons (file-relative-name root my/project-index-repos-dir)
                        root)
                  repos)))))
    repos))

(defun my/project-index--file-slug (file)
  "Return the \"owner/repo\" slug spelled by the path of note FILE."
  (file-name-sans-extension (file-relative-name file my/project-notes-dir)))

(defun my/project-index-entries ()
  "Return the projects as plists, most recently touched first.
Each plist has :slug, :time, :root and :notes.  The time is the newer
of the last git activity and the last change to the project's notes.
A <repo>-dash.org note is listed under <repo> when that project exists,
unless <repo>-dash is itself a repository (e.g. gavv/om-dash)."
  (let* ((repos (my/project-index--repos))
         (files (my/project-org-files))
         (file-slugs (mapcar #'my/project-index--file-slug files))
         (projects (make-hash-table :test #'equal))
         entries)
    (dolist (repo repos)
      (puthash (car repo) nil projects))
    (dolist (file files)
      (let* ((slug (my/project-index--file-slug file))
             (base (string-remove-suffix "-dash" slug)))
        (push file
              (gethash (if (and (not (assoc slug repos))
                                (or (assoc base repos)
                                    (member base file-slugs)))
                           base
                         slug)
                       projects))))
    (maphash
     (lambda (slug notes)
       (let ((root (cdr (assoc slug repos))))
         (push (list :slug slug
                     :root root
                     :notes (sort notes #'string<)
                     :time (max (if root (my/project-index--repo-time root) 0.0)
                                (my/project-index--latest notes)))
               entries)))
     projects)
    (sort entries (lambda (a b)
                    (> (plist-get a :time) (plist-get b :time))))))

(defun org-dblock-write:project-index (params)
  "Write a table of projects, most recently touched first.
PARAMS accepts :limit, the number of projects to show."
  (insert "| 最終更新 | プロジェクト | ノート |\n|-\n")
  (dolist (entry (seq-take (my/project-index-entries)
                           (or (plist-get params :limit)
                               my/project-index-limit)))
    (let ((slug (plist-get entry :slug))
          (root (plist-get entry :root)))
      (insert (format "| %s | %s | %s |\n"
                      (format-time-string "%Y-%m-%d %H:%M"
                                          (plist-get entry :time))
                      (if root
                          (org-link-make-string
                           (concat "file:" (abbreviate-file-name root)) slug)
                        slug)
                      (mapconcat
                       (lambda (file)
                         (org-link-make-string
                          (concat "file:" (abbreviate-file-name file))
                          (file-name-nondirectory file)))
                       (plist-get entry :notes) " ")))))
  (delete-char -1)
  (org-table-align))

(defun my/open-project-index ()
  "Open the project index and refresh it.
Adds the `project-index' block when the file does not have one yet.
The result is saved only if the buffer had no unsaved edits."
  (interactive)
  (find-file my/project-index-file)
  (let ((had-edits (buffer-modified-p))
        (case-fold-search t))
    (widen)
    (goto-char (point-min))
    (unless (re-search-forward "^#\\+begin:[ \t]+project-index\\b" nil t)
      (goto-char (point-max))
      (unless (bolp) (insert "\n"))
      (insert "\n#+BEGIN: project-index\n#+END:\n")
      (forward-line -2))
    (beginning-of-line)
    (org-update-dblock)
    (unless had-edits (save-buffer))))

;; Add capture template for project entries
(with-eval-after-load 'org-capture
  (add-to-list 'org-capture-templates
               '("P" "Project" entry
                 (file my/project-notes-file)
                 "* TODO %?\n%U\n%a\n" :prepend t :empty-lines 1)
               t))

;; Keybindings
(global-set-key (kbd "C-c n p") #'my/open-project-notes)
(global-set-key (kbd "C-c n t") #'my/capture-project-todo)
(global-set-key (kbd "C-c n a") #'my/project-notes-agenda)
(global-set-key (kbd "C-c n l") #'my/open-project-index)
(evil-define-key 'normal 'global (kbd "SPC n") #'my/open-project-notes)

(leaf ddskk
  :custom ((default-input-method . "japanease-skk")
           (skk-auto-insert-paren . t)
           (skk-comp-mode . t)
           (skk-delete-implies-kakutei . nil)
           ;; ddskk 自身の確定・かな復帰キー (既定 C-j)。ミニバッファや isearch でも
           ;; C-k に揃える。ddskk の読み込み時にキーマップへ入るのでここで設定する。
           (skk-kakutei-key . "\C-k"))
  :config
  (skk-latin-mode 1)
  (global-set-key (kbd "C-x C-j") 'skk-mode)
  (global-set-key (kbd "<henkan>") 'skk-kakutei)
  (global-set-key (kbd "<muhenkan>") 'skk-latin-mode)
  ;; 変換中 (▽/▼) の C-j は確定だけ行い、改行しない。
  ;; `skk-kakutei-key' は 1 キーしか持てないので C-j は個別に束縛する。
  ;; 束縛しないと C-j はモードの newline-and-indent に落ち、ddskk の advice が
  ;; 確定はするものの改行も入れてしまう。
  (define-key skk-j-mode-map (kbd "C-j") #'skk-kakutei)
  ;; evil の insert state で C-k = かな入力、C-l = 英数入力。
  ;; normal state の C-l は consult-line（consult の leaf で定義）。
  ;; normal state の C-k は evil-scroll-up なので SKK は有効化しない。
  ;; evil の state map は skk のマイナーモードマップより優先されるため、
  ;; ▽/▼ モード中の C-k は skk-kakutei に委ねて確定として振る舞わせる。
  (defun my/skk-kana ()
    "SKK のかな入力を有効にする。変換中なら確定する。"
    (interactive)
    (cond ((not (bound-and-true-p skk-mode)) (skk-mode 1))
          ((or skk-latin-mode skk-jisx0208-latin-mode) (skk-j-mode-on))
          (t (call-interactively #'skk-kakutei))))
  (defun my/skk-latin ()
    "SKK を英数 (ASCII) 入力に切り替える。"
    (interactive)
    (unless (bound-and-true-p skk-mode)
      (skk-mode 1))
    (skk-latin-mode 1))
  (with-eval-after-load 'evil
    (define-key evil-insert-state-map (kbd "C-k") #'my/skk-kana)
    (define-key evil-insert-state-map (kbd "C-l") #'my/skk-latin)))

(leaf ddskk-posframe
  :global-minor-mode t)

(leaf kuro
  :config
  (setq kuro-module-binary-path
        (expand-file-name "libkuro_core.so"
                          (file-name-directory (locate-library "kuro")))))

(leaf ghostel)

(leaf vterm
  :config
  (with-eval-after-load 'vterm
    (evil-define-key 'insert vterm-mode-map (kbd "C-l") 'vterm-clear)))

;; Common Lisp
(leaf slime
  :config
  (defvar inferior-lisp-program "sbcl"))

(leaf sly
  :config)

(leaf sly-asdf)

;; Clojure
(leaf cider)

(leaf kaocha-runner
  :after cider-mode)

;; flycheck（入力中の頻繁なチェックを抑制してCPU負荷を削減）
(leaf flycheck
  :hook
  (after-init . global-flycheck-mode)
  ((text-mode-hook markdown-mode-hook gfm-mode-hook org-mode-hook) . flycheck-mode)
  :custom ((flycheck-display-errors-delay . 0.5)
           (flycheck-idle-change-delay . 1.0)  ; デフォルト0.5秒→1秒に延長
           (flycheck-idle-buffer-switch-delay . 1.0)
           (flycheck-indication-mode . 'left-margin))
  :config
  (add-hook 'flycheck-mode-hook #'flycheck-set-indication-mode)
  ;; *scratch* バッファでは flycheck を無効化
  ;; flycheck-global-modes の '(not ...) は after-change-major-mode-hook
  ;; 経由の新規バッファには効くが、global-flycheck-mode 有効化時点で
  ;; 既存の *scratch* には適用されない。明示的に無効化する。
  ;; scratch は org-mode になったため org-mode も除外する。
  (setq flycheck-global-modes '(not lisp-interaction-mode org-mode))
  (defun my/flycheck-disable-in-scratch (&rest _)
    "Disable flycheck in *scratch* buffer if it exists."
    (let ((buf (get-buffer "*scratch*")))
      (when buf
        (with-current-buffer buf
          (flycheck-mode -1)))))
  ;; デーモン接続時（emacsclient -c）に *scratch* が表示されたら無効化
  (add-hook 'server-after-make-frame-hook #'my/flycheck-disable-in-scratch)
  ;; global-flycheck-mode 有効化直後の既存 *scratch* も無効化
  (global-flycheck-mode 1)
  (my/flycheck-disable-in-scratch))

(leaf flycheck-posframe
  :after flycheck
  :config (add-hook 'flycheck-mode-hook #'flycheck-posframe-mode))

;; for textlint — flycheck-define-checker はマクロのため、
;; byte-compile 時には flycheck がロードされていないと正しく展開できない。
;; with-eval-after-load で実行時まで遅延させる。
(with-eval-after-load 'flycheck
  (flycheck-define-checker textlint
    "A linter for prose."
    :command ("textlint" "--format" "unix" source-inplace)
    :error-patterns
    ((warning line-start (file-name) ":" line ":" column ": "
              (id (one-or-more (not (any " "))))
              (message (one-or-more not-newline)
                       (zero-or-more "\n" (any " ") (one-or-more not-newline)))
              line-end))
    :modes (text-mode markdown-mode gfm-mode org-mode web-mode)))

;; efm-license-lint — Gleam マニフェスト (gleam.toml) の
;; 依存ライセンスを Flycheck に直接表示する。
;; lsp-mode 側の flycheck 連携 (lsp-flycheck) は lsp-mode から削除済みのため、
;; efm-langserver 経由の LSP diagnostics とは別に CLI を直接呼ぶ。
;; CLI はファイル名 (gleam.toml / manifest.toml) で provider を決めるため、
;; source-inplace / source の一時ファイルコピーでは動かない。source-original
;; で元のパスを渡す (バッファ未保存の変更は反映されない)。
;; efm 出力形式: path:line:col:[EIW]:message
(with-eval-after-load 'flycheck
  (flycheck-define-checker efm-license-lint
    "Gleam マニフェストの依存ライセンス診断 (efm-license-lint)。"
    :command ("efm-license-lint" "--format" "efm" "--stdout" "--quiet" source-original)
    :error-patterns
    ((error   line-start (file-name) ":" line ":" column ":E:" (message) line-end)
     (warning line-start (file-name) ":" line ":" column ":W:" (message) line-end)
     (info    line-start (file-name) ":" line ":" column ":I:" (message) line-end))
    :modes (toml-ts-mode conf-toml-mode))
  (add-to-list 'flycheck-checkers 'efm-license-lint))

;; flycheck-mode 有効化時に toml バッファなら checker を自動選択する。
;; flycheck の自動選択は実行されないため、明示的に select する。
(defun my/efm-license-lint-select-checker ()
  "toml バッファで efm-license-lint checker を選択する。"
  (when (memq major-mode '(toml-ts-mode conf-toml-mode))
    (flycheck-select-checker 'efm-license-lint)))
(add-hook 'flycheck-mode-hook #'my/efm-license-lint-select-checker)

;; efm-license-lint の診断 (依存のバージョンとライセンス) を posframe に一覧で常時表示する。
;; hover / inline 表示 (flycheck-posframe, flycheck-inline, エコー領域, 強調) は
;; このモードを有効にしたバッファでだけ止める。
;; メッセージ形式: <名前>@<指定> (<解決バージョン>): <ライセンス> [<取得元>]
(defconst my/efm-license-posframe-buffer " *efm-license*")
(defconst my/efm-license-posframe--message-re
  "\\`\\(.+?\\)\\(?: (\\(.+?\\))\\)?: \\(.+\\) \\[[^]]+\\]\\'")

(defun my/efm-license-posframe--rows ()
  "現在のバッファの efm-license-lint の診断を (LINE NAME VERSION LICENSE) の行にする。"
  (let (rows)
    (dolist (err flycheck-current-errors)
      (let ((msg (or (flycheck-error-message err) "")))
        (when (string-match my/efm-license-posframe--message-re msg)
          (push (list (or (flycheck-error-line err) 0)
                      (match-string 1 msg)
                      (or (match-string 2 msg) "-")
                      (match-string 3 msg))
                rows))))
    (sort rows (lambda (a b) (< (car a) (car b))))))

(defun my/efm-license-posframe--string (rows)
  "ROWS を名前・バージョン・ライセンスの列に揃えた文字列にする。"
  (let ((w (apply #'max 1 (mapcar (lambda (r) (string-width (nth 1 r))) rows)))
        (v (apply #'max 1 (mapcar (lambda (r) (string-width (nth 2 r))) rows))))
    (mapconcat
     (lambda (r)
       (format "%s  %s  %s"
               (truncate-string-to-width (nth 1 r) w nil ?\s)
               (truncate-string-to-width (nth 2 r) v nil ?\s)
               (nth 3 r)))
     rows "\n")))

(defun my/efm-license-posframe-refresh (&rest _)
  "全依存のバージョンとライセンスを posframe に出す。無ければ隠す。"
  (let ((rows (and (bound-and-true-p my/efm-license-posframe-mode)
                   (my/efm-license-posframe--rows))))
    (if (and rows (display-graphic-p))
        (posframe-show my/efm-license-posframe-buffer
                       :string (my/efm-license-posframe--string rows)
                       :poshandler #'posframe-poshandler-window-top-right-corner
                       :internal-border-width 8
                       :border-width 1
                       :accept-focus nil)
      (posframe-hide my/efm-license-posframe-buffer))))

(define-minor-mode my/efm-license-posframe-mode
  "依存のバージョンとライセンスを posframe に常時表示する。"
  :lighter " Lic"
  (if my/efm-license-posframe-mode
      (progn
        (require 'posframe)
        ;; hover / inline 表示をこのバッファだけ止める
        (when (bound-and-true-p flycheck-posframe-mode) (flycheck-posframe-mode -1))
        (when (bound-and-true-p flycheck-inline-mode) (flycheck-inline-mode -1))
        (setq-local flycheck-display-errors-function #'ignore
                    flycheck-highlighting-mode nil
                    lsp-ui-sideline-show-diagnostics nil)
        (add-hook 'flycheck-after-syntax-check-hook #'my/efm-license-posframe-refresh nil t)
        (add-hook 'window-selection-change-functions #'my/efm-license-posframe-refresh)
        (my/efm-license-posframe-refresh))
    (kill-local-variable 'flycheck-display-errors-function)
    (kill-local-variable 'flycheck-highlighting-mode)
    (kill-local-variable 'lsp-ui-sideline-show-diagnostics)
    (remove-hook 'flycheck-after-syntax-check-hook #'my/efm-license-posframe-refresh t)
    (when (featurep 'posframe) (posframe-hide my/efm-license-posframe-buffer))))

(defun my/efm-license-posframe-enable ()
  "Gleam のマニフェストで flycheck-mode が有効になったら posframe 表示にする。
`flycheck-posframe-mode' は同じ `flycheck-mode-hook' で後から有効になるため、
depth を大きくして最後に実行し、止め直す。"
  (when (and flycheck-mode
             (memq major-mode '(toml-ts-mode conf-toml-mode))
             (buffer-file-name)
             (member (file-name-nondirectory (buffer-file-name)) my/gleam-manifest-files))
    (my/efm-license-posframe-mode 1)))
(add-hook 'flycheck-mode-hook #'my/efm-license-posframe-enable 90)

;; Copilot
(leaf copilot
  :bind ((:copilot-completion-map
          ("TAB" . copilot-accept-completion)))
  :config
  (push '("enh-ruby" . "ruby") copilot-major-mode-alist)
  (push '("typescript-ts-mode" . "typescript") copilot-major-mode-alist))

;; LSP
;; lsp-mode
;; Gleam のマニフェストにだけ efm-langserver を当てるための述語。
;; TOML 全体で起動すると、gleam.toml 以外のたびに
;; "No LSP server for conf-toml-mode" が出るためファイル名で絞る。
(defconst my/gleam-manifest-files '("gleam.toml" "manifest.toml")
  "パッケージのライセンス診断を表示する Gleam のマニフェスト。")

(defun my/lsp-deferred-for-gleam-manifest ()
  "Gleam のマニフェストを訪れているバッファでのみ `lsp-deferred' を呼ぶ。"
  (when-let ((file (buffer-file-name)))
    (when (member (file-name-nondirectory file) my/gleam-manifest-files)
      (lsp-deferred))))

(leaf lsp-mode
  :hook
  (csharp-ts-mode . lsp-deferred)
  (elixir-ts-mode . lsp-deferred)
  (gleam-ts-mode . lsp-deferred)
  ;; leaf の :hook は hook 変数名そのものを要求する (mode 名に -hook を自動付加しない)。
  ;; そのため conf-toml-mode 等と書くと add-hook 'conf-toml-mode になり、add-hook 'conf-toml-mode は無反応で LSP が起動しない。
  (conf-toml-mode-hook . my/lsp-deferred-for-gleam-manifest)
  (toml-ts-mode-hook . my/lsp-deferred-for-gleam-manifest)
  (js-ts-mode . lsp-deferred)
  (typescript-ts-mode . lsp-deferred)
  (tsx-ts-mode . lsp-deferred)
  (go-ts-mode . lsp-deferred)
  (rust-ts-mode . lsp-deferred)
  (python-ts-mode . lsp-deferred)
  (php-mode . lsp-deferred)
  (scala-mode . lsp-deferred)
  (lua-mode . lsp-deferred)
  (amber-mode . lsp-deferred)
  (markdown-mode-hook . lsp-deferred)
  :custom
  ((lsp-completion-provider . :none))   ;; :none で company 自動有効化を抑制（capf 経由で corfu が補完を表示）
  :config
  ;; Nix環境向けにlsp serverのパスを追加
  (setq lsp-elixir-server-command
	'("elixir-ls"))
  ;; gc-cons-threshold はグローバルGC管理(my/gc-*)に委譲
  (setq read-process-output-max (* 1024 1024))
  (setq lsp-idle-delay 1.0)
  (setq lsp-after-command-idle-delay 0.5)  ; post-command負荷低減

  (define-key evil-normal-state-map (kbd "K") 'lsp-ui-doc-glance)

  (push '(nix-mode . "nil") lsp-language-id-configuration)
  (push '(python-mode . "python") lsp-language-id-configuration)
  (push '(amber-mode . "amber") lsp-language-id-configuration)
  (with-eval-after-load 'lsp-mode
    (push 'semgrep-ls lsp-disabled-clients)
    (lsp-register-client
     (make-lsp-client :new-connection (lsp-stdio-connection "amber-lsp")
                      :major-modes '(amber-mode)
                      :server-id 'amber-lsp
                      :initialization-options
                      (lambda ()
                        `(:resourcesPath ,(expand-file-name "~/.cache/amber-lsp/resources")))))
    ;; kakehashi: Markdown埋め込みコードへのLSPブリッジ (セマンティックハイライトはtreesitに任せる)
    (lsp-register-client
     (make-lsp-client :new-connection (lsp-stdio-connection "kakehashi")
                      :major-modes '(markdown-mode)
                      :server-id 'kakehashi))
    ;; efm-langserver: Gleam のマニフェストの依存行にライセンスを診断表示する。
    ;; taplo (lsp-toml) が主クライアントとして選ばれるため、
    ;; 併走させる :add-on? を付ける (これがないと無視される)。
    (lsp-register-client
     (make-lsp-client
      :new-connection (lsp-stdio-connection
                       (lambda ()
                         (list "efm-langserver" "-c"
                               (expand-file-name "efm-langserver/config.yaml"
                                                 (or (getenv "XDG_CONFIG_HOME")
                                                     "~/.config")))))
      :activation-fn (lambda (file-name _major-mode)
                       (and file-name
                            (member (file-name-nondirectory file-name)
                                    my/gleam-manifest-files)))
      :add-on? t
      :server-id 'efm-langserver))))

;; efm 経由の diagnostics はマニフェストの行単位なので、
;; 依存ライセンスの全体一覧を見たいときはこのコマンドを使う。
(defun my/license-report ()
  "現在訪れているマニフェストの依存ライセンスの一覧を表示する。"
  (interactive)
  (let ((file (or (buffer-file-name)
                  (user-error "ファイルを訪れていません")))
        (buf  (get-buffer-create "*license-report*")))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (shell-command-to-string
                 (format "efm-license-lint %s --format pretty --stdout"
                         (shell-quote-argument file))))
        (goto-char (point-min))))
    (pop-to-buffer buf)
    (special-mode)))

;; LSP Booster
(defun lsp-booster--advice-json-parse (old-fn &rest args)
  "Try to parse bytecode instead of json."
  (or
   (when (equal (following-char) ?#)
     (let ((bytecode (read (current-buffer))))
       (when (byte-code-function-p bytecode)
         (funcall bytecode))))
   (apply old-fn args)))

(advice-add (if (progn (require 'json)
		       (fboundp 'json-parse-buffer))
                'json-parse-buffer
	      'json-read)
            :around
            #'lsp-booster--advice-json-parse)

(defun lsp-booster--advice-final-command (old-fn cmd &optional test?)
  "Prepend emacs-lsp-booster command to lsp CMD.
Uses --json-object-type hashtable to match Nix-compiled lsp-mode (lsp-use-plists=nil)."
  (let ((orig-result (funcall old-fn cmd test?)))
    (if (and (not test?)                             ;; for check lsp-server-present?
             (not (file-remote-p default-directory)) ;; see lsp-resolve-final-command, it would add extra shell wrapper
             (not (functionp 'json-rpc-connection))  ;; native json-rpc
             (executable-find "emacs-lsp-booster"))
        (progn
          (when-let ((command-from-exec-path (executable-find (car orig-result))))  ;; resolve command from exec-path (in case not found in $PATH)
            (setcar orig-result command-from-exec-path))
          (message "Using emacs-lsp-booster for %s!" orig-result)
          ;; Nix の lsp-mode は hashtable でコンパイル済みのため --json-object-type hashtable を指定
          (append (list "emacs-lsp-booster" "--json-object-type" "hashtable" "--") orig-result))
      orig-result)))

(advice-add 'lsp-resolve-final-command :around #'lsp-booster--advice-final-command)

;; DAP Mode — Debug Adapter Protocol support
(leaf dap-mode
  :after lsp-mode
  :config
  ;; Enable dap-mode features
  (dap-auto-configure-mode 1)

  ;; UI configuration
  (setq dap-auto-show-output nil)

  ;; Rust/LLDB debugging configuration (for Gleam compiler itself)
  (require 'dap-codelldb)

  ;; Configure codelldb path from vscode-lldb extension
  (setq dap-codelldb-extension-path
        (expand-file-name "~/.nix-profile/share/vscode/extensions/vadimcn.vscode-lldb"))

  ;; Set the actual codelldb executable path
  (setq dap-codelldb-debug-program
        (expand-file-name "~/.nix-profile/share/vscode/extensions/vadimcn.vscode-lldb/adapter/codelldb"))

  ;; Gleam compiler debug template (Rust/LLDB)
  (dap-register-debug-template
   "Rust::LLDB Gleam Compiler"
   (list :type "lldb"
         :request "launch"
         :name "Debug Gleam Compiler"
         :program "${workspaceFolder}/target/debug/gleam"
         :args []
         :cwd "${workspaceFolder}"
         :sourceLanguages ["rust"]))

  ;; Gleam compiler debug with test project (persistent setup)
  (dap-register-debug-template
   "Gleam Compiler :: Debug with Test Project"
   (let* ((env-table (make-hash-table :test 'equal))
          ;; 動的にErlangパスを検索
          (erlang-path
           (string-trim
            (shell-command-to-string
             "find /nix/store -maxdepth 1 -name '*erlang-28*' -type d 2>/dev/null | head -1")))
          (erlang-bin (if (and erlang-path (file-directory-p erlang-path))
                          (concat erlang-path "/bin")
                        ;; フォールバック: システムのErlangを使用
                        (file-name-directory (executable-find "erl")))))
     (when erlang-bin
       (puthash "PATH" (concat erlang-bin ":" (getenv "PATH")) env-table))
     (list :type "lldb-vscode"
           :request "launch"
           :name "Debug Gleam Compiler AST"
           :program (expand-file-name "~/.ghq/github.com/gleam-lang/gleam/target/debug/gleam")
           :args (vector "build")
           :cwd (expand-file-name "~/.local/share/gleam-debug-test/debug_test")
           :env env-table
           :stopOnEntry t)))

  ;; Elixir/Erlang debugging configuration (for programs written in Gleam)
  (require 'dap-elixir)

  ;; Gleam program debug configuration (uses Erlang/BEAM debugger via ElixirLS)
  (dap-register-debug-template
   "Gleam :: Run Program"
   (list :type "mix_task"
         :name "gleam:run"
         :request "launch"
         :task "run"
         :taskArgs '()
         :projectDir (lsp-workspace-root)
         :requireFiles '()
         :startApps t
         :dap-server-path '("elixir-ls")))

  :bind
  (:dap-mode-map
   ("C-c d d" . dap-debug)
   ("C-c d r" . dap-debug-restart)
   ("C-c d l" . dap-debug-last)
   ("C-c d b" . dap-breakpoint-toggle)
   ("C-c d n" . dap-next)
   ("C-c d i" . dap-step-in)
   ("C-c d o" . dap-step-out)
   ("C-c d c" . dap-continue)))

;; SPC d でdap-hydraを起動
(with-eval-after-load 'dap-mode
  (define-key evil-normal-state-map (kbd "SPC d") #'dap-hydra))

;; Auto Formatting — reformatter-define はマクロのため :require t 必須
(leaf reformatter
  :require t
  :config 
  (reformatter-define dprint
    :program "dprint" :args `("fmt" "--stdin" ,buffer-file-name))
  (reformatter-define gleam
    :program "gleam" :args `("format" "--stdin"))
  (reformatter-define deno
    :program "deno" :args `("fmt" ,buffer-file-name))
  (reformatter-define black
    :program "black" :args '("-"))
  (reformatter-define nixfmt
    :program "nixfmt-rfcstyle" :args '("-")))

;; Lua support
(leaf lua-mode)

;; Completion
(leaf corfu
  :custom
  ((corfu-cycle . t)
   (corfu-auto . t)
   (corfu-auto-prefix . 1)
   (corfu-auto-delay . 0.3))      ; 0→0.3sに延長してpost-command負荷を低減

  :config
  (with-eval-after-load 'corfu
    (define-key corfu-map (kbd "C-n") #'corfu-next)
    (define-key corfu-map (kbd "C-p") #'corfu-previous)

    ;; corfu-auto のタイマー発火と RET 等によるバッファ変更がレースすると
    ;; completion-in-region--data が nil のまま corfu--update が走り
    ;; "Wrong type argument: number-or-marker-p" で落ちることがある
    ;; (upstream: https://github.com/minad/corfu/issues/67, #85)。
    ;; nil のときは何もせず抜けるようにガードする。
    (advice-add 'corfu--update :around
                (lambda (orig-fn &rest args)
                  (when completion-in-region--data
                    (apply orig-fn args)))))

  :init
  (global-corfu-mode))

;; Cursor moation
(leaf avy
  :config
  (define-key evil-normal-state-map (kbd "SPC k") #'avy-goto-line)) 

;; Completion soruce
(leaf cape
  :after corfu
  :config
  ;; lsp-mode のキャッシュ問題と二重補完を防止
  (advice-add #'lsp-completion-at-point :around #'cape-wrap-buster)
  ;; LSP 補完時のハングを防止
  (advice-add #'lsp-completion-at-point :around #'cape-wrap-noninterruptible))



;; with icon
(leaf kind-icon
  :custom (kind-icon-default-face 'corfu-default)
  :config
  (push #'kind-icon-margin-formatter corfu-margin-formatters))

(leaf all-the-icons
  :init
  (setq-default neo-theme (if (display-graphic-p) 'icons 'arrow)))

;; Hydra — defhydra / pretty-hydra-define はマクロのため :require t 必須
(leaf hydra
  :require t
  :init
  ;; For hydra
  (define-key evil-normal-state-map (kbd "SPC w") #'manage-window-hydra/body)
  (define-key evil-normal-state-map (kbd "SPC s") #'hydra-spotify/body))

(leaf hydra-posframe
  :after hydra
  :config
  (setq hydra-posframe-parameters
        '((internal-border-width . 10)
          (no-accept-focus . t)))
  (with-eval-after-load 'hydra-posframe
    (hydra-posframe-mode 1)))

(leaf major-mode-hydra)

;; A hydra for controlling spotify.
(defun smudge-vertico--fetch-all-playlist-tracks (playlist page callback &optional accumulated)
  "Fetch all tracks from PLAYLIST across all pages, then call CALLBACK with all tracks.
Starts from PAGE and accumulates into ACCUMULATED list."
  (smudge-api-playlist-tracks
   playlist
   page
   (lambda (json)
     (let* ((tracks (smudge-api-get-playlist-tracks json))
            (total (gethash "total" json))
            (all (append (or accumulated nil) (or tracks nil)))
            (fetched-count (length all)))
       (if (or (null tracks)
               (not total)
               (>= fetched-count total))
           (funcall callback all)
         (smudge-vertico--fetch-all-playlist-tracks playlist (1+ page) callback all))))))

(defun smudge-vertico--fetch-all-my-playlists (user-id page callback &optional accumulated)
  "Fetch all playlists for USER-ID across all pages, then call CALLBACK.
Starts from PAGE and accumulates into ACCUMULATED list."
  (smudge-api-user-playlists
   user-id
   page
   (lambda (json)
     (let* ((items (smudge-api-get-items json))
            (total (gethash "total" json))
            (all (append (or accumulated nil) (or items nil)))
            (fetched-count (length all)))
       (if (or (null items)
               (not total)
               (>= fetched-count total))
           (funcall callback all)
         (smudge-vertico--fetch-all-my-playlists user-id (1+ page) callback all))))))

(defun smudge-vertico-search-playlist-track ()
  "Show my playlists via vertico, select one, show all its tracks, then play."
  (interactive)
  (smudge-api-current-user
   (lambda (user)
     (smudge-vertico--fetch-all-my-playlists
      (smudge-api-get-item-id user)
      1
      (lambda (playlists)
        (if-let* ((choices (mapcar (lambda (p)
                                     (cons (smudge-api-get-item-name p) p))
                                   playlists))
                  (selected-name (completing-read "Playlist: " choices nil t))
                  (selected (cdr (assoc selected-name choices))))
            (smudge-vertico--fetch-all-playlist-tracks
             selected
             1
             (lambda (tracks)
               (if-let* ((track-choices
                          (mapcar (lambda (trk)
                                    (cons (format "%s - %s"
                                                  (smudge-api-get-item-name trk)
                                                  (smudge-api-get-track-artist-name trk))
                                          trk))
                                  tracks))
                         (selected-track-name
                          (completing-read "Track: " track-choices nil t))
                         (selected-track
                          (cdr (assoc selected-track-name track-choices))))
                   (progn
                     (smudge-controller-play-track selected-track selected)
                     (message "Now playing: %s - %s"
                              (smudge-api-get-item-name selected-track)
                              (smudge-api-get-track-artist-name selected-track)))
                 (message "No tracks found in this playlist."))))
          (message "No playlists found.")))))))

(defhydra hydra-spotify (:hint nil :pre (require 'smudge))
  "
^Search^                  ^Control^               ^Manage^
^^^^^^^^-----------------------------------------------------------------
_t_: Track               _SPC_: Play/Pause        _+_: Volume up
_m_: My Playlists        _n_  : Next Track        _-_: Volume down
_u_: User Playlists      _r_  : Repeat            _d_: Device
_/_: Playlist Search     _s_  : Shuffle           _q_: Quit
"
  ("/" smudge-vertico-search-playlist-track :exit nil)
  ("t" smudge-track-search :exit t)
  ("m" smudge-my-playlists :exit t)
  ("u" smudge-user-playlists :exit t)
  ("SPC" smudge-controller-toggle-play :exit nil)
  ("n" smudge-controller-next-track :exit nil)
  ("p" smudge-controller-previous-track :exit nil)
  ("r" smudge-controller-toggle-repeat :exit nil)
  ("s" smudge-controller-toggle-shuffle :exit nil)
  ("+" smudge-controller-volume-up :exit nil)
  ("-" smudge-controller-volume-down :exit nil)
  ("x" smudge-controller-volume-mute-unmute :exit nil)
  ("d" smudge-select-device :exit nil)
  ("q" quit-window "quit" :color blue))

;; For Nix
(pretty-hydra-define nix-flake-hydra
  (:separator "-" :title "Nix Flake" :forigen-key warn :quit-key "q" :exit t)
  ("Build"
   (("b" nix-flake-build-default "Build"))

   "Update"
   (("u" nix-flake-update "Update"))))

;; For manage window
(pretty-hydra-define manage-window-hydra
  (:separator "-" :title "Manage window" :forigen-key warn :quit-key "q" :exit t)
  ("1"
   (("a" delete-other-windows "Delte other windwos"))

   "2"
   (("s" split-window-below "Horizontal split"))

   "3"
   (("d" split-window-right "Vertical split"))

   "0"
   (("f" delete-window "Delete window"))))

(pretty-hydra-define org-hydra
  (:separator "-" :title "Nix Flake" :forigen-key warn :quit-key "q" :exit t)
  ("Roam"
   (("a" org-roam-node-find "Roam"))

   "Capture"
   (("s" org-capture "Capture"))))


;; Transient dispatcher
(leaf transient-dwim
  :bind ("C-=" . transient-dwim-dispatch))

;; Projectile
(leaf projectile
  :require t
  :config
  (projectile-mode +1)
  (dolist (f '("Cargo.toml" "gleam.toml" "flake.nix"))
    (add-to-list 'projectile-project-root-files-bottom-up f))
  ;; .gitignore を尊重するため git ls-files ベースの indexing を使用
  (setq projectile-indexing-method 'hybrid)
  ;; ghq の owner/repo レイアウトでは depth=2 で全リポジトリに到達する
  ;; それ以上深くするとリポジトリ内部 (node_modules/ 等) に入り込む
  (setq projectile-project-search-path
	`(,(cons (expand-file-name "~/.ghq/github.com/") 2)))
  ;; projectile は search-path の探索をセッション中に 1 回しか行わないため、
  ;; デーモン起動後に作った worktree や clone が切替候補に出てこない。
  ;; 候補を出すたびに再探索する (root がキャッシュ済みなら 0.1 秒未満)。
  (defun my/projectile-rediscover-projects (fn &rest args)
    "Call FN with ARGS after making Projectile rescan its search path."
    (setq projectile--search-path-discovered nil)
    ;; owner ごとに出る進捗メッセージで *Messages* が埋まるのを防ぐ
    (let ((inhibit-message t)
          (message-log-max nil))
      (apply fn args)))
  (advice-add 'projectile-relevant-known-projects
              :around #'my/projectile-rediscover-projects)

  :bind ((:projectile-mode-map
          ("C-c p" . projectile-command-map))))

;; Perspective workspace management
(leaf perspective
  :custom
  ((persp-auto-save-opt . 1))
  :config
  (setq persp-suppress-no-prefix-key-warning t)
  (setq persp-save-dir (expand-file-name "perspectives/" user-emacs-directory))
  (make-directory persp-save-dir t)
  (persp-mode 1))

;; persp-kill switches into the target via with-perspective (persp-switch)
;; before removing it from perspectives-hash. If that intermediate switch
;; is ever interrupted, the perspective struct is left registered with
;; :killed t but never removed -- and re-running persp-kill on it fails
;; the same way, since it also switches in first. Repair such zombies at
;; persp-new, the common get-or-create choke point for persp-switch,
;; with-perspective, and the Projectile bridge.
(defun my/persp-repair-zombie (name)
  "Delete a killed-but-registered perspective named NAME so it can be recreated."
  (let ((persp (gethash name (perspectives-hash))))
    (when (and persp (persp-killed-p persp))
      (message "perspective: repairing zombie perspective `%s'" name)
      (setf (persp-killed persp) nil)
      (persp-kill name))))

(advice-add 'persp-new :before #'my/persp-repair-zombie)

;; Perspective x Projectile bridge
(leaf persp-projectile
  :after (perspective projectile)
  :custom
  ((persp-projectile-project-persp-creator . 'my/persp-projectile-creator))
  :bind (("M-g" . projectile-persp-switch-project)
         (:projectile-mode-map
          ("C-c p p" . projectile-persp-switch-project))))

;; プロジェクト切替時のアクションをファイル選択ミニバッファから
;; そのプロジェクトの org ノート (C-c n p) の表示に変更する
;; 注意: projectile はこのアクションを引数なしで funcall する。
;; 呼び出し時には default-directory が新プロジェクトに設定済み。
(setq projectile-switch-project-action #'my/open-project-notes)

;; ================================================
;; magit
;; ================================================
(leaf magit
  :bind ("C-x g" . magit-status)
  :custom
  (magit-display-buffer-function . #'my/magit-display-buffer))

;; normal ステートでは grugru が C-x を占有するため、SPC g で magit を起動する。
;; leaf の :bind は eval-after-load でラップされ、magit ロード前は無効になるので
;; evil-define-key で直接束縛する（magit-status は autoload 済み）。
(evil-define-key 'normal 'global (kbd "SPC g") #'magit-status)

(defun my/magit-display-buffer (buffer)
  "Display Magit status in the right side window."
  (if (with-current-buffer buffer
        (derived-mode-p 'magit-status-mode))
      (let ((window
             (display-buffer-in-side-window
              buffer
              '((side . right)
                (slot . 0)
                (window-width . 0.5)))))
        (select-window window)
        window)
    (magit-display-buffer-traditional buffer)))

(defun my/magit-status-after-commit ()
  "Commit 完了後に magit-status バッファへ戻る。
commit バッファを閉じると `with-editor-return' が commit 開始前の
ウィンドウ構成を復元するが、`emacsclient -c --eval (magit)' で
開いたフレームでは復元先が *dashboard* になってしまう。
`git-commit-post-finish-hook' は commit 作成後に
`default-directory' がリポジトリを指す一時バッファで実行されるので、
そこから明示的に status バッファを表示し直す。"
  (when-let* ((toplevel (magit-toplevel)))
    (magit-status-setup-buffer toplevel)))

(with-eval-after-load 'git-commit
  (add-hook 'git-commit-post-finish-hook #'my/magit-status-after-commit))

;; Git worktree をメインリポジトリと同じ perspective で扱う
;; worktrunk が作成した worktree (e.g. dotfiles.test-feature) も
;; "dotfiles" perspective に統合される
(defun my/persp-projectile-creator (project)
  "Return perspective name for PROJECT.
For git worktrees, use the main repository's directory name
so they share the same perspective as the main repo."
  (let ((root (if (listp project) (car project) project)))
    (or (my/worktree-main-repo-name root)
        (projectile-project-name project))))

;; treemacs-projectile: `treemacs-projectile-mode` was removed in newer versions.
;; Projectile integration is now built into treemacs core via
;; `treemacs-project-follow-mode` (enabled below).
(leaf treemacs-projectile
  :after treemacs)

;; Tree file explorer (Treemacs)
(defun my/treemacs-show-project ()
  "Open treemacs at current projectile project root.
Forces re-root even if treemacs was already open on a different project."
  (interactive)
  (if (projectile-project-root)
      (treemacs-add-and-display-current-project-exclusively)
    (treemacs)))

;; SPC f で treemacs を起動 (leaf の :bind は eval-after-load でラップされるため
;; treemacs 未ロード時にキーが無効になる → 直接 define-key する)
(evil-define-key 'normal 'global (kbd "SPC f") #'my/treemacs-show-project)

(leaf treemacs
  :config
  (treemacs-project-follow-mode 1))

;; treemacs バッファは (treemacs-evil を読まない限り) evil normal state で開かれる。
;; keymap をシンボルで渡す `evil-define-key' は遅延適用が効かないことがあるため、
;; treemacs ロード後に実体の keymap へ直接束縛する。
;; "yy" は y がオペレータのままだと衝突するので、treemacs 内では y をプレフィックス扱いにする。
(with-eval-after-load 'treemacs
  (evil-define-key 'normal treemacs-mode-map
    (kbd "SPC f") #'treemacs
    (kbd "N") #'treemacs-create-file
    (kbd "K") #'treemacs-create-dir
    (kbd "D") #'treemacs-delete-file
    (kbd "yy") #'treemacs-copy-absolute-path-at-point))

;; projectile でのプロジェクト切替後に treemacs を追従させる
;; treemacs-project-follow-mode は default-directory の変更に反応するが、
;; projectile-persp-switch-project 経由の切替では確実に発火しないため、
;; projectile の公式フックを使って強制的に再ルートする。
(add-hook 'projectile-after-switch-project-hook
          (defun my/treemacs-follow-project ()
            "After switching project via Projectile, re-root treemacs to the new project."
            (when (and (fboundp 'treemacs-add-and-display-current-project-exclusively)
                       (projectile-project-root))
              (treemacs-add-and-display-current-project-exclusively))))

(leaf treemacs-evil
  :after treemacs
  :config
  (with-eval-after-load 'treemacs-evil
    ;; Neotree 時代のキーバインドを再現
    (define-key evil-treemacs-state-map (kbd "q") #'treemacs-quit)
    (define-key evil-treemacs-state-map (kbd "g") #'treemacs-refresh)
    (define-key evil-treemacs-state-map (kbd "l") #'treemacs-RET-action)
    (define-key evil-treemacs-state-map (kbd "N") #'treemacs-create-file)
    (define-key evil-treemacs-state-map (kbd "K") #'treemacs-create-dir)
    (define-key evil-treemacs-state-map (kbd "D") #'treemacs-delete-file)
    (define-key evil-treemacs-state-map (kbd "M") #'treemacs-rename-file)
    (define-key evil-treemacs-state-map (kbd "H") #'treemacs-toggle-hidden-files)
    (define-key evil-treemacs-state-map (kbd "yy") #'treemacs-copy-absolute-path-at-point)))

;; Treemacs x Perspective integration
;; 使うときは (treemacs-perspective-mode 1) を明示的に有効化
(leaf treemacs-perspective
  :after (treemacs perspective))

;; Translate
(leaf google-translate
  :custom
  (google-translate-translation-directions-alist . '(("en" . "ja")
                                                     ("ja" . "en"))))
;; wakatime: 起動時には不要（analytics 目的）なため idle timer で遅延起動
(leaf wakatime-mode
  :init
  (run-with-idle-timer 5 nil
		       (lambda ()
			 (require 'wakatime-mode)
			 (setq wakatime-cli-path (string-trim (shell-command-to-string "which wakatime-cli")))
			 (global-wakatime-mode 1))))

;; Typst
(leaf typst-ts-mode
  :hook (typst-mode-hook . typst-ts-mode))

;; Preview
(leaf typst-preview
  ;; :vc (:url "https://github.com/havarddj/typst-preview.el")
  ;; :require t
  :config
  (setq typst-preview-browser "firefox"))

;; Ruby support
(leaf inf-ruby)

(leaf enh-ruby-mode)

;; php-mode
(leaf php-mode)

;; Python support
(add-hook 'python-ts-mode-hook (lambda ()
                                 (require 'python-mode)))

;; Language supports

;; dotnet
(leaf dotnet
  :after csharp-mode)

;; C#
(leaf csharp-mode)

;; Nix support
(leaf nix-mode
  :hook
  (nix-ts-mode))

;; Scala suppport
(leaf scala-mode
  :interpreter ("scala" . scala-mode))


(leaf sbt-mode
  :commands sbt-start sbt-command
  :config
  (substitute-key-definition
   'minibuffer-complete-word
   'self-insert-command
   minibuffer-local-completion-map)

  (setq sbt:program-options '("-Dsbt.supershell=false")))

;; Astro support
(leaf astro-ts-mode)

;; Elixir support
(leaf inf-elixir)
(leaf mix)

(leaf elixir-ts-mode
  :hook ((elixir-ts-mode . mix-minor-mode)))

;; KDL supports
(leaf kdl-ts-mode)

;; Quint support (.qnt)
;; quint-mode.el は読み込まれた時点で初めて .qnt を auto-mode-alist に登録する。
;; 遅延ロードできるように、ここで先に登録しておく。
(leaf quint-mode
  :commands quint-mode
  :mode "\\.qnt\\'")

;; Gleam support
;; nixpkgs の tree-sitter-gleam 1.1.0 は echo 対応済みだがノード名が
;; bit_string_* のまま。ABI バージョンで "main" 扱いされると
;; bit_array_* を要求して font-lock-rules-mismatch になる。
;; "1.1.0" を明示すると bit_string_* が使われつつ echo も維持される。
(setq gleam-ts--grammar-revision "1.1.0")

(leaf gleam-ts-mode
  :hook gleam-on-save-mode)

;; Markdown suppot
(leaf markdown-mode
  :bind
  (:markdown-mode-map
   (("<Tab>" . markdown-cycle))))

(leaf markdown-ts-mode
  :config
  (with-eval-after-load 'markdown-ts-mode
    ;; ddskk が `newline' に :around advice (newline@skk-ad) を付けると
    ;; (func-arity 'newline) が (0 . 2) ではなく (0 . many) を返すようになる。
    ;; markdown-ts--run-command-in-code-block はこの arity を (zerop arity) で
    ;; 判定しており、symbol の many を渡すと
    ;; "Wrong type argument: number-or-marker-p, many" で落ちる
    ;; (コードブロック内で RET/C-j/M-RET を押すと発生)。
    ;; newline の実際の arity は (0 . 2) なので、ここで矯正する。
    (advice-add
     'func-arity :around
     (lambda (orig-fun fn)
       (let ((arity (funcall orig-fun fn)))
         (if (and (eq fn 'newline) (eq (cdr arity) 'many))
             (cons (car arity) 2)
           arity))))))

;; textui: md-mode が依存するテキスト UI ライブラリ (yibie/textui)
;; ライブラリなので明示ロードはせず、md-mode 側の require に任せる。
(leaf textui
  :doc "Declarative text UI library for Emacs buffers")

;; md-mode: textui ベースの Markdown 編集・レンダリングモード (yibie/md-mode)
;; 既存の .md -> markdown-mode (lsp / flycheck 連携あり) は維持し、
;; md-mode は M-x md-mode で明示的に切り替えて使う。
;; md-mode 本体は autoload されていないため :commands で登録する。
(leaf md-mode
  :commands md-mode)

;; richmd-mode: Markdown を GitHub 風に表示するマイナーモード (conao3/richmd-mode.el)
;; .md は実際には markdown-ts-mode で開く。markdown-ts-mode は markdown-mode の
;; 派生ではないので、両方の hook に登録する
;; (gfm-mode は markdown-mode の派生なので markdown-mode-hook で足りる)。
;; 生の記法に戻すときは M-x richmd-mode で切り替える。
(defun my/richmd-mode-maybe ()
  "Enable `richmd-mode' unless the current buffer is internal.
Org fontifies Markdown source blocks in a hidden buffer that also runs
the major mode hooks, where overlays are useless."
  (unless (string-prefix-p " " (buffer-name))
    (richmd-mode 1)))

(leaf richmd-mode
  :commands richmd-mode
  :hook ((markdown-mode-hook markdown-ts-mode-hook) . my/richmd-mode-maybe)
  :custom-face
  ;; 既定の倍率 (h1 2.0 / h2 1.5 / h3 1.25、罫線行 1.6) は大きすぎるので抑える。
  ;; :custom-face は spec を丸ごと置き換えるため、height 以外は既定値を書き写す。
  (richmd-mode-heading-1-face
   . '((t :inherit (variable-pitch outline-1) :height 1.4 :weight bold)))
  (richmd-mode-heading-2-face
   . '((t :inherit (variable-pitch outline-2) :height 1.25 :weight bold)))
  (richmd-mode-heading-3-face
   . '((t :inherit (variable-pitch outline-3) :height 1.1 :weight bold)))
  (richmd-mode-heading-rule-face
   . '((((background light)) :overline "#d1d9e0" :height 1.2)
       (((background dark)) :overline "#3d444d" :height 1.2))))

;; leaf の :hook がパッケージロード済み時に確実に効かないため直接登録する。
;; markdown-ts-mode は markdown-mode から派生していないため両方に登録する。
(defun my/blog-markdown-capf-setup ()
  "Register blog tag completion for org buffers."
  (setq-local completion-at-point-functions
              (cons #'my/blog-tag-capf
                    (cons #'cape-emoji completion-at-point-functions))))

(add-hook 'org-mode-hook #'my/blog-markdown-capf-setup)

;; Migemo
(leaf migemo
  :hook (after-init-hook . migemo-init)
  :custom
  `((migemo-command . "cmigemo")
    (migemo-dictionary . "/usr/share/cmigemo/utf-8/migemo-dict"))
  :config
  (setq migemo-dictionary "~/.migemo/utf-8/migemo-dict") 
  (setq migemo-user-dictionary nil)
  (setq migemo-regex-dictionary nil)
  (setq migemo-coding-system 'utf-8-unix)

  ;; Evil の / 検索でも migemo を効かせる
  (with-eval-after-load 'evil
    (advice-add 'evil-isearch-function :around
		(lambda (orig-fun)
		  (if migemo-isearch-enable-p
		      (migemo-search-fun-function)
		    (funcall orig-fun))))))

;; direnv
(leaf direnv
  :config
  (direnv-mode))

(leaf nyan-mode
  :config
  (add-hook 'server-after-make-frame-hook
            (lambda ()
	      (when (display-graphic-p)
                (nyan-mode 1)))))

;; Snippets
(leaf tempel
  :bind ((:evil-insert-state-map
          ("M-a" . tempel-done)))
  :custom
  ;; --init-directory=/tmp/emacsd-{name} で起動するため user-emacs-directory が
  ;; /tmp/emacsd-{name} になり、デフォルトの tempel-path では
  ;; テンプレートが見つからない。絶対パスで明示指定する。
  ((tempel-path . "~/.emacs.d/templates"))
  :config 
  (defun tempel-setup-capf ()
    (setq-local completion-at-point-functions
		(cons #'tempel-complete
		      completion-at-point-functions)))

  (add-hook 'conf-mode-hook 'tempel-setup-capf)
  (add-hook 'prog-mode-hook 'tempel-setup-capf)
  (add-hook 'text-mode-hook 'tempel-setup-capf)

  ;; org-mode は独自に completion-at-point-functions を設定するため
  ;; org-mode-hook で確実に tempel を先頭に追加する
  (add-hook 'org-mode-hook #'tempel-setup-capf)

  (add-hook 'markdown-mode-hook (lambda ()
                                  (setq-local completion-at-point-functions
					      (cons #'tempel-complete
                                                    completion-at-point-functions))))

  (add-hook 'git-commit-mode-hook (lambda ()
                                    (setup-gitmoji)
                                    (setq-local completion-at-point-functions
						(list (cape-capf-super
						       #'tempel-complete
						       #'gitmoji-completion))))))

(leaf tempel-collection)

;; HTTP Request
(leaf request)
(leaf plz)

(autoload 'newsticker-start "newsticker" "Start Newsticker" t)
(autoload 'newsticker-show-news "newsticker" "Goto Newsticker buffer" t)

(setq newsticker-url-list
      '(("Gleam Weekly" "https://gleamweekly.com/atom.xml")
	("Zenn Gleam" "https://zenn.dev/topics/gleam/feed")
	("Gleam Releases" "https://github.com/gleam-lang/gleam/releases.atom")
	("Zenn Trend" "https://zenn.dev/feed")
	("Zenn Emacs" "https://zenn.dev/topics/emacs/feed")
	("Zenn TS" "https://zenn.dev/topics/typescript/feed")
	("Zenn CL" "https://zenn.dev/topics/commonlisp/feed")
	("Zenn Deno" "https://zenn.dev/topics/deno/feed")
	("Zenn Bun" "https://zenn.dev/topics/bun/feed")
	("Zenn Rust" "https://zenn.dev/topics/rust/feed")
	("Zenn Vim" "https://zenn.dev/topics/vim/feed")
	("Zenn Neovim" "https://zenn.dev/topics/neovim/feed")
	("Zenn Scheme" "https://zenn.dev/topics/scheme/feed")
	("Zenn Hono" "https://zenn.dev/topics/hono/feed")
	("Zenn React" "https://zenn.dev/topics/react/feed")
	("Zenn GCP" "https://zenn.dev/topics/googlecloud/feed")
	("Zenn AWS" "https://zenn.dev/topics/aws/feed")
	("TechFeed" "https://techfeed.io/feeds/categories/all")
	("Hacker News" "https://hnrss.org/frontpage")
	("輪ごむの空き箱" "https://wagomu.me/rss.xml")))

;; newsticker keybinds
(evil-define-key 'normal newsticker-treeview-mode-map (kbd "o") 'newsticker-treeview-browse-url)
(evil-define-key 'normal newsticker-treeview-mode-map (kbd "q") 'newsticker-treeview-quit)

(evil-define-key 'normal newsticker-treeview-list-mode-map (kbd "o") 'newsticker-treeview-browse-url)
(evil-define-key 'normal newsticker-treeview-list-mode-map (kbd "q") 'newsticker-treeview-quit)

(evil-define-key 'normal newsticker-treeview-mode-map (kbd "j") 'newsticker-treeview-next-feed)
(evil-define-key 'normal newsticker-treeview-mode-map (kbd "k") 'newsticker-treeview-prev-feed)

(evil-define-key 'normal newsticker-treeview-mode-map (kbd "n") 'newsticker-treeview-next-item)
(evil-define-key 'normal newsticker-treeview-mode-map (kbd "p") 'newsticker-treeview-prev-item)

(leaf eww
  :config
  (evil-define-key 'normal eww-mode-map
    (kbd "r") 'eww-reload))

(leaf editorconfig
  :config
  (editorconfig-mode 1))

(leaf ledger
  :config)

(leaf grugru
  :after evil
  :bind ((:evil-normal-state-map
          ("C-a" . grugru))
         (:evil-normal-state-map
          ("C-x" . grugru-backward)))
  :config
  ;; ref: https://github.com/ROCKTAKEY/grugru/issues/44
  (defun +grugru--getter-number ()
    (if (string-match-p "^-?\\(?:[0-9]*[.]\\)?[0-9]+$" (thing-at-point 'word))
	(bounds-of-thing-at-point 'number)))

  (push '(number . +grugru--getter-number) grugru-getter-alist)

  (grugru-define-global
   'number
   (lambda (arg &optional rev)
     (let ((num (string-to-number arg)))
       (number-to-string (if rev (- num 1) (+ num 1)))))))

(leaf sublimity)

(leaf iscroll)

(leaf folding-mode
  :if (locate-library "folding-mode"))

(leaf rg)

(leaf open-junk-file
  :custom
  (open-junk-file-format . "/tmp/junk/%Y_%m_%d_%H%M%S.")
  :bind (("C-x j" . open-junk-file)))

(leaf fold-this)

(leaf alert
  :config
  (setq alert-default-style 'libnotify))

(leaf aas
  ;; :hook (text-mode . aas-activate-for-major-mode)
  :init
  (with-eval-after-load 'aas
    (aas-set-snippets 'global)
    (aas-set-snippets 'markdown-mode)
    (aas-set-snippets 'prog-mode)))

;; AI
(defvar openrouter-apikey nil "OpenRouter API key.")
(defvar figma-apikey nil "Figma API key.")

;; authinfo.gpg の復号に Emacs 組み込みの auth-source を使用。
;; gpg-agent のキャッシュと連携し、キャッシュがない時はミニバッファで
;; パスワード入力を求める。一度入力すれば gpg-agent がキャッシュする。
;; loopback モードにより pinentry-qt ではなく Emacs minibuffer を使用。
(setq epg-pinentry-mode 'loopback)

;; plstore（smudge の oauth2 トークン保存先 ~/.emacs.d/oauth2.plstore 等）を
;; 対称鍵暗号ではなく自分の GPG 鍵への公開鍵暗号にする。
;; plstore-encrypt-to が未設定（nil）だと plstore は対称鍵暗号を使い、
;; 保存のたびに毎回パスフレーズを要求する。GnuPG は対称鍵暗号のパス
;; フレーズをキャッシュしないため、smudge のプレイヤーステータス
;; ポーリング（5秒間隔、smudge-player-status-refresh-interval）のたびに
;; トークンの再保存が走ると、5秒おきに無限にパスフレーズを求められる。
;; 公開鍵暗号なら暗号化（保存）にパスフレーズは不要になる。
(setq plstore-encrypt-to "comamoca.dev@gmail.com")

(defvar my/auth-source-cache nil
  "Alist of (machine . password) parsed from authinfo.gpg.")

(defun my/authinfo-parse ()
  "Parse ~/.authinfo.gpg into my/auth-source-cache.
Uses Emacs built-in auth-source which integrates with EPA for GPG decryption.
Returns t on success, nil on failure (e.g. user cancelled passphrase prompt)."
  (condition-case err
      (progn
        ;; authinfo.gpg を auth-sources に一時設定して復号
        (let ((auth-sources '("~/.authinfo.gpg"))
              (auth-source-do-cache nil))
          (setq my/auth-source-cache
                (mapcar
                 (lambda (entry)
                   (let* ((mach (plist-get entry :host))
                          (secret (plist-get entry :secret))
                          (pass (if (functionp secret)
                                    (funcall secret)
                                  secret)))
                     (cons mach pass)))
                 (auth-source-search :max 100 :require '(:secret))))
          t))
    (quit (message "authinfo.gpg の復号がキャンセルされました")
          nil)
    (error (message "authinfo.gpg の復号に失敗: %s" (error-message-string err))
           nil)))

(defun get-secret (key)
  "Retrieve secret for KEY from cached authinfo.
On first call, parses ~/.authinfo.gpg (may prompt for GPG passphrase)."
  (unless my/auth-source-cache
    (my/authinfo-parse))
  (cdr (assoc key my/auth-source-cache)))

;; ECA
(leaf eca
  :config
  (setq eca-custom-command '("~/.bin/eca")))

(leaf mcp
  :after gptel)

(leaf gptel-integration
  :after mcp)

(defvar my/gptel-opencode-configured nil)

(defun my/gptel-setup-opencode-backend ()
  "Configure gptel to use OpenCode Go backend.
Must be called after `opencode-go-apikey' is set."
  (when (and (boundp 'opencode-go-apikey) opencode-go-apikey
             (not my/gptel-opencode-configured))
    (setq gptel-model 'deepseek-v4-flash
          gptel-backend (gptel-make-openai "OpenCode Go"
                          :host "opencode.ai"
                          :endpoint "/zen/go/v1/chat/completions"
                          :stream t
                          :key opencode-go-apikey
                          :models '(deepseek-v4-flash
                                    deepseek-v4-pro
                                    kimi-k2.5
                                    kimi-k2.6
                                    qwen3.7-plus
                                    glm-5.1
                                    glm-5.2
                                    mimo-v2.5
                                    mimo-v2.5-pro
                                    minimax-m2.7)))
    (setq my/gptel-opencode-configured t)))

;; デーモン起動時に1回だけ全APIキーを読み込む（フレーム生成のたびに
;; gpg --decrypt が走るのを防ぐ）
;; デーモン時は GPG パスフレーズプロンプトが init をブロックするため
;; 遅延読み込み（get-secret 初回呼び出し時）。非デーモン時は即時読み込み。
(defun my/load-secrets ()
  "Load all API keys from authinfo.gpg once at daemon startup."
  (setenv "GEMINI_API_KEY" (get-secret "gemini.google.com"))
  (setenv "OPENROUTER_API_KEY" (get-secret "openrouter.ai"))
  (setenv "ZAI_API_KEY" (get-secret "z.ai"))
  (setq wakatime-api-key (get-secret "wakatime"))
  (setq openrouter-apikey (get-secret "openrouter.ai"))
  (setq opencode-go-apikey (get-secret "opencode"))
  (setq gemini-apikey (get-secret "gemini.google.com"))
  (setq figma-apikey (get-secret "figma-apikey"))
  (setq claude-shell-api-token (get-secret "openrouter.ai"))
  (setq smudge-oauth2-client-secret (get-secret "spotify-secret"))
  (setq smudge-oauth2-client-id (get-secret "spotify-id"))
  (my/gptel-setup-opencode-backend))
(unless (daemonp)
  (my/load-secrets))

(leaf gptel
  :config
  (setq gptel-send-key (kbd "C-j"))
  ;; 初回読み込み時に既に API key が設定済みなら即座にbackendを構成
  (my/gptel-setup-opencode-backend)

  (with-eval-after-load 'gptel
    (gptel-make-tool
     :function (lambda (filepath)
		 (with-temp-buffer
                   (insert-file-contents (expand-file-name filepath))
                   (buffer-string)))
     :name "read_file"
     :description "Read and display the contents of a file"
     :args (list '(:name "filepath"
			 :type string
			 :description "Path to the file to read. Supports relative paths and ~."))
     :category "filesystem")

    (gptel-make-tool
     :function (lambda (url)
		 (with-current-buffer (url-retrieve-synchronously url)
                   (goto-char (point-min))
                   (forward-paragraph)
                   (let ((dom (libxml-parse-html-region (point) (point-max))))
                     (run-at-time 0 nil #'kill-buffer (current-buffer))
                     (with-temp-buffer
                       (shr-insert-document dom)
                       (buffer-substring-no-properties (point-min) (point-max))))))
     :name "read_url"
     :description "Fetch and read the contents of a URL"
     :args (list '(:name "url"
			 :type string
			 :description "The URL to read"))
     :category "web"))

  )

(leaf gptel-integrations
  :after gptel
  :init
  (require 'gptel-integrations))

;; AI codeing
(leaf aider
  :custom
  ((aider-args . '("--watch-files" "--model" "zai/glm-4.5"))))

(leaf aidermacs
  :custom
  ((aidermacs-default-model . "zai/glm-4.5")
   (aidermacs-watch-files . t))
  :config
  (setq aidermacs-watch-files t)
  (setq aidermacs-extra-args '("--yes-always" "--model" "zai/glm-4.5"))
  (setq aidermacs-backend 'vterm))

;; (aidermacs-default-model . "gemini/gemini-2.5-flash-preview-04-17")


(leaf mcp-hub
  :config
  (let ((figma-api-key (concat "--figma-api-key=" figma-apikey))
        (home (getenv "HOME")))
    (setq mcp-hub-servers
	  `(("filesystem" . (:command "npx" :args ("-y" "@modelcontextprotocol/server-filesystem" ,home)))
            ("fetch" . (:command "uvx" :args ("mcp-server-fetch")))
            ("awesome-yasunori" . (:command "npx" :args ("mcp-remote" "https://api.yasunori.dev/awesome/mcp")))
            ("imasparql" . (:command "npx" :args ("mcp-remote" "https://gitmcp.io/imas/imasparql")))
            ("figma" . (:command "npx" :args ("-y" "figma-developer-mcp" ,figma-api-key "--stdio")))
            ("claude_code" . (:command "claude" :args ("mcp" "serve")))
            ("serena" . (:command "uvx" :args ("--from" "git+https://github.com/oraios/serena" "serena" "start-mcp-server")))))))

;; :hook (server-after-make-frame-hook . #'mcp-hub-start-all-server)

;; minimap: デフォルト無効化（常時表示はredisplayの倍増を引き起こす）
(leaf minimap
  :custom ((minimap-window-location . 'right)
           (minimap-minimum-width . 20)
           (minimap-major-modes . '(prog-mode
                                    markdown-mode
                                    html-mode
                                    fundamental-mode)))
  :bind ("C-x m" . minimap-mode))

(leaf rainbow-delimiters
  :hook
  (prog-mode-hook . rainbow-delimiters-mode))

(leaf ox-zenn
  :after org
  :require ox-publish
  :defun zenn/f-parent org-publish
  :defvar org-publish-project-alist
  :preface
  (defvar zenn/org-dir "~/.ghq/github.com/Comamoca/zenn/org")

  (defun zenn/org-publish (arg)
    "Publish zenn blog files."
    (interactive "P")
    (let ((force (or (equal '(4) arg) (equal '(64) arg)))
          (async (or (equal '(16) arg) (equal '(64) arg))))
      (org-publish "zenn" arg force async)))

  :config
  (setf
   (alist-get "zenn" org-publish-project-alist nil nil #'string=)
   (list
    :base-directory (expand-file-name "" zenn/org-dir)
    :base-extension "org"
    :publishing-directory (expand-file-name "../" zenn/org-dir)
    :recursive t
    :publishing-function 'org-zenn-publish-to-markdown)))

;; Zenn CLI
(defvar zenn-cli-executable "zenn")

(defun zenn-cli--project-root ()
  (or (and (fboundp 'projectile-project-root)
           (ignore-errors (projectile-project-root)))
      default-directory))

(defun zenn-cli-p ()
  (let ((root (zenn-cli--project-root)))
    (or (file-directory-p (expand-file-name "articles" root))
        (file-directory-p (expand-file-name "books" root))
        (and (file-exists-p (expand-file-name "package.json" root))
             (with-temp-buffer
	       (insert-file-contents (expand-file-name "package.json" root))
	       (search-forward "zenn-cli" nil t))))))

(defmacro zenn-cli--with-check (&rest body)
  `(if (zenn-cli-p)
       (progn ,@body)
     (message "このディレクトリはZennリポジトリではありません。`zenn init' で初期化してください。")))

(defun zenn-cli--build-args (&rest flag-val-pairs)
  "Build CLI arg string from alternating FLAG VALUE pairs.
VALUE can be nil (skip), t (flag only), or a non-empty string (flag + value)."
  (let (parts)
    (while flag-val-pairs
      (let ((flag (pop flag-val-pairs))
            (val  (pop flag-val-pairs)))
        (cond
         ((null val))
         ((eq val t) (push flag parts))
         ((and (stringp val) (not (string-empty-p val)))
          (push (concat flag " " (shell-quote-argument val)) parts)))))
    (string-join (nreverse parts) " ")))

(defun zenn-cli--run (subcmd args)
  (let ((default-directory (zenn-cli--project-root))
        (cmd (concat zenn-cli-executable " " subcmd
                     (if (string-empty-p args) "" (concat " " args)))))
    (compile cmd)))

(defun zenn-cli--run-async (subcmd args)
  (let ((default-directory (zenn-cli--project-root))
        (cmd (concat zenn-cli-executable " " subcmd
                     (if (string-empty-p args) "" (concat " " args))))
        (buf (format "*zenn %s*" subcmd)))
    (async-shell-command cmd buf)
    (message "zenn %s を起動しました" subcmd)))

(defun zenn-cli-init ()
  (interactive)
  (let ((default-directory (zenn-cli--project-root)))
    (compile (concat zenn-cli-executable " init"))))

(defun zenn-cli-preview ()
  (interactive)
  (zenn-cli--with-check
   (let* ((port  (read-string "ポート番号 (デフォルト: 8000): "))
          (host  (read-string "ホスト名 (省略可): "))
          (open  (y-or-n-p "起動時にブラウザを開く? "))
          (watch (y-or-n-p "ホットリロードを有効にする? "))
          (args  (zenn-cli--build-args
                  "--port"  (if (string-empty-p port) nil port)
                  "--host"  (if (string-empty-p host) nil host)
                  "--open"  (if open t nil)
                  "--no-watch" (if watch nil t))))
     (zenn-cli--run-async "preview" args))))

(defun zenn-cli-new-article ()
  (interactive)
  (zenn-cli--with-check
   (let* ((slug  (read-string "スラッグ (12〜50字, 省略可): "))
          (title (read-string "タイトル (省略可): "))
          (type  (completing-read "タイプ: " '("tech" "idea") nil t))
          (emoji (read-string "絵文字 (1文字, 省略可): "))
          (pub   (y-or-n-p "公開設定を true にする? "))
          (pubname (read-string "Publication名 (省略可): "))
          (args  (zenn-cli--build-args
                  "--slug"             (if (string-empty-p slug) nil slug)
                  "--title"            (if (string-empty-p title) nil title)
                  "--type"             (if (string-empty-p type) nil type)
                  "--emoji"            (if (string-empty-p emoji) nil emoji)
                  "--published"        (if pub "true" "false")
                  "--publication-name" (if (string-empty-p pubname) nil pubname))))
     (zenn-cli--run "new:article" args))))

(defun zenn-cli-new-book ()
  (interactive)
  (zenn-cli--with-check
   (let* ((slug    (read-string "スラッグ (12〜50字, 省略可): "))
          (title   (read-string "タイトル (省略可): "))
          (summary (read-string "紹介文 (省略可): "))
          (price   (read-string "価格 (0 または 200〜5000, 省略可): "))
          (pub     (y-or-n-p "公開設定を true にする? "))
          (args    (zenn-cli--build-args
                    "--slug"      (if (string-empty-p slug) nil slug)
                    "--title"     (if (string-empty-p title) nil title)
                    "--summary"   (if (string-empty-p summary) nil summary)
                    "--price"     (if (string-empty-p price) nil price)
                    "--published" (if pub "true" "false"))))
     (zenn-cli--run "new:book" args))))

(defun zenn-cli-list-articles ()
  (interactive)
  (zenn-cli--with-check
   (let* ((fmt  (completing-read "フォーマット (省略可): " '("" "tsv" "json") nil t))
          (args (zenn-cli--build-args "--format" (if (string-empty-p fmt) nil fmt))))
     (zenn-cli--run "list:articles" args))))

(defun zenn-cli-list-books ()
  (interactive)
  (zenn-cli--with-check
   (let* ((fmt  (completing-read "フォーマット (省略可): " '("" "tsv" "json") nil t))
          (args (zenn-cli--build-args "--format" (if (string-empty-p fmt) nil fmt))))
     (zenn-cli--run "list:books" args))))

(defun zenn-cli-version ()
  (interactive)
  (message "%s" (string-trim
                 (shell-command-to-string (concat zenn-cli-executable " --version")))))

(pretty-hydra-define zenn-cli-hydra
  (:separator "-" :title "Zenn CLI" :foreign-key warn :quit-key "q" :exit t)
  ("New"
   (("a" zenn-cli-new-article "新しい記事")
    ("b" zenn-cli-new-book    "新しい本"))

   "List"
   (("la" zenn-cli-list-articles "記事一覧")
    ("lb" zenn-cli-list-books    "本一覧"))

   "Other"
   (("p" zenn-cli-preview "プレビュー")
    ("i" zenn-cli-init    "初期化")
    ("v" zenn-cli-version "バージョン"))))

(define-key evil-normal-state-map (kbd "SPC z") #'zenn-cli-hydra/body)

(leaf verb
  :after org)

(leaf quickrun
  :require t
  :config
  (quickrun-add-command "gleam"
    '((:command . "gleam")
      (:exec    . ("gleam run"))
      (:remove  . ("build")))
    :default "gleam"))

(leaf smartchr
  :require t
  :config
  (define-key evil-insert-state-map (kbd ">")
	      (smartchr '( ">" "-> " "|>" "<>" "<-"))))

(leaf smudge
  )

;; site-lisp はこのリポジトリで管理する自作 Elisp。
;; ~/.emacs.d/lisp は .gitignore 済み (個人の置き場) なので、宣言として
;; 残したいモジュールはこちらに置く。
(add-to-list 'load-path "~/.emacs.d/site-lisp")

;; smudge OAuth 認証時に Firefox で認証画面を開く
(add-to-list 'load-path "~/.emacs.d/lisp")
(require 'smudge-oauth-browser)

;; Ghostel 上の Coding Agent へ minibuffer から文字列を注入する
(require 'my-ghostel-prompt)

;; /dev/null へ commit を投稿する非同期クライアント
;; (本体は ghq 管理の別リポジトリ: ~/.ghq/github.com/Comamoca/devnull.el)
;; キーバインドは設けない (M-x devnull-log / devnull-commit / devnull-reply など)。
;; 認証は SSH 鍵署名: ssh-agent または ~/.ssh/*.pub から GitHub 登録鍵を
;; 自動検出し、ssh-keygen -Y sign で署名する。事前のログイン操作は不要。
;; パスフレーズ付き鍵を使う場合は ssh-agent に先に登録しておくと
;; Emacs 側ではダイアログが出ない。
;; plz.el (curl) を要求するため、実際に使う時まで lazy load する。
;; plz は emacs.nix の emacsPackages に含まれているので追加インストール不要。
(add-to-list 'load-path (expand-file-name "~/.ghq/github.com/Comamoca/devnull.el"))
(autoload 'devnull-log "devnull" "Show the /dev/null log." t)
(autoload 'devnull-user-commits "devnull" "Show a user's commits." t)
(autoload 'devnull-commit "devnull" "Post a commit." t)
(autoload 'devnull-commit-region "devnull" "Post the region." t)
(autoload 'devnull-reply "devnull" "Reply to a commit." t)

(with-eval-after-load 'devnull
  (setq devnull-signing-key nil)
  ;; hydra を使っている人向けのオプション。t にすると devnull-mode で
  ;; C-c C-h に devnull-hydra を割り当てる (hydra 未導入なら黙って無効)。
  ;; 既定では ssh-agent を優先し、見つからなければ ~/.ssh の鍵を使う。
  (setq devnull-hydra-enabled t)
  (devnull-hydra-setup))

(leaf ox-typst
  :after org
  :require t
  :config
  ;; touying 用の派生バックエンド。ox-typst は見出しを
  ;; `#heading(level: N)[...]' で出力するが、これだと `depth' フィールドが
  ;; 立たず touying のスライド分割 (`it.depth') が失敗する。
  ;; 見出しだけ Typst のマークアップ `= 見出し' で出力する。
  ;; レベルは相対ではなく org の見出しレベルそのまま (`**' → `==') にする。
  ;; `*' を書かずに `**' だけでスライドを並べられるようにするため。
  (defun my/org-typst-touying-headline (headline contents info)
    (concat (make-string (org-element-property :level headline) ?=)
            " "
            (org-export-data (org-element-property :title headline) info)
            "\n"
            contents))

  ;; `#+TYPST_TITLE_SLIDE: <関数名>' があれば、#+TITLE / #+SUBTITLE /
  ;; #+AUTHOR / #+TYPST_ICON を名前付き引数にしてその関数を呼ぶ。
  ;; 関数自体はスライド側の Typst ライブラリで定義する。
  (defun my/org-typst-touying--title-slide (info)
    (when-let* ((fn (org-string-nw-p (plist-get info :typst-title-slide))))
      (let* ((data (lambda (key)
                     (when-let* ((v (plist-get info key)))
                       (org-string-nw-p (org-export-data v info)))))
             (title (funcall data :title))
             (subtitle (funcall data :subtitle))
             (author (and (plist-get info :with-author) (funcall data :author)))
             (icon (org-string-nw-p (plist-get info :typst-icon)))
             (args (delq nil
                         (list (and title (format "title: [%s]" title))
                               (and subtitle (format "subtitle: [%s]" subtitle))
                               (and author (format "author: [%s]" author))
                               (and icon (format "icon: image(%s, width: 10%%)"
                                                 (org-typst--as-string icon)))))))
        (format "#%s(%s)\n" (string-trim fn) (string-join args ", ")))))

  ;; ox-typst は `#set heading(numbering: ...)' を必ず出力するので、
  ;; スライドでは番号を消す。タイトルスライドは本文の先頭に置く。
  (defun my/org-typst-touying-template (contents info)
    (let ((org-typst-heading-numbering 'none))
      (org-typst-template
       (concat (my/org-typst-touying--title-slide info) contents)
       info)))

  ;; `#+begin_note ... #+end_note' を touying の `#speaker-note[...]' にする。
  ;; それ以外の special block は ox-typst の既定どおり中身だけを出す。
  (defun my/org-typst-touying-special-block (special-block contents info)
    (if (string-equal (downcase (org-element-property :type special-block))
                      "note")
        (format "#speaker-note[\n%s]\n" (or contents ""))
      (org-typst-special-block special-block contents info)))

  ;; ox-typst は .typ のディレクトリを --root にするため、
  ;; `../../lib/theme.typ' のような共有ライブラリを読めない。
  ;; flake.nix のあるディレクトリ (無ければ VCS ルート) を --root にする。
  (defun my/org-typst-touying-compile (typst-file)
    (let* ((dir (file-name-directory (expand-file-name typst-file)))
           (root (or (locate-dominating-file dir "flake.nix")
                     (vc-root-dir)
                     dir))
           (org-typst-process
            (format "typst c \"%%s\" --root %s"
                    (shell-quote-argument (expand-file-name root)))))
      (org-typst-compile typst-file)))

  ;; プロジェクト系の設定で default-directory がリポジトリ直下になることが
  ;; あるため、.typ は必ず org ファイルと同じディレクトリに出力する。
  ;; indirect buffer では `buffer-file-name' が nil なので base buffer を見る。
  (defun my/org-typst-touying--output-file (subtreep)
    (let* ((file (buffer-file-name (buffer-base-buffer)))
           (default-directory
            (if file (file-name-directory file) default-directory)))
      (expand-file-name (org-export-output-file-name ".typ" subtreep))))

  (defun my/org-typst-touying-export-to-typst
      (&optional async subtreep visible-only body-only ext-plist)
    (interactive)
    (org-export-to-file 'typst-touying
        (my/org-typst-touying--output-file subtreep)
      async subtreep visible-only body-only ext-plist))

  (defun my/org-typst-touying-export-to-pdf
      (&optional async subtreep visible-only body-only ext-plist)
    (interactive)
    (org-export-to-file 'typst-touying
        (my/org-typst-touying--output-file subtreep)
      async subtreep visible-only body-only ext-plist
      #'my/org-typst-touying-compile))

  ;; C-c y で touying 用 .typ を書き出す (y は touying の y)
  (define-key org-mode-map (kbd "C-c y") #'my/org-typst-touying-export-to-typst)

  ;; slides リポジトリの org は保存時に .typ へ自動で書き出す。
  ;; 旧来のスライドは babel の :tangle で main.typ を作っているので、
  ;; 書き出すと上書きしてしまう。ox-typst 用の org
  ;; (#+TYPST_TITLE_SLIDE か、ox-typst.typ を読む #+TYPST_HEADER がある)
  ;; だけを対象にする。
  (defvar my/org-typst-touying-auto-export-root
    "~/.ghq/github.com/Comamoca/slides/"
    "保存時に typst-touying で自動書き出しする org を置くディレクトリ。")

  (defun my/org-typst-touying--auto-export-p ()
    (when-let* ((file (buffer-file-name (buffer-base-buffer))))
      (and (file-in-directory-p
            file (expand-file-name my/org-typst-touying-auto-export-root))
           (let ((kw (org-collect-keywords
                      '("TYPST_TITLE_SLIDE" "TYPST_HEADER"))))
             (or (assoc "TYPST_TITLE_SLIDE" kw)
                 (seq-some (lambda (v) (string-search "ox-typst.typ" v))
                           (cdr (assoc "TYPST_HEADER" kw))))))))

  (defun my/org-typst-touying--auto-export ()
    (when (my/org-typst-touying--auto-export-p)
      (condition-case err
          (message "Exported %s"
                   (abbreviate-file-name
                    (my/org-typst-touying-export-to-typst)))
        (error (message "typst-touying auto export failed: %s"
                        (error-message-string err))))))

  (defun my/org-typst-touying-setup-auto-export ()
    (add-hook 'after-save-hook #'my/org-typst-touying--auto-export nil t))

  (add-hook 'org-mode-hook #'my/org-typst-touying-setup-auto-export)

  (org-export-define-derived-backend 'typst-touying 'typst
    :translate-alist '((headline . my/org-typst-touying-headline)
                       (template . my/org-typst-touying-template)
                       (special-block . my/org-typst-touying-special-block))
    :options-alist
    '((:subtitle "SUBTITLE" nil nil parse)
      (:typst-title-slide "TYPST_TITLE_SLIDE" nil nil t)
      (:typst-icon "TYPST_ICON" nil nil t))
    :menu-entry
    '(?Y "Export to Typst (touying slides)"
         ((?f "As Typst file" my/org-typst-touying-export-to-typst)
          (?p "As PDF file" my/org-typst-touying-export-to-pdf)
          (?o "As PDF file and open"
              (lambda (a s v b)
                (if a (my/org-typst-touying-export-to-pdf t s v b)
                  (org-open-file
                   (my/org-typst-touying-export-to-pdf nil s v b)))))))))

(leaf agent-shell
  :require t
  :init
  ;; テキストバッファ（ファイル）を初めて開いた時に agent-shell をロード
  (defun my/load-agent-shell-once ()
    (require 'agent-shell)
    (remove-hook 'find-file-hook #'my/load-agent-shell-once))
  (add-hook 'find-file-hook #'my/load-agent-shell-once)
  :hook
  (agent-shell-mode-hook . (lambda ()
                             (setq bidi-inhibit-bpa t)
                             (setq bidi-display-reordering nil)))
  :config
  (setq agent-shell-opencode-default-model-id "opencode-go/deepseek-v4.1-flash")
  (setq agent-shell-anthropic-authentication
	(agent-shell-anthropic-make-authentication :login t))
  (setq agent-shell-anthropic-claude-acp-command
	`("env" "--unset=CLAUDECODE" ,(executable-find "claude-agent-acp")))
  ;; claude は home-manager の home-manager-path から直接入っており、ラッパーの
  ;; ~/.nix-profile/bin/.claude-wrapped は存在しない。実体を渡す。
  (setq agent-shell-anthropic-claude-environment
	`(,(format "CLAUDE_CODE_EXECUTABLE=%s"
		   (or (executable-find "claude") "claude"))))
  ;; jcode: `jcode acp' を ACP エージェントとして登録する。
  ;; 認証とモデルは jcode 自身が ~/.jcode/config.toml (env_file = "omniroute.env")
  ;; から読むので、ここで環境変数を渡す必要はない。
  (defun my/agent-shell-jcode-make-config ()
    "jcode 用の agent-shell 設定を返す。"
    (agent-shell-make-agent-config
     :identifier 'jcode
     :mode-line-name "jcode"
     :buffer-name "jcode"
     :shell-prompt "jcode> "
     :shell-prompt-regexp "jcode> "
     :client-maker (lambda (buffer)
                     (agent-shell--make-acp-client
                      :command "jcode"
                      :command-params '("acp")
                      :environment-variables nil
                      :context-buffer buffer))
     :install-instructions "jcode を PATH に置く (llm-agents.jcode)。"))
  (add-to-list 'agent-shell-agent-configs #'my/agent-shell-jcode-make-config)

  ;; jcode のモデル切替。jcode acp がモデル一覧として返す ID はプロバイダ名の
  ;; 付かない裸の名前 (claude-opus-5-5 など) で、ACP セッションの裸の名前は
  ;; OpenRouter のルートとして解決される。OpenRouter は鍵が無いので 401 か
  ;; 「OPENROUTER_API_KEY not found」で失敗する。さらに 401 の後しばらくは、
  ;; 共有サーバー上の他のセッションまで failover エラーで落ちる。
  ;; `provider:model' 形式 (claude:claude-opus-5-5、opencode-go:deepseek-v4-pro、
  ;; omniroute:static-thrifty) なら正しく切り替わるので (jcode 1.11.7 で実測)、
  ;; jcode バッファでは agent-shell 標準のモデル選択 (C-c C-v、transient の v、
  ;; ヘッダのモデル名クリック) をこの形式の `/model' 送信に置き換える。
  (defvar my/agent-shell-jcode-cli-providers '("claude" "opencode-go" "fireworks")
    "`jcode -p P model list' でモデル一覧を引くプロバイダ。")

  (defvar my/agent-shell-jcode-config-providers '("omniroute" "weave")
    "~/.jcode/config.toml の [[providers.P.models]] からモデル一覧を引くプロバイダ。")

  (defun my/agent-shell-jcode--config-models (provider)
    "~/.jcode/config.toml に書かれた PROVIDER のモデル ID を返す。"
    (let ((file (expand-file-name "~/.jcode/config.toml"))
          (header (format "[[providers.%s.models]]" provider))
          ids)
      (when (file-readable-p file)
        (with-temp-buffer
          (insert-file-contents file)
          (goto-char (point-min))
          (while (search-forward header nil t)
            (when (re-search-forward "^id = \"\\([^\"]+\\)\"" nil t)
              (push (match-string 1) ids)))))
      (nreverse ids)))

  (defun my/agent-shell-jcode--model-specs ()
    "jcode の `/model' に渡せる `provider:model' のリストを返す。"
    (let ((jcode (or (executable-find "jcode")
                     (user-error "jcode が見つからない"))))
      (append
       (mapcan (lambda (provider)
                 (mapcar (lambda (model) (concat provider ":" model))
                         (ignore-errors
                           (process-lines jcode "-p" provider "model" "list"))))
               my/agent-shell-jcode-cli-providers)
       (mapcan (lambda (provider)
                 (mapcar (lambda (model) (concat provider ":" model))
                         (my/agent-shell-jcode--config-models provider)))
               my/agent-shell-jcode-config-providers))))

  (defun my/agent-shell-jcode-buffer-p ()
    "現在のバッファが jcode の agent-shell なら non-nil。"
    (and (derived-mode-p 'agent-shell-mode)
         (eq (map-nested-elt agent-shell--state '(:agent-config :identifier))
             'jcode)))

  (defun my/agent-shell-jcode-set-model (spec)
    "jcode セッションのモデルを SPEC (`provider:model') に切り替える。"
    (interactive
     (progn
       (unless (my/agent-shell-jcode-buffer-p)
         (user-error "jcode の agent-shell バッファではない"))
       (list (completing-read "jcode model (provider:model): "
                              (my/agent-shell-jcode--model-specs)))))
    (when (shell-maker-busy)
      (user-error "jcode が応答中。終わってから切り替える"))
    (let ((start (agent-shell--prompt-input-start)))
      (unless start
        (user-error "入力プロンプトが無い"))
      ;; `/model' は入力の先頭にあるときだけコマンドとして扱われる。
      (unless (string-blank-p (buffer-substring-no-properties start (point-max)))
        (user-error "入力中のテキストを消してから切り替える")))
    (agent-shell-insert :text (concat "/model " spec)
                        :submit t
                        :no-focus t
                        :shell-buffer (current-buffer)))

  (defun my/agent-shell-jcode--set-session-model-a (orig &rest args)
    "jcode バッファでは ORIG の代わりに `my/agent-shell-jcode-set-model' を使う。"
    (if (my/agent-shell-jcode-buffer-p)
        (call-interactively #'my/agent-shell-jcode-set-model)
      (apply orig args)))
  (advice-add 'agent-shell-set-session-model
              :around #'my/agent-shell-jcode--set-session-model-a)

  ;; evil に奪われるので evil-define-key で設定
  ;; RET で改行、C-c C-c で送信、C-x c で取消
  (evil-define-key 'insert agent-shell-mode-map
    (kbd "RET") #'newline
    (kbd "C-c C-c") #'shell-maker-submit
    (kbd "C-x c") #'agent-shell-interrupt)

  (evil-define-key 'normal agent-shell-mode-map
    (kbd "C-h") #'agent-shell-help-menu
    (kbd "C-c C-c") #'shell-maker-submit
    (kbd "C-x c") #'agent-shell-interrupt))

;; Claude code
(leaf claude-code
  :hook
  ((claude-code--start . sm-setup-claude-faces)))

(leaf claude-shell)

;; lispm-agent: Emacs の中で動く AI エージェント (LispM)。
;; 会話は org ドキュメント、ツールは Elisp、承認は TODO 状態。
;; パッケージは emacs.nix の lispm-agent / lispm-ui / lispm-kernel / lispm-auth。
;; M-x lispm で現在のプロジェクトにエージェントを始める。
;;
;; モデルは OmniRoute (127.0.0.1:20128) 経由の claude-opus-5-6 / effort high。
;; 上流の既定は anthropic 直 API + claude-opus-5-5 で、このマシンにはその
;; API キーが無いので backend を差し替えないと "No model backend" で落ちる。
;; Fireworks と Ollama Cloud は直の OpenAI 互換 API を backend として足す。
;; `/model' の provider 選択から切り替えられる。
;; 詳細と実測は emacs.d/site-lisp/my-lispm-omniroute.el。
(leaf lispm-agent
  :commands (lispm lispm-resume lispm-switch lispm-ask-region)
  :custom
  ;; 既定は user-emacs-directory (/tmp/emacsd-{name}) 以下で、消える恐れがある。
  ;; セッション・記憶・タスクを永続的な場所に置く。全デーモンで共有する。
  ((lispm-directory . "~/.local/share/lispm/"))
  :config
  (require 'my-lispm-omniroute)
  (my/lispm-setup-backends)
  ;; Elisp の実行 (eval_elisp / run_elisp など exec クラス) は承認なしで通す。
  ;; write / shell / mcp / web は既定の ask のまま。
  (lispm-set-default-permission 'exec 'auto)
  (lispm-mode-line-mode 1))

(leaf dirvish)

(leaf sparql-mode)

;; herdr: herdr ターミナルワークスペースマネージャを Emacs から操作する
(leaf herdr
  :bind (("C-x M" . herdr)
         ("C-c H" . herdr-agents))
  :custom
  (herdr-terminal-backend 'session)
  :config
  (herdr-agents-mode-line-mode 1)
  ;; 上流 herdr-agents-visit は既存 buffer の表示のみで生成をしない
  ;; (buffer 消失後に呼ぶと沈黙する) ため、生成pathを追加したローカル修正
  (require 'my-herdr-agents-visit))

;; herdr-transcripts のセッションを completing-read で選び、herdr 側の
;; フォーカスを切り替える (実行中ならそのペイン、それ以外は新しいタブで再開)
(leaf my-herdr-transcripts
  :commands my/herdr-transcripts
  :bind (("C-c T" . my/herdr-transcripts)))

(leaf claudemacs
  :bind ((:evil-normal-state-map
          ("SPC c" . claudemacs-transient-menu))))

;; exec-path-from-shell: 外部シェル起動 (~0.3s) を伴うため、
;; 起動時ではなく最初のフレーム作成時（server-after-make-frame-hook）まで遅延。
;; exec-path-from-shell-initialize は一度だけ実行すればよい。
(leaf exec-path-from-shell
  :init
  (defun my/exec-path-from-shell-init-once ()
    "Initialize exec-path-from-shell on first frame, then remove self from hook."
    (require 'exec-path-from-shell)
    (exec-path-from-shell-initialize)
    (remove-hook 'server-after-make-frame-hook #'my/exec-path-from-shell-init-once))
  (add-hook 'server-after-make-frame-hook #'my/exec-path-from-shell-init-once))

(leaf emmet-mode
  :config
  (evil-define-key 'insert emmet-mode-keymap (kbd "C-l") 'emmet-expand-line)
  :hook
  (html-ts-mode . emmet-mode))

(leaf apheleia
  :require t
  :init
  (apheleia-global-mode +1)
  :config
  ;; treefmt は Apheleia に組み込み済み (treefmt --stdin <file>)。
  ;; treefmt-nix の wrapper (home.packages 経由) が PATH に乗っている前提。
  (setf (alist-get 'nix-ts-mode apheleia-mode-alist) '(treefmt)))

(leaf gerbil-mode
  :hook ((inferior-scheme-mode-hook . gambit-inferior-mode)))

(leaf tramps3)

(leaf consult-gh
  :custom ((consult-gh-prioritize-local-folder . t)))

(leaf consult-ghq)

(leaf minions
  :custom ((minions-mode-line-lighter . "[+]"))
  :config (minions-mode 1))

;; Dashboard: ランダム画像表示のためのヘルパー関数
(defvar my/dashboard-image-dir (expand-file-name "~/Pictures/shinycolors-jacket")
  "Directory containing dashboard banner images.")

(defvar my/dashboard-image-cache nil
  "Cached list of full paths to image files in `my/dashboard-image-dir'.")

(defun my/dashboard-image-list ()
  "Return cached list of image file paths under `my/dashboard-image-dir'.
Rebuilds cache when nil or invalid (e.g. stale non-list value)."
  (unless (and my/dashboard-image-cache (listp my/dashboard-image-cache))
    (setq my/dashboard-image-cache
          (when (file-directory-p my/dashboard-image-dir)
            (directory-files my/dashboard-image-dir t
                             "\\.\\(jpg\\|jpeg\\|png\\|webp\\)\\'"))))
  (when (listp my/dashboard-image-cache)
    my/dashboard-image-cache))

(defun my/dashboard-random-image ()
  "Return a random image path from `my/dashboard-image-dir'.
Returns nil when directory is empty or missing."
  (when-let* ((files (my/dashboard-image-list))
	      (_ (not (null files))))
    (nth (random (length files)) files)))

(defun my/dashboard-on-banner-p ()
  "Return non-nil if point is on or near the dashboard banner image.
Scans up to 10 characters around point to find an image display property."
  (cl-loop for offset from -10 to 10
           for pos = (+ (point) offset)
           when (and (> pos (point-min)) (< pos (point-max)))
           thereis (when-let ((display (get-char-property pos 'display)))
                     (imagep display))))

(defun my/dashboard-randomize-banner ()
  "Set a new random banner image and swap it into the dashboard buffer.
`dashboard-refresh-buffer' は dashboard 全体を作り直すため、agenda
セクションの再構築 (project org ファイルの再 visit + `org-map-entries')
まで走って数秒待たされる。バナーの display プロパティとタイトル行だけを
差し替えれば、画像切替は数十 ms で済む。"
  (interactive)
  (when-let ((img (my/dashboard-random-image)))
    (setq dashboard-startup-banner img)
    (my/dashboard-update-banner-title)
    (if-let ((buf (get-buffer dashboard-buffer-name)))
        (with-current-buffer buf
          (let ((inhibit-read-only t)
                (region (my/dashboard-banner-region)))
            (if region
                (progn
                  (put-text-property (car region) (cdr region)
                                     'display (my/dashboard-banner-image img))
                  (my/dashboard-update-title-line))
              ;; 画像バナーがまだ無い (ascii バナー等) ときだけ全体を作り直す
              (dashboard-refresh-buffer))))
      ;; *dashboard* が無いときは変数を更新するだけ (次回描画で反映される)
      nil)))

(defun my/dashboard-banner-region ()
  "Return the (BEG . END) of the banner image in the current buffer.
The banner is the first region whose `display' property is an image
object.  Return nil when the dashboard has no image banner."
  (save-excursion
    (goto-char (point-min))
    (let (beg)
      (while (and (not beg) (< (point) (point-max)))
        (if (imagep (get-text-property (point) 'display))
            (setq beg (point))
          (goto-char (next-single-property-change
                      (point) 'display nil (point-max)))))
      (when beg
        (cons beg (next-single-property-change beg 'display nil (point-max)))))))

(defun my/dashboard-banner-image (path)
  "Create the banner image object for PATH like `dashboard-insert-banner' does."
  (if (and (fboundp 'image-transforms-p)
           (memq 'scale (ignore-errors (image-transforms-p))))
      (apply #'create-image path nil nil dashboard-image-extra-props)
    (create-image path nil nil)))

(defun my/dashboard-update-title-line ()
  "Replace the banner title line with `dashboard-banner-logo-title'.
The title is re-centered with `dashboard-center-text' so album names of
different lengths stay centered."
  (save-excursion
    (goto-char (point-min))
    (let (beg)
      (while (and (not beg) (< (point) (point-max)))
        (if (eq (get-text-property (point) 'face) 'dashboard-banner-logo-title)
            (setq beg (point))
          (goto-char (next-single-property-change
                      (point) 'face nil (point-max)))))
      (when beg
        (let ((line-beg (line-beginning-position))
              (line-end (line-end-position)))
          (delete-region line-beg line-end)
          (goto-char line-beg)
          (insert (propertize dashboard-banner-logo-title
                              'face 'dashboard-banner-logo-title))
          (dashboard-center-text line-beg (point)))))))

(defun my/dashboard-album-name ()
  "Extract album name from `dashboard-startup-banner' filename.
Format: ALBUM__TRACK.jpg → \"ALBUM\" (underscores replaced with spaces).
When ALBUM is \"OTHER\" or \"アニメ\", extract the song name instead."
  (when-let* ((banner dashboard-startup-banner)
	      (fname (file-name-base banner))
	      (sep-pos (string-match "__" fname))
	      (prefix (substring fname 0 sep-pos))
	      (track  (substring fname (+ sep-pos 2)))
	      (name   (cond
		       ((string= prefix "アニメ")
                        ;; 最後の[...]内の曲名を抽出
                        (if (string-match "\\[\\([^]]*\\)\\][^]]*$" track)
                            (match-string 1 track)
                          track))
		       ((string= prefix "OTHER") track)
		       (t prefix))))
    (replace-regexp-in-string "_" " " name)))

(setq my/dashboard-welcome-messages
      '("Hello, World!"
        "Welcome back!"
        "Happy Hacking!"))

(defun my/dashboard-reload-welcome ()
  "Reload `dashboard-footer-messages' from `my/dashboard-welcome-messages' and refresh."
  (interactive)
  (setq dashboard-footer-messages my/dashboard-welcome-messages)
  (when-let ((buf (get-buffer dashboard-buffer-name)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (dashboard-refresh-buffer))))
  (message "Welcome messages reloaded"))

(defun my/dashboard-update-banner-title ()
  "Set `dashboard-banner-logo-title' based on the current banner image."
  (setq dashboard-banner-logo-title (or (my/dashboard-album-name) "SHINY COLORS")))

(defun my/om-dash-generated-heading-p ()
  "Return non-nil when point sits inside an om-dash dynamic block.
om-dash writes headings like `** TODO issues (owner/repo)' into its
blocks.  They carry a TODO keyword but are generated summaries, not
tasks that were written by hand."
  (save-excursion
    (let ((case-fold-search t))
      (and (re-search-backward "^[ \t]*#\\+\\(?:BEGIN\\|END\\):" nil t)
           (looking-at-p "^[ \t]*#\\+BEGIN:[ \t]+om-dash-")))))

(defun my/dashboard-filter-agenda-entry ()
  "Filter for `dashboard-filter-agenda-entry'.
Returns nil to include the entry at point and a position to skip it.
Keeps open TODO entries but drops the ones om-dash generates."
  (or (dashboard-filter-agenda-by-todo)
      (and (my/om-dash-generated-heading-p) (point))))

(defun my/dashboard-agenda-project-files (fn &rest args)
  "Call FN with `org-agenda-files' bound to the project note org files.
`dashboard-get-agenda' collects entries with `org-map-entries' scoped to
`agenda', so the binding limits the dashboard agenda to the org files
under `my/project-notes-dir' without touching the global agenda."
  (let ((org-agenda-files (or (my/project-org-files) org-agenda-files)))
    (apply fn args)))

(defun my/project-index-visit (entry)
  "Switch to the project of ENTRY, like \\[projectile-persp-switch-project].
An entry without a local checkout opens its first note file instead."
  (if-let* ((root (plist-get entry :root)))
      (projectile-persp-switch-project (file-name-as-directory root))
    (find-file (car (plist-get entry :notes)))))

(defun my/dashboard-insert-project-index (list-size)
  "Insert the LIST-SIZE most recently touched projects into the dashboard."
  (let ((entries (seq-take (my/project-index-entries) list-size)))
    (dashboard-insert-section
     "Recent Projects:"
     entries
     list-size
     'project-index
     (dashboard-get-shortcut 'project-index)
     (lambda (&rest _) (my/project-index-visit el))
     (format "%s  %s"
             (format-time-string "%Y-%m-%d %H:%M" (plist-get el :time))
             (plist-get el :slug)))))

;; dashboard のセクション (Recent Projects / Agenda / Recent Files / Bookmarks) の
;; 折り畳み。dashboard には無い機能なので overlay で本文を隠す。
;; dashboard は表示のたびに作り直されるため、畳んだセクション名を覚えておき
;; `dashboard-mode-hook' (描画の最後に走る) で畳み直す。
(defvar my/dashboard-folded-sections nil
  "Names of the dashboard sections that are currently folded.")

(defun my/dashboard-section-at-line ()
  "Return the section name if the current line is a section heading.
The name stops before the colon because the shortcut hint after it is
only there while the section has items."
  (save-excursion
    (beginning-of-line)
    (when (and (eq (get-text-property (point) 'face) 'dashboard-heading)
               (looking-at "[^:\n]+"))
      (match-string-no-properties 0))))

(defun my/dashboard-section-names ()
  "Return the names of all sections in the current dashboard buffer."
  (let (names)
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (when-let* ((name (my/dashboard-section-at-line)))
          (push name names))
        (forward-line 1)))
    (nreverse names)))

(defun my/dashboard-goto-section-heading ()
  "Move to the heading of the section around point and return its name.
Return nil without moving when point is not in a section.  A section
ends at the first blank line."
  (let ((origin (point)) name)
    (beginning-of-line)
    (while (and (not (setq name (my/dashboard-section-at-line)))
                (not (looking-at-p "[ \t]*$"))
                (zerop (forward-line -1))))
    (unless name (goto-char origin))
    name))

(defun my/dashboard-apply-folds ()
  "Hide the body of every section in `my/dashboard-folded-sections'."
  (add-to-invisibility-spec '(my/dashboard-fold . t))
  (remove-overlays (point-min) (point-max) 'invisible 'my/dashboard-fold)
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (when (member (my/dashboard-section-at-line) my/dashboard-folded-sections)
        (let ((start (line-end-position)))
          (while (and (zerop (forward-line 1))
                      (not (looking-at-p "[ \t]*$"))))
          (let ((ov (make-overlay start (max start (1- (point))))))
            (overlay-put ov 'evaporate t)
            (overlay-put ov 'invisible 'my/dashboard-fold))
          (forward-line -1)))
      (forward-line 1))))

(defun my/dashboard-set-folds (names)
  "Fold exactly the sections in NAMES."
  (setq my/dashboard-folded-sections names)
  (my/dashboard-apply-folds)
  ;; Do not leave point inside a section that just disappeared.
  (when (invisible-p (point))
    (my/dashboard-goto-section-heading)))

(defun my/dashboard-fold-section ()
  "Fold the dashboard section around point."
  (interactive)
  (when-let* ((name (save-excursion (my/dashboard-goto-section-heading))))
    (my/dashboard-set-folds
     (cons name (remove name my/dashboard-folded-sections)))))

(defun my/dashboard-unfold-section ()
  "Unfold the dashboard section around point."
  (interactive)
  (when-let* ((name (save-excursion (my/dashboard-goto-section-heading))))
    (my/dashboard-set-folds (remove name my/dashboard-folded-sections))))

(defun my/dashboard-toggle-section ()
  "Fold or unfold the dashboard section around point."
  (interactive)
  (if (member (save-excursion (my/dashboard-goto-section-heading))
              my/dashboard-folded-sections)
      (my/dashboard-unfold-section)
    (my/dashboard-fold-section)))

(defun my/dashboard-fold-all ()
  "Fold every dashboard section."
  (interactive)
  (my/dashboard-set-folds (my/dashboard-section-names)))

(defun my/dashboard-unfold-all ()
  "Unfold every dashboard section."
  (interactive)
  (my/dashboard-set-folds nil))

(defun my/dashboard-next-item (&optional arg)
  "Move ARG items forward, skipping the ones in folded sections."
  (interactive "p")
  (let ((origin (point)) seen)
    (widget-forward (or arg 1))
    (while (and (invisible-p (point)) (not (memq (point) seen)))
      (push (point) seen)
      (widget-forward (if (< (or arg 1) 0) -1 1)))
    (when (invisible-p (point)) (goto-char origin))))

(defun my/dashboard-previous-item (&optional arg)
  "Move ARG items backward, skipping the ones in folded sections."
  (interactive "p")
  (my/dashboard-next-item (- (or arg 1))))

(defun my/dashboard-tab ()
  "Toggle the section on a heading line, otherwise go to the next item."
  (interactive)
  (if (my/dashboard-section-at-line)
      (my/dashboard-toggle-section)
    (my/dashboard-next-item 1)))

(defun my/dashboard-setup-folding ()
  "Install the section folding keys and hooks for the dashboard."
  (add-hook 'dashboard-mode-hook #'my/dashboard-apply-folds)
  (define-key dashboard-mode-map [tab] #'my/dashboard-tab)
  (define-key dashboard-mode-map (kbd "TAB") #'my/dashboard-tab)
  (define-key dashboard-mode-map [backtab] #'my/dashboard-previous-item)
  (with-eval-after-load 'evil
    ;; normal ステートの TAB (C-i) は evil-jump-forward なので上書きが要る
    (evil-define-key 'normal dashboard-mode-map
      [tab] #'my/dashboard-tab
      (kbd "TAB") #'my/dashboard-tab)
    ;; za / zo / zc / zr (全部開く) / zm (全部畳む)
    (add-to-list 'evil-fold-list
                 '((dashboard-mode)
                   :toggle my/dashboard-toggle-section
                   :open my/dashboard-unfold-section
                   :open-rec my/dashboard-unfold-section
                   :close my/dashboard-fold-section
                   :open-all my/dashboard-unfold-all
                   :close-all my/dashboard-fold-all))))

;; dashboard: server-after-make-frame-hook から dashboard-refresh-buffer を
;; 呼ぶため、事前にロードが必要
(leaf dashboard
  :require t
  :config
  (setq dashboard-startup-banner (or (my/dashboard-random-image)
                                     (expand-file-name "~/Pictures/shinycolors-jacket/BRILLI@NT_WING__BRILLI@NT_WING_04_夢咲きAfter_school.jpg")))
  (my/dashboard-update-banner-title)
  ;; ウェルカムメッセージ（フッター）
  (setq dashboard-footer-messages my/dashboard-welcome-messages)
  ;; Projects セクション: 直近で触れた順のプロジェクト (C-c n l の一覧と同じデータ)
  (add-to-list 'dashboard-item-generators
               '(project-index . my/dashboard-insert-project-index))
  (add-to-list 'dashboard-item-shortcuts '(project-index . "p"))
  ;; Agenda セクション: org/project 以下の org ファイルの TODO を表示する
  (setq dashboard-items '((project-index . 10)
                          (agenda . 10)
                          (recents . 5)
                          (bookmarks . 5)))
  ;; 日付の付いていない TODO も拾うため時刻フィルタではなく TODO フィルタを使う
  (setq dashboard-filter-agenda-entry #'my/dashboard-filter-agenda-entry)
  (setq dashboard-agenda-sort-strategy '(todo-state-up priority-down))
  (setq dashboard-agenda-prefix-format " %i %-18:c %s ")
  ;; agenda が開いた project org バッファを解放すると、次の dashboard 再構築で
  ;; 全ファイルを visit し直すことになり数秒かかる。`my/dashboard-warm-agenda-cache'
  ;; がバッファを温存する前提なので、ここでは解放しない (warm なら数十 ms)。
  (setq dashboard-agenda-release-buffers nil)
  (advice-add 'dashboard-get-agenda :around #'my/dashboard-agenda-project-files)
  ;; 全ジャケットを幅300pxに統一（高さはアスペクト比で自動計算）
  (setq dashboard-image-banner-max-width 0)
  (setq dashboard-image-banner-max-height 0)
  (setq dashboard-image-extra-props '(:width 300))
  ;; webp がアニメーション扱いでサイズ指定を無視されるのを防ぐ
  (advice-add 'dashboard--image-animated-p :override
	      (lambda (path) (eq 'gif (image-type path))))
  ;; RET: バナー画像上 → ランダム切替 / 見出し → 折り畳み / agenda項目 → ファイルを開く / それ以外 → evil標準動作
  (my/dashboard-setup-folding)
  (with-eval-after-load 'evil
    (evil-define-key 'normal dashboard-mode-map (kbd "RET")
      (lambda ()
        (interactive)
        (cond
         ((my/dashboard-on-banner-p)
          (my/dashboard-randomize-banner))
         ((my/dashboard-section-at-line)
          (my/dashboard-toggle-section))
         ((get-text-property (point) 'dashboard-agenda-file)
          (let ((file (get-text-property (point) 'dashboard-agenda-file))
                (loc (get-text-property (point) 'dashboard-agenda-loc)))
            (when (and file (numberp loc))
	      (let ((buffer (find-file-other-window file)))
                (with-current-buffer buffer
                  (goto-char loc)
                  (recenter-top-bottom))))))
         (t
          (call-interactively #'evil-ret)))))))

(leaf minimal-dashboard
  :config
  (setq minimal-dashboard-buffer-name "Dashboard")
  (setq minimal-dashboard-image-path "~/Pictures/image/hokura.jpg")
  (setq minimal-dashboard-text "Welcome to Emacs!")
  (setq minimal-dashboard-image-scale 0.3)
  (setq minimal-dashboard-enable-resize-handling t)
  (setq minimal-dashboard-modeline-shown nil)
  (setq minimal-dashboard--cached-text nil))

;; フレーム新規作成時にdashboardを表示（scratchpadフレームは除外）
;; emacsclient -c -F '((name . "emacs-scratch"))' で起動したフレームは
;; scratchバッファのままにする
;;
;; NOTE: agenda セクションの生成 (dashboard-get-agenda → org-map-entries) は
;; project 以下の org ファイルを全て visit するため初回は数秒〜15秒かかり、
;; フレーム表示後にEmacsがフリーズする原因になっていた。
;; そのため agenda を外した dashboard を即座に描画してフレームを操作可能にし、
;; agenda はアイドルタイマーで後追いして再構築する。
(defvar my/dashboard-agenda-idle-timer nil
  "Timer that rebuilds *dashboard* with the agenda section once idle.")

(defvar my/dashboard-agenda-warmed nil
  "Non-nil once `my/dashboard-warm-agenda-cache' has scanned the org files.
Until then the agenda rebuild defers itself to avoid blocking a frame.")

(defun my/dashboard-rebuild-with-agenda ()
  "Rebuild the *dashboard* buffer including the agenda section.
Uses `dashboard-insert-startupify-lists' instead of
`dashboard-refresh-buffer' so the current window is not switched.
Also raises the GC threshold and keeps the visited org file buffers
alive (`dashboard-agenda-release-buffers' nil) so the rebuild takes
tens of milliseconds instead of seconds once the files are warm."
  (cond
   ;; warm-up が未完了の間はブロックを避けるため再構築を延期する
   ;; (ユーザーが warm-up 前にフレームを開いた場合の競合対策)
   ((not my/dashboard-agenda-warmed)
    (setq my/dashboard-agenda-idle-timer
          (run-with-idle-timer 3 nil #'my/dashboard-rebuild-with-agenda)))
   ((buffer-live-p (get-buffer "*dashboard*"))
    (with-current-buffer (get-buffer "*dashboard*")
      ;; GC 閾値は常に 128MB (my/gc-high-threshold)。将来アイドル時閾値
      ;; 管理を復活させた場合でも解析中の高頻度 GC を防ぐため、
      ;; ローカルでも明示的に引き上げておく。
      ;; org バッファを温存すれば (release-buffers nil) 2回目以降の
      ;; 解析は数十 ms で済む。
      (let ((gc-cons-threshold (or (bound-and-true-p my/gc-high-threshold)
                                   (* 128 1024 1024)))
            (dashboard-agenda-release-buffers nil))
        (dashboard-insert-startupify-lists t))))))

(defun my/after-make-frame-show-dashboard (&optional frame)
  "Show dashboard in new FRAME, unless it's the scratchpad frame.
Picks a random banner image each time. The agenda section is rebuilt
on an idle timer because `org-map-entries' over the project org files
would freeze the freshly displayed frame for several seconds."
  (let ((f (or frame (selected-frame))))
    (unless (string= (frame-parameter f 'name) "emacs-scratch")
      (with-selected-frame f
        ;; 古い dashboard バッファを破棄して完全に再生成
        (when-let ((buf (get-buffer "*dashboard*")))
          (kill-buffer buf))
        ;; 起動ごとにランダムな画像を選択 & アルバム名を表示
        (when-let ((img (my/dashboard-random-image)))
          (setq dashboard-startup-banner img))
        (my/dashboard-update-banner-title)
        ;; agenda を外して即座に描画（フレームをブロックしない）
        ;; warm-up 前は全リポジトリの stat が遅いので Projects も後回しにする
        (let ((dashboard-items
               (seq-remove (lambda (item)
                             (or (eq (car item) 'agenda)
                                 (and (eq (car item) 'project-index)
                                      (not my/dashboard-agenda-warmed))))
                           dashboard-items)))
          (dashboard-refresh-buffer))
        ;; アイドル時に agenda 込みで再構築
        (when (timerp my/dashboard-agenda-idle-timer)
          (cancel-timer my/dashboard-agenda-idle-timer))
        (setq my/dashboard-agenda-idle-timer
              (run-with-idle-timer 2 nil #'my/dashboard-rebuild-with-agenda))))))

;; GUIフレーム生成時に dashboard を表示（TTY の場合は scratch バッファ）
(add-hook 'server-after-make-frame-hook #'my/after-make-frame-show-dashboard)

(defun my/dashboard-warm-agenda-cache ()
  "Pre-compute the dashboard agenda once so no frame ever waits for it.
Runs on an idle timer shortly after daemon start, before the user
opens the first frame. Keeps the visited org file buffers alive
(`dashboard-agenda-release-buffers' nil) so every later rebuild
reuses them — subsequent `dashboard-get-agenda' calls take tens of
milliseconds instead of seconds."
  (require 'org-agenda nil t)
  (let ((gc-cons-threshold (or (bound-and-true-p my/gc-high-threshold)
                               (* 128 1024 1024)))
        (dashboard-agenda-release-buffers nil))
    (dashboard-get-agenda))
  ;; Projects セクションが stat するファイルをカーネルのキャッシュに載せておく
  (my/project-index-entries)
  (setq my/dashboard-agenda-warmed t))

;; デーモン起動直後（ユーザーが最初のフレームを開く前）に agenda 解析を
;; 一度だけ実行して org ファイルのバッファを温める。
(run-with-idle-timer 5 nil #'my/dashboard-warm-agenda-cache)

;; ================ my extentions ================

;; ================================================
;; Blog tag completion
;; org の #+FILETAGS: を Corfu で補完する。
;; 参照: ~/.ghq/github.com/Comamoca/blog/src/blog/*.org
;; ================================================

(defvar my/blog-tags-dir
  (expand-file-name "~/.ghq/github.com/Comamoca/blog/src/blog/")
  "Directory containing blog org files.")

(defvar my/blog-tag-cache nil
  "Cached list of blog tags in frequency order.")

(defun my/blog-tags-from-string (str)
  "Extract tags from #+FILETAGS: keyword lines in STR.
Return a list of tag strings, or nil."
  (let (tags)
    (dolist (line (split-string str "\n"))
      (when (string-match "\\`#\\+FILETAGS:[ \t]*\\(.*\\)\\'" line)
        (setq tags
              (append tags
                      (cl-remove-if #'string-empty-p
                                    (split-string (match-string 1 line) ":"))))))
    tags))

(defun my/blog-tags-from-file (file)
  "Return the list of #+FILETAGS: tags in FILE."
  (when-let ((str (with-temp-buffer
                    (insert-file-contents file)
                    (buffer-string))))
    (my/blog-tags-from-string str)))

(defvar my/blog-file-tags-cache (make-hash-table :test #'equal)
  "Per-file tag cache mapping blog post paths to their tag lists.")

(defun my/blog-rebuild-tag-cache ()
  "Rebuild `my/blog-tag-cache' from `my/blog-file-tags-cache'.
Pure aggregation over cached data: no file I/O, so it is cheap."
  (let ((counts (make-hash-table :test #'equal)))
    (maphash (lambda (_file tags)
               (dolist (tag tags)
                 (puthash tag (1+ (gethash tag counts 0)) counts)))
             my/blog-file-tags-cache)
    (setq my/blog-tag-cache
          (mapcar #'cdr
                  (sort (cl-loop for k being the hash-keys of counts
                                 using (hash-values v)
                                 collect (cons v k))
                        (lambda (a b) (> (car a) (car b))))))))

(defun my/blog-refresh-tags ()
  "Scan all blog posts and rebuild `my/blog-tag-cache' by frequency."
  (interactive)
  (clrhash my/blog-file-tags-cache)
  (dolist (file (directory-files-recursively my/blog-tags-dir "\\.org\\'"))
    (puthash file (my/blog-tags-from-file file) my/blog-file-tags-cache))
  (my/blog-rebuild-tag-cache))

(defun my/blog-update-tags-for-file (file)
  "Incrementally update the tag cache for the single blog post FILE."
  (puthash file (my/blog-tags-from-file file) my/blog-file-tags-cache)
  (my/blog-rebuild-tag-cache))

(defun my/blog-buffer-p ()
  "Return non-nil when the current buffer is a blog post."
  (let ((file (buffer-file-name)))
    (and file
         (string-prefix-p (expand-file-name my/blog-tags-dir)
                          (expand-file-name file)))))

(defvar-local my/blog-frontmatter-end-line-cache nil
  "Cached frontmatter end line, invalidated on buffer modification.")

(defun my/blog-frontmatter-end-line ()
  "Return the last line of the leading #+ keyword block, or nil.
Only the first 64 lines are inspected since keywords are always at the
top; the result is cached and invalidated on buffer change."
  (or my/blog-frontmatter-end-line-cache
      (setq my/blog-frontmatter-end-line-cache
            (save-excursion
              (goto-char (point-min))
              (let ((last nil))
                (while (and (not (eobp))
                            (< (line-number-at-pos) 64)
                            (looking-at-p "\\(#\\+\\|\\s-*$\\)"))
                  (when (looking-at-p "#\\+")
                    (setq last (line-number-at-pos)))
                  (forward-line 1))
                last)))))

(defun my/blog-invalidate-frontmatter-cache (_beg _end _len)
  "Invalidate the cached frontmatter end line in blog buffers."
  (when (my/blog-buffer-p)
    (setq my/blog-frontmatter-end-line-cache nil)))

(add-hook 'after-change-functions #'my/blog-invalidate-frontmatter-cache)

(defun my/blog-in-frontmatter-p ()
  "Return non-nil when point is inside the leading keyword block."
  (when-let ((end (my/blog-frontmatter-end-line)))
    (<= (line-number-at-pos) end)))

(defun my/blog-filetags-line-p ()
  "Return non-nil when the current line is a #+FILETAGS: keyword line."
  (save-excursion
    (beginning-of-line)
    (looking-at-p "#\\+FILETAGS:")))

(defun my/blog-tag-bounds ()
  "Return (start . end) of the tag at point on a #+FILETAGS: line."
  (when (and (my/blog-buffer-p) (my/blog-filetags-line-p))
    (save-excursion
      (let ((end (point)))
        (skip-chars-backward "^:\n")
        (cons (point) end)))))

(defun my/blog-tag-capf ()
  "Complete blog tags from `my/blog-tag-cache' inside the frontmatter."
  (when-let* ((cache my/blog-tag-cache)
              (bounds (my/blog-tag-bounds)))
    (list (car bounds) (cdr bounds) cache :exclusive 'no)))

(defun my/blog-maybe-refresh-tags ()
  "Update the tag cache after saving a blog post.
Only re-parses the saved file (a few milliseconds).  The previous
implementation re-scanned every post via an idle timer, which blocked
Emacs for seconds right after each save."
  (when (my/blog-buffer-p)
    (my/blog-update-tags-for-file (buffer-file-name))))

(add-hook 'after-save-hook #'my/blog-maybe-refresh-tags)

(defun my/blog-ensure-tag-cache ()
  "Build `my/blog-tag-cache' on first blog edit if it is still empty."
  (when (and (my/blog-buffer-p) (null my/blog-tag-cache))
    (run-with-idle-timer 0.5 nil #'my/blog-refresh-tags)))

(add-hook 'find-file-hook #'my/blog-ensure-tag-cache)

;; 起動時に一度だけ遅延構築する (キャッシュが空のままの main デーモン対策)
(run-with-idle-timer 2 nil #'my/blog-refresh-tags)

;; ================================================
;; Blog title search (org-ql)
;; org-ql は見出し単位でしか検索しない。記事のタイトルは `#+TITLE:'
;; というファイル先頭のキーワードで、見出しを持たない記事もあるので、
;; 1 記事 = 1 見出しに写した索引バッファを作って `(heading ...)' で
;; 検索する。見出しには BLOG_FILE プロパティで元ファイルを持たせる。
;; ================================================

(defun my/blog-title-from-file (file)
  "Return the `#+TITLE:' value of blog post FILE, or nil.
Only the leading keyword block is inspected, so a `#+TITLE:' inside
a source block is never picked up."
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (let (title)
      (while (and (not title) (looking-at "#\\+"))
        (when (looking-at "#\\+TITLE:[ \t]*\\(.*\\)$")
          (setq title (string-trim (match-string-no-properties 1))))
        (forward-line 1))
      title)))

(defun my/blog--title-index-buffer ()
  "Return a temporary org buffer with one heading per blog post.
The heading text is the post's `#+TITLE:' and the BLOG_FILE property
holds the source file.  Posts without a title are skipped.

バッファ名の先頭を空白にすると `org-ql-select' に hidden buffer として
無視されるので注意 (実測で一度ハマった)。"
  (let ((buffer (generate-new-buffer "*blog-title-index*")))
    (with-current-buffer buffer
      (insert "#+TITLE: blog titles\n\n")
      (dolist (file (directory-files-recursively my/blog-tags-dir "\\.org\\'"))
        (unless (string-prefix-p "flycheck_" (file-name-nondirectory file))
          (let ((title (my/blog-title-from-file file)))
            (when (and title (not (string-empty-p title)))
              (insert (format "* %s\n:PROPERTIES:\n:BLOG_FILE: %s\n:END:\n\n"
                              title file))))))
      ;; org-mode-hook (flycheck や org-roam など) は走らせない。
      (delay-mode-hooks (org-mode)))
    buffer))

(defun my/blog--search-titles-in (buffer query)
  "Search blog post titles in index BUFFER for QUERY with org-ql.
Return a list of (TITLE . FILE) in buffer order."
  (with-current-buffer buffer
    (org-ql-select buffer `(heading ,@(split-string query "\\s-+" t))
      :action (lambda ()
                (cons (substring-no-properties
                       (org-get-heading 'no-tags 'no-todo))
                      (org-entry-get nil "BLOG_FILE"))))))

(defun my/blog-search-titles (query)
  "Search blog post titles matching QUERY with org-ql.
QUERY is split on whitespace and every word must appear in the title.
Matching is case-insensitive.  An empty QUERY matches every post.
Return a list of (TITLE . FILE) in file name order."
  (let ((buffer (my/blog--title-index-buffer)))
    (unwind-protect
        (my/blog--search-titles-in buffer query)
      (kill-buffer buffer))))

(defvar my/blog-find-title-history nil
  "Minibuffer history for `my/blog-find-title'.")

(defun my/blog-find-title ()
  "Search blog post titles with org-ql and visit the selected post.
候補は consult のミニバッファで絞り込む。入力のたびに org-ql が
索引バッファを引き直すので、スペース区切りの語は AND で絞られる。"
  (interactive)
  (require 'consult)
  (let ((buffer (my/blog--title-index-buffer))
        (files (make-hash-table :test #'equal)))
    (unwind-protect
        (let* ((collection
                (consult--dynamic-collection
                    (lambda (input)
                      (clrhash files)
                      (mapcar (lambda (m)
				(let ((candidate (format "%s (%s)"
							 (car m)
							 (file-name-base (cdr m)))))
				  (puthash candidate (cdr m) files)
				  candidate))
                              (my/blog--search-titles-in buffer input)))
                  :min-input 0
                  :throttle 0.05
                  :debounce 0.05
                  :highlight t))
               (file (consult--read collection
                                    :prompt "Blog title: "
                                    :sort nil
                                    :require-match t
                                    :history 'my/blog-find-title-history
                                    ;; 既定の async-wrap は perl スタイルの
                                    ;; 入力分割 (# を差し込む) も入れる。
                                    ;; タイトル検索には不要なので、
                                    ;; indicator と refresh だけ残す。
                                    :async-wrap
                                    (lambda (async)
                                      (consult--async-pipeline
                                       async
                                       (consult--async-indicator)
                                       (consult--async-refresh)))
                                    :lookup (lambda (selected &rest _)
                                              (gethash selected files)))))
          (unless file
            (user-error "No blog title matches"))
          (find-file file)
          file)
      (kill-buffer buffer))))

;; ================================================
;; Blog dev server (`vp dev')
;; `M-x home-manager' と同じく start-process で外部コマンドを起動する。
;; 出力は *blog-dev* に出し、既定ではフレームを奪わない。
;; ================================================

(defvar my/blog-dir
  ;; `my/blog-tags-dir' は "…/blog/src/blog/" なので 2 つ上をリポジトリルートとする。
  (expand-file-name "../../" my/blog-tags-dir)
  "Blog リポジトリのルート。")

(defcustom my/blog-dev-port 5273
  "`my/blog-dev' が使うポート。
vite の既定 (5173) とは別にする。他の blog ワークツリーの dev サーバーが
5173 番台を掴んでいることがあり、そのまま起動すると黙って別ポートへ
ずれてどの URL が自分のサーバーか分からなくなるため。"
  :type 'integer
  :group 'convenience)

(defvar my/blog-dev-buffer-name "*blog-dev*"
  "`my/blog-dev' の出力バッファ名。")

(defvar my/blog-dev-process-name "blog-dev"
  "`my/blog-dev' が起動するプロセス名。")

;; キーマップは `define-derived-mode' が `blog-dev-mode-map' として作る。
;; 別に defvar すると変数だけ差し替わってモードは親のマップを
;; 使い続けるので、必ずモード定義の後に綴る。
(define-derived-mode blog-dev-mode special-mode "BlogDev"
  "Major mode for the *blog-dev* server log.

\\{blog-dev-mode-map}"
  :group 'convenience
  ;; 末尾への自動追尾は opt-in (ウィンドウを分けて表示しないと意味がない)。
  (setq-local my/blog-dev-follow nil)
  (setq-local revert-buffer-function
              (lambda (_ignore-auto _noconfirm) (my/blog-dev-restart)))
  (setq-local header-line-format
              '(:eval (my/blog-dev--header-line)))
  ;; Emacs のキー探索は「バッファのローカルマップ → minor mode → evil の
  ;; state map」の順。そのため overriding 宣言だけでは g/o/$/q が evil に食われる
  ;; (2026-12-30 実測: key-binding が evil-record-macro などを返した)。
  ;; バッファローカルな auxiliary map に写して minor の位置で勝たせる。
  ;; これが compilation-mode / magit と同じ仕組み。
  ;; overriding 宣言は全 state 一括 (nil = all) にする。normal と motion を
  ;; 別々に呼ぶと [override-state] が後のもので上書きされ、normal 側の
  ;; auxiliary map が作られず g/s/o/c/d が evil に食われたままになる。
  (when (fboundp 'evil-normalize-keymaps)
    (evil-make-overriding-map blog-dev-mode-map)
    (evil-normalize-keymaps))
  ;; `q' は special-mode の quit-window を継承するが、evil の
  ;; `q' (evil-record-macro) が上と同名なので明示的に上書きする。
  (when (fboundp 'evil-define-key*)
    (evil-define-key* 'normal blog-dev-mode-map
      (kbd "q") #'quit-window)))

;; 1 文字キーは特殊バッファの慣習 (magit / compilation) に寄せる。
;; `SPC' (スクロール) と `h' (describe-mode) は special-mode のものを残す。
(define-key blog-dev-mode-map (kbd "g") #'my/blog-dev-restart)
(define-key blog-dev-mode-map (kbd "s") #'my/blog-dev-start-or-stop)
(define-key blog-dev-mode-map (kbd "o") #'my/blog-dev-open)
(define-key blog-dev-mode-map (kbd "RET") #'my/blog-dev-open)
(define-key blog-dev-mode-map (kbd "c") #'my/blog-dev-clear)
(define-key blog-dev-mode-map (kbd "d") #'my/blog-dev-dired)
(define-key blog-dev-mode-map (kbd "$") #'my/blog-dev-goto-end)
(define-key blog-dev-mode-map (kbd "q") #'quit-window)
;; ログを遡って読むバッファなので、末尾への自動追尾は明示したときだけ。
(define-key blog-dev-mode-map (kbd "F") #'my/blog-dev-toggle-follow)
(define-key blog-dev-mode-map (kbd "?") #'describe-mode)
;; insert state と evil の無い環境用に C-c 系も用意する。
(define-key blog-dev-mode-map (kbd "C-c C-g") #'my/blog-dev-restart)
(define-key blog-dev-mode-map (kbd "C-c C-s") #'my/blog-dev-start-or-stop)
(define-key blog-dev-mode-map (kbd "C-c C-o") #'my/blog-dev-open)
(define-key blog-dev-mode-map (kbd "C-c C-c") #'my/blog-dev-start-or-stop)
(define-key blog-dev-mode-map (kbd "C-c C-k") #'my/blog-dev-clear)
(define-key blog-dev-mode-map (kbd "C-c C-f") #'my/blog-dev-toggle-follow)

(defvar-local my/blog-dev-follow nil
  "-nil 以外なら *blog-dev* の末尾へ自動追尾する。")

(defun my/blog-dev--header-line ()
  "`header-line-format' 用に状態とキーを 1 行で返す。"
  (let* ((process (get-process my/blog-dev-process-name))
         (state (cond ((and process (process-live-p process))
                       (propertize "running" 'face 'success))
                      (process
                       (propertize (format "exit %d" (process-exit-status process))
                                   'face 'error))
                      (t (propertize "stopped" 'face 'shadow)))))
    (format " %s  port %d  follow:%s   g:再起動 s:起動/停止 o:開く c:消去 d:dired q:閉じる ?:help"
            state my/blog-dev-port (if my/blog-dev-follow "on" "off"))))

(defun my/blog-dev-start-or-stop ()
  "*blog-dev* で dev サーバーが動いていれば止め、止まっていれば起動する。"
  (interactive)
  (let ((process (get-process my/blog-dev-process-name)))
    (if (and process (process-live-p process))
        (my/blog-dev-stop)
      (my/blog-dev))))

(defun my/blog-dev-clear ()
  "*blog-dev* のログを消す。サーバーは止めない。"
  (interactive)
  (with-current-buffer (get-buffer-create my/blog-dev-buffer-name)
    (let ((inhibit-read-only t)
          (process (get-process my/blog-dev-process-name)))
      (erase-buffer)
      ;; 以降の出力を point-min から書き直させる。
      (when process
        (set-marker (process-mark process) (point-min))))))

(defun my/blog-dev-dired ()
  "blog リポジトリのルートを dired で開く。"
  (interactive)
  (dired my/blog-dir))

(defun my/blog-dev-goto-end ()
  "*blog-dev* を表示しているウィンドウのカーソルを末尾へ移す。"
  (interactive)
  (dolist (window (get-buffer-window-list my/blog-dev-buffer-name nil t))
    (with-selected-window window
      (goto-char (point-max))
      (recenter -1))))

(defun my/blog-dev-toggle-follow ()
  "*blog-dev* の末尾への自動追尾を切り替える。"
  (interactive)
  (with-current-buffer (get-buffer-create my/blog-dev-buffer-name)
    (setq my/blog-dev-follow (not my/blog-dev-follow))
    (when my/blog-dev-follow
      (my/blog-dev-goto-end))
    (force-mode-line-update)
    (message "blog-dev follow: %s" (if my/blog-dev-follow "on" "off"))))

(defun my/blog-dev--vp ()
  "blog が使う vp の実行ファイルを探す。
リポジトリの node_modules/.bin/vp がワークスペースに固定された版なので
それを優先する (PATH 上のグローバルな vp は版がずれている)。
見つからないときだけ PATH から探す。"
  (or (let ((local (expand-file-name "node_modules/.bin/vp" my/blog-dir)))
        (and (file-executable-p local) local))
      (executable-find "vp")
      (user-error "vp が見つかりません。%s で pnpm install を実行してください" my/blog-dir)))

(defun my/blog-dev--filter (process output)
  "PROCESS の OUTPUT をバッファへ書き、dev サーバーの URL を拾う。"
  (when-let ((buffer (process-buffer process)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          ;; 末尾を見ていたときだけ追尾する (上にスクロールして読んでいる間は動かさない)。
          (let ((following (or my/blog-dev-follow
                               (let ((window (get-buffer-window buffer t)))
                                 (and window
                                      (>= (window-point window)
                                          (process-mark process)))))))
            (save-excursion
              (goto-char (process-mark process))
              (insert output)
              (set-marker (process-mark process) (point)))
            (when following
              (dolist (window (get-buffer-window-list buffer nil t))
                (set-window-point window (process-mark process))))))
        ;; vite は "Local:   http://localhost:5273/" の行で待ち受けを知らせる。
        ;; 一度拾ったら URL を記録して、以後の再出力では通知しない。
        (unless (process-get process 'blog-dev-url)
          (when (string-match "https?://\\(?:localhost\\|127\\.0\\.0\\.1\\)\\(?::[0-9]+\\)?[^\n\r ]*"
                              output)
            (let ((url (match-string 0 output)))
              (process-put process 'blog-dev-url url)
              (message "blog dev server: %s (M-x my/blog-dev-open で開く)" url))))))))

(defun my/blog-dev--sentinel (process event)
  "PROCESS が終了したら EVENT を *blog-dev* に残す。"
  (when-let ((buffer (process-buffer process)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          (save-excursion
            (goto-char (point-max))
            (insert (format "\n[%s] %s" (format-time-string "%H:%M:%S")
                            (string-trim event)))))
        (force-mode-line-update)))
    (unless (process-live-p process)
      (message "blog dev server が終了しました (%s) %s"
               (string-trim event) my/blog-dev-buffer-name))))

(defun my/blog-dev (&optional arg)
  "blog リポジトリで `vp dev' を起動して開発サーバーを立ち上げる。
出力は *blog-dev* へ流す。既定ではウィンドウを開かず、
\\[universal-argument] を付けると起動後に *blog-dev* を表示する。
すでに起動中なら再起動せず、その旨を伝える。
C-u C-u (または `my/blog-dev-restart') で起動し直す。"
  (interactive "P")
  (let ((dir (expand-file-name my/blog-dir))
        (existing (get-process my/blog-dev-process-name)))
    (unless (file-directory-p dir)
      (user-error "blog リポジトリが見つかりません: %s" dir))
    (if (and existing (process-live-p existing) (not (equal arg '(16))))
        (progn
          (message "blog dev server は起動中です: %s"
                   (or (process-get existing 'blog-dev-url) my/blog-dev-buffer-name))
          (when arg
            (display-buffer (process-buffer existing)))
          existing)
      (when (and existing (process-live-p existing))
        (my/blog-dev-stop))
      (let* ((default-directory (file-name-as-directory dir))
             (vp (my/blog-dev--vp))
             (buffer (get-buffer-create my/blog-dev-buffer-name))
             ;; vite のカラー出力は ANSI エスケープがバッファに残るので切る。
             (process-environment (cons "NO_COLOR=1" process-environment))
             (process-connection-type nil)
             process)
        (with-current-buffer buffer
          ;; モードは 1 度だけ入れる。入れ直すとキルされたローカル変数
          ;; (follow など) が初期値に戻る。
          (unless (derived-mode-p 'blog-dev-mode)
            (blog-dev-mode))
          (let ((inhibit-read-only t))
            (goto-char (point-max))
            (insert (format "\n$ %s dev --host 127.0.0.1 --port %d --strictPort  (%s)\n"
                            vp my/blog-dev-port default-directory))
            ;; バッファを作ったばかりなら先頭の空行を落とす。
            (goto-char (point-min))
            (when (and (eolp) (not (eobp)))
              (delete-char 1))))
        ;; --strictPort: ポートが埋まっていたら黙って別ポートへ移らず失敗させる。
        (setq process (start-process my/blog-dev-process-name buffer vp "dev"
                                     "--host" "127.0.0.1"
                                     "--port" (number-to-string my/blog-dev-port)
                                     "--strictPort"))
        (set-process-filter process #'my/blog-dev--filter)
        (set-process-sentinel process #'my/blog-dev--sentinel)
        ;; Emacs 終了時に「プロセスが生きているが残すか」を聞かない。
        (set-process-query-on-exit-flag process nil)
        (with-current-buffer buffer
          (force-mode-line-update))
        (message "blog dev server を起動しました (port %d, %s)"
                 my/blog-dev-port my/blog-dev-buffer-name)
        (when arg
          (display-buffer buffer))
        process))))

(defun my/blog-dev-stop ()
  "`my/blog-dev' が起動した dev サーバーを止める。"
  (interactive)
  (if-let ((process (get-process my/blog-dev-process-name)))
      (progn
        (delete-process process)
        (message "blog dev server を停止しました"))
    (user-error "blog dev server は起動していません")))

(defun my/blog-dev-restart ()
  "`my/blog-dev' を起動し直す。"
  (interactive)
  (my/blog-dev '(16)))

(defun my/blog-dev-open ()
  "起動中の blog dev server をブラウザで開く。
URL をまだ出力していなければ `my/blog-dev-port' から組み立てる。"
  (interactive)
  (let* ((process (get-process my/blog-dev-process-name))
         (url (or (and process (process-get process 'blog-dev-url))
                  (and process (process-live-p process)
                       (format "http://127.0.0.1:%d/" my/blog-dev-port)))))
    (unless url
      (user-error "blog dev server は起動していません (M-x my/blog-dev)"))
    (browse-url url)))

(defun my/set-pwd-to-project-root ()
  "Set `default-directory` to the root of the current project."
  (when-let ((project (project-current)))
    (setq default-directory (project-root project))))

(add-hook 'find-file-hook #'my/set-pwd-to-project-root)


(defun my/kaho-birthday-days ()
  (let* ((now (current-time))
         (decoded (decode-time now))
         (year (decoded-time-year decoded))
         (target (encode-time 0 0 0 29 7 year)))
    ;; まだ今年の7/29を過ぎていない場合は前年基準
    (if (time-less-p now target)
        (setq target (encode-time 0 0 0 29 7 (1- year))))
    (truncate (/ (float-time (time-subtract now target)) 86400))))

(defconst my/kaho-idol-url
  "https://shinycolors.idolmaster-official.jp/idol/hokagoclimaxgirls/kaho/")

(defun my/kaho-birthday-message ()
  (interactive)
  (insert (format "[小宮果穂](%s)さん、%d日目お誕生日おめでとうございます！"
                  my/kaho-idol-url
                  (my/kaho-birthday-days))))

(defun my/kaho-birthday-message-org ()
  (interactive)
  (insert (format "[[%s][小宮果穂]]さん、%d日目お誕生日おめでとうございます！"
                  my/kaho-idol-url
                  (my/kaho-birthday-days))))


(defun window-resizer ()
  "Control window size and position."
  (interactive)
  (let ((window-obj (selected-window))
        (current-width (window-width))
        (current-height (window-height))
        (dx (if (= (nth 0 (window-edges)) 0) 1
	      -1))
        (dy (if (= (nth 1 (window-edges)) 0) 1
	      -1))
        action c)
    (catch 'end-flag
      (while t
        (setq action
	      (read-key-sequence-vector (format "size[%dx%d]"
                                                (window-width)
                                                (window-height))))
        (setq c (aref action 0))
        (cond ((= c ?l)
	       (enlarge-window-horizontally dx))
	      ((= c ?h)
	       (shrink-window-horizontally dx))
	      ((= c ?j)
	       (enlarge-window dy))
	      ((= c ?k)
	       (shrink-window dy))
	      ;; otherwise
	      (t
	       (let ((last-command-char (aref action 0))
                     (command (key-binding action)))
                 (when command
                   (call-interactively command)))
	       (message "Quit")
	       (throw 'end-flag t)))))))

;; Modules

;; workspace.el
;; (setq my-workspace-project-backend 'project)
;; (setq  my-workspace-auto-update t)
;; (load (expand-file-name "workspace.el" (f-parent user-init-file)))

;; Functions
(defun ghq-create-project (project-name)
  (interactive "sghq directory name: ")
  (let ((cmd (mapconcat #'shell-quote-argument
			(list "ghq" "create" project-name)
			" ")))
    (shell-command-to-string cmd)))

(defun is-node-project ()
  (file-exists-p (expand-file-name "package.json" (project-root (project-current)))))                       

(defun nyan-region ()
  "選択範囲をにゃーんで置換する"
  (interactive)
  (when (use-region-p)
    (let* ((beg (region-beginning))
           (end (region-end))
           (len (- end beg)))
      (delete-region beg end)
      (cond
       ((= len 1) (insert "にゃ"))
       ((= len 2) (insert "にゃん"))
       (t (insert (format "にゃ%sん" (make-string (- len 3) ?ー))))))))

(defun blackening-region ()
  "選択範囲を█で置換する"
  (interactive)
  (when (use-region-p)
    (let ((beg (region-beginning))
          (end (region-end)))
      (delete-region beg end)
      (insert (make-string (- end beg) ?█)))))

(defun fortune ()
  (require 'plz)

  (let-alist (plz 'get "https://api.yasunori.dev/awesome/random" :as #'json-read)
    (format "%s \n『%s』 by %s" .content .title .senpan)))

(defun open-google ()
  (interactive)
  (require 'url-util)

  (let* ((query (read-from-minibuffer "query? > "))
         (url (concat "https://www.google.com/search?client=firefox-b-d&q=" (url-hexify-string query))))
    (shell-command (concat "open " "'" url "'"))))

(defun home-manager ()
  (interactive)
  (start-process "home-manager-process"
		 "*home-manager*"
		 "home-manager"
		 "switch"
		 "--flake"
		 ".#Home"
		 "--impure"
		 "-b"
		 "backup"))

(defun all (pred lst)
  "Returns t if all elements of the list satisfy the predicate."
  (catch 'done
    (dolist (item lst t)
      (unless (funcall pred item)
        (throw 'done nil)))))

(defun setup-gitmoji-data ()
  (require 'digs)
  (let* ((gitmoji-file-path (expand-file-name "~/.data/gitmoji.json"))
         (json-data (with-temp-buffer
		      (insert-file-contents gitmoji-file-path)
		      (json-parse-string (buffer-string) :object-type 'hash-table)))
         (gitmoji-codes (make-hash-table)))
    (mapcar (lambda (item) 
	      (substring (digs-hash item "code") 1))
            (digs-hash json-data "gitmojis"))))

(defun setup-gitmoji ()
  (interactive)
  (unless (boundp 'gitmoji--codes) 
    (setq gitmoji--codes (setup-gitmoji-data)))
  gitmoji--codes)

;; gitmoji データのロードは init 中でなく、最初の git-commit-mode で遅延実行
(defun gitmoji-completion ()
  (unless (boundp 'gitmoji--codes)
    (setq gitmoji--codes (setup-gitmoji-data)))
  (let ((beg (save-excursion (skip-chars-backward "a-zA-Z") (point)))
        (end (point))
        (candidates gitmoji--codes))
    (list beg end candidates :exclusive 'no)))

;; Display character count in modeline
(defun update-buffer-char-count ()
  (interactive)
  (format " [%d] " (buffer-size)))

(defun mode-line-time ()
  ;; 更新間隔を60秒に設定（毎秒更新はtimer-event-handlerの負荷になる）
  (setq display-time-interval 60)
  (setq display-time-string-forms
	'((format "%s/%s %s:%s" (string-to-number month) (string-to-number day) 24-hours minutes seconds)))
  (setq display-time-day-and-date t)
  (display-time-mode t))

(defun mode-line-format--custom-entry-p (entry)
  "ENTRY が `mode-line-format-update' によって追加された :eval 要素かどうか。
再読み込みのたびに `mode-line-format' へ重複追加されるのを防ぐための判定。"
  (and (consp entry)
       (eq (car entry) :eval)
       (let ((form (cadr entry)))
         (or (equal form '(update-buffer-char-count))
             (equal form '(mode-line-time))
             (eq form 'smudge-controller-player-status)
             (and (consp form) (eq (car form) 'and))))))

(defun mode-line-format-update ()
  (interactive)
  (setq-default mode-line-format
                (append (seq-remove #'mode-line-format--custom-entry-p
                                    (default-value 'mode-line-format))
                        '((:eval (update-buffer-char-count))
                          (:eval (and (boundp 'smudge-controller-player-status)
                                      smudge-controller-player-status))
                          (:eval (mode-line-time))))))

;; For diary
(setq blog-repo "/home/coma/.ghq/github.com/Comamoca/blog/")

(defun date-to-tempalte (year month day)
  (let* ((time (encode-time 0 0 0 day month year))
         (yymmdd (format-time-string "%Y-%m-%d" time))
         (org-date (format-time-string "[%Y-%m-%d %a]" time))
         (date (format-time-string "%-m/%-d" time))
         (tmpl `(,(format "#+TITLE: %sの日報" yymmdd)
                 ,(format "#+DESCRIPTION: %sの日報をお届けいたします。" date)
                 ,(format "#+DATE: %s" org-date)
                 "#+EMOJI: 🦊"
                 "#+DRAFT: false"
                 ""
                 "** 今日やったこと"
                 ""
                 "** 明日以降やりたいこと")))
    (mapconcat #'identity tmpl "\n")))

(defun create-diary-path (year month day)
  (let* ((time (encode-time 0 0 0 day month year))
         (date-str (format-time-string "%Y-%m-%d" time))
         (file-name (format "%s-diary.org" date-str))
         (path (concat (expand-file-name "src/blog/" blog-repo) file-name))) 
    path))

(defun create-and-insert-diary (path text)
  (find-file path)
  (if (= (buffer-size) 0)
      (insert text)))

;; calendar-modeで選んだ日付から日報を作る
(defun create-diary-from-calendar ()
  (interactive)
  (let* ((date (calendar-cursor-to-date))
	 ;; (9 14 2025)
         (month (nth 0 date))
         (day (nth 1 date))
         (year (nth 2 date))
         (path (create-diary-path year month day))
         (template (date-to-tempalte year month day)))

    (create-and-insert-diary path template)))

;; 今日の日付で日報を作る
(defun latest-diary ()
  "Open latest diary. This function call in `src/blog/` directory at blog repository."
  (interactive)
  (let* ((now (current-time))
         (decoded (decode-time now))
         (day    (nth 3 decoded))
         (month  (nth 4 decoded))
         (year   (nth 5 decoded)) 
         (path (create-diary-path year month day))
         (template (date-to-tempalte year month day)))
    (create-and-insert-diary path template)))

(defun new-blog-article ()
  "Open latest diary. This function call in `src/blog/` directory at blog repository."
  (interactive)
  (let* ((date (format-time-string "%Y-%m-%d"))
         (slug (read-string "slug > "))
         (file-name (format "%s-%s.org" date slug))
         (path (concat (expand-file-name "src/blog/" blog-repo) file-name)))
    ;; (projectile-switch-project-by-name "blog")
    (find-file path)
    (if (= (buffer-size) 0)
	(tempel-insert 'article))))

(defun consult-diary ()
  (interactive)
  (let* ((src-dir (expand-file-name "src/blog" blog-repo))
         (files (directory-files src-dir))
         (articles (cl-remove-if-not (lambda (file)
				       (string-match "-diary.org$" file))
				     files))
         (selected (completing-read "blog " articles)))
    (find-file (expand-file-name selected src-dir))))

(defun consult-article ()
  (interactive)
  (let* ((src-dir (expand-file-name "src/blog" blog-repo))
         (files (directory-files src-dir))
         (articles (cl-remove-if (lambda (file)
                                   (string-match "-diary.org$" file))
                                 files)) 
         (selected (completing-read "blog " articles)))
    (find-file (expand-file-name selected src-dir)))) 

(defun org-paste-image--dir-candidates (base)
  "Return BASE (\"./\") and all directories under BASE recursively, relative to BASE.
Uses fd (respects .gitignore, skips hidden dirs); falls back to find."
  (let ((default-directory base))
    (cons "./"
          (if (executable-find "fd")
              (process-lines "fd" "--type" "d" "--strip-cwd-prefix")
            (mapcar (lambda (d) (concat (string-remove-prefix "./" d) "/"))
                    (process-lines "find" "." "-mindepth" "1" "-type" "d"
                                   "-not" "-path" "*/.*"))))))

(defun org-paste-image ()
  "Paste clipboard PNG into a directory chosen with consult and insert an org link.
Candidates are the current directory and every directory under it (recursive).
Typing a new path is allowed; it is created if missing."
  (interactive)
  (let* ((base (expand-file-name default-directory))
         (dir (expand-file-name
               (consult--read (org-paste-image--dir-candidates base)
                              :prompt (format "Save image to (%s): "
                                              (abbreviate-file-name base))
                              :sort nil
                              :require-match nil
                              :category 'file)
               base))
         (filename (expand-file-name
                    (concat (format-time-string "%Y-%m-%d-%H%M%S") ".png") dir)))
    (make-directory dir t)
    (unless (zerop (call-process
                    "sh" nil nil nil "-c"
                    (format "wl-paste -t image/png > %s" (shell-quote-argument filename))))
      (user-error "wl-paste failed (no image in clipboard?)"))
    (insert (concat "[[" filename "]]"))
    (org-display-inline-images)))

(defun blog-paste-image ()
  (interactive)
  (setq fullpath (concat
                  (expand-file-name (format-time-string "%Y-%m-%d-%H%M%S")
				    "~/.ghq/github.com/Comamoca/blog/src/img") ".png"))
  (shell-command (concat  "wl-paste -t image/png > " fullpath))
  (insert (concat "[[/img/" (file-name-nondirectory fullpath) "]]"))
  (org-display-inline-images))


;; Gauche
(defun gauche-mode ()
  (interactive)

  (kill-all-local-variables)
  (setq mode-name "gauche")
  (setq major-mode 'gauche-mode) 

  (modify-coding-system-alist 'process "gosh" '(utf-8 . utf-8))

  (if (executable-find "gosh")
      (setq scheme-program-mode "gosh -i")
    (message "gosh is not found"))

  (run-hooks 'gauche-mode-hook))

;; consult for org-roam
(defun consult-roam ()
  (interactive)
  (let* ((node-items (mapcar (lambda (node)
			       (cons (org-roam-node-title node) node))
                             (org-roam-node-list)))
         (select-node-title (consult--read
                             (mapcar #'car node-items)))
         (select-node (cdr (assoc select-node-title node-items))))
    (find-file (org-roam-node-file select-node))))

;; Pinentry Emacs
(defun pinentry-emacs (desc prompt ok error)
  (let ((str (read-passwd (concat (replace-regexp-in-string "%22" "\"" (replace-regexp-in-string "%0A" "\n" desc)) prompt ": "))))
    str))

;; initel function that behaves like `:e $MYVIMRC`
(defun initel ()
  (interactive)
  (find-file (if (file-exists-p user-init-file)
                 user-init-file
               (expand-file-name "init.el" "~/.emacs.d"))))

(defun toggle-truncate-lines ()
  "折り返し表示をトグル動作します."
  (interactive)
  (if truncate-lines
      (setq truncate-lines nil)
    (setq truncate-lines t))
  (recenter))

(leaf minimail
  :config
  (setq minimail-accounts
	'((gmail ;; This can be any symbol you like to identify the account
           :mail-address "comamoca.dev@gmail.com"
           :incoming-url "imaps://imap.gmail.com"))
	mail-user-agent 'minimail
	message-server-alist
	'()))

(leaf olivetti
  ;; 未設定だと fill-column + 2 (72桁) になり狭いので、広げる
  :custom ((olivetti-body-width . 100)))

;; ディスプレイやウィンドウの幅が変わっても左右の余白を一定にする。
;; olivetti は本文幅しか指定できないため、幅の計算を差し替えて余白から逆算する。
(defvar-local my/olivetti-margin 24
  "Olivetti の片側の余白 (桁数、fringe を含む)。
nil なら `olivetti-body-width' による本文幅の指定に戻る。")

(defun my/olivetti-normalize-width (fn width window)
  "Return the body width in pixels that leaves `my/olivetti-margin' in WINDOW.
Call FN with WIDTH and WINDOW when the margin is nil."
  (if (null my/olivetti-margin)
      (funcall fn width window)
    (let ((char-width (frame-char-width (window-frame window))))
      (max (* char-width olivetti-minimum-body-width)
           (- (olivetti-window-width window)
              (* 2 char-width my/olivetti-margin))))))

(defun my/olivetti-set-margin (margin)
  "Set the Olivetti margin of the current buffer to MARGIN columns."
  (interactive (list (read-number "余白 (桁): " (or my/olivetti-margin 24))))
  (setq my/olivetti-margin (max 0 margin))
  (olivetti-set-buffer-windows)
  (message "Olivetti の余白: %d桁" my/olivetti-margin))

(defun my/olivetti-expand ()
  "余白を減らして本文を広げる。"
  (interactive)
  (my/olivetti-set-margin (- (or my/olivetti-margin 24) 2)))

(defun my/olivetti-shrink ()
  "余白を増やして本文を狭める。"
  (interactive)
  (my/olivetti-set-margin (+ (or my/olivetti-margin 24) 2)))

(with-eval-after-load 'olivetti
  (advice-add 'olivetti-normalize-width :around #'my/olivetti-normalize-width)
  (define-key olivetti-mode-map [remap olivetti-expand] #'my/olivetti-expand)
  (define-key olivetti-mode-map [remap olivetti-shrink] #'my/olivetti-shrink)
  (define-key olivetti-mode-map [remap olivetti-set-width] #'my/olivetti-set-margin))

;; olivetti の余白はウィンドウの最小幅に数えられるため、そのままだと side window の
;; 分割が "too small for splitting" で失敗し、treemacs が左ではなく右の通常ウィンドウに出る。
;; side window の作成は `ignore-window-parameters' を t にするので、olivetti が用意している
;; `olivetti-split-window' も呼ばれない。表示処理の間だけ余白を外し、終わったら付け直す。
(defun my/olivetti-release-margins-for-side-window (fn &rest args)
  "Call FN with ARGS while olivetti margins are removed from all windows."
  (let ((windows (seq-filter
                  (lambda (w)
                    (buffer-local-value 'olivetti-mode (window-buffer w)))
                  (window-list nil 'no-mini))))
    (mapc #'olivetti-reset-window windows)
    (unwind-protect
        (apply fn args)
      (dolist (w windows)
        (when (window-live-p w)
          (olivetti-set-window w))))))

(with-eval-after-load 'olivetti
  (advice-add 'display-buffer-in-side-window
              :around #'my/olivetti-release-margins-for-side-window))

;; ================ My configuratons ================ 

(leaf server
  :require t
  :init
  (unless (daemonp)
    (unless (server-running-p)
      (server-start))))

(setq browse-url-browser-function 'browse-url-firefox)
;; Firefox on Wayland + Niri: --new-window が確実
(setq browse-url-firefox-arguments '("--new-window"))

;; Enable auto revert（全体ではなく必要なモードのみ個別有効化）
;; (global-auto-revert-mode 1)  ;; 全バッファ監視は負荷が高い
;; 必要に応じて dired-mode / vterm などで個別に有効化

;; load-path
(push "~/.emacs.d/lisp/my-package" load-path)

;; Ediff
(setq ediff-window-setup-function 'ediff-setup-windows-plain)

;; Font
;; サイズはピクセルで偶数に指定する。14pt (= 19px) のような奇数だと、
;; 半角 (9.5px) が 10px に丸められる一方で全角は 19px のままになり、
;; 全角 1 文字ごとに 1px ずれて表の右端が揃わない。
(push '(font . "UDEV Gothic NF:pixelsize=20") default-frame-alist)

;; 日本語の文字にも UDEV Gothic NF を使う。指定しないと fontset の
;; フォールバックで別の CJK フォント (Noto Sans CJK など) が選ばれ、
;; 全角の幅が半角のちょうど 2 倍にならないため、org の表などの桁揃えが崩れる。
(dolist (script '(han kana cjk-misc))
  (set-fontset-font t script (font-spec :family "UDEV Gothic NF")))

;; For auth-info
;; Emacs 30 では auth-source-backend の EIEIO 初期化に互換性問題があるため
;; auth-sources の明示的設定を削除（デフォルト動作に任せる）
;; (setq auth-sources '("~/.emacs.d/.authinfo.gpg"))
(setq create-lockfiles nil)

;; scratch バッファの初期メジャーモード
(setq initial-major-mode 'org-mode)
;; デーモンでは scratch バッファが init.el 読み込み前に作成されるため、
;; 既存の *scratch* も明示的に org-mode に変更
(with-current-buffer "*scratch*"
  (org-mode))

;; ================================================
;; パフォーマンス最適化設定
;; ================================================

;; redisplay最適化（最大の問題: redisplay_internal が70%のCPUを消費）
;; redisplay-skip-fontification-on-input は lsp-mode の補完 UI に干渉するため無効化
;; (setq redisplay-skip-fontification-on-input t)
(setq fast-but-imprecise-scrolling t)           ; スクロール中の精度より速度を優先

;; jit-lock最適化（シンタックスハイライトの遅延処理）
(setq jit-lock-stealth-time 1.0)     ; アイドル時のバックグラウンド処理開始を遅らせる
(setq jit-lock-stealth-nice 0.2)     ; バックグラウンド処理の間隔
;; jit-lock-defer-time は補完（corfu/eglot）の表示タイミングに干渉するため無効化
;; (setq jit-lock-defer-time 0.1)
(setq jit-lock-chunk-size 1000)      ; 一度に処理するチャンクサイズ

;; スクロール最適化
(setq scroll-conservatively 101)
(setq scroll-margin 0)
(setq scroll-preserve-screen-position t)

;; フレームのリサイズを抑制（redisplayの原因）
(setq frame-inhibit-implied-resize t)
(setq frame-resize-pixelwise t)

;; GC: 常に高閾値(128MB)で運用する。
;; 旧実装は gcmh 風にアイドル時へ閾値を 8MB まで下げて GC していたが、
;; アイドル中のバッチ処理（dashboard agenda 解析など）で高頻度 GC が発生し、
;; 数秒のブロックの原因になっていたため廃止。
;; メモリは GC 間に最大 ~128MB+α 確保されるが許容（実測ピーク 714MB）。
(defvar my/gc-high-threshold (* 128 1024 1024) "常時適用するGC閾値")
(setq gc-cons-threshold my/gc-high-threshold)

;; For lsp-mode
(setq read-process-output-max (* 1024 1024))

;; Key mapping
(evil-define-key 'normal 'global (kbd "C-o")
  (lambda ()
    (interactive)
    (if (projectile-project-p)
        (projectile-find-file)
      (call-interactively #'find-file))))
(evil-define-key 'normal 'global (kbd "SPC l") #'toggle-truncate-lines)

(global-set-key (kbd "C-c C-r") 'window-resizer)

(define-key global-map (kbd "C-x s") 'blackening-region)
(define-key global-map (kbd "C-;") 'comment-dwim)

;; minibuffer
(defun my/minibuffer-backspace ()
  (interactive)
  (delete-backward-char 1))

(define-key minibuffer-local-map (kbd "C-h") #'my/minibuffer-backspace)
(define-key minibuffer-local-ns-map (kbd "C-h") #'my/minibuffer-backspace)
(define-key minibuffer-local-completion-map (kbd "C-h") #'my/minibuffer-backspace)
(define-key minibuffer-local-must-match-map (kbd "C-h") #'my/minibuffer-backspace)
(define-key minibuffer-local-isearch-map (kbd "C-h") #'my/minibuffer-backspace)

;; Enable debug
(setq debug-on-error nil)

;; Custom modeline — smudge (Spotify) は遅延ロードのため、初回ロード時に有効化
(mode-line-format-update)
(eval-after-load 'smudge
  '(smudge-controller-start-player-status-timer))

(add-hook 'org-mode-hook
          (lambda ()
            (add-hook 'after-save-hook
		      (lambda ()
			(when (file-exists-p (concat (file-name-sans-extension (buffer-file-name)) ".html"))
			  (org-html-export-to-html))
                        
			(when (file-exists-p (concat (file-name-sans-extension (buffer-file-name)) ".md"))
			  (org-md-export-to-markdown)))
		      
		      
		      nil t)))


(electric-pair-mode 1)

(global-hl-line-mode t)

(setq vc-follow-symlinks t)
(setq browse-url-generic-program "firefox")
(setq ring-bell-function 'ignore)

(setq warning-minimum-level :error)

;; Disable to create backupfile
(setq make-backup-files nil)

;; Disable to auto save
(setq auto-save-default nil)

;; Copy & Paste with wl-clipboard
;; ref: https://gist.github.com/yorickvP/6132f237fbc289a45c808d8d75e0e1fb
;; daemon 起動時 (systemd) に正しい値が入っていれば上書きしない
(setenv "WAYLAND_DISPLAY" (or (getenv "WAYLAND_DISPLAY") "wayland-1"))

(setq wl-copy-process nil)
(defun wl-copy (text)
  (setq wl-copy-process (make-process :name "wl-copy"
				      :buffer nil
				      :noquery t
				      :command '("wl-copy" "-f" "-n")
				      ;; :command '("wl-copy")
				      :connection-type 'pipe))
  (process-send-string wl-copy-process text)
  (process-send-eof wl-copy-process))


(defun wl-paste ()
  (if (and wl-copy-process (process-live-p wl-copy-process))
      nil    ; should return nil if we're the current paste owner
    ;; (shell-command-to-string "wl-paste -n | tr -d \r")
    (shell-command-to-string "wl-paste -n")))

(setq interprogram-cut-function 'wl-copy)
(setq interprogram-paste-function 'wl-paste)

;;; 画像クリップボード (Krita などへの画像貼り付け用)
;; interprogram-cut-function はテキストしか扱えないため、画像は
;; wl-copy で image/* MIME として直接コピーする。
;; Wayland クリップボード → XWayland (Krita 等) への画像受け渡しは
;; niri のクリップボード同期が MIME を透過するのでこの方式で動作する。
(defvar wl-copy-image-mime-alist
  '(("png"  . "image/png")
    ("jpg"  . "image/jpeg")
    ("jpeg" . "image/jpeg")
    ("gif"  . "image/gif")
    ("webp" . "image/webp")
    ("bmp"  . "image/bmp")
    ("tif"  . "image/tiff")
    ("tiff" . "image/tiff"))
  "画像拡張子と MIME タイプの対応表。")

(defun wl-copy-image (file)
  "FILE の画像を Wayland クリップボードへ image/* としてコピーする。
未対応形式は ffmpeg で PNG に変換してからコピーする。
wl-copy は stdin を読み切ると fork してクリップボードを保持し続ける。"
  (interactive "f画像ファイル: ")
  (unless (and (file-readable-p file) (file-regular-p file))
    (user-error "画像ファイルを読み込めません: %s" file))
  (let* ((ext (downcase (or (file-name-extension file) "")))
         (mime (cdr (assoc ext wl-copy-image-mime-alist)))
         (src file)
         (cleanup nil))
    (unless mime
      (setq src (make-temp-file "wl-copy-img-" nil ".png")
            cleanup t)
      (unless (zerop (call-process "ffmpeg" nil nil nil
                                   "-y" "-loglevel" "error"
                                   "-i" file "-frames:v" "1" src))
        (delete-file src)
        (user-error "ffmpeg での変換に失敗しました: %s" file))
      (setq mime "image/png"))
    ;; wl-copy は親プロセスが stdin を読み切って fork してから終了するため、
    ;; その後に一時ファイルを削除してよい
    (start-process "wl-copy-image" nil "sh" "-c"
                   (format "wl-copy -t %s < %s%s"
                           mime (shell-quote-argument src)
                           (if cleanup
                               (format " && rm -f %s"
                                       (shell-quote-argument src))
                             "")))
    (message "画像をクリップボードにコピーしました: %s" file)))

(defun wl-copy-image-from-dired ()
  "dired のカーソル位置 (またはマーク) の画像をクリップボードへコピーする。"
  (interactive)
  (wl-copy-image (dired-get-file-for-visit)))

(defun org-copy-image-at-point ()
  "ポイント位置の org リンクが指す画像をクリップボードへコピーする。"
  (interactive)
  (require 'org-element)
  (let ((path (org-element-property :path (org-element-context))))
    (setq path (and path (expand-file-name path)))
    (unless (and path (file-regular-p path))
      (user-error "ここには画像ファイルがありません"))
    (wl-copy-image path)))

(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "C-c C-w") #'wl-copy-image-from-dired))
(with-eval-after-load 'org
  (define-key org-mode-map (kbd "C-c C-i") #'org-copy-image-at-point))

;; フレーム透過を遅延適用（PGTKでは透過が背景色描画より先に効いて
;; 空っぽの透明窓が数秒表示されるのを防ぐため、default-frame-alist では
;; なく server-after-make-frame-functions でクライアント接続後に設定する）
;; また、visibility . nil でフレームを不可視にしてから表示することで、
;; 背景色が正しく適用される前にフレームが表示されるのを防ぐ（Emacs 30.2 PGTK の既知の問題）
;; early-init.el が --init-directory により読み込まれないため、
;; ここでフレーム設定を直接適用する。
(push '(menu-bar-lines . 0) default-frame-alist)
(push '(tool-bar-lines . 0) default-frame-alist)
(push '(vertical-scroll-bars . nil) default-frame-alist)
(push '(background-color . "#1e1e2e") default-frame-alist)
(push '(foreground-color . "#cdd6f4") default-frame-alist)

(defun my/apply-alpha-background (&optional frame)
  "Apply alpha-background 85 to FRAME after client connects."
  (let ((f (or frame (selected-frame))))
    ;; Emacs 32 (PGTK) では背景色バグが修正済みのため、
    ;; 単純に alpha を設定するだけでよい。
    (set-frame-parameter f 'alpha-background 85)))

;; server-after-make-frame-hook に登録（emacsclient接続時のみ）
(add-hook 'server-after-make-frame-hook #'my/apply-alpha-background)

;; Emacs 32 (pgtk) の server.el は、クライアント要求を処理するたびに
;; `pgtk-backend-display-class' を引数なしで呼んで Wayland かどうかを判定し、
;; activation-token をサーバフレームにコピーする (bug#80926 対応)。
;; フレームを 1 枚も持たないデーモンでは pgtk の display が未初期化なので、
;; この呼び出しが `Frames are not in use or not initialized' で失敗し、
;; `emacsclient -e' が式を評価する前に必ずエラーになる (2026-10-30 ビルドで実測)。
;; 生きたグラフィカルフレームが無いときは空文字列を返して Wayland 判定を
;; false にし、この経路をスキップさせる。
(defun my/pgtk-backend-display-class-safe (fn &rest args)
  "Call FN with ARGS, or return \"\" when no live graphical frame exists."
  (if (and (null args)
           (not (and (display-graphic-p) (frame-live-p (selected-frame)))))
      ""
    (apply fn args)))

(when (fboundp 'pgtk-backend-display-class)
  (advice-add 'pgtk-backend-display-class :around
              #'my/pgtk-backend-display-class-safe))

;; ================================================

(leaf leaf
  :config
  (leaf leaf-convert)
  (leaf leaf-tree
    :custom ((imenu-list-size . 30)
             (imenu-list-position . 'left))))

(leaf macrostep
  :bind (("C-c e" . macrostep-expand)))

(put 'narrow-to-region 'disabled nil)

(custom-set-variables
 ;; custom-set-variables was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 '(package-selected-packages
   '(aas ace-window acm affe aidermacs alert all-the-icons apheleia
	 astro-ts-mode calfw calfw-cal calfw-gcal calfw-ical calfw-org
	 cape catppuccin-theme cider-eval-sexp-fu cider-hydra
	 consult-gh-forge consult-ghq corfu dashboard ddskk-posframe
	 deft dimmer direnv dotnet eat editorconfig eldoc-box
	 elixir-mode embark-consult enh-ruby-mode envrc evil-ledger
	 evil-smartparens flycheck-inline flycheck-ledger
	 flycheck-pos-tip focus gleam-ts-mode gnuplot gnuplot-mode
	 god-mode good-scroll google-translate gptel grugru
	 haskell-mode highlight-indent-guides hotfuzz inf-elixir
	 inf-ruby iscroll kaocha-runner kind-icon leaf-convert
	 leaf-tree lsp-bridge lsp-ui lua-mode major-mode-hydra migemo
	 minimap mix multi-vterm nano-box nano-journal nano-modeline
	 nano-popup nano-read nano-theme nix-mode nix-ts-mode
	 nyan-mode oauth2 ob-hy open-junk-file orderless org-journal
	 org-modern org-nix-shell org-roam-ui ox-typst ox-zenn plz
	 projectile puni reformatter request rg ruby-electric
	 scala-mode scala-ts-mode sharper shell-maker slime sly-asdf
	 sublimity tempel-collection transient-dwim treesit-auto
	 undo-tree vertico vterm-toggle wakatime-mode web-mode
	 yasnippet-capf yasnippet-snippets yatemplate))
 '(skk-jisyo-edit-user-accepts-editing t))
(custom-set-faces)
