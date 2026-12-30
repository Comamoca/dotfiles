# プロンプト記号用のカラービットマップフォント "Prompt Glyphs"。
#
# 画像を差し替えるときは、このディレクトリの glyph-success.{png,bmp} (成功時) を
# 上書きする。glyph-error.{png,bmp} (失敗時) を置かなければ、成功時の画像を
# 暗くしたものが使われる。変換の詳細は build-font.py の docstring を参照。
#
# 参考: https://mimifuwa.cc/posts/adventar2026/igumi-day-1/
{
  lib,
  runCommand,
  python3,
}:
let
  # Nix の文字列リテラルには補助面 (U+10000 以上) の文字を書けないので、
  # JSON の UTF-16 サロゲートペアを fromJSON で UTF-8 にする。
  puaChar =
    cp:
    let
      v = cp - 65536;
      hex = n: lib.toLower (lib.fixedWidthString 4 "0" (lib.toHexString n));
      hi = 55296 + v / 1024; # 0xD800
      lo = 56320 + lib.mod v 1024; # 0xDC00
    in
    assert cp >= 65536 && cp <= 1114111;
    builtins.fromJSON ''"\u${hex hi}\u${hex lo}"'';

  # 画像だけをビルド入力にする (default.nix の編集で再ビルドさせない)
  images = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.fileFilter (f: f.hasExt "png" || f.hasExt "bmp") ./.;
  };
in
runCommand "prompt-glyphs"
  {
    nativeBuildInputs = [
      (python3.withPackages (p: [
        p.fonttools
        p.pillow
      ]))
    ];
    passthru = {
      inherit puaChar;
      # build-font.py の GLYPHS と対応させる
      success = puaChar 1048576; # U+100000
      error = puaChar 1048577; # U+100001
    };
    meta.description = "Color bitmap font for shell prompt symbols (U+100000-U+100001)";
  }
  ''
    python3 -I ${./build-font.py} ${images} $out/share/fonts/truetype/PromptGlyphs.ttf
  ''
