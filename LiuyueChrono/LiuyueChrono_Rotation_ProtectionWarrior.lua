-- ============================================================
-- 防战（坦克）输出循环
-- 09-02 定稿，适配本工程架构
-- 09-13 ID 表校核（其 ID 表为 base+K 偏移编码，
-- 已反解 K=26846 并十锚点交叉验证：防御姿态71/血性狂暴2687/复仇57823/
-- 毁灭打击47498/英勇打击47450/盾牌格挡2565/盾牌猛击47488/雷霆一击47502/
-- 盾墙871/震荡波46968/顺劈斩47520 与本工程完全一致）：
-- ① 真 bug 修正：怒气不足时原实现会一直推英勇打击/顺劈斩席位，宏内静默
--   失败 → 按钮空转卡住。改为问客户端可用性，不可用即退回自动攻击占位
--   （链尾 return 6603）。
-- ② 盾猛/雷霆/毁灭统一改问 IsUsableSpell：既挡怒气不足，又天然涵盖剑盾猛攻(50227)
--   触发时“盾猛不耗怒”的免费窗口，不必自己算怒气门槛。
-- ③ 新增盾牌格挡 buff 维持（排在盾猛之前：盾挡不占盾猛CD，格挡后立刻让复仇可用）。
-- ④ 新增保命层：血量跌破阈值推破釜沉舟/盾墙，两者互查对方 buff 避免同波连开。
-- 【10-04 修复“防战只会不停切状态”】：原姿态检测写死 GetShapeshiftForm()==2，魔改客户端
--   形态索引漂移/偶返 0 时每帧都判“不在防御姿态”→ 永远只推防御姿态、整条循环被卡死。
--   改为 IsInDefensiveStance()（按形态栏名称识别，标准索引 2 兜底）+ 防抖闩锁（推荐一次后
--   2.5 秒内不重推，其间放行去输出）+ CD 门控，并把姿态块下移到血性狂暴之后（对齐既定顺序）。
-- 【10-18 根因修复“防战还是不能用”】：09-13 引入的 usable() 写成 `IsUsableSpell(name) == 1`，
--   但本客户端 IsUsableSpell 返回布尔 usable,noMana（非 1/nil），`true == 1` 在 Lua 恒 false →
--   盾猛/毁灭/顺劈/英勇/复仇全部判为不可用 → 主技能永不推荐、每帧只落到 return StartAttack（平砍）。
--   改为对齐 BeastMastery f0d 范式：传 ID + 真值判断 + 读 noMana + type() 守卫。IsSpellInRange
--   的 ==1 不动（该 API 确实返回 1/0/nil）。
-- 未采纳（做成默认关开关或留给人）：命令怒吼无条件维持（团队 buff 归团长安排）；
--   震荡波（正面锥形击晕，控场时机敏感）；种族保命宏（在血<70% 时开，时机交给人）；
--   英勇/顺劈的“平砍剩余≤0.3秒”窗口（我们用捆绑宏，`!` 前缀重复排队无害，等效）。
-- 单体优先免费盾猛，首领用毁灭打击叠续破甲。
-- 群怪先建立范围仇恨，英勇/顺劈只在怒气有余量时排队。
-- 通用：怒气<20 先血性狂暴回怒（不占GCD）；强制防御姿态；
--       复仇触发（招架/躲闪/格挡）用 IsUsableSpell 问客户端
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    HeroicStrike    = 47450,  -- 英勇打击
    Cleave          = 47520,  -- 顺劈斩
    ShieldSlam      = 47488,  -- 盾牌猛击
    Revenge         = 57823,  -- 复仇
    Devastate       = 47498,  -- 毁灭打击
    ThunderClap     = 47502,  -- 雷霆一击
    Bloodrage       = 2687,   -- 血性狂暴
    Pummel          = 6552,   -- 拳击（打断技，防御姿态可用）
    PummelBoss1     = -755,   -- 拳击离目标打断宏（[@boss1] 直断维扎克斯灼热烈焰，不切当前目标）
    DefensiveStance = 71,     -- 防御姿态
    -- 09-13 新增（ID 均经解码交叉验证）
    ShieldBlock     = 2565,   -- 盾牌格挡：主动格挡值 buff，格挡后立即让复仇可用
    CommandingShout = 47440,  -- 命令怒吼（团队血上限 buff）
    LastStand       = 12978,  -- 破釜沉舟（实测 ID；标准库为 12975，若不准 IsSpellKnown 会挡住不会误推）
    ShieldWall      = 871,    -- 盾墙
    Shockwave       = 46968,  -- 震荡波（正面锥形击晕，默认关）
    SwordAndBoard   = 50227,  -- 剑盾猛攻：盾猛免怒
    ExposeArmor     = 8647,   -- 盗贼破甲与战士破甲同类
    GCD             = 61304,
    StartAttack     = 6603,
    -- 宏席位（负 ID）：捆绑英勇打击（单体）
    HSShieldSlam    = -471,
    HSRevenge       = -472,
    HSDevastate     = -473,
    -- 宏席位（负 ID）：捆绑顺劈斩（AOE）
    CLThunderClap   = -481,
    CLRevenge       = -482,
    CLShieldSlam    = -483,
}

