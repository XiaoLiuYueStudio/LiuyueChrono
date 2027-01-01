-- ============================================================
-- 元素萨输出循环
-- 战前准备与战斗优先级分开。火元素由实际召唤确认，副目标火震不能抢它的攻击目标。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local PM = LiuyueChrono.PotionManager

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    FlameShock        = 49233,  -- 烈焰震击
    LavaBurst         = 60043,  -- 熔岩爆裂
    LightningBolt     = 49238,  -- 闪电箭
    ChainLightning    = 49271,  -- 闪电链
    FlametongueWeapon = 58790,  -- 火舌武器
    ElementalMastery  = 16166,  -- 元素掌握
    Volcano           = 1320276, -- 火山（元素系新终极天赋；地板技[@cursor]，40秒CD；09-29 目标位置变体-1321已删，客户端不支持地面技目标宏）
    FireNova          = 61657,  -- 火焰新星（AOE，需火系图腾在场，CD 10秒）
    FireElemental     = 2894,   -- 火元素图腾（终极爆发，召唤火元素宠物，CD 10分钟）
    FireElementalTrinket = 1275836, -- 职业饰品替换版火元素（时光服饰品；与2894二选一，CD两者都查、按名施放通用）
    SearingTotem      = 58704,  -- 灼热图腾（火系单体远程图腾；火元素不可用时>8码回退，type=spell 按名施放自动取最高等级）
    MagmaTotem        = 58734,
    TotemOfWrath      = 57722,
    Thunderstorm      = 59159,  -- 雷霆风暴（现免天赋普通技能；回蓝+AOE，插雕文57253不击退）
    Bloodlust         = 2825,   -- 嗜血（团队急速爆发，可选入爆发宏）
    WaterShield       = 57960,  -- 水之护盾
    WindShear         = 57994,  -- 风剪（打断）
    FrostShock        = 49236,  -- 冰霜震击（瞬发，丝血收尾用；标准 3.3.5 最高级 ID）
    CallOfElements    = 66842,  -- 元素的召唤
    GCD               = 61304,
    StartAttack       = 6603,
    -- 爆发宏席位（种族+饰品，负 ID 宏席位；-321 多带 /cast 嗜血）
    BurstMacro        = -320,
    BurstMacroLust    = -321,
    EngineeringGlove  = -322,  -- 工程手套独立席位（10-12 方案乙：从填充宏/爆发宏拆出，主循环带急速门推荐）
    -- 焦点/鼠标烈焰震击 multidot 宏席位（多目标保火震覆盖）
    FocusFlameShock     = -601,
    MouseoverFlameShock = -602,
}

-- 常用爆发 Buff ID（判断是否处于爆发期，爆发期不刷水盾）
local BURST_BUFF_IDS = {
    64701,  -- 元素掌握
    2825,   -- 嗜血
    32182,  -- 英勇
    26297,  -- 狂暴（巨魔）
    33697,  -- 血性狂怒（兽人）
    54758,  -- 工程加速手套
}

-- ============================================================
-- 辅助函数（通用判定见 Util 公共工具层）
-- ============================================================

local function Known(id)
    local skills = LiuyueChrono.RotationSkills
    if skills then
        local name = Util.SpellName(id)
        return name and skills.Learned(name, id)
    end
    return not IsSpellKnown or IsSpellKnown(id)
end

local CROWDCONTROL = { 9484, 9485, 10955, 118, 12824, 12825, 12826, 28271, 28272, 710, 18647, 3355, 14308, 14309, 6770, 2070, 11297, 51724 }
local function Controlled(unit)
    for _, spellID in ipairs(CROWDCONTROL) do
        if (CS:GetDebuff(unit, spellID, "HARMFUL") or 0) ~= 0 then return true end
    end
    return false
end

local seenEnemies = {}
local function CountChainTargets()
    local targetGUID = UnitGUID("target")
    if not targetGUID then return 0 end
    local targetX, targetY, _, targetMap
    if UnitPosition then targetX, targetY, _, targetMap = UnitPosition("target") end
    for guid in pairs(seenEnemies) do seenEnemies[guid] = nil end
    seenEnemies[targetGUID] = true
    local count = 1
    for unit in pairs(APL.activePlates or {}) do
        local guid = UnitGUID(unit)
        if guid and not seenEnemies[guid] and UnitCanAttack("player", unit) and not UnitIsDead(unit)
            and not APL:IsAOEIgnoredUnit(unit) then
            seenEnemies[guid] = true
            -- 敌方坐标不可见时，沿用附近单位档位估算闪电链弹跳。
            local close = CheckInteractDistance(unit, 1)
            if targetX and targetY and UnitPosition then
                local x, y, _, map = UnitPosition(unit)
                if x and y and map == targetMap then
                    close = (x - targetX)^2 + (y - targetY)^2 <= 12^2
                end
            end
            if close and not Controlled(unit) then
                count = count + 1
                if count >= 3 then return count end
            end
        end
    end
    return count
