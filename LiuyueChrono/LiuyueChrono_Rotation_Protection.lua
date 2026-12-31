-- ============================================================
-- 防骑坦克循环
-- 正义之怒/圣印维持 + 969 体系：AOE 正义之锤/奉献优先，
-- 单体正义盾击提前；爆发宏翅膀、神圣之盾低层数补盾。
-- 审判沿用惩戒骑实测结论：20186 施放 / 53408 查CD
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表
-- ============================================================
local SpellId = {
    AvengingWrath  = 31884,   -- 复仇之怒
    HammerOfWrath  = 48806,   -- 愤怒之锤
    Judgement      = 20186,   -- 智慧审判（施放ID，惩戒骑实测53408放不出）
    JudgementLight = 20271,   -- 圣光审判（审判选择器 light 档）
    JudgementJustice = 53407, -- 公正审判（用户实测施放ID；IconID 236258，10秒CD）
    JudgementCD    = 53408,   -- 审判冷却查询ID
    HolyShield     = 48952,   -- 神圣之盾
    ShieldRight    = 61411,   -- 正义盾击
    HammerRight    = 53595,   -- 正义之锤
    DivinePlea     = 54428,   -- 神圣恳求
    AvengerShield  = 48827,   -- 复仇者之盾
    Consecration   = 48819,   -- 奉献
    HolyWrath      = 48817,   -- 神圣愤怒
    RighteousFury  = 25780,   -- 正义之怒
    Sanctuary      = 20911,   -- 庇护祝福（小庇护，自施宏席位；09-01：
                              -- 不用强效庇护25899——单骑士场景强效按职业群发，
                              -- 会覆盖队友的祝福王者等同类祝福槽）
    GreaterSanctuary = 25899, -- 强效庇护（仅检测不施放：别人给的在身就不补）
    SacredShield   = 53601,   -- 圣洁护盾（自施宏席位）
    SealCommand    = 20375,   -- 命令圣印（兼圣印共CD查询）
    -- 【2026-10-30 圣印补全】公正/光明/正义三印加入固定可选（选哪个打哪个）
    SealJustice    = 20164,   -- 公正圣印
    SealLight      = 20165,   -- 光明圣印
    SealRighteous  = 20154,   -- 正义圣印
    SealWisdom     = 20166,   -- 智慧圣印（2026-10-30 补：攻击回蓝）
    Forbearance    = 25771,   -- 自律 debuff
    StartAttack    = 6603,
    GCD            = 61304,
    BurstMacro     = -31884,  -- 翅膀+手套+双饰品+种族爆发宏
}

-- 阵营差异化圣印（同惩戒骑先例）
local faction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
if faction == "Horde" then
    SpellId.SealFaction = 348704  -- 腐蚀圣印
else
    SpellId.SealFaction = 31801   -- 复仇圣印
end

-- ============================================================
-- 辅助函数
-- ============================================================
local function IsTargetUndeadOrDemon()
    if not UnitExists("target") or UnitIsPlayer("target") then return false end
    local ct = UnitCreatureType("target")
    return ct == "Undead" or ct == "Demon" or ct == "亡灵" or ct == "恶魔"
end

-- 审判类型决议：选择器（judgementChoice）优先；smart=智慧审判（防骑现状）
local function ResolveJudgement()
    local choice = LiuyueChrono:GetSpecConfig("judgementChoice")
    if choice == "light" then return SpellId.JudgementLight
    elseif choice == "justice" then return SpellId.JudgementJustice end
    return SpellId.Judgement  -- wisdom / smart 默认智慧审判
end

