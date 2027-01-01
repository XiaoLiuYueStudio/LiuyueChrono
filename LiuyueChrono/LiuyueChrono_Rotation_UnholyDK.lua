-- ============================================================
-- 邪 DK 共用双病、天鬼灵气和分流逻辑。双手邪单体不铺凋零，凋零邪保留凋零所需符文。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表
-- ============================================================
local ID = {
    RaiseDead      = 46584,   -- 亡者复生
    WinterHorn     = 57623,   -- 寒冬号角
    IcyTouch       = 49909,   -- 冰冷触摸
    UnholyPresence = 48265,   -- 邪恶灵气
    ScourgeStrike  = 55271,   -- 天灾打击
    PlagueStrike   = 49921,   -- 暗影打击
    BloodPresence  = 48266,   -- 鲜血灵气
    BloodStrike    = 49930,   -- 鲜血打击
    BloodBoil      = 49941,   -- 血沸
    Pestilence     = 50842,   -- 传染
    DeathCoil      = 49895,   -- 凋零缠绕
    DeathDecay     = 49938,   -- 枯萎凋零
    DnDBloodProc   = 1282343, -- 啜血：凋零只消耗邪恶符文（Hekili 时光服规则）
    ArmyDead       = 42650,   -- 亡者大军
    Gargoyle       = 49206,   -- 召唤石像鬼
    EmpowerRune    = 47568,   -- 符文武器增效
    BloodTap       = 45529,   -- 活力分流
    RuneStrike     = 56815,   -- 符文打击（off-GCD·全程绑定宏尾泄符能，对齐一键宏 /cast !符文打击；同血DK口径）
    MindFreeze     = 47528,   -- 心灵冰冻（打断技，DK基础技能）
    MindFreezeBoss1 = -755,   -- 维扎克斯离目标打断席位（[@boss1] 心灵冰冻，不换当前目标）
    GCD            = 61304,
    StartAttack    = 6603,
    FrostFever     = 55095,   -- 冰霜热疫（冰病）
    BloodPlague    = 55078,   -- 血之疫病（暗病）
    -- 10-18 移除误标 ID：66803 实为「荒芜」(Desolation) 天赋触发、非石像鬼在场；
    -- 67383 实为「不洁之力」伤害触发、非天灾层数。凋零/天灾不再依赖它们。
    GhoulFrenzy    = 63560,   -- 食尸鬼狂热（宠物技能）
    BoneShield     = 49222,   -- 白骨之盾（脱战预补，战斗中安全续盾）
    SaroniteBomb   = 41119,   -- 萨隆邪铁炸弹
    -- 宏席位
    M_IcyTouchBurst = -8001,  -- 冰触爆发宏（开怪闩锁）
    M_GargoyleBurst = -8002,  -- 石像鬼爆发宏
    M_ArmyBurst     = -8003,  -- 亡者大军+狂乱宏
    M_Gloves        = -8004,  -- 工程手套+萨隆邪铁炸弹
    -- 石像鬼攒符能期「不绑符文打击」席位变体（2026-10-21 对齐一键宏）：
    --   符文打击每次泄20符能，全程绑定会让符能永远攒不到60召不出石像鬼；
    --   攒符能期(saveForGargoyle)核心打击改走这些无符文打击变体，攒够60立即召石像鬼
    M_IcyTouchSave  = -8011,  -- 冰冷触摸(攒符能·无RS)
    M_PlagueSave    = -8012,  -- 暗影打击(攒符能·无RS)
    M_ScourgeSave   = -8010,  -- 天灾打击(攒符能·无RS)
    M_BloodSave     = -8013,  -- 鲜血打击(攒符能·无RS)
    M_RuneStrike    = -8014,  -- 保留历史动作席位
    M_BoilSave      = -8015,  -- 血沸（攒符能）
}

-- ============================================================
-- 运行时状态（CLEU 驱动）
-- ============================================================
local lastPestilenceTime, lastBloodTapTime = nil, nil
-- 仅由本人传染成功更新。记录本轮已在场的副目标，避免把旧怪缺病当成每帧新进场。
local pestSeen, pestRetried = {}, false
local function RememberSpread(now)
    local wave = Util.DKNearbyWave and Util.DKNearbyWave(now)
    local newUnit = false
    if wave and not wave.unsafe then
        for _, unit in ipairs(wave.units) do
            local guid = UnitGUID(unit)
            if guid and not pestSeen[guid] then newUnit = true end
        end
    end
    pestRetried = not newUnit and lastPestilenceTime ~= nil and now - lastPestilenceTime < 4
    lastPestilenceTime = now
    for guid in pairs(pestSeen) do pestSeen[guid] = nil end
    if wave and not wave.unsafe then
        for _, unit in ipairs(wave.units) do
            local guid = UnitGUID(unit)
            if guid then pestSeen[guid] = true end
        end
    end
end
local openerDone = false
local combatAt, flightMark, flightAt, lastDnD, shieldTapAt
local usedF, usedU = 0, 0
-- 每轮以本人成功施法或召唤为准。召唤物离场后一直等到切红成功。
local gargoyleUntil, gargoyleGUID, returnToBlood
local function StartGargoyle(now, guid)
    gargoyleUntil, gargoyleGUID, returnToBlood = now + 30, guid, true
end

