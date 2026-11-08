{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  unzip,
}:

# CLIProxyAPI 用 native Go プラグイン。
# OpenCode Go (https://opencode.ai/zen/go) を単一 provider (opencode-go/*) として
# 公開する。詳細は https://github.com/massiveits/opencode-go-cliproxyapi
#
# 上流リリースの linux_arm64 zip (`opencode-go-cliproxyapi.so`) を pin する。
# CLIProxyAPI は `plugins/<GOOS>/<GOARCH>/opencode-go-cliproxyapi.so` (または
# `plugins/` 直下) を探すので、systemd unit 側でこのパッケージから
# StateDirectory 配下に symlink する。
let
  version = "0.2.2";
  sha256 = "sha256-KoqahFfDRKwmyGiBRjSYJpznGMPXZa97hOLXBEnjHAk=";
in
stdenv.mkDerivation {
  pname = "opencode-go-cliproxyapi";
  inherit version;

  src = fetchurl {
    url = "https://github.com/massiveits/opencode-go-cliproxyapi/releases/download/v${version}/opencode-go-cliproxyapi_${version}_linux_arm64.zip";
    inherit sha256;
  };

  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    unzip
  ];
  buildInputs = [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm555 opencode-go-cliproxyapi.so \
      "$out/lib/cliproxyapi/linux/arm64/opencode-go-cliproxyapi.so"
    runHook postInstall
  '';

  meta = {
    description = "CLIProxyAPI plugin exposing OpenCode Go plans as a single provider";
    homepage = "https://github.com/massiveits/opencode-go-cliproxyapi";
    license = lib.licenses.mit;
    platforms = [ "aarch64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
