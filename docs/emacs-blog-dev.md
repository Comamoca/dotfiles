# Emacs から blog の dev サーバーを起動する

`emacs.d/init.el` に `M-x my/blog-dev` を置いた。`M-x home-manager` と同じく
`start-process` で外部コマンドを起動するだけのコマンドで、blog リポジトリ
(`~/.ghq/github.com/Comamoca/blog`) で `vp dev` を実行する。起動したサーバーは
Emacs のプロセスとして扱われるので、出力は `*blog-dev*` バッファに溜まる。

## コマンド

| コマンド                    | 動作                                                 |
| --------------------------- | ---------------------------------------------------- |
| `my/blog-dev`               | dev サーバーを起動する。起動中ならその旨を伝えるだけ |
| `my/blog-dev-stop`          | 起動した dev サーバーを止める                        |
| `my/blog-dev-start-or-stop` | 動いていれば止め、止まっていれば起動する             |
| `my/blog-dev-restart`       | 止めてもう一度起動する                               |
| `my/blog-dev-open`          | 待ち受け URL を `browse-url` (Firefox) で開く        |
| `my/blog-dev-clear`         | ログを消す。サーバーは生かしたまま                   |
| `my/blog-dev-dired`         | blog リポジトリのルートを dired で開く               |
| `my/blog-dev-goto-end`      | 表示中のウィンドウのカーソルを末尾へ移す             |
| `my/blog-dev-toggle-follow` | 末尾への自動追尾を切り替える                         |

`C-u M-x my/blog-dev` は起動後に `*blog-dev*` を表示する。`C-u` なしなら
ウィンドウもフレームも開かず、エコーエリアに 1 行出すだけにする。記事を書き
ながら何度も呼ぶコマンドなので、既定で作業中のウィンドウ配置を崩さない。

`C-u C-u M-x my/blog-dev` は `my/blog-dev-restart` と同じ。

## `*blog-dev*` のキーバインド

バッファは `blog-dev-mode`(`special-mode` 派生) で開く。read-only なので
誤って書き換えず、`q` でウィンドウを閉じてもサーバーは動き続ける。

| キー        | コマンド                    | 動作                                |
| ----------- | --------------------------- | ----------------------------------- |
| `g`         | `my/blog-dev-restart`       | 再起動                              |
| `s`         | `my/blog-dev-start-or-stop` | 起動 / 停止のトグル                 |
| `o` / `RET` | `my/blog-dev-open`          | ブラウザで開く                      |
| `c`         | `my/blog-dev-clear`         | ログを消す                          |
| `d`         | `my/blog-dev-dired`         | blog ルートを dired で開く          |
| `$`         | `my/blog-dev-goto-end`      | ログの末尾へ                        |
| `F`         | `my/blog-dev-toggle-follow` | 末尾への自動追尾を on / off         |
| `q`         | `quit-window`               | ウィンドウを閉じる (サーバーは継続) |
| `?` / `h`   | `describe-mode`             | このモードのキー一覧                |
| `SPC`       | `scroll-up-command`         | スクロール (`special-mode` 由来)    |

insert state と evil を切っているときのために `C-c` 系も同じ意味で入れる:
`C-c C-g` (再起動)、`C-c C-s` / `C-c C-c` (起動/停止)、`C-c C-o` (開く)、
`C-c C-k` (消去)、`C-c C-f` (追尾の切替)。

`header-line` に状態 (`running` / `exit N` / `stopped`)、ポート、follow の
on/off、 主要キーを常時表示する。プロセスの状態が変わると sentinel が
`force-mode-line-update` を呼ぶので、停止や異常終了も表示に反映される。

`revert-buffer` は `my/blog-dev-restart` に割り当ててある (read-only バッファで
`revert-buffer` を呼んでも「ファイルに戻る」意味が無いため)。

### evil との優先順位

このマシンは `evil-mode` が常時 on なので、キーマップを素直に定義しただけでは
`g` `s` `o` `c` `d` `$` `q` が evil のコマンドに食われる。実測で 3 回外した:

1. 別変数 `my/blog-dev-mode-map` を `defvar` してそこに `define-key` した。
   しかしバッファの local map は親の `special-mode-map` のままで、`g` が
   `revert-buffer` に解決された。キーを書いた変数とモードが使う変数が
   別だったため。 **キーは `define-derived-mode` の後に `blog-dev-mode-map`
   へ直接入れる。**