local playerGUID
local Manager = CreateFrame("Frame")
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:SetScript("OnEvent", function(_, evt)
    if evt == "PLAYER_REGEN_ENABLED" then
        lastPestilenceTime, lastBloodTapTime, openerDone = nil, nil, false
        pestRetried = false
        for guid in pairs(pestSeen) do pestSeen[guid] = nil end
        combatAt, flightMark, flightAt, lastDnD, shieldTapAt = nil, nil, nil, nil, nil
        usedF, usedU = 0, 0
        gargoyleUntil, gargoyleGUID, returnToBlood = nil, nil, nil
        return
    end
    if not LiuyueChrono:IsSpecListening("unholy_dk") then return end
    local ok, _, sub, _, src, _, _, _, dest, _, _, _, spell = pcall(CombatLogGetCurrentEventInfo)
    if not ok then return end
    if gargoyleGUID and dest == gargoyleGUID and (sub == "UNIT_DIED" or sub == "UNIT_DESTROYED") then
        gargoyleUntil, gargoyleGUID = GetTime(), nil
        return
    end
    if sub ~= "SPELL_CAST_SUCCESS" and sub ~= "SPELL_SUMMON" then return end
    playerGUID = playerGUID or UnitGUID("player")
    if not playerGUID or src ~= playerGUID then return end
    if spell == ID.Gargoyle then
        local now = GetTime()
        if sub == "SPELL_SUMMON" then
            StartGargoyle(now, dest)
        elseif not gargoyleUntil or now >= gargoyleUntil then
            StartGargoyle(now)
        end
    elseif sub ~= "SPELL_CAST_SUCCESS" then
        return
    elseif spell == ID.DeathDecay then
        lastDnD, usedF, usedU = GetTime(), 0, 0
    elseif spell == ID.ScourgeStrike then
        usedF, usedU = usedF + 1, usedU + 1
    elseif spell == ID.IcyTouch then
        usedF = usedF + 1
    elseif spell == ID.PlagueStrike or spell == ID.GhoulFrenzy then
        usedU = usedU + 1
    elseif spell == ID.BoneShield then
        shieldTapAt = nil
    elseif spell == ID.Pestilence then
        RememberSpread(GetTime())
    elseif spell == ID.BloodTap then
        lastBloodTapTime = GetTime()
    elseif spell == ID.BloodPresence then
        returnToBlood = false
    end
end)

-- 一次扫描六枚符文。前四项沿用鲜血输出方案的接口，后续时间从当前公共冷却结束算起。
local function CountRunes(gcd)
    local b, u, f, d = 0, 0, 0, 0
    local now, nextU, nextF, nextB = GetTime(), 999, 999, 999
    local bloodSpent, ready = false, false
    for i = 1, 6 do
        local start, dur, isReady = GetRuneCooldown(i)
        local left = isReady and 0 or (start and start > 0 and dur and (start + dur - now) or 999)
        local t = GetRuneType(i)  -- 时光服 1 血、2 冰、3 邪、4 死。与冰 DK 一致。
        if isReady or left <= 0 then ready = true end
        if isReady or left <= gcd then
            if t == 1 then b = b + 1
            elseif t == 3 then u = u + 1
            elseif t == 2 then f = f + 1
            elseif t == 4 then d = d + 1 end
        elseif i <= 2 and left > gcd and left < 999 then
            bloodSpent = true
            nextB = math.min(nextB, left - gcd)
        elseif t == 3 then
            nextU = math.min(nextU, left - gcd)
        elseif t == 2 then
            nextF = math.min(nextF, left - gcd)
        end
    end
    return b, u, f, d, ready, nextU, nextF, bloodSpent, nextB
end

-- 需求 needB/needU/needF 个符文：死亡符文补差额
local function RuneOK(b, u, f, d, needB, needU, needF)
    local db = math.max(0, needB - b)
    local du = math.max(0, needU - u)
    local df = math.max(0, needF - f)
    return d >= db + du + df
end

-- IsSpellKnown 安全查询
LiuyueChrono.Util.CountDKRunes = CountRunes
LiuyueChrono.Util.DKRunesCover = RuneOK

local function Knows(id)
    if IsSpellKnown then
        local ok, r = pcall(IsSpellKnown, id)
        if ok and r then return true end
    end
    return false
end

-- 工程手套（槽位10）能不能用：**空槽的冷却读数是 0，跟「转好了」一模一样**，
-- 普通手套（无使用效果）也一样，不先确认槽里有可用效果就会把图标闩死
local function GlovesUsable()
    local itemID = GetInventoryItemID("player", 10)
    if not itemID then return false end
    local ok, spell = pcall(GetItemSpell, itemID)
    return ok and spell ~= nil
end

-- ============================================================
-- 输出循环
-- ============================================================
-- P7 只使用实际在身边、已参战的白名单单位。复用冰 DK 的 GUID 去重、距离、控制和禁 AOE 过滤。
-- first 是首轮单体凋零让位给天灾的最晚秒数，绝不硬等到该秒。pack 是允许传染的单位。
local p7 = {
    [649] = { boss="莫加尔大王", pack="盲眼先知 召唤者沃尔姆 克洛什·火拳 疯狂的基戈尔", fast=true },
    [650] = { boss="屠龙者格鲁尔", first=7 },
    [651] = { boss="玛瑟里顿", pack="地狱火导魔者 深渊燃魔", first=7 },
    [652] = { boss="猎手阿图门", pack="午夜", first=5 },
    [653] = { boss="莫罗斯", pack="吉拉·拜瑞巴克女伯爵 卡翠欧娜·沃宁迪女伯爵 克里斯宾·费伦斯伯爵 拉弗·德鲁格尔男爵 杜萝希·米尔斯迪普女伯爵 罗宾·达尼斯伯爵", fast=true },
    [654] = { boss="贞节圣女", first=7 },
    [655] = { boss="歌剧院", pack="大灰狼 罗密欧 朱丽叶 多萝茜 稻草人 胆小的狮子 铁皮人 巫婆", first=5 },
    [656] = { boss="馆长", pack="星界光芒", first=7 },
    [657] = { boss="特雷斯坦·邪蹄", pack="基尔里克 恶魔小鬼 恶魔之链", first=5 },
    [658] = { boss="埃兰之影", pack="召唤水元素 水元素", first=7 },
    [659] = { boss="虚空幽龙", first=7 },
    [660] = { boss="国际象棋" },
    [661] = { boss="玛克扎尔王子", first=7 },
    [662] = { boss="夜之魇", pack="无法安息的骷髅", first=6 },
    [3762] = { boss="特里斯·黯血王子", first=7 },
}
local byName = {}
for enc, rule in pairs(p7) do
    byName[rule.boss] = enc
    rule.units = { [rule.boss]=true }
    for name in (rule.pack or ""):gmatch("%S+") do
        rule.units[name] = true
        if enc == 655 or name == "地狱火导魔者" or name == "午夜" then byName[name] = enc end
    end
end
local function Scene()
    local enc = LiuyueChrono.currentEncounterID or 0
    if enc >= 100000 then enc = enc - 100000 end
    local name = UnitName("target")
    if enc == 0 and GetInstanceInfo then
        local map = select(8, GetInstanceInfo())
        if map == 532 or map == 565 or map == 544 then enc = byName[name] or 0 end
    end
    local rule = p7[enc]
    if not rule then return end
    if LiuyueChrono.GetConfig then
        if LiuyueChrono:GetConfig("bossStratsEnabled") == false then return end
        local disabled = LiuyueChrono:GetConfig("disabledBosses")
        if disabled and (disabled[rule.boss] or disabled[name]) then return end
    end
    return rule, enc, name
