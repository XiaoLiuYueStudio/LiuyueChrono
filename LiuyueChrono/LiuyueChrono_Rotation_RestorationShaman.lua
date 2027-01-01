-- ============================================================
-- 奶萨（恢复萨满）治疗循环
-- ==========================================
-- 百分比血线优先树（缺口按在途读条预计量修正后反推百分比）：
-- 应急   自然迅捷就绪(或buff在手)且最低血线<阈值 → 迅捷+治疗链组合宏
-- 地盾   场上无自己大地之盾 → 优先焦点，其次正在拉怪的坦克
-- 激流   危险Debuff目标 > 坦克/移动战目标 > 小队保底（均看血线）
-- 爆发   潮汐之力：排队要读链子时开（12秒治疗量+20%窗口，可关）
-- 图腾   法力之泉：法力<阈值且水之图腾槽空位时插入（可关）
-- 链子   最低血线<阈值时读常规治疗链填充（站桩）
-- 脱战   同样参与治疗决策（掉血就奶，全队满血才回空转席）
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local HK = LiuyueChrono.HealKit

-- ==========================================
-- 技能 ID 表
-- ==========================================
local S = {
    ChainHeal = 55459,   -- 治疗链
    EarthShield = 49284, -- 大地之盾
    Riptide   = 61301,   -- 激流（施放用；在途追踪认 61295 的 SENT 事件）
    NS        = 16188,   -- 自然迅捷（法术与buff同ID）
    TidalForce = 55198,  -- 潮汐之力（12秒治疗量+20%，3分钟CD，天赋技；buff同ID）
    ManaSpring = 58774,  -- 法力之泉图腾（等级7）
}
local RIPTIDE_SENT_ID = 61295

-- 迅捷链组合宏的伪席位ID（非真实法术，避开一切真实法术ID区间）
local SWIFT_CHAIN_KEY = 161880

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
-- 注意：S 表里没有 HealingWave / LesserHeal 这两个键（本专精循环走的是
-- ChainHeal + Riptide + EarthShield 三板斧），写成 [S.X] 会得到 nil 索引直接崩，
-- 所以只登记真实存在的技能。
local GATE_KEY = {
    [S.Riptide] = "enableRiptide",
    [S.ChainHeal] = "enableChainHeal",
    [S.EarthShield] = "enableEarthShield",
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
        swiftPercent     = 35,    -- 迅捷链应急血线
        riptidePercent   = 80,    -- 激流血线
        chainHealPercent = 95,    -- 治疗链血线
        chainPredict     = 9000,  -- 治疗链主目标预计治疗量（在途抵扣）
        riptidePredict   = 2500,  -- 激流预计直接治疗量（在途抵扣）
        tankHealth       = 40000, -- 坦克血量判定阈值
        specialDebuffs   = false, -- TOC/ICC 危险Debuff特判
        support40BG      = false, -- 40人战场单位池（加载期，改动需 /reload）
        useTidalForce    = true,  -- 排队读链子时自动开潮汐之力（用户确认后新增）
        autoTotems       = true,
        useManaTotem     = true,  -- 低蓝自动插法力之泉图腾（用户确认后新增）
        manaTotemPct     = 60,    -- 法力之泉图腾法力百分比阈值
        -- ===== 吸纳圣光之花面板（2026-11-02）：技能开关 =====
        enableRiptide        = true,  -- 使用激流
        enableChainHeal      = true,  -- 使用治疗链
        enableEarthShield    = true,  -- 使用大地之盾
        enableHealingWave    = true,  -- 使用治疗波
        enableLesserHeal     = false,  -- 使用次级治疗波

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
    local cfg = db.specConfigs["resto_shaman"]
    return (type(cfg) == "table") and (cfg[key] == true)
end
local support40 = LoadFlag("support40BG")

-- 在途追踪：治疗链(含迅捷链)与激流
local tracker = HK.NewCastTracker({
    { id = S.ChainHeal, predict = 9000, unlockOnSuccess = true },
    { id = RIPTIDE_SENT_ID, predict = 2500, unlockOnSuccess = true },
})

-- ==========================================
-- 席位表：每个单位 × 迅捷链/链/激流/地盾 四个宏
-- 席位ID从 4000 起连续编号（31单位×4+空转=125，容量 254 内安全）
-- ==========================================
local UNITS = HK.BuildUnits(true, support40)

local RESTO_S_ACTIONS = {}
local seatOf = {}   -- key -> unit -> 席位ID
for i, unit in ipairs(UNITS) do
    local perUnit = {
        -- 迅捷链：自然迅捷 + 指向治疗链的组合宏（图标用迅捷提示应急）
        {
            SWIFT_CHAIN_KEY,
            "/cast " .. (Util.SpellName(S.NS) or "自然迅捷")
                .. "\n/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(S.ChainHeal) or "治疗链"),
            GetSpellTexture(S.NS),
        },
        {
            S.ChainHeal,
            "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(S.ChainHeal) or "治疗链"),
            GetSpellTexture(S.ChainHeal),
        },
        {
            S.Riptide,
            "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(S.Riptide) or "激流"),
            GetSpellTexture(S.Riptide),
        },
        {
            S.EarthShield,
            "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(S.EarthShield) or "大地之盾"),
            GetSpellTexture(S.EarthShield),
        },
    }
    for k, m in ipairs(perUnit) do
        local id = 4000 + (i - 1) * #perUnit + k
        RESTO_S_ACTIONS[#RESTO_S_ACTIONS + 1] = { id, "macro", m[2], m[3] }
        seatOf[m[1]] = seatOf[m[1]] or {}
        seatOf[m[1]][unit] = id
    end
end
local NOOP_ID = 4000 + #RESTO_S_ACTIONS + 1
RESTO_S_ACTIONS[#RESTO_S_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro", GetSpellTexture(S.EarthShield),
}

-- 潮汐之力/法力之泉全局自身席（无目标施法；天赋未学/低等级未学时宏按下不生效，
-- 决策侧另有 SpellReady/IsSpellKnown 闸门兼做保底）
local TF_SEAT_ID, MT_SEAT_ID = nil, nil
if Util.SpellName(S.TidalForce) ~= nil then
    TF_SEAT_ID = 4000 + #RESTO_S_ACTIONS + 1
    RESTO_S_ACTIONS[#RESTO_S_ACTIONS + 1] = {
        TF_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.TidalForce) or "潮汐之力"),
        GetSpellTexture(S.TidalForce),
    }
