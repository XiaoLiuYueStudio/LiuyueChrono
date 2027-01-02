-- ============================================================
-- 奶德（恢复德鲁伊）治疗循环
-- ==========================================
-- 决策骨架（常规半秒缓存，急救和回蓝使用短缓存）：
-- 急救   全队比较有效血量后，自然迅捷+触 > 迅捷治愈 > 树皮
-- 危急   血量百分比<急救线 → 直读强刷（不受缺口阈值限制）
-- 续航   战斗中按目标和蓝量激活，再维护树形态及常规治疗
-- 群抬   野性成长：坦克 > 近战 > 缺口最大者（缺口≥阈值才放）
-- 坦克   愈合 > 滋养/触
-- 团刷   血肉成灰特判 > 缺口最大者滋养 > 回春分层铺设（坦克>缺口最大者>近战>远程>自己垫底）
-- 节能   清晰预兆优先在允许使用生命绽放的目标上消耗。
-- 走位   移动中只放瞬发（迅捷/野性/回春/树皮），读条留给站桩
-- 脱战   同样参与治疗决策（掉血就奶，全队满血才回空转席）
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local HK = LiuyueChrono.HealKit

-- ==========================================
-- 技能 / Buff ID 表
-- ==========================================
local S = {
    Rejuv     = 48441,    -- 回春术
    WildGrow  = 53251,    -- 野性成长
    Swiftmend = 18562,    -- 迅捷治愈
    Nourish   = 50464,    -- 滋养
    Regrowth  = 48443,    -- 愈合
    HealTouch = 48378,    -- 治疗之触
    NS        = 17116,    -- 自然迅捷
    Innervate = 29166,    -- 激活
    Lifebloom = 48451,    -- 生命绽放
    Barkskin  = 22812,    -- 树皮术（标准 ID；备选 ID 1283513，下方运行时探测）
    Thorns    = 53307,    -- 荆棘术（最高等级，用名称匹配其他等级）
    TreeForm  = 33891,    -- 生命之树（形态激活）
}
local B = {
    Clearcasting = 16870, -- 清晰预兆
}

-- 树皮术 ID 探测：若树皮被改到 1283513，加载时认哪个用哪个
if IsSpellKnown and not IsSpellKnown(S.Barkskin) and IsSpellKnown(1283513) then
    S.Barkskin = 1283513
end

-- 技能书在加载后及换天赋时都可能变化，决策时再检查。
local function KnowsTreeForm()
    return (IsPlayerSpell and IsPlayerSpell(S.TreeForm))
        or (IsSpellKnown and IsSpellKnown(S.TreeForm))
        or (not IsPlayerSpell and not IsSpellKnown and Util.SpellName(S.TreeForm) ~= nil)
end

local function InTreeForm()
    local idx = GetShapeshiftForm and GetShapeshiftForm() or 0
    if idx > 0 and GetShapeshiftFormInfo then
        local first, second, _, spellID = GetShapeshiftFormInfo(idx)
        local name = Util.SpellName(S.TreeForm)
        if spellID == S.TreeForm or (name and first == name) then return true end
        local icon = GetSpellTexture(S.TreeForm)
        if icon and (first == icon or second == icon) then return true end
    end
    return HK.HasAura("player", S.TreeForm, false, false)
end

-- ==========================================
-- 配置
-- ==========================================
local function GetDefaultConfig()
    return {
        swiftmendGap        = 8000,   -- 迅捷治愈触发的血量缺口
        emergencyPercent    = 35,     -- 危急急救血量百分比（低于此值无视缺口阈值强刷直读）
        nourishGap          = 6000,   -- 滋养/治疗之触触发的血量缺口
        regrowthGap         = 4500,   -- 愈合触发的血量缺口
        wildGrowthGap       = 2000,   -- 野性成长触发的血量缺口（0=有缺口就放）
        nourishPredict      = 6000,   -- 滋养/触预计治疗量（在途抵扣）
        regrowthPredict     = 4500,   -- 愈合首口预计治疗量（在途抵扣）
        autoBarkskin        = true,   -- 自动树皮保命
        barkskinPercent     = 50,     -- 树皮触发血量百分比
        tankHealth          = 40000,  -- 坦克血量判定阈值
        clearcastLifebloom  = true,   -- 清晰预兆时回春换生命绽放
        useHealingTouch     = false,  -- 滋养位改用治疗之触（秒触天赋）
        alwaysLifebloom     = false,  -- 回春位全程用生命绽放
        onlySelfHot         = false,  -- HOT 存在性只认自己施放的
        respectPWShield     = false,  -- 目标带真言术盾时跳过回春
        specialDebuffs      = false,  -- TOC/ICC 危险Debuff特判
        support40BG         = false,  -- 40人战场单位池（席位超界风险，启用需/reload）

        -- ===== 以下吸纳自圣光之花 1.03 的奶德面板（2026-11-02）=====
        -- 技能独立开关（FOHL: HF_*_ENABLE）
        enableRejuv         = true,   -- 使用回春术
        enableRegrowth      = true,   -- 使用愈合
        enableSwiftmend     = true,   -- 使用迅捷治愈
        enableNourish       = true,   -- 使用滋养（或治疗之触）
        enableWildGrowth    = true,   -- 使用野性成长
        enableLifebloom     = true,   -- 使用生命绽放（FOHL: HF_SMZF）
        lifebloomTankOnly   = false,  -- 生命绽放只给当前坦克

        -- 保命/功能（FOHL: HF_SPS / HF_JH / HF_FS / HF_ZDJR / HF_JJS / HF_XF）
        autoInnervate       = false,  -- 激活提示（低蓝触发）
        innervateManaPct    = 30,     -- 旧存档仍按原值
        innervateTarget     = 1,      -- 仅自己 / 自己优先 / 仅选中的队友
        innervateAllyPct    = 50,
        nsMode              = 1,      -- 全员 / 坦克与自己 / 禁用
        nsPercent           = 40,
        autoRebirth         = false,  -- 战斗中自动复生死亡队友
        autoRebirthOOC      = false,  -- 脱战后自动救人（起死回生）
        thornsOnTank        = false,  -- 空闲时给坦克补荆棘术
        cycloneControlled   = false,  -- 对被控队友施放旋风

        -- 治疗目标筛选（FOHL: DRD_ZLMS_ROLE_* / DRD_ZLMS_TEAM*）
        healRoleTank        = true,   -- 治疗坦克职责
        healRoleMelee       = true,   -- 治疗近战 DPS
        healRoleRanged      = true,   -- 治疗远程 DPS
        healRoleHealer      = true,   -- 治疗治疗职责
        healTeam1           = true,
        healTeam2           = true,
        healTeam3           = true,
        healTeam4           = true,
        healTeam5           = true,
        healTeam6           = true,
        healTeam7           = true,
        healTeam8           = true,
    }
