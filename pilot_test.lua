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

local m = require("pilot_memory")._pure
local two = m.changeMemory("- a fact\n", "Simon means\nSimon Arndt", "")
assert(two == "- a fact\n- Simon means Simon Arndt\n", two)
assert(m.changeMemory("", "- zebra puzzle", "") == "- zebra puzzle\n")
assert(m.changeMemory(two, "a better fact", "a fact") == "- a better fact\n- Simon means Simon Arndt\n")
assert(m.changeMemory(two, "", "- a fact") == "- Simon means Simon Arndt\n")
assert(not m.changeMemory(two, "a fact", ""), "duplicate")
assert(not m.changeMemory(two, "x", "a fac"), "replaces must match exactly")
assert(not m.changeMemory(two, "", "") and not m.changeMemory("", ("x"):rep(201), ""))
assert(m.changeMemory("", ("ø"):rep(200), ""), "the limit is in characters, not bytes")
local full = ("- " .. ("x"):rep(97) .. "\n"):rep(22)
assert(not m.changeMemory(full, "one more", "") and m.changeMemory(full .. "- y\n", "", "y"))
-- What you approve is all there is: nothing you can't see on the card
assert(m.changeMemory("", "hi\226\128\139 \226\128\174you\243\160\129\129\1", "") == "- hi you\n")

local skill = assert(m.checkSkill("../Morning Check", "It's the morning: check", "1. Calendar\n2. Mail"))
assert(skill.name == "morning-check", skill.name)
local d, steps = m.parseSkill(m.skillFile(skill))
assert(d == skill.description and steps == skill.steps)
assert(not m.checkSkill("../..", "d", "s") and not m.checkSkill("a", "", "s") and not m.checkSkill("a", "d", ("l\n"):rep(12)))

local log, n, newest = m.logSince("2026-01-01 10:00:00 heard: old\n2026-01-01 10:00:05 heard: new\n2026-01-01 10:00:06 sonnet: 1s\n"
    .. "2026-01-01 10:00:07 ok: x\n", "2026-01-01 10:00:00")
assert(n == 1 and newest == "2026-01-01 10:00:07" and not log:find("old") and not log:find("sonnet"))

assert(p.parseWhen("2028-02-29 15:00").day == 29)
for _, w in ipairs({"2026-02-29 15:00", "2026-12-17 24:00", "2026-13-01 10:00", "3pm", ""}) do assert(not p.parseWhen(w), w) end

-- The inbox comes grouped by account, not by date
local mails, total = p.newestMail("2026-12-15T14:07:40\t1\ttrue\ta\told\n2026-12-17T10:13:20\t2\tfalse\tb\t\n2026-12-16T11:00:00\t3\ttrue\tc\tmid\n", 2)
assert(total == 3 and #mails == 2 and mails[1] == "2 | b |  | 2026-12-17 10:13:20 | unread" and mails[2]:find("^3 | "))

local talk = {{role = "user", content = {{type = "text", text = "hi"}}},
    {role = "assistant", content = {{type = "thinking", thinking = "x"}, {type = "tool_use", name = "press", input = {}}}},
    {role = "user", content = {{type = "tool_result", content = "gone", is_error = true}}}}
local function encode() return "{}" end
assert(p.transcript(talk, encode, 1000) == "USER: hi\nACTION: press {}\nFAILED: gone")
assert(p.transcript(talk, encode, 30) == "(older part left out)\nACTION: press {}\nFAILED: gone")
assert(p.isStuck("Mail didn't answer") and not p.isStuck("The user said no to: Send? Not done.") and not p.isStuck("Interrupted."))

local function view(want, wantH, ...)
    local top, h = p.historyView(...)
    assert(top == want and h == wantH, top .. " " .. h)
end
view(300, 100, 400, 300, 200, true)        -- working: only the newest turn
view(200, 200, 400, 300, 200, false)       -- your turn: as much as fits, newest at the bottom
view(100, 200, 400, 100, 200, false)       -- a newest turn that doesn't fit: from its start
view(0, 200, 400, 300, 200, true, -5)      -- scrolled: stays inside the history
view(200, 200, 400, 300, 200, true, 999)
view(0, 0, 0, 0, 200, false)

assert(p.baseSubject(" Re: SV:  Nyt   pas ") == "Nyt pas" and p.baseSubject("Kære kunde: hej") == "Kære kunde: hej" and p.baseSubject("") == "")
local a = p.parseMails("12\t<x@y>\tA <a@b>\tRe: hi\n13\tz\tB\t\n")
assert(#a == 2 and a[1].id == "12" and a[1].header == "<x@y>" and a[1].subject == "Re: hi" and a[2].subject == "")
assert(p.sameMails(a, {a[2], a[1]}) and not p.sameMails(a, {a[1]}) and not p.sameMails({a[1]}, a))
print("pilot: ok")

-- A JPEG of 70 x 30 px, cut after its frame header
local jpeg = ("ffd8ffe000104a46494600010100000100010000ffc0001108001e004603012200021101031101"):gsub("..", function(h) return string.char(tonumber(h, 16)) end)
local jw, jh = p.jpegSize(jpeg)
assert(jw == 70 and jh == 30, "jpegSize")
assert(p.jpegSize("not a jpeg") == nil)