end

local wrathGlyph, stormGlyph, sunwellSet = false, false, false
local gearCheckedAt = -math.huge
local function RefreshGear(now)
    if now - gearCheckedAt < 2 then return end
    gearCheckedAt = now
    wrathGlyph, stormGlyph = false, false
    if GetGlyphSocketInfo then
        for slot = 1, 6 do
            local enabled, _, _, spell = GetGlyphSocketInfo(slot)
            if enabled and enabled ~= 0 then
                if spell == 63280 or spell == 63926 then wrathGlyph = true end
                if spell == 62132 or spell == 62133 then stormGlyph = true end
            end
        end
    end
    local sunwellPieces = 0
    for _, slot in ipairs({ 6, 8, 9 }) do
        local item = GetInventoryItemID("player", slot)
        if item == 34437 or item == 34542 or item == 34566 then sunwellPieces = sunwellPieces + 1 end
    end
    sunwellSet = sunwellPieces >= 2
end

-- 四系图腾是否齐全（needCount: 需要的最少图腾数，默认4；用3避免某槽位空时反复CallOfElements）
local function HasAllTotems(needCount)
    needCount = needCount or 4
    if not GetTotemInfo then return false end
    local totemCount = 0
    for slot = 1, 4 do
        local haveTotem, totemName = GetTotemInfo(slot)
        if haveTotem and totemName and totemName ~= "" then
            totemCount = totemCount + 1
        end
    end
    return totemCount >= needCount
end

local fireTotemStart, fireTotemName, fireTotemStanding = nil, nil, false
local fireTotemX, fireTotemY, fireTotemMap
local function ReadFireTotem(now, moving)
    if not GetTotemInfo then return nil, false, false, false end
    local active, name, start, duration = GetTotemInfo(1)
    if not active or not name or name == "" or (start and duration and duration > 0 and start + duration <= now) then
        fireTotemStart, fireTotemName = nil, nil
        return nil, false, false, false
    end
    if start ~= fireTotemStart or name ~= fireTotemName then
        fireTotemStart, fireTotemName = start, name
        fireTotemStanding = start and now - start <= 0.75 and not moving
        fireTotemX, fireTotemY, fireTotemMap = nil, nil, nil
        if fireTotemStanding and UnitPosition then
            local x, y, _, map = UnitPosition("player")
            fireTotemX, fireTotemY, fireTotemMap = x, y, map
        end
    elseif moving then
        fireTotemStanding = false
    end
    local nearTotem = fireTotemStanding
    if fireTotemX and fireTotemY and UnitPosition then
        local x, y, _, map = UnitPosition("player")
        if x and y and map == fireTotemMap then
            nearTotem = (x - fireTotemX)^2 + (y - fireTotemY)^2 <= 4
        end
    end
    return name, name:find("火元素", 1, true) ~= nil, name:find("熔岩图腾", 1, true) ~= nil, nearTotem
end

-- 元素萨爆发目标判据（IsBurstTarget）：在 IsBossFight 基础上排除「普通训练假人/木桩」，
-- 只放行英雄假人 + 真 Boss（遭遇/世界Boss/稀有精英/骷髅级）。明确“小怪和非英雄训练假人不推荐
-- 火山/元素掌握/火元素/饰品/手套/种族爆发”——普通假人血少秒杀，浪费火山尤其火元素(10分钟CD)。
-- 复用外部传入的 isBoss（IsBossFight 结果），仅在目标是假人时细分英雄/普通，其余保持 isBoss 判断。
-- 注：不动公共 APL:IsBossFight（全专精+药水共用），只在本专精收紧 burstOK，避免误伤其他专精与假人测试。
local function ElemBurstTarget(isBoss)
    if not isBoss then return false end
    local name = UnitName("target") or ""
    if name == "英雄训练假人" or name == "英雄木桩"
        or name == "英雄训练木桩" or name == "Heroic Training Dummy" then
        return true                                  -- 英雄假人：够肉，可当爆发目标测试
    end
    if string.find(name, "假人", 1, true) or string.find(name, "木桩", 1, true)
        or string.find(string.lower(name), "dummy", 1, true) then
        return false                                 -- 普通假人/木桩：排除
    end
    return true                                      -- 真 Boss（非假人）：保持 isBoss 判断
end

local function AuraUp(remain)
    return remain and remain ~= 0
end