end

-- 和冰 DK 共用近战快照，不额外遍历姓名板。群攻计数和传染资格分开判断。
local function Nearby(rule, now)
    if not Util.DKNearbyWave then return 1, false, false end
    local wave = Util.DKNearbyWave(now)
    if wave.unsafe then return 1, false, true end
    local count, fresh, added, missing = 1, false, false, false
    for _, unit in ipairs(wave.units) do
        if not rule or (rule.pack and rule.units[UnitName(unit)]) then
            count = count + 1
            local guid = UnitGUID(unit)
            if guid and not (APL.IsDotIgnoredUnit and APL:IsDotIgnoredUnit(unit)) then
                local ff = CS:GetDebuff(unit, ID.FrostFever, "HARMFUL|PLAYER") or 0
                local bp = CS:GetDebuff(unit, ID.BloodPlague, "HARMFUL|PLAYER") or 0
                if (ff >= 0 and ff <= 2) or (bp >= 0 and bp <= 2) then
                    fresh = true
                    if ff == 0 or bp == 0 then
                        missing = true
                        if not pestSeen[guid] then added = true end
                    end
                end
            end
        end
    end
    return count, fresh, false, added, missing
end

local function SpreadDue(rule, now, fresh, added, missing)
    local age = lastPestilenceTime and now - lastPestilenceTime or 999
    if age < 1.5 then return false end -- 等客户端同步双病，不抢下一次凋零
    if not rule then
        local count, need, unsafe, newUnit, absent = Nearby(nil, now)
        if unsafe then return false end
        if count <= 1 then return age >= 20 end -- 无可靠姓名板时保留原节流
        fresh, added, missing = need, newUnit, absent
    end
    if not fresh then return false end
    if added or age >= (rule and 4 or 20) then return true end
    -- 只有本轮实际漏掉一种病才提前补传一次，免疫怪不会反复耗符文。
    return missing and not pestRetried and age >= 2.5 and age < 4
end

-- 夜之魇接近起飞血线时短留天鬼和大军。停手、血量回跳均不无限延长等待。
local function BeforeFlight(now)
    if LiuyueChrono.RaidMechanics then
        return LiuyueChrono.RaidMechanics.Hold(LiuyueChrono.Registry.ResolveActivePlan(),"夜之魇")
    end
    local maximum = UnitHealthMax and UnitHealthMax("target") or 0
    if maximum <= 0 then return false end
    local hp = 100 * (UnitHealth("target") or 0) / maximum
    local mark = math.floor(hp / 25) * 25
    if mark < 25 or mark > 75 or hp - mark > 2.5 then return false end
    if flightMark ~= mark then flightMark, flightAt = mark, now end
    return now - flightAt < 5
end


