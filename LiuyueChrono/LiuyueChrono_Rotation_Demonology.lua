-- ============================================================
-- 恶魔术输出循环
-- 种子按不同伤害目标识别群攻，变形后按实际距离选冲锋或光环。
-- 焦点与鼠标指向偷灭杀、Boss战自动爆发
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local Dots = LiuyueChrono.WarlockDots
local PM = LiuyueChrono.PotionManager

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    ShadowBolt     = 47809,  -- 暗影箭
    ShadowBoltR1   = 686,    -- 暗影箭(等级 1)（偷灭杀用）
    Incinerate     = 47838,  -- 烧尽
    SoulFire       = 47825,  -- 灵魂之火
    Corruption     = 47813,  -- 腐蚀术
    Immolate       = 47811,  -- 献祭
    Seed           = 47836,  -- 腐蚀之种
    SeedDamage     = 47834,  -- 种子伤害判定 ID
    Shadowflame    = 61290,  -- 暗影烈焰
    Metamorphosis  = 47241,  -- 恶魔变形
    Empowerment    = 47193,  -- 恶魔增效
    CurseOfDoom    = 47867,  -- 厄运诅咒
    FelCharge      = 54785,  -- 恶魔冲锋
    SummonGuard    = 30146,  -- 召唤恶魔卫士
    FelArmor       = 47893,  -- 邪甲术
    ImmolationAura = 50589,  -- 献祭光环
    LifeTap        = 57946,  -- 生命分流
    GCD            = 61304,
    StartAttack    = 6603,
    -- 宏席位（焦点/指向系）
    FocusCorrMacro = -47813, -- 焦点腐蚀术
    FocusImmMacro  = -47811, -- 焦点献祭
    FocusSBMacro   = -47809, -- 焦点暗影箭（偷灭杀）
    MouseSB1Macro  = 999006, -- 鼠标指向1级暗影箭（偷灭杀）
    ShadowBoltGlovesMacro = -54785, -- 暗影箭+工程手套宏（手套卡CD：读暗影箭顺带用手套）
}

local B = {
    LifeTapBuff    = 63321,  -- 生命分流 buff（雕文向）
    MoltenCore     = 71165,  -- 熔火之心
    Decimation     = 63167,  -- 灭杀
    DemonicPact    = 47240,  -- 恶魔契约（团法伤 buff；buff 按名称匹配，1-5级均命中）
}

-- 生命分流雕文 spellID（GetGlyphSocketInfo 第4返回值）
local GLYPH_LIFETAP = 63320

-- 雕文探测（与毁灭术同型）：buff 恒不存在时无法反推是无雕文还是 buff 断档，
-- 须查雕文槽区分「有雕文无 buff → 立刻分流」与「无雕文 → 蓝量阈值兜底」
local hasLifeTapGlyph = nil
local lastGlyphCheck = 0
local function HasLifeTapGlyph()
    if hasLifeTapGlyph == true then return true end
    local now = GetTime()
    if hasLifeTapGlyph == false and now - lastGlyphCheck < 5 then
        return false
    end
    lastGlyphCheck = now
    if GetGlyphSocketInfo then
        for i = 1, 6 do
            local ok, enabled, _, _, glyphSpell = pcall(GetGlyphSocketInfo, i)
            if ok and enabled and glyphSpell == GLYPH_LIFETAP then
                hasLifeTapGlyph = true
                return true
            end
        end
    end
    hasLifeTapGlyph = false
    return false
end

-- 禁止冲锋的 BOSS 名单（法阵传回已移除，2026-10-14）
local ChargeBlacklist = {
    ["奥"] = true,
    ["拉格纳罗斯"] = true,
    ["加顿男爵"] = true,
    ["塔迪乌斯"] = true,
    ["鱼斯拉"] = true,
    ["萨菲隆"] = true,
    ["辛达苟萨"] = true,
    ["奥妮克希亚"] = true,
    ["科隆加恩"] = true,
    -- 09-24 补全：以下 Boss 冲锋易出事故
    ["菲米斯"] = true,
    ["高阶术士奥蕾塞丝"] = true,
    ["萨洛拉丝女王"] = true,
    ["基尔加丹"] = true,
}