end

-- 加载期读取（影响席位表构建，改动需 /reload 生效）
local function LoadFlag(key)
    local db = LiuyueChronoCommunityDB
    if not db then return false end
    local cfg = db.specs and db.specs.resto_druid
    if type(cfg) == "table" and cfg[key] ~= nil then return cfg[key] == true end
    local legacy = db.specConfigs and db.specConfigs.resto_druid
    return type(legacy) == "table" and legacy[key] == true
end
local useHT       = LoadFlag("useHealingTouch")
local support40   = LoadFlag("support40BG")

-- 在途追踪：滋养(或触)与愈合读条中，目标缺口扣预计量
local tracker = HK.NewCastTracker({
    { id = S.HealTouch, predict = 6000, unlockOnSuccess = true },
    { id = S.Nourish, predict = 6000, unlockOnSuccess = true },
    { id = S.Regrowth, predict = 4500, unlockOnSuccess = true },
})

-- ==========================================
-- 席位表：每个单位 × 每个技能预展开成独立宏
-- 席位 ID 连续编号，额外功能席位追加在治疗席位之后
-- ==========================================
local UNITS = HK.BuildUnits(false, support40)

local function CastMacroText(unit, spellId)
    local fallback = spellId == S.Innervate and "激活" or spellId == S.HealTouch and "治疗之触" or ""
    return "/cast [@" .. unit .. ",help,nodead] " .. (Util.SpellName(spellId) or fallback)
end

-- 每人七个动作编号固定，回春和绽放各保留一位，切换偏好无需重建宏。
local MACRO_SPELLS = {
    S.Rejuv,
    S.WildGrow,
    S.Swiftmend,
    useHT and S.HealTouch or S.Nourish,
    S.Regrowth,
    S.Barkskin,
    S.Lifebloom,
}
local MACRO_COUNT = #MACRO_SPELLS

local RESTO_ACTIONS = {}
local seatOf = {}   -- spellId -> unit -> 席位ID
for i, unit in ipairs(UNITS) do
    for k, spellId in ipairs(MACRO_SPELLS) do
        local id = (i - 1) * MACRO_COUNT + k
        RESTO_ACTIONS[#RESTO_ACTIONS + 1] = {
            id, "macro", CastMacroText(unit, spellId), GetSpellTexture(spellId),
        }
        seatOf[spellId] = seatOf[spellId] or {}
        seatOf[spellId][unit] = id
    end
end
local NOOP_ID = #RESTO_ACTIONS + 1
RESTO_ACTIONS[#RESTO_ACTIONS + 1] = {
    NOOP_ID, "macro", "/stopmacro", GetSpellTexture(S.Lifebloom),
}

-- 始终注册形态席位，换天赋后无需重新加载插件。! 防止重复按键取消形态。
local TREE_SEAT_ID = #RESTO_ACTIONS + 1
RESTO_ACTIONS[#RESTO_ACTIONS + 1] = {
    TREE_SEAT_ID, "macro", "/cast !" .. (Util.SpellName(S.TreeForm) or "生命之树"),
    GetSpellTexture(S.TreeForm),
}

-- 追加荆棘术席位，保留现有治疗动作编号。
local thornsName = Util.SpellName(S.Thorns)
if thornsName then
    seatOf[S.Thorns] = {}
    for _, unit in ipairs(UNITS) do
        local id = #RESTO_ACTIONS + 1
        RESTO_ACTIONS[id] = { id, "macro", CastMacroText(unit, S.Thorns), GetSpellTexture(S.Thorns) }
        seatOf[S.Thorns][unit] = id
    end
end

local function Seat(spellId, unit)
    local m = seatOf[spellId]
    return m and m[unit] or NOOP_ID
end

-- 社区版只登记技能和建议目标，不拼接施法命令。
local function Hint(id, unit, label)
    local n = #RESTO_ACTIONS + 1
    RESTO_ACTIONS[n] = { n, "spell", Util.SpellName(id), GetSpellTexture(id), hint=label, unit=unit }
    return n
end
local nsSeats = {}
seatOf[S.HealTouch] = seatOf[S.HealTouch] or {}
for _,unit in ipairs(UNITS) do
    if useHT then
        local entry = RESTO_ACTIONS[seatOf[S.HealTouch][unit]]
        entry.hint, entry.unit = "治疗之触", unit
    else
        seatOf[S.HealTouch][unit] = Hint(S.HealTouch, unit, "治疗之触")
    end
    nsSeats[unit] = Hint(S.NS, unit, "自然迅捷＋治疗之触")
