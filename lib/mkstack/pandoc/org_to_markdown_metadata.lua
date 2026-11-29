local function stylesheet_hrefs(header_includes)
  local stylesheets = pandoc.List()
  for _, inlines in ipairs(header_includes or {}) do
    for _, inline in ipairs(inlines) do
      if inline.t == "RawInline" and inline.format == "html" then
        local attributes = inline.text:match("^%s*<[Ll][Ii][Nn][Kk]%s+([^>]+)>%s*$")
        if attributes then
          local values = {}
          for name, _, value in attributes:gmatch("([%w-]+)%s*=%s*(['\"])(.-)%2") do
            values[name:lower()] = value
          end
          if values.rel and values.rel:lower() == "stylesheet" and values.href then
            stylesheets:insert(pandoc.MetaString(values.href))
          end
        end
      end
    end
  end
  return stylesheets
end

function Meta(meta)
  local lang = meta.lang
  if lang and pandoc.utils.stringify(lang):lower() == "jp" then
    lang = pandoc.MetaString("ja")
  end

  local stylesheets = stylesheet_hrefs(meta["header-includes"])
  local css
  if #stylesheets == 1 then
    css = stylesheets[1]
  elseif #stylesheets > 1 then
    css = pandoc.MetaList(stylesheets)
  end

  return { title = meta.title, author = meta.author, lang = lang, css = css }
end
