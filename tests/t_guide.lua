-- Every guide page's text builds (a long chain of .. once broke Guide.lua).
for i, page in ipairs(NS.GUIDE_PAGES) do
    local text = type(page.text) == "function" and page.text() or page.text
    print(i, page.title, type(text), type(text) == "string" and #text > 0 and "ok" or "EMPTY")
end
