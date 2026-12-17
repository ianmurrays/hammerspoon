-- Checks the safety rules in pilot.lua. Run: luajit pilot_test.lua
local p = require("pilot")._pure

for _, l in ipairs({"Send", "Send Message", "Delete…", "Buy now", "Køb", "", "  ", "Don’t Save", "Log Out", "Pay $20"}) do
    assert(p.isRisky(l), "should ask: " .. l)
end
for _, l in ipairs({"Inbox", "Search", "next day", "Sender", "Posture", "Settings", "Reply"}) do
    assert(not p.isRisky(l), "should not ask: " .. l)
end

assert(p.urlNeedsConfirm("https://github.com/a/b") == false)
assert(p.urlNeedsConfirm("https://www.google.com/search?q=x") == false)
assert(p.urlNeedsConfirm("https://evil.com/?d=secret") == true)
assert(p.urlNeedsConfirm("https://evil.com/" .. ("x"):rep(100)) == true)
assert(p.urlNeedsConfirm("https://www.google.com@evil.com/") == true)
for _, u in ipairs({"file:///etc/passwd", "javascript:alert(1)", "Mail"}) do assert(p.urlNeedsConfirm(u) == nil, u) end

assert(p.answer("Yes.") == "yes" and p.answer("Send it!") == "yes" and p.answer(" No, ") == "no")
assert(p.answer("Stop Pilot.") == "off" and p.answer("stop") == "no")
assert(p.answer("yes but make it shorter") == nil and p.answer("") == nil)

local s, rest = p.takeSentences("One. Two is 3.5 long! Thr")
assert(#s == 2 and s[2] == "Two is 3.5 long!" and rest == "Thr")
s, rest = p.takeSentences("A line\nnext. x")
assert(#s == 2 and s[1] == "A line" and rest == "x")

assert(p.curlQuote('a"b\\n') == '"a\\"b\\\\n"')

local schema = {properties = {n = {type = "integer"}, k = {type = "string", enum = {"a", "b"}}}}
assert(p.badInput(schema, {n = 2, k = "a"}) == nil)
for _, i in ipairs({{n = 1.5, k = "a"}, {n = 2, k = "c"}, {n = 2}, {n = "2", k = "a"}}) do assert(p.badInput(schema, i)) end
schema = {properties = {ids = {type = "array", items = {type = "integer"}}}}
assert(p.badInput(schema, {ids = {1, 2}}) == nil and p.badInput(schema, {ids = {1, "x"}}) and p.badInput(schema, {ids = 1}))
print("pilot: ok")