-- ============================================================
-- 防御姿态检测（10-04 修复“只会不停切状态”）
-- 旧实现写死 GetShapeshiftForm()==2；魔改客户端形态索引可能漂移或偶返 0，导致每帧都
-- 判“不在防御姿态”→ 永远只推防御姿态、整条循环卡死。现按形态栏名称识别（索引兜底），
-- 配合下方防抖闩锁，绝不让姿态检测失效卡死输出。
-- ============================================================
local DEF_STANCE_NAMES = { ["防御姿态"] = true, ["Defensive Stance"] = true }
local STANCE_RETRY_SEC = 2.5   -- 姿态推荐防抖：推荐一次后这么久内不再重推
local stanceRecAt = 0          -- 上次推荐防御姿态的时刻（GetTime）

local function IsInDefensiveStance()
    local form = GetShapeshiftForm and GetShapeshiftForm() or 0
    -- 首选：读当前形态的名称判定（同德鲁伊/天赋识别惯例，名称比索引稳）
    if form > 0 and GetShapeshiftFormInfo then
        local name = GetShapeshiftFormInfo(form)
        if name then return DEF_STANCE_NAMES[name] and true or false end
    end
    -- 兜底一：form 读不出/为 0 时扫形态栏，找“防御姿态”项的 isActive
    if GetNumShapeshiftForms and GetShapeshiftFormInfo then
        for i = 1, GetNumShapeshiftForms() do
            local name, _, isActive = GetShapeshiftFormInfo(i)
            if name and DEF_STANCE_NAMES[name] then
                return isActive and true or false
            end
        end
    end
    -- 兜底二：名称都读不出时退回标准索引 2
    return form == 2
end

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local SUNDER_DEBUFFS = {58567, 7386, 25225}
local HEROIC_RAGE_RESERVE = 50
local CLEAVE_RAGE_RESERVE = 55

local function SunderMaintenance()
    if CS:GetDebuff("target", S.ExposeArmor) ~= 0 then return false, false end
    local stacks, remain = 0, 0
    for _, id in ipairs(SUNDER_DEBUFFS) do
        local duration, count = CS:GetDebuff("target", id)
        if count > stacks then stacks, remain = count, duration end
    end
    return stacks < 5, stacks >= 5 and remain >= 0 and remain <= 5
end

