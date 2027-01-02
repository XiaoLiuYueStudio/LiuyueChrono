-- ============================================================
-- 武器战。优先保持撕裂，按近身目标、怒气和触发窗口选择致死、压制、风车及横扫。
-- 主动装备只由 AuxManager 调度，专精内不再直接推荐 /use 13 或 /use 14。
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
    Rend            = 47465,  -- 撕裂
    Overpower       = 7384,   -- 压制
    MortalStrike    = 47486,  -- 致死打击
    Bladestorm      = 46924,  -- 利刃风暴
    Slam            = 47475,  -- 猛击
    SweepingStrikes = 12328,  -- 横扫攻击
    Execute         = 47471,  -- 斩杀
    Charge          = 11578,  -- 冲锋
    Intercept       = 20252,  -- 拦截
    HeroicThrow     = 57755,  -- 英勇投掷
    Bloodrage       = 2687,   -- 血性狂暴
    Recklessness    = 1719,   -- 鲁莽
    ShatteringThrow = 64382,  -- 碎裂投掷
    ThunderClap     = 47502,  -- 雷霆一击
    BerserkerRage   = 18499,  -- 狂暴之怒
    Hamstring       = 1715,   -- 断筋
    Pummel          = 6552,   -- 拳击（打断技，需狂暴/防御姿态）
    GCD             = 61304,
    StartAttack     = 6603,
    TasteForBlood   = 60503,  -- 血之气息 buff
    SuddenDeath     = 52437,  -- 猝死 buff
    Heroism         = 32182,  -- 英勇
    Bloodlust       = 2825,   -- 嗜血
    Destroyer       = 1283507, -- 破坏能手 buff（自定义技能）
    -- 宏席位（负 ID）
    BladestormBurst = -420,   -- 利刃风暴爆发宏（种族+利刃风暴）
    PummelMacro     = -423,   -- 拳击姿态舞宏（战斗姿态切狂暴+拳击；后续伤害宏自动切回战斗姿态）
    CleaveQueue     = -427,   -- 顺劈排队席位（双目标+横扫CD中，平砍前补一发顺劈，0906）
}

-- 捆绑英勇打击宏席位（高怒单体）
local M_HS = {
    Rend = -401, Overpower = -402, MortalStrike = -403,
    Slam = -404, Execute = -405, Attack = -406,
}
-- 捆绑顺劈斩宏席位（高怒AOE）
local M_CL = {
    Rend = -411, Overpower = -412, MortalStrike = -413,
    Slam = -414, Execute = -415, Attack = -416,
}

-- ============================================================
-- 平砍计时（施法期间暂停累计）
-- ============================================================
local SwingTimer = { baseSpeed = 3.6, lastSwing = 0, pauseTotal = 0, isPaused = false }

local function getSwingRemain()
    SwingTimer.baseSpeed = UnitAttackSpeed("player") or SwingTimer.baseSpeed
    local remain = SwingTimer.baseSpeed - (GetTime() - SwingTimer.lastSwing - SwingTimer.pauseTotal)
    return math.max(0, remain)
end

local BladestormActive = false
local bladePeriod
local BladestormStart = 0
local combatStartTime = nil  -- 战斗时间追踪（场景爆发门控用，进战记录/脱战清空）
local bsHeldSince = nil      -- 剑刃风暴因等饰品触发而被持有的起始时刻（兜底超时计时，脱战/放出即清）
local BS_TRINKET_WAIT_MAX = 5  -- 等饰品触发的兜底上限（秒，10-06 用户拍板 5 秒）：超时/≥3目标/目标将死 立即放

-- 只在武器战评估时查看本场可攻击的近身单位。首领框、姓名板、队友目标按 GUID 合并。
local p7Boss = {
    [649]="莫加尔大王",[650]="屠龙者格鲁尔",[651]="玛瑟里顿",[652]="猎手阿图门",
    [653]="莫罗斯",[654]="贞节圣女",[655]="歌剧院",[656]="馆长",[657]="特雷斯坦·邪蹄",
    [658]="埃兰之影",[659]="虚空幽龙",[661]="玛克扎尔王子",[662]="夜之魇",[3762]="特里斯·黯血王子",
}
local byName = {["格鲁尔"]=650,["Shade of Aran"]=658,["Prince Tenris Mirkblood"]=3762}
for id,name in pairs(p7Boss) do byName[name]=id end
local packs = {
    [649]={["盲眼先知"]=true,["克洛什·火拳"]=true,["召唤者沃尔姆"]=true,["疯狂的基戈尔"]=true,["野蛮的魔能猎犬"]=true},
    [652]={["午夜"]=true},
    [655]={["罗密欧"]=true,["朱丽叶"]=true,["多萝茜"]=true,["胆小的狮子"]=true,["稻草人"]=true,
           ["铁皮人"]=true,["托托"]=true,["巫婆"]=true,["大灰狼"]=true},
}
local function encounter(name)
    local id=LiuyueChrono.currentEncounterID or 0
    if id>=100000 then id=id-100000 end
    if id==0 then id=byName[name] end
    if not p7Boss[id] or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return end
    local off=LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[p7Boss[id]] or off[name]) then return end
    return id
end

