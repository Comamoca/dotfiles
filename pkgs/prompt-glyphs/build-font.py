#!/usr/bin/env python3
"""画像 (PNG / BMP) からプロンプト記号用のカラービットマップフォントを作る。

使い方: build-font.py <画像のあるディレクトリ> <出力 .ttf>

- GLYPHS の各行が 1 文字。画像はディレクトリ内の `<stem>.png` か `<stem>.bmp`。
- 画像は不透明部分の外接矩形で切り出し、正方形に余白を足してから縮小する。
- 透過の無い画像 (BMP など) は左上 1 ピクセルの色を透明色として扱う。
- ERROR_FALLBACK: 失敗時の画像が無ければ、成功時の画像を暗くして作る。
- 色は CBDT/CBLC (PNG をそのまま埋め込む形式) に入れ、輪郭 (glyf) は持たない。
  Noto Color Emoji と同じ構成。輪郭を持つと FreeType は拡縮可能フォントとして
  扱い、ビットマップを使わない (Alacritty で豆腐になる) ため。

コードポイントは補助私用領域 (U+100000-) を使う。U+E000 付近は Nerd Fonts
と衝突し、端末によってはそのグリフに大きさの制約を掛けて画像が潰れる。
"""

import io
import sys
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from PIL import Image, ImageEnhance, ImageOps

FAMILY = "Prompt Glyphs"

# (グリフ名, コードポイント, 画像ファイルの stem)
GLYPHS = [
    ("promptSuccess", 0x100000, "glyph-success"),
    ("promptError", 0x100001, "glyph-error"),
]

# 画像が無いグリフ -> 暗くして流用する元のグリフ
ERROR_FALLBACK = {"promptError": "promptSuccess"}

UPEM = 2048
ASCENT = 1638  # 0.8 em
DESCENT = 410  # 0.2 em
# 埋め込むビットマップの大きさ (px/em)。描画側がセルの大きさへ拡縮する。
PPEM = 128


def load_rgba(path: Path) -> Image.Image:
    img = Image.open(path)
    if img.mode in ("RGBA", "LA") or "transparency" in img.info:
        return img.convert("RGBA")
    # 透過情報が無い: 左上の色をキーにして抜く
    img = img.convert("RGBA")
    key = img.getpixel((0, 0))[:3]
    img.putdata(
        [(r, g, b, 0) if (r, g, b) == key else (r, g, b, a) for r, g, b, a in img.getdata()]
    )
    return img


