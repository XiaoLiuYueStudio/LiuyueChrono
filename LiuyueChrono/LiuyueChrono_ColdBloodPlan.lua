-- ============================================================
-- 冷血时间表（刺杀贼，2026-11-04）
--
-- 用户的判定优先级：① 饰品 proc ② 攻强类 buff ③ 5 星 ④ 战斗剩余时间
-- 核心诉求：冷血 CD 长（180 秒），一次战斗能开几次是固定的；
--   能对齐饰品 proc 就等，对齐不了也要保证次数，绝不整场少开。
--
-- 做法（类似敏锐贼的消失爆发时间表）：
--   开战算一次计划：
--     T = 预计战斗时长（BossStrats.duration → 手动设置 → 血量/TTD 兜底）
--     N = floor(T / 冷血CD) + 1                     可用次数
--     deadline[k] = T - (N-k) * CD - 余量(15s)      第 k 次最晚必须开的时刻
--   战斗中：
--     · 现在还早（有富余）且没有 proc  → 等（CanWait）
--     · proc 出现                      → 立刻开（由循环的 proc 触发负责）
--     · 到了 deadline                  → 必须开（MustUseNow）
--
-- 只对刺杀生效时由循环调用；纯读取，不改变其他判定。
-- ============================================================
local _, LiuyueChrono = ...

local P = {}
LiuyueChrono.ColdBloodPlan = P

-- ============================================================
-- 饰品触发类型分档（2026-11-04）
--   stacking 叠层型：触发后攻强逐层叠加，要等叠够（纳鲁薄片 战斗专注）
--   burst     即满型：触发即满值，值得为它等（裁决/伟大/黑暗物质/死亡之钟）
--   random    随机型：触发间隔不稳定，不为它等待
-- 物品ID用于判断「当前装备里有没有这类饰品」
-- ============================================================
local STACKING_ITEMS = {
    [34427] = true,   -- 灰暗的纳鲁薄片（战斗专注 45040，10 层 ×108 攻强 / 20 秒）
}
local RANDOM_ITEMS = {
    -- 预留：以后遇到触发间隔明显不稳定的饰品填这里（例：[xxxxx] = true）
}

local function equippedHas(list)
    for _, slot in ipairs({ 13, 14 }) do
        local id = GetInventoryItemID and GetInventoryItemID("player", slot)
        if id and list[id] then return true end
    end
    return false
end

local CB_CD = 180          -- 冷血冷却（秒）
local MARGIN = 15          -- 最晚时限余量
local state = nil

local function getDuration()
    -- ① 策略表预计时长（最可信）
    local BS = LiuyueChrono.BossStrats
    local CS = LiuyueChrono.CombatState
    if BS and BS.GetStrategy and CS then
        local st = BS:GetStrategy(CS:UnitNameCached("target") or "", LiuyueChrono.currentEncounterID or 0)
        if st and tonumber(st.duration) and st.duration > 0 then return tonumber(st.duration) end
    end
    -- ② 手动设置
    local manual = tonumber(LiuyueChrono:GetConfig("manualBossTime"))
    if manual and manual > 0 then return manual end
    return 0
end

local function getTrinketICD()
    local CS = LiuyueChrono.CombatState
    if CS and CS.GetPassiveProcCD then
        local ok, v = pcall(CS.GetPassiveProcCD, CS)
        if ok and tonumber(v) and v > 0 then return tonumber(v) end
    end
    return 45     -- 默认 45 秒 ICD（裁决/伟大一类）
end

-- ============================================================
-- 战斗专注（灰暗的纳鲁薄片，buff 45040）：攻强是「逐次叠加」的
--   触发瞬间只有 +108，叠满 10 层才 +1080（约 12~15 秒）
--   → 冷血不该在触发瞬间开，应等叠到 6 层以上，或窗口快结束（剩余 ≤8 秒）时必须开
-- ============================================================
local SLIVER_BUFF = 45040
local SLIVER_MIN_STACKS = 6
local SLIVER_MIN_REMAIN = 8

-- 返回 层数, 剩余秒数（没有该 buff 时返回 0, 0）
function P:SliverStacks()
    if not UnitBuff then return 0, 0 end
    for i = 1, 32 do
        local name, _, count, _, _, expireMS, _, _, _, spellID = UnitBuff("player", i)
        if not name then break end
        if spellID == SLIVER_BUFF then
            local remain = expireMS and ((expireMS / 1000) - GetTime()) or 0
            return math.max(1, tonumber(count) or 1), math.max(0, remain)
        end
    end
    return 0, 0
end

-- ============================================================
-- 薄片触发时刻学习（2026-11-04）
--   触发是概率性的（有几率 + 45 秒 ICD），固定网格会排空。
--   这里记实测：本场每次「战斗专注」结束时刻 + 平均间隔 → 预估下次触发时刻。
--   样本 <2 次时退化为 ICD 兜底（45 秒）。
-- ============================================================
local procSeen = false
local procStarts = {}
local procEnds = {}
local procGaps = {}

