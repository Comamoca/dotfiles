---
name: dotfiles-shojiwm
description: Comamoca/dotfiles の ShojiWM セッション (config/shojiwm/、shojiwm.nix、pkgs/shojiwm/) を触る前、または shoji_wm を起動する前に読む。キーバインド、オーバービュー、systemd 連携、入れ子での安全な試し方、タブレットのパッチ、ログアウトできない・画面全体が固まる・X11 と Wayland の間でコピペできないときの調べ方と復旧。
---

# ShojiWM セッション

- 構成: `shojiwm.nix`（`configuration.nix` から import）が上流の
  `inputs.shojiwm.nixosModules.default`（`programs.shojiwm`）を読み込む。設定は
  `config/shojiwm/`（`~/.config/shojiwm` へ out-of-store symlink、home.nix）。
  上流の既定の設定（`packages/config`）をコピーして、出力・入力・キー・起動
  プロセスをこのマシン向けに書き換えてある（`src/index.tsx` 冒頭のコメント）。
  編集は `Super+Shift+R`（または `shoji_wm --reload`）で反映され、switch は不要。
- シェルは niri と同じ DMS（`dms.service`、graphical-session.target から起動）。
  shoji-bar-4 は 2026-12-24 にやめて flake input も外した。DMS は ShojiWM を
  コンポジタとして認識しない（`CompositorService: No compositor detected`）ので、
  `index.tsx` の `systemd-session` が `DMS_FORCE_EXTWS=1` を systemd の環境に渡し、
  ext-workspace（`COMPOSITOR.workspace.configure`）でワークスペースを表示させる。
  セッションスクリプトが終了時にこの変数も消す（niri では DMS は niri の IPC を使う）。
- **DMS からのログアウトは `loginctl.terminate` に落ちる**（ShojiWM を認識しないため）。
  DMS の Go 側 loginctl マネージャは起動時に `XDG_SESSION_ID` からセッションを
  解決し、journal に `loginctl: using XDG_SESSION_ID=N` を出す。niri-session は
  `systemctl --user import-environment` でログインマネージャの環境を丸ごと
  取り込むので、user manager には前の niri セッションの `XDG_SESSION_ID` /
  `XDG_SESSION_PATH` / `XDG_VTNR` が残っている。ShojiWM の `systemd-session` は
  これら（`XDG_SESSION_ID` `XDG_SESSION_PATH` `XDG_SEAT` `XDG_SEAT_PATH`
  `XDG_VTNR` `XDG_SESSION_CLASS`）も `dbus-update-activation-environment --systemd`
  で渡し、セッションスクリプトが終了時に unset する。これを忘れると DMS は古い
  （すでに closing の）セッションを終了しに行き、ログアウトボタンが効かない
  （2026-12-26 実測: `XDG_SESSION_ID=9` のまま active な session 15 を
  終了できなかった）。既存セッションで手当てするときは
  `systemctl --user set-environment XDG_SESSION_ID=<active> ...` してから
  `systemctl --user restart dms.service`。確認は journal の
  `loginctl: using XDG_SESSION_ID=` と `loginctl list-sessions` の Active な
  ShojiWM セッション ID を見比べる。
- キーバインドは niri と同じ（`src/niri-binds.ts`、niri のアクション名ごとに
  対応を書いてある）。タイルは niri 風の横スクロールで、カラムへの縦積み
  （consume / expel、focus/move-window-up/down、高さの比率）は
  `src/window-manager.ts` の "dotfiles: niri 風カラム" に足した（上流に無い）。
  ワークスペースは最初からタイル（`Workspace.isTiled = true`、`Super+S` で
  上流のフローティングモード）。ホットリロードは前の状態を引き継ぐので、
  フローティングで保存されたワークスペースはフローティングのまま戻る。
  上流の `window-manager.ts` を取り込み直すときは `dotfiles:` の箇所を移植する。
