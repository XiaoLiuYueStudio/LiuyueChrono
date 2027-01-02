-- ============================================================
-- 戒律牧（戒律牧师）治疗循环
-- ==========================================
-- 百分比阈值状态机（血量缺口按在途读条预计量修正后反推百分比）：
-- 苦修   血肉成灰 > 最低血线(<50%且<阈值) > 兜底阈值档（引导中不重复放）
-- 保命   绝望祷言：自己血线<阈值瞬发自保（最高优先级，可关；用户确认后新增）
-- 真言盾  危险Debuff目标 > 危急保命(<50%) > 兜底阈值档（虚弱灵魂/已有盾跳过）
-- 愈合    危险Debuff目标(全团安全时) > 兜底阈值档 > 正在拉怪的坦克
-- 快疗   血肉成灰 > 最低血线兜底
-- 回蓝   暗影魔：法力<阈值时放（救急优先级之后，可关；用户确认后新增）
-- 铺盾    全场安全时打地鼠铺盾：近战 > 远程 > 坦克(仅小队) > 自己垫底
-- 脱战   同样参与治疗决策（掉血就奶，全队满血才回空转席）
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local HK = LiuyueChrono.HealKit

-- ==========================================
-- 技能 / Debuff ID 表
-- ==========================================
local S = {
    PWS     = 48066,   -- 真言术：盾
    Penance = 53007,   -- 苦修
    Flash   = 48071,   -- 快速治疗
    PoM     = 48113,   -- 愈合祷言
    Desperate = 48173, -- 绝望祷言（瞬发自疗，2分钟CD；用户确认后新增）
    Shadowfiend = 34433, -- 暗影魔（回蓝宠物，5分钟CD；用户确认后新增）
}
local D = {
    WeakenedSoul = 6788,  -- 虚弱灵魂
}

-- ==========================================
-- 配置
-- ==========================================

-- ===== 治疗目标筛选（吸纳圣光之花 DRD_ZLMS_*，三治疗通用）=====
local function TeamAllowed(unit)
    if not UnitIsInMyRaid or not UnitIsInMyRaid(unit) then return true end
    local n = tonumber(tostring(unit):match("raid(%d+)"))
    if not n or not GetRaidRosterInfo then return true end
    local sub = select(3, GetRaidRosterInfo(n))
    if not sub then return true end
    return LiuyueChrono:GetSpecConfig("healTeam" .. sub) ~= false
end

local function RoleAllowed(role)
    local key = ({ TANK = "healRoleTank", MELEE = "healRoleMelee",
                   RANGED = "healRoleRanged", HEALER = "healRoleHealer" })[role]
    if not key then return true end
    return LiuyueChrono:GetSpecConfig(key) ~= false
end

local function On(key)
    return LiuyueChrono:GetSpecConfig(key) ~= false
end


-- ===== 技能开关闸门（吸纳圣光之花面板）=====
local GATE_KEY = {
    [S.PWS] = "enablePWS",
    [S.Penance] = "enablePenance",
    [S.PoM] = "enablePoM",
    [S.Flash] = "enableFlash",
}

local function Gate(spellId)
    local key = GATE_KEY[spellId]
    if not key then return true end
    return LiuyueChrono:GetSpecConfig(key) ~= false
end

-- 目标筛选总闸（小队/职责）
local function UnitAllowed(unit)
    if not TeamAllowed(unit) then return false end
    if UnitGroupRolesAssigned then
        local r = UnitGroupRolesAssigned(unit)
        if r == "TANK" and not On("healRoleTank") then return false end
        if r == "HEALER" and not On("healRoleHealer") then return false end
    end
    return true
end

-- 候选资格 = 目标筛选通过 + 原 Healable 判定（替代直接调用 HK.Healable）
local function HKHealable(unit, spell)
    return UnitAllowed(unit) and HK.Healable(unit, spell)
end

