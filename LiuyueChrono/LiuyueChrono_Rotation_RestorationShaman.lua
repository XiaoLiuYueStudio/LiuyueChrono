-- 奶萨。危急时先救人，水之护盾独立于图腾和大地之盾维护。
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
    NS        = 16188,
    HealingWave = 49273, LesserHeal = 49276,   -- 自然迅捷（法术与buff同ID）
    TidalForce = 55198,  -- 潮汐之力（12秒治疗量+20%，3分钟CD，天赋技；buff同ID）
    ManaSpring = 58774,  -- 法力之泉图腾（等级7）
    WaterShield = 57960, ManaTide = 16190,
}
local RIPTIDE_SENT_ID = 61295

-- 迅捷链组合宏的伪席位ID（非真实法术，避开一切真实法术ID区间）
local SWIFT_CHAIN_KEY = 161880

-- ==========================================
-- 配置
-- ==========================================

-- ===== 治疗目标筛选（吸纳圣光之花 DRD_ZLMS_*，三治疗通用）=====
local GATE_KEY = {
    [S.HealingWave]="enableHealingWave", [S.LesserHeal]="enableLesserHeal",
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
local function HKHealable(unit, spell)
    return HK.Healable(unit, spell) and (not HK.ProfileAllows or HK.ProfileAllows(unit))
end

local function GetDefaultConfig()
    return {
        autoWaterShield=true, pullWater=4, earthMode=1, useManaTide=true,
        manaTidePct=30, preferChain=false, healIntensity=2,
        healBurst=true, burstHealPct=70, partyHurtCount=3, raidHurtCount=8,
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
        useSwiftChain        = true,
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

local function LoadFlag(key, default)
    local db = LiuyueChronoCommunityDB
    local cfg = db and db.specs and db.specs["resto_shaman"]
    if cfg and cfg[key]~=nil then return cfg[key]==true end
    local legacy = db and db.specConfigs and db.specConfigs["resto_shaman"]
    if legacy and legacy[key]~=nil then return legacy[key]==true end
    return default==true
end
local support40 = LoadFlag("support40BG")

-- 在途追踪：治疗链(含迅捷链)与激流
local tracker = HK.NewCastTracker({
    { id = S.ChainHeal, predict = 9000, unlockOnSuccess = true },
    { id = RIPTIDE_SENT_ID, predict = 2500, unlockOnSuccess = true },
    { id = S.Riptide, predict = 2500, unlockOnSuccess = true },
    { id = S.HealingWave, predict = 9500, unlockOnSuccess = true },
    { id = S.LesserHeal, predict = 4500, unlockOnSuccess = true },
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

-- 在原有席位之后追加直疗。保持原来的队员宏、图腾和空闲编号稳定。
local seatSpells,swiftSeats={},{}
for _,id in ipairs({S.HealingWave,S.LesserHeal}) do
    local spell=Util.SpellName(id) or (id==S.HealingWave and "治疗波" or "次级治疗波")
    seatOf[id]={}
    for _,unit in ipairs(UNITS) do
        local key=4000+#RESTO_S_ACTIONS+1
        RESTO_S_ACTIONS[#RESTO_S_ACTIONS+1]={key,"macro","/cast [@"..unit..",help,nodead] "..spell,GetSpellTexture(id)}
        seatOf[id][unit]=key
    end
end
for spell,map in pairs(seatOf) do
    for _,seat in pairs(map) do
        seatSpells[seat]=spell==SWIFT_CHAIN_KEY and S.ChainHeal or spell
        if spell==SWIFT_CHAIN_KEY then swiftSeats[seat]=true end
    end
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

-- 自身维护技能只追加一份动作，保留原本所有队友的编号。
local function selfAction(spell,name)
    local key=4000+#RESTO_S_ACTIONS+1
    RESTO_S_ACTIONS[#RESTO_S_ACTIONS+1]={key,"macro","/cast [@player] "..(Util.SpellName(spell) or name),GetSpellTexture(spell)}
    return key
end
local WATER=selfAction(S.WaterShield,"水之护盾")
local TIDE=selfAction(S.ManaTide,"法力之潮图腾")
local earth,water,tide,spring,force={key="earthMode"},{},{},{},{}
local waterRanks={52127,52129,52131,52134,52136,52138,24398,33736,57960}
local waterIDs={}
for _,id in ipairs(waterRanks) do waterIDs[id]=true end
local function waterRank()
    local rank=HK.ReadyRank(S.WaterShield)
    if rank then return rank end
    for i=#waterRanks-1,1,-1 do
        local id=waterRanks[i]
        if IsSpellKnown and IsSpellKnown(id) then return HK.ReadyRank(id) end
    end
end

local function personalShield()
    local waterName=GetSpellInfo(S.WaterShield)
    local earthName=GetSpellInfo(S.EarthShield)
    local lightning=GetSpellInfo(49281)
    for i=1,40 do
        local name,_,_,_,_,_,_,_,_,id,alt=UnitBuff("player",i,"HELPFUL")
        if not name then break end
        if waterIDs[id] or waterIDs[alt] or name==waterName or name=="水之护盾" or name=="Water Shield" then return "water" end
        if name==earthName or name=="大地之盾" or id==S.EarthShield or alt==S.EarthShield then return "earth" end
        if name==lightning or name=="闪电之盾" or name=="闪电盾" or id==49281 or alt==49281 then return "lightning" end
    end
end

local function manaAction()
    if not Cfg("autoTotems",true) then return end
    local has,name
    if GetTotemInfo then has,name=GetTotemInfo(3) end
    local mp=ManaPct()
    local replaceable=not has or (name and (name==GetSpellInfo(S.ManaSpring) or name:find("法力之泉",1,true)))
    local need=UnitAffectingCombat("player") and replaceable and Cfg("useManaTide",true)
        and mp<Cfg("manaTidePct",30) and HK.ReadyRank(S.ManaTide)
    if HK.Offer(tide,"player",need) then return TIDE end
    if not need and MT_SEAT_ID and HK.Offer(spring,"player",not has and Cfg("useManaTotem",true)
        and mp<Cfg("manaTotemPct",60) and HK.ReadyRank(S.ManaSpring)) then return MT_SEAT_ID end
end

local function Decide(unitList,isParty)
    local moving=HK.IsMoving()
    local intensity=({-5,0,3})[Cfg("healIntensity",2)] or 0
    local cfgSwift=Cfg("swiftPercent",35)
    local cfgRiptide=math.min(100,Cfg("riptidePercent",80)+intensity)
    local cfgChain=math.min(100,Cfg("chainHealPercent",95)+intensity)
    local cfgTankHP=Cfg("tankHealth",40000)
    local cfgDebuffs=Cfg("specialDebuffs",false)
    local minCount=LiuyueChrono.Tuning and LiuyueChrono:Tuning("chainCount") or 1
    local count,pool,byUnit=0,{},{}
    local low,debuff,tank,focused,prioHurt
    local chain=Gate(S.ChainHeal) and HK.ReadyRank(S.ChainHeal)
    local riptide=Gate(S.Riptide) and HK.ReadyRank(S.Riptide)
    for _,unit in ipairs(unitList) do
        if HKHealable(unit,S.ChainHeal) then
            local max=UnitHealthMax(unit)
            if max>0 then
                local gap=HK.HealthGap(unit,tracker)
                local pct=(1-gap/max)*100
                local i={unit=unit,pct=pct}
                pool[#pool+1]=i
                byUnit[unit]=i
                if pct<cfgChain then count=count+1 end
                if gap>0 and (not low or pct<low.pct) then low=i end
                local holding=max>cfgTankHP and UnitIsUnit(unit,unit.."targettarget")
                local assigned=UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)=="TANK"
                if holding then tank=tank or unit end
                if (holding or assigned) and (not focused or pct<focused.pct) then focused=i end
                if cfgDebuffs and HK.HasDangerDebuff(unit) and (not debuff or pct<debuff.pct) then debuff=i end
            end
        end
    end
    for _,unit in ipairs(HK.ResolvePriorityUnits(unitList)) do
        local i=byUnit[unit]
        if i and i.pct<cfgChain then prioHurt=i; break end
    end
    local function direct(i)
        if moving or not i then return end
        for _,id in ipairs({S.HealingWave,S.LesserHeal}) do
            local known=Gate(id) and HK.ReadyRank(id)
            if known and HK.Healable(i.unit,known) then return Seat(id,i.unit) end
        end
    end
    local mode=HK.CareMode("earthMode","enableEarthShield")
    local target,active=HK.CareTarget(earth,mode,unitList,S.EarthShield,tank)
    -- 有人危急时，不允许维护、回蓝或普通目标权重抢走救命的一口。
    if low and low.pct<=math.max(cfgSwift,45) then
        if low.pct<=cfgSwift and chain and Cfg("useSwiftChain",true)
            and (HK.ReadyRank(S.NS) or HK.HasAura("player",S.NS,false,false)) then
            return Seat(SWIFT_CHAIN_KEY,low.unit)
        end
        if riptide then return Seat(S.Riptide,low.unit) end
        local save=direct(low)
        if save then return save end
        if not moving and chain and count>=minCount then return Seat(S.ChainHeal,low.unit) end
        return NOOP_ID
    end
    local pressure=HK.Pressure(pool)
    local chainReady=chain and count>=minCount and not moving
    local urgent=low and low.pct<70
    local function chainAction()
        if not chainReady or not low then return end
        local i=low
        if not pressure and not urgent and prioHurt then i=prioHurt end
        local V2=LiuyueChrono.V2
        if not pressure and not urgent and V2 and V2.Get and V2:Get("aux","weightedHeal") then
            local candidate=byUnit[V2.Aux:BestHealTarget(unitList)]
            if candidate and candidate.pct<cfgChain then i=candidate end
        end
        if not urgent and TF_SEAT_ID and Cfg("useTidalForce",true) and HK.Offer(force,"player",
            HK.ReadyRank(S.TidalForce) and not HK.HasAura("player",S.TidalForce,false,false)) then return TF_SEAT_ID end
        return Seat(S.ChainHeal,i.unit)
    end
    if chainReady and (pressure or Cfg("preferChain",false)) then return chainAction() end
    if low and riptide and low.pct<cfgRiptide then
        local i=low
        if not urgent then
            if prioHurt and prioHurt.pct<cfgRiptide then i=prioHurt
            elseif debuff and debuff.pct<cfgRiptide then i=debuff
            elseif focused and focused.pct<cfgRiptide then i=focused end
        end
        if urgent or moving or isParty or i==prioHurt or i==debuff or i==focused or not chainReady then
            return Seat(S.Riptide,i.unit)
        end
    end
    if urgent then return chainAction() or direct(low) or NOOP_ID end

    local personal=personalShield()
    local earthReady=target and HK.ReadyRank(S.EarthShield)
    local selfEarth=earthReady and UnitIsUnit(target,"player") and (mode~=1 or personal=="earth")
    local left=active and HK.AuraRemain(active,S.EarthShield,false,true) or 0
    local refresh=target and (target~=active or (left>=0 and left<=3))
    if target and UnitIsUnit(target,"player") and mode==1 and personal~="earth" then refresh=false end
    if HK.Offer(earth,target,refresh and earthReady) then return Seat(S.EarthShield,target) end

    local waterDue=Cfg("autoWaterShield",true) and not personal and not selfEarth
        and not UnitIsDeadOrGhost("player") and not IsMounted() and HK.PullWindow("pullWater",4) and waterRank()
    if HK.Offer(water,"player",waterDue) then return WATER end
    local mana=manaAction()
    if mana then return mana end
    if chainReady then return chainAction() end
    if low and low.pct<cfgChain then return direct(low) or NOOP_ID end
    return NOOP_ID
end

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
    T("enableChainHeal", "使用治疗链", "同时控制迅捷链与优先名单。关闭后按直疗开关补血。", 42)
    T("useSwiftChain", "自然迅捷配合治疗链", "危急时使用，不受群疗人数影响。仍需开启治疗链。", 42.1)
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
        healer = true, idleAction = NOOP_ID,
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
                type = "toggle", name = "自动插图腾", order = 1.5,
                desc = "关闭后不自动使用法力之泉和法力之潮。水之护盾独立生效。",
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
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；大地之盾自动模式优先选名单中首个有效目标，激流/治疗链优先给优先目标，仅治疗专精显示",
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
                name = "|cFF888888水盾与图腾可分别设置。大地盾自动按优先名单、友方焦点和坦克选人。迅捷急救不受治疗链人数限制。|r",
                order = 10, fontSize = "medium",
            },
        }
t.enableEarthShield=HK.CareOption("earthMode","enableEarthShield",nil,"大地之盾目标",43)
        t.autoWaterShield={type="toggle",name="自动水之护盾",order=1.1,
            desc="缺盾时给自己补水盾，不占用图腾开关。急救优先，不替换身上已有的大地盾或闪电盾。",
            get=function() return Cfg("autoWaterShield",true) end,
            set=function(_,v) LiuyueChrono:SetSpecConfig("autoWaterShield",not not v) end}
        t.pullWater=HK.Range("pullWater","倒数水之护盾（秒）",1.2,0,10,0.5,4,"倒数开始后，进入指定秒数才补盾。0 只关闭倒数期间补盾。")
        t.useManaTide={type="toggle",name="自动法力之潮图腾",order=7.1,
            desc="战斗中低蓝且已学会时使用，允许替换法力之泉，保留其他水图腾。受自动插图腾控制。",
            get=function() return Cfg("useManaTide",true) end,
            set=function(_,v) LiuyueChrono:SetSpecConfig("useManaTide",not not v) end}
        t.manaTidePct=HK.Range("manaTidePct","法力之潮法力线（%）",7.2,10,90,5,30)
        t.preferChain={type="toggle",name="积极治疗链",order=4.1,
            desc="满足治疗链人数后优先读链。移动时仍可用激流，危急时先救最低血队员。",
            get=function() return Cfg("preferChain",false) end,
            set=function(_,v) LiuyueChrono:SetSpecConfig("preferChain",not not v) end}
        t.healIntensity=HK.Choice("healIntensity","治疗强度",4.2,{"节蓝","正常","积极"},2,
            "节蓝下调激流和治疗链血线5个百分点，积极上调3个百分点。迅捷急救血线独立。")
        HK.PressureOptions(t)
        for k, v in pairs(OPT_FOHL()) do t[k] = v end
        return HK.RefreshOnEdit(t,function()
            lastSeatID,lastCalcTime=nil,GetTime()-1
        end)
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
        if (seatSpells[lastSeatID] and not Gate(seatSpells[lastSeatID]))
            or (lastSeatID and lastSeatID==TF_SEAT_ID and (not Gate(S.ChainHeal) or not Cfg("useTidalForce",true)))
            or (swiftSeats[lastSeatID] and not Cfg("useSwiftChain",true)) then
            lastSeatID, lastCalcTime=nil,now-0.5
        end
        if (MT_SEAT_ID and lastSeatID==MT_SEAT_ID and (not Cfg("autoTotems",true) or not Cfg("useManaTotem",true)))
            or (lastSeatID==TIDE and (not Cfg("autoTotems",true) or not Cfg("useManaTide",true)))
            or (lastSeatID==WATER and (not Cfg("autoWaterShield",true) or personalShield())) then
            lastSeatID, lastCalcTime = nil, now-0.5
        end
        if (now - lastCalcTime >= 0.25) and (GCD <= Util.CastWindow()) then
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
            unitList = HK.DistinctUnits(HK.FilterUnits(unitList))
            lastSeatID = Decide(unitList, mode ~= "raid")
        end
        return lastSeatID or NOOP_ID
    end,
})
