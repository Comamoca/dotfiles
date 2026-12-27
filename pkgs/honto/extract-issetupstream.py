"""InstallShield の setup.exe から埋め込みファイル (honto.msi など) を取り出す。

PE の末尾に付いた "ISSetupStream" を読む。各ファイルはファイル名を鍵にした
XOR とニブル交換で難読化され、さらに zlib で圧縮されている。7zz や unshield は
この形式に対応していない。honto_setup.exe が使う形式だけを扱い、違う形式なら
黙って壊れたファイルを出さずにエラーで止まる。

usage: extract-issetupstream.py SETUP_EXE OUT_DIR
"""

import pathlib
import struct
import sys
import zlib

SIGNATURE = b"ISSetupStream\0"
MAGIC = (0x13, 0x35, 0x86, 0x07)
BLOCK = 1024
# ニブルを交換してからビット反転した値の表
SWAP = bytes(~((b << 4) | (b >> 4)) & 0xFF for b in range(256))


def decode(data: bytes, name: str) -> bytes:
    key = bytes(c ^ MAGIC[i % 4] for i, c in enumerate(name.encode()))
    # 鍵の位置は 1024 バイトごとに先頭へ戻る
    block = (key * (BLOCK // len(key) + 1))[:BLOCK]
    pad = (block * (len(data) // BLOCK + 1))[: len(data)]
    swapped = int.from_bytes(data.translate(SWAP), "big")
    return (swapped ^ int.from_bytes(pad, "big")).to_bytes(len(data), "big")


def main() -> None:
    blob = pathlib.Path(sys.argv[1]).read_bytes()
    out = pathlib.Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)

    pos = blob.rindex(SIGNATURE) + len(SIGNATURE)
    count, kind = struct.unpack_from("<HI", blob, pos)
    if kind != 3:
        sys.exit(f"unsupported ISSetupStream type {kind}")
    pos += 32

    for _ in range(count):
        name_len, flags, size, is_unicode = struct.unpack_from("<II2xI8xH", blob, pos)
        if flags != 6 or not is_unicode:
            sys.exit(f"unsupported entry: flags={flags} unicode={is_unicode}")
        pos += 24
        name = blob[pos : pos + name_len].decode("utf-16-le")
        pos += name_len
        data = zlib.decompress(decode(blob[pos : pos + size], name))
        pos += size
        # 名前にパスが混ざっていても OUT_DIR の外へは書かない
        target = out / pathlib.PureWindowsPath(name).name
        target.write_bytes(data)
        print(f"{name}: {len(data)} bytes")


main()