end
local manaSelf = Hint(S.Innervate, "player", "激活")
local manaTarget = Hint(S.Innervate, "target", "激活")

-- ==========================================
-- 决策引擎
-- ==========================================
local lastCalcTime, lastSeatID = 0, nil
local quickCheck, urgentTarget, urgentHealth, urgentIncoming, swiftTouch
local rescueLine, healthChanged = 0, false

-- 半秒缓存期间有人跌入急救线时，提前检查。事件里只看变化的单位，不遍历团队。
local function OnHealth(unit)
    if healthChanged or not lastSeatID or not unit or GetTime() - lastCalcTime >= 0.5 then return end
    if unit ~= "player" and not unit:match("^party%d+$") and not unit:match("^raid%d+$") then return end
    local hp = UnitHealth(unit)
    if hp and hp > 0 and hp * 100 <= rescueLine * UnitHealthMax(unit) then healthChanged = true end
end
if LiuyueChrono.RegisterEvent and select(2, UnitClass("player")) == "DRUID" then
    LiuyueChrono:RegisterEvent("UNIT_HEALTH", OnHealth)
end

local function Cfg(key, default)
    local v = LiuyueChrono:GetSpecConfig(key)
    if v == nil then return default end
    return v
end

-- HOT 存在性检查（默认任意来源，勾选 onlySelfHot 后只认自己）
local function HotOn(unit, spellId)
    local onlySelf = Cfg("onlySelfHot", false)
    return HK.HasAura(unit, spellId, false, onlySelf)
end

local function HasPWShield(unit)
    if not Cfg("respectPWShield", false) then return false end
    return HK.HasAura(unit, 48066, false, false)
end

-- 在一组候选（每项含 unit/gap）里挑缺口最大且缺 HoT 的单位，返回其 unit（无则 ""）
local function PickHot(tier, NeedHot)
    local bestUnit, bestGap = "", -1
    -- 实验（默认关，设置→战斗设置 可开）：缺口加权选 HoT 目标。
    -- 保留绝对缺口量纲（info.gap），只叠加坦克/低血/被攻击系数；
    -- 关闭时与原逻辑完全一致（直接比 gap）。
    local V2 = LiuyueChrono.V2
    local weighted = V2 and V2.Get and V2:Get("aux", "weightedHeal")
    local bestScore = -1
    for _, info in ipairs(tier) do
        if NeedHot(info.unit) then
            if weighted then
                local sc = V2.Aux:HealGapScore(info.unit, info.gap)
                if sc > bestScore then
                    bestUnit, bestScore, bestGap = info.unit, sc, info.gap
                end
            elseif info.gap > bestGap then
                bestUnit, bestGap = info.unit, info.gap
            end
        end
    end
    return bestUnit
end

-- 滋养位实际技能
local function DirectSpell()
    return useHT and S.HealTouch or S.Nourish
end

-- 从预扫描池里取某单位缺口（坦克/近战可能不在池内时返回 0）
local function GapOf(pool, unit)
    if unit == "" then return 0 end
    for _, info in ipairs(pool) do
        if info.unit == unit then return info.gap end
    end
    return 0
end

-- 单趟扫描决策：小队/团/单刷共用（单位池不同而已）
local function Learned(id)
    local skills = LiuyueChrono.RotationSkills
    if not skills or not skills.Learned then return true end
    local name = Util.SpellName(id)
    return name and skills.Learned(name, id) and true or false
end

local function Available(id)
    if not Learned(id) or not HK.SpellReady(id) then return false end
    if not IsUsableSpell then return true end
    local usable, noMana = IsUsableSpell(Util.SpellName(id) or id)
    return usable and not noMana
end

-- HealthGap 已抵扣本人的读条。客户端的在途量也含自己，两种估计取较小缺口。
local function RescueGap(info)
    local gap = info.gap
    if gap > 0 and UnitGetIncomingHeals then
        local healing = UnitGetIncomingHeals(info.unit) or 0
        if healing > 0 then
            gap = math.min(gap, math.max(0, info.hpMax - UnitHealth(info.unit) - healing))
        end
    end
    return gap
end

local function NeedsMana(unit, percent)
    local maximum = UnitPowerMax(unit, 0) or 0
    local current = UnitPower(unit, 0)
    return maximum > 0 and current and current * 100 <= percent * maximum
        and not HK.HasAura(unit, S.Innervate, false, false)
end

local function ManaAction()
    if not Cfg("autoInnervate", false) or not UnitAffectingCombat("player")
        or UnitIsDeadOrGhost("player") or not Available(S.Innervate) then return end
    local mode = Cfg("innervateTarget", 1)
    if (mode == 1 or mode == 2) and NeedsMana("player", Cfg("innervateManaPct", 30)) then
        return manaSelf
    end
    if (mode == 2 or mode == 3) and UnitExists("target") and UnitIsPlayer("target")
        and not UnitIsUnit("target", "player")
        and ((UnitInParty and UnitInParty("target")) or (UnitInRaid and UnitInRaid("target")))
        and HK.Healable("target", S.Innervate)
        and (not UnitPowerType or UnitPowerType("target") == 0)
        and NeedsMana("target", Cfg("innervateAllyPct", 50)) then
        return manaTarget
    end
end

