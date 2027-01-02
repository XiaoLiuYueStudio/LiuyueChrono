-- 奶骑。先抢救，再维护道标，按实际缺口治疗并保留折射和预读。
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local HK = LiuyueChrono.HealKit

-- ==========================================
-- 技能 ID 表
-- ==========================================
local S = {
    HolyLight  = 48782,   -- 圣光术（大光）
    FlashLight = 48785,   -- 圣光闪现（小闪）
    Beacon     = 53563,   -- 圣光道标
    HolyShock  = 48825,   -- 神圣震击（瞬发6秒CD，暴击出圣光灌注）
    DivinePlea = 54428,   -- 神圣恳求（15秒回蓝25%，期间治疗量减半）
    DivineIllum = 31842,  -- 神启（15秒内下三口圣光/闪现不耗蓝）
    -- 审判/圣洁护盾（补全：旧表完全没有这两类技能，导致奶骑从不打审判、
    -- 不补圣洁护盾——用户反馈根因。审判共用 CD，智慧/圣光查 53408、公正查 53407）
    Judgement      = 20186,   -- 智慧审判（施放ID）
    JudgementLight = 20271,   -- 圣光审判（施放ID）
    JudgementJustice = 53407, -- 公正审判（用户实测施放ID；IconID 236258）
    JudgementCD    = 53408,   -- 审判冷却查询ID（智慧/圣光共用）
    SacredShield   = 53601,   -- 圣洁护盾（本人施放的持续增益）
}

-- ==========================================
-- 配置
-- ==========================================

-- ===== 治疗目标筛选（吸纳圣光之花 DRD_ZLMS_*，三治疗通用）=====
local GATE_KEY = {
    [S.HolyLight] = "enableHolyLight",
    [S.FlashLight] = "enableFlashLight",
    [S.HolyShock] = "enableHolyShock",
    [S.SacredShield] = "enableSacredShield",
    [S.Beacon] = "enableBeacon",
}

local function Gate(spellId)
    local key = GATE_KEY[spellId]
    if not key then return true end
    return LiuyueChrono:GetSpecConfig(key) ~= false
end

local function AutoOption(key, id, default, name, desc, order)
    return {
        type = "toggle", name = name, desc = desc, order = order,
        get = function()
            local value = LiuyueChrono:GetSpecConfig(key)
            if value == nil then value = default end
            return value and Gate(id)
        end,
        set = function(_, value)
            LiuyueChrono:SetSpecConfig(key, not not value)
            LiuyueChrono:SetSpecConfig(GATE_KEY[id], not not value)
        end,
    }
end

-- 目标筛选总闸（小队/职责）
local function HKHealable(unit, spell)
    return HK.Healable(unit, spell) and (not HK.ProfileAllows or HK.ProfileAllows(unit))
end