local wreathUntil=0
local function noCharge(now)
    if now<wreathUntil then return true end
    local id=LiuyueChrono.currentEncounterID
    if id~=658 and id~=100658 and byName[UnitName("target")]~=658 then return false end
    if (CS:GetDebuff("player",29946) or 0)~=0 or (CS:GetDebuff("player",29947) or 0)~=0 then return true end
    for i=0,5 do
        local u=i==0 and "target" or "boss"..i
        if UnitExists(u) then
            local cast=UnitCastingInfo(u)
            if cast=="烈焰花环" or cast=="火焰花环" or cast=="Flame Wreath" then return true end
        end
    end
    return false
end

local near={at=-1,seen={}}
local breakable={}
for _,id in ipairs({118,12824,12825,12826,28271,28272,61305,61721,61780,9484,9485,10955,
    6770,2070,11297,51724,3355,14308,14309,2637,18657,18658,20066,51514,710,18647,
    19386,24132,24133,27068,49011,49012,2094,6358,5782,6213,6215,33786}) do breakable[id]=true end
local function inspect(unit)
    if not UnitExists(unit) then return end
    local guid=UnitGUID(unit)
    if not guid or near.seen[guid] or not UnitCanAttack("player",unit) or UnitIsDeadOrGhost(unit) then return end
    if not (IsSpellInRange(near.strike,unit)==1 or (Util.WithinYardsStrict and Util.WithinYardsStrict(unit,8))
        or (not Util.WithinYardsStrict and CheckInteractDistance(unit,3))) then return end
    near.seen[guid]=true
    if guid~=near.guid and not UnitAffectingCombat(unit) then near.unsafe=true;return end
    if UnitDebuff then
        for i=1,40 do
            local name,_,_,_,_,_,_,_,_,id,oldID=UnitDebuff(unit,i)
            if not name then break end
            if breakable[id] or breakable[oldID] then near.unsafe=true;return end
        end
    end
    local name=UnitName(unit)
    local rules=LiuyueChrono.BossStrats
    if near.id and byName[name]~=near.id and not (near.adds and near.adds[name])
        and not (rules and rules.IsKarazhanAdd and rules:IsKarazhanAdd(near.id,name)) then return end
    local overrides=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    if APL:IsAOEIgnoredUnit(unit) or (overrides and overrides[name] and overrides[name].aoe==false)
        or (near.en and near.en.IsBlacklisted and near.en:IsBlacklisted(unit)) then return end
    near.count=near.count+1
    if guid==near.guid then near.valid=true end
end
local function nearbyCount(now,id)
    local guid=UnitGUID("target")
    if near.id~=id or near.guid~=guid or now-near.at>=.10 then
        near.at,near.id,near.guid=now,id,guid
        near.count,near.unsafe,near.valid=0,false,false
        near.adds=packs[id] or (LiuyueChrono.P7BurstHolds and LiuyueChrono.P7BurstHolds[id])
        near.strike=Util.SpellName(S.MortalStrike) or "致死打击"
        for k in pairs(near.seen) do near.seen[k]=nil end
        local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        near.en=en and en.IsActive and en:IsActive() and en or nil
        inspect("target")
        if near.en and near.en.Each then near.en:Each(inspect) end
        for token in pairs(APL.activePlates or {}) do inspect(token) end
        for i=1,5 do inspect("boss"..i) end
        inspect("focus")
    end
    return near.valid and near.count or 0,near.unsafe
end

-- 只跟踪命中当前装备的触发。直接复用 CombatState 的光环快照。
local procs={}
for _,item in ipairs({46038,47115,47303,47131,47464,40256,42987,44253,44254,44255,256069}) do
    local db=LiuyueChrono.Trinkets
    local record=db and db.ByItem and db:ByItem(item)
    if record and record.kind=="INTERNAL" then procs[item]=record.spells end
end
local function getEquippedPassiveTrinketProc()
    local equipped,shortest=false,nil
    for slot=13,14 do
        local id=GetInventoryItemID("player",slot)
        local ids=procs[id]
        if ids then
            equipped=true
            for j=1,#ids do
                local left=Util.Remain(CS:GetBuff("player",ids[j],"HELPFUL") or 0,5)
                if left>0 and (not shortest or left<shortest) then shortest=left end
            end
        end
    end
    return equipped,shortest~=nil,shortest or 0
end

-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
-- 只有实际打出组合中的猛击才保留短暂的英勇预算，主手挥出立即清除。
local slamOfferUntil,slamGuardUntil
local Manager = CreateFrame("Frame")
-- 平砍暂停计时：OnUpdate 仅在施法暂停期按需挂绑（见下方事件），空闲不常驻每帧
local function swingPauseUpdate(_, elapsed)
    if SwingTimer.isPaused then
        SwingTimer.pauseTotal = SwingTimer.pauseTotal + elapsed
    end