local function NeedsSecondaryFlameShock(unit, name, gcd)
    if not UnitExists(unit) or UnitIsUnit(unit, "target") or not UnitCanAttack("player", unit)
        or UnitIsDeadOrGhost(unit) or not UnitAffectingCombat(unit) or IsSpellInRange(name, unit) ~= 1
        or Util.HPPercent(unit) < 35 or APL:IsDotIgnoredUnit(unit) then return false end
    local policy = LiuyueChrono.TargetPolicy
    if policy and not policy:ShouldDot(UnitName(unit)) then return false end
    local remaining = CS:GetDebuffMine(unit, S.FlameShock) or 0
    return remaining ~= -1 and remaining - gcd <= 0.25 and not Controlled(unit)
end

local function MultidotFlameShock(gcd)
    local name = Util.SpellName(S.FlameShock)
    if not name or not IsSpellInRange then return nil end
    if NeedsSecondaryFlameShock("focus", name, gcd) then return S.FocusFlameShock end
    if NeedsSecondaryFlameShock("mouseover", name, gcd) then return S.MouseoverFlameShock end
end

local function KarazhanEncounter()
    if GetInstanceInfo and select(8, GetInstanceInfo()) == 532 and LiuyueChrono:GetConfig("bossStratsEnabled") then
        local id = LiuyueChrono.currentEncounterID
        if not (LiuyueChrono:GetConfig("disabledBosses") or {})["elemental:" .. tostring(id)] then return id end
    end
end

local function LavaFlight(near)
    -- 馆长日志中出手到命中约 0.33–0.70 秒。未拿到精确距离时保留近/远两档。
    return (near and 0.3 or 0.6) + math.min(0.2, (GetNetStats and select(4, GetNetStats()) or 0) / 1000)
end

-- 是否处于爆发期（有任一爆发 buff；-1 哨兵视为存在）
local function InBurstWindow()
    for _, buffId in ipairs(BURST_BUFF_IDS) do
        local rem = CS:GetBuff("player", buffId, "HELPFUL")
        if rem > 0 or rem == -1 then
            return true
        end
    end
    return false
end

-- 嗜血及同类团队急速增益。
-- 嗜血 2825 / 英勇 32182 / 时间扭曲 80353 / 远古狂乱 90355
local BLOODLUST_BUFF_IDS = { 2825, 32182, 80353, 90355 }
local function HasBloodlust()
    for _, buffId in ipairs(BLOODLUST_BUFF_IDS) do
        local rem = CS:GetBuff("player", buffId, "HELPFUL")
        if rem > 0 or rem == -1 then
            return true
        end
    end
    return false
end

local FE_CD = 600
local feSummonedTime, feReadySince = nil, nil
local feOfferUntil, feRetryAt = 0, 0
local lastFireElementalOut = false
local volcanoExpectTime, volcanoRetryAt = nil, 0
local burstMacroTime, lastBurstMacroOffer = 0, -math.huge
local combatStartTime, pullSpellPower
local finChainDone, finChainCasting, finFrostDone, finTargetGUID = false, false, false, nil
local lastEmHasteUp = false

local feFrame = CreateFrame("Frame")
feFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
feFrame:SetScript("OnEvent", function()
    if not LiuyueChrono:IsSpecListening("elemental") or not CombatLogGetCurrentEventInfo then return end
    local _, event, _, source, _, _, _, _, _, _, _, spellID = CombatLogGetCurrentEventInfo()
    if event == "SPELL_CAST_SUCCESS" and (spellID == S.FireElemental or spellID == S.FireElementalTrinket)
        and source == UnitGUID("player") then
        feSummonedTime = GetTime()
        feReadySince, feOfferUntil = nil, 0
    end
end)

