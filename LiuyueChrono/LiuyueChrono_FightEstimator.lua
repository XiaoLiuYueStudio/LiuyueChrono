-- ============================================================
-- 战斗时长预估器（FightEstimator）
-- 基于历史击杀DPS + bossMaxHP预配置表 + 经验修正值
--
-- 三层预估架构：
--   第1层：战斗前预估值（锁定不变）→ burstTimeline/起手决策
--   第2层：渐进融合（实时+预估值混合）→ 全局兜底阈值
--   第3层：无数据时走通用逻辑（返回0）
--
-- 依赖：DataCollector（baseDPS）、BossStrats（bossMaxHP/dpsModifier）
-- ============================================================

local _, LiuyueChrono = ...

LiuyueChrono.FightEstimator = {}
local FE = LiuyueChrono.FightEstimator

-- ============================================================
-- 内部状态（战斗内有效，脱战时 Reset）
-- ============================================================
local preCombatEstimate = 0     -- 战斗前预估总时长（秒），锁定不变
local fightStartTime = nil      -- 战斗开始时间（GetTime）
local activeEncounterID = 0     -- 当前遭遇ID

-- 渐进融合参数
local ALPHA_RAMP_SECONDS = 20   -- alpha 从0增长到上限所需秒数
local ALPHA_MAX = 0.7           -- alpha 上限（保留30%战斗前预估作为锚点）
local REALTIME_MIN_SECONDS = 3  -- 实时DPS最少采集秒数

-- TTD排除名单：免疫/分身/共享血池/击杀回血阶段，HP线性外推不可靠
-- 对齐FOHL Lun_DeathTimeExcludedBosses（按target名字检查）
local TTD_EXCLUDED_BOSSES = {
    ["哈尔拉兹"] = true,         -- ZA山猫，分身阶段
    ["萨洛拉丝女王"] = true,     -- 太阳井双子，共享血池
    ["符文大师莫尔基姆"] = true, -- 铁议会，击杀回血
    ["唤雷者布隆迪尔"] = true,   -- 铁议会，击杀回血
}

local function isExcludedTarget()
    local name = UnitName("target")
    return name ~= nil and TTD_EXCLUDED_BOSSES[name] == true
end

-- ============================================================
-- 实时DPS计算
-- ============================================================
local function getRealtimeRemaining()
    if not fightStartTime then return 0 end
    if isExcludedTarget() then return 0 end  -- 免疫阶段boss不做实时TTD

    local hp = UnitHealth("target")
    local maxHP = UnitHealthMax("target")
    if not maxHP or maxHP <= 0 or not hp or hp <= 0 then return 0 end

    local combatTime = GetTime() - fightStartTime
    if combatTime < REALTIME_MIN_SECONDS then return 0 end  -- 前N秒数据不可靠

    local lostHP = maxHP - hp
    if lostHP <= 0 then return 0 end  -- Boss没掉血（回血/无敌阶段）

    local realtimeDPS = lostHP / combatTime
    if realtimeDPS <= 0 then return 0 end

    return hp / realtimeDPS
end

-- ============================================================
-- 核心 API
-- ============================================================

