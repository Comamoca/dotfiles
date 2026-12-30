;; -*- lexical-binding: t -*-
(setq skk-use-azik t)
(setq skk-sticky-key ";")

(setq skk-comp-mode t)
(setq skk-dcomp-activate t)

;; 動的補完候補の複数表示は、候補列が右端からはみ出すと `scroll-left' で
;; 横スクロールする (skk-dcomp-multiple-show)。横スクロールしたウィンドウは
;; truncate-lines が nil でも行を切り詰めて表示するため、折り返していた長い文が
;; 1 行に詰まって左へずれ、確定後もその表示が残る。
;; そこで、行がもともと切り詰め表示になっているウィンドウでだけ複数表示する。
(defun my/skk-dcomp-multiple-lines-truncated-p ()
  "現在のウィンドウで行が切り詰め表示 (折り返しなし) なら non-nil を返す。"
  (or truncate-lines
      (truncated-partial-width-window-p)
      (> (window-hscroll) 0)))
(setq skk-dcomp-multiple-activate #'my/skk-dcomp-multiple-lines-truncated-p)

;; 切り詰め表示で横スクロールしているウィンドウでは、バッファ最終行 (末尾に
;; 改行がない行) の右端が画面外にあると、`vertical-motion' が同じ行の
;; point-max に止まったまま「1 行動いた」と返す (Emacs 32.0.50 で実測)。
;; skk-dcomp-multiple-show はこの戻り値で「下に行があるか」を判定するので、
;; 候補 1 行目の overlay を point のある行そのもの (▽ から行末まで) に
;; invisible で張ってしまう。するとコマンドループが point を不可視範囲の外
;; (行末) へ移し、続けて打った文字が文の後ろの方に挿入されて文が壊れる。
;; ここでは point-max に着いたときの戻り値を、実際に越えた改行の数で抑える。
(defun my/skk-dcomp-multiple-show-fix-vertical-motion (orig &rest args)
  "`skk-dcomp-multiple-show' の中だけ `vertical-motion' の戻り値を補正する。"
  (let ((vm (symbol-function 'vertical-motion)))
    (cl-letf (((symbol-function 'vertical-motion)
               (lambda (lines &rest rest)
                 (let* ((start (point))
                        (moved (apply vm lines rest)))
                   (if (and (integerp lines) (> lines 0) (integerp moved)
                            (= (point) (point-max)))
                       (min moved
                            (- (line-number-at-pos (point))
                               (line-number-at-pos start)))
                     moved)))))
      (apply orig args))))
(with-eval-after-load 'skk-dcomp
  (advice-add 'skk-dcomp-multiple-show :around
              #'my/skk-dcomp-multiple-show-fix-vertical-motion))

(setq skk-jisyo (cons "~/.skk-jisyo" 'utf-8))
(setq skk-set-henkan-point-key
      (append '(?L) skk-set-henkan-point-key))

(setq skk-large-jisyo "~/.skk-dict/SKK-JISYO.L")
(setq skk-extra-jisyo-file-list
     (list '("~/.skk-dict/SKK-JISYO.im@sparql.all.utf8" . "utf-8")))

(add-hook 'skk-azik-load-hook
	  (lambda ()
	    (setq skk-rom-kana-rule-list
		  (skk-del-alist ";" skk-rom-kana-rule-list))

	    (setq skk-rom-kana-rule-list
		  (skk-del-alist "l" skk-rom-kana-rule-list))

	    (setq skk-rom-kana-rule-list
		  (skk-del-alist "-" skk-rom-kana-rule-list))

	    (setq skk-rom-kana-rule-list
		  (skk-del-alist ":" skk-rom-kana-rule-list))

	    (setq skk-rom-kana-rule-list
		  (skk-del-alist "z-" skk-rom-kana-rule-list))

	    (setq skk-rom-kana-rule-list
		  (append skk-rom-kana-rule-list
			  '((";" nil skk-sticky-set-henkan-point)
			    ("l" nil "っ")
			    ("z:" nil "：")
			    ("z-" nil "ー")
			    ("z " nil "　")
			    ("z~" nil "〜"))))
	    ))

;; C-l で英数字(ASCII)モードへ切替
;; （英数字モードからかなモードへは C-k で復帰する。init.el の skk-kakutei-key で設定）
(define-key skk-j-mode-map (kbd "C-l") #'skk-latin-mode)
