-- ============================================================================
-- 冷却计划（CDPlan）：爆发 / 工程手套 时间表 + 战斗内修正
--   2026-11-14 用户定案方向：先按"战斗时长"预先排一张表（什么时候放爆发、手套跟不跟），
--   战斗里再用实际 TTD / 实际 CD 修正，保证"手套用在爆发窗口上，其余时间卡 CD"。
--   与「敏锐贼 消失时间表 / BossClock 首伤计时」同一套思路：
--     · 时间基准 = BossClock（首伤起算），没有则用 combatTime
--     · 表是"计划"，战斗内允许改；偏离过大就重建（Correct）
--   规则（用户口径）：
--     还剩的下一次爆发在"手套 CD 之内"→ 憋着对齐
--     等不到下一次爆发 / 爆发前手套能转好 → 立刻卡 CD 用
-- ============================================================================
LiuyueChrono.CDPlan = LiuyueChrono.CDPlan or {}
local P = LiuyueChrono.CDPlan

local DEFAULT_GLOVE_CD = 60      -- 超级加速器典型 CD（拿到实物后按实际 duration 覆盖）
local USE_MARGIN       = 1.5     -- 手感余量（网络/反应）
local REBUILD_DELTA    = 15      -- TTD 变化超过这个值才重建表（防止每帧抖）

-- 【11-14 用户定案】嗜血/英勇期间不开手套的专精（急速已很高，手套收益递减）
--   法师两系、萨满两系走这条；其他专精照常（要加就改这张表）
local BLOODLUST_NO_GLOVES = {
    fire_mage    = true,
    frost_mage   = true,
    elemental    = true,
    enhancement  = true,
}

-- 嗜血 / 英勇（3.3.5：联盟英勇 32182 / 部落嗜血 2825）
local BLOODLUST_IDS = { 2825, 32182 }

-- 【11-14 用户定案】临死倾泻：Boss 血量 ≤ 这个百分比 → 手套该用就用（不再等爆发）
--   多 Boss 战（BossStrats.MutiTargetEncounterIDlist）不走这条，避免"打死一个不算结束"
local DEFAULT_EXECUTE_HP = 15

-- ------------------------------------------------------------
-- 各专精"爆发技能"定义：名字优先（魔改服 ID 会漂移），cd 是典型值，
-- 运行时以客户端 GetSpellCooldown 为准，这里只在"没学到/读不到"时兜底。
-- 治疗/坦克专精标 aligned=false：手套一律卡 CD（不看爆发窗）。
-- ------------------------------------------------------------
local BURSTS = {
    -- 盗贼
    assassination      = { { name = "冷血", cd = 180 }, { name = "杀戮盛宴", cd = 120 }, { name = "剑刃乱舞", cd = 120 } },
    combat             = { { name = "冲动", cd = 180 }, { name = "剑刃乱舞", cd = 120 } },
    subtlety           = { { name = "暗影之舞", cd = 60 }, { name = "冷血", cd = 180 } },
    -- 战士
    arms_warrior       = { { name = "利刃风暴", id = 46924, cd = 45 }, { name = "鲁莽", id = 1719, cd = 300 } },
    fury_warrior       = { { name = "死亡之愿", id = 12292, cd = 120.6 }, { name = "鲁莽", id = 1719, cd = 201 } },
    protection_warrior = { aligned = false },
    -- 骑士
    retribution        = { { name = "复仇之怒", cd = 120 } },
    protection         = { { name = "复仇之怒", cd = 120 } },
    holy_paladin       = { aligned = false },
    -- 德鲁伊
    feral_cat          = { { name = "狂暴", cd = 180 } },
    feral_bear         = { aligned = false },
    balance            = { { name = "星辰坠落", cd = 90 }, { name = "月蚀" } },
    resto_druid        = { aligned = false },
    -- 猎人
    marksmanship       = { { name = "急速射击", cd = 180 }, { name = "准备就绪", cd = 120 } },
    survival           = { { name = "急速射击", cd = 180 } },
    beast_mastery      = { { name = "野性呼唤", cd = 300 }, { name = "急速射击", cd = 180 } },
    -- 法师
    frost_mage         = { { name = "冰冷血脉", cd = 180 } },
    fire_mage          = { { name = "燃烧", cd = 180 }, { name = "冰冷血脉", cd = 180 } },
    -- 术士
    affliction         = { aligned = false },
    demonology         = { { name = "恶魔变形", cd = 180 } },
    destruction        = { aligned = false },
    -- 牧师
    shadow             = { { name = "暗影恶魔", cd = 300 }, { name = "心灵专注", cd = 180 } },
    discipline         = { aligned = false },
    -- 萨满
    elemental          = { { name = "元素掌握", cd = 120 }, { name = "火元素图腾", cd = 600 } },
    -- 死骑
    frost_dk           = { { name = "铜墙铁壁", cd = 60 }, { name = "符文武器增效", cd = 120 } },
    blood_dk           = { { name = "符文武器增效", cd = 120 } },
    unholy_dk          = { { name = "召唤石像鬼", cd = 180 }, { name = "符文武器增效", cd = 120 } },
}

