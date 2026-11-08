{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:

# CLIProxyAPI (https://github.com/router-for-me/CLIProxyAPI) — AI CLI
# サブスクリプションを OpenAI / Anthropic 互換 API として提供するプロキシ。
#
# nixpkgs に入っていないため、上流リリースの aarch64 Linux バイナリ (CGO 有効 =
# dynamic plugin 対応ビルド, GLIBC 2.17 baseline) を pin する。
# プラグイン (opencode-go など) を使うには必ず `_no-plugin` でない方の
# アセットを使うこと。
let
  version = "8.0.57";
  sha256 = "sha256-YuwInnFK+IaxUuXq+QEKql/rF7KpZNF7M4sDMW7SIUQ=";
in
stdenv.mkDerivation {
  pname = "cliproxyapi";
  inherit version;

  src = fetchurl {
    url = "https://github.com/router-for-me/CLIProxyAPI/releases/download/v${version}/CLIProxyAPI_${version}_linux_aarch64.tar.gz";
    inherit sha256;
  };

  sourceRoot = ".";

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 cli-proxy-api "$out/bin/cliproxyapi"
    install -Dm644 config.example.yaml "$out/share/cliproxyapi/config.example.yaml"
    runHook postInstall
  '';

  meta = {
    description = "OpenAI/Anthropic/Gemini compatible API proxy for AI CLI subscriptions";
    homepage = "https://github.com/router-for-me/CLIProxyAPI";
    license = lib.licenses.mit;
    mainProgram = "cliproxyapi";
    platforms = [ "aarch64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
