# notes-render — glanty の作業ディレクトリを artifacts.comamoca.dev/glanty/ 向けに書き出す。
# (orangepi5/notes.nix から writeShellApplication で包む。shebang と set -euo pipefail はそちらが付ける)
#
#   GLANTY_HTML_DIR 直下の *.html  → $OUT/<名前>.html  (そのままコピー。archify などの成果物)
#   GLANTY_NOTES_DIR 以下の md/org → $OUT/notes/<相対パス>.html (pandoc で変換)
#   それ以外のファイル (txt, json …) → $OUT/notes/<相対パス> (そのままコピー)
#   $OUT/index.html                 → 上の一覧 (更新日時の新しい順)
#
# 変換は差分だけ (出力より新しいソースだけ)。テンプレートかこのスクリプトが変わると全件やり直す。
# ソースが消えた出力は消す。

: "${GLANTY_HTML_DIR:?}" "${GLANTY_NOTES_DIR:?}" "${GLANTY_OUT:?}" "${NOTES_SHARE:?}"
src_html="$GLANTY_HTML_DIR"
src_notes="$GLANTY_NOTES_DIR"
out="$GLANTY_OUT"
share="$NOTES_SHARE"
out_notes="$out/notes"

mkdir -p "$out_notes"
install -m 0644 "$share/style.css" "$out/style.css"

stamp_file="$out/.render-stamp"
stamp_want="$share $0"
force=0
[ "$(cat "$stamp_file" 2>/dev/null || true)" = "$stamp_want" ] || force=1

rendered=0
failed=0

html_escape() {
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# URL のパス部分を % エンコードする (日本語のディレクトリ名・ファイル名があるため)。
url_path() {
  local s="$1" i c out=""
  local LC_ALL=C
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      [A-Za-z0-9._~/-]) out+="$c" ;;
      *) out+="$(printf '%%%02X' "'$c")" ;;
    esac
  done
  printf '%s' "$out"
}

# ノートのタイトル: front matter の title → 最初の h1 (md の "# " / org の "#+TITLE:" "* ") → ファイル名。
title_of() {
  local f="$1" t=""
  case "$f" in
    *.org)
      t="$(grep -m1 -i '^#+title:' "$f" | sed 's/^#+[Tt][Ii][Tt][Ll][Ee]:[[:space:]]*//' || true)"
      [ -n "$t" ] || t="$(grep -m1 '^\* ' "$f" | sed 's/^\*[[:space:]]*//' || true)"
      ;;
    *)
      if [ "$(head -n1 "$f")" = "---" ]; then
        t="$(sed -n '2,/^---$/p' "$f" | grep -m1 '^title:' | sed 's/^title:[[:space:]]*//; s/^["'\'']//; s/["'\'']$//' || true)"
      fi
      [ -n "$t" ] || t="$(grep -m1 '^# ' "$f" | sed 's/^#[[:space:]]*//' || true)"
      ;;
  esac
  [ -n "$t" ] || t="$(basename "${f%.*}")"
  printf '%s' "$t"
}

# HTML のタイトル: <title> の中身 → ファイル名。
html_title_of() {
  local t
  t="$(grep -m1 -o -i '<title[^>]*>[^<]*' "$1" | sed 's/^<[^>]*>//' || true)"
  [ -n "$t" ] || t="$(basename "${1%.*}")"
  printf '%s' "$t"
}

render_note() {
  local src="$1" rel="$2" dst fmt title updated
  dst="$out_notes/${rel%.*}.html"
  if [ "$force" = 0 ] && [ -e "$dst" ] && ! [ "$src" -nt "$dst" ]; then
    return 0
  fi
  case "$src" in
    *.org) fmt=org ;;
    *) fmt=gfm+yaml_metadata_block ;;
  esac
  title="$(title_of "$src")"
  updated="$(date -r "$src" '+%Y-%m-%d %H:%M')"
  mkdir -p "$(dirname "$dst")"
  if pandoc --from "$fmt" --to html5 --standalone \
    --template "$share/template.html" \
    --lua-filter "$share/links.lua" \
    --toc --toc-depth=3 \
    --highlight-style=breezedark \
    --metadata pagetitle="$title" \
    --variable updated="$updated" \
    --variable source="notes/$rel" \
    --output "$dst.tmp" "$src"; then
    mv -f "$dst.tmp" "$dst"
    rendered=$((rendered + 1))
  else
    rm -f "$dst.tmp"
    failed=$((failed + 1))
    echo "notes-render: pandoc failed: $rel" >&2
  fi
}

copy_if_newer() {
  local src="$1" dst="$2"
  if [ "$force" = 1 ] || ! [ -e "$dst" ] || [ "$src" -nt "$dst" ]; then
    mkdir -p "$(dirname "$dst")"
    cp -p -- "$src" "$dst.tmp"
    chmod 0644 "$dst.tmp"
    mv -f "$dst.tmp" "$dst"
  fi
}

# 一覧の行: <mtime>\t<区分>\t<リンク先 (out からの相対)>\t<タイトル>\t<補足>
entries="$(mktemp)"
trap 'rm -f "$entries" "$entries.sorted"' EXIT

