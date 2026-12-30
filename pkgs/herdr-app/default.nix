{ pkgs }:

# herdr-app: herdr のデスクトップアプリ (herdr-core が動かすターミナルを並べる窓)。
# https://github.com/herdrdev/herdr-app
#
# flake を提供しておらず、ソースビルドは vendor の ghostty (Zig) を含むので、
# 公式リリースのバイナリを取り込む。herdr-core と違い動的リンクなので
# autoPatchelf で libxcb / libxkbcommon を解決し、dlopen されるもの
# (Wayland, EGL, Vulkan, xkbcommon-x11) は LD_LIBRARY_PATH で渡す。
# 更新時は https://releases.herdr.dev/app/latest.json の version と
# 各 target の sha256 (hex → `nix hash convert --to sri`) を揃える。
#
# アプリ内アップデートは Nix store を書き換えられないので
# HERDR_APP_NO_UPDATE=1 で止め、更新はこのファイルの version / hash を上げて行う。
let
  version = "0.1.21";

  targets = {
    x86_64-linux = {
      target = "linux-x86_64";
      hash = "sha256-vNUFWyMJJozdnn+ktt36Pjq8XG/7Ez3L5hzqRKSlHTU=";
    };
    aarch64-linux = {
      target = "linux-aarch64";
      hash = "sha256-z19gdynL0qZxQs7q37CAbO8HxzZ+TofcOADlPvuLv6I=";
    };
  };

  system = pkgs.stdenv.hostPlatform.system;
  t = targets.${system} or (throw "herdr-app: unsupported system ${system}");

  runtimeLibs = with pkgs; [
    wayland
    libxkbcommon
    libxcb
    libGL
    vulkan-loader
  ];

  desktopItem = pkgs.makeDesktopItem {
    name = "herdr-app";
    desktopName = "Herdr";
    comment = "Terminals and coding agents that keep running";
    exec = "herdr-app";
    icon = "herdr-app";
    categories = [ "Development" ];
    startupWMClass = "herdr-app";
  };
in
pkgs.stdenv.mkDerivation {
  pname = "herdr-app";
  inherit version;

  src = pkgs.fetchurl {
    url = "https://releases.herdr.dev/app/${version}/herdr-app-${t.target}.tar.gz";
    inherit (t) hash;
  };

  sourceRoot = "herdr-app";
  dontBuild = true;
  dontStrip = true;

  nativeBuildInputs = with pkgs; [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ pkgs.stdenv.cc.cc.lib ] ++ runtimeLibs;

  installPhase = ''
    runHook preInstall
    install -Dm755 herdr-app $out/libexec/herdr-app/herdr-app
    makeWrapper $out/libexec/herdr-app/herdr-app $out/bin/herdr-app \
      --prefix LD_LIBRARY_PATH : ${pkgs.lib.makeLibraryPath runtimeLibs} \
      --set HERDR_APP_NO_UPDATE 1
    install -Dm644 herdr-app.svg $out/share/icons/hicolor/scalable/apps/herdr-app.svg
    install -Dm644 ${desktopItem}/share/applications/herdr-app.desktop \
      $out/share/applications/herdr-app.desktop
    install -Dm644 LICENSE $out/share/licenses/herdr-app/LICENSE
    install -Dm644 THIRD-PARTY-NOTICES $out/share/licenses/herdr-app/THIRD-PARTY-NOTICES
    runHook postInstall
  '';

  meta = {
    description = "Desktop app for terminals and coding agents";
    homepage = "https://github.com/herdrdev/herdr-app";
    license = pkgs.lib.licenses.asl20;
    sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
    mainProgram = "herdr-app";
    platforms = builtins.attrNames targets;
  };
}