local function updProcLearning(stacks, remain)
    local now = GetTime()
    if stacks > 0 and not procSeen then
        procSeen = true
        local last = procEnds[#procEnds]
        if last then procGaps[#procGaps + 1] = now - last end
        procStarts[#procStarts + 1] = now
    elseif stacks <= 0 and procSeen then
        procSeen = false
        procEnds[#procEnds + 1] = now
    end
end

-- 预估「下次触发还要多久」（秒）；没有样本时按 ICD 兜底
function P:NextProcIn()
    local icd = (state and state.icd) or 45
    local lastEnd = procEnds[#procEnds]
    if not lastEnd then
        -- 还没触发过：从开战算起，最多等一个 ICD
        local started = (state and state.started) or 0
        return math.max(0, icd - (GetTime() - started))
    end
    local avg
    if #procGaps >= 2 then
        local sum = 0
        for _, g in ipairs(procGaps) do sum = sum + g end
        avg = sum / #procGaps
    else
        avg = icd
    end
    return math.max(0, (lastEnd + avg) - GetTime())
end

-- 样本统计（诊断用）
function P:ProcStats()
    local avg = 0
    if #procGaps > 0 then
        local sum = 0
        for _, g in ipairs(procGaps) do sum = sum + g end
        avg = sum / #procGaps
    end
    return #procStarts, #procEnds, avg
end

-- 当前装备里是否有「叠层型」饰品（这类不为它等待 proc）
function P:HasStackingTrinket()
    return equippedHas(STACKING_ITEMS)
end

-- 当前装备里是否有「随机型」饰品（同样不为它等待）
function P:HasRandomTrinket()
    return equippedHas(RANDOM_ITEMS)
end

-- 是否应该因为「还没叠满」而憋着
function P:SliverHoldNow()
    local stacks, remain = self:SliverStacks()
    updProcLearning(stacks, remain)
    if stacks <= 0 then return false end                 -- 没触发，不管
    if remain <= SLIVER_MIN_REMAIN then return false end -- 窗口快结束，必须开
    if stacks >= SLIVER_MIN_STACKS then return false end -- 已叠够，放行
    return true                                          -- 还在叠，等一下
end

-- 开战算计划
function P:Reset(combatTime)
    local T = getDuration()
    if T <= 0 then
        state = nil
        return
    end
    local n = math.floor(T / CB_CD) + 1
    local plan = {}
    for k = 1, n do
        plan[k] = T - (n - k) * CB_CD - MARGIN
    end
    local id = (LiuyueChrono.APL and LiuyueChrono.APL.ID and LiuyueChrono.APL.ID.ColdBlood) or 0
    local CW = LiuyueChrono.CastWatch
    local base = (id > 0 and CW and CW.PlayerCastCount and CW:PlayerCastCount(id)) or 0
    state = { T = T, n = n, plan = plan, icd = getTrinketICD(),
              started = combatTime or 0, base = base, id = id }
end

-- 本场已用次数（CastWatch 差值，精确）
function P:UsesNow()
    if not state or not state.id or state.id == 0 then return 0 end
    local CW = LiuyueChrono.CastWatch
    if not (CW and CW.PlayerCastCount) then return 0 end
    local c = CW:PlayerCastCount(state.id) or 0
    return math.max(0, c - (state.base or 0))
end

function P:Info()
    return state
end

-- 现在这一发的最晚时限（没计划就返回 nil = 不限制）
function P:DeadlineNow(usesDone)
    if not state then return nil end
    if usesDone == nil then usesDone = self:UsesNow() end
    local k = (usesDone or 0) + 1
    return state.plan[k]
end

-- 是否必须现在开（已到最晚时限）
function P:MustUseNow(combatTime, usesDone)
    if usesDone == nil then usesDone = self:UsesNow() end
    local d = self:DeadlineNow(usesDone)
    if not d then return false end
    return (combatTime or 0) >= d
end

-- 是否还能再等等（有富余、且后面预期还有 proc 窗口）
function P:CanWait(combatTime, usesDone)
    if usesDone == nil then usesDone = self:UsesNow() end
    local d = self:DeadlineNow(usesDone)
    if not d then return true end                 -- 没计划，保持原逻辑
    local now = combatTime or 0
    if now >= d then return false end             -- 到时限了，不能等
    -- 剩余时间还够开满吗？
    local remain = state.T - now
    local left = state.n - (usesDone or 0)
    if left <= 0 then return true end
    if remain <= left * CB_CD * 0.8 then return false end   -- 时间不够开满 → 不能等
    -- 叠层型/随机型饰品：触发时刻不可靠，不为它等待（来了就就地利用）
    if self:HasStackingTrinket() or self:HasRandomTrinket() then
        -- 除非 proc 已经在身（此时由 SliverHoldNow 决定是否等叠层）
        local stacks = self:SliverStacks()
        if stacks <= 0 then return false end
    end
    -- 还要等得到下一次 proc 才有等的意义：预计 proc 晚于本发最晚时限 → 别等
    local eta = self:NextProcIn()
    if eta and eta > (d - now) then return false end
    return true
end

-- 诊断文本（/lyc cbp）
function P:Report(combatTime, usesDone)
    if not state then
        LiuyueChrono:Print("冷血计划：无（缺战斗时长数据）")
        return
    end
    local parts = {}
    for k = 1, state.n do
        parts[#parts + 1] = string.format("第%d次最晚 %.0fs", k, state.plan[k])
    end
    LiuyueChrono:Print(string.format("冷血计划：预计 %.0fs 可开 %d 次｜饰品ICD %ds｜%s",
        state.T, state.n, state.icd, table.concat(parts, " / ")))
    LiuyueChrono:Print(string.format("  当前 %.0fs 已用 %d 次｜能等=%s 必须开=%s",
        combatTime or 0, usesDone or 0,
        tostring(self:CanWait(combatTime, usesDone)), tostring(self:MustUseNow(combatTime, usesDone))))
end


-- 进战时自动算一次计划（重新进战=新的一场）
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:RegisterEvent("ENCOUNTER_START")
    f:SetScript("OnEvent", function() P:Reset(0) end)
end
