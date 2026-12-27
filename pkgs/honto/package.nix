# honto ビューアアプリ (Windows 版) を Wine で動かすパッケージ。
#
# - アプリ本体はビルド時に setup.exe から取り出してストアに置き、Wine の prefix
#   からは symlink で見せる。MSI のインストーラは使わない (アンインストール処理が
#   ダウンロード済みの本の削除を尋ねるため、更新のたびに走らせたくない)。
# - Wine 付属の Mono では起動できない (.NET Remoting の ensureSecurity 付き IPC
#   が未実装で、エラー 90010009 になる)。そのため初回起動時に本物の .NET
#   Framework 4.8 を prefix に入れる。数分かかる。
# - 本・ログイン情報・prefix は $XDG_DATA_HOME/honto にあり、パッケージを
#   更新しても残る。
#
# 更新: 配布 URL に版番号が無いので、上流が差し替えると src の hash が合わなく
# なる。https://honto.jp/ebook/dlinfo.html の版番号を version に写し、hash を直す。
{
  lib,
  stdenvNoCC,
  fetchurl,
  writeShellApplication,
  makeDesktopItem,
  copyDesktopItems,
  python3,
  msitools,
  icoutils,
  coreutils,
  util-linux,
  libnotify,
  winetricks,
  wineWow64Packages,
  biz-ud-gothic,
  ipaexfont,
}:

let
  pname = "honto";
  version = "6.76.0";

  wine = wineWow64Packages.stableFull;

  app = stdenvNoCC.mkDerivation {
    pname = "honto-app";
    inherit version;

    src = fetchurl {
      name = "honto_setup-${version}.exe";
      url = "https://dl.honto.jp/pcapp/honto_setup.exe";
      hash = "sha256-141B1fCnjhpwF+aWNVPfq37LcrkHTwLpGQCX9WDAhJM=";
    };

    dontUnpack = true;
    # Windows のバイナリなので strip などの加工をしない
    dontFixup = true;
    preferLocalBuild = true;

    nativeBuildInputs = [
      python3
      msitools
      icoutils
    ];

    installPhase = ''
      runHook preInstall

      python3 ${./extract-issetupstream.py} "$src" setup
      # version の書き換え忘れをここで止める
      msiinfo export setup/honto.msi Property | tr -d '\r' \
        | grep -qxF "$(printf 'ProductVersion\t%s.0' ${version})"

      msiextract -C msi setup/honto.msi > /dev/null
      mkdir -p $out/app
      cp -r "msi/Program Files/[OP_PRODUCTNAME]/." $out/app/
      # MSI の条件 (1=0) で配置されないファイルは msiextract だと空で出る
      find $out/app -type f -empty -delete
      find $out/app -type d -empty -delete
      test -s $out/app/Bookshelf.exe

      icotool -x -o . $out/app/icon.ico
      for png in icon_*.png; do
        size=$(echo "$png" | sed -E 's/.*_([0-9]+x[0-9]+)x[0-9]+\.png/\1/')
        install -Dm644 "$png" "$out/share/icons/hicolor/$size/apps/honto.png"
      done

      runHook postInstall
    '';
  };

  dotnet40 = fetchurl {
    url = "https://download.microsoft.com/download/9/5/A/95A9616B-7A37-4AF6-BC36-D6EA96C8DAAE/dotNetFx40_Full_x86_x64.exe";
    hash = "sha256-ZeBkJY8uQYgWswT2Rv+eh68QHkyVUqsGS7dNKBw4ZZ8=";
  };
  dotnet48 = fetchurl {
    url = "https://download.visualstudio.microsoft.com/download/pr/7afca223-55d2-470a-8edc-6a1739ae3252/abd170b4b0ec15ad0222a809b761a036/ndp48-x86-x64-allos-enu.exe";
    hash = "sha256-lYidbePyBwwHeQrWzyAA0z2aG9/Go4FyWrgqscMU/VM=";
  };

  # アプリが指定するフォント (メイリオ、MS UI Gothic など) の代わり。
  # システムの Noto Sans CJK は可変フォントで、Wine では一番細い字形になる。
  fonts = [
    "${biz-ud-gothic}/share/fonts/truetype/BIZUDGothic-Regular.ttf"
    "${biz-ud-gothic}/share/fonts/truetype/BIZUDGothic-Bold.ttf"
    "${biz-ud-gothic}/share/fonts/truetype/BIZUDPGothic-Regular.ttf"
    "${biz-ud-gothic}/share/fonts/truetype/BIZUDPGothic-Bold.ttf"
    "${ipaexfont}/share/fonts/opentype/ipaexm.ttf"
  ];

  # regedit は UTF-8 の .reg を読めないので UTF-16 (BOM 付き) にする
  registry = stdenvNoCC.mkDerivation {
    name = "honto-${version}.reg";
    nativeBuildInputs = [ python3 ];
    preferLocalBuild = true;
    buildCommand = ''
      python3 - ${./honto.reg} "$out" <<'EOF'
      import pathlib, sys
      text = pathlib.Path(sys.argv[1]).read_text("utf-8").replace("@version@", "${version}")
      pathlib.Path(sys.argv[2]).write_text(text, "utf-16", newline="\r\n")
      EOF
    '';
  };

  launcher = writeShellApplication {
    name = "honto";
    runtimeInputs = [
      wine
      winetricks
      coreutils
      util-linux
      libnotify
    ];
    runtimeEnv = {
      HONTO_APP = "${app}/app";
      HONTO_REGISTRY = registry;
      HONTO_FONTS = lib.concatStringsSep ":" fonts;
      HONTO_DOTNET40 = dotnet40;
      HONTO_DOTNET48 = dotnet48;
      HONTO_WINE_VERSION = wine.version;
    };
    text = builtins.readFile ./honto.sh;
  };
in
stdenvNoCC.mkDerivation {
  inherit pname version;

  dontUnpack = true;
  nativeBuildInputs = [ copyDesktopItems ];

  desktopItems = [
    (makeDesktopItem {
      name = "honto";
      desktopName = "honto";
      genericName = "電子書籍ビューア";
      comment = "honto で購入した電子書籍を読む";
      exec = "honto %u";
      icon = "honto";
      categories = [
        "Office"
        "Viewer"
      ];
      # ストアのページから本のダウンロードをアプリに渡す URL
      mimeTypes = [ "x-scheme-handler/dnphntapp" ];
      startupWMClass = "bookshelf.exe";
    })
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/share
    ln -s ${lib.getExe launcher} $out/bin/honto
    ln -s ${app}/share/icons $out/share/icons
    runHook postInstall
  '';

  passthru = { inherit app launcher wine; };

  meta = {
    description = "honto e-book viewer for Windows, running on Wine";
    homepage = "https://honto.jp/ebook/dlinfo.html";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "honto";
    platforms = [ "x86_64-linux" ];
  };
}
