-- ============================================================
-- 奶骑（神圣圣骑士）治疗循环
-- ==========================================
-- 核心机制：圣光道标折射——道标挂在坦克(或焦点)上，治疗其他人
-- 时道标目标同步吃治疗量，因此决策围绕"道标在谁身上"展开：
-- 道标   焦点道标到期前自动补 > 道标目标特判（血肉成灰刷自己折射）
-- 震击   神圣震击：移动中危急瞬发救急 > 站桩CD好有缺口即用（暴击出圣光灌注）
-- 续航   神圣恳求(法力<回蓝线且无人危急) > 神启(法力<省蓝线且要读大光)
-- 大光   非道标坦克缺口 > 全场缺口最大者（≥圣光缺口）
-- 小闪   非道标坦克/近战小缺口，法术档位按道标目标血量缺口回选
-- 折射   道标在掉血且无人急需时，打地鼠奶掉血最多者让道标吃折射
-- 预读   全场安全时强制预读坦克/近战/自己（可关）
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
    SacredShield   = 53601,   -- 圣洁护盾（自施，HARMFUL 过滤器查询）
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
        holyLightGap     = 4000,   -- 圣光术触发的血量缺口
        flashGap         = 2000,   -- 圣光闪现触发的血量缺口（不得≥大光缺口）
        holyLightPredict = 12000,  -- 圣光术预计治疗量（在途抵扣）
        flashPredict     = 5000,   -- 圣光闪现预计治疗量（在途抵扣）
        tankHealth       = 40000,  -- 坦克血量判定阈值
        enableFlash      = false,  -- 允许用小闪（默认全程大光）
        preCast          = true,   -- 全场安全时强制预读
        debuffPreCast    = true,   -- 危险Debuff目标未掉血也预读
        autoBeaconFocus  = true,   -- 道标到期前自动给焦点补
        beaconEarly      = 1,      -- 道标提前补的秒数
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
        enableSacredShield   = true,  -- 使用圣盾术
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
    if not db or type(db.specConfigs) ~= "table" then return default end
    local cfg = db.specConfigs["holy_paladin"]
    if type(cfg) ~= "table" or cfg[key] == nil then return default end
    return cfg[key] == true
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
local lastJudgeTime = 0
do
    local judgeFrame = CreateFrame("Frame")
    judgeFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    judgeFrame:SetScript("OnEvent", function(_, _, unit, spellName)
        if not LiuyueChrono:IsSpecListening("holy_paladin") then return end
        if unit == "player" and (spellName == (Util.SpellName(S.Judgement) or "智慧审判")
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
            "/startattack\n/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(spellId) or ""),
            GetSpellTexture(spellId),
        }
        seatOf[spellId] = seatOf[spellId] or {}
        seatOf[spellId][unit] = id
    end
end
local NOOP_ID = 2000 + #HOLY_ACTIONS + 1
HOLY_ACTIONS[#HOLY_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro\n/startattack", GetSpellTexture(6603),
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

-- 审判全局席（各按所学技能建席，未学不占席不推荐）：
-- 审判走 [@target,harm,nodead] 宏——奶骑当前目标常为友善，普通 spell 席位对敌技能
-- 会被客户端拒绝，加 harm 条件确保只在敌对目标上施放。
-- 圣洁护盾不再走全局自施席：2026-10-14 已并入 MACRO_SPELLS 每单位席，盾才能落到坦克/优先目标。
local JUDGE_WISDOM_SEAT_ID, JUDGE_LIGHT_SEAT_ID, JUDGE_JUSTICE_SEAT_ID = nil, nil, nil
local function AddGlobalSeat(spellId, macroText)
    if Util.SpellName(spellId) == nil then return nil end
    local id = 2000 + #HOLY_ACTIONS + 1
    HOLY_ACTIONS[#HOLY_ACTIONS + 1] = { id, "macro", macroText, GetSpellTexture(spellId) }
    return id
end
JUDGE_WISDOM_SEAT_ID  = AddGlobalSeat(S.Judgement,        "/cast [@target,harm,nodead] " .. (Util.SpellName(S.Judgement) or "智慧审判"))
JUDGE_LIGHT_SEAT_ID   = AddGlobalSeat(S.JudgementLight,   "/cast [@target,harm,nodead] " .. (Util.SpellName(S.JudgementLight) or "圣光审判"))
JUDGE_JUSTICE_SEAT_ID = AddGlobalSeat(S.JudgementJustice, "/cast [@target,harm,nodead] " .. (Util.SpellName(S.JudgementJustice) or "公正审判"))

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

-- 审判选择器决议：返回当前选择对应的审判席位（未学/无席位则 nil）；smart=智慧审判
local function ResolveJudgeSeat()
    local choice = Cfg("judgementChoice", "smart")
    if choice == "light" then return JUDGE_LIGHT_SEAT_ID
    elseif choice == "wisdom" then return JUDGE_WISDOM_SEAT_ID
    elseif choice == "justice" then return JUDGE_JUSTICE_SEAT_ID end
    return JUDGE_WISDOM_SEAT_ID
end

-- 审判就绪：内部时间窗为主闸（施放成功后 8/10 秒内不推），CD 查询为辅闸
-- （仅当查到真实长 CD 且未就绪才拦；查不到时由时间窗兜底，防恒 0 每 GCD 重推）
local function JudgeReady()
    local seat = ResolveJudgeSeat()
    if not seat then return false end
    local fallback = (Cfg("judgementChoice", "smart") == "justice") and 10 or 8
    if (GetTime() - lastJudgeTime) < fallback then return false end
    local cdId = (seat == JUDGE_JUSTICE_SEAT_ID) and S.JudgementJustice or S.JudgementCD
    local start, duration = GetSpellCooldown(cdId)
    if start and start > 0 and duration and duration > 1.5 then
        if (start + duration - GetTime()) > 1.5 then return false end
    end
    return true
end

-- 有存活敌对目标（审判填充前提；奶骑默认目标常为友善，须显式判定）
local function HasEnemyTarget()
    return UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDeadOrGhost("target")
end

-- 预扫描池取缺口
local function GapOf(pool, unit)
    if unit == "" then return 0 end
    for _, info in ipairs(pool) do
        if info.unit == unit then return info.gap end
    end
    return 0
end

-- 玩家法力百分比（神圣恳求/神启续航决策用）
local function ManaPct()
    local m = (UnitMana and UnitMana("player")) or (UnitPower and UnitPower("player")) or 0
    local mx = (UnitManaMax and UnitManaMax("player")) or (UnitPowerMax and UnitPowerMax("player")) or 0
    if mx <= 0 then return 100 end
    return m / mx * 100
end

-- 全单位池找自己挂出的道标（超距也算，道标折射不限距离判定的只有施法）
local function FindBeaconUnit()
    for _, unit in ipairs(UNITS) do
        if UnitExists(unit) and HK.HasAura(unit, S.Beacon, false, true) then
            return unit
        end
    end
    return ""
end

-- 道标该不该补到目标：无道标直接补；道标不在当前目标身上(战斗中换了落点)立即挪；否则看剩余时间是否进提前量
-- target 缺省 "focus"（保留旧行为）；优先治疗目标存在时传入 prio[1]，让道标优先落到优先目标
local function BeaconRefreshDue(beaconUnit, target)
    target = target or "focus"
    if not Cfg("autoBeaconFocus", true) then return false end
    if beaconUnit ~= "" then
        -- 战斗中换了道标落点：道标还挂在旧单位上（剩余时间很久），但已不在当前目标身上。
        -- 旧逻辑只看“道标还在不在”，导致新落点要等旧道标自然到期(~60秒)才补。
        -- 这里加判：道标不在当前目标身上就立即把道标挪过去（道标瞬发，挪一次仅 1 GCD）。
        if not UnitIsUnit(beaconUnit, target) then
            return HKHealable(target, S.Beacon)
        end
        local early = Cfg("beaconEarly", 1)
        if early <= 0 then return false end
        local rem = HK.AuraRemain(beaconUnit, S.Beacon, false, true)
        -- 时限读不出(-1)时不折腾，等真掉了再补
        if rem == -1 or rem > early then return false end
    end
    return HKHealable(target, S.Beacon)
end

local function Decide(unitList)
    local moving       = HK.IsMoving()
    local cfgHLGap     = Cfg("holyLightGap", 4000)
    local cfgFOLGap    = Cfg("flashGap", 2000)
    if cfgFOLGap >= cfgHLGap then cfgFOLGap = math.floor(cfgHLGap / 2) end
    local cfgFlash     = Cfg("enableFlash", false)
    local cfgPreCast   = Cfg("preCast", true)
    local cfgDebuffPre = Cfg("debuffPreCast", true)
    local cfgDebuffs   = Cfg("specialDebuffs", false)
    local cfgTankHP    = Cfg("tankHealth", 40000)
    local cfgShock     = Cfg("useHolyShock", true)
    local cfgMana      = Cfg("useManaRestore", true)
    local cfgPlea      = Cfg("pleaManaPct", 60)
    local cfgIll       = Cfg("illumManaPct", 40)
    local cfgSacred    = Cfg("autoSacredShield", true)

    local beaconUnit = FindBeaconUnit()

    -- 优先治疗目标解析（GUID→unit，按面板优先级排序；未设/不在团则空）
    local prio = HK.ResolvePriorityUnits(unitList)
    local prioSet = {}
    for _, u in ipairs(prio) do prioSet[u] = true end
    -- 道标优先落点：优先目标[1] 优先（可施法），否则焦点兜底
    local beaconTarget = "focus"
    if prio[1] and HKHealable(prio[1], S.Beacon) then
        beaconTarget = prio[1]
    end

    -- 优先级1：道标补位（优先目标[1] > 焦点）
    if BeaconRefreshDue(beaconUnit, beaconTarget) then
        if Gate(S.Beacon) then return Seat(S.Beacon, beaconTarget) end
    end

    -- 预扫描：最大血量单位（坦克候选）
    local maxHPUnit, maxHP = "", 0
    for _, unit in ipairs(unitList) do
        if UnitExists(unit) then
            local hp = UnitHealthMax(unit)
            if hp > maxHP then maxHP, maxHPUnit = hp, unit end
        end
    end

    -- 射程内单位池 + 特殊目标提取
    local pool = {}
    local incinerateUnit, tocDebuffUnit, selfUnit = "", "", ""
    for _, unit in ipairs(unitList) do
        if HKHealable(unit, S.FlashLight) then
            pool[#pool + 1] = { unit = unit, hpMax = UnitHealthMax(unit), gap = HK.HealthGap(unit, tracker) }
            if UnitIsUnit(unit, "player") then selfUnit = unit end
            if cfgDebuffs then
                if incinerateUnit == "" and HK.HasIncinerateFlesh(unit) then incinerateUnit = unit end
                if tocDebuffUnit == "" and HK.HasDangerDebuff(unit) then tocDebuffUnit = unit end
            end
        end
    end

    -- 角色归类 + 三档候选：大光缺口/小闪缺口/任意掉血（折射打地鼠）
    -- 顺带收集：震击候选（掉血最多者）与全场最低血线百分比（恳求安全窗用）
    local tanks = {}
    local meleeUnit, meleeGap = "", 0
    local hlBestUnit, hlBestGap = "", 0
    local folBestUnit, folBestGap = "", 0
    local anyCutUnit, anyCutGap = "", 0
    local shockBestUnit, shockBestGap = "", 0
    local emergPct = 100
    for _, info in ipairs(pool) do
        local unit, gap = info.unit, info.gap
        -- 优先治疗目标缺口加权 ×1.5：同等条件下优先目标排到候选首位（大光/小闪/震击/打地鼠）；
        -- emergPct 仍用原始 gap，不因加权误判危急（影响恳求安全窗）
        local wgap = prioSet[unit] and (gap * 1.5) or gap
        local role = HK.GuessRole(unit, maxHPUnit, UnitHealthMax(unit), cfgTankHP)
        if role == "TANK" and #tanks < 3 then
            tanks[#tanks + 1] = unit
        elseif role == "MELEE" and wgap > meleeGap then
            meleeUnit, meleeGap = unit, wgap
        end
        if wgap > shockBestGap then shockBestUnit, shockBestGap = unit, wgap end
        if info.hpMax > 0 then
            local pct = (info.hpMax - gap) / info.hpMax * 100
            if pct < emergPct then emergPct = pct end
        end
        if unit ~= beaconUnit then
            if not moving and wgap >= cfgHLGap and wgap > hlBestGap then
                hlBestUnit, hlBestGap = unit, wgap
            end
            local folThreshold = cfgPreCast and 1 or cfgFOLGap
            if not moving and wgap >= folThreshold and wgap > folBestGap then
                folBestUnit, folBestGap = unit, wgap
            end
            if wgap >= 1 and wgap > anyCutGap then
                anyCutUnit, anyCutGap = unit, wgap
            end
        end
    end

    local beaconDiff = (beaconUnit ~= "") and HK.HealthGap(beaconUnit, tracker) or 0

    -- 神圣震击：瞬发优先位（候选在归类循环里收集）。缺口达小闪档位即用，
    -- 暴击触发圣光灌注加速下一口大光；移动中是唯一的加血手段直接交，
    -- 站桩只接中等缺口（<大光线），重度掉血的 GCD 留给圣光术；
    -- 危急读条靠震击瞬发特性自然兜住（移动+大缺口也交）
    if cfgShock and HK.SpellReady(S.HolyShock) and shockBestUnit ~= ""
        and shockBestGap >= cfgFOLGap and (moving or shockBestGap < cfgHLGap) then
        if Gate(S.HolyShock) then return Seat(S.HolyShock, shockBestUnit) end
    end

    -- 折射档位选择：道标缺口够大光就丢大光，否则按开关选小闪
    local function RefractionSpell()
        if beaconDiff >= cfgHLGap then return S.HolyLight end
        return cfgFlash and S.FlashLight or S.HolyLight
    end

    -- 优先级2：血肉成灰特判（道标不在他身上时直接大光）
    if cfgDebuffs and incinerateUnit ~= "" and beaconUnit ~= incinerateUnit and not moving then
        if Gate(S.HolyLight) then return Seat(S.HolyLight, incinerateUnit) end
    end

    -- 优先级3：有道标时的照顾链
    if beaconUnit ~= "" then
        -- 非道标坦克的大光
        if not moving then
            for _, tank in ipairs(tanks) do
                if tank ~= beaconUnit and GapOf(pool, tank) >= cfgHLGap then
                    if Gate(S.HolyLight) then return Seat(S.HolyLight, tank) end
                end
            end
        end
        -- 全场缺口最大者的大光
        if hlBestUnit ~= "" then
            if Gate(S.HolyLight) then return Seat(S.HolyLight, hlBestUnit) end
        end
        -- 坦克/近战的小缺口（档位随道标血量回选）
        if not moving then
            for _, tank in ipairs(tanks) do
                if tank ~= beaconUnit and GapOf(pool, tank) >= cfgFOLGap then
                    return Seat(RefractionSpell(), tank)
                end
            end
            if meleeUnit ~= "" and meleeGap >= cfgFOLGap then
                return Seat(RefractionSpell(), meleeUnit)
            end
        end
        -- 折射打地鼠：道标在掉血，奶别人让道标吃折射
        if beaconDiff > 0 then
            if anyCutUnit ~= "" then
                return Seat(RefractionSpell(), anyCutUnit)
            end
            if cfgDebuffs and cfgDebuffPre and tocDebuffUnit ~= ""
                and tocDebuffUnit ~= beaconUnit and not moving then
                return Seat(RefractionSpell(), tocDebuffUnit)
            end
            if not moving then
                for _, tank in ipairs(tanks) do
                    if tank ~= beaconUnit and GapOf(pool, tank) >= 1 then
                        return Seat(RefractionSpell(), tank)
                    end
                end
                if meleeUnit ~= "" and meleeGap >= 1 then
                    return Seat(RefractionSpell(), meleeUnit)
                end
            end
            return Seat(RefractionSpell(), (selfUnit ~= "") and selfUnit or "player")
        end
    end

    -- 血肉成灰的正是道标目标：刷自己折射给他
    if cfgDebuffs and incinerateUnit ~= "" and beaconUnit == incinerateUnit and not moving then
        return Seat(S.HolyLight, (selfUnit ~= "") and selfUnit or "player")
    end

    -- 续航窗口：无人急需抢救且低蓝才触发。神启=正排队大光时开（下三口免费）；
    -- 恳求=全队最低血线≥50%的安全窗才开（期间治疗量减半，血线紧张绝不交）
    if cfgMana then
        local mp = ManaPct()
        local tankNeedHL = false
        for _, tank in ipairs(tanks) do
            if GapOf(pool, tank) >= cfgHLGap then tankNeedHL = true break end
        end
        if ILLUM_SEAT_ID and mp < cfgIll and (hlBestUnit ~= "" or tankNeedHL)
            and HK.SpellReady(S.DivineIllum)
            and not HK.HasAura("player", S.DivineIllum, false, false) then
            return ILLUM_SEAT_ID
        end
        if PLEA_SEAT_ID and mp < cfgPlea and emergPct >= 50
            and HK.SpellReady(S.DivinePlea)
            and not HK.HasAura("player", S.DivinePlea, false, false) then
            return PLEA_SEAT_ID
        end
    end

    -- 优先级4：无人急需大光时的常规选择
    if folBestUnit ~= "" then
        local spell = (folBestGap >= cfgHLGap) and S.HolyLight
            or (cfgFlash and S.FlashLight or S.HolyLight)
        return Seat(spell, folBestUnit)
    end

    -- 危险Debuff目标预读（可配未掉血也刷）
    if cfgDebuffs and tocDebuffUnit ~= "" and tocDebuffUnit ~= beaconUnit and not moving then
        local gap = cfgDebuffPre and 10000 or GapOf(pool, tocDebuffUnit)
        local threshold = cfgDebuffPre and 1 or cfgFOLGap
        if gap >= threshold then
            return Seat(cfgFlash and S.FlashLight or S.HolyLight, tocDebuffUnit)
        end
    end

    -- ============ 填充位：圣洁护盾维护 / 审判（不挤占上方任何治疗优先级）============
    -- 放在常规治疗（优先级1-4）之后、空闲预读之前：真实缺口永远优先，
    -- 仅在否则要空转/预读的 GCD 上补维护技能。
    -- 圣洁护盾（10-21 用户反馈盾总落自己·根因修复）：盾优先给坦克/副坦，不再套自己。
    -- 目标优先级：① 优先治疗目标 prio[1]（用户面板指定·最准）> ② 自动识别的非自己坦克
    --   > ③ 坦克兜底：全场血量最高的前2个“非自己”单位（主坦+副坦）> ④ 自己（单刷/全DPS）。
    -- ③ 是关键：GuessRole 是纯血量启发式，血DK被当近战、战士血量不够阈值、毕业奶骑自己血量
    --   盖过坦克(maxHealthUnit)时，真坦克进不了 tanks → 旧逻辑直接落回自己(Healable("player")永真)。
    --   “坦克几乎总是全场最高血的非自己单位”，class-agnostic、不依赖血量绝对阈值，稳给到坦克。
    -- 选“第一个盾掉了的候选”：主坦盾在身时自动轮到副坦，双坦都能覆盖。
    -- 盾 buff 检测沿用时光服 HARMFUL 口径（同 Protection.lua）；掉了就补、瞬发可移动、脱战也补。
    -- cfgSacred=false（“自动圣洁护盾”开关关）时整块跳过，由用户自己手动上。
    if cfgSacred and HK.SpellReady(S.SacredShield) then
        local function NeedShield(u)
            return u ~= "" and HKHealable(u, S.SacredShield)
                and Util.Remain(CS:GetBuff(u, S.SacredShield, "HARMFUL"), 60) <= 0
        end
        -- ① 优先治疗目标（用户面板指定，最准）
        if prio[1] and NeedShield(prio[1]) then return Seat(S.SacredShield, prio[1]) end
        -- ② 自动识别的非自己坦克（跳过自己，防高血奶骑被误判 TANK 后落回自己）
        for _, tk in ipairs(tanks) do
            if not UnitIsUnit(tk, "player") and NeedShield(tk) then return Seat(S.SacredShield, tk) end
        end
        -- ③ 坦克兜底：非自己里血量最高的前2个（主坦+副坦），选第一个盾掉了的
        local t1, t1hp, t2, t2hp = "", 0, "", 0
        for _, info in ipairs(pool) do
            if not UnitIsUnit(info.unit, "player") then
                if info.hpMax > t1hp then t2, t2hp, t1, t1hp = t1, t1hp, info.unit, info.hpMax
                elseif info.hpMax > t2hp then t2, t2hp = info.unit, info.hpMax end
            end
        end
        if NeedShield(t1) then return Seat(S.SacredShield, t1) end
        if NeedShield(t2) then return Seat(S.SacredShield, t2) end
        -- ④ 自己兜底（单刷/全DPS且都不可治疗时，给自己是正解）
        local selfU = (selfUnit ~= "") and selfUnit or "player"
        if NeedShield(selfU) then return Seat(S.SacredShield, selfU) end
    end
    -- 审判：战斗中有存活敌目标且 CD 就绪时作低优先级 GCD 填充（智慧审判回蓝团队受益）；
    -- 限战斗内——脱战打审判会误引怪，奶骑无输出职责不冒这个险
    if Util.InCombat() and HasEnemyTarget() and JudgeReady() then
        return ResolveJudgeSeat()
    end

    -- 优先级5：全场安全的空闲预读（坦克 > 近战 > 自己，跳过道标目标）
    if cfgPreCast and not moving then
        for _, tank in ipairs(tanks) do
            if tank ~= beaconUnit then
                return Seat(cfgFlash and S.FlashLight or S.HolyLight, tank)
            end
        end
        if meleeUnit ~= "" and meleeUnit ~= beaconUnit then
            return Seat(cfgFlash and S.FlashLight or S.HolyLight, meleeUnit)
        end
        if beaconUnit ~= "player" then
            return Seat(cfgFlash and S.FlashLight or S.HolyLight, "player")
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
    T("enableHolyLight", "使用圣光术", nil, 41)
    T("enableFlashLight", "使用圣光闪现", nil, 42)
    T("enableHolyShock", "使用神圣震击", nil, 43)
    T("enableSacredShield", "使用圣盾术", nil, 44)
    T("enableBeacon", "自动维护道标", nil, 45)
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
        healer = true,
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
            enableFlash = {
                type = "toggle", name = "允许圣光闪现",
                desc = "默认全程大圣光；开启后小缺口档位可用闪现（道标折射档位仍优先大光）",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableFlash") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFlash", v) end,
            },
            autoBeaconFocus = {
                type = "toggle", name = "自动焦点道标",
                desc = "无道标或道标即将结束时自动给焦点补圣光道标",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoBeaconFocus") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBeaconFocus", v) end,
            },
            beaconEarly = {
                type = "range", name = "道标提前秒数",
                desc = "道标结束前多少秒开始补（0=掉完才补，默认1）",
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
            useHolyShock = {
                type = "toggle", name = "使用神圣震击",
                desc = "瞬发救急+圣光灌注：移动中有人掉血直接交；站桩时CD好且有人缺口≥小闪线（<大光线）就用",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("useHolyShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useHolyShock", v) end,
            },
            useManaRestore = {
                type = "toggle", name = "自动续航（恳求/神启）",
                desc = "低蓝自动开续航：神启=要读大光时开（下三口免费）；恳求=全队最低血线≥50%的安全窗才开（期间治疗量减半）",
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("useManaRestore") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useManaRestore", v) end,
            },
            autoSacredShield = {
                type = "toggle", name = "自动圣洁护盾",
                desc = "开启后循环自动给坦克（无坦克时给自己）维护圣洁护盾，掉了就补；关闭后循环不再推荐圣洁护盾，由你自己手动上盾",
                order = 12.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoSacredShield") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSacredShield", v) end,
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
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；道标优先给优先目标[1]，大光/小闪/震击缺口对优先目标加权，仅治疗专精显示",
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
                name = "|cFF888888说明：道标折射玩法——道标挂坦克，治疗其他人时坦克同步吃治疗。焦点设好主坦后自动维护道标。脱战同样参与治疗，掉血就奶。神圣震击瞬发救急+灌注加速；低蓝自动恳求/神启续航。战斗空闲时自动补圣洁护盾、有敌对目标补审判（智慧审判回蓝）。|r",
                order = 16, fontSize = "medium",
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
            unitList = HK.FilterUnits(unitList)
            lastSeatID = Decide(unitList)
        end
        return lastSeatID or NOOP_ID
    end,
})