local function Decide(unitList)
    local cfgTankHP     = Cfg("tankHealth", 40000)
    local cfgSwiftGap   = Cfg("swiftmendGap", 8000)
    local cfgEmergPct   = Cfg("emergencyPercent", 35)
    local cfgNourGap    = Cfg("nourishGap", 6000)
    local cfgRegrowGap  = Cfg("regrowthGap", 4500)
    local cfgWGGap      = Cfg("wildGrowthGap", 2000)
    local cfgBarkOn     = Cfg("autoBarkskin", true)
    local cfgBarkPct    = Cfg("barkskinPercent", 50)
    local cfgDebuffs    = Cfg("specialDebuffs", false)
    local moving        = HK.IsMoving()
    -- 技能开关（吸纳圣光之花奶德面板）
    local enRejuv     = Cfg("enableRejuv", true) and Learned(S.Rejuv)
    local enRegrow    = Cfg("enableRegrowth", true)
    local enSwift     = Cfg("enableSwiftmend", true)
    local enNourish   = Cfg("enableNourish", true)
    local enWG        = Cfg("enableWildGrowth", true)
    local enLB        = Cfg("enableLifebloom", true) and Learned(S.Lifebloom)
    local enHotAny    = enRejuv or enLB

    local nsMode = Cfg("nsMode", 1)
    local nsLimit = Cfg("nsPercent", 40)
    rescueLine = math.max(cfgEmergPct, nsMode ~= 3 and nsLimit or 0)

    local clearcastEnabled = enLB and Cfg("clearcastLifebloom", true)
    local lifebloomTankOnly = enLB and Cfg("lifebloomTankOnly", false)
    local alwaysLB = enLB and Cfg("alwaysLifebloom", false)
    local clearcasting, tankUnits, eligible = nil, {}, {}
    local needsHot = {}

    local function HasClearcasting()
        if clearcasting == nil then
            clearcasting = clearcastEnabled and HK.HasAura("player", B.Clearcasting, false, false)
        end
        return clearcasting
    end

    -- 技能禁用、治疗名单及仅坦克限制优先于节能和替换偏好。
    local function HotSpell(unit)
        if not eligible[unit] then return nil end
        if enLB and (not lifebloomTankOnly or tankUnits[unit])
            and (lifebloomTankOnly or alwaysLB or not enRejuv or HasClearcasting()) then
            return S.Lifebloom
        end
        return enRejuv and S.Rejuv or nil
    end

    local function NeedHot(unit)
        if not enHotAny then return false end
        if needsHot[unit] == nil then
            local spell = HotSpell(unit)
            needsHot[unit] = spell ~= nil and not HotOn(unit, spell) and not HasPWShield(unit)
        end
        return needsHot[unit]
    end

    local swiftReady   = HK.SpellReady(S.Swiftmend)
    local wgReady      = HK.SpellReady(S.WildGrow)
    local barkReady    = HK.SpellReady(S.Barkskin)

    -- 【11-20 修复】角色/队伍筛选必须在"使用之前"声明：原来写在 L405，而 L384/L391 先用 → 每次调用报错，按键无反应
    -- ===== 治疗目标筛选（FOHL: DRD_ZLMS_ROLE_*/TEAM*）=====
    -- 职责多选 + 小队多选；默认全开=保持原有行为。
    local roleOn = {
        TANK   = Cfg("healRoleTank", true),
        MELEE  = Cfg("healRoleMelee", true),
        RANGED = Cfg("healRoleRanged", true),
        HEALER = Cfg("healRoleHealer", true),
    }
    local teamOn = {}
    for t = 1, 8 do teamOn[t] = Cfg("healTeam" .. t, true) end
    local function teamAllowed(unit)
        local n = tonumber(unit:match("^raid(%d+)$"))
        -- 同一名团员也可能通过 player / partyN 出现，不能从别名绕过小队筛选。
        if not n and UnitInRaid then n = UnitInRaid(unit) end
        if type(n) ~= "number" or not GetRaidRosterInfo then return true end
        local sub = select(3, GetRaidRosterInfo(n))
        if not sub then return true end
        return teamOn[sub] ~= false
    end
    local function roleAllowed(unit, role)
        if roleOn[role] == nil then return true end   -- UNKNOWN 之类不拦
        return roleOn[role] ~= false
    end
    -- 预扫描：最大血量单位（坦克候选）+ 各候选位
    local maxHPUnit, maxHP = "", 0
    local pool = {}
    for _, unit in ipairs(unitList) do
        if HK.Healable(unit, S.Rejuv) and teamAllowed(unit) then
            local hpMax = UnitHealthMax(unit)
            if hpMax > maxHP then maxHP, maxHPUnit = hpMax, unit end
            pool[#pool + 1] = { unit = unit, hpMax = hpMax, gap = HK.HealthGap(unit, tracker) }
        end
    end
    -- 团队标记和分配职责优先，未分配时才按血量推断。
    local kept = {}
    for _, info in ipairs(pool) do
        local unit = info.unit
        local assigned = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
        local tank = (GetPartyAssignment and GetPartyAssignment("MAINTANK", unit)) or assigned == "TANK"
        local unknown = not assigned or assigned == "NONE"
        local role = tank and "TANK" or (assigned == "HEALER" and "HEALER")
            or HK.GuessRole(unit, unknown and maxHPUnit or "", unknown and info.hpMax or 0, cfgTankHP)
        if role == "RANGE" then role = "RANGED" end
        if roleAllowed(unit, role) then
            info.role = role
            eligible[unit] = true
            tankUnits[unit] = tank or (unknown and role == "TANK" and info.hpMax >= cfgTankHP)
            kept[#kept + 1] = info
        end
    end
    pool = kept

    -- 优先治疗目标解析（GUID→unit，按面板优先级排序；未设/不在团则空）
    local prio = HK.ResolvePriorityUnits(unitList)
    local prioSet = {}
    for _, u in ipairs(prio) do prioSet[u] = true end


    local tanks, meleeUnit = {}, ""
    local wgBestUnit, wgBestGap = "", 0
    local emergUnit, emergPct = "", 100
    local nsUnit, nsPct, swiftUnit, swiftPct, barkUnit, barkPct = nil, 101, nil, 101, nil, 101
    -- HoT 铺设角色分桶：坦克 > 缺口最大者 > 近战 > 远程 > 自己（自己永远垫底）
    local hotTanks, hotMelee, hotRange, hotSelf = {}, {}, {}, ""
    local hotBestUnit, hotBestGap = "", 0   -- 缺口最大者（除自己），有人真掉血就越过角色顺序救急铺

    for _, info in ipairs(pool) do
        local unit, gap = info.unit, info.gap
        -- 优先治疗目标缺口加权 ×1.5：团刷候选（野性成长/缺口最大者铺 HoT）同等条件下优先目标排首；
        -- 危急百分比/急救阈值仍用原始 gap，不因加权误判
        local wgap = prioSet[unit] and (gap * 1.5) or gap
        -- 角色归类。团队里 T 往往不止一个（主坦/副坦/熊德），旧版的
        -- RunRaid 找三个逐个铺；我们原先只认第一个，剩下两个 T 只能靠
        -- 「缺口最大者」兜底，表现为野性成长/愈合/滋养/HoT 永远只往
        -- 一个人身上丢
        local role = info.role
        if role == "TANK" and #tanks < 3 then tanks[#tanks + 1] = unit
        elseif role == "MELEE" and meleeUnit == "" then meleeUnit = unit end

        -- HoT 分桶：自己单拎（永远垫底），其余按角色入坦克/近战/远程桶。
        -- 用 UnitIsUnit 认自己，兼容团队里自己也占一个 raidN token 的情况
        local isSelf = UnitIsUnit(unit, "player")
        if isSelf then
            hotSelf = unit
        elseif role == "TANK" then
            hotTanks[#hotTanks + 1] = info
        elseif role == "MELEE" then
            hotMelee[#hotMelee + 1] = info
        else
            hotRange[#hotRange + 1] = info
        end
        -- 缺口最大者（除自己）：有人真在掉血且缺 HoT，越过近战/远程角色顺序先救急铺
        if not isSelf and wgap > hotBestGap and NeedHot(unit) then
            hotBestUnit, hotBestGap = unit, wgap
        end

        -- 全队扫描完成前不提前返回。急救按在途治疗后的血量百分比，优先名单不放大缺口。
        if info.hpMax > 0 and gap > 0 then
            local missing = RescueGap(info)
            local pct = (info.hpMax - missing) * 100 / info.hpMax
            if pct < emergPct then emergPct, emergUnit = pct, unit end
            if pct < nsPct and pct <= nsLimit and missing > 0
                and (nsMode == 1 or (nsMode == 2 and (tankUnits[unit] or isSelf)))
                and HK.Healable(unit, S.HealTouch) then
                nsUnit, nsPct = unit, pct
            end
            if enSwift and swiftReady and pct < swiftPct and missing >= cfgSwiftGap and missing > 0
                and (HotOn(unit, S.Rejuv) or HotOn(unit, S.Regrowth)) then
                swiftUnit, swiftPct = unit, pct
            end
            if cfgBarkOn and barkReady and pct < barkPct and pct <= cfgBarkPct and missing > 0 then
                barkUnit, barkPct = unit, pct
            end
        end

        -- 群抬候选收集
        if wgap >= cfgWGGap and wgap > wgBestGap then wgBestUnit, wgBestGap = unit, wgap end
    end

    -- 已有自然迅捷时直接施放治疗之触，仍由玩家自行选择目标和施法。
    if nsUnit and Available(S.HealTouch) then
        if HK.HasAura("player", S.NS, false, false) then return Seat(S.HealTouch, nsUnit), S.HealTouch, nsUnit, true end
        if Available(S.NS) then return nsSeats[nsUnit], S.NS, nsUnit end
    end
    local critical = emergUnit ~= "" and emergPct < cfgEmergPct
    if swiftUnit and (not critical or swiftPct <= emergPct) and Available(S.Swiftmend) then
        return Seat(S.Swiftmend, swiftUnit), S.Swiftmend, swiftUnit
    end
    if barkUnit and (not critical or barkPct <= emergPct) and Available(S.Barkskin) then
        return Seat(S.Barkskin, barkUnit), S.Barkskin, barkUnit
    end
    if critical and enNourish and not moving and Available(DirectSpell()) then
        return Seat(DirectSpell(), emergUnit), DirectSpell(), emergUnit
    end
    local mana = ManaAction()
    if mana then return mana, S.Innervate end
    if KnowsTreeForm() and not InTreeForm() and HK.SpellReady(S.TreeForm) then
        return TREE_SEAT_ID
    end

    -- 血肉成灰特判：无脑刷（开启危险Debuff支持时）
    if enNourish and cfgDebuffs and not moving then
        for _, info in ipairs(pool) do
            if HK.HasIncinerateFlesh(info.unit) then
                return Seat(DirectSpell(), info.unit)
            end
        end
    end

    -- 野性成长：优先目标 > T1 > T2 > T3 > 近战 > 缺口最大者（含自己）
    if enWG and wgReady then
        for _, pu in ipairs(prio) do
            if GapOf(pool, pu) >= cfgWGGap then return Seat(S.WildGrow, pu) end
        end
        for _, t in ipairs(tanks) do
            if GapOf(pool, t) >= cfgWGGap then return Seat(S.WildGrow, t) end
        end
        local meleeGap = GapOf(pool, meleeUnit)
        if meleeUnit ~= "" and meleeGap >= cfgWGGap then return Seat(S.WildGrow, meleeUnit) end
        if wgBestUnit ~= "" then return Seat(S.WildGrow, wgBestUnit) end
    end

    -- 坦克愈合（站桩）：优先目标 > 三个 T 逐个查，缺谁补谁
    if enRegrow and not moving then
        for _, pu in ipairs(prio) do
            if GapOf(pool, pu) >= cfgRegrowGap and not HotOn(pu, S.Regrowth) then
                return Seat(S.Regrowth, pu)
            end
        end
        for _, t in ipairs(tanks) do
            if GapOf(pool, t) >= cfgRegrowGap and not HotOn(t, S.Regrowth) then
                return Seat(S.Regrowth, t)
            end
        end
    end

    -- 危险Debuff兜底刷（开启时，缺口未达标也刷一口）
    if enNourish and cfgDebuffs and not moving then
        for _, info in ipairs(pool) do
            if HK.HasDangerDebuff(info.unit) then
                return Seat(DirectSpell(), info.unit)
            end
        end
    end

    -- 滋养：优先目标 > 三个 T 逐个 > 全场缺口最大者
    if enNourish and not moving then
        for _, pu in ipairs(prio) do
            if GapOf(pool, pu) >= cfgNourGap then
                return Seat(DirectSpell(), pu)
            end
        end
        for _, t in ipairs(tanks) do
            if GapOf(pool, t) >= cfgNourGap then
                return Seat(DirectSpell(), t)
            end
        end
        local best
        for _, info in ipairs(pool) do
            if info.gap >= cfgNourGap and (not best or info.gap > best.gap) then best = info end
        end
        if best then return Seat(DirectSpell(), best.unit) end
    end

    -- 荆棘术在急救、群抬和直接治疗之后补，优先采用队伍职责和团队主坦标记。
    if thornsName and Cfg("thornsOnTank", false) and Learned(S.Thorns) and HK.SpellReady(S.Thorns) then
        for _, info in ipairs(pool) do
            local unit = info.unit
            if tankUnits[unit] and HK.Healable(unit, S.Thorns) and not HK.HasAura(unit, S.Thorns, false, false) then
                return Seat(S.Thorns, unit)
            end
        end
    end

    -- HoT 铺设：优先目标 > 坦克 > 缺口最大者 > 近战 > 远程 > 自己（自己永远垫底）。
    -- 站桩治疗自身掉血最少，先保队友覆盖率；自己的急救/危急/树皮已在上游处理
    if enHotAny then
    for _, pu in ipairs(prio) do                         -- 0) 优先治疗目标（HoT 不在身先铺，回春/绽放瞬发可移动）
        if NeedHot(pu) then return Seat(HotSpell(pu), pu) end
    end
    local hotUnit = PickHot(hotTanks, NeedHot)                    -- 1) 坦克
    if hotUnit ~= "" then return Seat(HotSpell(hotUnit), hotUnit) end
    if hotBestUnit ~= "" and hotBestGap > 0 then         -- 2) 缺口最大者（除自己）救急铺
        return Seat(HotSpell(hotBestUnit), hotBestUnit)
    end
    hotUnit = PickHot(hotMelee, NeedHot)                          -- 3) 近战
    if hotUnit ~= "" then return Seat(HotSpell(hotUnit), hotUnit) end
    hotUnit = PickHot(hotRange, NeedHot)                          -- 4) 远程
    if hotUnit ~= "" then return Seat(HotSpell(hotUnit), hotUnit) end
    if hotSelf ~= "" and NeedHot(hotSelf) then           -- 5) 自己垫底
        return Seat(HotSpell(hotSelf), hotSelf)
    end
    end   -- enHotAny

    if hotSelf ~= "" and HasClearcasting() and HotSpell(hotSelf) == S.Lifebloom
        and not HasPWShield(hotSelf) then
        return Seat(S.Lifebloom, hotSelf)
    end

    return NOOP_ID
