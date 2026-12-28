# honto (Windows 版ビューアを Wine で動かす)

`packages/gui-apps.nix` から home-manager に入る。コマンドは `honto`。

| 場所                                | 中身                                               |
| ----------------------------------- | -------------------------------------------------- |
| `/nix/store/...-honto-app-*/app`    | アプリ本体。prefix からは symlink で見せる         |
| `~/.local/share/honto/prefix`       | Wine の prefix。本とログイン情報もここに入る       |
| `~/.local/share/honto/prefix-ready` | 準備が終わった印。中身は prefix を作った Wine の版 |
| `~/.local/share/honto/setup.log`    | 初回準備のログ                                     |

`~/.local/share/honto` を消すと、ダウンロードした本とログイン情報も消える。
honto は 1 アカウント 5 台までなので、作り直すと別の端末として数えられる
可能性がある。`prefix-ready` だけを消すと、次の起動で prefix を作り直す。本の
データがある prefix は `prefix.bak-<日時>` に退避される。

## 更新

配布 URL に版番号が無い。上流が新しい版に差し替えると `src` の hash が
合わなくなる。

1. <https://honto.jp/ebook/dlinfo.html> で Windows 版の版番号を確認する。
2. `package.nix` の `version` と `src` の `hash` を書き換える。 hash は
   `nix store prefetch-file https://dl.honto.jp/pcapp/honto_setup.exe` で得る。
3. `home-manager switch --flake .#Home --impure` を実行する。

`version` が MSI の版と違うとビルドが止まる。アプリ内の更新機能は使わない
(本体が読み取り専用の Nix ストアにあるため)。

## Wine での制約

- Wine 付属の Mono では起動しない (エラー 90010009)。初回起動時に .NET Framework
  4.8 を入れるので 5 分ほどかかる。先に済ませるには `honto --setup`。
- フォントはメイリオと MS ゴシック系を BIZ UD ゴシック、MS 明朝系を IPAex 明朝に
  置き換えている (`honto.reg`)。

## 入力を受け付けなくなったとき

honto のメッセージ (ログイン失敗など) は親の窓より小さいモーダルで、閉じるまで
親は入力を受け付けない。親の真後ろに隠れると固まったように見える。
ShojiWM では `config/shojiwm/src/window-manager.ts` の `raiseWithTransients` が、
親にフォーカスが移ったときに子のダイアログを前に出す。隠れているかどうかは
`xprop -root _NET_CLIENT_LIST_STACKING` (後ろほど手前) で分かる。

## 窓の左上だけ表示されて残りが黒いとき

honto は角丸のために窓を切り抜いている (`SetWindowRgn`)。Wine 11.0 の既定の描画
では、窓の大きさが変わっても X 側の切り抜きが古い大きさ (1024x700) のまま残る。
`honto.reg` の `ClientSideGraphics=N` で避けている。Wine を上げたときに外せるかは、
この値を消してから本棚を大きなタイルや最大化にして確かめる。
切り抜きの大きさは `xwininfo -shape` で分かる。