end
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("UNIT_SPELLCAST_START")
Manager:RegisterEvent("UNIT_SPELLCAST_STOP")
Manager:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:SetScript("OnEvent", function(self, event, ...)
    if not LiuyueChrono:IsSpecListening("arms_warrior") then return end   -- 关闭态/非武器战：静默短路
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        if not CombatLogGetCurrentEventInfo then return end
        local guid, event, spell, mainHand = Util.WarriorSwingEvent(CombatLogGetCurrentEventInfo())
        if spell==30004 and (event=="SPELL_CAST_START" or event=="SPELL_CAST_SUCCESS") then
            wreathUntil=math.max(wreathUntil,GetTime()+(event=="SPELL_CAST_SUCCESS" and 20 or 6))
        end
        playerGUID = playerGUID or UnitGUID("player")
        if not playerGUID or guid ~= playerGUID then return end
        if event=="SPELL_CAST_SUCCESS" and spell==S.Slam then
            local t=GetTime()
            if slamOfferUntil and t<=slamOfferUntil then slamGuardUntil=t+2.2 end
            slamOfferUntil=nil
        elseif event=="SPELL_AURA_REMOVED" and spell==S.Bladestorm then
            BladestormActive=false
        elseif mainHand then
            slamOfferUntil,slamGuardUntil=nil,nil
            SwingTimer.lastSwing = GetTime()
            SwingTimer.pauseTotal = 0
            SwingTimer.isPaused = false
            self:SetScript("OnUpdate", nil)
        elseif event == "SPELL_CAST_SUCCESS" and spell == S.Bladestorm then
            BladestormActive = true
            BladestormStart = GetTime()
            if GetSpellCooldown then
                local _,duration=GetSpellCooldown(S.Bladestorm)
                if duration and duration>=30 then bladePeriod=duration end
            end
            bsHeldSince = nil
        end
    elseif event == "UNIT_SPELLCAST_START" then
        if (...) == "player" then
            SwingTimer.isPaused = true
            self:SetScript("OnUpdate", swingPauseUpdate)
        end
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if (...) == "player" then
            SwingTimer.isPaused = false
            self:SetScript("OnUpdate", nil)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        SwingTimer.lastSwing = GetTime()
        SwingTimer.pauseTotal = 0
        SwingTimer.isPaused = false
        self:SetScript("OnUpdate", nil)
        slamOfferUntil,slamGuardUntil=nil,nil
        BladestormActive,BladestormStart,bladePeriod=false,0,nil
        combatStartTime,bsHeldSince,wreathUntil,near.at=nil,nil,0,-1
    end
end)
SwingTimer.lastSwing = GetTime()

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local function GetNextSpell()
    local now=GetTime()
    if BladestormActive then
        if now-BladestormStart<6 then return -761 end
        BladestormActive=false
    end
    local msWindow = 1
    local CastWindow = Util.CastWindow()
    local inCombat = UnitAffectingCombat("player")
    local hasTarget = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDeadOrGhost("target")
    local isBoss = APL:IsBossFight()
    local enc=isBoss and hasTarget and encounter(UnitName("target"))
    local inMeleeRange = hasTarget and (IsSpellInRange(Util.SpellName(S.MortalStrike) or "致死打击", "target") == 1)
    local gcdRemain = CS:GetSpellCD(S.GCD) or 0
    local win = CastWindow
    local function cd(id)
        return Util.CD(id, gcdRemain)
    end
    local rage = UnitPower("player", 1) or 0

    -- 战斗时间追踪（进战记录/脱战清空，供场景爆发门控使用）
    if inCombat and not combatStartTime then
        combatStartTime = GetTime()
    elseif not inCombat then
        combatStartTime = nil
        bsHeldSince = nil
    end
    local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0

    -- ==================== Boss场景爆发门控（与盗贼延迟BF同源：BossStrats策略表）====================
    -- 基尔加丹(729)：起始3个虚空使者不开爆发，切目标到Boss本体才放行（Util.SceneBurstOK 公共门控）
    -- 穆鲁(728)：利刃风暴同剑刃乱舞延迟爆发，等小怪波≥time秒且≥minAOE目标（共用delayedBF字段）
    -- 只认显式声明 armsBlade 的策略（10-06）：加亚莱/哈尔拉兹的 delayedBF 是给敏锐贼剑刃乱舞写的,
    -- 无差别读会把战士大风车 held 到 36秒+3目标(兜底96秒)，快团整场零大风车（跨专精泄漏 bug）
    local sceneBurstOK = Util.SceneBurstOK()  -- 压制全部爆发（鲁莽+利刃风暴）
    local sceneBladeOK = true                 -- 仅压制利刃风暴（延迟爆发场景）
    if inCombat and isBoss then
        local strategy = LiuyueChrono.BossStrats:GetStrategy(UnitName("target") or "", LiuyueChrono.currentEncounterID or 0)
        if strategy and strategy.delayedBF and strategy.delayedBF.armsBlade then
            local dTime = strategy.delayedBF.time or 25
            local dMinAOE = strategy.delayedBF.minAOE or 3
            -- 兜底：长时间未触发（超时60秒）或Boss将死（≤20秒）→ 无条件放行（同战斗贼口径）
            local dFallback = combatTime >= dTime + 60 or Util.TargetDeadTime() <= 20
            -- 场景机制计数用 Raw（09-29）：穆鲁利刃风暴延迟爆发窗口是 Boss 时序，
            -- 不该被单体输出键掐成 0（否则只能等 60秒 / TTD≤20 兜底放行）
            sceneBladeOK = (combatTime >= dTime and APL:GetEnemyCountRaw(8) >= dMinAOE) or dFallback
        end
    end

    -- 自动打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打。
    -- 武器战常驻战斗姿态，拳击需狂暴/防御姿态 → 用姿态舞宏 S.PummelMacro(-423)：
    -- 战斗姿态下先切狂暴再拳击，后续伤害宏 [stance:2/3]!战斗姿态 自动切回；
    -- 拳击消耗10怒气、近战射程（inMeleeRange 门控防超距空推）。
    -- 维扎克斯「灼热烈焰」排除（2026-10-11）：将军轮流打断改由增强萨承担，武器战不再为
    -- 灼热烈焰切姿态（姿态舞损耗输出），其余白名单法术与小怪打断照常。
    if inCombat and inMeleeRange and LiuyueChrono:GetSpecConfig("autoInterrupt")
        and rage >= 10 and cd(S.Pummel) <= win then
        local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if not casting then
            casting, _, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        end
        if casting and (not notInterruptible) and casting ~= APL.VEZAX_FLAME
            and APL:ShouldKick(casting, isBoss) then
            return S.PummelMacro
        end
    end

    local soloBurst=not APL:IsInGroup()
    local canBurst=sceneBurstOK and (isBoss or soloBurst or LiuyueChrono:GetSpecConfig("autoBurstNonBoss"))
        and LiuyueChrono:GetSpecConfig("autoBurst")~=false and LiuyueChrono:GetSpecConfig("enableAutoBurst")~=false
    -- 鲁莽不为高怒强切姿态，已有增益时不重复推荐。
    if canBurst and hasTarget and LiuyueChrono:GetSpecConfig("autoRecklessness")~=false
        and IsSpellKnown(S.Recklessness) and LiuyueChrono.RotationSkills.Allowed("arms_warrior",S.Recklessness)
        and cd(S.Recklessness)<=win and (CS:GetBuff("player",S.Recklessness,"HELPFUL") or 0)==0
        and (not inCombat or rage<=10) then return S.Recklessness end

    -- 距离判定（冲锋/拦截/英勇投掷）
    if hasTarget then
        local chargeCD = cd(S.Charge)
        local interceptCD = cd(S.Intercept)
        local heroThrowCD = cd(S.HeroicThrow)

        -- 自动冲锋接近总开关（autoCharge，默认开）：关闭后助手不推荐冲锋/拦截，由用户自己手动接近；
        -- 英勇投掷（远程起手）另有独立开关 autoHeroicThrow。判据 ~= false 兼容旧存档 nil（视为开启）。
        local autoCharge = LiuyueChrono:GetSpecConfig("autoCharge") ~= false
        if autoCharge and not inMeleeRange and not noCharge(now) and IsSpellInRange(Util.SpellName(S.Charge) or "冲锋", "target") == 1 then
            if chargeCD <= win then
                return S.Charge
            end
            if rage >= 10 and chargeCD < 17 and chargeCD > win and interceptCD <= win then
                return S.Intercept
            end
        end

        -- 英勇投掷远程起手开关（autoHeroicThrow，默认开）：独立于 autoCharge；关闭后够不着 Boss 也不推荐。判据 ~= false 兼容旧存档 nil
        local autoHeroicThrow = LiuyueChrono:GetSpecConfig("autoHeroicThrow") ~= false
        if autoHeroicThrow and isBoss and heroThrowCD <= win and not inMeleeRange then
            return S.HeroicThrow
        end
    end

    -- 血性狂暴（阈值 70：与狂暴战一致）
    if rage < 70 and cd(S.Bloodrage) <= win then
        return S.Bloodrage
    end

    -- 断筋PvP（敌对玩家+近身+无debuff）
    if hasTarget and UnitIsPlayer("target") and UnitCanAttack("player", "target") and inMeleeRange then
        local rawHam = CS:GetDebuff("target", S.Hamstring, "HARMFUL")
        local hamRem = (rawHam == -1) and 10 or math.max(0, rawHam - gcdRemain)
        if hamRem <= 0 and cd(S.Hamstring) <= win then
            return S.Hamstring
        end
    end

    if not inCombat or not hasTarget or not inMeleeRange then return S.StartAttack end

    local hp = APL:GetHPPercent("target")
    local rawTfB = CS:GetBuff("player", S.TasteForBlood, "HELPFUL|PLAYER") or 0
    local TfBDUr = (rawTfB == -1) and 5 or math.max(0, rawTfB - gcdRemain)
    local hasTfB = (TfBDUr > 0 or rawTfB == -1)
    local rawSD = CS:GetBuff("player", S.SuddenDeath, "HELPFUL|PLAYER") or 0
    local suddenRemain = math.max(0, Util.Remain(rawSD, 5) - gcdRemain)
    local hasSD = suddenRemain > 0
    local rawRend = CS:GetDebuffMine("target", S.Rend) or 0
    local hasRend = rawRend == -1 or rawRend > gcdRemain
    local rawSS = CS:GetBuff("player", S.SweepingStrikes, "HELPFUL|PLAYER") or 0
    local hasSS = rawSS == -1 or rawSS > gcdRemain
    local destroyerRaw, destroyerStacks = CS:GetBuff("player", S.Destroyer, "HELPFUL|PLAYER")
    local destroyerRemain = math.max(0, Util.Remain(destroyerRaw or 0, 10) - gcdRemain)
    destroyerStacks = destroyerStacks or 0
    local targetDeadTime = Util.TargetDeadTime()
    local swingRemain = getSwingRemain()
    local _, offhandSpeed = UnitAttackSpeed("player")
    local isOffhand = offhandSpeed and offhandSpeed > 0
    local rendCD = cd(S.Rend)
    local function allowed(id)
        return LiuyueChrono.RotationSkills.Allowed("arms_warrior", id)
    end
    local opCD = allowed(S.Overpower) and cd(S.Overpower) or math.huge
    local msCD = allowed(S.MortalStrike) and cd(S.MortalStrike) or math.huge
    local bsCD = cd(S.Bladestorm)
    local ssCD = cd(S.SweepingStrikes)
    local slamCD = cd(S.Slam)
    local exeCD = cd(S.Execute)
    local tcCD = cd(S.ThunderClap)

    -- P7 实际聚怪才顺劈，其他副本沿用原有场景优先级。
    local forced
    if not enc then forced=APL:GetSceneAOEOverride(2) end
    local aoMode=LiuyueChrono:GetAOEMode(forced)
    local count,unsafe,nearby
    if enc then
        count,unsafe=nearbyCount(now,enc)
    else
        nearby=APL:GetEnemyCount(8)
        count=(APL.GetSceneEnemyCount and APL:GetSceneEnemyCount(10)) or nearby
    end
    local intoCleaveMode=not unsafe and (aoMode=="aoe" or (aoMode=="smart"
        and LiuyueChrono:GetSpecConfig("smartAOE") and (nearby or count)>=(LiuyueChrono:GetSpecConfig("aoeThreshold") or 2)))
    local useCleave=intoCleaveMode and (not hasSS or count>=3)
    -- 英勇和顺劈只有宏动作，技能开关按动作栏中的实际宏编号检查。
    local strikeSeat=useCleave and M_CL.Attack or M_HS.Attack
    local strikeCost=useCleave and 20 or 15
    local nearSwing=not SwingTimer.isPaused and swingRemain<=.4
    local reserveWindow=math.max(1.5,swingRemain-gcdRemain+win)
    local rendSoon=targetDeadTime>6 and rawRend~=-1 and rawRend-gcdRemain<=reserveWindow
        and allowed(S.Rend) and LiuyueChrono.RotationSkills.Learned("撕裂",S.Rend)
    local earlyHS=not isOffhand and not useCleave
    local gate=LiuyueChrono.StrikeFloor and LiuyueChrono:StrikeFloor(useCleave) or 0
    if earlyHS and gate<=0 then
        local lust=(CS:GetBuff("player",2825,"HELPFUL") or 0)~=0 or (CS:GetBuff("player",32182,"HELPFUL") or 0)~=0
        local custom=tonumber(LiuyueChrono:GetSpecConfig(lust and "heroicLustFloor" or "heroicFloor")) or 0
        gate=custom>0 and custom or (lust and 50 or 65)
    end
    if gate<=0 then gate=isOffhand and 40 or 65 end
    local function reserve(id)
        return math.max(id~=S.MortalStrike and msCD<=reserveWindow and 30 or 0,
            id~=S.Overpower and hasTfB and opCD<=reserveWindow and 5 or 0,
            id~=S.Rend and rendSoon and 10 or 0)
    end
    local hsQueued=IsCurrentSpell and IsCurrentSpell(47450)
    local clQueued=IsCurrentSpell and IsCurrentSpell(47520)
    local queued=hsQueued or clQueued
    if queued and ((clQueued and (unsafe or not intoCleaveMode)) or not allowed(clQueued and M_CL.Attack or M_HS.Attack)
        or (nearSwing and rage<(clQueued and 20 or 15)+math.max(15,reserve()))) then return -428 end
    local function canQueue(id,cost)
        if queued or SwingTimer.isPaused or not allowed(strikeSeat) then return false end
        return (earlyHS or nearSwing or (enc and rage>=85)) and rage>=math.max(gate,cost+strikeCost+reserve(id))
    end
    local function autoSelectSpell(id,hsId,clId,cost)
        if canQueue(id,cost or 0) then return useCleave and clId or hsId end
        return id
    end

    local aoeBlade=intoCleaveMode and (count>=2 or aoMode=="aoe")
    local bladeSoon=canBurst and not unsafe and sceneBladeOK and bsCD<=2 and targetDeadTime>3
        and LiuyueChrono:GetSpecConfig("autoBladestorm") and IsSpellKnown(S.Bladestorm) and allowed(S.Bladestorm)
    local bladeReady=bladeSoon and bsCD<=win
    local canOverpower=hasTfB and opCD<=win and rage>=5
    local urgentOverpower=canOverpower and (TfBDUr<=(enc and 2 or 1.5)+win
        or (destroyerStacks>0 and destroyerRemain>0 and (destroyerRemain<=1.5+win or (enc and destroyerStacks>=2))))
    local executeStandard=LiuyueChrono:GetSpecConfig("executeStandard")
    local canExecute=allowed(S.Execute) and exeCD<=win and rage>=15 and (hasSD or hp<20)
    local lastHit=hp<20 and targetDeadTime<=math.max(gcdRemain,swingRemain)+.5
    if canExecute and lastHit then return S.Execute end
    if urgentOverpower then return autoSelectSpell(S.Overpower,M_HS.Overpower,M_CL.Overpower,5) end

    -- 首次等触发最多 5 秒，后续只短等一个 GCD。等待期间照常打致死、压制、猛击。
    local required,active,procRemain=false,false,0
    if bladeSoon then required,active,procRemain=getEquippedPassiveTrinketProc() end
    bsHeldSince=bladeReady and (bsHeldSince or now) or nil
    local wait=bsHeldSince and now-bsHeldSince or 0
    local first=BladestormStart==0
    local period=bladePeriod or 45
    local closeFight=targetDeadTime<=10
    local spare=targetDeadTime%period
    local riskLoss=enc and targetDeadTime>=period and targetDeadTime<900 and spare>2 and spare<=7
    local deadline=(enc and not first) and 1.5 or BS_TRINKET_WAIT_MAX
    local procOK=not required or active or wait>=deadline or closeFight or riskLoss or aoeBlade
    -- 馆长首波等星界光芒进入近身范围。失去一轮的风险、触发即将消失和收尾均不等。
    local waitFlare=enc==656 and LiuyueChrono:GetSpecConfig("raidPair")~=false and first and aoMode=="smart" and not aoeBlade and not closeFight and not riskLoss
        and combatTime<12 and not (active and procRemain<=6)
        and (not LiuyueChrono.RaidMechanics or LiuyueChrono.RaidMechanics.PairHold(7,8,10))
    local needRend=not hasRend and rage>=10 and rendCD<=win and targetDeadTime>6
        and LiuyueChrono.RotationSkills.Learned("撕裂",S.Rend) and allowed(S.Rend)
    local canMS=msCD<=win and rage>=30
    local needMS=enc and first and combatTime<6 and canMS and not aoeBlade and not closeFight
    local prepare=enc and not closeFight and (needRend or needMS)
    local bladeFits=bladeReady and rage>=25 and procOK and not waitFlare and not prepare
        and (not hasSS or aoeBlade or closeFight or (enc and wait>=deadline))
    local aux=LiuyueChrono.AuxManager
    local window=bladeFits or (not prepare and not waitFlare and not bladeReady
        and (active or (CS:GetBuff("player",S.Recklessness,"HELPFUL") or 0)>0))
    if canBurst and aux and aux.CheckEquipment then
        -- 四槽只走一次公共检查。智能版跟风车或鲁莽，卡 CD/手动与重试计时由公共层处理。
        local item=aux:CheckEquipment("arms_warrior",window,nil,nil,false,window)
        if item then return item end
    end
    if prepare and needRend then return autoSelectSpell(S.Rend,M_HS.Rend,M_CL.Rend,10) end
    if needMS then return autoSelectSpell(S.MortalStrike,M_HS.MortalStrike,M_CL.MortalStrike,30) end
    if canBurst and isBoss and LiuyueChrono:GetSpecConfig("useShatteringThrow")~=false
        and IsSpellKnown(S.ShatteringThrow) and cd(S.ShatteringThrow)<=win and rage>=25
        and not (enc and (aoeBlade or (bladeFits and (closeFight or (active and procRemain<=6))))) then
        local st=CS:GetDebuff("target",S.ShatteringThrow,"HARMFUL") or 0
        if st==0 then return S.ShatteringThrow end
    end
    if canBurst and aux and isBoss then
        local gloves=aux:CheckGloves(false,window)
        if gloves then return gloves end
        if not unsafe then
            local bomb=aux:CheckBombs()
            if bomb then return bomb end
        end
    end

    local function storm()
        local cfg=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.racial
        local racial=LiuyueChrono.Racial
        local withRace=false
        if LiuyueChrono:GetConfig("auxRacial")~=false and not (cfg and cfg.mode=="off")
            and racial and racial.Picked and (enc or soloBurst or (CS:GetBuff("player",S.Heroism,"HELPFUL") or 0)~=0
                or (CS:GetBuff("player",S.Bloodlust,"HELPFUL") or 0)~=0) then
            local id,left=racial:Picked()
            withRace=id and (left or 0)<=win
        end
        local base=withRace and S.BladestormBurst or S.Bladestorm
        -- 只在起转这一击预排主手，不取消玩家已排队的下一击，也不替换其自定义宏。
        if enc and canQueue(S.Bladestorm,25) then
            local custom=LiuyueChrono:GetSpecConfigRaw("skillMacroOverrides")
            if not (custom and custom[base]) then
                if withRace then return useCleave and -4284 or -4283 end
                return useCleave and -4282 or -4281
            end
        end
        return base
    end
    -- 多目标优先把整段风车打在怪群上，风车结束后再用横扫。旧副本保留原顺序。
    if enc and aoeBlade and bladeFits then return storm() end
    if aoeBlade and not hasSS and ssCD<=win and IsSpellKnown(S.SweepingStrikes)
        and rage>=30 and targetDeadTime>3 and (not bladeReady or rage>=55 or targetDeadTime>8) then
        return S.SweepingStrikes
    end
    if bladeFits and (aoeBlade or (active and procRemain<=6) or (enc and (closeFight or riskLoss or wait>=deadline))) then
        return storm()
    end
    if needRend then return autoSelectSpell(S.Rend,M_HS.Rend,M_CL.Rend,10) end
    if canExecute and isOffhand and hasSD and suddenRemain<=1.5+win then return S.Execute end
    if canMS then return autoSelectSpell(S.MortalStrike,M_HS.MortalStrike,M_CL.MortalStrike,30) end
    if canOverpower then return autoSelectSpell(S.Overpower,M_HS.Overpower,M_CL.Overpower,5) end
    if bladeFits and (not active or msCD>1.5 or rage<30 or closeFight) then return storm() end
    if canExecute and msCD>msWindow and ((isOffhand and hasSD and rage>=35)
        or (executeStandard and (hasSD or rage>=30)) or (hasSD and rage>65)) then return S.Execute end
    -- 雷霆独立于顺劈阈值。只数近身、未受控的有效敌人，绝不按场景虚拟数量起手。
    if not unsafe and (aoMode=="aoe" or (aoMode=="smart" and LiuyueChrono:GetSpecConfig("smartAOE")))
        and LiuyueChrono:GetSpecConfig("armsThunder")~=false and rage>=55 and tcCD<=win and bsCD>3
        and IsSpellKnown(S.ThunderClap) and allowed(S.ThunderClap) then
        local n,danger=nearbyCount(now,enc)
        if not danger and n>=(tonumber(LiuyueChrono:GetSpecConfig("armsThunderCount")) or 4) then return S.ThunderClap end
    end
    -- 每次猛击都重新检查主手队列和接下来的主技能，不假定下一刀一定回怒。
    local cap=tonumber(LiuyueChrono:GetSpecConfig("armsSlamCap")) or 0
    local nextStrike=queued and (clQueued and 20 or 15) or (canQueue(S.StartAttack,0) and strikeCost or 0)
    if nextStrike==0 and earlyHS and slamGuardUntil and now<=slamGuardUntil and allowed(M_HS.Attack) then
        nextStrike=15
    end
    local keepMS=msCD<=math.max(reserveWindow,2.5) and 30 or 0
    local safeSlam=not (queued and LiuyueChrono:GetSpecConfig("armsPauseQueued"))
        and (cap<=0 or rage<cap) and not (rendSoon and rawRend-gcdRemain<=.5)
        and rage>=15+nextStrike+keepMS+(rendSoon and 10 or 0)
    local slamFits=enc and msCD>1.5 and rage>=(msCD<2.5 and 45 or 15)
    if not isOffhand and safeSlam and (slamFits or (not enc and msCD>msWindow and rage>=25))
        and slamCD<=win and allowed(S.Slam) and destroyerStacks<3 and (not hasTfB or TfBDUr>2)
        and not SwingTimer.isPaused and (not GetUnitSpeed or GetUnitSpeed("player")==0) then
        local selected=autoSelectSpell(S.Slam,M_HS.Slam,M_CL.Slam,15)
        if selected==M_HS.Slam then slamOfferUntil=now+1.2 end
        return selected
    end
    if useCleave and count>=2 and canQueue(S.StartAttack,0) then return S.CleaveQueue end
    return autoSelectSpell(S.StartAttack,M_HS.Attack,M_CL.Attack)
