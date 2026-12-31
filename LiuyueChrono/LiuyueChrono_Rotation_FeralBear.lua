-- ============================================================
-- 熊T坦克循环（拉怪仇恨向）
-- 单体：狂暴爆发 → 精灵之火卡6秒CD → 裂伤CD必打 → 割伤维持5层 →
--       怒气溢出横扫泄怒；重殴经合并宏随裂伤/横扫一并排队
-- AOE ：横扫打底（合并宏带重殴），裂伤/精灵之火照常穿插；
--       TAB切目标补精灵之火/重殴由玩家手动完成（插件只推荐技能）
-- 嘲讽/群嘲不进循环：仇恨数据插件读不到，应急技能留给玩家手控
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表（3.3.5 标准顶级 ID，08-28 游戏内探测逐项确认；
-- 怒气消耗为该客户端自定义值：横扫15/裂伤15/割伤15/重殴10）
-- ============================================================
local S = {
    BearForm      = 5487,    -- 熊形态
    DireBear      = 9634,    -- 巨熊形态
    Berserk       = 50334,   -- 狂暴（裂伤CD减半、怒气消耗减半）
    Enrage        = 5229,    -- 激怒（瞬间产怒，战前预存/战斗内救急）
    FaerieFire    = 16857,   -- 精灵之火（野性）：0怒气瞬发高仇恨，6秒CD
    FeralCharge   = 16979,   -- 野性冲锋 - 熊（实测全名带后缀）
    Mangle        = 48564,   -- 裂伤（熊）：流血增伤30%，CD必打（耗怒15）
    Lacerate      = 48568,   -- 割伤（施放ID，debuff同源；耗怒15）
    Swipe         = 48562,   -- 横扫（熊）：只有伤害仇恨无基础仇恨（实测耗怒15，非标准20）
    Maul          = 26996,   -- 重殴：不占GCD的下次近战攻击，走合并宏排队（实测耗怒10，非标准15）
    Demoralizing  = 48560,   -- 挫志咆哮（AOE减攻强，debuff同源）
    Growl         = 6795,    -- 低吼（应急嘲讽，不进循环仅列席位备查）
    -- 保命技（均瞬发不占GCD，按血量阈值自动推荐，不拖累仇恨循环）
    FrenziedRegen     = 22842,  -- 狂暴回复（消耗怒气持续回血，怒气是仇恨资源，血不危险不花）
    SurvivalInstincts = 61336,  -- 生存本能（+30%最大生命20秒，3分钟CD紧急自救）
    Barkskin          = 22812,  -- 树皮术（减伤20%，1分钟短CD不用省）
    StartAttack   = 6603,
    GCD           = 61304,
    -- 合并宏（重殴不占GCD，随GCD技能一键同排；怒气不足时宏内重殴静默失败不影响主技能）
    MangleMaulMacro = -48564, -- 裂伤（熊）+重殴
    SwipeMaulMacro  = -48562, -- 横扫（熊）+重殴
}

-- ============================================================
-- 辅助函数
-- ============================================================
-- 判断是否处于熊/巨熊形态：形态buff时间字段可能错位（GetBuff 返回 -1 哨兵，
-- 双判接住）；buff 查不到时兜底形态栏索引 1 与名称匹配（同猫德判定惯例）
local function IsInBearForm()
    local bearDur = (CS:GetBuff("player", S.BearForm, "HELPFUL|PLAYER") or 0)
    if bearDur > 0 or bearDur == -1 then return true end
    local direDur = (CS:GetBuff("player", S.DireBear, "HELPFUL|PLAYER") or 0)
    if direDur > 0 or direDur == -1 then return true end
    local form = GetShapeshiftForm()
    if form == 0 then return false end
    if form == 1 then return true end
    if GetShapeshiftFormInfo then
        local name = GetShapeshiftFormInfo(form)
        if name == "熊形态" or name == "巨熊形态"
            or name == "Bear Form" or name == "Dire Bear Form" then
            return true
        end
    end
    return false
