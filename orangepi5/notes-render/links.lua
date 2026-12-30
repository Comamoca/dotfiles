-- notes-render 用の pandoc Lua フィルタ。
-- 1. ノート間の相対リンク (foo.md, ../bar.org#x) を変換後の .html に書き換える。
-- 2. front matter に title があり本文に h1 が無いときだけ、先頭に h1 を足す。

local function is_relative(target)
  return not target:match("^%a[%w+.-]*:") and not target:match("^/") and not target:match("^#")
end

function Link(el)
  if is_relative(el.target) then
    local path, frag = el.target:match("^([^#]*)(.*)$")
    for _, ext in ipairs({ "%.md$", "%.markdown$", "%.org$" }) do
      if path:match(ext) then
        el.target = (path:gsub(ext, ".html")) .. frag
        break
      end
    end
  end
  return el
end

function Pandoc(doc)
  if doc.meta.title then
    for _, b in ipairs(doc.blocks) do
      if b.t == "Header" and b.level == 1 then
        return doc
      end
    end
    doc.blocks:insert(1, pandoc.Header(1, pandoc.Inlines(pandoc.utils.stringify(doc.meta.title))))
  end
  return doc
end