local function GetNextSpell()
    -- 亡者大军引导防打断（10-21 补·纯bug修复）：大军是长引导大伤害技，引导期按任何 GCD 技能
    -- 都会打断它。一键宏用户按住/连点按钮，无此守卫时大军一起手下一帧循环就推荐天灾打击/凋零，
    -- 一按即断大军（长引导大伤害白放）。对齐一键宏 /stopmacro [channeling:亡者大军] 与冰法
    -- 唤醒(Evocation)本地守卫范式：引导中直接 return nil（按钮空转、绝不打断）。
    -- 名字比对走 Util.SpellName(42650) 与 UnitChannelInfo 同源免疫时光服改名；armyName 先行判空——
    -- 否则未学大军/ID异常时 GetSpellInfo 返 nil，与不引导时 UnitChannelInfo 的 nil 相等→nil==nil 恒真→整条循环瘫痪。
    local armyName = Util.SpellName(ID.ArmyDead)
    if armyName and UnitChannelInfo("player") == armyName then return nil end
    local CastWindow = Util.CastWindow()
    local GCD = CS:GetSpellCD(ID.GCD) or 0
    local RunicPower = UnitPower("player", 6) or 0
    local inCombat = UnitAffectingCombat("player")
    local inBossFight = APL:IsBossFight()
    local hasPet = UnitExists("pet") and not UnitIsDead("pet")
    local now = GetTime()

    if inCombat and not combatAt then combatAt = now end
    local elapsed = combatAt and now - combatAt or 0
    local rule, enc, targetName = Scene()
    if enc == 660 then return nil end
    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst")
    -- 场景门控：基尔加丹起始小怪期延后（Util.SceneBurstOK），石像鬼/大军/增效不交在 3 小怪上
    local sceneBurstOK = Util.SceneBurstOK()
    -- 只收紧全局爆发许可，导魔者、骷髅、幽魂等均不绕过目标策略。
    if rule and targetName ~= rule.boss and not (enc == 655 and rule.units[targetName])
        and not (enc == 652 and targetName == "午夜") then sceneBurstOK = false end
    local burstOK = autoBurst and (inBossFight or LiuyueChrono:GetSpecConfig("autoBurstNonBoss")) and sceneBurstOK
    local gargoyleAllowed = LiuyueChrono:GetSpecConfig("useGargoyle") and inBossFight and sceneBurstOK
    local keepUnholyPresence = LiuyueChrono:GetSpecConfig("keepUnholyPresence")
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 3
    local autoInterrupt = LiuyueChrono:GetSpecConfig("autoInterrupt")
    local plan = LiuyueChrono.Registry.ResolveActivePlan()
    local twoHand = plan == "unholy_dk_twohand"
    local decayPlan = plan == "unholy_dk_decay"
    local useDeathDecay = LiuyueChrono:GetSpecConfig("useDeathDecay")   -- 10-18：AOE 铺凋零开关

    local function cd(id)
        -- 未学技能一律 999：CS:GetSpellCD 对没学的技能恒返 0（=就绪陷阱），
        -- 不先问 IsSpellKnown 会一路推荐玩家根本没有的技能、图标空转卡死
        if not Knows(id) then return 999 end
        return Util.CD(id, GCD)
    end

    local bRune, uRune, fRune, dRune, readyAny, nextU, nextF, bloodSpent, nextB = CountRunes(GCD)

    local frostFeverDur = math.max(0, Util.Remain(CS:GetDebuff("target", ID.FrostFever, "HARMFUL|PLAYER"), 15) - GCD)
    local bloodPlagueDur = math.max(0, Util.Remain(CS:GetDebuff("target", ID.BloodPlague, "HARMFUL|PLAYER"), 15) - GCD)
    local hornDur = math.max(0, Util.Remain(CS:GetBuff("player", ID.WinterHorn, "HELPFUL"), 120) - GCD)
    -- 10-18：删除 gargoyleUp(66803 荒芜误标) 与 scourgeStacks(67383 不洁之力误标)；凋零/天灾不再依赖

    local gargoyleCd = Knows(ID.Gargoyle) and (CS:GetSpellCD(ID.Gargoyle) or 0) or 999
    local knowsEmpower = Knows(ID.EmpowerRune)
    local empowerCd = knowsEmpower and (CS:GetSpellCD(ID.EmpowerRune) or 0) or 0
    local armyCd = cd(ID.ArmyDead)
    local dndCd = cd(ID.DeathDecay)
    local dndRune = 1
    local bloodProc = CS:GetBuff("player", ID.DnDBloodProc, "HELPFUL|PLAYER") or 0
    if bloodProc ~= 0 then dndRune = 0 end
    local hornCd = cd(ID.WinterHorn)
    local pestilenceCd = cd(ID.Pestilence)
    local raiseDeadCd = cd(ID.RaiseDead)
    local ghoulFrenzyCd = cd(ID.GhoulFrenzy)

    local presence = GetShapeshiftForm and GetShapeshiftForm() or 0
    local inUnholy = (CS:GetBuff("player", ID.UnholyPresence, "HELPFUL") or 0) ~= 0
    local inBlood = (CS:GetBuff("player", ID.BloodPresence, "HELPFUL") or 0) ~= 0
    if not inUnholy and not inBlood then
        inUnholy, inBlood = presence == 3, presence == 1
    end

    local tapWindow = lastBloodTapTime and (now - lastBloodTapTime) < 1.5

    -- 脱战/无目标：召宠、补骨盾、补号角
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        if not hasPet and raiseDeadCd <= CastWindow then
            return ID.RaiseDead
        end
        -- 白骨之盾：脱战续上（== 0 才补，无时长哨兵 -1 视为在身不重复补）
        if not inCombat and cd(ID.BoneShield) <= CastWindow and uRune + dRune > 0
            and (CS:GetBuff("player", ID.BoneShield, "HELPFUL") or 0) == 0 then
            return ID.BoneShield
        end
        if hornDur <= 0 and hornCd <= CastWindow then
            return ID.WinterHorn
        end
        return ID.StartAttack
    end

    -- 自动打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打，
    -- 维扎克斯灼热烈焰按打断号轮流；心灵冰冻为DK基础打断技、无资源消耗，
    -- cd() 内含 IsSpellKnown 守卫（未学恒999不误推）；取名走 UnitCastingInfo/UnitChannelInfo
    if inCombat and autoInterrupt and cd(ID.MindFreeze) <= CastWindow then
        -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
        local otSeat = APL:GetOffTargetKickSeat(inBossFight)
        if otSeat then
            return otSeat
        end
        local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if not casting then
            casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        end
        if casting and (not notInterruptible) and APL:ShouldKick(casting, inBossFight) then
            return ID.MindFreeze
        end
    end

    -- 亡者复生（10-18 上移）：宠物不在（死掉/未召）立即重召——邪DK食尸鬼是核心输出，
    -- 把 hasPet 探针排在打断之后、循环很前，避免整场少个宠物
    if not hasPet and raiseDeadCd <= CastWindow then
        return ID.RaiseDead
    end

    if inCombat and not readyAny then openerDone = true end
    local laxPhase = not openerDone

    -- 技能卡关闭后也解除对应的攒符能和留符文限制。
    local skills = LiuyueChrono.RotationSkills
    local function allowed(id)
        return not skills or not skills.Allowed or skills.Allowed(plan, id)
    end
    gargoyleAllowed = gargoyleAllowed and gargoyleCd < 999 and allowed(ID.Gargoyle)
    if not inCombat and cd(ID.BoneShield) <= CastWindow and allowed(ID.BoneShield)
        and (CS:GetBuff("player", ID.BoneShield, "HELPFUL") or 0) == 0
        and uRune + dRune > 0 then return ID.BoneShield end
    local meleeName = Util.SpellName(ID.BloodStrike) or "鲜血打击"
    local meleeRange = IsSpellInRange and IsSpellInRange(meleeName, "target")
    local inMelee = meleeRange == 1 or meleeRange == true
        or (meleeRange == nil and Util.WithinYards and Util.WithinYards("target", 5))
    local aoeCount, fresh, unsafe, added, missing = 1, false, false
    if inCombat then
        if rule then
            if inMelee and rule.units[targetName] then aoeCount, fresh, unsafe, added, missing = Nearby(rule, now) end
        else
            aoeCount = APL:GetEnemyCount(10)
        end
    end
    local manual, single = LiuyueChrono:IsManualAOE(), LiuyueChrono:IsForceSingle()
    local canSplash = not unsafe and (not rule or (rule.units[targetName]
        and (not APL.IsAOEIgnoredUnit or not APL:IsAOEIgnoredUnit("target"))))
    local inAOE = (manual or aoeCount >= aoeThreshold) and not single and canSplash
    -- 双目标时只传播双病；血沸及双手邪的地板仍按用户设定的群攻阈值。
    local spread = inAOE or (rule and aoeCount >= 2 and not single and canSplash)
    local finish = rule and Util.TargetDeadTime and (Util.TargetDeadTime() or 999) <= 10
    local lift = enc == 662 and targetName == rule.boss and not finish and LiuyueChrono:GetSpecConfig("raidFlight")~=false and BeforeFlight(now)
    local coilName = Util.SpellName(ID.DeathCoil) or "凋零缠绕"
    local coilRange = IsSpellInRange and IsSpellInRange(coilName, "target")
    local coilReady = RunicPower >= 40 and cd(ID.DeathCoil) <= CastWindow
        and (coilRange == 1 or coilRange == true) and (not IsUsableSpell or IsUsableSpell(ID.DeathCoil))
    local runicMax = UnitPowerMax and UnitPowerMax("player", 6) or 100

    -- 进战途中重载时，按实际冷却起点还原一次。正常施法事件优先，切红后不重复建任务。
    if not gargoyleUntil and inCombat and inBossFight and gargoyleCd > 10 and gargoyleCd <= 180 then
        local start, duration
        if GetSpellCooldown then start, duration = GetSpellCooldown(ID.Gargoyle) end
        if start and start > 0 and duration and duration > 30 then
            StartGargoyle(start)
        elseif not GetSpellCooldown then
            StartGargoyle(now - (180 - gargoyleCd))
        end
    end
    local flying = gargoyleUntil and now < gargoyleUntil
    if inBlood and not flying then returnToBlood = false end
    local saveForGargoyle = gargoyleAllowed and not flying and gargoyleCd <= 8
    local prepareGreen = gargoyleAllowed and not flying and gargoyleCd <= 10
    if prepareGreen and inCombat and not inUnholy and not keepUnholyPresence then
        local name = UnitName and UnitName("target") or ""
        local dummy = name:find("假人", 1, true) or name:find("木桩", 1, true) or name:find("Dummy", 1, true)
        local left = not dummy and Util.TargetDeadTime and Util.TargetDeadTime()
        if left and left > 0 and left < gargoyleCd + 8 then
            prepareGreen = false
            if left <= gargoyleCd then saveForGargoyle = false end
        end
    end
    local wantGreen = (keepUnholyPresence or prepareGreen) and not inUnholy
    if not inCombat and wantGreen and cd(ID.UnholyPresence) <= CastWindow
        and RuneOK(bRune, uRune, fRune, dRune, 0, 1, 0) then
        return ID.UnholyPresence
    end

    local icyKnown = Knows(ID.IcyTouch) and allowed(ID.IcyTouch)
    local plagueKnown = Knows(ID.PlagueStrike) and allowed(ID.PlagueStrike)
    local icyRange = icyKnown and IsSpellInRange and IsSpellInRange(Util.SpellName(ID.IcyTouch) or "冰冷触摸", "target")
    local canIcy = icyKnown and icyRange ~= 0 and icyRange ~= false
    local canPlague = plagueKnown and inMelee
    local step = inUnholy and 1 or 1.5
    -- 留出两到三个公共冷却，双病相邻时再提前一拍。持续时间已扣本次 GCD。
    local safety = 3.75 + CastWindow + (step - 1)
    local bothSoon = frostFeverDur <= safety + step and bloodPlagueDur <= safety + step
    local needIce = canIcy and (frostFeverDur <= safety or bothSoon)
    local needBlood = canPlague and (bloodPlagueDur <= safety or bothSoon)

    -- 分流只能激活已消耗的血槽。只差一枚、且能立即用于明确动作时才出。
    local function CanTap()
        return inCombat and inBossFight and sceneBurstOK and bloodSpent and not tapWindow
            and allowed(ID.BloodTap) and cd(ID.BloodTap) <= CastWindow and (not IsUsableSpell or IsUsableSpell(ID.BloodTap))
    end
    -- 单枚冰、邪或死亡符文就能补病。两病同时告急时，先补能施放且更早到期的那个。
    local iceReady = needIce and fRune + dRune > 0 and cd(ID.IcyTouch) <= CastWindow
    local bloodReady = needBlood and uRune + dRune > 0 and cd(ID.PlagueStrike) <= CastWindow
    if bloodReady and (not iceReady or bloodPlagueDur < frostFeverDur) then
        return saveForGargoyle and ID.M_PlagueSave or ID.PlagueStrike
    end
    if iceReady then
        if laxPhase and frostFeverDur <= 0 and burstOK then return ID.M_IcyTouchBurst end
        return saveForGargoyle and ID.M_IcyTouchSave or ID.IcyTouch
    end

    if burstOK and inCombat and inBossFight and not readyAny and knowsEmpower
        and empowerCd <= CastWindow and allowed(ID.EmpowerRune) then
        return ID.EmpowerRune
    end
    if ((needIce and fRune + dRune == 0 and nextF > math.max(CastWindow, frostFeverDur - CastWindow))
        or (needBlood and uRune + dRune == 0 and nextU > math.max(CastWindow, bloodPlagueDur - CastWindow)))
        and CanTap() then
        return ID.BloodTap
    end

    -- 下一枚同色符文赶不上续病，才为该病留现有符文。死亡符文统一由 RuneOK 分配。
    local runeWindow = 10 + CastWindow
    local reserveF = icyKnown and frostFeverDur <= runeWindow and nextF > frostFeverDur - safety and 1 or 0
    local reserveU = plagueKnown and bloodPlagueDur <= runeWindow and nextU > bloodPlagueDur - safety and 1 or 0
    local function SafeCost(b, u, f, extra)
        local deaths = dRune + (extra or 0)
        local keep = math.min(deaths, math.max(0, reserveF - fRune) + math.max(0, reserveU - uRune))
        return RuneOK(bRune, math.max(0, uRune - reserveU), math.max(0, fRune - reserveF), deaths - keep, b, u, f)
    end
    local function TapFor(b, u, f)
        return not SafeCost(b, u, f) and SafeCost(b, u, f, 1) and CanTap()
    end
    local diseasesSafe = not needIce and not needBlood
    -- 绿脸用邪符文，红脸用血符文。没有资源时保留切红意图，让其他技能继续工作。
    if wantGreen and SafeCost(0, 1, 0) and cd(ID.UnholyPresence) <= CastWindow then
        return ID.UnholyPresence
    end
    if inCombat and gargoyleAllowed and not flying and not lift and RunicPower >= 60 and gargoyleCd <= CastWindow then
        return burstOK and ID.M_GargoyleBurst or ID.Gargoyle
    end
    if inCombat and inBossFight and returnToBlood and not flying and not keepUnholyPresence
        and not prepareGreen and not inBlood and diseasesSafe and Knows(ID.BloodPresence) then
        if SafeCost(1, 0, 0) and cd(ID.BloodPresence) <= CastWindow then return ID.BloodPresence end
        if TapFor(1, 0, 0) then return ID.BloodTap end
    end
    if hornDur <= 0 and hornCd <= CastWindow then return ID.WinterHorn end

    local dndActive = inCombat and useDeathDecay and inMelee and (not twoHand or inAOE)
        and canSplash and dndCd < 999 and allowed(ID.DeathDecay)

    -- 2+1：两组冰邪后，下一组优先凋零。只锁到冷却结束仍补不回的颜色；
    -- 缺少某色时不阻塞其他多余符文。啜血触发时只留邪，紧急补病已在上方处理。
    local paired = lastDnD and usedF >= 2 and usedU >= 2
    local reserveDnD = dndActive and dndCd <= (paired and 10 or 8)
    local holdB = reserveDnD and dndRune == 1 and nextB > dndCd and 1 or 0
    local holdF = reserveDnD and dndRune == 1 and nextF > dndCd and 1 or 0
    local holdU = reserveDnD and nextU > dndCd and 1 or 0
    -- 狂乱、骨盾都能消耗暗病最后一枚邪符文。下一枚即使能赶上凋零，
    -- 若交完地板紧接着要续暗病，也要给暗打留另一枚。
    local afterDnD = dndActive and dndCd < 10 and plagueKnown and reserveU == 0
        and bloodPlagueDur <= 10 + safety and bloodPlagueDur <= dndCd + safety + step * 2
    local function CanSpend(b, u, f, extra, renewPlague)
        if decayPlan and afterDnD and u > 0 and not renewPlague
            and not SafeCost(b, u + (nextU <= dndCd and 1 or 2), f, extra) then return false end
        if not SafeCost(b, u, f, extra) then return false end
        if not reserveDnD then return true end
        local deaths = dRune + (extra or 0)
        local function deficit(bc, uc, fc)
            return math.max(0, holdB + bc - bRune)
                + math.max(0, reserveU + holdU + uc - uRune)
                + math.max(0, reserveF + holdF + fc - fRune)
        end
        return deficit(b, u, f) <= math.max(deaths, deficit(0, 0, 0))
    end
    -- P7 第一次合流时先传染再铺地板，只有一枚血符文且凋零就绪则先铺。
    -- 新波次看副目标实际双病，不等上波的 20 秒计时。旧副本仍用原节流。
    if inMelee and spread and frostFeverDur > step and bloodPlagueDur > step
        and pestilenceCd <= CastWindow and allowed(ID.Pestilence) and CanSpend(1, 0, 0) then
        if SpreadDue(rule, now, fresh, added, missing) then
            return ID.Pestilence
        end
    end

    -- P7 单体开场只有确实能打天灾并有增效重置时才让一拍。聚怪、临死或失去条件就立即铺。
    if rule and rule.first and elapsed <= rule.first and not lastDnD and usedF < 2 and usedU < 2
        and dndActive and not spread and not finish and burstOK and knowsEmpower
        and empowerCd <= CastWindow and allowed(ID.EmpowerRune) and not decayPlan
        and frostFeverDur > 0 and bloodPlagueDur > 0 and SafeCost(0, 1, 1)
        and cd(ID.ScourgeStrike) <= CastWindow and allowed(ID.ScourgeStrike) then
        return saveForGargoyle and ID.M_ScourgeSave or ID.ScourgeStrike
    end
    -- 夜之魇将起飞时为骷髅留地板。单体最多等五秒，怪已聚拢或手动群攻立即恢复。
    if dndActive and dndCd <= CastWindow and (not lift or spread) then
        if SafeCost(dndRune, 1, dndRune) then return ID.DeathDecay end
        if diseasesSafe and TapFor(dndRune, 1, dndRune) then return ID.BloodTap end
    end

    -- 引导期间无法补病。双病留出整段引导和衔接时间。
    if burstOK and inCombat and inBossFight and armyCd <= CastWindow and allowed(ID.ArmyDead)
        and not lift and not finish and not unsafe
        and (not rule or ((not rule.fast or elapsed >= 35) and not inAOE and inMelee and (not dndActive or lastDnD or elapsed > 15)))
        and (not gargoyleAllowed or gargoyleCd > CastWindow)
        and (not GetUnitSpeed or GetUnitSpeed("player") == 0)
        and (not icyKnown or frostFeverDur > 5 + step)
        and (not plagueKnown or bloodPlagueDur > 5 + step)
        and SafeCost(1, 1, 1) then
        return ID.M_ArmyBurst
    end

    -- 工程手套 / 萨隆邪铁炸弹：加速窗口对齐天灾打击。手套先过 GlovesUsable
    -- （空槽/普通手套读数恒 0），炸弹先过 GetItemCount——没带的人不推，
    -- 否则图标闩死在手套位上再也走不到天灾
    if burstOK then
        local glovesCD = GlovesUsable() and (CS:GetItemCD(10) or 999) or 999
        local bombCD = 999
        if (GetItemCount(ID.SaroniteBomb) or 0) > 0 then
            bombCD = CS:GetBagItemCD(ID.SaroniteBomb) or 999
        end
        if math.min(glovesCD, bombCD) <= CastWindow then
            return ID.M_Gloves
        end
    end

    -- 补盾只占用确定的空档。分流后仍按实际符文和疾病重新判定，不绑定连放宏。
    -- 只有分流成功且死亡符文可用才承接分流意图。天鬼、切脸、补病和就绪凋零先行。
    local shieldPending = shieldTapAt and now - shieldTapAt <= 2.5
        and lastBloodTapTime and lastBloodTapTime >= shieldTapAt and dRune > 0
    local shieldCD = cd(ID.BoneShield)
    local shieldLeft = shieldCD <= 12 and (CS:GetBuff("player", ID.BoneShield, "HELPFUL") or 0) or -1
    local shieldSoon = shieldCD <= 12 and shieldLeft >= 0 and shieldLeft <= 12 and allowed(ID.BoneShield)
    if shieldSoon and inCombat and inBossFight and inMelee and sceneBurstOK and not saveForGargoyle and not prepareGreen
        and not finish and not lift and not wantGreen and (not returnToBlood or flying or keepUnholyPresence)
        and frostFeverDur > safety + step * 2 and bloodPlagueDur > safety + step * 2
        and (not dndActive or dndCd > step * 2 + CastWindow)
        and shieldCD <= CastWindow and shieldLeft == 0 then
        -- 凋零在一轮符文内转好时，额外确认消耗后仍够铺地板（死亡符文只算一次）。
        local function ShieldSafe(extra)
            if not CanSpend(0, 1, 0, extra) then return false end
            if not dndActive or dndCd >= 10 then return true end
            -- 准备分流时，不能把即将被激活的同一枚血符文再次算给凋零。
            local b = extra == 0 and nextB <= dndCd and 0 or dndRune
            local f = nextF <= dndCd and 0 or dndRune
            -- 凋零之后紧接暗病时，还要留下能打暗影打击的另一枚符文。
            local unholy = (nextU <= dndCd and 1 or 2) + (afterDnD and 1 or 0)
            return SafeCost(b, unholy, f, extra)
        end
        if (shieldPending or not tapWindow) and ShieldSafe(0) then
            return ID.BoneShield
        end
        if not shieldPending and CanTap() and ShieldSafe(1) then
            shieldTapAt = now
            return ID.BloodTap
        end
    end


    -- 狂乱可以独立续。宠物身上的无时长光环为 -1，不反复补。
    if inCombat and inBossFight and hasPet and allowed(ID.GhoulFrenzy) and ghoulFrenzyCd <= CastWindow and diseasesSafe
        and not saveForGargoyle then
        local frenzy = CS:GetBuff("pet", ID.GhoulFrenzy, "HELPFUL|PLAYER") or 0
        if frenzy >= 0 and frenzy <= GCD + step + CastWindow then
            if CanSpend(0, 1, 0) then return ID.GhoulFrenzy end
            if not reserveDnD and not shieldSoon and TapFor(0, 1, 0) then return ID.BloodTap end
        end
    end

    if coilReady and (not saveForGargoyle or RunicPower >= 100)
        and (not inMelee or reserveDnD or RunicPower >= math.max(80, runicMax - 15))
        and (not saveForGargoyle or RunicPower - 40 >= 60) then
        return ID.DeathCoil
    end

    if inMelee and inAOE and CanSpend(1, 0, 0)
        and (aoeCount >= 3 or manual) and cd(ID.BloodBoil) <= CastWindow and allowed(ID.BloodBoil) then
        return saveForGargoyle and ID.M_BoilSave or ID.BloodBoil
    end

    -- 已按到期时间预留双病，只扣实际成本，避免同一枚符文被重复预留。
    if inMelee and not decayPlan and frostFeverDur > 0 and bloodPlagueDur > 0
        and CanSpend(0, 1, 1) and cd(ID.ScourgeStrike) <= CastWindow and allowed(ID.ScourgeStrike) then
        return saveForGargoyle and ID.M_ScourgeSave or ID.ScourgeStrike
    end

    -- 凋零邪按各自颜色花掉多余符文；有效距离内才补暗影打击。
    if decayPlan then
        if canPlague and CanSpend(0, 1, 0, nil, true) and cd(ID.PlagueStrike) <= CastWindow then
            return saveForGargoyle and ID.M_PlagueSave or ID.PlagueStrike
        end
        if canIcy and CanSpend(0, 0, 1) and cd(ID.IcyTouch) <= CastWindow then
            return saveForGargoyle and ID.M_IcyTouchSave or ID.IcyTouch
        end
    end
    local bloodCost = (dndActive or decayPlan or saveForGargoyle or tapWindow or laxPhase) and 1 or 2
    if inMelee and CanSpend(bloodCost, 0, 0) and allowed(ID.BloodStrike) and cd(ID.BloodStrike) <= CastWindow then
        return saveForGargoyle and ID.M_BloodSave or ID.BloodStrike
    end

    if not saveForGargoyle and coilReady then return ID.DeathCoil end

    return ID.StartAttack