end

-- ============================================================
-- 坦克循环
-- ============================================================
local function GetNextSpell()
    -- 不在熊形态 → 推荐变形（已学巨熊优先巨熊）
    if not IsInBearForm() then
        if IsSpellKnown(S.DireBear) then return S.DireBear end
        return S.BearForm
    end

    local win = Util.CastWindow()
    local gcdRemain = CS:GetSpellCD(S.GCD) or 0
    local function cd(id)
        return Util.CD(id, gcdRemain)
    end

    local rage = UnitPower("player", 1) or 0
    local inCombat = UnitAffectingCombat("player")
    local hasTarget = UnitExists("target") and UnitCanAttack("player", "target")
        and not UnitIsDead("target")
    local inMeleeRange = hasTarget
        and (IsSpellInRange(Util.SpellName(S.Mangle) or "裂伤（熊）", "target") == 1)

    local autoBerserk = LiuyueChrono:GetSpecConfig("autoBerserk")
    local autoEnrage = LiuyueChrono:GetSpecConfig("autoEnrage")
    local autoFaerieFire = LiuyueChrono:GetSpecConfig("autoFaerieFire")
    local autoDemoralizing = LiuyueChrono:GetSpecConfig("autoDemoralizing")
    local autoSurvivalInstincts = LiuyueChrono:GetSpecConfig("autoSurvivalInstincts")
    local autoBarkskin = LiuyueChrono:GetSpecConfig("autoBarkskin")
    local autoFrenziedRegen = LiuyueChrono:GetSpecConfig("autoFrenziedRegen")
    local swipeThreshold = LiuyueChrono:GetSpecConfig("swipeThreshold") or 3

    -- 脱战：激怒预存怒气（解决下一波起手缺怒痛点，开怪前按掉）
    if not inCombat then
        if autoEnrage and IsSpellKnown(S.Enrage) and cd(S.Enrage) <= win then
            return S.Enrage
        end
        return S.StartAttack
    end

    local aoeCount = APL:GetEnemyCount(10)
    local inAOE = (LiuyueChrono:IsManualAOE() or aoeCount >= swipeThreshold) and not LiuyueChrono:IsForceSingle()  -- 手动AOE按键（09-29）OR 并入；单体输出键取反
    local isBoss = APL:IsBossFight()

    -- 保命层：血量阈值自救（均瞬发不占GCD，推荐不拖累仇恨循环）；
    -- 阈值分工：生存本能35%（大救急）→树皮50%（短CD常备）→狂暴回复60%（耗怒，怒气≥30才花）
    local myHP = APL:GetHPPercent("player")
    if autoSurvivalInstincts and IsSpellKnown(S.SurvivalInstincts)
        and cd(S.SurvivalInstincts) <= win and myHP < 35 then
        return S.SurvivalInstincts
    end
    if autoBarkskin and IsSpellKnown(S.Barkskin)
        and cd(S.Barkskin) <= win and myHP < 50 then
        return S.Barkskin
    end
    if autoFrenziedRegen and IsSpellKnown(S.FrenziedRegen)
        and cd(S.FrenziedRegen) <= win and myHP < 60 and rage >= 30 then
        return S.FrenziedRegen
    end

    -- 狂暴存在性：-1哨兵（时间解析失败）视为在身
    local berserkRaw = CS:GetBuff("player", S.Berserk, "HELPFUL|PLAYER") or 0
    local berserkUp = berserkRaw > 0 or berserkRaw == -1

    -- 狂暴：仅在首领目标上自动开（期间裂伤CD减半、怒气消耗减半）
    if autoBerserk and IsSpellKnown(S.Berserk) and hasTarget
        and cd(S.Berserk) <= win and isBoss and Util.SceneBurstOK() then
        return S.Berserk
    end

    -- 精灵之火（野性）：0怒气瞬发高基础仇恨，卡6秒CD就用
    if autoFaerieFire and hasTarget and IsSpellKnown(S.FaerieFire)
        and cd(S.FaerieFire) <= win then
        return S.FaerieFire
    end

    -- 不在近战位：野性冲锋近身（把法系怪拉进近战范围也靠它）
    -- V2 位移安全（2026-10-28）：危险读条 / 自身危险 debuff / 目标禁冲时不做自杀式突进。
    -- Move 未加载时恒允许，行为与旧版一致。
    local chargeOK = (not LiuyueChrono.V2) or (not LiuyueChrono.V2.Move) or LiuyueChrono.V2.Move:AllowCharge()
    if hasTarget and not inMeleeRange and chargeOK and IsSpellKnown(S.FeralCharge)
        and cd(S.FeralCharge) <= win
        and IsSpellInRange(Util.SpellName(S.FeralCharge) or "野性冲锋 - 熊", "target") == 1 then
        return S.FeralCharge
    end

    -- 割伤状态（PLAYER过滤：只认自己挂的层数，别人挂的不算叠层）；
    -- -1哨兵时时长不可解析，按"在身"处理避免反复重拍浪费怒气
    local lacRaw, lacStacks = CS:GetDebuff("target", S.Lacerate, "HARMFUL|PLAYER")
    lacRaw = lacRaw or 0
    lacStacks = lacStacks or 0
    local lacUp = lacRaw > 0 or lacRaw == -1
    local lacRem = math.max(0, lacRaw - gcdRemain)

    -- 裂伤：CD一好就打（流血增伤30% + 单体仇恨主力；狂暴期CD减半更优先）
    if hasTarget and inMeleeRange and IsSpellKnown(S.Mangle)
        and cd(S.Mangle) <= win and rage >= 15 then
        -- 怒气≥25 时带重殴合并宏（裂伤15 + 重殴10，实测实测消耗）
        if rage >= 25 then return S.MangleMaulMacro end
        return S.Mangle
    end

    -- 割伤：常态维持5层/临期刷新；狂暴期遵循"先裂伤重殴、暂缓叠层"，
    -- 只在实际即将掉完时救一手（时长解析失败的-1哨兵不救，让位裂伤重殴）
    if hasTarget and inMeleeRange and IsSpellKnown(S.Lacerate) and rage >= 15 then
        local needLac
        if berserkUp then
            needLac = lacUp and lacRem > 0 and lacRem <= 3
        else
            needLac = (not lacUp) or lacStacks < 5 or lacRem <= 4
        end
        if needLac then return S.Lacerate end
    end

    -- 挫志咆哮（AOE低优先）：debuff不在（任意来源）且怒气宽裕时补
    if autoDemoralizing and inAOE and IsSpellKnown(S.Demoralizing)
        and rage >= 30 and cd(S.Demoralizing) <= win then
        local demorRem = CS:GetDebuff("target", S.Demoralizing, "HARMFUL") or 0
        if demorRem == 0 then return S.Demoralizing end
    end

    -- AOE：横扫打底（重殴合并宏随拍；TAB切目标补精灵之火/重殴由玩家手动）
    if inAOE and hasTarget and inMeleeRange and IsSpellKnown(S.Swipe) and rage >= 15 then
        if rage >= 25 then return S.SwipeMaulMacro end
        return S.Swipe
    end

    -- 单体怒气泄能阀：怒气临近上限用横扫填充（横扫无基础仇恨，仅泄怒用）
    if not inAOE and hasTarget and inMeleeRange and IsSpellKnown(S.Swipe) and rage >= 60 then
        if rage >= 75 then return S.SwipeMaulMacro end
        return S.Swipe
    end

    -- 兜底：白砍攒怒（怒气枯竭时普攻是唯一怒气来源）
    return S.StartAttack