local function GetDefaultConfig()
    return {
        healIntensity=2, emergencyPct=45, shockMode=1, directBeacon=true,
        beaconMode=1, sacredMode=1, pullBeacon=6, pullSacred=4,
        healBurst=true, burstHealPct=70, partyHurtCount=3, raidHurtCount=8,
        holyLightGap     = 4000,   -- 圣光术触发的血量缺口
        flashGap         = 2000,   -- 圣光闪现触发的血量缺口（不得≥大光缺口）
        holyLightPredict = 12000,  -- 圣光术预计治疗量（在途抵扣）
        flashPredict     = 5000,   -- 圣光闪现预计治疗量（在途抵扣）
        tankHealth       = 40000,  -- 坦克血量判定阈值
        enableFlash      = true,   -- 新配置允许小闪
        preCast          = false,   -- 全场安全时强制预读
        debuffPreCast    = true,   -- 危险Debuff目标未掉血也预读
        autoBeaconFocus  = true,   -- 道标到期前自动给焦点补
        beaconEarly      = 1,
        sacredEarly      = 2,
        judgementTiming  = 1,      -- 1 续纯洁审判，2 冷却就绪
        useHolyShock     = true,   -- 使用神圣震击（救急+灌注）
        useManaRestore   = true,   -- 使用神圣恳求/神启续航（低蓝自动开）
        pleaManaPct      = 60,     -- 神圣恳求法力百分比阈值（低于此值且无人危急时开）
        illumManaPct     = 40,     -- 神启法力百分比阈值（低于此值且要读大光时开）
        specialDebuffs   = false,  -- TOC/ICC 危险Debuff特判
        support40BG      = true,   -- 40人战场单位池（加载期，改动需 /reload）
        judgementChoice  = "smart", -- 审判选择器（智能/圣光/智慧/公正），圣骑三系共用键，默认智慧
        -- ===== 吸纳圣光之花面板（2026-11-02）：技能开关 =====
        enableHolyLight      = true,  -- 使用圣光术
        enableFlashLight     = true,  -- 使用圣光闪现
        enableHolyShock      = true,  -- 使用神圣震击
        enableSacredShield   = true,  -- 使用圣洁护盾
        enableBeacon         = true,  -- 自动维护道标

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
    local cfg = db and db.specs and db.specs["holy_paladin"]
    if cfg and cfg[key]~=nil then return cfg[key]==true end
    local legacy = db and db.specConfigs and db.specConfigs["holy_paladin"]
    if legacy and legacy[key]~=nil then return legacy[key]==true end
    return default==true
end
local support40 = LoadFlag("support40BG", true)

-- 在途追踪：大光/小闪读条中，目标缺口扣预计量
local tracker = HK.NewCastTracker({
    { id = S.HolyLight, predict = 12000, unlockOnSuccess = true },
    { id = S.FlashLight, predict = 5000, unlockOnSuccess = true },
})

-- 审判内部 CD 兜底：WLK 审判共用 CD，但实测 GetSpellCooldown(20186) 恒返 0（惩戒骑结论），
-- 单靠 CD 查询会每 GCD 重推。记“实际施放成功”时刻，配时间窗（智慧/圣光 8s、公正 10s）双保险。
-- 仅奶骑监听态更新，避免非奶骑专精空跑事件回调。
local lastJudgeTime
do
    local judgeFrame = CreateFrame("Frame")
    judgeFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    judgeFrame:SetScript("OnEvent", function(_, _, unit, spellName, spellId)
        if not LiuyueChrono:IsSpecListening("holy_paladin") then return end
        if unit == "player" and (spellId==S.Judgement or spellId==S.JudgementCD or spellId==S.JudgementLight or spellId==S.JudgementJustice or spellName == (Util.SpellName(S.Judgement) or "智慧审判")
            or spellName == (Util.SpellName(S.JudgementLight) or "圣光审判")
            or spellName == (Util.SpellName(S.JudgementJustice) or "公正审判")) then
            lastJudgeTime = GetTime()
        end
    end)
end

-- ==========================================
-- 席位表：每个单位 × 大光/小闪/道标/震击/圣洁护盾 五个宏；恳求/神启/审判×3 全局席
-- （46单位×5+空转+全局席≈236，+公共席7=243；MaxActionCount=#ActionList 动态、msgr 帧池 2000，容量充足）
-- 2026-10-14 圣洁护盾从 [@player] 全局席改每单位席，盾才能给坦克/优先目标而非只套自己
-- ==========================================
local UNITS = HK.BuildUnits(true, support40)

local MACRO_SPELLS = { S.HolyLight, S.FlashLight, S.Beacon, S.HolyShock, S.SacredShield }
local MACRO_COUNT = #MACRO_SPELLS

local HOLY_ACTIONS = {}
local seatOf = {}   -- spellId -> unit -> 席位ID
for i, unit in ipairs(UNITS) do
    for k, spellId in ipairs(MACRO_SPELLS) do
        local id = 2000 + (i - 1) * MACRO_COUNT + k
        -- /startattack 保底：读条间隙维持平砍（通用做法）
        HOLY_ACTIONS[#HOLY_ACTIONS + 1] = {
            id, "macro",
            "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(spellId) or ""),
            GetSpellTexture(spellId),
        }
        seatOf[spellId] = seatOf[spellId] or {}
        seatOf[spellId][unit] = id
    end
end
local NOOP_ID = 2000 + #HOLY_ACTIONS + 1
HOLY_ACTIONS[#HOLY_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro", GetSpellTexture(6603),
}

-- 神圣恳求/神启全局自身席（自身施法无目标，整表各一席；技能书查得到才建，
-- 低等级未学时不占席不推荐）
local PLEA_SEAT_ID, ILLUM_SEAT_ID = nil, nil
if Util.SpellName(S.DivinePlea) ~= nil then
    PLEA_SEAT_ID = 2000 + #HOLY_ACTIONS + 1
    HOLY_ACTIONS[#HOLY_ACTIONS + 1] = {
        PLEA_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.DivinePlea) or "神圣恳求"),
        GetSpellTexture(S.DivinePlea),
    }