end

-- ==========================================
-- 注册
-- ==========================================
-- ==========================================
-- 设置项生成器（吸纳圣光之花 1.03 奶德面板：技能开关 / 保命功能 / 目标筛选）
-- ==========================================
local function Toggle(key, name, desc, order)
    return {
        type = "toggle", name = name, desc = desc, order = order,
        get = function()
            local value = LiuyueChrono:GetSpecConfig(key)
            if key == "thornsOnTank" or key == "lifebloomTankOnly" then return value == true end
            return value ~= false
        end,
        set = function(_, v)
            LiuyueChrono:SetSpecConfig(key, v and true or false)
            lastCalcTime, lastSeatID = 0, nil
        end,
    }
end

local function Strategy(key, name, desc, order, initial, values)
    return {
        type = "select", name = name, desc = desc, order = order, values = values,
        get = function()
            if key == "innervateTarget" and not Cfg("autoInnervate", false) then return 4 end
            return Cfg(key, initial)
        end,
        set = function(_, v)
            v = tonumber(v)
            if not values[v] then return end
            if key == "innervateTarget" then LiuyueChrono:SetSpecConfig("autoInnervate", v ~= 4) end
            if v ~= 4 then LiuyueChrono:SetSpecConfig(key, v) end
            lastCalcTime, lastSeatID = 0, nil
        end,
    }