end

-- ============================================================
-- 邪DK动作席位表
-- 2026-10-21 对齐一键宏重写：
--   ① 宏尾全程绑定「/cast !符文打击」(off-GCD·每次按键自动泄符能，对齐宏尾三连的符文打击)，
--      省掉占GCD的凋零缠绕泄符能；石像鬼攒符能期由 GetNextSpell 走 saveForGargoyle 变体抑制。
--   ② 技能名一律 spn(GetSpellInfo) 动态取服务器真名(免疫时光服改名)——旧硬编码「血沸」
--      在时光服实为「血液沸腾」、静默失败(血DK已踩同款坑，见 BloodDK spn 注释)；「食尸鬼狂热」
--      宏作「食尸鬼狂乱」。fallback 用一键宏实测名。
--   ③ 凋零、石像鬼和凋零缠绕的席位不附带符文打击，避免预扣符能。
-- 宏尾统一带「符文打击 + 开平砍 + 让宠物打 + 宠物爪击」，省得食尸鬼站着不动
-- ============================================================
local function spn(id, fallback)
    local n = Util.SpellName(id)
    if n and n ~= "" then return n end
    return fallback
end
local IT   = spn(ID.IcyTouch, "冰冷触摸")
local PS   = spn(ID.PlagueStrike, "暗影打击")
local SS   = spn(ID.ScourgeStrike, "天灾打击")
local BS   = spn(ID.BloodStrike, "鲜血打击")
local BB   = spn(ID.BloodBoil, "血液沸腾")
local DC   = spn(ID.DeathCoil, "凋零缠绕")
local DND  = spn(ID.DeathDecay, "枯萎凋零")
local GARG = spn(ID.Gargoyle, "召唤石像鬼")
local GF   = spn(ID.GhoulFrenzy, "食尸鬼狂乱")
local PEST = spn(ID.Pestilence, "传染")
local RS   = spn(ID.RuneStrike, "符文打击")

