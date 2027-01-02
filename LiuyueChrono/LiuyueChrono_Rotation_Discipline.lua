-- ============================================================
-- 戒律牧（戒律牧师）治疗循环
-- ==========================================
-- 百分比阈值状态机（血量缺口按在途读条预计量修正后反推百分比）：
-- 苦修   血肉成灰 > 急救（有群疗时低于35%，否则低于50%，仍受用户血线限制） > 兜底阈值档（引导中不重复放）
-- 保命   绝望祷言：自己血线<阈值瞬发自保（最高优先级，可关；用户确认后新增）
-- 真言盾  危险Debuff目标 > 急救 > 战斗中优先目标保盾 > 兜底阈值档（虚弱灵魂/已有盾跳过）
-- 愈合    危险Debuff目标(全团安全时) > 兜底阈值档 > 正在拉怪的坦克
-- 快疗   血肉成灰 > 最低血线兜底
-- 群疗   同小队治疗祷言；自身与队友均受伤时联结治疗。心灵专注按策略附带在实际治疗宏。
-- 回蓝   暗影魔：法力达到或低于阈值时对交战首领施放（急救优先）
-- 铺盾   默认关闭；开启后仅战斗中法力充足时允许预铺。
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
    Prayer  = 48072,   -- 治疗祷言
    Binding = 48120,   -- 联结治疗
    Focus   = 14751,   -- 心灵专注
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
local function HKHealable(unit, spell)
    return HK.Healable(unit, spell) and (not HK.ProfileAllows or HK.ProfileAllows(unit))
end

local function GetDefaultConfig()
    return {
        penancePercent  = 50,     -- 苦修触发血量百分比
        shieldPercent   = 85,     -- 真言术盾触发血量百分比
        priorityShield  = true,   -- 只对优先名单免除常规血线
        blanketShield   = false,  -- 默认按血线与危险机制治疗
        shieldManaFloor = 60,     -- 仅约束空闲预铺
        pomPercent      = 50,     -- 愈合祷言触发血量百分比
        flashPercent    = 50,     -- 快速治疗触发血量百分比
        innerFocusMode  = 1,      -- 爆发治疗 / 冷却就绪 / 手动
        enablePrayer    = true,
        prayerPercent   = 70,
        prayerCount     = 3,
        enableBinding   = true,
        bindingSelfPercent = 75,
        bindingTargetPercent = 75,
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

local function LoadFlag(key, default)
    local db = LiuyueChronoCommunityDB
    local cfg = db and db.specs and db.specs["discipline"]
    if cfg and cfg[key]~=nil then return cfg[key]==true end
    local legacy = db and db.specConfigs and db.specConfigs["discipline"]
    if legacy and legacy[key]~=nil then return legacy[key]==true end
    return default==true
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
-- 保持原有 3000 段编号；多人治疗和联动宏使用独立编号。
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
            GetSpellTexture(spellId), hint=Util.SpellName(spellId), unit=unit,
        }
        seatOf[spellId] = seatOf[spellId] or {}
        seatOf[spellId][unit] = id
    end
end
local NOOP_ID = 3000 + #DISC_ACTIONS + 1
DISC_ACTIONS[#DISC_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro", GetSpellTexture(S.Penance),
}

-- 绝望祷言只对自己生效。保留原有暗影魔席位号作为当前目标宏。
local DESP_SEAT_ID
if Util.SpellName(S.Desperate) ~= nil then
    DESP_SEAT_ID = 3000 + #DISC_ACTIONS + 1
    DISC_ACTIONS[#DISC_ACTIONS + 1] = {
        DESP_SEAT_ID, "macro",
        "/cast " .. (Util.SpellName(S.Desperate) or "绝望祷言"),
        GetSpellTexture(S.Desperate), hint="绝望祷言", unit="player",
    }