end

local function Percent(key, name, order, initial, maxValue)
    return {
        type = "range", name = name, order = order, min = 5, max = maxValue, step = 5,
        get = function() return Cfg(key, initial) end,
        set = function(_, v)
            LiuyueChrono:SetSpecConfig(key, math.min(maxValue, math.max(5, tonumber(v) or initial)))
            lastCalcTime, lastSeatID = 0, nil
        end,
    }
end

local FOHL_OPTIONS = {
    rdSkillHdr   = { type = "header", name = "【技能开关】", order = 40 },
    enableRejuv       = Toggle("enableRejuv", "回春术", "关闭后不再自动铺回春", 41),
    enableLifebloom   = Toggle("enableLifebloom", "生命绽放", "关闭后回春位只用回春", 42),
    lifebloomTankOnly = Toggle("lifebloomTankOnly", "生命绽放只给坦克", "开启后非坦克目标改用回春", 43),
    enableRegrowth    = Toggle("enableRegrowth", "愈合", "关闭后不再读愈合", 44),
    enableSwiftmend   = Toggle("enableSwiftmend", "迅捷治愈", "关闭后不再用迅捷治愈急救", 45),
    enableNourish     = Toggle("enableNourish", "滋养 / 治疗之触", "关闭后不读滋养（含危急急救位）", 46),
    enableWildGrowth  = Toggle("enableWildGrowth", "野性成长", "关闭后不用野性成长群抬", 47),

    rdFuncHdr    = { type = "header", name = "【保命 / 功能】", order = 50 },
    nsMode = Strategy("nsMode", "自然迅捷", "血量达到急救线时用自然迅捷和治疗之触，移动时也可用。独立于常规滋养设置。",
        50.1, 1, { "全员", "坦克和自己", "禁用" }),
    nsPercent = Percent("nsPercent", "自然迅捷血线(%)", 50.2, 40, 90),
    innervateMode = Strategy("innervateTarget", "激活提示", "战斗中回蓝。自己优先时，自己不需要才考虑当前选中的队友。禁用后不提示。",
        51, 1, { "仅自己", "自己优先", "仅选中队友", "禁用" }),
    innervateManaPct = Percent("innervateManaPct", "自身激活蓝量(%)", 52, 30, 60),
    innervateAllyPct = Percent("innervateAllyPct", "队友激活蓝量(%)", 52.1, 50, 90),
    autoRebirth       = Toggle("autoRebirth", "战斗中自动复生", "选中死亡队友时自动复生", 53),
    autoRebirthOOC    = Toggle("autoRebirthOOC", "脱战自动救人", "脱战后对死亡队友施放起死回生", 54),
    thornsOnTank      = Toggle("thornsOnTank", "荆棘术只给坦克", "开启后给缺少荆棘术的坦克补上，急救和直接治疗优先", 55),
    cycloneControlled = Toggle("cycloneControlled", "对被控队友旋风", "队友被控时用旋风解控", 56),

    rdTargetHdr  = { type = "header", name = "【治疗目标筛选】", order = 60 },
    healRoleTank      = Toggle("healRoleTank", "治疗坦克职责", "取消勾选则不主动治疗坦克", 61),
    healRoleMelee     = Toggle("healRoleMelee", "治疗近战 DPS", nil, 62),
    healRoleRanged    = Toggle("healRoleRanged", "治疗远程 DPS", nil, 63),
    healRoleHealer    = Toggle("healRoleHealer", "治疗治疗职责", nil, 64),
    rdTeamHdr    = { type = "header", name = "【小队筛选】（团队时生效）", order = 70 },
    healTeam1         = Toggle("healTeam1", "队 1", nil, 71),
    healTeam2         = Toggle("healTeam2", "队 2", nil, 72),
    healTeam3         = Toggle("healTeam3", "队 3", nil, 73),
    healTeam4         = Toggle("healTeam4", "队 4", nil, 74),
    healTeam5         = Toggle("healTeam5", "队 5", nil, 75),
    healTeam6         = Toggle("healTeam6", "队 6", "40 人团", 76),
    healTeam7         = Toggle("healTeam7", "队 7", "40 人团", 77),
    healTeam8         = Toggle("healTeam8", "队 8", "40 人团", 78),
}