-- ============================================================
-- 辅助函数（通用判定见 Util 公共工具层）
-- ============================================================
-- 10 码内（暗影烈焰/献祭光环射程）
local function IsShortRange()
    if not UnitExists("target") then return false end
    return CheckInteractDistance("target", 3) and true or false
end

-- 恶魔冲锋可冲锋范围判定（冲锋 8-25 码）：技能自身射程判 25 码上限，
-- 10 码交互距离排除贴脸（部分客户端 IsSpellInRange 对最小射程不可靠，偏保守）
local function IsFelChargeRange()
    if not UnitExists("target") then return false end
    if IsSpellInRange(Util.SpellName(S.FelCharge) or "恶魔冲锋", "target") ~= 1 then return false end
    return not CheckInteractDistance("target", 3)
end

-- 天赋习得判定（项目统一口径：IsPlayerSpell 先行，落空回落 IsSpellKnown；
-- 该客户端 GetTalentInfo rank 恒 0 不可用）。未点出的天赋技能
-- GetSpellCooldown 恒返 0，推荐前必须先过天赋门控，否则永远占用按钮（08-27）
local function IsKnown(spellID)
    if IsPlayerSpell and IsPlayerSpell(spellID) then return true end
    if IsSpellKnown and IsSpellKnown(spellID) then return true end
    return false
end

-- ============================================================
-- 一次爆炸只计算真正受到伤害的不同单位。换目标、脱战或爆炸中断后清空。
local seedHits, seedCount, seedAt, seedUntil, seedTarget = {}, 0, -1, 0, nil
local function ResetSeed()
    for guid in pairs(seedHits) do seedHits[guid] = nil end
    seedCount, seedAt, seedUntil, seedTarget = 0, -1, 0, nil
end
local Manager = CreateFrame("Frame")
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:RegisterEvent("PLAYER_TARGET_CHANGED")
Manager:SetScript("OnEvent", function(_, evt)
    if evt ~= "COMBAT_LOG_EVENT_UNFILTERED" then
        if seedTarget then ResetSeed() end
        return
    end
    if not LiuyueChrono:IsSpecListening("demonology") then return end
    local ok, stamp, sub, _, src, _, _, _, dest, _, _, _, spell, _, _, damage = pcall(CombatLogGetCurrentEventInfo)
    if not ok or (spell ~= S.SeedDamage and spell ~= S.ShadowBolt and spell ~= S.Corruption)
        or not src or src ~= UnitGUID("player") then return end
    if sub == "SPELL_CAST_SUCCESS" and spell ~= S.SeedDamage then
        ResetSeed()
    elseif sub == "SPELL_DAMAGE" and spell == S.SeedDamage and dest and type(damage) == "number" and damage > 0 then
        local current = UnitGUID("target")
        if not current or not UnitAffectingCombat("player") then return end
        local at = stamp or GetTime()
        if current ~= seedTarget or at - seedAt > 0.15 or at < seedAt then
            ResetSeed()
            seedTarget, seedAt = current, at
        end
        if not seedHits[dest] then
            seedHits[dest] = true
            seedCount = seedCount + 1
            if seedCount == 3 then seedUntil = GetTime() + 4 end
        end
    end
end)

-- ============================================================
-- 运行时状态
-- ============================================================
local lastImmCastTime = 0    -- 上次献祭读条结束时间（防重复献祭）
local lastSB1CastTime = 0    -- 上次1级暗影箭时间（防重复骗灭杀）
local combatStartTime = nil  -- 战斗计时起点（脱战重置；PM:CheckCombatPotion 需要 combatTime 参数）