local function GetNextSpell()
    local now = GetTime()
    local window = Util.CastWindow()
    local configured = LiuyueChrono
    local autoTotems = configured:GetSpecConfig("autoTotems") ~= false
    RefreshGear(now)
    local gcd = CS:GetSpellCD(S.GCD) or 0
    local casting = UnitCastingInfo("player")
    local queue = casting and Util.GCDCover(gcd) or gcd
    local function ready(id) return Util.CD(id, queue) <= window end

    local inCombat = UnitAffectingCombat("player")
    local moving = GetUnitSpeed("player") > 0
    local nearTarget = CheckInteractDistance("target", 3)
    local fireName, feOut, magmaOut, nearTotem = ReadFireTotem(now, moving)
    if feOut and not lastFireElementalOut then
        feSummonedTime = fireTotemStart and fireTotemStart > 0 and fireTotemStart or feSummonedTime or now
        feReadySince, feOfferUntil = nil, 0
    end
    lastFireElementalOut = feOut
    local feGuard = feSummonedTime and now - feSummonedTime < 5

    local hasShield = AuraUp(CS:GetBuff("player", S.WaterShield, "HELPFUL|PLAYER"))
    local hasWrath = AuraUp(CS:GetBuff("player", 63283, "HELPFUL"))
    local function needWrath()
        return autoTotems and wrathGlyph and not hasWrath and not feOut and not feGuard
            and not (fireName and fireName:find("天怒图腾", 1, true)) and Known(S.TotemOfWrath)
    end

    local spellPower = GetSpellBonusDamage and GetSpellBonusDamage(3) or 0
    if not inCombat then
        combatStartTime, pullSpellPower, feReadySince, volcanoExpectTime = nil, nil, nil, nil
        burstMacroTime = 0
        finChainDone, finChainCasting, finFrostDone, finTargetGUID = false, false, false, nil
        if GetWeaponEnchantInfo then
            local enchanted, remaining = GetWeaponEnchantInfo()
            if (not enchanted or (remaining and remaining < 600000)) and Known(S.FlametongueWeapon) then
                return S.FlametongueWeapon
            end
        end
        if configured:GetSpecConfig("autoWaterShield") and not hasShield and Known(S.WaterShield) then return S.WaterShield end
        if autoTotems and not feOut and not feGuard and not HasAllTotems(3) and Known(S.CallOfElements) then return S.CallOfElements end
        if needWrath() then return S.TotemOfWrath end
        if PM then
            local prePot = PM:CheckPreCombatPotion({
                potionType = configured:GetConfig("preCombatPotion"),
                inCombat = false,
                EstTotalT = configured:GetConfig("manualBossTime") or 999,
            })
            if prePot then return prePot end
        end
        if not moving and UnitExists("target") and UnitCanAttack("player", "target") then
            return S.LightningBolt
        end
        return S.StartAttack
    end

    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        feReadySince = nil
        return S.StartAttack
    end
    if not combatStartTime then
        combatStartTime, pullSpellPower = now, spellPower
    end
    local combatAge = now - combatStartTime
    if configured:GetSpecConfig("autoWindShear") and Util.TargetIsCasting() and ready(S.WindShear) and Known(S.WindShear) then
        return S.WindShear
    end

    -- 读条队列中的法术会消耗瞬发，不能把尚未同步的光环算到后续技能上。
    local consumingInstant = casting and (casting == Util.SpellName(S.LightningBolt)
        or casting == Util.SpellName(S.ChainLightning) or casting == Util.SpellName(S.LavaBurst))
    local emInstant = not consumingInstant and AuraUp(CS:GetBuff("player", 16166, "HELPFUL"))
    local emHaste = AuraUp(CS:GetBuff("player", 64701, "HELPFUL"))
    if emHaste and not lastEmHasteUp then burstMacroTime = now end
    lastEmHasteUp = emHaste
    local lavaCast = math.max(Util.CastTime(S.LavaBurst), 0.1)
    local lavaCasting = casting and casting == Util.SpellName(S.LavaBurst)
    local lavaCD = lavaCasting and 8 or Util.CD(S.LavaBurst, queue)
    local flameRaw = CS:GetDebuffMine("target", S.FlameShock) or 0
    local flame = flameRaw == -1 and 2 or math.max(0, flameRaw - queue)
    local flight = LavaFlight(nearTarget)
    local flameRank = configured:GetSpecConfig("enableFlameShock") and Known(S.FlameShock)
    local skills = configured.RotationSkills
    local autoFlame = flameRank and (not skills or not skills.Allowed or skills.Allowed("elemental", S.FlameShock))
    local flameReady = autoFlame and ready(type(flameRank) == "number" and flameRank or S.FlameShock)
    local lavaKnown = Known(S.LavaBurst)
    local lavaInstant = emInstant and lavaKnown and lavaCD <= window and (flame > flight or not autoFlame)
    local lavaReady = lavaKnown and lavaCD <= window
        and (lavaInstant or (not moving and (flame > lavaCast + flight or not autoFlame)))
    local chainCast = math.max(Util.CastTime(S.ChainLightning), 0.1)

    local targetName = UnitName("target")
    local targetLife = Util.TargetDeadTime()
    local mode = configured:GetAOEMode()
    local manualAOE = mode == "aoe"
    local intelligentAOE = mode == "smart" and configured:GetSpecConfig("smartAOE")
    local chainBonus = sunwellSet and configured:GetSpecConfig("sunwellSingleChain") ~= false
    local chainCount = (mode ~= "single" or chainBonus) and CountChainTargets() or 0
    local nearCount = (intelligentAOE or manualAOE) and APL:GetEnemyCount(8) or 0
    local chainAOE = manualAOE or (mode == "smart" and configured:GetSpecConfig("smartChainLightning") and chainCount >= 2)
    local novaAOE = configured:GetSpecConfig("enableFireNova") ~= false and (magmaOut or feOut)
        and (manualAOE or (intelligentAOE and nearTotem and nearCount >= 3))
    local inAOE = manualAOE or chainAOE or novaAOE
    local chainReady = ready(S.ChainLightning) and Known(S.ChainLightning)
    local karazhan = KarazhanEncounter()
    local bossFight = APL:IsBossFight()
    local confirmedBoss = ElemBurstTarget(bossFight)
    local burstOK = (confirmedBoss or configured:GetSpecConfig("autoBurstNonBoss")) and Util.SceneBurstOK()
    local autoBurst = configured:GetSpecConfig("autoBurst")
    local isAddPhase = (karazhan == 662 and targetName == "无法安息的骷髅")
        or (karazhan == 657 and (targetName == "恶魔之链" or targetName == "恶魔小鬼"))
    local magtheridon = configured.currentEncounterID == 651 and GetInstanceInfo
        and select(8, GetInstanceInfo()) == 544 and configured:GetConfig("bossStratsEnabled")
        and not (configured:GetConfig("disabledBosses") or {})["elemental:651"]
    isAddPhase = isAddPhase or (magtheridon and targetName ~= "玛瑟里顿")

    local volcanoCD = Util.CD(S.Volcano, queue)
    local volcanoReady = configured:GetSpecConfig("autoVolcano") and burstOK and not isAddPhase
        and not moving and not casting and volcanoCD <= window and Known(S.Volcano) and targetLife >= 5
    if volcanoCD > window then volcanoExpectTime = nil end
    local firstMoroes = karazhan == 653 and targetName == "莫罗斯" and combatAge < 5 and chainCount >= 3
    local volcanoFits = lavaCD > Util.CastTime(S.Volcano) or firstMoroes
    if not volcanoReady or not volcanoFits then volcanoExpectTime = nil end
    if volcanoReady and volcanoFits and now >= volcanoRetryAt then
        volcanoExpectTime = volcanoExpectTime or now
        if now - volcanoExpectTime <= 2 then return S.Volcano end
        volcanoExpectTime, volcanoRetryAt = nil, now + 8
    end

    if flameReady and (targetLife >= 3 or feOut) and (
        flame <= 0 or (lavaKnown and lavaCD <= window and flame <= lavaCast + flight and not lavaInstant)
        or (moving and flame < 2 and not emInstant)) then
        return S.FlameShock
    end

    local lust = HasBloodlust()
    local boltCast = Util.CastTime(S.LightningBolt)
    local wantEM = autoBurst and burstOK and configured:GetSpecConfig("useElementalMastery") ~= false
        and not emInstant and not emHaste and not casting and ready(S.ElementalMastery) and Known(S.ElementalMastery)
    if wantEM and ((moving and ((lavaKnown and lavaCD <= window and (flame > flight or not autoFlame)) or (chainAOE and chainReady)))
        or (not moving and ((not lust and boltCast >= 1.1 and lavaReady) or (chainAOE and chainReady)))) then
        return S.ElementalMastery
    end

    if emInstant and chainAOE and chainReady and chainCount >= 3 then return S.ChainLightning end
    if lavaReady then return S.LavaBurst end

    if PM and bossFight and burstOK and not isAddPhase then
        local burstCD = math.min(Util.CD(S.ElementalMastery, queue), Util.BurstReadyCD(true))
        local burstRemain = burstMacroTime > 0 and math.max(0, 20 - (now - burstMacroTime)) or 0
        local combatPotion = PM:CheckCombatPotion({
            potionType = configured:GetConfig("combatPotion"),
            inBossFight = bossFight,
            combatTime = combatAge,
            ShadowDanceCD = burstCD,
            ShadowDanceDur = burstRemain,
            ShadowDanceAllowed = autoBurst,
            HpPct = Util.HPPercent("target"),
        })
        if combatPotion then return combatPotion end
    end

    local useLust = configured:GetSpecConfig("useBloodlust")
    local canLust = useLust and not lust and (ready(S.Bloodlust) and Known(S.Bloodlust)
        or (ready(32182) and Known(32182))) and not AuraUp(CS:GetBuff("player", 57723, "HARMFUL"))
        and not AuraUp(CS:GetBuff("player", 57724, "HARMFUL"))
    local allowBurstMacro = not casting and burstOK and autoBurst and not isAddPhase and now - lastBurstMacroOffer >= 1.5
        and (volcanoCD > window or not configured:GetSpecConfig("autoVolcano") or now < volcanoRetryAt or combatAge >= 5)
    if allowBurstMacro and (Util.BurstReadyCD(true) <= window or canLust) then
        lastBurstMacroOffer, burstMacroTime = now, now
        return canLust and S.BurstMacroLust or S.BurstMacro
    end

    local feReady = autoTotems and configured:GetSpecConfig("useFireElemental") and burstOK and not isAddPhase and not feOut and not feGuard
        and targetLife > 8 and (not feSummonedTime or now - feSummonedTime >= FE_CD)
    if feReady then
        local plain = Known(S.FireElemental)
        local replacement = Known(S.FireElementalTrinket)
        feReady = (plain or replacement) and math.max(plain and (CS:GetSpellCD(S.FireElemental) or 0) or 0,
            replacement and (CS:GetSpellCD(S.FireElementalTrinket) or 0) or 0) - queue <= window
    end
    if feReady then
        feReadySince = feReadySince or now
        if flame > 0 or not autoFlame then
            local snapshot = spellPower > pullSpellPower
            if not casting and (snapshot or now - feReadySince >= 3 or combatAge >= 10 or targetLife <= 13) then
                if now < feOfferUntil then return S.FireElemental end
                if now >= feRetryAt then
                    feOfferUntil, feRetryAt = now + 2, now + 7
                    return S.FireElemental
                end
            end
        end
    else
        feReadySince = nil
    end

    local mana = Util.ManaPercent()
    if configured:GetSpecConfig("autoThunderstorm") and ready(S.Thunderstorm) and Known(S.Thunderstorm) then
        local stormAOE = (manualAOE or intelligentAOE) and nearCount >= 2
        if (stormAOE and stormGlyph)
            or (mana < 40 and (stormGlyph or (not nearTarget and APL:GetEnemyCountRaw(8) == 0))) then
            return S.Thunderstorm
        end
    end

    if novaAOE and ready(S.FireNova) and Known(S.FireNova) then return S.FireNova end
    if chainAOE and chainReady and (not moving or emInstant) then return S.ChainLightning end

    if autoTotems and not moving and not feOut and not feGuard
        and (not feReady or (now >= feOfferUntil and now < feRetryAt)) then
        local meleePack = (manualAOE or intelligentAOE) and nearTarget and nearCount >= 3
        if meleePack and not magmaOut and Known(S.MagmaTotem) then return S.MagmaTotem end
        if not meleePack and needWrath() then return S.TotemOfWrath end
        if not fireName and (nearTarget or Util.WithinYardsStrict("target", 20)) and Known(S.SearingTotem) then
            return S.SearingTotem
        end
    end

    -- 焦点和鼠标指向由玩家指定，分散站位时也能补火震，无需闪电链或新星判定成立。
    if mode ~= "single" and flameReady and not feOut and not feGuard
        and configured:GetSpecConfig("multidotFlameShock") then
        local secondary = MultidotFlameShock(queue)
        if secondary then return secondary end
    end

    if configured:GetSpecConfig("autoWaterShield") and not hasShield and not InBurstWindow() and Known(S.WaterShield) then
        return S.WaterShield
    end
    if moving then
        if emInstant then return S.LightningBolt end
        if configured:GetSpecConfig("movingFrostShock") and ready(S.FrostShock) and Known(S.FrostShock) then
            return S.FrostShock
        end
        return S.StartAttack
    end

    local finisher = not inAOE and configured:GetSpecConfig("executeFinisher") and Util.HPPercent("target") < 3
    local newFinTarget = finisher and UnitGUID("target") or nil
    if newFinTarget ~= finTargetGUID then
        finChainDone, finChainCasting, finFrostDone, finTargetGUID = false, false, false, newFinTarget
    end
    if finisher and not finChainDone then
        if casting == Util.SpellName(S.ChainLightning) then
            finChainCasting = true
        elseif finChainCasting then
            finChainCasting, finChainDone = false, true
        elseif chainReady then
            return S.ChainLightning
        else
            finChainDone = true
        end
    end
    if finisher and finChainDone and not finFrostDone then
        if ready(S.FrostShock) and Known(S.FrostShock) then
            return S.FrostShock
        end
        finFrostDone = true
    end
    if mode ~= "aoe" and chainBonus and chainCount == 1 and chainReady and mana > 40
        and lavaCD > chainCast + window and targetLife > chainCast + 1 then
        return S.ChainLightning
    end
    return S.LightningBolt