end
-- 提示实际的暗影魔目标，玩家自行施放。
local fiends = {}
local fiendName = Util.SpellName(S.Shadowfiend) or "暗影魔"
for _, unit in ipairs({"target","targettarget","focustarget","boss1","boss2","boss3","boss4","boss5"}) do
    local macro = "/cast [@"..unit..",harm,nodead,combat,nochanneling] "..fiendName
    local entry = {3000 + #DISC_ACTIONS + 1, "macro", macro, GetSpellTexture(S.Shadowfiend), discFiend=unit, hint=fiendName, unit=unit}
    DISC_ACTIONS[#DISC_ACTIONS+1] = entry
    fiends[#fiends+1] = entry
end

-- 旧技能的席位号和自定义宏保持原样。新技能与专注联动宏在加载时登记，战斗中只选现成宏。
local names = {
    [S.Shadowfiend]=fiendName, [S.Prayer]="治疗祷言", [S.Binding]="联结治疗", [S.Focus]="心灵专注",
    [S.PWS]="真言术：盾", [S.Penance]="苦修", [S.Flash]="快速治疗", [S.PoM]="愈合祷言",
}
local groupActions, withFocus = {}, {}
local directHeal = {}
seatOf[S.Prayer], seatOf[S.Binding] = {}, {}
for i, unit in ipairs(UNITS) do
    local cast = "/cast [@" .. unit .. ",help,nodead] "
    local guard = "/stopmacro [channeling][@" .. unit .. ",noexists][@" .. unit .. ",nohelp][@" .. unit .. ",dead]\n"
    for _, spell in ipairs({S.Prayer, S.Binding}) do
        if spell ~= S.Binding or unit ~= "player" then
            local id = 3300 + i * 2 + (spell == S.Binding and 1 or 0)
            seatOf[spell][unit] = id
            directHeal[id] = true
            DISC_ACTIONS[#DISC_ACTIONS+1] = {id, "macro", cast..names[spell], GetSpellTexture(spell), hint=names[spell], unit=unit}
        end
    end
    for _, spell in ipairs({S.Prayer, S.Binding, S.Penance, S.Flash, S.PoM, S.PWS}) do
        local plain = seatOf[spell][unit]
        if plain then
            local id = 3600 + #groupActions
            withFocus[plain] = id
            directHeal[id] = directHeal[plain]
            groupActions[#groupActions+1] = {
                id, "macro", guard .. "/cast [@player] 心灵专注\n" .. cast .. names[spell],
                GetSpellTexture(spell), displayLabel="心灵专注 + "..names[spell], displaySpell=spell, hint="心灵专注 + "..names[spell], unit=unit,
            }
        end
    end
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
    if mx <= 0 then return nil end
    return m / mx * 100
end

local function ReadyRank(spell)
    local skills = LiuyueChrono.RotationSkills
    local rank
    if skills and skills.Learned then
        rank = skills.Learned(names[spell], spell)
    elseif IsSpellKnown and IsSpellKnown(spell) then
        rank = spell
    end
    if not rank then return end
    rank = type(rank) == "number" and rank or spell
    if not HK.SpellReady(rank) then return end
    if IsUsableSpell then
        local usable, lowMana = IsUsableSpell(rank)
        if not usable or usable == 0 or (lowMana and lowMana ~= 0) then return end
    end
    return rank
end

local function FiendReady()
    return Cfg("useShadowfiend", true) and UnitAffectingCombat("player")
        and (ManaPct() or 101) <= Cfg("fiendManaPct",40) and not UnitChannelInfo("player")
        and ReadyRank(S.Shadowfiend)
end

local function FiendTarget(unit)
    if unit == "targettarget" and not UnitIsFriend("player","target") then return false end
    if not UnitExists(unit) or UnitIsDeadOrGhost(unit) or not UnitCanAttack("player",unit)
        or not UnitAffectingCombat(unit) or (UnitIsPlayer and UnitIsPlayer(unit)) then return false end
    -- 正在主动选中敌人时，不越过当前目标把回蓝宠物派到另一个首领。
    if unit ~= "target" and UnitExists("target") and UnitCanAttack("player","target")
        and not UnitIsDeadOrGhost("target") then return false end
    return IsSpellInRange(fiendName, unit) == 1 and Util.SceneBurstOK(unit)
end

-- 当前读条预测和客户端预计治疗可能包含同一笔治疗，取两者中较高的有效血量。
local function EffectivePct(info)
    if not UnitGetIncomingHeals or info.hpMax <= 0 then return info.pct end
    local incoming = UnitGetIncomingHeals(info.unit) or 0
    if incoming <= 0 then return info.pct end
    return math.min(100, math.max(info.pct, (UnitHealth(info.unit) + incoming) * 100 / info.hpMax))
end

-- 同队有多个可选落点时，优先覆盖更多伤员，其次看总缺血比例和施法目标血量。
-- 客户端没有提供副本内坐标时，按实际小队和治疗射程判断。
local function PrayerTarget(groups, need, rank)
    local best, count, missing
    for team=1,8 do
        local group = groups[team]
        if group and group.hurt >= need then
            if UnitPosition then
                for _, member in ipairs(group) do
                    local x, y, _, map = UnitPosition(member.unit)
                    member.x, member.y, member.map = x, y, map
                end
            end
            for _, center in ipairs(group) do
                local n, gap = 0, 0
                for _, member in ipairs(group) do
                    -- 仅伤员计数。健康队友要有坐标证实能覆盖伤员，才有理由作为中心。
                    local located = center.x and center.y and member.x and member.y
                    if member.hurt and ((not located and center.hurt) or (located and center.map == member.map
                        and (center.x-member.x)^2 + (center.y-member.y)^2 <= 30^2)) then
                        n, gap = n+1, gap+100-member.effective
                    end
                end
                if n >= need and (not rank or HK.Healable(center.unit,rank)) and (not best or n > count or (n == count and
                    (gap > missing or (gap == missing and center.effective < best.effective)))) then
                    best, count, missing = center, n, gap
                end
            end
        end
    end
    return best and best.unit
end

-- 只在同一实际小队内计数，不能把 player、partyN、raidN 当成三名队员。
-- 团队只统计 raidN；名册还没就绪时跳过未知分组，不把全团合并为一队。
local function MultiHeal(basics, isParty, moving, mode)
    local prayerOn = not moving and Cfg("enablePrayer", true)
    local bindingOn = not moving and Cfg("enableBinding", true)
    if not prayerOn and not bindingOn and mode ~= 1 then return end
    local prayerHP = Cfg("prayerPercent", 70)
    local need = Cfg("prayerCount", 3)
    local selfHP = Cfg("bindingSelfPercent", 75)
    local targetHP = Cfg("bindingTargetPercent", 75)
    local groups, seen = {}, {}
    local me, partner, partnerPct = 100, nil, 100
    for _, info in ipairs(basics) do
        local unit = info.unit
        local index = not isParty and tonumber(unit:match("^raid(%d+)$"))
        local guid = UnitGUID(unit) or unit
        if (isParty or index) and info.hpMax > 0 and not seen[guid] then
            seen[guid] = true
            local pct = EffectivePct(info)
            if UnitIsUnit(unit, "player") then
                me = pct
            elseif bindingOn and pct < targetHP and pct < partnerPct then
                partner, partnerPct = unit, pct
            end
            local team
            if isParty then team = 1
            elseif GetRaidRosterInfo then team = select(3, GetRaidRosterInfo(index)) end
            if team and team >= 1 and team <= 8 then
                local g = groups[team]
                if not g then g = {hurt=0}; groups[team] = g end
                info.effective = pct
                info.hurt = pct < 100 and pct <= prayerHP
                if info.hurt then g.hurt = g.hurt + 1 end
                g[#g+1] = info
            end
        end
    end
    local rank = prayerOn and ReadyRank(S.Prayer)
    local best = PrayerTarget(groups, need, rank)
    local prayer = best and rank and Seat(S.Prayer, best)
    local binding
    if partner and me < selfHP then
        local rank = ReadyRank(S.Binding)
        if rank and HK.Healable(partner, rank) then binding = Seat(S.Binding, partner) end
    end
    -- 两人中有人危急时优先短读条。通常先照顾达到人数要求的小队。
    local urgent = binding and math.min(me, partnerPct) < 50
    return prayer, binding, urgent, best ~= nil
end

-- 先确定真正需要的治疗，再决定是否附带心灵专注。没有独立的空转专注推荐。
local function FocusedHeal(id, mode, pressure, spell)
    if not withFocus[id] or (mode ~= 1 and mode ~= 2) or not UnitAffectingCombat("player") then return id end
    if mode == 1 and not pressure and not HK.HasAura("player", 2825, false, false)
        and not HK.HasAura("player", 32182, false, false) and not HK.HasAura("player", 10060, false, false) then
        return id
    end
    if HK.HasAura("player", S.Focus, false, false) or not ReadyRank(S.Focus) then return id end
    if spell and not ReadyRank(spell) then return id end
    return withFocus[id]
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

    local focusMode = Cfg("innerFocusMode", 1)
    -- GetNextSpell 已确认读条和公共冷却进入施法队列窗口。允许在快疗收尾时预选祷言。
    local casting = UnitCastingInfo("player")
    local busy = moving or (casting and casting ~= names[S.Flash])
    local prayer, binding, urgentPair, groupDamage = MultiHeal(basics, isParty, busy, focusMode)
    local pressure = groupDamage or lowestPct < 50
    -- 仅在祷言确实可放时收窄单体急救范围，避免一名中度掉血者长期压住整队群疗。
    local rescue = prayer and 35 or 50
    local function Heal(spell, unit)
        return FocusedHeal(Seat(spell, unit), focusMode, pressure, spell)
    end

    -- 苦修：血肉成灰
    if penanceReady and not penanceChanneling and incinerateUnit ~= "" and not moving then
        if Gate(S.Penance) then return Heal(S.Penance, incinerateUnit) end
    end
    -- 苦修：危急队友，仍遵守用户血线。
    if penanceReady and not penanceChanneling and lowestUnit ~= ""
        and lowestPct < rescue and lowestPct < cfgPenance and not moving then
        if Gate(S.Penance) then return Heal(S.Penance, lowestUnit) end
    end
    -- 快疗：血肉成灰
    if incinerateUnit ~= "" and not moving then
        if Gate(S.Flash) then return Heal(S.Flash, incinerateUnit) end
    end
    -- 盾：危险Debuff目标（无虚弱且无盾）
    if tocDebuffUnit ~= ""
        and not HK.HasAura(tocDebuffUnit, D.WeakenedSoul, true, false)
        and not HK.HasAura(tocDebuffUnit, S.PWS, false, false) then
        if Gate(S.PWS) then return Heal(S.PWS, tocDebuffUnit) end
    end
    -- 愈合：危险Debuff目标（全团安全前提，无愈合无盾）
    if pomReady and tocDebuffUnit ~= "" and lowestPct >= 50
        and not HK.HasAura(tocDebuffUnit, S.PoM, false, false)
        and not HK.HasAura(tocDebuffUnit, S.PWS, false, false) then
        if Gate(S.PoM) then return Heal(S.PoM, tocDebuffUnit) end
    end
    -- 盾：危急保命。
    if noShieldUnit ~= "" and noShieldPct < rescue and noShieldPct < cfgShield then
        if Gate(S.PWS) then return Heal(S.PWS, noShieldUnit) end
    end

    if urgentPair and (not prayer or lowestPct < rescue) then return FocusedHeal(binding, focusMode, true) end
    if lowestPct < rescue and lowestPct < cfgFlash and not moving and Gate(S.Flash) then
        return Heal(S.Flash, lowestUnit)
    end

    if lowestPct >= rescue and FiendReady() then
        for _, entry in ipairs(fiends) do
            if FiendTarget(entry.discFiend) then return entry[1] end
        end
    end
    if prayer then return FocusedHeal(prayer, focusMode, true) end

    if UnitAffectingCombat("player") and Cfg("priorityShield",true) and Gate(S.PWS) and ReadyRank(S.PWS) then
        for _, unit in ipairs(prio) do
            if shieldOKOf[unit] and HK.Healable(unit,S.PWS) then return Heal(S.PWS, unit) end
        end
    end
    if binding then return FocusedHeal(binding, focusMode, pressure) end

    -- ===== 优先治疗目标（面板 3 槽，按面板顺序）：危急救急之后、常规兜底之前 =====
    -- 套盾/苦修/愈合/快疗均优先给优先目标：prio[1] 逐项判完再轮 prio[2]，尊重面板优先级
    for _, pu in ipairs(prio) do
        local ppct = pctOf[pu]
        if ppct then
            -- 盾：无盾且未虚弱灵魂即先套（预防性，血线阈值用 shieldPercent）
            if shieldOKOf[pu] and ppct < cfgShield then
                if Gate(S.PWS) then return Heal(S.PWS, pu) end
            end
            -- 苦修：优先目标血线低于苦修线（站桩）
            if penanceReady and not penanceChanneling and ppct < cfgPenance and not moving then
                if Gate(S.Penance) then return Heal(S.Penance, pu) end
            end
            -- 愈合：优先目标无愈合无盾且低于愈合线
            if pomReady and pomOKOf[pu] and ppct < cfgPom then
                if Gate(S.PoM) then return Heal(S.PoM, pu) end
            end
            -- 快疗：优先目标低于快疗线（站桩）
            if ppct < cfgFlash and not moving then
                if Gate(S.Flash) then return Heal(S.Flash, pu) end
            end
        end
    end

    -- 苦修：兜底阈值档
    if penanceReady and not penanceChanneling and lowestUnit ~= ""
        and lowestPct < cfgPenance and not moving then
        if Gate(S.Penance) then return Heal(S.Penance, lowestUnit) end
    end
    -- 愈合：兜底阈值档
    if pomReady and noPomUnit ~= "" and noPomPct < cfgPom then
        if Gate(S.PoM) then return Heal(S.PoM, noPomUnit) end
    end
    -- 盾：兜底阈值档
    if noShieldUnit ~= "" and noShieldPct < cfgShield then
        if Gate(S.PWS) then return Heal(S.PWS, noShieldUnit) end
    end
    -- 愈合：正在拉怪的坦克（全团安全前提）
    if pomReady and pomTank ~= "" and lowestPct >= 50 then
        if Gate(S.PoM) then return Seat(S.PoM, pomTank) end
    end
    -- 快疗：最低血线兜底
    if lowestUnit ~= "" and lowestPct < cfgFlash and not moving then
        if Gate(S.Flash) then return Heal(S.Flash, lowestUnit) end
    end
    -- 空闲预铺单独授权。急救、特殊减益、血线盾和回蓝均在上面优先处理。
    if not Cfg("blanketShield",false) or not UnitAffectingCombat("player")
        or (ManaPct() or -1) < (tonumber(Cfg("shieldManaFloor",60)) or 60) then return NOOP_ID end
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
            set = function(_, v) LiuyueChrono:SetSpecConfig(key, v and true or false); lastCalcTime, lastSeatID = -1, nil end,
        }
    end
t.hdrDiscHeal = { type="header", name="【心灵专注与多人治疗】", order=13 }
    local function save(key, value)
        LiuyueChrono:SetSpecConfig(key, value)
        lastCalcTime, lastSeatID = -1, nil
    end
    local function slider(key, label, order, initial, desc, people)
        local low, high, step = people and 1 or 10, people and 5 or 100, people and 1 or 5
        t[key] = {
            type="range", name=label, order=order, desc=desc, min=low, max=high, step=step,
            get=function() return Cfg(key, initial) end,
            set=function(_, v) save(key, math.min(high, math.max(low, tonumber(v) or initial))) end,
        }
    end
    local modes = { "爆发治疗", "冷却就绪", "手动" }
    t.innerFocusMode = {
        type="select", name="心灵专注", order=14, values=modes,
        desc="仅战斗中随有效治疗使用。爆发治疗在嗜血、英勇、能量灌注、同队群伤达标或有人低于50%时开启。冷却就绪时配合下一次治疗。手动时保留给自己。",
        get=function() return Cfg("innerFocusMode", 1) end,
        set=function(_, v) v=tonumber(v); if modes[v] then save("innerFocusMode", v) end end,
    }
    T("enablePrayer", "使用治疗祷言", "仅统计同一小队内符合治疗条件的伤员。能取得坐标时，优先选择30码内覆盖伤员更多的目标。", 15)
    slider("prayerPercent", "治疗祷言血线（%）", 16, 70, "预计血量不高于此值的伤员计入人数，满血不计入。")
    slider("prayerCount", "治疗祷言人数", 17, 3, "同一小队达到血线条件的伤员数。达标后优先群疗，低于35%时先救急。", true)
    T("enableBinding", "使用联结治疗", "自身和另一名队友均低于对应血线时治疗两人，独立于快速治疗开关。", 18)
    slider("bindingSelfPercent", "联结治疗自身血线（%）", 19, 75, "自身预计血量低于此值时考虑联结治疗。")
    slider("bindingTargetPercent", "联结治疗队友血线（%）", 20, 75, "从低于此血线的队友中选择预计血量最低者。")

    t.hdrSkill = { type = "header", name = "【技能开关】", order = 40 }
    T("priorityShield", "优先目标保持真言术：盾", "战斗中按优先名单顺序补盾，名单内不受盾血线限制。已有盾、虚弱灵魂、停疗或超距时跳过。急救与达标群疗优先。", 3.05)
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
            set = function(_, v) LiuyueChrono:SetSpecConfig(key, v and true or false); lastCalcTime, lastSeatID = -1, nil end,
        }
    end
    return t
end

LiuyueChrono:RegisterRotation("discipline", {
    meta = {
        class = "PRIEST", tab = 1, order = 1, label = "戒律",
        sqw = 400, sqwLabel = "法系400",
        healer = true, idleAction = NOOP_ID,
        keyTalents = {
            { tab = 1, spellID = 53007, name = "苦修" },
            { tab = 1, spellID = 10060, name = "能量灌注" },
        },
    },
    ActionEntries = DISC_ACTIONS,
    GroupActions = groupActions,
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
                desc = "普通队员低于此血线时给盾（默认85%）。开启保盾后，战斗中的优先目标不受此限制。",
                min = 30, max = 100, step = 5, order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("shieldPercent") or 85 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shieldPercent", v) end,
            },
            blanketShield = {
                type="toggle", name="空闲预铺盾", order=3.1,
                desc="默认关闭。开启后仅在战斗中且法力充足时给健康队友预铺。关闭不影响血线盾和危险减益救急。",
                get=function() return Cfg("blanketShield",false)==true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("blanketShield",v) end,
            },
            shieldManaFloor = {
                type="range", name="预铺盾最低法力（%）", order=3.2,
                min=0, max=100, step=5, desc="法力低于此值停止空闲预铺，默认 60%。",
                get=function() return Cfg("shieldManaFloor",60) end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("shieldManaFloor",v) end,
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
                desc = "战斗中优先对当前首领施放，治疗队友时可经队友目标、焦点目标或首领框回蓝，不切换目标。",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("useShadowfiend") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useShadowfiend", v) end,
            },
            fiendManaPct = {
                type = "range", name = "暗影魔法力线",
                desc = "法力达到或低于此值时使用暗影魔（默认40%）",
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

        local cast = UnitCastingInfo("player")
        local channel = UnitChannelInfo("player")
        if channel or cast == names[S.Prayer] or cast == names[S.Binding] then
            -- 不打断苦修等引导。群疗落地前血条未同步，避免再排一发相同的读条。
            lastCalcTime, lastSeatID = -1, nil
            return NOOP_ID
        end
        local GCD = CS:GetSpellCD(61304) or 0
        if cast then GCD = Util.GCDCover(GCD) end
        local now = GetTime()
        if lastSeatID and ((directHeal[lastSeatID] and HK.IsMoving())
            or ((directHeal[lastSeatID] or lastSeatID >= 3600) and (GCD > Util.CastWindow() or cast))) then
            lastCalcTime, lastSeatID = -1, nil
        end
        if (now - lastCalcTime >= 0.15) and (GCD <= Util.CastWindow()) then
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