def squarify(img: Image.Image) -> Image.Image:
    """不透明部分で切り出し、下揃え・左右中央で正方形にする。"""
    alpha = img.getchannel("A").point(lambda a: 255 if a > 8 else 0)
    bbox = alpha.getbbox()
    if bbox is None:
        raise SystemExit("image is fully transparent")
    img = img.crop(bbox)
    side = max(img.size)
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    canvas.paste(img, ((side - img.width) // 2, side - img.height))
    return canvas


def darken(img: Image.Image) -> Image.Image:
    """失敗時用: 色を抜いて暗い青紫に寄せる。"""
    alpha = img.getchannel("A")
    gray = ImageOps.grayscale(ImageEnhance.Brightness(img.convert("RGB")).enhance(0.7))
    out = ImageOps.colorize(gray, black="#0c0b1a", white="#b4aed2", mid="#575473").convert("RGBA")
    out.putalpha(alpha)
    return out


def resize(img: Image.Image, size: int) -> Image.Image:
    # ドット絵の拡大はニアレストネイバー、縮小は Lanczos
    method = Image.NEAREST if size >= img.width else Image.LANCZOS
    return img.resize((size, size), method)


def png_bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def find_image(src: Path, stem: str) -> Path | None:
    for ext in (".png", ".bmp"):
        p = src / f"{stem}{ext}"
        if p.exists():
            return p
    return None


def line_metrics(direction: str, asc: int, desc: int) -> str:
    zeros = "".join(
        f'<{k} value="0"/>'
        for k in (
            "caretSlopeNumerator caretSlopeDenominator caretOffset minOriginSB "
            "minAdvanceSB maxBeforeBL minAfterBL pad1 pad2"
        ).split()
    )
    return (
        f'<sbitLineMetrics direction="{direction}"><ascender value="{asc}"/>'
        f'<descender value="{-desc}"/><widthMax value="{PPEM}"/>{zeros}</sbitLineMetrics>'
    )


def cbdt_xml(order: list[str], images: dict[str, Image.Image]) -> str:
    """CBLC/CBDT を TTX の XML で組み立てる (fontTools の importXML で読む)。"""
    asc = round(ASCENT * PPEM / UPEM)
    desc = PPEM - asc
    ids = [i for i, n in enumerate(order) if n in images]
    locs = "".join(f'<glyphLoc id="{i}" name="{order[i]}"/>' for i in ids)
    cblc = (
        '<CBLC><header version="3.0"/><strike index="0"><bitmapSizeTable>'
        + line_metrics("hori", asc, desc)
        + line_metrics("vert", asc, desc)
        + f'<colorRef value="0"/><startGlyphIndex value="{ids[0]}"/>'
        f'<endGlyphIndex value="{ids[-1]}"/><ppemX value="{PPEM}"/><ppemY value="{PPEM}"/>'
        '<bitDepth value="32"/><flags value="1"/></bitmapSizeTable>'
        f'<eblc_index_sub_table_1 imageFormat="17" firstGlyphIndex="{ids[0]}" '
        f'lastGlyphIndex="{ids[-1]}">{locs}</eblc_index_sub_table_1></strike></CBLC>'
    )
    glyphs = "".join(
        f'<cbdt_bitmap_format_17 name="{order[i]}"><SmallGlyphMetrics>'
        f'<height value="{PPEM}"/><width value="{PPEM}"/><BearingX value="0"/>'
        f'<BearingY value="{asc}"/><Advance value="{PPEM}"/></SmallGlyphMetrics>'
        f"<rawimagedata>{png_bytes(resize(images[order[i]], PPEM)).hex()}</rawimagedata>"
        "</cbdt_bitmap_format_17>"
        for i in ids
    )
    cbdt = f'<CBDT><header version="3.0"/><strikedata index="0">{glyphs}</strikedata></CBDT>'
    return f'<?xml version="1.0" encoding="UTF-8"?><ttFont>{cblc}{cbdt}</ttFont>'


def main() -> None:
    src, out = Path(sys.argv[1]), Path(sys.argv[2])

    images: dict[str, Image.Image] = {}
    for name, _cp, stem in GLYPHS:
        path = find_image(src, stem)
        if path is not None:
            images[name] = squarify(load_rgba(path))
    for name, base in ERROR_FALLBACK.items():
        if name not in images:
            images[name] = darken(images[base])
    missing = [n for n, _, _ in GLYPHS if n not in images]
    if missing:
        raise SystemExit(f"no image for: {missing}")

    order = [".notdef"] + [n for n, _, _ in GLYPHS]
    fb = FontBuilder(UPEM, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({cp: n for n, cp, _ in GLYPHS})
    fb.setupHorizontalMetrics({n: (UPEM, 0) for n in order})
    fb.setupHorizontalHeader(ascent=ASCENT, descent=-DESCENT)
    fb.setupOS2(
        sTypoAscender=ASCENT,
        sTypoDescender=-DESCENT,
        sTypoLineGap=0,
        usWinAscent=ASCENT,
        usWinDescent=DESCENT,
        achVendID="NONE",
    )
    fb.setupNameTable({"familyName": FAMILY, "styleName": "Regular"})
    fb.setupPost()
    fb.setupMaxp()
    fb.font.importXML(io.StringIO(cbdt_xml(order, images)))

    out.parent.mkdir(parents=True, exist_ok=True)
    fb.save(str(out))


if __name__ == "__main__":
    main()
