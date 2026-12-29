# Emacs から blog の dev サーバーを起動する

`emacs.d/init.el` に `M-x my/blog-dev` を置いた。`M-x home-manager` と同じく
`start-process` で外部コマンドを起動するだけのコマンドで、blog リポジトリ
(`~/.ghq/github.com/Comamoca/blog`) で `vp dev` を実行する。起動したサーバーは
Emacs のプロセスとして扱われるので、出力は `*blog-dev*` バッファに溜まる。

## コマンド

| コマンド              | 動作                                                 |
| --------------------- | ---------------------------------------------------- |
| `my/blog-dev`         | dev サーバーを起動する。起動中ならその旨を伝えるだけ |
| `my/blog-dev-stop`    | 起動した dev サーバーを止める                        |
| `my/blog-dev-restart` | 止めてもう一度起動する                               |
| `my/blog-dev-open`    | 待ち受け URL を `browse-url` (Firefox) で開く        |

`C-u M-x my/blog-dev` は起動後に `*blog-dev*` を表示する。`C-u` なしなら
ウィンドウもフレームも開かず、エコーエリアに 1 行出すだけにする。記事を書き
ながら何度も呼ぶコマンドなので、既定で作業中のウィンドウ配置を崩さない。

`C-u C-u M-x my/blog-dev` は `my/blog-dev-restart` と同じ。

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
- 再起動してもバッファは消さず、`$ …` の起動行を末尾に追記する。過去のログが
  残るので、落ちる直前の出力を追える
- `NO_COLOR=1` を渡して ANSI エスケープを切る。付けないとバッファに色コードが
  そのまま入り、URL の正規表現も拾いにくくなる
- `process-connection-type` を nil にして pty ではなくパイプで繋ぐ。 dev
  サーバーは対話入力を使わないので、端末の行編集や画面クリアを避ける
- `set-process-query-on-exit-flag` を nil にして、Emacs 終了時に
  「プロセスが生きているが残すか」を聞かれないようにする

## 反映方法

`emacs.d` は out-of-store symlink なので編集は switch なしでファイルに届く。
稼働中のデーモンへは emacsclient で適用する。init.el 全体を `load-file` すると
main のバッファや hook が二重になるので、追加したフォームだけを取り出して eval
するスクリプトを使った。

```sh
# 構文検査と coding デーモンでの評価
emacsclient -s coding -e '(load "~/.cache/jcode-scratch/check-blog-dev.el" nil t)'
emacsclient -s coding -e 'check-result'

# main デーモンへの適用 (ユーザーの指示があった場合のみ)
emacsclient -s main -e '(load "~/.cache/jcode-scratch/apply-blog-dev.el" nil t)'
emacsclient -s main -e 'blog-dev-apply-result'
```

`apply-blog-dev.el` は blog dev server 関連のフォームだけを `read` して `eval`
する。`my/blog-dir` は `defvar` なので初期値を更新するときは先に `makunbound`
する (`defvar` は既存の値を上書きしない)。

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

main デーモンで:

- 4 コマンドとも `commandp` が t、`my/blog-dev--vp` がローカルの shim を返す
- `call-interactively` での起動 → URL 通知 → `curl` 200 まで通る
- 既定呼び出しではフレームやウィンドウが増えない