local function GetDefaultConfig()
    return {
        penancePercent  = 50,     -- 苦修触发血量百分比
        shieldPercent   = 85,     -- 真言术盾触发血量百分比
        pomPercent      = 50,     -- 愈合祷言触发血量百分比
        flashPercent    = 50,     -- 快速治疗触发血量百分比
        penancePredict  = 12000,  -- 苦修预计总治疗量（在途抵扣）
        flashPredict    = 5000,   -- 快速治疗预计治疗量（在途抵扣）
        tankHealth      = 40000,  -- 坦克血量判定阈值
        specialDebuffs  = false,  -- TOC/ICC 危险Debuff特判
        support40BG     = false,  -- 40人战场单位池（加载期，改动需 /reload）
        useDesperate    = true,   -- 自己低血自动绝望祷言（用户确认后新增）
        desperatePct    = 30,     -- 绝望祷言自身血线阈值（百分比）
        useShadowfiend  = true,   -- 低蓝自动放暗影魔（用户确认后新增）
        fiendManaPct    = 40,     -- 暗影魔法力百分比阈值
        -- ===== 吸纳圣光之花面板（2026-11-02）：技能开关 =====
        enablePWS            = true,  -- 使用真言术盾
        enablePenance        = true,  -- 使用苦修
        enablePoM            = true,  -- 使用愈合祷言
        enableFlash          = true,  -- 使用快速治疗

        -- ===== 治疗目标筛选 =====
        healRoleTank         = true,  -- 治疗坦克职责
        healRoleMelee        = true,  -- 治疗近战 DPS
        healRoleRanged       = true,  -- 治疗远程 DPS
        healRoleHealer       = true,  -- 治疗治疗职责
        healTeam1            = true,  -- 队 1
        healTeam2            = true,  -- 队 2
        healTeam3            = true,  -- 队 3
        healTeam4            = true,  -- 队 4
        healTeam5            = true,  -- 队 5
        healTeam6            = true,  -- 队 6
        healTeam7            = true,  -- 队 7
        healTeam8            = true,  -- 队 8

    }
end

local function LoadFlag(key)
    local db = LiuyueChronoCommunityDB
    if not db or type(db.specConfigs) ~= "table" then return false end
    local cfg = db.specConfigs["discipline"]
    return (type(cfg) == "table") and (cfg[key] == true)
end
local support40 = LoadFlag("support40BG")

-- 在途追踪：苦修是引导法术——SENT 后 SUCCEEDED 只是引导开始，
-- 必须等 CHANNEL_STOP/FAILED/INTERRUPTED 才解锁（5秒超时兜底自解锁）
local tracker = HK.NewCastTracker({
    { id = S.Penance, predict = 12000, unlockOnSuccess = false },
    { id = S.Flash, predict = 5000, unlockOnSuccess = true },
})

-- ==========================================
-- 席位表：每个单位 × 盾/苦修/快疗/愈合 四个宏
-- 席位ID从 3000 起连续编号（30单位×4+空转=121，容量 254 内安全）
-- ==========================================
local UNITS = HK.BuildUnits(false, support40)

local MACRO_SPELLS = { S.PWS, S.Penance, S.Flash, S.PoM }
local MACRO_COUNT = #MACRO_SPELLS

local DISC_ACTIONS = {}
local seatOf = {}   -- spellId -> unit -> 席位ID
for i, unit in ipairs(UNITS) do
    for k, spellId in ipairs(MACRO_SPELLS) do
        local id = 3000 + (i - 1) * MACRO_COUNT + k
        DISC_ACTIONS[#DISC_ACTIONS + 1] = {
            id, "macro",
            "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(spellId) or ""),
            GetSpellTexture(spellId),
        }
        seatOf[spellId] = seatOf[spellId] or {}
        seatOf[spellId][unit] = id
    end
end
local NOOP_ID = 3000 + #DISC_ACTIONS + 1
DISC_ACTIONS[#DISC_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro", GetSpellTexture(S.Penance),
}

-- 绝望祷言/暗影魔全局自身席（无目标施法；未学时宏按下不生效，
-- 决策侧另有 SpellReady/IsSpellKnown 闸门兼做保底）
local DESP_SEAT_ID, FIEND_SEAT_ID = nil, nil
if Util.SpellName(S.Desperate) ~= nil then
    DESP_SEAT_ID = 3000 + #DISC_ACTIONS + 1
    DISC_ACTIONS[#DISC_ACTIONS + 1] = {
        DESP_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.Desperate) or "绝望祷言"),
        GetSpellTexture(S.Desperate),
    }
