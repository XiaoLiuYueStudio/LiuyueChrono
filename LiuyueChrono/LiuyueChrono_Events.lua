local _, LiuyueChrono = ...

local f = CreateFrame("Frame")
local m = {}

f:SetScript("OnEvent", function(self, event, ...)
    local cbs = m[event]
    if cbs then
        for _, cb in pairs(cbs) do
            cb(...)
        end
    end
end)

function LiuyueChrono:RegisterEvent(event, cb)
    if not m[event] then
        m[event] = {}
    end
    f:RegisterEvent(event)
    table.insert(m[event], cb)
end

function LiuyueChrono:UnregisterEvent(event, cb)
    if not m[event] then return end
    for i, h in ipairs(m[event]) do
        if h == cb then
            table.remove(m[event], i)
            break
        end
    end
    if #m[event] == 0 then
        m[event] = nil
        f:UnregisterEvent(event)
    end
end