-- ============================================================
-- 输出循环
-- ============================================================
local function GetNextSpell()
    local CastWindow = Util.CastWindow()
    local isCombat = UnitAffectingCombat("player")
    local isMoving = GetUnitSpeed("player") > 0
    local manaPercent = Util.ManaPercent()
    local playerHP = Util.HPPercent("player")
    local GCD = CS:GetSpellCD(S.GCD) or 0
    local now = GetTime()
    local targetDeadTime = Util.TargetDeadTime()
    local isBoss = APL:IsBossFight()

    -- 战斗计时（进战首次记录起点，脱战重置；供 PM:CheckCombatPotion 锚定变身窗口喝药）
    if isCombat then
        if not combatStartTime then combatStartTime = now end
    else
        combatStartTime = nil
    end
    local combatTime = combatStartTime and (now - combatStartTime) or 0

    local smartAOE = LiuyueChrono:GetSpecConfig("smartAOE")
    local autoMetaUtility = LiuyueChrono:GetSpecConfig("autoMetaUtility")
    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst")
    -- 爆发天赋门控：没点恶魔增效/恶魔变形时不推荐（旧版只看 CD，
    -- 未学习技能 CD 恒为 0 → 恶魔增效每波 Boss 都被白推，08-27 用户反馈）
    local hasMeta = IsKnown(S.Metamorphosis)
    local hasEmpower = IsKnown(S.Empowerment)
    local smartDecimation = LiuyueChrono:GetSpecConfig("smartDecimation")
    local focusDot = LiuyueChrono:GetSpecConfig("focusDot")
    local pactRefreshTap = LiuyueChrono:GetSpecConfig("pactRefreshTap")
    local lifeTapThreshold = LiuyueChrono:GetSpecConfig("lifeTapThreshold") or 15

    -- 施法中调整 GCD（读条剩余时间计入公共冷却）
    local castingSpellName, _, _, _, _, _, _, _, castingSpellID = UnitCastingInfo("player")
    if castingSpellName then
        GCD = Util.GCDCover(GCD)
    end

    local hasFocus = UnitExists("focus") and UnitCanAttack("player", "focus")
        and not UnitIsDead("focus") and UnitGUID("focus") ~= UnitGUID("target")

    -- 生命分流 buff（雕文向：只有带生命分流雕文才有 63321 buff，无雕文号
    -- 施放后无任何 buff；按 hasLtBuff 区分：buff 在→按时长补；永无 buff→
    -- 降级为纯蓝量阈值判断，否则按时长补的判断永远命中→一直推荐分流）
    local ltRaw = CS:GetBuff("player", B.LifeTapBuff)
    local hasLtBuff = (ltRaw > 0 or ltRaw == -1)
    local hasLtGlyph = hasLtBuff or HasLifeTapGlyph()
    local LTDur = hasLtBuff and ((ltRaw > 0) and math.max(0, ltRaw - GCD) or 999) or 0

    -- 恶魔契约临期判定：契约数值是"触发暴击那一瞬间自身法伤"的快照，
    -- 临到期窗口先补分流雕文加成，让刷新契约的那发暴击吃峰值法伤（团队收益拉满）。
    -- -1（buff 在但时间未知）不触发窗口，宁可漏不瞎补（哨兵口径同其他地方）
    local pactRaw = CS:GetBuff("player", B.DemonicPact, "HELPFUL")
    local pactEnding = pactRaw > 0 and pactRaw <= 6

    local CorrDur = math.max(0, Util.Remain(CS:GetDebuffMine("target", S.Corruption), 18) - GCD)
    local ImmDur = math.max(0, Util.Remain(CS:GetDebuffMine("target", S.Immolate), 15) - GCD)

    local MetaCD = Util.CD(S.Metamorphosis, GCD)
    local MetaBuffDur = math.max(0, Util.Remain(CS:GetBuff("player", S.Metamorphosis, "HELPFUL|PLAYER"), 30) - GCD)
    local EmpowermentCD = Util.CD(S.Empowerment, GCD)
    local CoDCD = Util.CD(S.CurseOfDoom, GCD)
    local SFflameCD = Util.CD(S.Shadowflame, GCD)
    local isSFRange = IsShortRange()
    local ChargeCD = Util.CD(S.FelCharge, GCD)
    local AuraCD = Util.CD(S.ImmolationAura, GCD)
    -- 工程手套卡CD：绑暗影箭宏（见 -54785 席位），手套就绪时暗影箭改走手套宏；
    -- 无使用效果的手套 GetGlovesCD 返 999 天然不命中
    local gloveCD = CS:GetGlovesCD()
    local _, MoltenCoreCount = CS:GetBuff("player", B.MoltenCore, "HELPFUL|PLAYER")
    MoltenCoreCount = MoltenCoreCount or 0
    local decimationRaw = Util.Remain(CS:GetBuff("player", B.Decimation, "HELPFUL|PLAYER"), 8)
    local hasDecimation = (math.max(0, decimationRaw - GCD) > 0)
    local DecimationSoon = false
    local ImmCT = (select(4, GetSpellInfo(S.Immolate)) or 2000) / 1000

    -- 读条预判（献祭防重复/1级暗影箭骗灭杀/消耗熔火之心计数）
    if castingSpellName == Util.SpellName(S.Immolate) and not Dots.IsSecondaryImmolate() then
        ImmDur = 15
        lastImmCastTime = now + ImmCT
    elseif castingSpellName == Util.SpellName(S.ShadowBolt) then
        isCombat = true
        if castingSpellID == S.ShadowBoltR1 then
            lastSB1CastTime = now
            DecimationSoon = true
        end
    elseif castingSpellName == Util.SpellName(S.SoulFire) or castingSpellName == Util.SpellName(S.Incinerate) then
        if MoltenCoreCount > 0 then
            MoltenCoreCount = MoltenCoreCount - 1
        end
    end

    if (now - lastImmCastTime) < 0.3 then
        ImmDur = 15
    else
        lastImmCastTime = 0
    end
    if (now - lastSB1CastTime) > 3 then
        DecimationSoon = false
        lastSB1CastTime = 0
    end

    -- 非战斗
    if not isCombat or not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
        if not isCombat and not IsMounted() and (not UnitExists("pet") or UnitIsDead("pet")) then
            return S.SummonGuard
        end
        local felArmorRaw = Util.Remain(CS:GetBuff("player", S.FelArmor, "HELPFUL|PLAYER"), 999)
        if felArmorRaw < 300 and not (LiuyueChrono.Preparation and LiuyueChrono.Preparation:OtherArmor(true)) then
            return S.FelArmor
        end
        if (hasLtGlyph and (not hasLtBuff or LTDur <= 5)) or manaPercent <= 85 then
            return S.LifeTap
        end
        return S.ShadowBolt
    end

    -- 移动优先技能
    if isMoving then
        if SFflameCD <= CastWindow and isSFRange then
            return S.Shadowflame
        end
        if playerHP > 50 and ((hasLtBuff and LTDur <= 6) or manaPercent <= math.min(75, lifeTapThreshold + 20))
            and targetDeadTime > 5 then
            return S.LifeTap
        end
    end

    -- 分流（有雕文无 buff → 第一时间补，与毁灭术起手分流同口径；无雕文降级蓝量阈值）
    if ((hasLtGlyph and (not hasLtBuff or LTDur <= 3)) or manaPercent <= lifeTapThreshold)
        and (targetDeadTime > 10 or targetDeadTime == 0) then
        return S.LifeTap
    end

    -- 以真实距离为准，原地变身和走进近战范围也能接光环。法阵仍手动。
    if autoMetaUtility and MetaBuffDur > 0 and Util.SceneBurstOK() then
        if isSFRange and AuraCD <= CastWindow and IsKnown(S.ImmolationAura)
            and not APL:IsAOEIgnoredUnit("target")
            and (MetaBuffDur<=16 or not LiuyueChrono.RaidMechanics
                or not LiuyueChrono.RaidMechanics.PairHold(7,10,10)) then return S.ImmolationAura end
        if not isSFRange and not ChargeBlacklist[UnitName("target")]
            and ChargeCD <= CastWindow and IsFelChargeRange() then return S.FelCharge end
    end

    -- 爆发（恶魔变形/恶魔增效均须已点出对应天赋，见上方 hasMeta/hasEmpower 门控；
    -- 场景门控：基尔加丹起始小怪期延后，见 Util.SceneBurstOK）
    if autoBurst and isBoss and Util.SceneBurstOK() then
        if hasMeta and MetaCD <= CastWindow and (targetDeadTime > 30 or targetDeadTime == 0 or not targetDeadTime) and not isMoving then
            -- 战斗药水已从变身宏剥离（去硬编码 /use 速度药水），改由下方 PM:CheckCombatPotion 统一调度
            return S.Metamorphosis
        end
        if hasEmpower and EmpowermentCD <= CastWindow then
            return S.Empowerment
        end
    end

    -- ============ 战斗中药水（PM 统一调度，锚定恶魔变形爆发窗口）============
    -- 变身宏不再硬编码 /use 速度药水：改由 PM 按用户全局 combatPotion 选择推药水席位（-205/-219/-221/-222，
    -- 挂 RotationButton 公共席位区）。把变身映射到 PM 的"暗影之舞"抽象：变身 CD≤3 秒将好 或 变身 buff 激活中即喝，
    -- 让第二瓶战斗药水贴着变身爆发窗口喝（PM 内部含真实CD硬门控+背包消耗闩+Boss血≤15%紧急喝，fail-safe）。
    if PM and isBoss then
        local combatPotionSeat = PM:CheckCombatPotion({
            potionType = LiuyueChrono:GetConfig("combatPotion"),
            inBossFight = isBoss,
            combatTime = combatTime,
            ShadowDanceCD = MetaCD,
            ShadowDanceDur = MetaBuffDur,
            ShadowDanceAllowed = autoBurst and hasMeta,
            HpPct = Util.HPPercent("target"),
            executePct = 25,   -- 恶魔术斩杀锚(<=25%吸取灵魂增伤)：进斩杀喝/长战斗留药等斩杀/短战斗跟变身爆发
        })
        if combatPotionSeat then return combatPotionSeat end
    end

    -- AOE
    local smartSeed = smartAOE and now < seedUntil and seedTarget == UnitGUID("target")
        and not APL:IsAOEIgnoredUnit("target")
    if (LiuyueChrono:IsManualAOE() or smartSeed) and not LiuyueChrono:IsForceSingle() and not isMoving then
        return S.Seed
    end

    -- 主目标DOT
    if CorrDur <= CastWindow and targetDeadTime > 10 and Dots.Direct("demonology", S.Corruption, "target") then
        return S.Corruption
    end
    if ImmDur + 0.05 < ImmCT and not isMoving and targetDeadTime > 10
        and Dots.Direct("demonology", S.Immolate, "target") then
        return S.Immolate
    end
    -- 厄运诅咒（60s爆炸，阈值70：厄运爆炸后仍留 10s 缓冲；数据源已修复，预估可靠）
    -- MetaCD > 11（09-24 定稿）：变身 11 秒内将好时不放厄运，把这个 GCD 留给变身爆发
    if isBoss and targetDeadTime > 70 and CoDCD <= CastWindow and MetaCD > 11 then
        return S.CurseOfDoom
    end

    -- 多目标&偷灭杀
    local targetHPPercent = Util.HPPercent("target")
    if hasFocus then
        local fhp = Util.HPPercent("focus")
        if smartDecimation and not isMoving and UnitAffectingCombat("focus") and not APL:IsDotIgnoredUnit("focus")
            and targetHPPercent > 35 and not hasDecimation and not DecimationSoon and fhp <= 35 and IsSpellInRange(Util.SpellName(S.ShadowBolt) or "暗影箭", "focus") == 1 then
            return S.FocusSBMacro
        end
    end
    if smartDecimation and not isMoving and UnitAffectingCombat("mouseover") and not APL:IsDotIgnoredUnit("mouseover")
        and targetHPPercent > 35 and not hasDecimation and not DecimationSoon and UnitExists("mouseover") and UnitCanAttack("player", "mouseover") and not UnitIsDead("mouseover")
        and UnitGUID("mouseover") ~= UnitGUID("target") then
        local mhp = Util.HPPercent("mouseover")
        if mhp <= 35 and IsSpellInRange(Util.SpellName(S.ShadowBolt) or "暗影箭", "mouseover") == 1 then
            return S.MouseSB1Macro
        end
    end

    -- 契约窗口补分流：契约临期且身上无雕文加成时先补一发生命分流，紧接着走下方
    -- 直伤技能，让刷新契约的暴击吃雕文"精神×30%"峰值法伤。必须排在焦点补DOT/
    -- 偷灭杀之后：那些法术会消耗掉雕文 buff，峰值要留给能暴击的直伤；
    -- 分流是瞬发，移动中同样成立。分流扣血约15%，血量门槛保守取45%
    if pactRefreshTap and pactEnding and not hasLtBuff
    and playerHP > 45 and manaPercent <= 95 and targetDeadTime > 8 then
        return S.LifeTap
    end

    -- 灭杀触发后灵魂火
    if hasDecimation and not isMoving and Dots.Direct("demonology", S.SoulFire, "target") then
        return S.SoulFire
    end

    if MoltenCoreCount > 0 and not isMoving and Dots.Direct("demonology", S.Incinerate, "target") then
        return S.Incinerate
    end

    -- 暗影箭兜底（手套就绪时走手套宏：宏内 /use 10 卡CD顺带使用）
    if targetDeadTime > 5 and not hasDecimation then
        local dot = Dots.Secondary("demonology", GCD, isMoving, castingSpellName, focusDot, true)
        if dot then return dot end
    end
    if not isMoving and Dots.Direct("demonology", S.ShadowBolt, "target") then
        return (gloveCD <= CastWindow) and S.ShadowBoltGlovesMacro or S.ShadowBolt
    end
    return -761