local function GetNextSpell()
    local win = Util.CastWindow()
    local hasTarget = UnitExists("target") and not UnitIsDeadOrGhost("target") and UnitCanAttack("player", "target")
    local gcdRemain = CS:GetSpellCD(S.GCD) or 0
    -- 未学技能一律 999：CS:GetSpellCD 对未学技能恒返 0（=就绪陷阱），
    -- 不先问 IsSpellKnown 会一路推荐玩家没有的技能
    local function cd(id)
        if not IsSpellKnown(id) then return 999 end
        return Util.CD(id, gcdRemain)
    end
    -- 可用性判定（10-18 根因修复：对齐 BeastMastery f0d 范式）：直接问客户端而不自己算怒气门槛。
    -- 旧实现 `IsUsableSpell(name) == 1` 是错的——本客户端 IsUsableSpell 返回布尔 usable,noMana（非
    -- 1/nil），`true == 1` 恒 false → 盾猛/毁灭/顺劈/英勇全部判为不可用 → 整条循环只推平砍（用户
    -- 实测“防战不能用”根因）。改真值判断 + 传 ID + 读 noMana + API 存在性守卫，与全工程可用循环
    -- （BeastMastery/Subtlety）同口径；剑盾猛攻(50227) 触发时盾猛不耗怒的免费窗口仍由客户端天然涵盖。
    local function usable(id)
        if type(IsUsableSpell) ~= "function" then return true end
        local isUsable, noMana = IsUsableSpell(id)
        if noMana and noMana ~= 0 then return false end
        if isUsable and isUsable ~= 0 then return true end
        if type(IsSpellKnown) == "function" and IsSpellKnown(id) then return false end
        return Util.SpellName(id) ~= nil
    end

    if not UnitAffectingCombat("player") or not hasTarget then
        return S.StartAttack
    end

    -- 强制防御姿态已下移到“血性狂暴”之后（对齐既定顺序：保命/回怒优先于姿态切换），
    -- 并改名称识别 + 防抖闩锁，详见下方 stance 块

    local rage = UnitPower("player", 1) or 0
    local hpPct = Util.HPPercent("player")
    local isBoss = APL:IsBossFight()
    -- 近战射程探针（盾牌猛击=近战技）：打断块门控防超距空推
    local inMeleeRange = hasTarget and (IsSpellInRange(Util.SpellName(S.ShieldSlam) or "盾牌猛击", "target") == 1)
    -- 09-13 注意：GetSpecConfig 是冒号方法（function LiuyueChrono:GetSpecConfig(key)），
    -- 若取函数引用后写 cfg("key")，"key" 会被当 self、真实 key 变 nil → 返回整张配置表，
    -- 结果是开关恒真、阈值变成表与数字比较直接报错。必须包一层闭包用冒号调。
    local function cfg(key) return LiuyueChrono:GetSpecConfig(key) end

    -- 保命层（09-13）：血量跌破阈值先推保命。两者互查对方 buff
    -- （盾墙开着不推破釜、破斧开着不推盾墙），避免同一波连着开掉两张底牌；
    -- 我们只做推荐不自动施放，按不按由玩家定
    if cfg("autoSurvival") then
        local thr = cfg("survivalThreshold") or 30
        if hpPct <= thr then
            -- 哨兵防御：buff 在但时长解析失败时按近满时长算（宁可不重复推保命，
            -- 也不能把已开的盾墙当成没开又推一次），故 fallback 取真实时长而非 0
            local wallRem = Util.Remain(CS:GetBuff("player", S.ShieldWall, "HELPFUL|PLAYER"), 12) or 0
            local standRem = Util.Remain(CS:GetBuff("player", S.LastStand, "HELPFUL|PLAYER"), 20) or 0
            -- 既定顺序：破釜在前（CD 短、只加血上限），盾墙在后（CD 长、减伤大）
            if standRem <= 0 and wallRem <= 0 and cd(S.LastStand) <= win and usable(S.LastStand) then
                return S.LastStand
            end
            if wallRem <= 0 and standRem <= 0 and cd(S.ShieldWall) <= win and usable(S.ShieldWall) then
                return S.ShieldWall
            end
        end
    end

    -- 自动打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打，
    -- 维扎克斯灼热烈焰按打断号轮流。防战常驻防御姿态、拳击原生可用（IsInDefensiveStance 门控：
    -- 万一不在防御姿态则让位下方切姿态块，防非防御姿态空推卡住）；cd() 内含 IsSpellKnown
    -- 守卫（未学恒999不误推）；拳击消耗10怒气、近战射程（inMeleeRange 门控防超距空推）
    if IsInDefensiveStance() and inMeleeRange and cfg("autoInterrupt") and rage >= 10 and cd(S.Pummel) <= win then
        -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
        local otSeat = APL:GetOffTargetKickSeat(isBoss)
        if otSeat then
            return otSeat
        end
        local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if not casting then
            casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        end
        if casting and (not notInterruptible) and APL:ShouldKick(casting, isBoss) then
            return S.Pummel
        end
    end

    -- 命令怒吼 buff 维持（09-13，默认关）：团队血上限 buff 通常由团长
    -- 统一安排，擅自覆盖可能与指挥冲突；默认无条件置顶维持
    if cfg("autoShout") then
        local shoutRem = Util.Remain(CS:GetBuff("player", S.CommandingShout, "HELPFUL|PLAYER"), 120) or 0
        if shoutRem <= 0 and cd(S.CommandingShout) <= win then
            return S.CommandingShout
        end
    end

    -- 血性狂暴：怒气<20 先回怒（不占GCD，按完下一下立刻是正经技能，不亏节奏）
    if rage < 20 and cd(S.Bloodrage) <= win then
        return S.Bloodrage
    end

    -- 强制防御姿态（10-04：名称识别 + 防抖闩锁，绝不卡死整条循环）：复仇只在防御姿态
    -- 能放，防战本该站在里面；但检测失效时每帧空推会让整条循环只剩“切姿态”（用户实测 bug），
    -- 故加 CD 门控 + 闩锁：推荐一次后 STANCE_RETRY_SEC 秒内不再重推，其间放行去输出。
    if IsInDefensiveStance() then
        stanceRecAt = 0   -- 已回到防御姿态，复位闩锁，下次离开可立即重推
    elseif cd(S.DefensiveStance) <= win and GetTime() - stanceRecAt >= STANCE_RETRY_SEC then
        stanceRecAt = GetTime()
        return S.DefensiveStance
    end

    -- 深防 v2.4：先兑现短暂的免怒盾猛，再回到常价格挡与仇恨优先级。
    local ssOK = cd(S.ShieldSlam) <= win and usable(S.ShieldSlam)
    if ssOK and inMeleeRange and CS:GetBuff("player", S.SwordAndBoard, "HELPFUL|PLAYER") ~= 0 then
        return S.ShieldSlam
    end

    -- 盾牌格挡可触发复仇。保命与紧急打断始终在上方。
    if cfg("autoShieldBlock") then
        local blockRem = Util.Remain(CS:GetBuff("player", S.ShieldBlock, "HELPFUL|PLAYER"), 10) or 0
        if blockRem <= 0 and cd(S.ShieldBlock) <= win and usable(S.ShieldBlock) then
            return S.ShieldBlock
        end
    end

    local revengeOK = cd(S.Revenge) <= win and usable(S.Revenge)
    local devastateOK = cd(S.Devastate) <= win and usable(S.Devastate)
    local aoeThreshold = cfg("aoeThreshold") or 2
    local intoAOE = not LiuyueChrono:IsForceSingle()
        and (LiuyueChrono:IsManualAOE() or (cfg("smartAOE") and APL:GetEnemyCount(8) >= aoeThreshold))

    local stackArmor, refreshArmor
    if devastateOK and inMeleeRange and isBoss and cfg("maintainSunder") ~= false and APL:IsTargetBossUnit() then
        local ttd = CS:GetTargetDeadTime()
        if not ttd or ttd <= 0 or ttd > 10 then
            stackArmor, refreshArmor = SunderMaintenance()
        end
    end

    if intoAOE then
        local queue = rage >= CLEAVE_RAGE_RESERVE and cd(S.Cleave) <= win
            and usable(S.Cleave) and not IsCurrentSpell(S.Cleave)
        if cfg("autoThunderClap") ~= false and cd(S.ThunderClap) <= win and usable(S.ThunderClap) then
            return queue and inMeleeRange and S.CLThunderClap or S.ThunderClap
        end
        if cfg("autoShockwave") and cd(S.Shockwave) <= win and usable(S.Shockwave) then
            return S.Shockwave
        end
        if refreshArmor then return S.Devastate end
        if revengeOK then return queue and S.CLRevenge or S.Revenge end
        if ssOK then return queue and S.CLShieldSlam or S.ShieldSlam end
        if devastateOK then return S.Devastate end
        if queue then return S.Cleave end
        return S.StartAttack
    end

    local queue = rage >= HEROIC_RAGE_RESERVE and cd(S.HeroicStrike) <= win
        and usable(S.HeroicStrike) and not IsCurrentSpell(S.HeroicStrike)
    if refreshArmor then return queue and S.HSDevastate or S.Devastate end
    if ssOK then return queue and S.HSShieldSlam or S.ShieldSlam end
    if stackArmor then return queue and S.HSDevastate or S.Devastate end
    if revengeOK then return queue and S.HSRevenge or S.Revenge end
    if devastateOK then return queue and S.HSDevastate or S.Devastate end
    if queue then return S.HeroicStrike end
    return S.StartAttack
