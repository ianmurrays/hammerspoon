-- Window Layouts Module for Hammerspoon
-- Stay-style window positions per display set. Save the layout by hand from the menu;
-- it is restored when that set of displays connects, and windows the saved apps open
-- later are moved into their saved place.

local toast = require("toast")

local M = {}

local SETTINGS_KEY = "window_layouts"
local SETTLE_SECONDS = 2 -- the screen watcher fires several times while displays settle
local NEW_WINDOW_DELAY = 0.3 -- apps set their own frame right after creating a window

local layouts = {} -- displaySetId -> { screens = "names", windows = { entry, ... } }
local claims = {} -- entry -> window id; reset on each restore
local screenWatcher = nil
local settleTimer = nil
local windowFilter = nil
local lastSetId = nil -- only restore when the set of displays changes, not on resolution or arrangement changes

-- Sorted screen UUIDs: the same monitors give the same id however they are plugged in.
local function displaySetId()
    local ids = {}
    for _, s in ipairs(hs.screen.allScreens()) do
        table.insert(ids, s:getUUID())
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

local function screenNames()
    local names = {}
    for _, s in ipairs(hs.screen.allScreens()) do
        table.insert(names, s:name() or "?")
    end
    return table.concat(names, " + ")
end

local function screenByUUID(uuid)
    for _, s in ipairs(hs.screen.allScreens()) do
        if s:getUUID() == uuid then
            return s
        end
    end
end

local function isTracked(win)
    return win:isStandard() and win:isVisible() and not win:isFullScreen() and win:application() ~= nil
end

local function isFree(entry)
    local id = claims[entry]
    return not id or not hs.window.get(id)
end

-- Exact title first, then the app's next free entry (titles change in browsers and editors).
local function findEntry(win, entries)
    local bundleID = win:application():bundleID()
    local title = win:title()
    local fallback = nil
    for _, e in ipairs(entries) do
        if e.bundleID == bundleID and isFree(e) then
            if e.title == title then
                return e
            end
            fallback = fallback or e
        end
    end
    return fallback
end

local function place(win, entry)
    local screen = screenByUUID(entry.screen)
    if not screen then
        return false
    end
    claims[entry] = win:id()
    win:setFrame(screen:fromUnitRect(entry.unit))
    return true
end

local function watchNewWindows(layout)
    if windowFilter then
        windowFilter:unsubscribeAll()
        windowFilter = nil
    end
    if not layout or #layout.windows == 0 then
        return
    end
    local apps, seen = {}, {}
    for _, e in ipairs(layout.windows) do
        if not seen[e.app] then
            seen[e.app] = true
            table.insert(apps, e.app)
        end
    end
    -- ponytail: scoped to the saved apps' names, because an unscoped hs.window.filter watches every app
    windowFilter = hs.window.filter.new(apps)
    windowFilter:subscribe(hs.window.filter.windowCreated, function(win)
        hs.timer.doAfter(NEW_WINDOW_DELAY, function()
            if win:id() and isTracked(win) then
                local entry = findEntry(win, layout.windows)
                if entry then
                    place(win, entry)
                end
            end
        end)
    end)
end

function M.save()
    local entries = {}
    for _, win in ipairs(hs.window.orderedWindows()) do
        if isTracked(win) then
            local app = win:application()
            local screen = win:screen()
            local u = screen:toUnitRect(win:frame())
            table.insert(entries, {
                bundleID = app:bundleID(),
                app = app:name(),
                title = win:title(),
                screen = screen:getUUID(),
                unit = { x = u.x, y = u.y, w = u.w, h = u.h }, -- plain table so hs.settings can store it
            })
        end
    end
    local layout = { screens = screenNames(), windows = entries }
    layouts[displaySetId()] = layout
    hs.settings.set(SETTINGS_KEY, layouts)
    claims = {}
    watchNewWindows(layout)
    toast.show({ icon = "🪟", title = "Window layout saved", detail = #entries .. " windows · " .. layout.screens })
end

function M.restore()
    local layout = layouts[displaySetId()]
    watchNewWindows(layout)
    if not layout then
        return
    end
    claims = {}
    local placed = 0
    for _, win in ipairs(hs.window.orderedWindows()) do
        if isTracked(win) then
            local entry = findEntry(win, layout.windows)
            if entry and place(win, entry) then
                placed = placed + 1
            end
        end
    end
    toast.show({ icon = "🪟", title = "Window layout restored", detail = placed .. " windows · " .. layout.screens })
end

function M.forget()
    layouts[displaySetId()] = nil
    hs.settings.set(SETTINGS_KEY, layouts)
    watchNewWindows(nil)
end

function M.getMenuItems()
    local layout = layouts[displaySetId()]
    return {
        { title = layout and ("Saved: " .. #layout.windows .. " windows · " .. layout.screens) or ("Unsaved: " .. screenNames()), disabled = true },
        { title = "Save layout for these displays", fn = M.save },
        { title = "Restore layout", fn = M.restore, disabled = not layout },
        { title = "Forget layout", fn = M.forget, disabled = not layout },
    }
end

function M.init(cfg)
    layouts = hs.settings.get(SETTINGS_KEY) or {}
    lastSetId = displaySetId()
    screenWatcher = hs.screen.watcher.new(function()
        if settleTimer then
            settleTimer:stop()
        end
        settleTimer = hs.timer.doAfter(SETTLE_SECONDS, function()
            local id = displaySetId()
            if id ~= lastSetId then
                lastSetId = id
                M.restore()
            end
        end)
    end):start()
    -- Watch new windows for the current display set, without moving the open ones on reload.
    watchNewWindows(layouts[displaySetId()])
    print("Window Layouts loaded")
    return M
end

function M.stop()
    if screenWatcher then
        screenWatcher:stop()
        screenWatcher = nil
    end
    if settleTimer then
        settleTimer:stop()
        settleTimer = nil
    end
    watchNewWindows(nil)
end

return M
