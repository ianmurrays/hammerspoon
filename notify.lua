-- Sticky notifications on every screen, for Claude Code (through ~/.claude/skills/notify).
--   notify?title=&body=&id=&tint=&iterm=&orca=
--     A call whose id matches a row on screen replaces its title and body and counts the
--     update; otherwise a new row goes under the others.
--     tint: "red" | "blue" (dot color), iterm: $ITERM_SESSION_ID, orca: $ORCA_TERMINAL_HANDLE
--   notify?clear=1   dismisses every row
--   notify?id=&turn=start   a prompt was submitted (~/.claude/hooks/notify.py): dismisses that
--     id's row and starts timing the turn
--   notify?...&turn=end     a turn ended: shown only if the turn took MIN_TURN seconds or more
-- Nothing is shown while the target iTerm session or Orca terminal is the one in front.
-- Notifications are rows in one panel that hangs from the top edge of every screen, in the
-- stt pill's style. On a notched screen the rows start below the notch, so the notch reads as
-- part of the panel. Rows stay until clicked: clicking a row focuses its terminal and
-- dismisses it; × only dismisses.

local M = {}
local toast = require("toast")

local H = 40            -- row height, as the stt pill
local W = 600           -- panel width; the body is truncated to fit
local R = H / 2         -- bottom corner radius
local PAD = 24          -- canvas margin so the shadow isn't clipped
local INSET = 6         -- above the first row and below the last
local PAD_L, PAD_R, SPACE = 16, 8, 10
local MIN_TURN = 30     -- s; shorter turns end without a notification

local WHITE = { white = 1 }
local DIM = { red = 235 / 255, green = 235 / 255, blue = 245 / 255, alpha = 0.6 }
local DIMMER = { red = 235 / 255, green = 235 / 255, blue = 245 / 255, alpha = 0.45 }
local DOTS = { red = "#FF453A", blue = "#0A84FF" }
local CLAUDE = "#D97757"

-- Prints the id of the session in iTerm's front window
local ITERM_FRONT_SCRIPT = 'tell application "iTerm2" to id of current session of current window'

-- argv: session uuid. Prints "ok" or "missing".
local ITERM_SCRIPT = [[
on run argv
	if application "iTerm2" is not running then return "missing"
	tell application "iTerm2"
		repeat with w in windows
			repeat with t in tabs of w
				set m to (sessions of t whose id is (item 1 of argv))
				if m is not {} then
					select w
					tell t to select
					tell item 1 of m to select
					activate
					return "ok"
				end if
			end repeat
		end repeat
	end tell
	return "missing"
end run]]

local items = {}    -- {key, title, body, count, tint, iterm, orca, time}
local canvases = {}
local notches = {}    -- screen x -> notch height (NSScreen.safeAreaInsets.top)
local watcher = nil
local counter = 0
local turnStarts = {}   -- id -> os.time() of the last submitted prompt
local render

local function styled(text, size, color, mono)
    return hs.styledtext.new(text, {
        font = { name = mono and "Menlo" or ".AppleSystemUIFont", size = size },
        color = color,
        paragraphStyle = { lineBreak = "truncateTail" },
    })
end

local function indexOf(key)
    for i, item in ipairs(items) do
        if item.key == key then return i end
    end
end

local function orcaBin()
    for _, path in ipairs({ "/opt/homebrew/bin/orca", "/usr/local/bin/orca" }) do
        if hs.fs.attributes(path) then return path end
    end
end

local function focus(item)
    local fail = function(why) toast.show({ icon = "!", title = "Can't go back", detail = why, tint = "red" }) end
    if item.orca then
        local bin = orcaBin()
        if not bin then return fail("The orca CLI isn't installed") end
        hs.task.new(bin, function(code)
            if code ~= 0 then return fail("Orca terminal is gone") end
            hs.application.launchOrFocusByBundleID("com.stablyai.orca")
        end, { "terminal", "switch", "--terminal", item.orca }):start()
    elseif item.iterm then
        hs.task.new("/usr/bin/osascript", function(_, out)
            if not (out or ""):match("^ok") then fail("iTerm session is gone") end
        end, { "-e", ITERM_SCRIPT, item.iterm }):start()
    else
        fail("No terminal was given")
    end
end

local function onMouse(_, event, id)
    if event ~= "mouseUp" then return end
    local kind, key = tostring(id):match("^(%a+):(.+)$")
    local i = key and indexOf(key)
    if not i then return end
    local item = table.remove(items, i)
    -- Not inside the callback: render deletes the canvas that is calling it
    hs.timer.doAfter(0, render)
    if kind == "row" then focus(item) end
end

