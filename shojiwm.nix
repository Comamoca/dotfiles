# ShojiWM (https://github.com/bea4dev/ShojiWM) を niri と並ぶ別セッションとして入れる。
#
# - コンポジタ本体 / xdg-desktop-portal-shojiwm / CAP_SYS_NICE 付きラッパー /
#   ポータル設定 (shojiwm-portals.conf) は上流の NixOS モジュール
#   (programs.shojiwm) に任せる。
# - 上流のセッション ("ShojiWM") は graphical-session.target を起動しない。
#   このマシンは Linger=yes なので、ログアウト後も user manager が残り、
#   target を止めないと古い WAYLAND_DISPLAY を持ったままになる。そこで
#   target の起動と停止を挟んだ "ShojiWM (systemd)" セッションを別に足す。
#   起動は ShojiWM の設定 (config/shojiwm/src/index.tsx) から
#   `systemctl --user start shojiwm-session.target` で行い
#   (アクティベーション環境が渡った後に起動するため)、停止はこのスクリプトが
#   コンポジタの終了後に行う。shojiwm-session.target は home.nix で定義する。
# - シェルは niri と同じ DMS (home.nix の dms.service、graphical-session.target から
#   起動)。DMS は ShojiWM を認識しないので、設定が DMS_FORCE_EXTWS=1 を渡して
#   ext-workspace でワークスペースを表示させる。
# - 設定は ~/.config/shojiwm (= リポジトリの config/shojiwm/、home.nix の
#   out-of-store symlink)。initConfig は src/index.tsx が既にあれば中身を残し、
#   node_modules/shoji_wm・package.json・tsconfig.json だけを毎回作り直す。
#   symlink より先に initConfig が走ると実ディレクトリができて home-manager の
#   リンクと衝突するので、home-manager switch でリンクを作ってから有効にした。
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  # ShojiWM が systemd / D-Bus のアクティベーション環境へ渡す変数
  # (src/shojiwm_lib/src/activation_environment.rs の ACTIVATION_ENV_KEYS)。
  # セッション終了後に残すと、次の niri セッションまでの間に起動したユニットが
  # 存在しないディスプレイへつなぎに行く。
  activationEnvKeys = [
    "WAYLAND_DISPLAY"
    "DISPLAY"
    "SHOJIWM_SOCKET"
    "XDG_CURRENT_DESKTOP"
    "XDG_SESSION_DESKTOP"
    "XDG_SESSION_TYPE"
    "DESKTOP_SESSION"
    "XDG_MENU_PREFIX"
    # config/shojiwm/src/index.tsx の systemd-session が渡すセッションの識別子。
    # 残すと次のセッションの DMS が前のセッションを loginctl で操作してしまう
    # (shojiwm.nix のログアウトの項を参照)。XDG_SEAT_PATH は seat0 で変わらないが、
    # XDG_SESSION_ID / XDG_SESSION_PATH / XDG_VTNR と一緒に消しておく。
    "XDG_SESSION_ID"
    "XDG_SESSION_PATH"
    "XDG_SEAT"
    "XDG_SEAT_PATH"
    "XDG_VTNR"
    "XDG_SESSION_CLASS"
    # config/shojiwm/src/index.tsx の COMPOSITOR.env.apply + publish が渡すもの。
    # niri セッションの systemd 環境には無いので、残さない。XCURSOR_THEME /
    # XCURSOR_SIZE は niri と同じ値なので消さない。
    "QT_QPA_PLATFORM"
    "QT_QPA_PLATFORMTHEME"
    "ELECTRON_OZONE_PLATFORM_HINT"
    # DMS を ext-workspace で動かすための変数。niri では DMS は niri の IPC を
    # 使うので、残さない。
    "DMS_FORCE_EXTWS"
  ];

  sessionScript = pkgs.writeShellScript "shojiwm-systemd-session" ''
    systemctl=${pkgs.systemd}/bin/systemctl

    # niri が異常終了して NIRI_SOCKET が残っていると、ConditionEnvironment=NIRI_SOCKET
    # で niri 専用にしてあるユニット (niri-scratchpad-daemon) が起動してしまい、
    # DMS も niri の IPC を探しに行く。
    "$systemctl" --user unset-environment NIRI_SOCKET
    # 前回の ShojiWM / niri セッションの target が残っていれば止めておく。
    "$systemctl" --user stop shojiwm-session.target

    # 上流モジュールが入れる shojiwm-session は、CAP_SYS_NICE 付きラッパー
    # (/run/wrappers/bin/shoji_wm-nice) を起動し、特権付き起動で落ちる
    # LD_LIBRARY_PATH などを SHOJI_RESTORE_ENV_* で引き継ぐ。exec しないのは、
    # 終了後の後始末をこのスクリプトで行うため。
    /run/current-system/sw/bin/shojiwm-session "$@"
    status=$?

    "$systemctl" --user stop shojiwm-session.target
    "$systemctl" --user unset-environment ${lib.concatStringsSep " " activationEnvKeys}
    exit "$status"
  '';

  systemdSession =
    pkgs.runCommand "shojiwm-systemd-session"
      {
        passthru.providedSessions = [ "shojiwm-systemd" ];
      }
      ''
        install -Dm644 /dev/stdin "$out/share/wayland-sessions/shojiwm-systemd.desktop" <<EOF
        [Desktop Entry]
        Name=ShojiWM (systemd)
        Comment=ShojiWM with graphical-session.target (DMS)
        Exec=${sessionScript}
        Type=Application
        DesktopNames=ShojiWM
        EOF
      '';
in
{
  imports = [ inputs.shojiwm.nixosModules.default ];

  programs.shojiwm = {
    enable = true;
    # タブレット (zwp_tablet_v2) 対応のパッチを当てたパッケージ。
    # 上流が対応したら pkgs/shojiwm を外して既定に戻す。
    package = pkgs.callPackage ./pkgs/shojiwm { inherit inputs; };
    # capSysNice / portal.enable / portal.gtkFallback は既定 (true) のまま。
    initConfig = {
      enable = true;
      users = [ "coma" ];
    };
  };

  services.displayManager.sessionPackages = [ systemdSession ];
}
