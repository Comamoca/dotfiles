{ pkgs }:

# herdr-core (`hc`): コーディングエージェント向けの、離れても生き続けるターミナル。
# https://github.com/herdrdev/herdr-core
#
# flake を提供しておらず、ソースビルドは vendor の ghostty (Zig) を含むので、
# 公式リリースの静的リンク済みバイナリ (static-pie) を取り込む。patchelf は不要。
# 更新時は https://releases.herdr.dev/core/latest.json の version と
# 各 target の sha256 (hex → `nix hash convert --to sri`) を揃える。
#
# `hc update` は自身を置き換えようとするが Nix store は書けないので、
# 更新はこのファイルの version / hash を上げて行う。
let
  version = "0.1.22";

  targets = {
    x86_64-linux = {
      target = "linux-x86_64";
      hash = "sha256-MFTsOZLOgMVxXXIcqp3O+mBWch0V3BE/R1CvznY7pd8=";
    };
    aarch64-linux = {
      target = "linux-aarch64";
      hash = "sha256-mHV5hSRdRfjXPdheaLE5t/FnwoSIu4nt2YNMP1pc9M8=";
    };
  };

  system = pkgs.stdenv.hostPlatform.system;
  t = targets.${system} or (throw "herdr-core: unsupported system ${system}");
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "herdr-core";
  inherit version;

  src = pkgs.fetchurl {
    url = "https://releases.herdr.dev/core/${version}/herdr-core-${t.target}.tar.gz";
    inherit (t) hash;
  };

  sourceRoot = ".";
  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 herdr-core $out/bin/herdr-core
    # 公式インストーラーと同じく `hc` を短縮名として置く。
    ln -s herdr-core $out/bin/hc
    install -Dm644 LICENSE $out/share/licenses/herdr-core/LICENSE
    install -Dm644 THIRD-PARTY-NOTICES $out/share/licenses/herdr-core/THIRD-PARTY-NOTICES
    runHook postInstall
  '';

  meta = {
    description = "Terminals for coding agents that stay alive after you leave";
    homepage = "https://github.com/herdrdev/herdr-core";
    license = pkgs.lib.licenses.asl20;
    sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
    mainProgram = "hc";
    platforms = builtins.attrNames targets;
  };
}
