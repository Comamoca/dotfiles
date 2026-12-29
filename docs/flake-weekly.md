# flake-weekly: 週次の flake 更新、ビルド、Cachix への push

`flake-weekly.timer` (systemd user、`flake-weekly.nix`) が毎週土曜 4:00 に
`bin/scripts/flake-weekly/flake-weekly` を起動する。電源が切れていた場合は、
次の起動後に実行する。

## 処理の流れ

1. `shojiwm` 以外の flake input を更新し、結果を
   `~/.local/state/flake-weekly/flake.lock` に書く。
2. その lock で `nixosConfigurations.NixOS` と `homeConfigurations.Home` をビルドする。
   作業ツリーの未コミットの変更もビルドに入る。
3. 自前でビルドしたパスを `comamoca.cachix.org` に push する。片方のビルドが
   失敗しても、成功した側は push する。
4. 両方のビルドが成功したら、作業ツリーの `flake.lock` を更新する。
   コミットと switch は行わない。

`shojiwm` を外しているのは、このリポジトリのパッチが特定の rev に依存しており、
更新後にセッションでの動作確認が必要なため。

## 初回の準備

Cachix の `comamoca` キャッシュの設定画面で Write 権限のトークンを発行し、
次のファイルに保存する。

```sh
install -m 600 /dev/stdin ~/.config/cachix/comamoca.token
# トークンを貼り付けて Enter、Ctrl+D
```

`~/.config/cachix/cachix.dhall` のトークンは `comamoca-lython` 用で、`comamoca` には
書き込めない (403)。別のファイルに分けてあるので、`cachix authtoken` で上書きしない。

## push しないもの

`comamoca` は公開キャッシュなので、次のパスは push しない。

- 再配布できない unfree パッケージ (Chrome、Slack など) と、それを参照するパス
- 個人設定やアカウント情報のパス (`hm_*`、`home-manager-files`、`users-groups.json` など)
- 画像・音声・動画 (ジャケット写真、壁紙など) と、それを参照するパス
- `fetchurl` や `fetchGit` で取得しただけのファイル。push する大きいパスから
  参照されているものは一緒に送られる
- 64 KiB 未満のパス。push する大きいパスから参照されているものは一緒に送られる

unfree パッケージは評価時に自動で集める。ただし、独自の nixpkgs を使う flake input の
パッケージと、ライセンスを書いていない自作パッケージは検出できない。該当するものを
追加したときは、スクリプトの `deny_re` に名前を足す。

`cachix` コマンドには、push したパスを消す機能が無い (1.12.1)。追加したパッケージが
公開してよいものか迷うときは、先に `--dry-run` で対象を確認する。

構成のトップレベルは push されないが、部品から組み立てるだけなので時間はかからない。

## 操作

```sh
systemctl --user start flake-weekly          # すぐに実行する
journalctl --user -u flake-weekly -f         # ログを見る
flake-weekly --no-update --dry-run           # push の対象だけを確認する
```

`--dry-run` は対象を `~/.local/state/flake-weekly/push-list.txt` に、除外したパスを
`denied.txt` に書く。

失敗するとデスクトップ通知が出る。ビルドが失敗した週は `flake.lock` を変更しない。
更新前の lock は `~/.local/state/flake-weekly/flake.lock.previous` に残る。

スクリプトを変更したら `bin/scripts/flake-weekly/test` を実行する。ビルドや push は行わず、
選別と失敗時の動作だけを検査する。