2. `evil-make-overriding-map` を `'normal` と `'motion` で 2 回呼んだ。
   この関数は keymap の `[override-state]` に state を 1 つ書くだけなので、後の
   `'motion` が前の `'normal` を上書きし、normal 用の auxiliary map
   が作られない。 **引数なし (全 state) で 1 回だけ呼ぶ。**
3. overriding 宣言だけでは足りず、`evil-normalize-keymaps` をモード本体で
   呼ばないと auxiliary map が作られない。Emacs のキー探索は
   「バッファのローカルマップ → minor mode → evil の state map」の順で、 evil の
   state map は `emulation-mode-map-alists` にいるため素の local map に勝つ。
   `evil-normalize-keymaps` がローカルマップを auxiliary map に写し、 minor
   の位置に置くことで初めて勝つ (compilation-mode / magit と同じ仕組み)。

`q` だけは `special-mode-map` からの継承なので overriding では写らない。
`evil-define-key*` で normal state に `quit-window` を明示的に入れる。

## 起動するコマンド

```
node_modules/.bin/vp dev --host 127.0.0.1 --port 5273 --strictPort
```

`vp` はリポジトリの `node_modules/.bin/vp` を使う。PATH 上の `vp`
(`/home/coma/.local/share/vite-plus/bin/vp`) はグローバル導入版で、リポジトリの
`package.json` が固定している版とずれる (2026-12-30 時点でグローバル 1.0.0、
ワークスペース 1.10.0)。ローカルの shim が無ければ PATH
のものにフォールバックし、 どちらも無ければ `pnpm install` を促す `user-error`
で止まる。

`vp dev` は vite-plus の組み込みコマンドなので、npm script の `dev` を実行する
`vpr dev` とは別物だが、`package.json` の `scripts.dev` も `vp dev` なので
このリポジトリでは同じものが動く。起動時に `vpr dev` を勧める note が 1 行出る。

### ポート 5273 と `--strictPort`

vite の既定 5173 は使わない。blog の git worktree が複数あり (`blog.feat-*`
など)、それぞれで dev サーバーを起動していると 5173 番台が
埋まっている。既定のままだと vite は黙って空きポートへずれるので、 どの URL
が自分が今起動したサーバーなのか分からなくなる。

そのため固定ポート + `--strictPort` にして、埋まっていたら**失敗させる**。
`--strictPort` の失敗は `*blog-dev*` に `Port 5273 is already in use` の
スタックトレースと `[HH:MM:SS] exited abnormally with code 1` が残る (2026-12-30
に別のプロセスで 5273 を押さえて実測)。ポートを変えたいときは
`M-x customize-option my/blog-dev-port` か init.el で `setq` する。

`--host 127.0.0.1` は外部公開を避けるため。ワークツリー側の既存サーバーは
`[::1]` で待っているが、こちらは IPv4 のループバックのみになる。

## URL の通知

プロセスフィルタが vite の `➜ Local: http://127.0.0.1:5273/` 行を拾い、 URL
をプロセスの `blog-dev-url` プロパティに記録してエコーエリアに出す。
一度拾ったら再出力では通知しないので、HMR のログでメッセージが流れ続けない。

`my/blog-dev-open` はこの記録された URL を開く。まだ URL が出ていない (起動直後)
場合は `my/blog-dev-port` から `http://127.0.0.1:PORT/` を組み立てる。
サーバーが起動していなければ `user-error` で止まる。

## バッファとプロセス

- バッファ名: `*blog-dev*`(`my/blog-dev-buffer-name`)
- プロセス名: `blog-dev`(`my/blog-dev-process-name`)
- メジャーモード: `blog-dev-mode`。`my/blog-dev` が最初の 1 回だけ入れる。
  モードを入れ直すと `my/blog-dev-follow` などのバッファローカル変数が
  初期値に戻るので、2 回目以降は `derived-mode-p` でスキップする
- 再起動してもバッファは消さず、`$ …` の起動行を末尾に追記する。過去のログが
  残るので、落ちる直前の出力を追える
- `NO_COLOR=1` を渡して ANSI エスケープを切る。付けないとバッファに色コードが
  そのまま入り、URL の正規表現も拾いにくくなる
- `process-connection-type` を nil にして pty ではなくパイプで繋ぐ。 dev
  サーバーは対話入力を使わないので、端末の行編集や画面クリアを避ける
- `set-process-query-on-exit-flag` を nil にして、Emacs 終了時に
  「プロセスが生きているが残すか」を聞かれないようにする