- `Print` は DMS の screenshot UI（`dms screenshot`、既定は region 選択）を開く。
  ShojiWM は wlr-screencopy と wlr-layer-shell を持つので動く（2026-12-30 実測。
  選択レイヤーは `keyboard_interactivity=exclusive` で開き、Escape で取り消せる）。
  保存先・クリップボード・通知は DMS の設定（既定は
  `~/Pictures/Screenshots` とクリップボード）に従う。`Alt+Print`
  （niri の screenshot-window）は `dms screenshot window` が Hyprland / Mango /
  niri 専用で `window capture requires Hyprland, Mango, or niri` になるので、
  フォーカス中の窓の矩形を grim で撮る（`src/niri-binds.ts` の
  screenshot-window）。
- オーバービュー (niri と同じく全ワークスペースを縦に並べて引いた視点) は
  上流の既定の設定に含まれている。`src/overview.tsx` の `createOverview` を
  `index.tsx` が `COMPOSITOR.rendering.composition` の最初に見る
  (`OVERVIEW.compose(output) ?? WINDOW_SWITCHER.compose(output) ?? ...`)。
  上流のキーは `Super+O` だが、このマシンの niri は `Mod+O` を scratchpad に
  使っているので `Super+Shift+O` にしてある (`niri-binds.ts`)。4 本指スワイプ
  でも開く。窓を選んで `Return` / クリックで移動、`Escape` / もう一度
  `Super+Shift+O` / 窓の外をクリックで元の場所へ戻る。操作一覧は上流の
  `docs/docs/configuration/default-config.md` の Overview。
  検証はコントロールソケットのキー注入が使える:
  `shoji_wm --key "Super+Shift+O"` (入れ子なら `SHOJIWM_SOCKET` を入れ子の
  ソケット `/run/user/1000/shojiwm.wayland-2.sock` に向ける)。`--key` の
  1 文字キーは大文字だと `resolve_chord` が Shift を足すので、Shift 無しの
  バインドを試すときは小文字で書く (`Super+M` ではなく `Super+m`)。
  入れ子は実デスクトップに窓が出て、実際のマウス操作も拾ってしまう。画面に
  触れずに試すには、ヘッドレスの cage の中で入れ子を動かす
  (`WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 cage -- <スクリプト>`)。
  ポインタは入れ子の `WAYLAND_DISPLAY` に向けた `wlrctl pointer move <dx> <dy>`
  で動かせる。開閉はログの `input grab started` / `ended` で分かる。
- ホットコーナー: カーソルを画面の左上の角 (1px) に当てるとオーバービューが
  開き、もう一度当てると閉じる (niri の既定と同じ)。`overview.tsx` の
  `bindHotCorner` (`dotfiles:` の箇所、上流に無い) を `index.tsx` が呼ぶ。
  開くときは ShojiWM の `COMPOSITOR.pointer.bindHotCorner` を使うが、入力グラブ中
  (= オーバービュー表示中) はコンポジタが領域を判定しないので、閉じる側は
  `onPointerMotion` で判定している。全画面の窓の上とボタンを押している間は
  開かない。niri と違い、ドラッグ＆ドロップ中も開かない。
- オーバービューの窓の間隔は `overview.tsx` の `COLUMN_GAP` (横、画面幅に対する割合) と
  `STACK_GAP` (縦積み、画面上の px) で決める (`dotfiles:` の箇所)。
  タイルの隙間 (`TILE_GAP`) の縮小分に足す値で、
  ズームに応じて 0 になるので、閉じた後の実際の配置は変わらない。
  縦積みのカラムは、隣のワークスペースに届かないよう `STACK_GAP` を窓の数で分け合う。
  フローティングの窓は動かさない。