end

-- ============================================================
-- 恶魔术专精动作席位表（索引从公共席位之后开始）
-- ============================================================
local DEMONOLOGY_ACTIONS = {
    {47809, "macro", "/startattack\n/cast 暗影箭\n/petattack [combat]"},
    {-54785, "macro", "/startattack\n/use 10\n/cast 暗影箭\n/petattack [combat]"},
    {47838, "macro", "/startattack\n/cast 烧尽\n/petattack [combat]"},
    {47825, "macro", "/startattack\n/cast 灵魂之火\n/petattack [combat]"},
    {47813, "macro", "/startattack\n/cast 腐蚀术\n/petattack [combat]"},
    {47811, "macro", "/startattack\n/cast 献祭\n/petattack [combat]"},
    {47836, "macro", "/startattack\n/cast 腐蚀之种\n/petattack [combat]"},
    {61290, "macro", "/startattack\n/cast 暗影烈焰\n/petattack [combat]"},
    -- 变身宏已去硬编码 /use 速度药水：战斗药水改由 PM:CheckCombatPotion 按用户 combatPotion 选择单独推席位
    {47241, "macro", "/startattack\n/cqs\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/use 10\n/use 13\n/use 14\n/cast 恶魔变形\n/cqs"},
    {50589, "macro", "/startattack\n/cast 献祭光环\n/use 通用热力工程炸药\n/use [@player] 萨隆邪铁炸弹"},
    {47193, "macro", "/startattack\n/cast 恶魔增效"},
    {57946, "macro", "/startattack\n/cast 生命分流"},
    {47867, "macro", "/startattack\n/cast 厄运诅咒"},
    {54785, "macro", "/startattack\n/cast 恶魔冲锋"},
    {30146, "macro", "/startattack\n/cast 召唤恶魔卫士"},
    {47893, "macro", "/startattack\n/cast 邪甲术"},
    {-47813, "macro", "/startattack\n/cast [@focus] 腐蚀术"},
    {-47811, "macro", "/startattack\n/cast [@focus] 献祭"},
    {-47809, "macro", "/startattack\n/cast [@focus] 暗影箭"},
    {999006, "macro", "/startattack\n/cast [@mouseover] 暗影箭(等级 1)"},
}