-- 含符文打击的宏尾(常规泄符能) / 不含符文打击的宏尾(石像鬼攒符能期用)
local PET_CORE     = "\n/startattack [combat]\n/petattack [combat]\n/cast [@pettarget,exists] 爪击"
local PET_TAIL     = "\n/cast !" .. RS .. PET_CORE
local PET_TAIL_NORS = PET_CORE

-- 动作第 4 项直接交给 SetTexture。注册时先把技能 ID 转成贴图，缺失时留给按钮按宏内容解析。
local function SpellIcon(id)
    local icon = GetSpellTexture and GetSpellTexture(id)
    if icon and icon ~= 0 and icon ~= "" then return icon end
    if GetSpellInfo then
        local _, _, fallback = GetSpellInfo(id)
        if fallback and fallback ~= 0 and fallback ~= "" then return fallback end
    end
    return nil
end

local UNHOLY_DK_ACTIONS = {
    {ID.IcyTouch, "macro", "/cast " .. IT .. PET_TAIL},
    {ID.M_IcyTouchBurst, "macro", "/use 10\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast " .. IT .. PET_TAIL_NORS, SpellIcon(ID.IcyTouch)},
    {ID.PlagueStrike, "macro", "/cast " .. PS .. PET_TAIL},
    {ID.ScourgeStrike, "macro", "/cast " .. SS .. PET_TAIL},
    {ID.BloodStrike, "macro", "/cast " .. BS .. PET_TAIL},
    {ID.BloodBoil, "macro", "/cast " .. BB .. PET_TAIL},
    {ID.Pestilence, "macro", "/cast " .. PEST .. "\n/startattack"},
    {ID.DeathCoil, "macro", "/cast " .. DC .. PET_TAIL_NORS},
    {ID.DeathDecay, "macro", "/cast [@player] " .. DND},
    {ID.M_BoilSave, "macro", "/cast " .. BB .. PET_TAIL_NORS, SpellIcon(ID.BloodBoil)},
    {ID.Gargoyle, "macro", "/cast " .. GARG .. PET_TAIL_NORS},
    {ID.M_GargoyleBurst, "macro", "/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast " .. GARG .. PET_TAIL_NORS, SpellIcon(ID.Gargoyle)},
    {ID.ArmyDead, "macro", "/cast [nochanneling] 亡者大军"},
    -- 大爆发：手套+双饰品+种族全丢进去。宏首 /cqs 清一下技能队列，免得排着的
    -- 普通技能把大军那一下顶掉；**宏尾不加 /cqs**——大军是读条技，
    -- 尾部 /cqs 会把自己刚起的读条掐断
    {ID.M_ArmyBurst, "macro", "/cqs\n/use 10\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast 狂乱\n/cast [nochanneling] 亡者大军", SpellIcon(ID.ArmyDead)},
    -- 工程手套+炸弹（不带 /cqs：手套位可能在大军读条中推荐，掐不得）
    {ID.M_Gloves, "macro", "/use 10\n/use [@player] 萨隆邪铁炸弹", 133035},
    -- 石像鬼攒符能期变体（不绑符文打击，让符能攒到60召石像鬼；[4] 为技能贴图）
    {ID.M_IcyTouchSave, "macro", "/cast " .. IT .. PET_TAIL_NORS, SpellIcon(ID.IcyTouch)},
    {ID.M_PlagueSave, "macro", "/cast " .. PS .. PET_TAIL_NORS, SpellIcon(ID.PlagueStrike)},
    {ID.M_ScourgeSave, "macro", "/cast " .. SS .. PET_TAIL_NORS, SpellIcon(ID.ScourgeStrike)},
    {ID.M_BloodSave, "macro", "/cast " .. BS .. PET_TAIL_NORS, SpellIcon(ID.BloodStrike)},
    {ID.M_RuneStrike, "macro", "/cast !" .. RS .. "\n/startattack"},
    {ID.EmpowerRune, "spell", "符文武器增效"},
    {ID.BloodTap, "spell", "活力分流"},
    {ID.RaiseDead, "spell", "亡者复生"},
    {ID.MindFreeze, "spell", "心灵冰冻"},
    {ID.MindFreezeBoss1, "macro", "#showtooltip 心灵冰冻\n/cast [@boss1] 心灵冰冻"},
    -- 离目标打断扩展席位（boss2-5 + focus）：APL:GetOffTargetKickSeat 按命中令牌返回对应席位
    {-756, "macro", "#showtooltip 心灵冰冻\n/cast [@boss2] 心灵冰冻"},
    {-757, "macro", "#showtooltip 心灵冰冻\n/cast [@boss3] 心灵冰冻"},
    {-758, "macro", "#showtooltip 心灵冰冻\n/cast [@boss4] 心灵冰冻"},
    {-759, "macro", "#showtooltip 心灵冰冻\n/cast [@boss5] 心灵冰冻"},
    {-760, "macro", "#showtooltip 心灵冰冻\n/cast [@focus] 心灵冰冻"},
    {-762, "macro", "#showtooltip 心灵冰冻\n/target 维扎克斯将军\n/cast 心灵冰冻\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
    {ID.GhoulFrenzy, "macro", "/cast " .. GF},
    {ID.BoneShield, "spell", "白骨之盾"},
    {ID.WinterHorn, "spell", "寒冬号角"},
    {ID.UnholyPresence, "spell", "邪恶灵气"},
    {ID.BloodPresence, "spell", "鲜血灵气"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("unholy_dk", {
    meta = {
        class = "DEATHKNIGHT", tab = 3, order = 3, label = "邪DK",
        keyTalents = {
            -- 召唤石像鬼(51点天赋)、食尸鬼主宰(31点天赋)
            { tab = 3, spellID = 49206, name = "召唤石像鬼" },
            { tab = 3, spellID = 52143, name = "食尸鬼主宰" },
        },
    },
    ActionEntries = UNHOLY_DK_ACTIONS,
    name = "小六月（死亡骑士-邪恶）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoBurstNonBoss = false,
            autoInterrupt = true,
            useGargoyle = true,
            keepUnholyPresence = false,
            aoeThreshold = 3,
            useDeathDecay = true,
        }
    end,

    GetOptions = function()
        return {
            unholyHeader = {
                type = "header",
                name = "【邪DK专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "开怪冰触爆发宏/石像鬼爆发宏（饰品+种族），仅首领目标",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "小怪战也允许爆发宏",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            useGargoyle = {
                type = "toggle",
                name = "自动召唤石像鬼",
                desc = "首领场景允许爆发且符能达到60时召唤石像鬼。冷却即将结束时优先保留符能。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("useGargoyle") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useGargoyle", v) end,
            },
            keepUnholyPresence = {
                type = "toggle",
                name = "常驻邪恶灵气",
                desc = "关闭时在召唤石像鬼前准备邪恶灵气，石像鬼离场后等双病安全、符文可用再切鲜血灵气。勾选后保持邪恶灵气。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("keepUnholyPresence") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("keepUnholyPresence", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "达到阈值开启群攻（默认3）。P7 白名单双目标可提前传染，强制单体禁止传染。",
                min = 2, max = 6, step = 1,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 3 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            useDeathDecay = {
                type = "toggle",
                name = "铺枯萎凋零",
                desc = "目标进入近战范围后在脚下铺。凋零邪单体和多目标都可铺，双手邪只在多目标时铺。啜血期间仅需邪恶符文。",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("useDeathDecay") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useDeathDecay", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断（心灵冰冻）",
                desc = "目标读条时自动推荐心灵冰冻打断：非Boss战打断所有可打断施法，Boss战仅打断白名单关键法术；维扎克斯「灼热烈焰」按界面打断选择器轮流",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