- read-only なので、フィルタと sentinel の `insert` は `inhibit-read-only` で
  囲む。忘れると `Buffer is read-only` でプロセスフィルタが死ぬ

### ログの追尾

追尾は「そのバッファを出しているウィンドウのカーソルが既に末尾にいるとき」だけ。
上にスクロールしてログを読んでいる間に新しい出力が来ても位置は動かない。 `F` で
follow を on にすると、カーソル位置に関係なく常に末尾へ飛ぶ。
バッファを表示していないときはウィンドウを動かさない。

## 反映方法

`emacs.d` は out-of-store symlink なので編集は switch なしでファイルに届く。
稼働中のデーモンへは emacsclient で適用する。init.el 全体を `load-file` すると
main のバッファや hook が二重になるので、追加したフォームだけを取り出して eval
するスクリプトを使った。

```sh
# coding デーモンでの検証 (セクションをまるごと eval)
emacsclient -s coding -e '(load "~/.cache/jcode-scratch/apply-blog-dev.el" nil t)'
emacsclient -s coding -e 'blog-dev-apply-result'

# main デーモンへの適用 (ユーザーの指示があった場合のみ)
emacsclient -s main -e '(load "~/.cache/jcode-scratch/apply-blog-dev.el" nil t)'
emacsclient -s main -e 'blog-dev-apply-result'
```

`apply-blog-dev.el` は init.el の `;; Blog dev server (\`vp
dev')`の行から`(defun
my/set-pwd-to-project-root`の直前までを切り出し、全フォームを`read`して`eval`する。定義を足してもスクリプト側を直す必要がない。`my/blog-dir`は`defvar`なので初期値を更新するときは先に`makunbound`する (`defvar`
は既存の値を上書きしない)。

デーモンの再起動 (`systemctl --user restart emacs-main`) をすれば init-loader.el
経由でそのまま読み込まれる。main を `emacs@main` で 起動・再起動してはいけない
(`home.nix` のコメント参照)。

## 確認したこと (2026-12-30)

coding デーモンで:

- `my/blog-dev` がプロセスを起動し、約 1.5 秒で `http://127.0.0.1:5273/`
  を通知する
- `curl http://127.0.0.1:5273/` が 200、21480 バイトの HTML
  (`<title>かわいい駆動生活。</title>`) を返す
- 起動中にもう一度 `my/blog-dev` を呼んでもプロセスは増えない
- `my/blog-dev-restart` で PID が入れ替わり、同じポートで待ち受ける
- `my/blog-dev-stop` でポートが解放され、子プロセスも残らない
  (`node_modules/.bin/vp` は `exec node` なので中間プロセスが無い)
- 5273 を別プロセスが押さえていると exit 1 で失敗し、URL は通知されない

キーバインドは `key-binding` の解決だけでなく、ウィンドウを選択して
`execute-kbd-macro` で実際にキーを押し、副作用を観測した:

| 押したキー | 観測した結果                                            |
| ---------- | ------------------------------------------------------- |
| `o`        | `browse-url` が `http://127.0.0.1:5273/` で呼ばれた     |
| `c`        | バッファが 0 バイトになり、サーバーは `run` のまま      |
| `g`        | PID が 2792510 → 2801778 に変わった                     |
| `s`        | 1 回目でプロセスが消え、2 回目で PID 2803242 が起動した |
| `F`        | `my/blog-dev-follow` が t → nil に往復した              |
| `$`        | point が `point-max` と一致した                         |
| `d`        | `dired-mode` で blog ルートが開いた                     |
| `?`        | `*Help*` に `blog-dev-mode` の説明が出た                |
| `q`        | ウィンドウが閉じ、バッファとサーバーは残った            |

`browse-url` は検証中だけ `cl-letf` で差し替え、ブラウザは実際に開いていない。

main デーモンで:

- 4 + 5 コマンドが定義され、`my/blog-dev--vp` がローカルの shim を返す
- `call-interactively` での起動 → URL 通知 → `curl` 200 まで通る
- 既定呼び出しではフレームやウィンドウが増えない (どちらも 6 / 1 のまま)
- `g` `s` `o` `RET` `c` `d` `$` `F` `?` `q` `h` `C-c C-g` `C-c C-c` が
  全て意図したコマンドに解決される (evil normal state のまま)
- 実際に `o` と `?` を押して URL と `*Help*` を確認し、`q` で閉じて
  元のウィンドウに戻した。サーバーは `run` のまま
- `header-line` が `running` (face `success`) を表示する