-- ============================================================
-- 坦克循环
-- ============================================================
local function GetNextSpell()
    local win = Util.CastWindow()
    local gcdRemain = CS:GetSpellCD(SpellId.GCD) or 0

    local function cd(id)
        return Util.CD(id, gcdRemain)
    end

    local isBoss = APL:IsBossFight()
    -- 【新小怪判断】IsTargetBossUnit 逐目标区分 Boss 本体 vs 小怪（含 Boss 战内的 add）。
    --   旧口径 burstOK 只看 isBoss=IsBossFight()：遭遇进行中(ENCOUNTER_START)恒为真，切到小怪也算 Boss 战，
    --   翅膀在 Boss 战的小怪阶段照开。改与惩戒骑同源：Boss 战必须「目标本身是 Boss 级单位」才爆发。
    local isBossUnit = APL:IsTargetBossUnit()
    local aoeCount = APL:GetEnemyCount(10)
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 3
    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst")
    local burstOK = autoBurst and isBoss and isBossUnit and Util.SceneBurstOK()
    local useAvengersShield = LiuyueChrono:GetSpecConfig("useAvengersShield")
    local enableConsecration = LiuyueChrono:GetSpecConfig("enableConsecration")
    local enableDivinePlea = LiuyueChrono:GetSpecConfig("enableDivinePlea")

    -- 存在性判定统一口径：-1 哨兵（buff/debuff 在身但时间解析失败）视为存在。
    -- 正义之怒是无时长 buff（到期时间/总时长字段恒0，GetBuff 必返-1），
    -- 旧口径 >0 把它判成"不在身"→每帧重复推荐（08-28 用户反馈根因）；
    -- 恳求/自律同口径防御，防自律误判为空挡里推翅膀宏。圣印走 Util.Remain 已兜底不受影响。
    local furyRaw = CS:GetBuff("player", SpellId.RighteousFury, "HELPFUL|PLAYER") or 0
    local furyUp = furyRaw > 0 or furyRaw == -1
    local sealFactionRem = Util.Remain(CS:GetBuff("player", SpellId.SealFaction, "HELPFUL|PLAYER"), 30)
    local sealCmdRem = Util.Remain(CS:GetBuff("player", SpellId.SealCommand, "HELPFUL|PLAYER"), 30)
    local shieldRem = Util.Remain(CS:GetBuff("player", SpellId.HolyShield, "HELPFUL|PLAYER"), 10)
    local pleaRaw = CS:GetBuff("player", SpellId.DivinePlea, "HELPFUL|PLAYER") or 0
    local pleaUp = pleaRaw > 0 or pleaRaw == -1
    local forbRaw = CS:GetDebuff("player", SpellId.Forbearance, "HARMFUL|PLAYER") or 0
    local forbUp = forbRaw > 0 or forbRaw == -1
    -- 庇护祝福：大小庇护同槽，检测取最大值（别人给的强效在身则不补）；
    -- 圣洁护盾：查询口径用 HARMFUL 过滤器
    local sanctuaryRem = math.max(
        Util.Remain(CS:GetBuff("player", SpellId.Sanctuary, "HELPFUL|PLAYER"), 600),
        Util.Remain(CS:GetBuff("player", SpellId.GreaterSanctuary, "HELPFUL|PLAYER"), 600))
    local sacredShieldRem = Util.Remain(CS:GetBuff("player", SpellId.SacredShield, "HARMFUL"), 60)

    local sealCd = cd(SpellId.SealCommand)       -- 圣印共CD
    -- 圣印选择器（sealChoice，2026-10-23 防骑接入面板行；2026-10-30 补全公正/光明/正义/智慧）：
    --   固定档(vengeance/command/justice/light/righteous/wisdom)=全程维持指定圣印，三处维持点统一、绝不自动切；
    --   smart=防骑原自动(脱战/单体补阵营、AOE补命令)。仅 smart 才智能切。
    local sealChoice = LiuyueChrono:GetSpecConfig("sealChoice") or "smart"
    -- 固定圣印决议：返回 (圣印ID, 剩余)；smart 返 nil 走原自动逻辑
    local FIXED_SEAL = {
        vengeance = SpellId.SealFaction,
        command   = SpellId.SealCommand,
        justice   = SpellId.SealJustice,
        light     = SpellId.SealLight,
        righteous = SpellId.SealRighteous,
        wisdom    = SpellId.SealWisdom,
    }
    local fixedSealID = FIXED_SEAL[sealChoice]
    local fixedSealRem = fixedSealID and Util.Remain(CS:GetBuff("player", fixedSealID, "HELPFUL|PLAYER"), 30) or nil
    local wingsCd = cd(SpellId.AvengingWrath)
    local howCd = cd(SpellId.HammerOfWrath)
    local judgeCd = math.max(cd(SpellId.JudgementCD), cd(SpellId.JudgementJustice))
    local shieldCd = cd(SpellId.HolyShield)
    local srCd = cd(SpellId.ShieldRight)
    local hrCd = cd(SpellId.HammerRight)
    local consCd = cd(SpellId.Consecration)
    local hwCd = cd(SpellId.HolyWrath)
    local pleaCd = cd(SpellId.DivinePlea)
    local avengerCd = cd(SpellId.AvengerShield)

    -- 脱战/无目标：维持正义之怒与圣印
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        if not furyUp and cd(SpellId.RighteousFury) <= win then
            return SpellId.RighteousFury
        end
        -- 圣印维持(脱战填充位)：固定档全程维持指定圣印；smart 原逻辑(两印皆无才补阵营)
        if fixedSealID then
            if fixedSealRem <= 0 and sealCd <= win then return fixedSealID end
        elseif sealFactionRem <= 0 and sealCmdRem <= 0 and sealCd <= win then
            return SpellId.SealFaction
        end
        -- 庇护/圣洁护盾维护（填充位，无目标不耗GCD压力；小庇护自施宏）
        if sanctuaryRem <= 0 and cd(SpellId.Sanctuary) <= win then
            return SpellId.Sanctuary
        end
        if sacredShieldRem <= 0 and cd(SpellId.SacredShield) <= win then
            return SpellId.SacredShield
        end
        return SpellId.StartAttack
    end

    -- Boss战脱战前补神圣之盾
    if isBoss and not Util.InCombat() and shieldRem <= 0 and shieldCd <= win then
        return SpellId.HolyShield
    end

    -- 正义之怒
    if not furyUp and cd(SpellId.RighteousFury) <= win then
        return SpellId.RighteousFury
    end

    local targetHP = APL:GetHPPercent("target")
    local isUndeadOrDemon = IsTargetUndeadOrDemon()

    -- AOE 链（≥阈值目标；09-29 手动AOE按键 OR 并入）
    if (LiuyueChrono:IsManualAOE() or aoeCount >= aoeThreshold) and not LiuyueChrono:IsForceSingle() then
        -- 圣印维持(AOE)：固定档即使AOE也全程维持指定圣印；smart 用命令圣印
        if fixedSealID then
            if fixedSealRem <= 0 and sealCd <= win then return fixedSealID end
        elseif sealCmdRem <= 0 and sealCd <= win then
            return SpellId.SealCommand
        end
        -- 爆发：翅膀宏（自律在身不放）。旧版此处另有「autoBurst and not burstOK → 裸复仇之怒」分支，
        --   会在小怪战无视「非Boss战也爆发」开关强推裸翅膀（用户"点小怪不释放翅膀没用"的根因），已删除。
        if burstOK and wingsCd <= win and not forbUp then
            return SpellId.BurstMacro
        end
        -- 愤怒之锤（目标<20%）
        if targetHP <= 20 and howCd <= win then
            return SpellId.HammerOfWrath
        end
        -- 复仇者之盾
        if useAvengersShield and avengerCd <= win then
            return SpellId.AvengerShield
        end
        -- 奉献
        if enableConsecration and consCd <= win then
            return SpellId.Consecration
        end
        -- 神圣之盾补盾（层数低）
        if shieldCd <= win and shieldRem <= 3 then
            return SpellId.HolyShield
        end
        -- 正义之锤
        if hrCd <= win then
            return SpellId.HammerRight
        end
        -- 正义盾击
        if srCd <= win then
            return SpellId.ShieldRight
        end
        -- 审判
        if judgeCd <= win then
            return ResolveJudgement()
        end
        -- 神圣愤怒（亡灵/恶魔）
        if hwCd <= win and isUndeadOrDemon then
            return SpellId.HolyWrath
        end
        -- 神圣恳求回蓝
        if enableDivinePlea and pleaCd <= win and not pleaUp then
            return SpellId.DivinePlea
        end
        -- 庇护/圣洁护盾维护（填充位：技能全空时才补，不挤占仇恨技能）
        if sanctuaryRem <= 0 and cd(SpellId.Sanctuary) <= win then
            return SpellId.Sanctuary
        end
        if sacredShieldRem <= 0 and cd(SpellId.SacredShield) <= win then
            return SpellId.SacredShield
        end
        return SpellId.StartAttack
    end

    -- 单体链
    -- 圣印维持(单体)：固定档全程维持指定圣印；smart 用阵营圣印
    if fixedSealID then
        if fixedSealRem <= 0 and sealCd <= win then return fixedSealID end
    elseif sealFactionRem <= 0 and sealCd <= win then
        return SpellId.SealFaction
    end
    -- 爆发（同上：已删除无视「非Boss战也爆发」开关的裸翅膀分支）
    if burstOK and wingsCd <= win and not forbUp then
        return SpellId.BurstMacro
    end
    -- 愤怒之锤（目标<20%）
    if targetHP <= 20 and howCd <= win then
        return SpellId.HammerOfWrath
    end
    -- 单体：正义盾击提前
    if srCd <= win then
        return SpellId.ShieldRight
    end
    -- 正义之锤
    if hrCd <= win then
        return SpellId.HammerRight
    end
    -- 审判
    if judgeCd <= win then
        return ResolveJudgement()
    end
    -- 奉献
    if enableConsecration and consCd <= win then
        return SpellId.Consecration
    end
    -- 神圣之盾补盾
    if shieldCd <= win and shieldRem <= 3 then
        return SpellId.HolyShield
    end
    -- 神圣愤怒（亡灵/恶魔）
    if hwCd <= win and isUndeadOrDemon then
        return SpellId.HolyWrath
    end
    -- 神圣恳求回蓝
    if enableDivinePlea and pleaCd <= win and not pleaUp then
        return SpellId.DivinePlea
    end
    -- 庇护/圣洁护盾维护（填充位：技能全空时才补，不挤占仇恨技能）
    if sanctuaryRem <= 0 and cd(SpellId.Sanctuary) <= win then
        return SpellId.Sanctuary
    end
    if sacredShieldRem <= 0 and cd(SpellId.SacredShield) <= win then
        return SpellId.SacredShield
    end
    return SpellId.StartAttack