end
if Util.SpellName(S.DivineIllum) ~= nil then
    ILLUM_SEAT_ID = 2000 + #HOLY_ACTIONS + 1
    HOLY_ACTIONS[#HOLY_ACTIONS + 1] = {
        ILLUM_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.DivineIllum) or "神启"),
        GetSpellTexture(S.DivineIllum),
    }
end

-- 原目标的三种审判保持原席位。仅在玩家未选敌时，才考虑友方焦点正在打的敌人。
local judges = {}
local function AddJudgement(id, name, unit)
    local sid = 2000 + #HOLY_ACTIONS + 1
    local entry = {sid, "macro", "/cast [@"..unit..",harm,nodead,combat,nochanneling] "..name,
        GetSpellTexture(id), holyJudge=true}
    HOLY_ACTIONS[#HOLY_ACTIONS+1] = entry
    judges[sid] = {id=id, name=name}
    return sid
end
local wisdom = AddJudgement(S.Judgement,"智慧审判","target")
local light = AddJudgement(S.JudgementLight,"圣光审判","target")
local justice = AddJudgement(S.JudgementJustice,"公正审判","target")
for _,seat in ipairs({wisdom,light,justice}) do
    local info=judges[seat]
    info.focus=AddJudgement(info.id,info.name,"focustarget")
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

-- 各等级的纯洁审判共用名称。存在但读不到时间时不抢占治疗。
local pureRanks = {[53655]=true,[53656]=true,[53657]=true,[54152]=true,[54153]=true}
local function PureActive(cover)
    for i=1,40 do
        local name,_,_,_,_,e6,e7,_,_,id10,id11=UnitBuff("player",i,"HELPFUL")
        if not name then return false end
        if name=="纯洁审判" or pureRanks[id10] or pureRanks[id11] then
            local expiry=type(e7)=="number" and e7 or e6
            return type(expiry)~="number" or expiry<=0 or expiry-GetTime()-cover>=3
        end
    end
    return false
end

local breakable = {118,12824,12825,12826,28271,28272,28270,61305,61721,61780,51514,
    9484,9485,10955,3355,14308,14309,6770,2070,11297,51724,2637,18657,18658,20066,2094,1776,6358}
local function JudgeAction(cover)
    if not UnitAffectingCombat("player") or UnitChannelInfo("player") then return end
    if Cfg("judgementTiming",1)~=2 and PureActive(cover) then return end
    local unit="target"
    if not (UnitExists(unit) and UnitCanAttack("player",unit)) then
        if not UnitExists("focus") or not UnitIsFriend("player","focus") or UnitIsDeadOrGhost("focus") then return end
        unit="focustarget"
    end
    if not UnitExists(unit) or UnitIsDeadOrGhost(unit) or not UnitCanAttack("player",unit)
        or not UnitAffectingCombat(unit) then return end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.IsKologarnPart and not policy:IsKologarnPart(unit) then return end
    if unit=="focustarget" then
        if LiuyueChrono.APL.IsAOEIgnoredUnit and LiuyueChrono.APL:IsAOEIgnoredUnit(unit) then return end
        if CS.HasAnyDebuff and CS:HasAnyDebuff(unit,breakable) then return end
    end
    local choice=Cfg("judgementChoice","smart")
    local skills=LiuyueChrono.RotationSkills
    local function pick(seat)
        local info=judges[seat]
        if skills and skills.Allowed and not skills.Allowed("holy_paladin",seat) then return end
        local rank=info.id
        if seat==wisdom and IsSpellKnown and IsSpellKnown(S.JudgementCD) then rank=S.JudgementCD end
        if IsUsableSpell and not IsUsableSpell(rank) then return end
        if IsSpellInRange(info.name,unit)~=1 then return end
        -- 某些客户端只在 53408 报冷却，另一些只在实际施法 ID 上报。
        local function blocked(id)
            local start,duration,enabled=GetSpellCooldown(id)
            return (id==rank and enabled==0) or (start and start>0 and duration and duration>1.5
                and start+duration-GetTime()>cover)
        end
        if blocked(rank) or (rank~=S.JudgementCD and blocked(S.JudgementCD)) then return end
        if lastJudgeTime and GetTime()+cover-lastJudgeTime < (seat==justice and 10 or 8) then return end
        if unit=="focustarget" then return info.focus end
        return seat
    end
    if choice=="light" then return pick(light) end
    if choice=="wisdom" then return pick(wisdom) end
    if choice=="justice" then return pick(justice) end
    if choice=="smart" then return pick(wisdom) or pick(light) end
end

function LiuyueChrono.ConfirmHolyJudge(entry)
    local cover=Util.GCDCover(CS:GetSpellCD(61304))
    return LiuyueChrono._currentSpecKey=="holy_paladin" and cover<=Util.CastWindow(0)
        and JudgeAction(cover)==entry[1]
end

-- 预扫描池取缺口
local function ManaPct()
    local m = (UnitMana and UnitMana("player")) or (UnitPower and UnitPower("player")) or 0
    local mx = (UnitManaMax and UnitManaMax("player")) or (UnitPowerMax and UnitPowerMax("player")) or 0
    if mx <= 0 then return 100 end
    return m / mx * 100
end


local beacon, sacred, illum, plea = {key="beaconMode"}, {key="sacredMode"}, {}, {}
-- 中度掉血只给首次挂标留一口治疗。已挂过的目标续期、断档重补都不再等。
local function CareDue(state, unit, left, spell, early, cover, lock)
    local due=left==0 or (left>0 and early>0 and left<=cover+math.max(early,lock))
    if not unit or not due or not Gate(spell) or not HK.ReadyRank(spell) then
        HK.Offer(state,nil,false)
        return false
    end
    return true
end

-- 只有实际选中的动作才开始计时。未收到光环时短暂让出给治疗，避免连续失败后停补 12 秒。
local function CareOffer(state,unit,spell)
    if not HK.Offer(state,unit,true) then return end
    state.nextTry=math.min(state.nextTry, state.untilTime+0.45)
    return Seat(spell,unit)
end

local function Decide(unitList,cover)
    local moving = HK.IsMoving()
    local bigGap = Cfg("holyLightGap",4000)
    local smallGap = Cfg("flashGap",2000)
    if smallGap>=bigGap then smallGap=math.floor(bigGap/2) end
    local strength=Cfg("healIntensity",2)
    local factor=({1.35,1,0.75})[strength] or 1
    bigGap,smallGap=bigGap*factor,smallGap*factor
    local function available(spell)
        return Gate(spell) and HK.ReadyRank(spell)
    end
    local flash=Cfg("enableFlash",true) and available(S.FlashLight) and S.FlashLight
    local big=available(S.HolyLight) and S.HolyLight or flash
    local small=flash or big
    local shockMode=Cfg("shockMode",1)
    local shock=Cfg("useHolyShock",true) and available(S.HolyShock)
    local directBeacon=Cfg("directBeacon",true)
    local critical=Cfg("emergencyPct",45)
    local prep=Cfg("preCast",false)
    local special=Cfg("specialDebuffs",false)
    local pool,priority={},{}
    local mode=HK.CareMode("beaconMode","autoBeaconFocus","enableBeacon")
    local who,active=HK.CareTarget(beacon,mode,unitList,S.Beacon)
    for _,unit in ipairs(HK.ResolvePriorityUnits(unitList)) do priority[unit]=true end
    local selfUnit,mainTank,melee,incinerate,danger,lowest,marked
    local tankHP=Cfg("tankHealth",40000)
    for _,unit in ipairs(unitList) do
        if HKHealable(unit,S.FlashLight) then
            local max=UnitHealthMax(unit)
            if max>0 then
                local gap=HK.HealthGap(unit,tracker)
                local pct=100*(1-gap/max)
                local role=UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
                local tank=(GetPartyAssignment and GetPartyAssignment("MAINTANK",unit)) or role=="TANK"
                if not role or role=="NONE" then tank=tank or HK.GuessRole(unit,nil,max,tankHP)=="TANK" end
                local info={unit=unit,gap=gap,pct=pct,tank=tank,score=gap*(priority[unit] and 1.5 or 1)}
                pool[#pool+1]=info
                if UnitIsUnit(unit,"player") then selfUnit=unit end
                if unit==active or (mode==7 and HK.HasAura(unit,S.Beacon,false,true)) then marked=info end
                if gap>0 and (not lowest or pct<lowest.pct or (pct==lowest.pct and gap>lowest.gap)) then lowest=info end
                if special then
                    if HK.HasIncinerateFlesh(unit) then incinerate=unit end
                    if HK.HasDangerDebuff(unit) then danger=danger or unit end
                end
            end
        end
    end
    local best,urgent,relay
    for _,i in ipairs(pool) do
        if i~=marked then
            relay=relay or i.unit
            if i.tank then mainTank=mainTank or i.unit
            elseif not melee and HK.GuessRole(i.unit,nil,0,tankHP)=="MELEE" then melee=i.unit end
            if i.gap>0 and (not best or i.score>best.score) then best=i end
        end
        if i.gap>0 and (directBeacon or i~=marked) and (not urgent or i.pct<urgent.pct) then urgent=i end
    end
    local transferUnit=mainTank or melee or (selfUnit and (not marked or selfUnit~=marked.unit) and selfUnit) or relay
    local burst=HK.Pressure(pool)
    local sm=HK.CareMode("sacredMode","autoSacredShield","enableSacredShield")
    local target,shield=HK.CareTarget(sacred,sm,unitList,S.SacredShield,mainTank)
    local function heal(unit,spell)
        if unit and spell and not moving and HK.Healable(unit,spell) then return Seat(spell,unit) end
    end
    local function rescue(i)
        if not i then return end
        if shock and HK.Healable(i.unit,S.HolyShock) then return Seat(S.HolyShock,i.unit) end
        return heal(i.unit,big)
    end
    -- 先按实际血线救命，再考虑折射、优先权重和维护。关闭直接治疗时仍可通过其他人折射。
    if urgent and urgent.pct<=critical then
        local action=rescue(urgent)
        if action then return action end
    end
    if marked and marked.pct<=critical and not directBeacon then
        local action=heal(best and best.unit or transferUnit,big)
        if action then return action end
    end
    if incinerate then
        local u=incinerate
        if marked and marked.unit==u and not directBeacon then u=best and best.unit or transferUnit end
        local action=heal(u,big)
        if action then return action end
    end

    -- 估算下一次能出手的时间，防止明知下一个大光会跨过到期点仍去读条。
    local haste=1+(UnitSpellHaste and UnitSpellHaste("player") or 0)/100
    local gcd=math.max(1,1.5/haste)
    local lock=gcd+0.15
    if big and not moving and (lowest or prep) then
        local duration=(select(4,GetSpellInfo(big)) or 0)/1000
        lock=math.max(lock,duration+0.15)
    end
    local be,se=Cfg("beaconEarly",1),Cfg("sacredEarly",2)
    local bTime=who and who==active and HK.AuraRemain(active,S.Beacon,false,true) or 0
    local sTime=target and target==shield and HK.AuraRemain(shield,S.SacredShield,false,true) or 0
    -- 两个光环若会在连续两个出手机会内同时到期，先续更短的一个。
    if be>0 and se>0 and bTime>0 and sTime>0 and math.max(bTime,sTime)<=cover+lock+gcd then
        lock=lock+gcd
    end
    local markDue=CareDue(beacon,who,bTime,S.Beacon,be,cover,lock) and HK.PullWindow("pullBeacon",6)
    local shieldDue=CareDue(sacred,target,sTime,S.SacredShield,se,cover,lock) and HK.PullWindow("pullSacred",4)
    if markDue and bTime==0 and beacon.last~=UnitGUID(who) and lowest and lowest.pct<70 then
        if not beacon.wait or beacon.waitTarget~=UnitGUID(who) then
            beacon.wait,beacon.waitTarget=GetTime(),UnitGUID(who)
        end
        if GetTime()-beacon.wait<1.6 then
            markDue=false
            if shieldDue and sTime==0 and sacred.last~=UnitGUID(target) then shieldDue=false end
        end
    else beacon.wait=nil end
    local shieldFirst=shieldDue and sTime>0 and (bTime==0 or sTime<bTime)
    local maintenance=shieldFirst and CareOffer(sacred,target,S.SacredShield)
    if not maintenance and markDue then maintenance=CareOffer(beacon,who,S.Beacon) end
    if not maintenance and shieldDue and not shieldFirst then maintenance=CareOffer(sacred,target,S.SacredShield) end
    if maintenance then return maintenance end

    -- 中度群伤、危险机制和急救时让出审判，安全时不让普通治疗或预读无限挤掉审判。
    if not burst and not danger and (not lowest or lowest.pct>=70) then
        local judgement=JudgeAction(cover)
        if judgement then return judgement end
    end

    local candidate=best
    if directBeacon and marked and marked.gap>0 and (not candidate or marked.pct<70 and marked.pct<candidate.pct) then
        candidate=marked
    end
    if shock and shockMode~=3 and candidate and candidate.gap>=smallGap
        and (moving or shockMode==2 or candidate.gap<bigGap or burst)
        and HK.Healable(candidate.unit,S.HolyShock) then
        return Seat(S.HolyShock,candidate.unit)
    end
    if Cfg("useManaRestore",true) and UnitAffectingCombat("player") then
        local mp=ManaPct()
        local wantIllum=not moving and big==S.HolyLight and lowest and (burst or
            (mp<Cfg("illumManaPct",40) and lowest.gap>=bigGap))
        if ILLUM_SEAT_ID and HK.Offer(illum,"player",wantIllum and HK.ReadyRank(S.DivineIllum)
            and not HK.HasAura("player",S.DivineIllum,false,false)) then return ILLUM_SEAT_ID end
        local safe=not burst and (not lowest or lowest.pct>=math.max(65,critical))
        if PLEA_SEAT_ID and HK.Offer(plea,"player",safe and mp<Cfg("pleaManaPct",60)
            and HK.ReadyRank(S.DivinePlea) and not HK.HasAura("player",S.DivinePlea,false,false)) then return PLEA_SEAT_ID end
    end
    if not moving and big then
        -- 多人受伤时照顾非道标目标。只有道标受伤时可直接治疗，避免对满血自己空读。
        local i=candidate
        local transfer=marked and marked.gap or 0
        local gap=math.max(i and i.score or 0,transfer)
        if gap>=smallGap or (gap>0 and (prep or burst)) then
            local u=i and i.unit or transferUnit
            local action=heal(u,(gap>=bigGap or burst) and big or small)
            if action then return action end
        end
        if danger and Cfg("debuffPreCast",true) and (directBeacon or not marked or danger~=marked.unit) then
            return Seat(small,danger)
        end
    end
    if prep and small and not moving then
        local fallback=mainTank or melee or (selfUnit and (not marked or selfUnit~=marked.unit) and selfUnit)
        if fallback then return Seat(small,fallback) end
    end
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
    T("enableHolyLight", "使用圣光术", nil, 41)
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

LiuyueChrono:RegisterRotation("holy_paladin", {
    meta = {
        class = "PALADIN", tab = 1, order = 1, label = "奶骑",
        sqw = 400, sqwLabel = "法系400",
        healer = true, idleAction = NOOP_ID,
        keyTalents = {
            { tab = 1, spellID = 53563, name = "圣光道标" },
            { tab = 1, spellID = 20216, name = "神恩术" },
        },
    },
    ActionEntries = HOLY_ACTIONS,
    name = "小六月（圣骑士-神圣）",
    GetDefaultConfig = GetDefaultConfig,

    GetOptions = function()
        local t = {
            hpHeader = {
                type = "header", name = "【奶骑（神圣）专精设置】", order = 1,
            },
            holyLightGap = {
                type = "range", name = "圣光术缺口",
                desc = "血量缺口≥该值时读圣光术（默认4000）",
                min = 1000, max = 20000, step = 500, order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("holyLightGap") or 4000 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("holyLightGap", v) end,
            },
            flashGap = {
                type = "range", name = "圣光闪现缺口",
                desc = "血量缺口≥该值时考虑圣光闪现（不得≥大光缺口，默认2000）",
                min = 500, max = 10000, step = 250, order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("flashGap") or 2000 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("flashGap", v) end,
            },
            enableFlash = AutoOption("enableFlash", S.FlashLight, true, "允许圣光闪现",
                "小缺口允许使用圣光闪现，关闭后保留大光治疗方式。", 4),
            beaconEarly = {
                type = "range", name = "道标提前秒数",
                desc = "默认提前1秒。若下一次读条会跨过到期点则提前续，设为0只在缺失时补。",
                min = 0, max = 10, step = 1, order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("beaconEarly") or 1 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("beaconEarly", v) end,
            },
            preCast = {
                type = "toggle", name = "强制预读",
                desc = "全场安全时持续预读坦克/近战/自己（配合缺口阈值拉满可改为只奶T）",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("preCast") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("preCast", v) end,
            },
            debuffPreCast = {
                type = "toggle", name = "危险Debuff无脑预读",
                desc = "开启危险Debuff特判后，Debuff目标即使未掉血也提前预读",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("debuffPreCast") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("debuffPreCast", v) end,
            },
            specialDebuffs = {
                type = "toggle", name = "TOC/ICC危险Debuff特判",
                desc = "开启后对血肉成灰/燃烧弹等危险Debuff目标优先施法",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("specialDebuffs") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("specialDebuffs", v) end,
            },
            support40BG = {
                type = "toggle", name = "支持40人战场",
                desc = "单位池扩展到raid40（奶骑席位充裕可安全开启）。席位表按此构建，改动需 /reload",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("support40BG") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("support40BG", v) end,
            },
            useHolyShock = AutoOption("useHolyShock", S.HolyShock, true, "使用神圣震击",
                "按神圣震击策略和急救血线使用，关闭后所有策略均跳过。", 11),
            useManaRestore = {
                type = "toggle", name = "自动续航（恳求/神启）",
                desc = "战斗中低蓝读大光或群伤时优先神启。非群伤且全队预计血线至少65%才开恳求。",
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("useManaRestore") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useManaRestore", v) end,
            },
            pleaManaPct = {
                type = "range", name = "恳求法力线",
                desc = "法力百分比低于该值且全队血线安全时才开神圣恳求（默认60%）",
                min = 20, max = 90, step = 5, order = 13,
                get = function() return LiuyueChrono:GetSpecConfig("pleaManaPct") or 60 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("pleaManaPct", v) end,
            },
            illumManaPct = {
                type = "range", name = "神启法力线",
                desc = "法力百分比低于该值且正排队读大光时才开神启（默认40%）",
                min = 10, max = 80, step = 5, order = 14,
                get = function() return LiuyueChrono:GetSpecConfig("illumManaPct") or 40 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("illumManaPct", v) end,
            },
            showJudgeSelector = {
                type = "toggle", name = "显示审判选择器",
                desc = "在游戏界面显示圣骑士专属的审判选择器小面板（智能/圣光/智慧/公正），战斗中可切换",
                order = 15,
                get = function() return LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showJudgeSelector ~= false end,
                set = function(_, v)
                    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
                    LiuyueChronoCommunityDB.showJudgeSelector = v
                    if LiuyueChrono.RefreshJudgeSelector then LiuyueChrono:RefreshJudgeSelector() end
                end,
            },
            showPriorityHealPanel = {
                type = "toggle", name = "优先治疗目标（开关）",
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；道标自动模式优先选名单中首个有效目标，大光/小闪/震击缺口对优先目标加权，仅治疗专精显示",
                order = 15.5,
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
                order = 15.6,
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
                order = 15.7,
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
            hpNote = {
                type = "description",
                name = "|cFF888888道标与圣洁护盾分别选人。自动模式优先名单，其次友方焦点和坦克。急救优先于补标。关闭强制预读可减少满血时的圣光术。|r",
                order = 16, fontSize = "medium",
            },
        }
        t.sacredEarly=HK.Range("sacredEarly","护盾提前秒数",12.6,0,10,1,2,
            "圣洁护盾默认提前2秒。若下一次读条会跨过到期点则提前续，设为0只在缺失时补。")
        t.judgementTiming=HK.Choice("judgementTiming","审判时机",14.5,{"仅续纯洁审判","冷却好了就打"},1,
            "仅续时，在纯洁审判缺失或剩余不足3秒时打。冷却模式不等急速到期。均让位于急救、群伤、道标和护盾。无敌对目标时可对友方焦点正在攻击的敌人施放。")
        t.autoBeaconFocus=HK.CareOption("beaconMode","autoBeaconFocus","enableBeacon","圣光道标目标",5)
        t.autoSacredShield=HK.CareOption("sacredMode","autoSacredShield","enableSacredShield","圣洁护盾目标",12.5)
        t.shockMode=HK.Choice("shockMode","神圣震击策略",11.1,{"常规","积极","仅急救"},1,
            "常规用于急救、移动及中等缺口，积极优先使用瞬发，仅急救只在达到急救血线时使用。")
        t.emergencyPct=HK.Range("emergencyPct","急救血线（%）",11.2,20,65,5,45,
            "按扣除在途治疗后的预计血线先救最低者，优先瞬发震击。")
        t.directBeacon={type="toggle",name="允许直接治疗道标",order=6.1,
            desc="危急或只有道标目标掉血时可直接治疗。关闭时通过治疗其他人折射。",
            get=function() return Cfg("directBeacon",true) end,
            set=function(_,v) LiuyueChrono:SetSpecConfig("directBeacon",not not v) end}
        t.healIntensity=HK.Choice("healIntensity","治疗强度",2.5,{"节蓝","正常","积极"},2,
            "节蓝提高35%缺口阈值，积极降低25%。急救血线和强制预读独立生效。")
        t.pullBeacon=HK.Range("pullBeacon","倒数道标（秒）",17,0,12,0.5,6,"仅在开怪倒数中生效，0 表示倒数期间不补。")
        t.pullSacred=HK.Range("pullSacred","倒数圣洁护盾（秒）",18,0,12,0.5,4,"仅在开怪倒数中生效，0 表示倒数期间不补。")
        HK.PressureOptions(t)
        for k, v in pairs(OPT_FOHL()) do t[k] = v end
        return HK.RefreshOnEdit(t,function()
            lastSeatID,lastCalcTime=nil,GetTime()-1
        end)
    end,

    GetNextSpell = function()
        -- 脱战同样参与治疗决策（旧版返回 6603 会引导 /startattack 误切敌对目标）
        -- 全队满血时 Decide 自然回空转席

        local GCD = Util.GCDCover(CS:GetSpellCD(61304))
        if UnitChannelInfo("player") or GCD>Util.CastWindow(0) then
            lastSeatID,lastCalcTime=nil,GetTime()-1
            return NOOP_ID
        end
        local now = GetTime()
        if (lastSeatID and lastSeatID~=NOOP_ID and lastSeatID<=2000+#UNITS*MACRO_COUNT
            and not Gate(MACRO_SPELLS[(lastSeatID-2001)%MACRO_COUNT+1])) then
            lastSeatID,lastCalcTime=nil,now-0.5
        end
        if now-lastCalcTime>=0.12 then
            lastCalcTime = now
            -- 分组形态走 HK.GroupMode()：原先直接问 GetNumRaidMembers /
            -- GetNumPartyMembers，这两个 API 在 5.0.4 就被移除了，当前环境恒为 nil
            -- → 三段判定永远落到 else，单位池只剩自己+焦点，团队里
            -- 从不选队友（用户反馈的「不会自动选目标治疗」根因）
            local mode = HK.GroupMode()
            local unitList
            if mode == "raid" then
                unitList = HK.BuildUnits(true, support40)
            elseif mode == "party" then
                unitList = { "player", "focus", "party1", "party2", "party3", "party4" }
            else
                unitList = { "player", "focus" }
            end
            -- 不治疗名单/停疗光环过滤（返回子集，席位口径不变）
            unitList = HK.DistinctUnits(HK.FilterUnits(unitList))
            lastSeatID = Decide(unitList,GCD)
        end
        return lastSeatID or NOOP_ID
    end,
})
