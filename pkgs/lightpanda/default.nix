{ pkgs }:

# Lightpanda (Zig 製 AI エージェント向け headless ブラウザ) の公式ビルド済みバイナリ。
# nixpkgs に無いので GitHub Release の aarch64-linux 版を取り込む。
# nightly は URL が動くので、タグ付きリリースに固定する。更新時は version と hash を揃える。
# ライセンスは AGPL-3.0。
pkgs.stdenv.mkDerivation rec {
  pname = "lightpanda";
  version = "1.0.3";

  src = pkgs.fetchurl {
    url = "https://github.com/lightpanda-io/browser/releases/download/${version}/lightpanda-aarch64-linux";
    hash = "sha256-IKU0i/O29x5BCIIjsYhVKrVQwbnJqcvY8Jnm9/PXhUk=";
  };

  dontUnpack = true;
  nativeBuildInputs = [ pkgs.autoPatchelfHook ];
  buildInputs = [ pkgs.stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/lightpanda
    runHook postInstall
  '';

  meta = {
    description = "Headless browser for AI agents and automation (Zig, V8)";
    homepage = "https://github.com/lightpanda-io/browser";
    license = pkgs.lib.licenses.agpl3Only;
    mainProgram = "lightpanda";
    platforms = [ "aarch64-linux" ];
  };
}