end
if Util.SpellName(S.Shadowfiend) ~= nil then
    FIEND_SEAT_ID = 3000 + #DISC_ACTIONS + 1
    DISC_ACTIONS[#DISC_ACTIONS + 1] = {
        FIEND_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.Shadowfiend) or "暗影魔"),
        GetSpellTexture(S.Shadowfiend),
    }
end

local function Seat(spellId, unit)
    local m = seatOf[spellId]
    return m and m[unit] or NOOP_ID
end

-- ==========================================
-- 决策引擎
-- ==========================================
local lastCalcTime, lastSeatID = 0, nil

local function Cfg(key, default)
    local v = LiuyueChrono:GetSpecConfig(key)
    if v == nil then return default end
    return v
end

-- 玩家法力百分比（暗影魔回蓝决策用）
local function ManaPct()
    local m = (UnitMana and UnitMana("player")) or (UnitPower and UnitPower("player")) or 0
    local mx = (UnitManaMax and UnitManaMax("player")) or (UnitPowerMax and UnitPowerMax("player")) or 0
    if mx <= 0 then return 100 end
    return m / mx * 100
end

local function Decide(unitList, isParty)
    local moving     = HK.IsMoving()
    local cfgPenance = Cfg("penancePercent", 50)
    local cfgShield  = Cfg("shieldPercent", 85)
    local cfgPom     = Cfg("pomPercent", 50)
    local cfgFlash   = Cfg("flashPercent", 50)
    local cfgTankHP  = Cfg("tankHealth", 40000)
    local cfgDebuffs = Cfg("specialDebuffs", false)

    local penanceReady = HK.SpellReady(S.Penance)
    local pomReady     = HK.SpellReady(S.PoM)

    -- 苦修引导守卫：5秒超时自解锁（引导约2秒，事件丢失时防永久锁死）
    local penanceChanneling = HK.TrackerPending(tracker, S.Penance)
    if penanceChanneling and HK.TrackerElapsed(tracker, S.Penance) > 5 then
        HK.TrackerClear(tracker, S.Penance)
        penanceChanneling = false
    end

    -- 第1遍：最大血量单位（坦克候选）+ 基础数据
    local maxHPUnit, maxHP = "", 0
    local basics = {}
    for _, unit in ipairs(unitList) do
        if HKHealable(unit, S.Flash) then
            local hpMax = UnitHealthMax(unit)
            if hpMax > maxHP then maxHP, maxHPUnit = hpMax, unit end
            local gap = HK.HealthGap(unit, tracker)
            local pct = (hpMax > 0) and ((hpMax - gap) / hpMax * 100) or 100
            basics[#basics + 1] = { unit = unit, hpMax = hpMax, pct = pct }
        end
    end

    -- 第2遍：状态机单趟提取（顺带收集自身血线，绝望祷言自保用）
    local lowestPct, lowestUnit = 100, ""
    local selfPct = 100
    local noShieldPct, noShieldUnit = 100, ""
    local noPomPct, noPomUnit = 100, ""
    local incinerateUnit, tocDebuffUnit = "", ""
    local firstMeleeNoShield, firstRangeNoShield, firstTankNoShield = "", "", ""
    local selfNoShield = ""   -- 自己单拎：空闲铺盾永远垫底（站桩时自身几乎不掉血）
    local pomTank = ""
    -- 优先治疗目标（面板 3 槽，GUID→unit 按优先级排序）+ 逐单位状态查表（prio 块按序取用）
    local prio = HK.ResolvePriorityUnits(unitList)
    local pctOf, shieldOKOf, pomOKOf = {}, {}, {}

    for _, info in ipairs(basics) do
        local unit, pct, hpMax = info.unit, info.pct, info.hpMax
        if UnitIsUnit(unit, "player") and pct < selfPct then selfPct = pct end
        local hasWS  = HK.HasAura(unit, D.WeakenedSoul, true, false)
        local hasPWS = HK.HasAura(unit, S.PWS, false, false)
        local hasPOM = HK.HasAura(unit, S.PoM, false, false)
        local shieldOK = not hasWS and not hasPWS

        -- 优先治疗目标查表：后续 prio 块按面板顺序取用（血线/可否套盾/可否愈合）
        pctOf[unit] = pct
        shieldOKOf[unit] = shieldOK
        pomOKOf[unit] = (not hasPOM) and (not hasPWS)

        if pct < lowestPct then lowestPct, lowestUnit = pct, unit end
        if shieldOK and pct < noShieldPct then noShieldPct, noShieldUnit = pct, unit end
        if (not hasPOM) and (not hasPWS) and pct < noPomPct then
            noPomPct, noPomUnit = pct, unit
        end

        if shieldOK then
            -- 自己不入角色桶（牧师=RANGE 且 pool[1]，否则空闲铺盾恒先落自己身上）
            if UnitIsUnit(unit, "player") then
                selfNoShield = unit
            else
                local role = HK.GuessRole(unit, maxHPUnit, hpMax, cfgTankHP)
                if role == "MELEE" and firstMeleeNoShield == "" then firstMeleeNoShield = unit
                elseif role == "RANGE" and firstRangeNoShield == "" then firstRangeNoShield = unit
                elseif role == "TANK" and firstTankNoShield == "" then firstTankNoShield = unit end
            end
        end

        if cfgDebuffs then
            if incinerateUnit == "" and HK.HasIncinerateFlesh(unit) then incinerateUnit = unit end
            if tocDebuffUnit == "" and HK.HasDangerDebuff(unit) then tocDebuffUnit = unit end
        end

        -- 愈合祷言坦克特判：血厚且正在被怪打且没愈合（不要求无盾）
        if pomTank == "" and hpMax > cfgTankHP and (not hasPOM)
            and UnitIsUnit(unit, unit .. "targettarget") then
            pomTank = unit
        end
    end

    -- 实验（默认关，设置→战斗设置 可开）：按「治疗权重」覆盖最低血线候选。
    -- 权重 = 缺失比例 × 坦克/低血/被攻击加权；关闭时行为与 1.0.91 完全一致。
    do
        local V2 = LiuyueChrono.V2
        if V2 and V2.Get and V2:Get("aux", "weightedHeal") then
            local wu = V2.Aux:BestHealTarget(unitList)
            if wu and pctOf[wu] then
                lowestUnit, lowestPct = wu, pctOf[wu]
            end
        end
    end

    -- ===== 优先树（高级别先判）=====

    -- 绝望祷言：自己血线跌破阈值瞬发自保（最高优先级，移动中也能交；
    -- pct 已含在途抵扣，正在救自己的读条不会触发重复自疗）
    if Cfg("useDesperate", true) and DESP_SEAT_ID and selfPct < Cfg("desperatePct", 30)
        and HK.SpellReady(S.Desperate)
        and (not IsSpellKnown or IsSpellKnown(S.Desperate)) then
        return DESP_SEAT_ID
    end

    -- 苦修：血肉成灰
    if penanceReady and not penanceChanneling and incinerateUnit ~= "" and not moving then
        if Gate(S.Penance) then return Seat(S.Penance, incinerateUnit) end
    end
    -- 苦修：绝对最低血线（<50% 且满足阈值）
    if penanceReady and not penanceChanneling and lowestUnit ~= ""
        and lowestPct < 50 and lowestPct < cfgPenance and not moving then
        if Gate(S.Penance) then return Seat(S.Penance, lowestUnit) end
    end
    -- 快疗：血肉成灰
    if incinerateUnit ~= "" and not moving then
        if Gate(S.Flash) then return Seat(S.Flash, incinerateUnit) end
    end
    -- 盾：危险Debuff目标（无虚弱且无盾）
    if tocDebuffUnit ~= ""
        and not HK.HasAura(tocDebuffUnit, D.WeakenedSoul, true, false)
        and not HK.HasAura(tocDebuffUnit, S.PWS, false, false) then
        if Gate(S.PWS) then return Seat(S.PWS, tocDebuffUnit) end
    end
    -- 愈合：危险Debuff目标（全团安全前提，无愈合无盾）
    if pomReady and tocDebuffUnit ~= "" and lowestPct >= 50
        and not HK.HasAura(tocDebuffUnit, S.PoM, false, false)
        and not HK.HasAura(tocDebuffUnit, S.PWS, false, false) then
        if Gate(S.PoM) then return Seat(S.PoM, tocDebuffUnit) end
    end
    -- 盾：危急保命（<50% 且满足阈值）
    if noShieldUnit ~= "" and noShieldPct < 50 and noShieldPct < cfgShield then
        if Gate(S.PWS) then return Seat(S.PWS, noShieldUnit) end
    end

    -- ===== 优先治疗目标（面板 3 槽，按面板顺序）：危急救急之后、常规兜底之前 =====
    -- 套盾/苦修/愈合/快疗均优先给优先目标：prio[1] 逐项判完再轮 prio[2]，尊重面板优先级
    for _, pu in ipairs(prio) do
        local ppct = pctOf[pu]
        if ppct then
            -- 盾：无盾且未虚弱灵魂即先套（预防性，血线阈值用 shieldPercent）
            if shieldOKOf[pu] and ppct < cfgShield then
                if Gate(S.PWS) then return Seat(S.PWS, pu) end
            end
            -- 苦修：优先目标血线低于苦修线（站桩）
            if penanceReady and not penanceChanneling and ppct < cfgPenance and not moving then
                if Gate(S.Penance) then return Seat(S.Penance, pu) end
            end
            -- 愈合：优先目标无愈合无盾且低于愈合线
            if pomReady and pomOKOf[pu] and ppct < cfgPom then
                if Gate(S.PoM) then return Seat(S.PoM, pu) end
            end
            -- 快疗：优先目标低于快疗线（站桩）
            if ppct < cfgFlash and not moving then
                if Gate(S.Flash) then return Seat(S.Flash, pu) end
            end
        end
    end

    -- 苦修：兜底阈值档
    if penanceReady and not penanceChanneling and lowestUnit ~= ""
        and lowestPct < cfgPenance and not moving then
        if Gate(S.Penance) then return Seat(S.Penance, lowestUnit) end
    end
    -- 愈合：兜底阈值档
    if pomReady and noPomUnit ~= "" and noPomPct < cfgPom then
        if Gate(S.PoM) then return Seat(S.PoM, noPomUnit) end
    end
    -- 盾：兜底阈值档
    if noShieldUnit ~= "" and noShieldPct < cfgShield then
        if Gate(S.PWS) then return Seat(S.PWS, noShieldUnit) end
    end
    -- 愈合：正在拉怪的坦克（全团安全前提）
    if pomReady and pomTank ~= "" and lowestPct >= 50 then
        if Gate(S.PoM) then return Seat(S.PoM, pomTank) end
    end
    -- 快疗：最低血线兜底
    if lowestUnit ~= "" and lowestPct < cfgFlash and not moving then
        if Gate(S.Flash) then return Seat(S.Flash, lowestUnit) end
    end
    -- 暗影魔：救急分支都没事可干且法力<阈值时放（回蓝窗口留给后续循环；
    -- 5分钟CD自然低频，盾兜底/铺盾排它后面不挤占救人时机）
    if Cfg("useShadowfiend", true) and FIEND_SEAT_ID and Util.SceneBurstOK()
        and ManaPct() < Cfg("fiendManaPct", 40)
        and HK.SpellReady(S.Shadowfiend)
        and (not IsSpellKnown or IsSpellKnown(S.Shadowfiend)) then
        return FIEND_SEAT_ID
    end
    -- 全场安全：打地鼠铺盾（近战 > 远程 > 坦克仅小队模式 > 自己垫底）
    if firstMeleeNoShield ~= "" then
        if Gate(S.PWS) then return Seat(S.PWS, firstMeleeNoShield) end
    end
    if firstRangeNoShield ~= "" then
        if Gate(S.PWS) then return Seat(S.PWS, firstRangeNoShield) end
    end
    if firstTankNoShield ~= "" and isParty then
        if Gate(S.PWS) then return Seat(S.PWS, firstTankNoShield) end
    end
    -- 自己永远垫底：站桩时自身几乎不掉血，先把盾留给队友再考虑自己
    if selfNoShield ~= "" then
        if Gate(S.PWS) then return Seat(S.PWS, selfNoShield) end
    end

    return NOOP_ID
end

-- ==========================================
-- 注册
-- ==========================================

local function OPT_FOHL()
    local t = {}
    local function T(key, name, desc, order)
        t[key] = {
            type = "toggle", name = name, desc = desc, order = order,
            get = function() return LiuyueChrono:GetSpecConfig(key) ~= false end,
            set = function(_, v) LiuyueChrono:SetSpecConfig(key, v and true or false) end,
        }
    end
    t.hdrSkill = { type = "header", name = "【技能开关】", order = 40 }
    T("enablePWS", "使用真言术盾", nil, 41)
    T("enablePenance", "使用苦修", nil, 42)
    T("enablePoM", "使用愈合祷言", nil, 43)
    T("enableFlash", "使用快速治疗", nil, 44)
    t.hdrTarget = { type = "header", name = "【治疗目标筛选】", order = 60 }
    T("healRoleTank", "治疗坦克职责", nil, 61)
    T("healRoleMelee", "治疗近战 DPS", nil, 62)
    T("healRoleRanged", "治疗远程 DPS", nil, 63)
    T("healRoleHealer", "治疗治疗职责", nil, 64)
    t.hdrTeam = { type = "header", name = "【小队筛选】（团队时生效）", order = 70 }
    for i = 1, 8 do
        local key = "healTeam" .. i
        t[key] = {
            type = "toggle", name = "队 " .. i, order = 70 + i,
            get = function() return LiuyueChrono:GetSpecConfig(key) ~= false end,
            set = function(_, v) LiuyueChrono:SetSpecConfig(key, v and true or false) end,
        }
    end
    return t
end

LiuyueChrono:RegisterRotation("discipline", {
    meta = {
        class = "PRIEST", tab = 1, order = 1, label = "戒律",
        sqw = 400, sqwLabel = "法系400",
        healer = true,
        keyTalents = {
            { tab = 1, spellID = 53007, name = "苦修" },
            { tab = 1, spellID = 10060, name = "能量灌注" },
        },
    },
    ActionEntries = DISC_ACTIONS,
    name = "小六月（牧师-戒律）",
    GetDefaultConfig = GetDefaultConfig,

    GetOptions = function()
        local t = {
            dpHeader = {
                type = "header", name = "【戒律牧专精设置】", order = 1,
            },
            penancePercent = {
                type = "range", name = "苦修血线",
                desc = "目标血量低于该百分比时放苦修（默认50）",
                min = 10, max = 95, step = 5, order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("penancePercent") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("penancePercent", v) end,
            },
            shieldPercent = {
                type = "range", name = "真言术盾血线",
                desc = "目标血量低于该百分比时给盾（默认85）",
                min = 30, max = 100, step = 5, order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("shieldPercent") or 85 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shieldPercent", v) end,
            },
            pomPercent = {
                type = "range", name = "愈合祷言血线",
                desc = "目标血量低于该百分比时放愈合祷言（默认50）",
                min = 10, max = 95, step = 5, order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("pomPercent") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("pomPercent", v) end,
            },
            flashPercent = {
                type = "range", name = "快速治疗血线",
                desc = "目标血量低于该百分比时读快速治疗（默认50）",
                min = 10, max = 95, step = 5, order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("flashPercent") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("flashPercent", v) end,
            },
            specialDebuffs = {
                type = "toggle", name = "TOC/ICC危险Debuff特判",
                desc = "开启后对血肉成灰/燃烧弹等危险Debuff目标优先苦修/快疗/盾",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("specialDebuffs") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("specialDebuffs", v) end,
            },
            support40BG = {
                type = "toggle", name = "支持40人战场",
                desc = "单位池扩展到raid40。席位表按此构建，改动需 /reload",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("support40BG") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("support40BG", v) end,
            },
            useDesperate = {
                type = "toggle", name = "自动绝望祷言",
                desc = "自己血线跌破阈值时瞬发自保（最高优先级，移动中也能交）",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("useDesperate") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useDesperate", v) end,
            },
            desperatePct = {
                type = "range", name = "绝望祷言血线",
                desc = "自己血量低于该百分比时交绝望祷言（默认30）",
                min = 10, max = 60, step = 5, order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("desperatePct") or 30 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("desperatePct", v) end,
            },
            useShadowfiend = {
                type = "toggle", name = "自动暗影魔",
                desc = "以首领为目标，法力低于阈值且无需救急时自动放暗影魔回蓝（5分钟CD）",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("useShadowfiend") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useShadowfiend", v) end,
            },
            fiendManaPct = {
                type = "range", name = "暗影魔法力线",
                desc = "法力百分比低于该值时才放暗影魔（默认40%）",
                min = 10, max = 80, step = 5, order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("fiendManaPct") or 40 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("fiendManaPct", v) end,
            },
            showPriorityHealPanel = {
                type = "toggle", name = "优先治疗目标（开关）",
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；真言术盾/苦修/愈合/快疗均优先给优先目标，仅治疗专精显示",
                order = 11.5,
                get = function() return LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showPriorityHealPanel ~= false end,
                set = function(_, v)
                    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
                    LiuyueChronoCommunityDB.showPriorityHealPanel = v
                    if LiuyueChrono.RefreshPriorityHealPanel then LiuyueChrono:RefreshPriorityHealPanel() end
                end,
            },
            showHealExcludePanel = {
                type = "toggle", name = "不治疗名单（开关）",
                desc = "开关(面板+功能二合一)：开=显示面板且名单过滤生效；关=隐藏面板且停用不治疗名单(名单保留、重开即恢复；不影响通用停疗光环)。小面板（选中目标点击排除）；名单内队友会被治疗循环跳过（挂免疗机制/需集火/交给他人负责的目标），仅治疗专精显示",
                order = 11.6,
                get = function() return LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showHealExcludePanel ~= false end,
                set = function(_, v)
                    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
                    LiuyueChronoCommunityDB.showHealExcludePanel = v
                    if LiuyueChrono.RefreshHealExcludePanel then LiuyueChrono:RefreshHealExcludePanel() end
                end,
            },
            stopHealAuraIds = {
                type = "input", name = "停疗光环ID",
                desc = "目标身上带这些法术ID(任一个)时整个目标停止治疗，多个用逗号或空格分隔。适合\"无法被治疗/治疗有害\"的机制debuff。留空=不启用（默认）",
                order = 11.7,
                get = function()
                    local t = LiuyueChrono:GetConfig("stopHealAuraIds")
                    if type(t) ~= "table" then return "" end
                    local s = {}
                    for _, id in ipairs(t) do s[#s + 1] = tostring(id) end
                    return table.concat(s, ",")
                end,
                set = function(_, v)
                    local list = {}
                    for tok in tostring(v):gmatch("%d+") do
                        local id = tonumber(tok)
                        if id and id > 0 then list[#list + 1] = id end
                    end
                    LiuyueChrono:SetConfig("stopHealAuraIds", list)
                end,
            },
            dpNote = {
                type = "description",
                name = "|cFF888888说明：戒律按百分比血线决策；虚弱灵魂与已有盾的目标自动跳过；苦修引导期间不会重复推荐（事件丢失时5秒超时自动解锁）。自己低血自动绝望祷言，低蓝自动暗影魔。脱战同样参与治疗，掉血就奶。|r",
                order = 12, fontSize = "medium",
            },
        }
        for k, v in pairs(OPT_FOHL()) do t[k] = v end
        return t
    end,

    GetNextSpell = function()
        -- 脱战同样参与治疗决策（旧版返回 6603 会引导 /startattack 误切敌对目标）
        -- 全队满血时 Decide 自然回空转席

        local GCD = CS:GetSpellCD(61304)
        if UnitCastingInfo("player") or UnitChannelInfo("player") then
            GCD = Util.GCDCover(GCD)
        end
        local now = GetTime()
        if (now - lastCalcTime >= 0.5) and (GCD <= Util.CastWindow()) then
            lastCalcTime = now
            -- 分组形态走 HK.GroupMode()：原先直接问 GetNumRaidMembers /
            -- GetNumPartyMembers，这两个 API 在 5.0.4 就被移除了，当前环境恒为 nil
            -- → 三段判定永远落到 else，单位池恒等于 { "player" }，25人本里
            -- 也只奶自己（用户反馈的「不会自动选目标治疗」根因）
            local mode = HK.GroupMode()
            local unitList
            if mode == "raid" then
                unitList = HK.BuildUnits(false, support40)
            elseif mode == "party" then
                unitList = { "player", "party1", "party2", "party3", "party4" }
            else
                unitList = { "player" }
            end
            -- 不治疗名单/停疗光环过滤（返回子集，席位口径不变）
            unitList = HK.FilterUnits(unitList)
            if mode=="raid" then unitList=HK.DistinctUnits(unitList) end
            lastSeatID = Decide(unitList, mode ~= "raid")
        end
        return lastSeatID or NOOP_ID
    end,
})