- オーバービューのワークスペースの外側には、画面に固定した壁紙をぼかして出す
  (`overview.tsx` の `blurredWallpaper`、`dotfiles:` の箇所、上流は単色)。
  ぼかしの強さと暗さは `BACKDROP` の `halvings` (1 増やすと倍ぼける) と `dim`。
  合成 API にはぼかしが無いので、壁紙のテクスチャを半分ずつ縮めてから戻している。
  端には反対側の色が回り込むので、`BACKDROP_BLEED` ぶん画面の外へはみ出させる。
  テクスチャは 1 つの合成で 64 枚までなので、`MAX_WINDOWS` をその分減らしてある。
- `Super+Shift+R`（リロード）と `Super+Shift+Q`（終了）は ShojiWM 本体が持つ
  キーで上書きできない。niri の `Mod+Shift+R`（switch-preset-window-height）は
  使えない。
- 入力イベントの外（IPC、タイマー、`await` の後）からの `window.focus()` は、
  ShojiWM のフォーカス横取り防止で拒否されることがある。ユーザーが選んだ窓には
  `focusOnRequest()` を使う（`niri-binds.ts` の Mod+W）。
- SDDM には「ShojiWM」（上流）と「ShojiWM (systemd)」（自前）の 2 つが出る。
  **使うのは「ShojiWM (systemd)」**。上流のセッションは
  `graphical-session.target` を起動も停止もしない。このマシンは `Linger=yes`
  なので、停止しないと user manager に古い `WAYLAND_DISPLAY` が残る。
- systemd 連携: `config/shojiwm/src/index.tsx` の `systemd-session` が
  アクティベーション環境（セッション識別子の `XDG_SESSION_ID` 等を含む）を
  渡してから `shojiwm-session.target`（home.nix、`BindsTo=graphical-session.target`）
  を start する。セッションスクリプト（`shojiwm.nix` の
  `shojiwm-systemd-session`）がコンポジタ終了後に target を stop し、ShojiWM が
  publish した変数（`activationEnvKeys`）を unset する。
- `niri-scratchpad-daemon.service` は `ConditionEnvironment=NIRI_SOCKET` で
  niri 専用にしてある。graphical-session.target 配下に niri 専用ユニットを
  足すときも同じ条件を付ける。
- **エージェントのシェルから `shoji_wm` を素で起動しない**（`--help` も
  コンポジタを起動する）。niri の上では入れ子（winit）で立ち上がり、実際の設定の
  起動プロセスが走る。古いビルドはさらに systemd のアクティベーション環境を
  入れ子の `WAYLAND_DISPLAY=wayland-2` / `XDG_CURRENT_DESKTOP=ShojiWM` で
  上書きした（2026-12-23 実測、手で niri の値に戻した）。今のビルドは入れ子だと
  `SHOJI_PUBLISH_ACTIVATION_ENV=off` を自分で入れて publish を止め、
  `index.tsx` はこの値を見てセッション用のプロセス（target の start、
  wlsunset）を起動しない。入れ子で試すときは次のように明示する。

  ```sh
  env -u SHOJIWM_SOCKET SHOJI_PUBLISH_ACTIVATION_ENV=off \
    HOME=/tmp/shoji-nested XDG_CONFIG_HOME=$HOME/.config XDG_STATE_HOME=/tmp/shoji-nested/state \
    timeout -s INT 20 shoji_wm --config ~/.config/shojiwm/src/index.tsx
  ```

  設定の読み込み失敗はログ（`$XDG_STATE_HOME/shoji_wm/logs/latest.log`）に
  `failed to preload TypeScript config` として出る。終了後は
  `/run/user/1000/{wayland-2,wayland-2.lock,shojiwm.wayland-2.sock,shojiwm-wayland-2.sock}`
  が残ることがある。`fuser` で誰も使っていないことを確かめてから消す。
  入れ子のときだけ IPC（`$XDG_RUNTIME_DIR/shojiwm-wayland-N.sock`、1 行 JSON）に
  `debug.windows`（窓の rect）、`debug.action {name, args}`（HybridWindowManager
  のメソッドを呼ぶ）、`debug.focus {appId}`（`focusOnRequest()`）が生える。
  キーを送らずに `niri-binds.ts` の操作を検証できる。入れ子の窓は IPC からの
  `focus()` が拒否されるので、先に `debug.focus` で全部の窓を「使った」扱いにする。
  ホットリロード後の入れ子では、描画し直すまで窓が WM に戻らないことがある
  （検証は入れ子を起動し直してから）。