-- ============================================================
-- 宠物技能链注入：让宠物释放特有技能而非仅普攻
-- 给含 /petattack 的伤害宏追加
-- 宠物技能指令。/cast [@pettarget,exists] 火焰箭 强制小鬼对宠物目标补一发火焰箭；
-- /petautocaston 开启主要伤害宠物自动施放，覆盖 小鬼(火焰箭)/虚空行者(折磨)/
-- 魅魔(剧痛鞭笞)/恶魔卫士(顺劈斩)；宠物没有的技能该指令静默无效、无害。
-- 变身/爆发/焦点宏不含 /petattack，不被追加；petStance=被动/跟随时中央已将 /petattack 改写为
-- /petpassive|/petfollow，宠物不获取目标，上述指令因 [@pettarget,exists] 不成立自然失效。
-- ============================================================
local WARLOCK_PET_ABILITY = "\n/cast [@pettarget,exists] 火焰箭\n/petautocaston 火焰箭\n/petautocaston 折磨\n/petautocaston 剧痛鞭笞\n/petautocaston 顺劈斩"
for _, a in ipairs(DEMONOLOGY_ACTIONS) do
    if a[2] == "macro" and type(a[3]) == "string" and a[3]:find("/petattack", 1, true) then
        a[3] = a[3] .. WARLOCK_PET_ABILITY
    end
