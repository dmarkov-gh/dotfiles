-- Hammerspoon config.
--
-- option+space: drop-down cmux on the active Space, filling the screen frame;
-- press again to hide.

-- Enables the `hs` CLI (installed by the cask as /opt/homebrew/bin/hs), so
-- config can be poked at from a shell: `hs -c 'hs.reload()'`.
require("hs.ipc")

-- Bundle ID, not the name: cmux.app also ships a `cmux` CLI.
local TERMINAL = "com.cmuxterm.app"

-- Fill the screen the mouse is on; `frame` excludes the menu bar and Dock.
local function positionTop(win)
    local screen = hs.mouse.getCurrentScreen() or hs.screen.mainScreen()
    win:setFrame(screen:frame())
end

-- Otherwise the hotkey on another Space switches to the terminal's Space.
-- Private CoreGraphics API, hence pcall.
local function moveToActiveSpace(win)
    local screen = hs.mouse.getCurrentScreen() or hs.screen.mainScreen()
    local target = hs.spaces.activeSpaceOnScreen(screen)
    if not target then return end

    for _, s in ipairs(hs.spaces.windowSpaces(win) or {}) do
        if s == target then return end
    end

    pcall(hs.spaces.moveWindowToSpace, win, target)
end

-- mainWindow() is nil when the only window is minimized.
local function anyWindow(app)
    local win = app:mainWindow()
    if win then return win end
    for _, w in ipairs(app:allWindows()) do
        if w:isStandard() then return w end
    end
end

local function place(win)
    moveToActiveSpace(win)
    positionTop(win)
    win:raise()
    win:focus()
end

-- Polls rather than a fixed delay: a cold launch restoring a session is slow.
local function whenWindowAppears(done)
    local tries = 0
    hs.timer.waitUntil(function()
        tries = tries + 1
        local app = hs.application.get(TERMINAL)
        return tries > 50 or (app and anyWindow(app)) ~= nil
    end, function()
        local app = hs.application.get(TERMINAL)
        local win = app and anyWindow(app)
        if win then done(win) end
    end, 0.1)
end

-- A setFrame in the same tick as unhide lands on an unmapped window and is lost.
local function showTerminal(app, win)
    app:unhide()
    if win:isMinimized() then win:unminimize() end
    app:activate()
    hs.timer.doAfter(0.05, function() place(win) end)
end

local function toggleTerminal()
    local app = hs.application.get(TERMINAL)

    if not app then
        hs.application.launchOrFocusByBundleID(TERMINAL)
        return whenWindowAppears(place)
    end

    local win = anyWindow(app)

    if not win then
        app:activate()
        if not app:selectMenuItem({ "File", "New Window" }) then
            hs.application.launchOrFocusByBundleID(TERMINAL)
        end
        return whenWindowAppears(place)
    end

    -- isHidden() checked explicitly: a hiding app still reports frontmost briefly.
    if not app:isHidden() and app:isFrontmost() and not win:isMinimized() then
        app:hide()
        return
    end

    showTerminal(app, win)
end

hs.hotkey.bind({ "alt" }, "space", toggleTerminal)

-- Global like dotfilesStatus: a local lets GC reap the menubar.
local okXdebug, xdebugOrErr = pcall(function() return require("xdebug-status") end)
xdebugStatus = okXdebug and xdebugOrErr or nil
if not okXdebug then
    hs.notify.new({ title = "xdebug-status failed", informativeText = tostring(xdebugOrErr) }):send()
end

-- Pull Zed forward when a debug session starts: it never asks macOS to
-- activate itself on a breakpoint, so a hit from another Space goes unnoticed.
-- Its GPU-drawn UI exposes no "stopped" state to accessibility, leaving the
-- adapter's socket as the only signal.
--
-- A rising count marks a new session; stepping reuses the connection, so focus
-- isn't yanked on every step. Orphaned adapters: see xdebug-status.lua.
local ZED_BUNDLE = "dev.zed.Zed"
local DEBUG_PORT = 9003
local FAST_INTERVAL = 1 -- adapter listening: a session may start any moment
local SLOW_INTERVAL = 15 -- Zed up, no adapter: nothing to race
local zedDebugConns = nil
local zedPortListening = nil

local function focusZed()
    local app = hs.application.get(ZED_BUNDLE)
    local win = app and app:mainWindow()
    if not win then return end

    app:unhide()
    app:activate()
    moveToActiveSpace(win)
    win:raise()
    win:focus()
end

-- ~0.1ms, against lsof's ~28ms scan of every process's fd table.
local function probePortOpen(done)
    local sock = hs.socket.new()
    if not sock then return done(true) end
    local settled = false
    local function settle(open)
        if settled then return end
        settled = true
        pcall(function() sock:disconnect() end)
        done(open)
    end
    sock:setCallback(function() end)
    pcall(function()
        sock:connect("127.0.0.1", DEBUG_PORT, function() settle(true) end)
    end)
    -- A refused connect is silent, so "closed" reads as absence after timeout.
    hs.timer.doAfter(0.3, function() settle(false) end)