-- 战斗开始时调用：计算并锁定预估总时长
-- encounterID: Boss遭遇ID（用于查BossStrats表）
-- bossName: Boss名称（回退用）
function FE:StartFight(encounterID, bossName)
    activeEncounterID = encounterID or 0
    fightStartTime = GetTime()

    -- 获取 bossMaxHP：优先 BossStrats 预配置表，回退到运行时 UnitHealthMax
    local BS = LiuyueChrono.BossStrats
    local bossMaxHP = 0
    local key = BS and BS.EncounterKey and BS:EncounterKey(encounterID, bossName)
    local strat = key and BS.Strategies[key]
    if strat and strat.noTargetHP then
        preCombatEstimate = 0
        return
    end
    if BS and BS.GetBossMaxHP and encounterID and encounterID > 0 then
        bossMaxHP = BS:GetBossMaxHP(encounterID, bossName) or 0
    end
    if bossMaxHP <= 0 and UnitExists("target") then
        bossMaxHP = UnitHealthMax("target") or 0
    end

    -- 获取 dpsModifier
    local modifier = 1.0
    if BS and BS.GetDpsModifier and encounterID and encounterID > 0 then
        modifier = BS:GetDpsModifier(encounterID, bossName)
    end

    -- 获取 baseDPS（从 DataCollector 的历史击杀加权平均）
    local DC = LiuyueChrono.DataCollector
    local baseDPS = 0
    if DC and DC.GetBaseDPS then
        baseDPS = DC:GetBaseDPS()
    end

    -- 计算预估值
    if baseDPS > 0 and bossMaxHP > 0 and modifier > 0 then
        preCombatEstimate = bossMaxHP / (baseDPS * modifier)
        -- 合理性校验：预估时长不能小于5秒或大于600秒
        if preCombatEstimate < 5 then preCombatEstimate = 0 end
        if preCombatEstimate > 600 then preCombatEstimate = 0 end
    else
        preCombatEstimate = 0  -- 无数据，走通用逻辑
    end

    if preCombatEstimate > 0 and LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("FE", "StartFight: enc=%d boss=%s maxHP=%d baseDPS=%d mod=%.2f -> %.1fs",
            encounterID or 0, tostring(bossName), bossMaxHP, baseDPS, modifier, preCombatEstimate)
    end
end

-- 获取战斗前预估值（锁定不变，用于burstTimeline/起手决策）
-- 返回0表示无预估数据
function FE:GetPreCombatEstimate()
    return preCombatEstimate
end

-- 获取预估的Boss总时长（等价于 GetPreCombatEstimate，语义更明确）
function FE:GetPredictedFightDuration()
    return preCombatEstimate
end

-- 战斗中调用：返回渐进融合后的预估剩余时间
-- 公式: alpha × 实时剩余 + (1-alpha) × (预估值-已战斗时间)
-- alpha: min(ALPHA_MAX, combatTime / ALPHA_RAMP_SECONDS)
function FE:GetFusionEstimate()
    if preCombatEstimate <= 0 then
        return 0  -- 无预估数据，走通用逻辑
    end
    if isExcludedTarget() then return 0 end  -- 免疫阶段boss不做TTD预测
    if not fightStartTime then
        return preCombatEstimate  -- 未开战，返回总预估
    end

    local combatTime = GetTime() - fightStartTime
    local preCombatRemaining = preCombatEstimate - combatTime
    if preCombatRemaining <= 0 then
        return 0  -- 预估时间已到
    end

    -- 实时剩余（可能为0，前几秒不可靠）
    local realtimeRemaining = getRealtimeRemaining()

    -- 渐进置信度
    local alpha = math.min(ALPHA_MAX, combatTime / ALPHA_RAMP_SECONDS)

    -- 如果实时数据不可用（前3秒/Boss无敌），完全信任战斗前预估
    if realtimeRemaining <= 0 then
        return preCombatRemaining
    end

    return alpha * realtimeRemaining + (1 - alpha) * preCombatRemaining
end

-- 战斗结束/脱战时清理
function FE:Reset()
    preCombatEstimate = 0
    fightStartTime = nil
    activeEncounterID = 0
end

-- 查询当前是否处于活跃预估状态
function FE:IsActive()
    return preCombatEstimate > 0 and fightStartTime ~= nil
end

-- 暴露内部状态供斜杠命令诊断
function FE:GetStatus()
    if preCombatEstimate <= 0 then
        return "无预估数据（未击杀Boss或开关关闭）"
    end
    local combatStr = "未开战"
    if fightStartTime then
        local ct = GetTime() - fightStartTime
        local fusion = self:GetFusionEstimate()
        local rt = getRealtimeRemaining()
        combatStr = string.format("已战%.0fs 融合剩余=%.1fs 实时剩余=%.1fs",
            ct, fusion, rt)
    end
    return string.format("预估总时长=%.1fs enc=%d %s",
        preCombatEstimate, activeEncounterID, combatStr)
end
