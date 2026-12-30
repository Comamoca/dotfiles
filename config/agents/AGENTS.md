# Global instructions

## org-project: リポジトリに対応する org ノート

各リポジトリには、Emacs 側で管理している org ノートが対応する
(実体は `~/.ghq/github.com/Comamoca/org/project/<author>/<repo>.org`)。
タスク・メモ・経緯が書かれているので、リポジトリの作業文脈が必要なときは
`org-project` コマンドで参照する。

- `org-project` : 絶対パスを 1 行目に、続けて内容を出力する
- `org-project -p` : 絶対パスだけ出力する (ファイルが無くても出る)
- `org-project -c` : 内容だけ出力する

注意:

- カレントディレクトリが git リポジトリの中である必要がある。
  worktree ではメインリポジトリの org に解決される。
- 対応する org ファイルが無いと `-p` 以外は終了コード 1 になる。
- ノートを更新するときは `org-project -p` でパスを得て、そのファイルを編集する。
  ユーザーが頼んでいないのに org ファイルを書き換えない。