- 型検査: `node_modules/shoji_wm`（activation が張るストアへのリンク、gitignore 済み）
  がある状態で、`tsc` を `jsx: react-jsx` / `jsxImportSource: shoji_wm` /
  `lib: [ES2022, DOM]` で `src/index.tsx` に掛ける（`nix run nixpkgs#typescript`）。
- 更新: 上流は 1 日に何度もコミットされる。`nix flake update shojiwm`
  で意図して上げ、ShojiWM (systemd) セッションで確認する。ビルドは nixbuild.net
  でも 30 分前後かかる（キャッシュなし、2026-12-23 実測）。
- **タブレット（Wacom Intuos S）は上流 ShojiWM では動かない**（2026-12-26 実測）。
  カーネル側は正常（`wacom` ドライバが `Wacom Intuos S Pen` =
  `/dev/input/eventN` と `Wacom Intuos S Pad` を作る）が、
  `src/shojiwm_lib/src/input.rs` の `process_input_event_inner` が
  `Keyboard` / `Pointer*` / `Gesture*` / `DeviceAdded` / `SwitchToggle` だけを
  match し、`_ => {}` で `TabletToolProximity` / `TabletToolAxis` /
  `TabletToolTip` / `TabletToolButton` を捨てる。`TabletSeatHandler` は
  実装してあるが seat にイベントが渡らず、`TabletManagerState` も作っていない
  ので `zwp_tablet_v2` の global 自体が出ていない。flake.lock の `2e04dd5` と
  上流 main の時点でも未対応。
- そのためこのリポジトリでは `pkgs/shojiwm/tablet-input.patch` を当てた
  パッケージを `shojiwm.nix` の `programs.shojiwm.package` で使っている。
  パッチは (1) `TabletManagerState::new` の登録、(2) `DeviceAdded` /
  `DeviceRemoved` での `add_wp_tablet` / `remove_tablet`、(3)
  `TabletToolProximity` / `Axis` / `Tip` / `Button` の seat への配送、(4)
  座標変換と pointer 追従（カーソルと XWayland 用）、(5) ペン先の tip を
  `BTN_LEFT` の `wl_pointer` button としても配送（押したウィンドウへ
  キーボードフォーカスも移す）。ペンの座標は全画面の
  `output_layout_bounds` ではなく**カーソルが今ある出力 1 枚**に割り当てるので、
  ペンを当ててもカーソルとフォーカスは別の画面へ移らない（出力の移動はマウスで行う）。
  描いている間は始めた出力とウィンドウに留まり、またいだ窓へフォーカスは移らない。
  画面ロックと入力グラブ（オーバービューなど）はストロークを終わらせ、その間の
  ペンは窓に届かない（グラブ中のタップは config の `onPointerButton` に届く）。
- パッチの元は ShojiWM の `feat/tablet-input` ブランチ。パッチを直接書き換えず、
  ブランチを直して `git diff d869cda -- src/shojiwm_lib/src` を flake.lock の rev に
  当て直して作る。ブランチには回帰テスト（`src/shojiwm_rs/tests/tablet_*.rs`）がある。Quint の
  モデルは PR に含めず手元だけに置く（`specs/quint/`、`check.sh` で検査）。
  `pkgs/shojiwm/default.nix` は上流 `nix/package.nix` の結果に
  `overrideAttrs` でパッチを足すだけで、`.override` を保つ（上流モジュールの
  `xwayland` 上書きが通る）。ビルドは nixbuild.net で 15 分。
  上流が対応したら `programs.shojiwm.package` の行と `pkgs/shojiwm/` を消す。
  制限: tablet pad (`zwp_tablet_pad_v2`) は smithay 0.7 に pad イベント型が無いので
  未対応（ExpressKeys は input-remapper 経由のまま）。
  (5) が無いと、Qt (Krita) はキャンバスの描画 (`QTabletEvent`) にしか反応せず、
  レイヤードッカーの `+` やメニューのクリックは `wl_pointer` の button を待つので
  何も起きない（描けるのにボタンだけ押せない状態になる）。

