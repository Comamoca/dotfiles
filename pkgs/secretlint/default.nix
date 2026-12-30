{ pkgs }:
let
  generated = import ../../_sources/generated.nix;
  sources = generated {
    inherit (pkgs)
      fetchurl
      fetchgit
      fetchFromGitHub
      dockerTools
      ;
  };

  # upstream の GitHub Release が配布する bun compile 済みの単一バイナリを使う。
  # ソースは pnpm モノレポで、ルールプリセット込みのビルドを Nix で再現するより
  # 公式バイナリの方が単純。
  sourceBySystem = {
    x86_64-linux = sources.secretlint-linux-x64;
    aarch64-linux = sources.secretlint-linux-arm64;
  };

  system = pkgs.stdenv.hostPlatform.system;
  source =
    sourceBySystem.${system} or (throw "secretlint: upstream publishes no prebuilt binary for ${system}");
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "secretlint";
  inherit (source) version src;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # bun compile のバイナリは末尾 (.bun セクション) にバンドルを持つ。strip すると壊れる。
  dontStrip = true;

  nativeBuildInputs = [ pkgs.autoPatchelfHook ];
  buildInputs = [ pkgs.stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/secretlint
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/secretlint --version
    runHook postInstallCheck
  '';

  meta = with pkgs.lib; {
    description = "Pluggable linting tool to prevent committing credentials";
    homepage = "https://github.com/secretlint/secretlint";
    license = licenses.mit;
    mainProgram = "secretlint";
    platforms = attrNames sourceBySystem;
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
  };
}