end

-- ============================================================
-- 防战专精动作席位表（按专精独立组表）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1
-- ============================================================
local PROT_ACTIONS = {
    -- 捆绑英勇打击宏（单体，全是瞬发主技能在前，`!`防止取消已排上的那次）
    {-471, "macro", "/cast 盾牌猛击\n/cast !英勇打击"},
    {-472, "macro", "/cast 复仇\n/cast !英勇打击"},
    {-473, "macro", "/cast 毁灭打击\n/cast !英勇打击"},
    -- 捆绑顺劈斩宏（AOE）
    {-481, "macro", "/cast 雷霆一击\n/cast !顺劈斩"},
    {-482, "macro", "/cast 复仇\n/cast !顺劈斩"},
    {-483, "macro", "/cast 盾牌猛击\n/cast !顺劈斩"},
    -- 主技能本体，留怒时不附带下一次平砍技能。
    {47488, "spell", "盾牌猛击"},
    {57823, "spell", "复仇"},
    {47498, "spell", "毁灭打击"},
    {47502, "spell", "雷霆一击"},
    {47450, "spell", "英勇打击"},
    {47520, "spell", "顺劈斩"},
    {2687,  "spell", "血性狂暴"},
    {71,    "spell", "防御姿态"},
    {6552,  "spell", "拳击"},
    {-755,  "macro", "#showtooltip 拳击\n/cast [@boss1] 拳击"},   -- 离目标打断（boss1..5 + focus，APL:GetOffTargetKickSeat 按令牌选席位）
    {-756,  "macro", "#showtooltip 拳击\n/cast [@boss2] 拳击"},
    {-757,  "macro", "#showtooltip 拳击\n/cast [@boss3] 拳击"},
    {-758,  "macro", "#showtooltip 拳击\n/cast [@boss4] 拳击"},
    {-759,  "macro", "#showtooltip 拳击\n/cast [@boss5] 拳击"},
    {-760,  "macro", "#showtooltip 拳击\n/cast [@focus] 拳击"},
    {-762,  "macro", "#showtooltip 拳击\n/target 维扎克斯将军\n/cast 拳击\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
    -- 09-13 新增席位：盾挡维持 / 保命双底牌 / 命令怒吼 / 震荡波
    {2565,  "spell", "盾牌格挡"},
    {12978, "spell", "破釜沉舟"},
    {871,   "spell", "盾墙"},
    {47440, "spell", "命令怒吼"},
    {46968, "spell", "震荡波"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("protection_warrior", {
    meta = {
        class = "WARRIOR", tab = 3, order = 3, label = "防战",
        keyTalents = {
            -- 震荡波(51点天赋)、盾牌猛击(31点天赋)
            { tab = 3, spellID = 46968, name = "震荡波" },
            { tab = 3, spellID = 47488, name = "盾牌猛击" },
        },
    },
    ActionEntries = PROT_ACTIONS,
    name = "小六月（战士-防御）",

    GetDefaultConfig = function()
        return {
            smartAOE = true,
            aoeThreshold = 2,
            autoInterrupt = true,
            autoShieldBlock = true,
            autoSurvival = true,
            survivalThreshold = 30,
            autoShout = false,
            autoShockwave = false,
            autoThunderClap = true,
            maintainSunder = true,
        }
    end,

    GetOptions = function()
        return {
            protWarriorHeader = {
                type = "header",
                name = "【防战专精设置】",
                order = 1,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "达到目标数阈值自动切换AOE优先级（优先雷霆一击，怒气充足时捆绑顺劈斩）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该目标数时切换AOE优先级（默认2）",
                min = 2, max = 5, step = 1,
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            autoShieldBlock = {
                type = "toggle",
                name = "自动盾牌格挡",
                desc = "格挡buff断了且CD好就补：盾挡不占盾猛CD，格挡后立即让复仇可用",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoShieldBlock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoShieldBlock", v) end,
            },
            autoSurvival = {
                type = "toggle",
                name = "低血保命推荐",
                desc = "血量跌破阈值时推荐破釜沉舟/盾墙（只推荐不自动施放，两者互查对方buff避免同波连开）",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoSurvival") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSurvival", v) end,
            },
            survivalThreshold = {
                type = "range",
                name = "保命血量阈值",
                desc = "自身血量低于该百分比才推保命技能（默认30）",
                min = 10, max = 60, step = 5,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("survivalThreshold") or 30 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("survivalThreshold", v) end,
            },
            autoShout = {
                type = "toggle",
                name = "维持命令怒吼",
                desc = "默认关：团队血上限buff通常由团长统一安排，擅自覆盖可能与指挥冲突",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoShout") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoShout", v) end,
            },
            autoShockwave = {
                type = "toggle",
                name = "AOE时推震荡波",
                desc = "默认关：正面锥形击晕，控场时机交给人；开启后仅在AOE已成立时推",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("autoShockwave") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoShockwave", v) end,
            },
            autoThunderClap = {
                type = "toggle",
                name = "AOE时推雷霆一击",
                desc = "多目标时优先用雷霆一击建立范围仇恨。",
                order = 8.1,
                get = function() return LiuyueChrono:GetSpecConfig("autoThunderClap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoThunderClap", v) end,
            },
            maintainSunder = {
                type = "toggle",
                name = "维持首领破甲",
                desc = "用毁灭打击为首领叠五层破甲，并在剩余五秒内续层。盗贼破甲生效时跳过维护。",
                order = 8.2,
                get = function() return LiuyueChrono:GetSpecConfig("maintainSunder") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("maintainSunder", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断（拳击）",
                desc = "目标读条时自动推荐拳击打断（防御姿态原生可用）：非Boss战打断所有可打断施法，Boss战仅打断白名单关键法术；维扎克斯「灼热烈焰」按界面打断选择器轮流。需≥10怒气、近战射程",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