-- 治疗 / 坦克（手套卡 CD，不做对齐）
for _, k in ipairs({ "holy_paladin", "discipline", "resto_druid", "resto_shaman",
                     "protection", "protection_warrior", "feral_bear", "blood_dk" }) do
    if not BURSTS[k] then BURSTS[k] = { aligned = false } end
end

local state = {
    key = nil,            -- 当前专精 key
    def = nil,            -- 爆发定义
    gloveCD = DEFAULT_GLOVE_CD,
    builtAt = 0,          -- 建表时的 GetTime
    fightDur = 0,         -- 建表用的战斗总时长（相对 now）
    bursts = {},          -- { {t=秒, name=}, ... } 相对建表时刻
    gloves = {},          -- { {t=秒, aligned=bool}, ... }
    ttdSnap = nil,        -- 建表时的 TTD（修正用）
}

-- 憋计时（Build 时清零；手套用掉/未就绪时清零）
local holdSince = nil
local forcedCount = 0

-- ------------------------------------------------------------
-- 工具
-- ------------------------------------------------------------
local function ActiveKey()
    local R = LiuyueChrono.Registry
    local key = R and R.ResolveActivePlan and R.ResolveActivePlan()
    if not key and LiuyueChronoCommunityDB then key = LiuyueChronoCommunityDB.selectedSpec end
    return key
end

local function NowBase()
    local BC = LiuyueChrono.BossClock
    if BC and BC.IsEngaged and BC:IsEngaged() then return BC:Time() end
    return LiuyueChrono._combatTime or 0
end

local function armsEnabled(b)
    local L=LiuyueChrono
    return IsSpellKnown(b.id) and L:GetSpecConfig("autoBurst")~=false
        and L:GetSpecConfig("enableAutoBurst")~=false
        and L:GetSpecConfig(b.id==46924 and "autoBladestorm" or "autoRecklessness")~=false
        and (not L.RotationSkills or L.RotationSkills.Allowed("arms_warrior",b.id))
end

local function BurstCDLeft(b)
    local CS = LiuyueChrono.CombatState
    if not CS or not b then return nil end
    local id = b.id
    if not id and b.name and CS.GetSpellIDByName then
        local ok, v = pcall(CS.GetSpellIDByName, CS, b.name)
        if ok then id = v end
    end
    if not id then return nil end
    return (CS:GetSpellCD(id) or 0)
end

function P:DefineBurst(b)
    if not b then return end
    if b.id or not b.name then return end
    local CS = LiuyueChrono.CombatState
    if CS and CS.GetSpellIDByName then
        local ok, id = pcall(CS.GetSpellIDByName, CS, b.name)
        if ok and id then b.id = id end
    end
    if not b.id then
        -- 兜底：客户端按名字查不到时，用 GetSpellInfo 反查（部分客户端不提供名字查 ID）
        b.id = nil
    end
end