end

-- ============================================================
-- 元素萨专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local ELEMENTAL_ACTIONS = {
    {49233, "macro", "/startattack\n/cast 烈焰震击"},
    {60043, "macro", "/startattack\n/cast 熔岩爆裂"},
    {49271, "macro", "/startattack\n/cast 闪电链"},
    {49238,  "macro", "#showtooltip 闪电箭\n/cast 闪电箭\n/cqs"},  -- 填充闪电箭（10-12：移除萨隆邪铁炸弹+工程手套——炸弹改手动丢、手套移出 → 独立席位 -322 带急速门）
    {1320276, "macro", "#showtooltip 火山\n/startattack\n/cast [@cursor] 火山"},
    {61657, "macro", "/startattack\n/cast 火焰新星"},
    {2894, "macro", "/startattack\n/cast 火元素图腾"},
    {58704, "macro", "/startattack\n/cast 灼热图腾"},
    {58734, "macro", "/startattack\n/cast 熔岩图腾"},
    {57722, "spell", "天怒图腾"},
    {59159, "macro", "/startattack\n/cast 雷霆风暴"},
    {58790, "macro", "/startattack\n/cast 火舌武器"},
    {57960, "macro", "/startattack\n/cast 水之护盾"},
    {57994, "macro", "/startattack\n/cast 风剪"},
    {66842, "macro", "/startattack\n/cast 元素的召唤"},
    {49236, "macro", "/startattack\n/cast 冰霜震击"},
    {16166,  "spell", "元素掌握"},
    -- 焦点/鼠标烈焰震击 multidot 宏席位（多目标保火震覆盖）
    {-601, "macro", "#showtooltip 烈焰震击\n/startattack\n/cast [@focus,harm,nodead] 烈焰震击"},
    {-602, "macro", "#showtooltip 烈焰震击\n/startattack\n/cast [@mouseover,harm,nodead] 烈焰震击"},
    -- 药水席位（PM 统一调度，4 个 ID 与 PotionManager 的 POTION_SEATS 一致；按 preCombatPotion/combatPotion 配置选）
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
    {-221,   "macro", "/use 不灭药水"},
    {-222,   "macro", "/use 狂野魔精药水"},
    {-320,   "macro", "/cqs\n#showtooltip\n/use 13\n/use 14\n/cast 狂暴(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cqs"},  -- 10-10 与元素掌握解绑：仅饰品/种族，EM 独立成席（见 16166 席位）；10-12 手套移出 → 独立席位 -322
    {-321,   "macro", "/cqs\n#showtooltip\n/use 13\n/use 14\n/cast 狂暴(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 嗜血\n/cast " .. (Util.SpellName(32182) or "英勇") .. "\n/cqs"},
    {-322,   "macro", "#showtooltip\n/use 10\n/cqs"},  -- 工程手套独立席位（10-12 方案乙：主循环带急速门推荐，对齐 v1.8 P05）；CS:GetGlovesCD 已内建无手套→999 及用后自愈认领
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("elemental", {
    meta = {
        class = "SHAMAN", tab = 1, order = 1, label = "元素萨",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 雷霆风暴(现免天赋普通技能，元素萨人人会，保底锚点)、火山(元素系新终极天赋)、元素掌握(31点天赋)
            { tab = 1, spellID = 59159, name = "雷霆风暴" },
            { tab = 1, spellID = 1320276, name = "火山" },
            { tab = 1, spellID = 16166, name = "元素掌握" },
        },
    },
    ActionEntries = ELEMENTAL_ACTIONS,
    name = "小六月（萨满-元素）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            useElementalMastery = true,
            useBloodlust = false,
            autoVolcano = true,
            autoTotems = true,
            useFireElemental = true,
            autoThunderstorm = true,
            autoWaterShield = true,
            autoWindShear = true,
            smartAOE = true,
            enableFireNova = true,
            smartChainLightning = true,
            sunwellSingleChain = true,
            enableFlameShock = true,
            multidotFlameShock = true,
            autoBurstNonBoss = false,
            executeFinisher = true,
            movingFrostShock = true,
        }
    end,

    GetOptions = function()
        return {
            autoTotems = {
                type = "toggle", name = "自动提示图腾", order = 1.5,
                desc = "关闭后自行放置所有图腾，包括元素的召唤、火元素、天怒、灼热和熔岩。已手动放置的火图腾仍可配合火焰新星。",
                get = function() return LiuyueChrono:GetSpecConfig("autoTotems") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTotems", v == true) end,
            },
            eleHeader = {
                type = "header",
                name = "【元素萨专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "按首领场景推荐饰品和种族。火山可用时优先给它留施法窗口，火元素召唤前优先处理已就绪的爆发。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            useElementalMastery = {
                type = "toggle",
                name = "自动元素掌握",
                desc = "分别识别瞬发和持续急速。站定时配合熔岩，跑位或群攻时也可为瞬发熔岩或闪电链开启。",
                order = 2.2,
                get = function() return LiuyueChrono:GetSpecConfig("useElementalMastery") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useElementalMastery", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "小怪战也自动开爆发（火山/饰品爆发宏/元素掌握），关闭则仅Boss战爆发",
                order = 2.5,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            useBloodlust = {
                type = "toggle",
                name = "爆发时开嗜血",
                desc = "勾选后爆发宏带 /cast 嗜血（与手套/饰品/种族 off-GCD 一起开）；团队本有专人开嗜血时请勿勾选，避免抢嗜血/浪费。默认关闭",
                order = 2.8,
                get = function() return LiuyueChrono:GetSpecConfig("useBloodlust") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useBloodlust", v) end,
            },
            autoVolcano = {
                type = "toggle",
                name = "自动火山",
                desc = "按目标窗口使用火山，鼠标指向所需落点。常规留出熔岩施法时间，莫罗斯起手敌人聚集时可先放。落点失败会暂时回到正常循环。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoVolcano") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoVolcano", v) end,
            },
            useFireElemental = {
                type = "toggle",
                name = "自动火元素",
                desc = "首领可输出时召唤。短等法伤触发，随后放行。实际召唤会保护火系图腾槽并在脱战后继续记住冷却。",
                order = 3.2,
                get = function() return LiuyueChrono:GetSpecConfig("useFireElemental") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useFireElemental", v) end,
            },
            autoThunderstorm = {
                type = "toggle",
                name = "自动雷霆风暴",
                desc = "装有雷霆风暴雕文时，对近身多目标施放。低蓝时可回蓝，无雕文且附近有敌人时跳过以免击退。",
                order = 3.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoThunderstorm") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoThunderstorm", v) end,
            },
            autoWaterShield = {
                type = "toggle",
                name = "自动水之护盾",
                desc = "水盾消失且非爆发期时自动补",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoWaterShield") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoWaterShield", v) end,
            },
            autoWindShear = {
                type = "toggle",
                name = "自动打断",
                desc = "目标施法时自动风剪打断",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoWindShear") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoWindShear", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "按图腾与近身敌人数使用火焰新星和雷霆风暴。闪电链由独立开关控制。",
                order = 5.5,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            enableFireNova = {
                type = "toggle",
                name = "自动火焰新星",
                desc = "熔岩图腾或火元素图腾在场时使用。智能档需要图腾附近有群怪，群攻键允许手动优先。",
                order = 5.6,
                get = function() return LiuyueChrono:GetSpecConfig("enableFireNova") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFireNova", v) end,
            },
            smartChainLightning = {
                type = "toggle",
                name = "智能闪电链",
                desc = "有可跳转且未受控的副目标时使用闪电链。无法读取敌方相对位置时参考附近有效单位。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("smartChainLightning") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartChainLightning", v) end,
            },
            sunwellSingleChain = {
                type = "toggle",
                name = "太阳井两件套单体闪电链",
                desc = "实际装备两件套时，在蓝量足够且不延误熔岩爆裂的空档插入闪电链。",
                order = 6.1,
                get = function() return LiuyueChrono:GetSpecConfig("sunwellSingleChain") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("sunwellSingleChain", v) end,
            },
            enableFlameShock = {
                type = "toggle",
                name = "自动维护烈焰震击",
                desc = "按熔岩的施法与飞行时间维护主目标火震，移动时可提前补即将结束的火震。",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("enableFlameShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFlameShock", v) end,
            },
            multidotFlameShock = {
                type = "toggle",
                name = "焦点/鼠标指向烈焰震击",
                desc = "开启自动维护烈焰震击后，智能键和群体键优先补焦点，再补鼠标指向。只选射程内已接战、未受控且血量至少 35% 的副目标，无需聚怪。强制单体或火元素在场时暂停。",
                order = 7.2,
                get = function() return LiuyueChrono:GetSpecConfig("multidotFlameShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("multidotFlameShock", v) end,
            },
            executeFinisher = {
                type = "toggle",
                name = "丝血收尾",
                desc = "Boss 血量低于 3% 时，单体填充位改打一套「闪电链→冰霜震击」抢击杀（短读条+瞬发，避免读满 2 秒闪电箭浪费）；只打一套，之后回闪电箭。若冰霜震击在冷却中则跳过不等。仅影响填充位，火震/熔岩/火山等常规优先级不变",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("executeFinisher") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("executeFinisher", v) end,
            },
            movingFrostShock = {
                type = "toggle",
                name = "移动补冰霜震击",
                desc = "移动时先使用可用的瞬发攻击，其余空档用冰霜震击。",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("movingFrostShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("movingFrostShock", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