-- ── Pill parts, as in stt.lua: {w = width, draw = function(x, mid, els)} ──

local function textPart(st, maxW)
    local size = hs.drawing.getTextDrawingSize(st)
    local w, h = math.ceil(size.w) + 2, math.ceil(size.h)
    if maxW and w > maxW then w = maxW end
    return { w = w, draw = function(x, mid, els)
        els[#els + 1] = { type = "text", text = st, frame = { x = x, y = mid - h / 2, w = w, h = h + 2 } }
    end }
end

local function dotPart(hex)
    return { w = 8, draw = function(x, mid, els)
        local c = { x = x + 4, y = mid }
        els[#els + 1] = { type = "circle", center = c, radius = 5.5, action = "fill", fillColor = { hex = hex, alpha = 0.25 } }
        els[#els + 1] = { type = "circle", center = c, radius = 4, action = "fill", fillColor = { hex = hex } }
    end }
end

local function badgePart(label)
    local st = styled(label, 10, { red = 235 / 255, green = 235 / 255, blue = 245 / 255, alpha = 0.8 })
    local size = hs.drawing.getTextDrawingSize(st)
    local tw, th = math.ceil(size.w) + 2, math.ceil(size.h)
    return { w = tw + 10, draw = function(x, mid, els)
        els[#els + 1] = { type = "rectangle", action = "fill", fillColor = { white = 1, alpha = 0.1 },
            roundedRectRadii = { xRadius = 4, yRadius = 4 },
            frame = { x = x, y = mid - th / 2 - 2, w = tw + 10, h = th + 4 } }
        els[#els + 1] = { type = "text", text = st, frame = { x = x + 5, y = mid - th / 2, w = tw, h = th + 2 } }
    end }
end

local function closePart(key)
    return { w = 24, draw = function(x, mid, els)
        els[#els + 1] = { type = "circle", center = { x = x + 12, y = mid }, radius = 12, action = "fill",
            fillColor = { white = 1, alpha = 0.08 }, id = "close:" .. key, trackMouseUp = true }
        local st = hs.styledtext.new("×", { font = { name = ".AppleSystemUIFont", size = 14 }, color = DIM,
            paragraphStyle = { alignment = "center" } })
        els[#els + 1] = { type = "text", text = st, frame = { x = x, y = mid - 9, w = 24, h = 18 } }
    end }
end

-- Left parts (dot, title, body) and right-aligned tail parts (badges, time, ×) of one row
local function layout(item)
    local where = item.orca and "Orca" or item.iterm and "iTerm"
    local left = { dotPart(DOTS[item.tint] or CLAUDE), textPart(styled(item.title, 13, WHITE), 240) }
    local tail = {}
    if item.count > 1 then tail[#tail + 1] = badgePart(item.count .. " updates") end
    if where then tail[#tail + 1] = badgePart(where) end
    tail[#tail + 1] = textPart(styled(item.time, 12, DIMMER, true))
    tail[#tail + 1] = closePart(item.key)

    local used = PAD_L + PAD_R
    for _, p in ipairs(left) do used = used + p.w + SPACE end
    for _, p in ipairs(tail) do used = used + p.w + SPACE end
    if item.body then
        local body = textPart(styled(item.body, 13, DIM), W - used)
        if body.w > 0 then left[#left + 1] = body end
    end
    return left, tail
end

-- Elements and canvas height for a panel whose rows start below a notch of this height
local function build(notch)
    local top = notch + INSET
    local h = top + #items * H + INSET
    local els = { {
        -- Starts above the canvas, so its top corners are cut off and it sits flush with the screen edge
        type = "rectangle", action = "strokeAndFill",
        frame = { x = PAD, y = -R, w = W, h = h + R },
        roundedRectRadii = { xRadius = R, yRadius = R },
        -- Opaque, unlike the stt pill, so menu bar icons don't show through beside the notch
        fillColor = { red = 28 / 255, green = 28 / 255, blue = 30 / 255 },
        strokeColor = { white = 1, alpha = 0.16 }, strokeWidth = 1,
        withShadow = true, shadow = { blurRadius = 24, color = { alpha = 0.35 }, offset = { h = -8, w = 0 } },
    } }
    for i, item in ipairs(items) do
        local y = top + (i - 1) * H
        if i > 1 then
            els[#els + 1] = { type = "rectangle", action = "fill", fillColor = { white = 1, alpha = 0.08 },
                frame = { x = PAD + PAD_L, y = y, w = W - PAD_L - PAD_R, h = 1 } }
        end
        els[#els + 1] = { type = "rectangle", action = "fill", fillColor = { white = 0, alpha = 0.01 },
            id = "row:" .. item.key, trackMouseUp = true, frame = { x = PAD, y = y, w = W, h = H } }
        local left, tail = layout(item)
        local x = PAD + PAD_L
        for _, p in ipairs(left) do
            p.draw(x, y + H / 2, els)
            x = x + p.w + SPACE
        end
        x = PAD + W - PAD_R
        for j = #tail, 1, -1 do
            x = x - tail[j].w
            tail[j].draw(x, y + H / 2, els)
            x = x - SPACE
        end
    end
    return els, h + PAD
end

render = function()
    for _, c in ipairs(canvases) do c:delete() end
    canvases = {}
    if #items == 0 then return end
    for _, screen in ipairs(hs.screen.allScreens()) do
        local ff = screen:fullFrame()
        local els, h = build(notches[ff.x] or 0)
        local c = hs.canvas.new({ x = ff.x + (ff.w - W) / 2 - PAD, y = ff.y, w = W + 2 * PAD, h = h })
        c:appendElements(els)
        c:level(hs.canvas.windowLevels.overlay)
        c:behavior({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
        c:clickActivating(false)
        c:mouseCallback(onMouse)
        c:show()
        canvases[#canvases + 1] = c
    end
end

-- Reads each screen's notch height (hs.screen doesn't expose safeAreaInsets), then redraws
local NOTCH_SCRIPT = [[ObjC.import("AppKit");
$.NSScreen.screens.js.map(s => s.frame.origin.x + "," + s.safeAreaInsets.top).join("\n")]]
local function readNotches()
    hs.task.new("/usr/bin/osascript", function(code, out)
        if code ~= 0 then return end
        notches = {}
        for x, top in (out or ""):gmatch("(%-?[%d.]+),([%d.]+)") do notches[tonumber(x)] = tonumber(top) end
        render()
    end, { "-l", "JavaScript", "-e", NOTCH_SCRIPT }):start()
end

-- Calls fn unless the target terminal is the one in front: iTerm frontmost with this session
-- selected, or Orca frontmost with this terminal active (`orca terminal show` without a handle)
local function unlessInFront(iterm, orca, fn)
    local app = hs.application.frontmostApplication()
    local id = app and app:bundleID()
    if iterm and id == "com.googlecode.iterm2" then
        hs.task.new("/usr/bin/osascript", function(_, out)
            if (out or ""):match("^%s*(.-)%s*$") ~= iterm then fn() end
        end, { "-e", ITERM_FRONT_SCRIPT }):start()
    elseif orca and id == "com.stablyai.orca" and orcaBin() then
        hs.task.new(orcaBin(), function(_, out)
            if not (out or ""):find('"handle": "' .. orca .. '"', 1, true) then fn() end
        end, { "terminal", "show", "--json" }):start()
    else
        fn()
    end
end

local function show(p, iterm)
    local title = p.title ~= "" and p.title or nil
    local body = p.body ~= "" and p.body and p.body:gsub("%s+", " ") or nil
    local i = p.id and p.id ~= "" and indexOf(p.id)
    local item = i and items[i]
    if item then
        item.title = title or item.title
        item.body = body or item.body
        item.tint = p.tint or item.tint
        item.count = item.count + 1
    else
        counter = counter + 1
        item = {
            key = p.id and p.id ~= "" and p.id or ("#" .. counter),
            title = title or "Claude",
            body = body,
            count = 1,
            tint = p.tint,
            iterm = iterm,
            orca = p.orca and p.orca:match("^term_[%w%-]+$"),
        }
        table.insert(items, item)
    end
    item.time = os.date("%H:%M")
    local sound = hs.sound.getByName("Glass")
    if sound then sound:play() end
    render()
end

function M.notify(p)
    if p.clear then
        items = {}
        return render()
    end
    if p.turn == "start" and p.id then
        turnStarts[p.id] = os.time()
        local i = indexOf(p.id)
        if i then
            table.remove(items, i)
            render()
        end
        return
    end
    if p.turn == "end" then
        local start = p.id and turnStarts[p.id]
        if not start or os.time() - start < MIN_TURN then return end
    end
    local iterm = p.iterm and (p.iterm:match("^w%d+t%d+p%d+:([%x%-]+)$") or p.iterm:match("^[%x%-]+$"))
    unlessInFront(iterm, p.orca and p.orca:match("^term_[%w%-]+$"), function() show(p, iterm) end)
end

function M.init()
    hs.urlevent.bind("notify", function(_, params) M.notify(params) end)
    watcher = hs.screen.watcher.new(readNotches):start()
    readNotches()
    return M
end

function M.stop()
    hs.urlevent.bind("notify", nil)
    if watcher then watcher:stop() end
    items = {}
    render()
end

return M