## 画面全体が固まったとき（2026-12-28 実測）

- 2026-12-28 20 時ごろ、ShojiWM のメインスレッドが止まり、描画も入力も新規の
  Wayland 接続も受け付けなくなった。稼働中の版（`2e04dd5`）には、ポップアップの
  グラブが終わるときに `focus_changed` がポインタの mutex を二重に取って固まる
  バグがある（上流 PR #252）。`kill -ABRT` で残した coredump のスタックで確認済み:
  `tablet_pointer_motion` → `PointerHandle::motion` → `PopupPointerGrab::unset` →
  `focus_changed` → `PointerHandle::current_location` の mutex 待ち。ペンの移動で
  起きたが、マウスの移動でも同じ経路を通る。
- 修正は `pkgs/shojiwm/popup-ungrab-deadlock.patch` で当てている。`shojiwm` の
  input を `05edb9a1` 以降に上げたら、パッチと `pkgs/shojiwm/default.nix` の行を消す。
- 見分け方: SSH で入り、`/proc/<pid>/status` の `voluntary_ctxt_switches` を
  数秒おきに 2 回読む。増えなければコンポジタが止まっている。`grim` も返ってこない。
  Krita などのアプリは生きているので、アプリ側の故障と間違えない。
- 復旧: 自然には戻らない。`kill -ABRT <pid>` でセッションを終わらせると SDDM に戻る
  （セッション内のアプリは閉じる）。スタックは `coredumpctl info <pid>` で見る。
  このとき `shojiwm-systemd-session` の後始末は走らなかったので、次のログイン前に
  `shojiwm-session.target` の stop と、`shojiwm.nix` の `activationEnvKeys` の
  `unset-environment` を手で行う。
  Krita は固まった後も自動保存を続けるので、先に `.<名前>.kra-autosave.kra` を
  コピーしておく。

## クリップボード（2026-12-28 実測）

- Wayland 同士のコピー＆ペーストは動く。`wl-copy` で入れた内容を Firefox に
  貼れるし、Firefox でコピーした内容も `wl-paste` で読める。
- **X11 ⇔ Wayland の橋渡しは両方向とも動かない。** `xsel -ib` で X11 の
  CLIPBOARD に入れた内容は `wl-paste` に出てこないし、`wl-copy` で入れた
  内容は `xsel -ob` に出てこない。X11 のアプリ（Wine の honto ビューアなど）と
  Firefox の間でコピペすると何も貼れない。
- 原因は埋め込みの xwayland-satellite（`bea4dev/xwayland-satellite`、
  `src/server/selection.rs`）。Wayland の selection を張る `set_selection` は
  smithay 側が「キーボードフォーカスを持っているクライアント」しか通さない
  （`src/wayland/selection/data_device/device.rs` の
  `client_of_object_has_focus`）が、satellite は自分の窓（X11 窓の surface）が
  フォーカスされたときにしか serial を持てず、Wayland の窓がフォーカスの間は
  拒否される。逆方向（Wayland → X11）も、satellite が持つ offer が
  フォーカス前提のため同じく動かない。
- 調べるときは `WAYLAND_DEBUG=1` で Firefox 側を見ると
  `wl_data_device.selection` は届いている（compositor 側は正常）ので、
  X11 の入力が来ていないことを先に疑う。
- セッション開始直後は `wl-clip-persist` が wayland socket より先に起動して
  `start-limit-hit` で死ぬ（`home.nix` で `RestartSec` と `StartLimitBurst` を
  足してある）。死んでいるとソースのアプリが終了した時点でクリップボードが消える。