end
if Util.SpellName(S.ManaSpring) ~= nil then
    MT_SEAT_ID = 4000 + #RESTO_S_ACTIONS + 1
    RESTO_S_ACTIONS[#RESTO_S_ACTIONS + 1] = {
        MT_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.ManaSpring) or "法力之泉图腾"),
        GetSpellTexture(S.ManaSpring),
    }
end

local function Seat(key, unit)
    local m = seatOf[key]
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

-- 玩家法力百分比（法力之泉图腾插入决策用）
local function ManaPct()
    local m = (UnitMana and UnitMana("player")) or (UnitPower and UnitPower("player")) or 0
    local mx = (UnitManaMax and UnitManaMax("player")) or (UnitPowerMax and UnitPowerMax("player")) or 0
    if mx <= 0 then return 100 end
    return m / mx * 100
end

-- 水之图腾槽是否空位（1=火/2=地/3=水/4=风；直读槽位状态不认名字，
-- 手工插过治疗之泉等水系图腾也算占用，不覆盖）
local function WaterSlotFree()
    if not GetTotemInfo then return true end
    local has = GetTotemInfo(3)
    return not has
end

local function Decide(unitList, isParty)
    local moving     = HK.IsMoving()
    local cfgSwift   = Cfg("swiftPercent", 35)
    local cfgRiptide = Cfg("riptidePercent", 80)
    local cfgChain   = Cfg("chainHealPercent", 95)
    local cfgTankHP  = Cfg("tankHealth", 40000)
    local cfgDebuffs = Cfg("specialDebuffs", false)

    local swiftCanCast = HK.SpellReady(S.NS) or HK.HasAura("player", S.NS, false, false)
    local riptideReady = HK.SpellReady(S.Riptide)

    -- 单趟扫描：各档位最低血线候选
    local lowestPct, lowestUnit = 100, ""
    local debuffPct, debuffUnit = 100, ""
    local tankMovePct, tankMoveUnit = 100, ""
    local partyPct, partyUnit = 100, ""
    local chainPct, chainUnit = 100, ""
    local esActive = false
    local potentialESTank = ""
    -- 优先治疗目标（面板 3 槽，GUID→unit 按优先级排序）+ 血线查表（prio 块按序取用）
    local prio = HK.ResolvePriorityUnits(unitList)
    local pctOf = {}

    for _, unit in ipairs(unitList) do
        if HKHealable(unit, S.ChainHeal) then
            local hpMax = UnitHealthMax(unit)
            local gap = HK.HealthGap(unit, tracker)
            local pct = (hpMax > 0) and ((hpMax - gap) / hpMax * 100) or 100
            pctOf[unit] = pct

            if pct < lowestPct then lowestPct, lowestUnit = pct, unit end
            if cfgDebuffs and HK.HasDangerDebuff(unit) and pct < debuffPct then
                debuffPct, debuffUnit = pct, unit
            end
            -- 坦克判据：血厚且正被怪打（怪的目标的目标是自己）
            local isTank = hpMax > cfgTankHP and UnitIsUnit(unit, unit .. "targettarget")
            if (isTank or moving) and pct < tankMovePct then
                tankMovePct, tankMoveUnit = pct, unit
            end
            if isParty and pct < partyPct then partyPct, partyUnit = pct, unit end
            if pct < chainPct then chainPct, chainUnit = pct, unit end

            if not esActive and HK.HasAura(unit, S.EarthShield, false, true) then
                esActive = true
            end
            if isTank and potentialESTank == "" then potentialESTank = unit end
        end
    end

    -- 实验（默认关，设置→战斗设置 可开）：按「治疗权重」修正最低血线候选。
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

    -- 应急：迅捷链（移动中也可用，迅捷使链子瞬发）
    if swiftCanCast and lowestUnit ~= "" and lowestPct < cfgSwift then
        return Seat(SWIFT_CHAIN_KEY, lowestUnit)
    end

    -- 大地之盾维持：优先目标[1] > 焦点 > 拉怪坦克
    -- 优先目标存在时，盾不在其身上就挪过去（瞬发，仅 1 GCD）；否则维持旧逻辑（场上无盾才补）
    local esPrio = prio[1]
    if esPrio and HKHealable(esPrio, S.ChainHeal) then
        if not HK.HasAura(esPrio, S.EarthShield, false, true) then
            if Gate(S.EarthShield) then return Seat(S.EarthShield, esPrio) end
        end
    elseif not esActive then
        if HKHealable("focus", S.ChainHeal) then
            if Gate(S.EarthShield) then return Seat(S.EarthShield, "focus") end
        end
        if potentialESTank ~= "" then
            if Gate(S.EarthShield) then return Seat(S.EarthShield, potentialESTank) end
        end
    end

    -- 激流：优先目标 > 危险Debuff > 坦克/移动战 > 小队保底
    if riptideReady then
        for _, pu in ipairs(prio) do
            local pp = pctOf[pu]
            if pp and pp < cfgRiptide then return Seat(S.Riptide, pu) end
        end
        if cfgDebuffs and debuffUnit ~= "" and debuffPct < cfgRiptide then
            if Gate(S.Riptide) then return Seat(S.Riptide, debuffUnit) end
        end
        if tankMoveUnit ~= "" and tankMovePct < cfgRiptide then
            if Gate(S.Riptide) then return Seat(S.Riptide, tankMoveUnit) end
        end
        if isParty and partyUnit ~= "" and partyPct < cfgRiptide then
            if Gate(S.Riptide) then return Seat(S.Riptide, partyUnit) end
        end
    end

    -- 潮汐之力：排队要读链子（有人血线<链子线）时开，12秒窗口罩住后续链子/激流。
    -- 天赋未学不推（IsSpellKnown 可用时加验，不可用时靠 SpellReady+宏失效兜底）
    if Cfg("useTidalForce", true) and TF_SEAT_ID and chainUnit ~= "" and chainPct < cfgChain
        and HK.SpellReady(S.TidalForce)
        and not HK.HasAura("player", S.TidalForce, false, false)
        and (not IsSpellKnown or IsSpellKnown(S.TidalForce)) then
        return TF_SEAT_ID
    end

    -- 法力之泉图腾：法力<阈值且水之图腾槽空位时插入（一次插入长期生效，
    -- 槽被占用后自然不再推）
    if Cfg("autoTotems", true) and Cfg("useManaTotem", true) and MT_SEAT_ID
        and ManaPct() < Cfg("manaTotemPct", 60) and WaterSlotFree()
        and HK.SpellReady(S.ManaSpring)
        and (not IsSpellKnown or IsSpellKnown(S.ManaSpring)) then
        return MT_SEAT_ID
    end

    -- 常规治疗链填充（站桩）：优先目标 > 最低血线
    if not moving then
        for _, pu in ipairs(prio) do
            local pp = pctOf[pu]
            if pp and pp < cfgChain then return Seat(S.ChainHeal, pu) end
        end
        if chainUnit ~= "" and chainPct < cfgChain then
            if Gate(S.ChainHeal) then return Seat(S.ChainHeal, chainUnit) end
        end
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
    T("enableRiptide", "使用激流", nil, 41)
    T("enableChainHeal", "使用治疗链", nil, 42)
    T("enableEarthShield", "使用大地之盾", nil, 43)
    T("enableHealingWave", "使用治疗波", nil, 44)
    T("enableLesserHeal", "使用次级治疗波", nil, 45)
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

