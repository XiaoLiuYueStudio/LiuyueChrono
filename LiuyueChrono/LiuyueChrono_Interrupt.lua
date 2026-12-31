-- ============================================================
-- 打断决策（规则表版，2026-11-01）
--
-- 目的：把"这个读条值不值得打断"从"一张手写名字白名单"升级为**可查数据的关键技能表**。
--
-- 数据来源：
--   · LiuyueChrono.BossAbilities.interrupts —— 11 条关键打断（category=="interrupt"，
-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
--   · APL.KICK_WHITELIST —— 原有手写白名单（13 条，按法术名）
--
-- 判定顺序（规则表）：
--   ① 非 BOSS 战 → 打断所有可打断（沿用原逻辑，由调用方处理）
--   ② 命中 interrupts 表（按 spellID）→ 关键打断
--   ③ 命中 KICK_WHITELIST（按法术名）→ 关键打断
--   ④ 其余 → 不打断
--
-- 接口：
--   I:IsKeyCast(castName, castID)  → true/false, 来源说明
--   I:Info(castID)                 → { boss, danger, note }
--   I:Diagnose()                   → 当前候选单位读条是否关键
-- ============================================================
local _, LiuyueChrono = ...

local I = {}
LiuyueChrono.Interrupt = I

local function DB()
    return LiuyueChrono.BossAbilities
end

local function whitelist()
    local APL = LiuyueChrono.APL
    return APL and APL.KICK_WHITELIST or nil
end

-- 关键打断信息（按 spellID）
function I:Info(castID)
    local d = DB()
    if not d or not d.interrupts or not castID then return nil end
    return d.interrupts[castID]
end

-- 能否按名字/ID 认定为"值得打断"
function I:IsKeyCast(castName, castID)
    if castID and self:Info(castID) then return true, "关键技能表" end
    local wl = whitelist()
    if wl and castName and wl[castName] then return true, "白名单" end
    return false, nil
end

-- 诊断：扫 target / focus / boss1..5，列出正在读条的单位与判定
function I:Diagnose()
    local lines = {}
    local units = { "target", "focus", "boss1", "boss2", "boss3", "boss4", "boss5" }
    local found = 0
    for _, u in ipairs(units) do
        if UnitExists(u) and not UnitIsDead(u) then
            local name, _, _, _, _, _, sp7, ni = UnitCastingInfo(u)
            if not name then
                name, _, _, _, _, _, sp7, ni = UnitChannelInfo(u)
            end
            if name then
                found = found + 1
                local isKey, src = self:IsKeyCast(name, sp7)
                local info = self:Info(sp7)
                local tag = isKey and ("关键·" .. tostring(src)) or "非关键"
                if info and info.boss then tag = tag .. "（" .. tostring(info.boss) .. "）" end
                lines[#lines + 1] = string.format("%s：%s　%s%s",
                    tostring(u), tostring(name), tag,
                    (ni and ni ~= false) and "　不可打断" or "")
            end
        end
    end
    if found == 0 then
        lines[#lines + 1] = "目标/焦点/BOSS 帧当前都没有读条"
    end
    local d = DB()
    local n = 0
    if d and d.interrupts then for _ in pairs(d.interrupts) do n = n + 1 end end
    lines[#lines + 1] = string.format("关键打断表 %d 条；名字白名单 %d 条", n,
        (function() local c = 0 local wl = whitelist() if wl then for _ in pairs(wl) do c = c + 1 end end return c end)())
    return lines
end
