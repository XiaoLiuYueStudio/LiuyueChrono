-- SPDX-License-Identifier: GPL-3.0-only
local api = LiuyueChronoAPI
if not api or api.version ~= 1 then return end
api.RegisterHint("priest_guard", function(s)
    if s.enabled and s.combat and s.class == "PRIEST" and s.health <= 35 then
        return "血量较低，注意自保"
    end
end)