end

-- ============================================================
-- 武器战专精动作席位表（按专精独立组表）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1
-- ============================================================
local stormRacials="/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n"
local stormHS="/cast !英勇打击\n/cast 利刃风暴"
local stormCL="/cast !顺劈斩\n/cast 利刃风暴"
local ARMS_ACTIONS = {
    -- 捆绑英勇打击宏（高怒单体）
    {-401, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 撕裂\n/cast !英勇打击"},
    {-402, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 压制\n/cast !英勇打击"},
    {-403, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 致死打击\n/cast !英勇打击"},
    {-404, "macro", "/cast 猛击\n/cast !英勇打击"},
    {-405, "macro", "/cast 英勇打击\n/cast 斩杀"},
    {-406, "macro", "/startattack\n/cast !英勇打击"},
    -- 捆绑顺劈斩宏（高怒AOE）
    {-411, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 撕裂\n/cast !顺劈斩"},
    {-412, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 压制\n/cast !顺劈斩"},
    {-413, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 致死打击\n/cast !顺劈斩"},
    {-414, "macro", "/cast 猛击\n/cast !顺劈斩"},
    {-415, "macro", "/cast 顺劈斩\n/cast 斩杀"},
    {-416, "macro", "/startattack\n/cast !顺劈斩"},
    -- 本体技能（姿态宏自动切回对应姿态）
    {47465, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 撕裂"},
    {7384,  "macro", "/cast [stance:2/3] !战斗姿态\n/cast 压制"},
    {47486, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 致死打击"},
    {47475, "spell", "猛击"},
    {47471, "spell", "斩杀"},
    {57755, "spell", "英勇投掷"},
    {1715,  "spell", "断筋"},
    {1719,  "macro", "/cast [stance:1/2] !狂暴姿态\n/cast 鲁莽"},
    {64382, "spell", "碎裂投掷"},
    {11578, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 冲锋"},
    {20252, "macro", "/cast [stance:1/2] !狂暴姿态\n/cast 拦截"},
    {-420, "macro", stormRacials.."/cast 利刃风暴"},
    {-4281, "macro", stormHS, displaySpell=S.Bladestorm},
    {-4282, "macro", stormCL, displaySpell=S.Bladestorm},
    {-4283, "macro", stormRacials..stormHS, displaySpell=S.Bladestorm},
    {-4284, "macro", stormRacials..stormCL, displaySpell=S.Bladestorm},
    {-428, "macro", "/cqs"}, -- 取消已排队的英勇或顺劈
    {-423, "macro", "/cast [stance:1] !狂暴姿态\n/cast 拳击"},   -- 拳击姿态舞宏（战斗姿态→狂暴→拳击；伤害宏自动切回）
    {-427, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 顺劈斩"},   -- 顺劈排队席位（0906；加姿态宏防非战斗姿态哑火）
    {46924, "spell", "利刃风暴"},
    {12328, "spell", "横扫攻击"},
    {47502, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 雷霆一击"},
    {2687,  "spell", "血性狂暴"},
    {18499, "spell", "狂暴之怒"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("arms_warrior", {
    meta = {
        class = "WARRIOR", tab = 1, order = 1, label = "武器战",
        keyTalents = {
            -- 利刃风暴(51点天赋)、致死打击(31点天赋)
            { tab = 1, spellID = 46924, name = "利刃风暴" },
            { tab = 1, spellID = 47486, name = "致死打击" },
        },
    },
    ActionEntries = ARMS_ACTIONS,
    name = "小六月（战士-武器）",

    GetDefaultConfig = function()
        return {
            smartAOE = true,
            aoeThreshold = 2,
            armsThunder=true, armsThunderCount=4, armsSlamCap=0, armsPauseQueued=false,
            autoBladestorm = true,
            autoCharge = true,         -- 冲锋/拦截接近总开关，默认开；关闭后不自动推荐冲锋/拦截（不影响英勇投掷）
            autoHeroicThrow = true,    -- 英勇投掷远程起手开关，默认开；关闭后 Boss 战够不着目标也不推荐英勇投掷
            autoRecklessness = true,   -- 09-24：鲁莽爆发总开关，默认开（自动起手鲁莽）；关闭后纯手动，助手不推荐鲁莽
            autoBurstNonBoss = false,
            autoInterrupt = true,
            useTrinkets = true,
            executeStandard = false,
        }
    end,

    GetOptions = function()
        return {
            armsThunder = {
                type="toggle", name="使用雷霆一击", order=1.1,
                desc="群攻时作为填充，至少 55 怒，风车冷却超过 3 秒才考虑。",
                get=function() return LiuyueChrono:GetSpecConfig("armsThunder") ~= false end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("armsThunder",v) end,
            },
            armsThunderCount = {
                type="range", min=3, max=7, step=1, name="雷霆一击目标数", order=1.2,
                desc="按近身有效目标计数，与顺劈斩阈值独立。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("armsThunderCount")) or 4 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("armsThunderCount",v) end,
            },
            armsSlamCap = {
                type="range", min=0, max=100, step=5, name="猛击停用怒气", order=1.3,
                desc="0 为智能留怒。设置后达到该怒气就停止猛击。双手英勇默认 65 怒，嗜血或英勇期间 50 怒。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("armsSlamCap")) or 0 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("armsSlamCap",v) end,
            },
            heroicFloor = {
                type="range", min=0, max=100, step=5, name="英勇打击最低怒气", order=1.35,
                desc="双手默认 65 怒。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("heroicFloor")) or 65 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("heroicFloor",v) end,
            },
            heroicLustFloor = {
                type="range", min=0, max=100, step=5, name="嗜血期英勇最低怒气", order=1.4,
                desc="双手默认 50 怒。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("heroicLustFloor")) or 50 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("heroicLustFloor",v) end,
            },
            armsPauseQueued = {
                type="toggle", name="排队后暂停猛击", order=1.31,
                desc="英勇打击或顺劈斩已排队时暂停猛击，直至主手挥出。关闭时按剩余怒气智能判断。",
                get=function() return LiuyueChrono:GetSpecConfig("armsPauseQueued") == true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("armsPauseQueued",v) end,
            },
            armsHeader = {
                type = "header",
                name = "【武器战专精设置】",
                order = 1,
            },
            useShatteringThrow = {
                type = "toggle",
                name = "使用碎裂投掷",
                desc = "Boss 战目标没有破甲收益衰减时自动碎裂投掷（怒气≥25）。取消勾选后助手完全不推荐该技能，由你自己手动施放",
                order = 1.5,
                get = function() return LiuyueChrono:GetSpecConfig("useShatteringThrow") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useShatteringThrow", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "达到目标数阈值自动切换顺劈模式（高怒捆绑顺劈斩）并开横扫",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该目标数时切换顺劈模式（默认2）",
                min = 2, max = 5, step = 1,
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            autoBladestorm = {
                type = "toggle",
                name = "自动利刃风暴",
                desc = "P7 聚怪优先利刃风暴，结束后用横扫。单体首轮短等饰品触发，后续尽快再开。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoBladestorm") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBladestorm", v) end,
            },
            autoRecklessness = {
                type = "toggle",
                name = "自动鲁莽爆发",
                desc = "首领起手或低怒气时推荐切狂暴姿态使用鲁莽，关闭后保留其他爆发的独立设置。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoRecklessness") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoRecklessness", v) end,
            },
            useTrinkets = {
                type = "toggle",
                name = "饰品独立使用",
                desc = "配合战斗设置中的饰品模式。智能跟随利刃风暴，卡 CD 直接使用，手动不推荐。关闭此项不影响橙戒。",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("useTrinkets") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useTrinkets", v) end,
            },
            executeStandard = {
                type = "toggle",
                name = "斩杀填充模式",
                desc = "双手优先维持核心技能，双持可在怒气允许时消耗猝死。开启后扩大20%以下斩杀填充窗口。",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("executeStandard") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("executeStandard", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断（拳击）",
                desc = "目标读条时自动推荐拳击打断（战斗姿态下用姿态舞宏先切狂暴姿态再拳击，随后伤害宏自动切回）：非Boss战打断所有可打断施法，Boss战仅打断白名单关键法术；维扎克斯「灼热烈焰」按界面打断选择器轮流。需≥10怒气、近战射程",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
            autoCharge = {
                type = "toggle",
                name = "自动冲锋接近",
                desc = "开启：目标不在近战范围且冲锋可用时自动推荐冲锋（冲锋CD中、有≥10怒气时用拦截）接近目标；关闭：助手不推荐冲锋/拦截，由你自己手动接近。注：英勇投掷（远程起手）由下方独立开关控制",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("autoCharge") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoCharge", v) end,
            },
            autoHeroicThrow = {
                type = "toggle",
                name = "英勇投掷（远程起手）",
                desc = "开启：Boss 战且目标不在近战范围时自动推荐英勇投掷远程起手（独立于「自动冲锋接近」开关）；关闭：助手完全不推荐英勇投掷，由你自己手动施放",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("autoHeroicThrow") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoHeroicThrow", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