end

-- ============================================================
-- 注册
-- ============================================================
Dots.AddActions(DEMONOLOGY_ACTIONS)
LiuyueChrono:RegisterRotation("demonology", {
    meta = {
        class = "WARLOCK", tab = 2, order = 2, label = "恶魔术",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 恶魔守卫(41点天赋解锁技能)、恶魔变形(51点天赋)
            { tab = 2, spellID = 30146, name = "恶魔守卫" },
            { tab = 2, spellID = 47241, name = "恶魔变形" },
        },
    },
    ActionEntries = DEMONOLOGY_ACTIONS,
    name = "小六月（术士-恶魔）",

    GetDefaultConfig = function()
        return {
            smartAOE = true,
            autoMetaUtility = true,
            autoBurst = true,
            smartDecimation = true,
            focusDot = true,
            pactRefreshTap = true,
            lifeTapThreshold = 15,
            petStance = "smart",   -- 宠物姿态：智能(默认)/主动/被动/跟随/手动
        }
    end,

    GetOptions = function()
        return {
            warlockBossDots = Dots.Option(),
            demoHeader = {
                type = "header",
                name = "【恶魔术专精设置】",
                order = 1,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "同一波种子爆炸实际伤害至少三个不同目标后继续群攻，换目标或脱战时重置",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            autoMetaUtility = {
                type = "toggle",
                name = "变形自动冲锋",
                desc = "变形后近身直接使用献祭光环，远处按允许的目标冲锋。法阵由玩家控制。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoMetaUtility") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoMetaUtility", v) end,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "Boss战自动恶魔变形（变身爆发宏捆绑种族/手套/饰品，药水跟随全局「战斗中药水」设置）+恶魔增效；工程手套另绑暗影箭宏卡CD",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            smartDecimation = {
                type = "toggle",
                name = "智能偷灭杀",
                desc = "主目标>35%血时用焦点/鼠标指向1级暗影箭偷副目标灭杀",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("smartDecimation") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartDecimation", v) end,
            },
            focusDot = {
                type = "toggle",
                name = "焦点补献祭+腐蚀",
                desc = "给射程内已交战的敌对焦点补腐蚀术和献祭。移动时只补腐蚀术。关闭自动转火仍生效，强制单体时暂停。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("focusDot") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("focusDot", v) end,
            },
            lifeTapThreshold = {
                type = "range",
                name = "生命分流蓝量阈值",
                desc = "战斗中蓝量低于该百分比且无分流雕文 buff 时自动分流（默认15）",
                min = 0, max = 50, step = 5,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("lifeTapThreshold") or 15 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("lifeTapThreshold", v) end,
            },
            pactRefreshTap = {
                type = "toggle",
                name = "契约窗口补分流",
                desc = "恶魔契约临期(≤6秒)且身上无分流雕文加成时先补生命分流，让刷新契约的那发暴击吃上精神×30%峰值法伤，团队快照收益最大化（需生命分流雕文）",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("pactRefreshTap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("pactRefreshTap", v) end,
            },
            hPet = { type = "header", name = "— 宠物 —", order = 9 },
            petStance = {
                type = "select",
                name = "宠物姿态",
                desc = "智能（默认）：完全不改写输出宏，宠物指令按循环原样执行（宝宝随猎人正常攻击、自动放技能），即宠物控制器加入前的原始行为，最省心也最安全；主动：宠物（恶魔卫士/小鬼等）随猎人攻击而攻击（点击不立即扑目标）；被动：宠物不主动攻击（姿态设为被动，宏内 /petattack 改写为 /petpassive）；跟随：宠物跟随你不攻击；手动：插件完全不干预宠物（输出宏剥离全部 /petattack、/petautocast 等宠物指令），姿态与攻击全由你自己控制。被动/跟随只停自动攻击，恶魔增效等玩家技能照常。战斗中可点独立「宠物姿态」面板的智/主/被/跟/手按钮即时切换（面板可拖拽）；此处下拉修改脱战后生效",
                order = 10,
                width = "normal",
                values = { smart = "智能", aggressive = "主动", passive = "被动", follow = "跟随", manual = "手动" },
                sorting = { "smart", "aggressive", "passive", "follow", "manual" },
                get = function() return LiuyueChrono:GetSpecConfig("petStance") or "smart" end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("petStance", v)
                    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.RequestMacroReinject then
                        LiuyueChrono.RotationButton.RequestMacroReinject()
                    end
                end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