LiuyueChrono:RegisterRotation("resto_druid", {
    meta = {
        class = "DRUID", tab = 3, order = 3, label = "奶德",
        sqw = 400, sqwLabel = "法系400",
        healer = true,
        keyTalents = {
            { tab = 3, spellID = 33891, name = "生命之树" },
            { tab = 3, spellID = 18562, name = "迅捷治愈" },
        },
    },
    ActionEntries = RESTO_ACTIONS,
    name = "小六月（德鲁伊-恢复）",
    GetDefaultConfig = GetDefaultConfig,

    GetOptions = function()
        local o = {
            rdHeader = {
                type = "header", name = "【奶德（恢复）专精设置】", order = 1,
            },
            swiftmendGap = {
                type = "range", name = "迅捷治愈缺口",
                desc = "目标带自己回春/愈合且血量缺口≥该值时放迅捷治愈（默认8000）",
                min = 2000, max = 20000, step = 500, order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("swiftmendGap") or 8000 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("swiftmendGap", v) end,
            },
            emergencyPercent = {
                type = "range", name = "危急急救血线",
                desc = "目标血量低于该百分比时无视缺口阈值直接强刷滋养/触（默认35）",
                min = 15, max = 60, step = 5, order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("emergencyPercent") or 35 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("emergencyPercent", v) end,
            },
            nourishGap = {
                type = "range", name = "滋养缺口",
                desc = "血量缺口≥该值时读滋养/治疗之触（默认6000）",
                min = 2000, max = 20000, step = 500, order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("nourishGap") or 6000 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("nourishGap", v) end,
            },
            regrowthGap = {
                type = "range", name = "愈合缺口",
                desc = "坦克血量缺口≥该值且无自己愈合时读愈合（默认4500）",
                min = 1000, max = 15000, step = 500, order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("regrowthGap") or 4500 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("regrowthGap", v) end,
            },
            wildGrowthGap = {
                type = "range", name = "野性成长缺口",
                desc = "血量缺口≥该值时才丢野性成长（0=有缺口就丢，默认2000）",
                min = 0, max = 15000, step = 500, order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("wildGrowthGap") or 2000 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("wildGrowthGap", v) end,
            },
            autoBarkskin = {
                type = "toggle", name = "自动树皮保命",
                desc = "队友血量低于阈值百分比时对其施放树皮术减伤",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoBarkskin") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBarkskin", v) end,
            },
            barkskinPercent = {
                type = "range", name = "树皮触发血量",
                desc = "目标血量低于该百分比时给树皮（默认50）",
                min = 10, max = 90, step = 5, order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("barkskinPercent") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("barkskinPercent", v) end,
            },
            clearcastLifebloom = {
                type = "toggle", name = "节能换绽放",
                desc = "清晰预兆期间把回春换成生命绽放偷回蓝",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("clearcastLifebloom") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("clearcastLifebloom", v) end,
            },
            rdLoadHeader = {
                type = "header", name = "【加载期开关（改动需 /reload 生效）】", order = 10,
            },
            useHealingTouch = {
                type = "toggle", name = "治疗之触替换滋养",
                desc = "滋养位改用治疗之触（秒触天赋适用）。席位表按此构建，改动需 /reload",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("useHealingTouch") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useHealingTouch", v) end,
            },
            alwaysLifebloom = {
                type = "toggle", name = "生命绽放替换回春",
                desc = "优先用生命绽放替代回春，仍遵守技能开关与仅坦克限制。",
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("alwaysLifebloom") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("alwaysLifebloom", v) end,
            },
            support40BG = {
                type = "toggle", name = "支持40人战场",
                desc = "单位池扩展到raid40。警告：奶德席位将超位帧容量上限导致部分宏失效，仅奶骑/戒律/奶萨建议开启。改动需 /reload",
                order = 13,
                get = function() return LiuyueChrono:GetSpecConfig("support40BG") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("support40BG", v) end,
            },
            specialDebuffs = {
                type = "toggle", name = "TOC/ICC危险Debuff特判",
                desc = "开启后对穿刺/燃烧弹/血肉成灰等危险Debuff目标优先预读",
                order = 14,
                get = function() return LiuyueChrono:GetSpecConfig("specialDebuffs") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("specialDebuffs", v) end,
            },
            showPriorityHealPanel = {
                type = "toggle", name = "优先治疗目标（开关）",
                desc = "开关(面板+功能二合一)：开=显示面板且优先治疗生效；关=隐藏面板且停用优先治疗(名单保留、重开即恢复)。小面板（3 槽，选中目标点击添加）；回春/生命绽放/愈合/野性成长及团刷缺口均优先给优先目标，仅治疗专精显示",
                order = 14.5,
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
                order = 14.6,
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
                order = 14.7,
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
            rdNote = {
                type = "description",
                name = "|cFF888888说明：急救先比较全队预计血量，优先自然迅捷配合治疗之触。激活仅在战斗中生效。常规治疗保持半秒刷新。|r",
                order = 15, fontSize = "medium",
            },
        }
        for k, v in pairs(FOHL_OPTIONS) do o[k] = v end
        return o
    end,

    GetNextSpell = function()
        -- 脱战同样参与治疗决策（治疗与输出不同：脱战掉血也该奶，
        -- 全队满血时 Decide 自然回空转席；旧版返回 6603 会引导 /startattack 误切敌对目标）

        if UnitIsDeadOrGhost("player") then
            lastSeatID, lastCalcTime = nil, 0
            return NOOP_ID
        end
        -- 普通治疗使用半秒缓存，避免每帧重扫全团。
        local GCD = CS:GetSpellCD(61304)
        if UnitCastingInfo("player") or UnitChannelInfo("player") then
            GCD = Util.GCDCover(GCD)
        end
        local now = GetTime()
        -- 急救和回蓝不在施法锁定期重复返回旧动作。迅捷触发后重新选人施放治疗之触。
        local ready = GCD <= Util.CastWindow()
        if quickCheck and not ready then
            lastSeatID, lastCalcTime = nil, 0
            return NOOP_ID
        end
        local refresh = (quickCheck or healthChanged) and 0.15 or 0.5
        local stale = not lastSeatID or now - lastCalcTime >= refresh
        if ready and quickCheck and not stale then
            -- 缓存未到期时只复查当前急救对象或回蓝目标，避免每帧扫描全团。
            if quickCheck == S.Innervate then
                stale = ManaAction() ~= lastSeatID
            else
                stale = UnitHealth(urgentTarget) ~= urgentHealth or not HK.SpellReady(quickCheck)
                    or (UnitGetIncomingHeals and (UnitGetIncomingHeals(urgentTarget) or 0) ~= urgentIncoming)
                    or (quickCheck == S.NS and not HK.Healable(urgentTarget, S.HealTouch))
                    or (quickCheck == S.NS and HK.HasAura("player", S.NS, false, false))
                    or (swiftTouch and not HK.HasAura("player", S.NS, false, false))
            end
        end
        if ready and stale then
            lastCalcTime = now
            healthChanged = false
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
            lastSeatID, quickCheck, urgentTarget, swiftTouch = Decide(unitList)
            urgentHealth = urgentTarget and UnitHealth(urgentTarget)
            urgentIncoming = urgentTarget and UnitGetIncomingHeals and (UnitGetIncomingHeals(urgentTarget) or 0)
        end
        return lastSeatID or NOOP_ID
    end,
})