end

-- ============================================================
-- 防骑动作席位表
-- ============================================================
local PROTECTION_ACTIONS = {
    {53595,  "spell", "正义之锤"},
    {61411,  "spell", "正义盾击"},
    {20186,  "spell", "智慧审判"},
    {20271,  "spell", "圣光审判"},
    {53407,  "spell", "公正审判"},
    {48806,  "spell", "愤怒之锤"},
    {48827,  "spell", "复仇者之盾"},
    {48819,  "spell", "奉献"},
    {48952,  "spell", "神圣之盾"},
    {48817,  "spell", "神圣愤怒"},
    {54428,  "macro", "/cast 神圣恳求"},
    {20911,  "macro", "/cast [@player] 庇护祝福"},
    {53601,  "macro", "/cast [@player] 圣洁护盾"},
    {25780,  "spell", "正义之怒"},
    {20375,  "spell", "命令圣印"},
    {31801,  "spell", "复仇圣印"},
    {348704, "spell", "腐蚀圣印"},
    {20164,  "spell", "公正圣印"},
    {20165,  "spell", "光明圣印"},
    {20154,  "spell", "正义圣印"},
    {31884,  "spell", "复仇之怒"},
    {-31884, "macro", "/use 10\n/use 13\n/use 14\n/cast 复仇之怒", 31884},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("protection", {
    meta = {
        -- tab=2 = 保护系页签（WLK 圣骑士：神圣1/保护2/惩戒3）。09-14 修正原填的 3（惩戒系），
        -- 与惩戒骑的 tab 恰好互换。主路径因 meta.tab 与 keyTalents.tab 同错而侥幸自洽
        -- （tabCount[3] 累加 → classSpecMap[PALADIN][3]=protection → 仍识别为防骑），但
        -- 面板名扫描兜底会拿 tab=3 去惩戒树找「正义之锤」→ 永远落空，兜底整系静默失效。
        -- 三处 tab 必须同批改，详见 Retribution.lua 同批注释。
        class = "PALADIN", tab = 2, order = 2, label = "防骑",
        keyTalents = {
            -- 正义之锤(保护系31点天赋解锁技能)、神圣守护者(保护系51点天赋)
            { tab = 2, spellID = 53595, name = "正义之锤" },
            { tab = 2, spellID = 53601, name = "神圣守护者" },
        },
    },
    ActionEntries = PROTECTION_ACTIONS,
    name = "小六月（圣骑士-防护）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoBurstNonBoss = false,
            useAvengersShield = true,
            enableConsecration = true,
            enableDivinePlea = true,
            aoeThreshold = 3,
            judgementChoice = "smart",
            sealChoice = "smart",   -- 【2026-10-30】补入默认表：缺失会导致面板选的固定圣印不持久、/reload 后回 smart 自动切
        }
    end,

    GetOptions = function()
        return {
            protHeader = {
                type = "header",
                name = "【防骑专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "复仇之怒就绪时推荐爆发宏（翅膀+饰品+种族）；自律debuff在身不推",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认爆发宏仅Boss战使用；勾选后小怪战翅膀就绪即开",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            useAvengersShield = {
                type = "toggle",
                name = "使用复仇者之盾",
                desc = "AOE时推荐复仇者之盾（会打断当前施法目标，单刷打断需求高可关）",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("useAvengersShield") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useAvengersShield", v) end,
            },
            enableConsecration = {
                type = "toggle",
                name = "自动奉献",
                desc = "仇恨与AOE的主力技能，耗蓝较高时可关闭",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("enableConsecration") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableConsecration", v) end,
            },
            enableDivinePlea = {
                type = "toggle",
                name = "自动神圣恳求",
                desc = "技能全空时推荐神圣恳求回蓝（宏内含奥术洪流）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("enableDivinePlea") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableDivinePlea", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该数量敌人时切换AOE链（命令圣印/奉献/正义之锤优先，默认3）",
                min = 2, max = 6, step = 1,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 3 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            showJudgeSelector = {
                type = "toggle",
                name = "显示审判选择器",
                desc = "在游戏界面显示圣骑士专属的审判选择器小面板（智能/圣光/智慧/公正），战斗中可切换",
                order = 8,
                get = function() return LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showJudgeSelector ~= false end,
                set = function(_, v)
                    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
                    LiuyueChronoCommunityDB.showJudgeSelector = v
                    if LiuyueChrono.RefreshJudgeSelector then LiuyueChrono:RefreshJudgeSelector() end
                end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
