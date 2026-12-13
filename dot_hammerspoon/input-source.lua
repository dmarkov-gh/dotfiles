-- Karabiner turns a tapped right shift into f19; left shift stays raw so
-- apps see it tapped (Zed's shift-shift).

local M = {}

-- setLayout is a no-op when a text field has a stale input context, so the
-- result is read back and retried once on the next runloop turn.
local function cycle()
    local ids = hs.keycodes.layouts(true)
    local names = hs.keycodes.layouts()
    if #ids < 2 then return end

    local current = hs.keycodes.currentSourceID()
    local next = 1
    for i, id in ipairs(ids) do
        if id == current then next = i % #ids + 1 end
    end

    local id = ids[next]
    hs.keycodes.setLayout(names[next])

    hs.timer.doAfter(0.05, function()
        if hs.keycodes.currentSourceID() ~= id then
            hs.keycodes.currentSourceID(id)
        end
    end)
end

function M.start()
    M.hotkeys = {
        hs.hotkey.bind({}, "f19", cycle),
    }
    return M
end

return M