end

-- hs.task, not hs.execute: the latter blocks the UI runloop for lsof's ~30ms.
local function runLsof()
    local task = hs.task.new("/usr/sbin/lsof", function(_, stdout)
        stdout = stdout or ""
        local listening = stdout:find("LISTEN", 1, true) ~= nil

        -- Re-pace before returning: an idle adapter doesn't warrant a 1s tick.
        if zedDebugWatcher then
            zedDebugWatcher:setNextTrigger(listening and FAST_INTERVAL or SLOW_INTERVAL)
        end

        -- Only on transitions: the indicator costs an extra lsof + ps.
        if listening ~= zedPortListening then
            zedPortListening = listening
            if xdebugStatus then xdebugStatus.refresh() end
        end

        if not listening then
            zedDebugConns = nil
            return
        end

        local count = 0
        for _ in stdout:gmatch("ESTABLISHED") do count = count + 1 end

        local previous = zedDebugConns
        zedDebugConns = count
        -- First tick only records a baseline; a drop just means sockets went away.
        if previous == nil or count <= previous then return end

        focusZed()
    end, { "-nP", "-iTCP:" .. DEBUG_PORT })
    if task then task:start() end
end

local function pollXdebugPort()
    probePortOpen(function(open)
        if open then return runLsof() end
        -- Nothing bound: skip lsof and re-pace, mirroring its no-listener branch.
        if zedDebugWatcher then zedDebugWatcher:setNextTrigger(SLOW_INTERVAL) end
        if zedPortListening ~= false then
            zedPortListening = false
            if xdebugStatus then xdebugStatus.refresh() end
        end
        zedDebugConns = nil
    end)
end

zedDebugWatcher = hs.timer.new(SLOW_INTERVAL, pollXdebugPort)

-- Gated on Zed: lsof scans every process's fd table, too costly to run always.
local function syncZedDebugWatcher()
    if hs.application.get(ZED_BUNDLE) then
        if not zedDebugWatcher:running() then
            zedDebugConns = nil
            zedPortListening = nil
            zedDebugWatcher:start()
        end
    elseif zedDebugWatcher:running() then
        zedDebugWatcher:stop()
        zedDebugConns = nil
        zedPortListening = nil
    end
    if xdebugStatus then xdebugStatus.refresh() end
end

-- `terminated` yields a dead object with nil bundleID; re-check rather than skip.
zedAppWatcher = hs.application.watcher.new(function(_, event, app)
    if event ~= hs.application.watcher.launched and event ~= hs.application.watcher.terminated then
        return
    end
    local bundle = app and app:bundleID()
    if bundle == nil or bundle == ZED_BUNDLE then
        syncZedDebugWatcher()
    end
end):start()

syncZedDebugWatcher()

-- Global: the module holds menubar userdata a local would let GC collect.
-- pcall'd so a broken indicator can't take down the hotkeys above.
local okStatus, statusOrErr = pcall(function() return require("dotfiles-status").start() end)
if okStatus then
    dotfilesStatus = statusOrErr
else
    hs.notify.new({ title = "dotfiles-status failed", informativeText = tostring(statusOrErr) }):send()
end


local okInput, inputOrErr = pcall(function() return require("input-source").start() end)
if okInput then
    inputSource = inputOrErr
else
    hs.notify.new({ title = "input-source failed", informativeText = tostring(inputOrErr) }):send()
end

local okActions, actionsOrErr = pcall(function() return require("actions").bind({ "cmd", "alt" }, "space") end)
actions = okActions and actionsOrErr or nil
if not okActions then
    hs.notify.new({ title = "actions failed", informativeText = tostring(actionsOrErr) }):send()
end

-- A failed module leaves a persistent red marker: its notification is easy to
-- miss, and a silently absent indicator reads like "nothing to report".
local failures = {}
if not okXdebug then table.insert(failures, "xdebug") end
if not okStatus then table.insert(failures, "dotfiles") end
if not okInput then table.insert(failures, "input") end
if not okActions then table.insert(failures, "actions") end

if #failures > 0 then
    configAlarm = hs.menubar.new()
    if configAlarm then
        configAlarm:setTitle(hs.styledtext.new("⚠ hs", {
            font = { name = "Menlo", size = 13 },
            color = { hex = require("theme").RED },
        }))
        configAlarm:setTooltip("failed: " .. table.concat(failures, ", "))
        configAlarm:setClickCallback(function() hs.toggleConsole() end)
    end
else
    hs.alert.show("hs reloaded", 0.7)
end