end

-- ============================================================
-- 熊T专精动作席位表（负数为合并宏席位，惯例同其他专精）
-- ============================================================
local FERAL_BEAR_ACTIONS = {
    {50334,   "spell", "狂暴"},
    {5229,    "spell", "激怒"},
    {16857,   "spell", "精灵之火（野性）"},
    {-48564,  "macro", "#showtooltip 裂伤（熊）\n/cast 裂伤（熊）\n/cast 重殴"},
    {48564,   "spell", "裂伤（熊）"},
    {-48562,  "macro", "#showtooltip 横扫（熊）\n/cast 横扫（熊）\n/cast 重殴"},
    {48562,   "spell", "横扫（熊）"},
    {48568,   "spell", "割伤"},
    {48560,   "spell", "挫志咆哮"},
    {22842,   "spell", "狂暴回复"},
    {61336,   "spell", "生存本能"},
    {22812,   "spell", "树皮术"},
    {16979,   "spell", "野性冲锋"},
    {9634,    "spell", "巨熊形态"},
    {5487,    "spell", "熊形态"},
}

-- ============================================================
-- 注册
-- 注意：不声明 meta.tab —— 熊猫共用野性天赋树（tab 2），tab→专精映射
-- 归猫德独占；熊靠 TalentCheck 的 bearMark 改判（兽群卫士 57873，
-- 由猫德文件 keyTalents 声明）识别后落到本方案
-- ============================================================
LiuyueChrono:RegisterRotation("feral_bear", {
    meta = {
        class = "DRUID", order = 3, label = "熊T",
    },
    ActionEntries = FERAL_BEAR_ACTIONS,
    name = "小六月（德鲁伊-熊T）",

    GetDefaultConfig = function()
        return {
            autoBerserk = true,
            autoEnrage = true,
            autoFaerieFire = true,
            autoDemoralizing = true,
            autoSurvivalInstincts = true,
            autoBarkskin = true,
            autoFrenziedRegen = true,
            swipeThreshold = 3,
        }
    end,

    GetOptions = function()
        return {
            bearHeader = {
                type = "header",
                name = "【熊T专精设置】",
                order = 1,
            },
            autoBerserk = {
                type = "toggle",
                name = "自动狂暴",
                desc = "当前目标为首领时自动开启狂暴（裂伤CD减半、怒气消耗减半）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBerserk") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBerserk", v) end,
            },
            autoEnrage = {
                type = "toggle",
                name = "脱战自动激怒",
                desc = "脱战时推荐激怒预存怒气，解决下一波起手缺怒",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoEnrage") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoEnrage", v) end,
            },
            autoFaerieFire = {
                type = "toggle",
                name = "自动精灵之火",
                desc = "精灵之火（野性）卡6秒CD推荐，0怒气高仇恨；关闭后不推荐",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoFaerieFire") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoFaerieFire", v) end,
            },
            autoDemoralizing = {
                type = "toggle",
                name = "自动挫志咆哮",
                desc = "群拉且怒气宽裕时补挫志咆哮（减攻强），关闭后不推荐",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoDemoralizing") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoDemoralizing", v) end,
            },
            swipeThreshold = {
                type = "range",
                name = "群拉触发目标数",
                desc = "近身目标≥该数量时进入横扫群拉模式",
                min = 2, max = 6, step = 1,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("swipeThreshold") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("swipeThreshold", v) end,
            },
            autoSurvivalInstincts = {
                type = "toggle",
                name = "自动生存本能",
                desc = "血量<35%时推荐生存本能（+30%最大生命20秒，3分钟CD）",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoSurvivalInstincts") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSurvivalInstincts", v) end,
            },
            autoBarkskin = {
                type = "toggle",
                name = "自动树皮术",
                desc = "血量<50%时推荐树皮术（减伤20%，1分钟短CD）",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("autoBarkskin") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBarkskin", v) end,
            },
            autoFrenziedRegen = {
                type = "toggle",
                name = "自动狂暴回复",
                desc = "血量<60%且怒气≥30时推荐狂暴回复（消耗怒气回血，怒气优先保仇恨）",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("autoFrenziedRegen") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoFrenziedRegen", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