# --- 送られてきた HTML (作業ディレクトリ直下だけ。poc/ などの下は検証用なので出さない) ---
if [ -d "$src_html" ]; then
  while IFS= read -r -d '' f; do
    name="$(basename "$f")"
    copy_if_newer "$f" "$out/$name"
    printf '%s\t0html\t%s\t%s\t%s\n' "$(stat -c %Y "$f")" "$name" "$(html_title_of "$f")" "$name" >>"$entries"
  done < <(find "$src_html" -maxdepth 1 -type f -name '*.html' -not -name '.*' -print0)
fi

# --- notes ---
if [ -d "$src_notes" ]; then
  while IFS= read -r -d '' f; do
    rel="${f#"$src_notes"/}"
    dir="$(dirname "$rel")"
    [ "$dir" = "." ] && group="1notes" || group="2$dir"
    case "$f" in
      *.md | *.markdown | *.org)
        render_note "$f" "$rel"
        printf '%s\t%s\t%s\t%s\t%s\n' "$(stat -c %Y "$f")" "$group" "notes/${rel%.*}.html" "$(title_of "$f")" "$rel" >>"$entries"
        ;;
      *)
        copy_if_newer "$f" "$out_notes/$rel"
        printf '%s\t%s\t%s\t%s\t%s\n' "$(stat -c %Y "$f")" "$group" "notes/$rel" "$(basename "$rel")" "$rel" >>"$entries"
        ;;
    esac
  # 隠しファイル/ディレクトリは名前で prune する (-path '*/.*' だと ~/.local を含む
  # ソースパス自体に一致して全件が落ちる)。
  done < <(find "$src_notes" -mindepth 1 -name '.*' -prune -o -type f -print0)
fi

# --- ソースが消えた出力を消す ---
while IFS= read -r -d '' f; do
  rel="${f#"$out"/}"
  case "$rel" in
    index.html | style.css | .render-stamp) continue ;;
    notes/*)
      nrel="${rel#notes/}"
      [ -e "$src_notes/$nrel" ] && continue
      if [[ "$nrel" == *.html ]]; then
        base="${nrel%.html}"
        [ -e "$src_notes/$base.md" ] || [ -e "$src_notes/$base.markdown" ] || [ -e "$src_notes/$base.org" ] && continue
      fi
      ;;
    */*) ;;
    *) [ -e "$src_html/$rel" ] && continue ;;
  esac
  rm -f -- "$f"
done < <(find "$out" -type f -print0)
find "$out" -mindepth 1 -type d -empty -delete

# --- 一覧 ---
sort -t "$(printf '\t')" -k2,2 -k1,1nr "$entries" >"$entries.sorted"
{
  cat <<'EOF'
<!doctype html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>glanty</title>
<link rel="stylesheet" href="/glanty/style.css">
</head>
<body>
<main class="index">
<h1>glanty</h1>
<input class="search" type="search" placeholder="タイトル・ファイル名で絞り込み" aria-label="絞り込み">
EOF
  current=""
  while IFS="$(printf '\t')" read -r mtime group link title note; do
    if [ "$group" != "$current" ]; then
      [ -z "$current" ] || echo '</ul>'
      case "$group" in
        0html) heading="送られてきた HTML" ;;
        1notes) heading="notes" ;;
        *) heading="notes / ${group#2}" ;;
      esac
      printf '<h2>%s</h2>\n<ul class="notes">\n' "$(printf '%s' "$heading" | html_escape)"
      current="$group"
    fi
    when="$(date -d "@$mtime" '+%Y-%m-%d %H:%M')"
    kind=""
    case "$note" in *.org) kind='<span class="kind">org</span>' ;; *.md | *.markdown | *.html) ;; *) kind='<span class="kind">file</span>' ;; esac
    printf '<li><a href="/glanty/%s"><span class="t">%s%s</span><span class="m">%s · %s</span></a></li>\n' \
      "$(url_path "$link")" \
      "$(printf '%s' "$title" | html_escape)" "$kind" \
      "$when" "$(printf '%s' "$note" | html_escape)"
  done <"$entries.sorted"
  if [ -n "$current" ]; then
    echo '</ul>'
  else
    echo '<p class="empty">まだ何もありません。</p>'
  fi
  cat <<'EOF'
</main>
<script>
  (function () {
    var box = document.querySelector(".search");
    var items = Array.prototype.slice.call(document.querySelectorAll(".notes li"));
    box.addEventListener("input", function () {
      var q = box.value.trim().toLowerCase();
      items.forEach(function (li) {
        li.hidden = q !== "" && li.textContent.toLowerCase().indexOf(q) < 0;
      });
      document.querySelectorAll(".notes").forEach(function (ul) {
        var any = ul.querySelector("li:not([hidden])");
        ul.hidden = !any;
        ul.previousElementSibling.hidden = !any;
      });
    });
  })();
</script>
</body>
</html>
EOF
} >"$out/index.html.tmp"
if cmp -s "$out/index.html.tmp" "$out/index.html"; then
  rm -f "$out/index.html.tmp"
else
  mv -f "$out/index.html.tmp" "$out/index.html"
fi

printf '%s\n' "$stamp_want" >"$stamp_file"
echo "notes-render: rendered=$rendered failed=$failed entries=$(wc -l <"$entries")"