-- ------------------------------------------------------------
-- 建表：按"剩余战斗时长"从最后一次爆发往回排
-- ------------------------------------------------------------
function P:Build(force)
    holdSince = nil            -- 重建计划时重置"已憋多久"
    local key = ActiveKey()
    local def = key and BURSTS[key] or nil
    local now = GetTime()
    local ttd = nil
    local CS = LiuyueChrono.CombatState
    if CS and CS.GetTargetDeadTime then
        local v = CS:GetTargetDeadTime()
        if type(v) == "number" and v > 0 and v < 900 then ttd = v end
    end
    if not ttd then
        local mt = LiuyueChrono:GetConfig("manualBossTime")
        if type(mt) == "number" and mt > 0 then ttd = mt - NowBase() end
    end
    if not ttd or ttd <= 0 then ttd = nil end

    if def and def.aligned == false then
        -- 治疗/坦克：不排爆发，手套纯卡 CD
        state.key, state.def, state.builtAt, state.fightDur = key, def, now, ttd or 0
        state.bursts, state.gloves, state.ttdSnap = {}, {}, ttd
        local g = 0
        if ttd then
            while g <= ttd do
                state.gloves[#state.gloves + 1] = { t = g, aligned = false }
                g = g + state.gloveCD
            end
        end
        return state
    end

    -- 爆发时间轴（相对现在）：CD 好了就是 0，否则 bCD
    local bursts = {}
    if def then
        for _, b in ipairs(def) do
            self:DefineBurst(b)
            local left = BurstCDLeft(b) or 0
            local cd = b.cd or 180
            local enabled = true
            if key == "arms_warrior" then
                enabled=armsEnabled(b)
                if enabled and GetSpellCooldown then
                    local _,duration=GetSpellCooldown(b.id)
                    if duration and duration>=30 then cd=duration end
                end
            elseif key == "fury_warrior" then
                -- 第一次出手前按 P7 常见减冷却天赋估计。之后优先用该角色真实的完整冷却，剔除公共冷却。
                local _, duration = GetSpellCooldown(b.id)
                if duration and duration >= 30 then cd = duration end
                enabled = IsSpellKnown(b.id) and LiuyueChrono:GetSpecConfig("autoBurst") ~= false
                    and (not LiuyueChrono.RotationSkills or LiuyueChrono.RotationSkills.Allowed(key, b.id))
            end
            if ttd and enabled then
                local t = left
                while t <= ttd do
                    bursts[#bursts + 1] = { t = t, name = b.name or "?" }
                    t = t + cd
                end
            end
        end
        table.sort(bursts, function(a, b) return a.t < b.t end)
    end

    -- 手套时间轴：从最后一次爆发往回推 —— 每次爆发都配一次手套，
    -- 中间多出来的手套按 CD 落在"两次爆发之间"（卡 CD 用）
    local gloves = {}
    if ttd then
        -- 第一步：每次爆发都配一次手套（对齐点）
        for _, b in ipairs(bursts) do
            if b.t >= 0 and b.t <= ttd then
                gloves[#gloves + 1] = { t = b.t, aligned = true }
            end
        end
        -- 第二步：空档按手套 CD 补"卡 CD 点"（离对齐点太近就跳过，留给爆发）
        local t = 0
        while t <= ttd do
            local tooClose = false
            for _, g in ipairs(gloves) do
                if math.abs(g.t - t) < state.gloveCD * 0.5 then tooClose = true break end
            end
            if not tooClose then
                gloves[#gloves + 1] = { t = t, aligned = false }
            end
            t = t + state.gloveCD
        end
        table.sort(gloves, function(a, b) return a.t < b.t end)
    end

    state.key, state.def, state.builtAt, state.fightDur = key, def, now, ttd or 0
    state.bursts, state.gloves, state.ttdSnap = bursts, gloves, ttd
    return state
end

-- ------------------------------------------------------------
-- 战斗内修正：TTD 变化过大 / 专精换了 / 表太旧 → 重建
-- ------------------------------------------------------------
function P:Correct()
    local key = ActiveKey()
    local CS = LiuyueChrono.CombatState
    local ttd = nil
    if CS and CS.GetTargetDeadTime then
        local v = CS:GetTargetDeadTime()
        if type(v) == "number" and v > 0 and v < 900 then ttd = v end
    end
    local stale = (key ~= state.key)
    if not stale and ttd and state.ttdSnap and math.abs(ttd - state.ttdSnap) > REBUILD_DELTA then stale = true end
    if not stale and state.builtAt > 0 and (GetTime() - state.builtAt) > 30 then stale = true end
    if stale then self:Build(true) end
end

-- ------------------------------------------------------------
-- 决策：现在该不该放手套
--   返回 true  = 现在就用（卡 CD）
--   返回 false = 憋着，等爆发
-- ------------------------------------------------------------
-- ============================================================
-- 兜底常量
--   HOLD_MAX：连续"该憋"超过这么多秒 → 强制放（防爆发一直不来 / CD 读不到）
-- ============================================================
local DEFAULT_HOLD_MAX = 15

-- 当前是否在嗜血/英勇里
function P:InBloodlust()
    local CS = LiuyueChrono.CombatState
    if not CS or not CS.GetBuff then return false end
    for _, id in ipairs(BLOODLUST_IDS) do
        local ok, rem = pcall(CS.GetBuff, CS, "player", id, "HELPFUL")
        if ok and type(rem) == "number" and rem ~= 0 then return true end
    end
    return false
end

-- 当前专精是否"嗜血期不开手套"
-- 【11-14】默认值来自 BLOODLUST_NO_GLOVES（法师两系 + 萨满两系）；
--   用户可在专精设置里单独改（glovesNoBloodlust），未设置时按默认表
-- 默认是否嗜血期不开（法师/萨满两系），供设置界面显示默认勾选状态
function P:BloodlustDefault()
    local key = state.key or ActiveKey()
    return BLOODLUST_NO_GLOVES[key] == true
end

function P:BloodlustBlocksGloves()
    local cfg = LiuyueChrono:GetSpecConfig("glovesNoBloodlust")
    if cfg ~= nil then return cfg == true end
    return BLOODLUST_NO_GLOVES[state.key] == true
end

-- 临死倾泻：Boss 血量 ≤ 阈值，且不是多 Boss 战
function P:InExecuteWindow()
    local APL = LiuyueChrono.APL
    if not APL or not APL.GetHPPercent then return false end
    local ok, hp = pcall(APL.GetHPPercent, APL, "target")
    if not ok or type(hp) ~= "number" then return false end
    local thr = tonumber(LiuyueChrono:GetConfig("glovesExecuteHp")) or DEFAULT_EXECUTE_HP
    if hp <= 0 or hp > thr then return false end
    -- 多 Boss 战不走临死倾泻（BossStrats 里已登记的多人目标遭遇）
    local BSx = LiuyueChrono.BossStrats
    local enc = LiuyueChrono.currentEncounterID or 0
    if BSx and BSx.IsMultiTargetEncounter then
        local okM, multi = pcall(BSx.IsMultiTargetEncounter, BSx, enc)
        if okM and multi then return false end
    end
    return true
end

function P:HoldMax()
    local cfg = LiuyueChrono:GetConfig("glovesHoldMax")
    if type(cfg) == "number" and cfg > 0 then return cfg end
    return state.holdMax or DEFAULT_HOLD_MAX
end

function P:SetHoldMax(v)
    if type(v) == "number" and v > 0 then state.holdMax = v end
end

function P:ShouldUseGlovesNow(gloveCDLeft, specWindow)
    local now = GetTime()
    -- 手套没好：清空憋计时
    if (gloveCDLeft or 0) > 0 then holdSince = nil return false end

    local function useNow()
        holdSince = nil
        return true
    end

    -- ---------- 策略①：嗜血/英勇期间不开（法师/萨满等），也不计入憋计时 ----------
    if self:BloodlustBlocksGloves() and self:InBloodlust() then
        holdSince = nil
        return false
    end

    -- ---------- 策略②：临死倾泻——Boss 血量到阈值就立刻用，不再等爆发 ----------
    -- 专精确认的窗口仅替代通用等待，保留用户设定的嗜血禁用和上方冷却检查。
    if specWindow or self:InExecuteWindow() then return useNow() end

    -- ---------- 决策主体（全是"立刻放"的兜底分支） ----------
    local def = state.def
    local best = nil
    local decided = false
    local verdictUse = false

    if not def or def.aligned == false then
        decided, verdictUse = true, true                       -- 兜底① 治疗/坦克/无爆发定义 → 卡 CD
    else
        local CS = LiuyueChrono.CombatState
        if not CS then
            decided, verdictUse = true, true                   -- 兜底① CS 不可用 → 卡 CD
        else
            for _, b in ipairs(def) do
                local left = (state.key~="arms_warrior" or armsEnabled(b)) and BurstCDLeft(b)
                if left then
                    if left <= 0 then decided, verdictUse = true, true end   -- 爆发当帧：同开
                    if not best or left < best then best = left end
                end
            end
            if not decided then
                if not best then
                    decided, verdictUse = true, true           -- 兜底② 读不到爆发 CD → 卡 CD
                else
                    local ttd = nil
                    if CS.GetTargetDeadTime then
                        local v = CS:GetTargetDeadTime()
                        if type(v) == "number" and v > 0 and v < 900 then ttd = v end
                    end
                    if ttd and ttd < best then
                        decided, verdictUse = true, true        -- 兜底③ 等不到下次爆发 → 卡 CD
                    elseif best > (gloveCDLeft or 0) + state.gloveCD + USE_MARGIN then
                        decided, verdictUse = true, true        -- 兜底④ 手套会在爆发前转好 → 先卡 CD
                    end
                end
            end
        end
    end

    if decided and verdictUse then return useNow() end

    -- ---------- 兜底⑤：憋太久 → 强制放 ----------
    if not holdSince then holdSince = now end
    local held = now - holdSince
    if held >= self:HoldMax() then
        holdSince = nil
        forcedCount = forcedCount + 1
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("CDPLAN", "手套已等 %.1fs 仍未等到爆发，强制卡 CD 放（本场第 %d 次）", held, forcedCount)
        end
        return true
    end
    return false
end

-- ------------------------------------------------------------
-- 诊断
-- ------------------------------------------------------------
function P:Status()
    local out = {}
    out[#out + 1] = string.format("专精 key = %s（爆发定义：%s）", tostring(state.key),
        state.def and (state.def.aligned == false and "卡CD（治疗/坦克）" or (#state.def .. "个")) or "无")
    out[#out + 1] = string.format("建表时刻 = %.1fs 前｜战斗总时长 = %s｜手套 CD = %.0fs",
        state.builtAt > 0 and (GetTime() - state.builtAt) or -1,
        state.fightDur > 0 and string.format("%.0fs", state.fightDur) or "未知", state.gloveCD)
    if #state.bursts > 0 then
        local parts = {}
        for i, b in ipairs(state.bursts) do
            if i > 8 then parts[#parts + 1] = "…" break end
            parts[#parts + 1] = string.format("%.0fs(%s)", b.t, tostring(b.name))
        end
        out[#out + 1] = "爆发时间表 = " .. table.concat(parts, " ")
    else
        out[#out + 1] = "爆发时间表 = （空）"
    end
    if #state.gloves > 0 then
        local parts = {}
        for i, g in ipairs(state.gloves) do
            if i > 10 then parts[#parts + 1] = "…" break end
            parts[#parts + 1] = string.format("%.0fs%s", g.t, g.aligned and "(对齐)" or "")
        end
        out[#out + 1] = "手套时间表 = " .. table.concat(parts, " ")
    else
        out[#out + 1] = "手套时间表 = （空，时长未知时走实时判定）"
    end
    out[#out + 1] = string.format("策略：本专精受「嗜血期不开」约束=%s（当前嗜血中=%s）｜临死倾泻=血量≤%s%% 且非多Boss战",
        tostring(self:BloodlustBlocksGloves()), tostring(self:InBloodlust()),
        tostring(tonumber(LiuyueChrono:GetConfig("glovesExecuteHp")) or DEFAULT_EXECUTE_HP))
    out[#out + 1] = string.format("兜底：憋上限 %ds（超时强制放，本场已触发 %d 次）｜TTD 未知 / 爆发CD读不到 → 直接卡 CD",
        self:HoldMax(), forcedCount)
    return out
end

-- 每帧轻量调用：专精变了 / TTD 变化超过阈值 / 表超过 30 秒 → 重建
function P:Tick()
    local ok, err = pcall(self.Correct, self)
    return ok
end

-- ============================================================
-- 给药水用：当前专精"主爆发窗"的 (CD剩余, 剩余时长, 是否允许)
--   取定义里第一个能读到 CD 的爆发技能；读不到就返回 999（=不形成窗口）
-- ============================================================
function P:GetBurstWindowForPotion()
    local key=ActiveKey()
    if key=="arms_warrior" and not LiuyueChrono.Util.SceneBurstOK() then return 999,0,false end
    if key=="arms_warrior" or key=="fury_warrior" then
        -- 首轮可能在进入战斗前已经开了死亡之愿，不能只看技能是否转好。
        local L = LiuyueChrono
        if key=="fury_warrior" and (not L:GetSpecConfig("autoBurst") or not L.Util.SceneBurstOK()) then return 999, 0, false end
        local nextCD
        for _, b in ipairs(BURSTS[key]) do
            if (key=="arms_warrior" and armsEnabled(b)) or (key=="fury_warrior" and IsSpellKnown(b.id)
                and (not L.RotationSkills or L.RotationSkills.Allowed(key,b.id))) then
                local active = L.CombatState:GetBuff("player", b.id, "HELPFUL") or 0
                local cd = BurstCDLeft(b)
                if active > 0 then return cd or 999, active, true end
                nextCD = nextCD or cd
            end
        end
        return nextCD or 999, 0, nextCD ~= nil
    end
    local def = state.def
    if not def or def.aligned == false then return 999, 0, false end
    for _, b in ipairs(def) do
        self:DefineBurst(b)
        local left = BurstCDLeft(b)
        if left ~= nil then
            return left, 0, true
        end
    end
    return 999, 0, false
end

function P:SetGloveCD(v)
    if type(v) == "number" and v > 1 then state.gloveCD = v end
end

return P