LiuyueChrono:RegisterRotation("resto_shaman", {
    meta = {
        class = "SHAMAN", tab = 3, order = 3, label = "奶萨",
        sqw = 400, sqwLabel = "法系400",
        healer = true,
        keyTalents = {
            { tab = 3, spellID = 61295, name = "激流" },
            { tab = 3, spellID = 49284, name = "大地之盾" },
        },
    },
    ActionEntries = RESTO_S_ACTIONS,
    name = "小六月（萨满祭司-恢复）",
    GetDefaultConfig = GetDefaultConfig,

    GetOptions = function()
        local t = {
            rsHeader = {
                type = "header", name = "【奶萨（恢复）专精设置】", order = 1,
            },
            swiftPercent = {
                type = "range", name = "迅捷链应急血线",
                desc = "最低血量低于该百分比且自然迅捷可用时，迅捷+治疗链应急（默认35）",
                min = 10, max = 60, step = 5, order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("swiftPercent") or 35 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("swiftPercent", v) end,
            },
            riptidePercent = {
                type = "range", name = "激流血线",
                desc = "目标血量低于该百分比时放激流（默认80）",
                min = 30, max = 100, step = 5, order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("riptidePercent") or 80 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("riptidePercent", v) end,
            },
            chainHealPercent = {
                type = "range", name = "治疗链血线",
                desc = "最低血量低于该百分比时读常规治疗链（默认95）",
                min = 50, max = 100, step = 1, order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("chainHealPercent") or 95 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("chainHealPercent", v) end,
            },
            specialDebuffs = {
                type = "toggle", name = "TOC/ICC危险Debuff特判",
                desc = "开启后对危险Debuff目标优先激流",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("specialDebuffs") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("specialDebuffs", v) end,
            },
            useTidalForce = {
                type = "toggle", name = "自动潮汐之力",
                desc = "排队要读治疗链（有人血线<链子线）且潮汐之力就绪时自动开，12秒治疗量+20%窗口",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("useTidalForce") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useTidalForce", v) end,
            },
            autoTotems = {
                type = "toggle", name = "自动提示图腾", order = 1.5,
                desc = "关闭后不自动补法力之泉图腾。重新开启时仍沿用原来的低蓝阈值和图腾设置。",
                get = function() return LiuyueChrono:GetSpecConfig("autoTotems") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTotems", v == true) end,
            },
            useManaTotem = {
                type = "toggle", name = "自动法力之泉图腾",
                desc = "法力低于阈值且水之图腾槽空位时自动插入（手工插过其他水图腾不会覆盖）",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("useManaTotem") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useManaTotem", v) end,
            },
            manaTotemPct = {
                type = "range", name = "法力之泉法力线",
                desc = "法力百分比低于该值时才插法力之泉图腾（默认60%）",
                min = 20, max = 90, step = 5, order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("manaTotemPct") or 60 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("manaTotemPct", v) end,
            },
            support40BG = {
                type = "toggle", name = "支持40人战场",
                desc = "单位池扩展到raid40。席位表按此构建，改动需 /reload",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("support40BG") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("support40BG", v) end,
            },
            showPriorityHealPanel = {
                type = "toggle", name = "优先治疗目标（开关）",
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；大地之盾优先给优先目标[1]（焦点兜底），激流/治疗链优先给优先目标，仅治疗专精显示",
                order = 9.5,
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
                order = 9.6,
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
                order = 9.7,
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
            rsNote = {
                type = "description",
                name = "|cFF888888说明：大地之盾自动挂焦点（焦点无效时给正在拉怪的坦克）；自然迅捷好着且有危急目标时自动交出迅捷链组合宏；排队读链子时自动开潮汐之力；低蓝自动插法力之泉图腾。脱战同样参与治疗，掉血就奶。|r",
                order = 10, fontSize = "medium",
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
        -- 半秒缓存内也要立即撤销已关闭的法力之泉，不能把上一次的推荐继续交给按键。
        if MT_SEAT_ID and lastSeatID==MT_SEAT_ID and (not Cfg("autoTotems",true) or not Cfg("useManaTotem",true)) then
            lastSeatID, lastCalcTime = nil, now-0.5
        end
        if (now - lastCalcTime >= 0.5) and (GCD <= Util.CastWindow()) then
            lastCalcTime = now
            -- 分组形态走 HK.GroupMode()：原先直接问 GetNumRaidMembers /
            -- GetNumPartyMembers，这两个 API 在 5.0.4 就被移除了，当前环境恒为 nil
            -- → 三段判定永远落到 else，单位池恒等于 { "player" }，25人本里
            -- 也只奶自己（用户反馈的「不会自动选目标治疗」根因）
            local mode = HK.GroupMode()
            local unitList
            if mode == "raid" then
                unitList = HK.BuildUnits(true, support40)
            elseif mode == "party" then
                unitList = { "player", "focus", "party1", "party2", "party3", "party4" }
            else
                unitList = { "player" }
            end
            -- 不治疗名单/停疗光环过滤（返回子集，席位口径不变）
            unitList = HK.FilterUnits(unitList)
            lastSeatID = Decide(unitList, mode ~= "raid")
        end
        return lastSeatID or NOOP_ID
    end,
})
