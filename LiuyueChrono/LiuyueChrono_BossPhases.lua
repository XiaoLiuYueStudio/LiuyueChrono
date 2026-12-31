-- ============================================================
-- BOSS 阶段推测（数据驱动，2026-11-01）
--
-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
--   phases = { { p=1, trig="combat_start", note="站桩阶段" },
--              { p=2, trig="spell", trigID=69076, note="骨风暴旋风阶段" },
--              { p=2, trig="buff_remove", trigID=70842, note="护盾破" } }
--
-- 本文件只做**只读推测**，不改变任何循环行为：
--   · Phase:List(bossName)      → 阶段列表
--   · Phase:Guess(bossName)     → 依据当前可见状态推测阶段（返回 phase 条目 + 依据）
--   · Phase:Note(bossName)      → 当前阶段的中文说明
--
-- 推测规则（保守，宁可返回 nil 也不瞎猜）：
--   ① 有 buff_remove 触发器且目标身上已无该 buff → 判该阶段
--   ② 有 spell 触发器且目标正在读该技能 → 判该阶段
--   ③ 都不满足 → 返回 combat_start 阶段（P1）
-- ============================================================
local _, LiuyueChrono = ...

local P = {}
LiuyueChrono.BossPhase = P

local function DB()
    return LiuyueChrono.BossAbilities
end

-- 当前目标对应的 BOSS 名字（先看 target，再扫 boss1..5）
local function CurrentBossName()
    local names = {}
    local tn = UnitName and UnitName("target")
    if tn then names[#names + 1] = tn end
    for i = 1, 5 do
        local n = UnitName and UnitName("boss" .. i)
        if n then names[#names + 1] = n end
    end
    local d = DB()
    if not d or not d.bosses then return nil end
    for _, n in ipairs(names) do
        if d.bosses[n] then return n end
    end
    return names[1]
end

function P:List(bossName)
    local d = DB()
    local b = d and bossName and d.bosses[bossName]
    return b and b.phases or nil
end

-- 目标身上是否有某 buff（按 spellID 扫，最多 40 个）
local function unitHasBuff(unit, spellID)
    if not unit or not spellID or not UnitBuff then return nil end
    for i = 1, 40 do
        local nm, _, _, _, _, _, _, _, _, sid = UnitBuff(unit, i)
        if not nm then break end
        if sid == spellID then return true, nm end
    end
    return false
end

function P:Guess(bossName)
    bossName = bossName or CurrentBossName()
    local list = self:List(bossName)
    if not list or #list == 0 then return nil end

    -- ② 正在读某技能
    local castName = select(1, (UnitCastingInfo and UnitCastingInfo("target")) or nil)
    local castID
    if UnitCastingInfo then
        local _, _, _, _, _, _, _, _, sid = UnitCastingInfo("target")
        castID = sid
    end

    for _, ph in ipairs(list) do
        if ph.trig == "spell" and ph.trigID then
            if castID == ph.trigID then return ph, "目标正在读该技能" end
        end
    end

    -- ① buff 已消失
    for _, ph in ipairs(list) do
        if ph.trig == "buff_remove" and ph.trigID then
            local has = unitHasBuff("target", ph.trigID)
            if has == false then return ph, "目标已无该 buff" end
        end
    end

    -- ③ 默认第一个（combat_start）
    for _, ph in ipairs(list) do
        if ph.trig == "combat_start" then return ph, "默认起始阶段" end
    end
    return list[1], "默认第一段"
end

function P:Note(bossName)
    local ph, why = self:Guess(bossName)
    if not ph then return nil end
    return string.format("P%s %s（%s）", tostring(ph.p or "?"), tostring(ph.note or ""), tostring(why))
end

-- 诊断用一整行
function P:Diagnose()
    local name = CurrentBossName()
    if not name then return "阶段推测：无目标" end
    local list = self:List(name)
    if not list then return string.format("阶段推测：%s 未收录", tostring(name)) end
    local line = self:Note(name) or "未知"
    return string.format("阶段推测：%s 共 %d 段，当前 %s", tostring(name), #list, line)
end
