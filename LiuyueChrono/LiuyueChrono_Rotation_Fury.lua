-- 狂暴战。共享单体怒气预算，P7 按实际聚怪决定旋风、顺劈和爆发时机。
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
    Bloodthirst     = 23881,  -- 嗜血
    Whirlwind       = 1680,   -- 旋风斩
    Slam            = 47475,  -- 猛击
    Execute         = 47471,  -- 斩杀
    Bloodrage       = 2687,   -- 血性狂暴
    BerserkerRage   = 18499,  -- 狂暴之怒
    Recklessness    = 1719,   -- 鲁莽
    Cleave          = 47520,  -- 顺劈斩
    Intercept       = 20252,  -- 拦截
    HeroicThrow     = 57755,  -- 英勇投掷
    ShatteringThrow = 64382,  -- 碎裂投掷（本服实测瞬发、狂暴姿态可放；作低优先级 GCD 穿插 weave）
    ShatterMacro    = -435,   -- 碎裂投掷和英勇打击同时可用时的捆绑席位
    Pummel          = 6552,   -- 拳击（打断技，狂暴姿态可用）
    PummelBoss1     = -755,   -- 拳击离目标打断宏（[@boss1] 直断维扎克斯灼热烈焰，不切当前目标）
    DeathWish       = 12292,  -- 死亡之愿
    BerserkerStance = 2458,   -- 狂暴姿态
    Charge          = 11578,  -- 冲锋（战前接近用，宏自动切战斗姿态）
    GCD             = 61304,
    StartAttack     = 6603,
    Bloodsurge      = 46916,  -- 血涌 buff（猛击瞬发）
    Heroism         = 32182,  -- 英勇
    Bloodlust       = 2825,   -- 嗜血
    -- 宏席位（负 ID）
    BurstMacro      = -450,   -- 死亡之愿爆发宏
    CancelStrike    = -455,   -- 平砍前取消英勇/顺劈（/stopcasting+/startattack）
    ChargeMacro     = -460,   -- 战前冲锋宏（[stance:2/3]切战斗姿态+冲锋）
    VictoryRush     = 34428,  -- 乘胜追击
}

local RAGE = {
    Bloodthirst = 20, Whirlwind = 25, Slam = 15,
    HeroicStrike = 12, Cleave = 20, Execute = 30,
}

-- 捆绑英勇打击宏席位（高怒单体）
local M_HS = { Bloodthirst = -431, Whirlwind = -432, Slam = -433, Execute = -434 }
-- 捆绑顺劈斩宏席位（高怒AOE）
local M_CL = { Bloodthirst = -441, Whirlwind = -442, Slam = -443, Execute = -444 }

-- ============================================================
-- 平砍计时（施法期间暂停累计）
-- ============================================================
local SwingTimer = { baseSpeed = 3.6, lastSwing = 0, pauseTotal = 0, isPaused = false }

local function getSwingRemain()
    SwingTimer.baseSpeed = UnitAttackSpeed("player") or SwingTimer.baseSpeed
    local remain = SwingTimer.baseSpeed - (GetTime() - SwingTimer.lastSwing - SwingTimer.pauseTotal)
    return math.max(0, remain)
end

-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local combatStartTime, dwReadySince, rkReadySince
local lastShatterCastAt = -math.huge
local SHATTER_RETRY_SEC = 5
local glyphCheckedAt, shatterGlyph = -math.huge, false

local function HasShatterGlyph(now)
    if now - glyphCheckedAt < 3 then return shatterGlyph end
    glyphCheckedAt, shatterGlyph = now, false
    if GetGlyphSocketInfo then
        for slot = 1, 6 do
            local enabled, _, _, spell = GetGlyphSocketInfo(slot)
            if enabled and enabled ~= 0 and (spell == 414812 or spell == 414813) then
                shatterGlyph = true
                break
            end
        end
    end
    return shatterGlyph
end

-- P7 遭遇按客户端 ID 或报告 ID 识别。目标表只用于计数，不改玩家的目标。
local bosses = {
    [649]="莫加尔大王", [650]="屠龙者格鲁尔", [651]="玛瑟里顿", [652]="猎手阿图门",
    [653]="莫罗斯", [654]="贞节圣女", [655]="歌剧院", [656]="馆长",
    [657]="特雷斯坦·邪蹄", [658]="埃兰之影", [659]="虚空幽龙", [661]="玛克扎尔王子",
    [662]="夜之魇", [3762]="特里斯·黯血王子",
}
local packs = {
    [649]="盲眼先知 克洛什·火拳 召唤者沃尔姆 疯狂的基戈尔 野蛮的魔能猎犬",
    [651]="地狱火导魔者 深渊燃魔",
    [652]="午夜",
    [653]="吉拉·拜瑞巴克女伯爵 卡翠欧娜·沃宁迪女伯爵 克里斯宾·费伦斯伯爵 拉弗·德鲁格尔男爵 杜萝希·米尔斯迪普女伯爵 罗宾·达尼斯伯爵",
    [655]="罗密欧 朱丽叶 多萝茜 胆小的狮子 稻草人 铁皮人 托托 巫婆 大灰狼",
    [656]="星界光芒",
    [657]="基尔里克 恶魔小鬼 恶魔之链",
    [658]="被召唤的元素",
    [662]="无法安息的骷髅",
}
local encounterOf = { ["格鲁尔"]=650, ["Shade of Aran"]=658, ["Prince Tenris Mirkblood"]=3762 }
for id,name in pairs(bosses) do
    encounterOf[name]=id
    if packs[id] then
        local group={[name]=true}
        for u in packs[id]:gmatch("%S+") do group[u]=true end
        packs[id]=group
    end
end
local function P7Encounter(name)
    local id=LiuyueChrono.currentEncounterID or 0
    if id>=100000 then id=id-100000 end
    if id==0 then id=encounterOf[name] end
    if not bosses[id] or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return end
    local off=LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[bosses[id]] or off[name]) then return end
    return id
end

-- 开局冲进近战后，拦截到落地之间的旧距离读数不能触发英勇投掷。
local landedAt, firstHit, wreathUntil = -math.huge, nil, 0
local function NoMovement(now,enc)
    if now<wreathUntil then return true end
    if enc~=658 and LiuyueChrono.currentEncounterID~=658 and LiuyueChrono.currentEncounterID~=100658 then return false end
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

-- 利用已有的 V2 姓名板/首领/队友目标快照。每批只对近身单位检查一次控制与黑名单。
local close={seen={}, at=-1}
local crowdControl = {
    [118]=true,[12824]=true,[12825]=true,[12826]=true,[28271]=true,[28272]=true,
    [9484]=true,[9485]=true,[10955]=true,[3355]=true,[14308]=true,[14309]=true,
    [6770]=true,[2070]=true,[11297]=true,[51724]=true,[51514]=true,[20066]=true,
    [710]=true,[18647]=true,[2094]=true,[2637]=true,[18657]=true,[18658]=true,
}
local function inspectUnit(unit,rec)
    if not UnitExists(unit) then return end
    local g=UnitGUID(unit)
    if not g or close.seen[g] or UnitIsDead(unit) or not UnitCanAttack("player",unit) then return end
    if g~=close.guid and not (CheckInteractDistance(unit,3) or
        IsSpellInRange(close.attack,unit)==1) then return end
    close.seen[g]=true
    if g~=close.guid and not UnitAffectingCombat(unit) then close.unsafe=true;return end
    if UnitDebuff then
        for i=1,40 do
            local name,_,_,_,_,_,_,_,_,id,oldID=UnitDebuff(unit,i)
            if not name then break end
            if crowdControl[id] or crowdControl[oldID] then close.unsafe=true;return end
        end
    end
    local name=UnitName(unit)
    if not close.group[name] or APL:IsAOEIgnoredUnit(unit) then return end
    if not rec and close.en and close.en.IsBlacklisted and close.en:IsBlacklisted(unit) then return end
    local policy=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    if policy and policy[name] and policy[name].aoe==false then return end
    close.count=close.count+1
    if g==close.guid then close.inGroup=true end
end
local function P7Count(now,id)
    local guid=UnitGUID("target")
    if now-close.at>=.1 or guid~=close.guid or id~=close.id then
        close.at,close.id,close.guid,close.group=now,id,guid,packs[id]
        close.count,close.unsafe,close.inGroup=0,false,false
        close.attack=Util.SpellName(S.Bloodthirst) or "嗜血"
        for k in pairs(close.seen) do close.seen[k]=nil end
        local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        close.en=en and en.IsActive and en:IsActive() and en or nil
        inspectUnit("target")
        if close.en and close.en.Each then close.en:Each(inspectUnit) end
        -- 姓名板可早于快照出现，可见但未接战的单位也要检查。
        for token in pairs(APL.activePlates or {}) do inspectUnit(token) end
        for i=1,5 do inspectUnit("boss"..i) end
        inspectUnit("focus")
    end
    return close.inGroup and close.count or 0,close.unsafe
end

local function FuryMode(now,enc)
    -- 旧副本保留首领部件规则。P7 尊重本次按键，远处首领框不强制开顺劈。
    local forced
    if not enc then forced=APL:GetSceneAOEOverride(2) end
    local mode=LiuyueChrono:GetAOEMode(forced)
    local n,unsafe
    if packs[enc] then
        n,unsafe=P7Count(now,enc)
        if unsafe then return false,true,0 end
    elseif enc then
        n=1
    end
    if mode=="aoe" then return true,false,math.max(2,n or 0) end
    if mode~="smart" or LiuyueChrono:GetSpecConfig("smartAOE")==false then return false,false,n or 1 end
    n=n or APL:GetEnemyCount(8)
    return n>=(LiuyueChrono:GetSpecConfig("aoeThreshold") or 2),false,n
end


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
Manager:RegisterEvent("PLAYER_REGEN_DISABLED")
Manager:SetScript("OnEvent", function(self, event, ...)
    if not LiuyueChrono:IsSpecListening("fury_warrior") then return end   -- 关闭态/非狂暴战：静默短路
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        if not CombatLogGetCurrentEventInfo then return end
        local guid, event, spell, mainHand = Util.WarriorSwingEvent(CombatLogGetCurrentEventInfo())
        if spell==30004 and (event=="SPELL_CAST_START" or event=="SPELL_CAST_SUCCESS") then
            wreathUntil=math.max(wreathUntil,GetTime()+(event=="SPELL_CAST_SUCCESS" and 20 or 6))
        end
        playerGUID = playerGUID or UnitGUID("player")
        if not playerGUID or guid ~= playerGUID then return end
        if event=="SPELL_CAST_SUCCESS" then
            if spell==S.Intercept or spell==S.Charge then landedAt=GetTime() end
            if spell==S.Bloodthirst or spell==S.Whirlwind then firstHit=firstHit or GetTime() end
        end
        if event == "SPELL_CAST_SUCCESS" and spell == S.ShatteringThrow then
            lastShatterCastAt = GetTime()
        end
        if mainHand then
            SwingTimer.lastSwing = GetTime()
            SwingTimer.pauseTotal = 0
            SwingTimer.isPaused = false
            self:SetScript("OnUpdate", nil)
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
    elseif event=="PLAYER_REGEN_DISABLED" or event=="PLAYER_REGEN_ENABLED" then
        combatStartTime=event=="PLAYER_REGEN_DISABLED" and GetTime() or nil
        dwReadySince,rkReadySince,firstHit=nil,nil,nil
        close.at=-1
        if event=="PLAYER_REGEN_ENABLED" then landedAt,wreathUntil=-math.huge,0 end
        SwingTimer.lastSwing = GetTime()
        SwingTimer.pauseTotal = 0
        SwingTimer.isPaused = false
        self:SetScript("OnUpdate", nil)
    end
end)
SwingTimer.lastSwing = GetTime()

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local function GetNextSpell()
    local CastWindow = Util.CastWindow()
    local win = CastWindow
    local hasTarget = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDeadOrGhost("target")
    local isBoss = APL:IsBossFight()
    local gcdRemain = CS:GetSpellCD(S.GCD) or 0
    local function cd(id)
        return Util.CD(id, gcdRemain)
    end
    local now = GetTime()
    local enc=hasTarget and P7Encounter(UnitName("target"))
    -- 战前冲锋由开关控制。
    if not UnitAffectingCombat("player") then
        combatStartTime, dwReadySince, rkReadySince = nil, nil, nil
        if hasTarget and LiuyueChrono:GetSpecConfig("prePullCharge") and not NoMovement(now,enc)
            and IsSpellKnown(S.Charge)
            and IsSpellInRange(Util.SpellName(S.Charge) or "冲锋", "target") == 1
            and cd(S.Charge) <= win then
            return S.ChargeMacro
        end
        return S.StartAttack
    end
    combatStartTime = combatStartTime or now
    if not hasTarget then
        dwReadySince, rkReadySince = nil, nil
        return S.StartAttack
    end

    local rage = UnitPower("player", 1) or 0
    local hp = APL:GetHPPercent("target")
    local inMeleeRange = (IsSpellInRange(Util.SpellName(S.Bloodthirst) or "嗜血", "target") == 1)

    local intoCleaveMode,unsafe,count=false,false,1
    if inMeleeRange then intoCleaveMode,unsafe,count=FuryMode(now,enc) end
    local rawBS, bsStacks = CS:GetBuff("player", S.Bloodsurge, "HELPFUL|PLAYER")
    local bsRemain = Util.Remain(rawBS or 0, 5) - gcdRemain
    local bt = LiuyueChrono.RotationSkills.Allowed("fury_warrior", S.Bloodthirst) and cd(S.Bloodthirst) or math.huge
    local ww = not unsafe and LiuyueChrono.RotationSkills.Allowed("fury_warrior", S.Whirlwind) and cd(S.Whirlwind) or math.huge
    local rk = cd(S.Recklessness)
    local ic = cd(S.Intercept)
    local ht = cd(S.HeroicThrow)
    local br = cd(S.Bloodrage)
    local bz = cd(S.BerserkerRage)
    local dw = cd(S.DeathWish)

    -- 强制狂暴姿态
    if GetShapeshiftForm and GetShapeshiftForm() ~= 3 then
        return S.BerserkerStance
    end

    -- 自动打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打，
    -- 维扎克斯灼热烈焰按打断号轮流。狂暴战常驻狂暴姿态（上方已强制），拳击原生可用；
    -- 拳击消耗10怒气、近战射程（inMeleeRange 门控防超距空推）
    if inMeleeRange and LiuyueChrono:GetSpecConfig("autoInterrupt") and rage >= 10 and cd(S.Pummel) <= win then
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

    -- 解控统一由 RaidMechanics 处理，强化天赋的回怒用途需要单独选择。
    if bz<=win and inMeleeRange and rage<20 and LiuyueChrono:GetSpecConfig("ragePurpose")==2
        and LiuyueChrono:GetSpecConfig("warriorBreak")~=false and IsSpellKnown(S.BerserkerRage)
        and (IsSpellKnown(20500) or IsSpellKnown(20501))
        and (not IsUsableSpell or IsUsableSpell(S.BerserkerRage)) then return S.BerserkerRage end
    -- 临时缺怒时先补怒。已有核心技所需怒气时，不让血性狂暴挡住第一刀。
    if br<=win and rage<(intoCleaveMode and RAGE.Whirlwind or RAGE.Bloodthirst)
        and IsSpellKnown(S.Bloodrage) then return S.Bloodrage end
    if not inMeleeRange then
        if now-landedAt<.85 then return S.StartAttack end
        if ic<=win and rage>=10 and IsSpellKnown(S.Intercept) and not NoMovement(now,enc)
            and IsSpellInRange(Util.SpellName(S.Intercept) or "拦截","target")==1 then return S.Intercept end
        if LiuyueChrono:GetSpecConfig("autoHeroicThrow")~=false and isBoss and ht<=win
            and IsSpellKnown(S.HeroicThrow) and IsSpellInRange(Util.SpellName(S.HeroicThrow) or "英勇投掷","target")==1 then
            return S.HeroicThrow
        end
        return S.StartAttack
    end
    local elapsed=now-combatStartTime
    local autoBurst=LiuyueChrono:GetSpecConfig("autoBurst")
    local canBurst=autoBurst and (isBoss or not APL:IsInGroup() or LiuyueChrono:GetSpecConfig("autoBurstNonBoss"))
        and Util.SceneBurstOK()
    local aux=LiuyueChrono.AuxManager
    local finish,remaining=false,nil
    if isBoss and canBurst and aux and aux.BossFinish then finish,remaining=aux:BossFinish() end
    if not remaining or remaining<=0 then remaining=Util.TargetDeadTime() end
    if not remaining or remaining<=0 then remaining=9999 end
    local deathWishKnown=IsSpellKnown(S.DeathWish) and LiuyueChrono.RotationSkills.Allowed("fury_warrior",S.DeathWish)
    local deathWishActive=(CS:GetBuff("player",S.DeathWish,"HELPFUL") or 0)~=0
    local reckless=(CS:GetBuff("player",S.Recklessness,"HELPFUL") or 0)~=0
    local coreReady=(bt<=win and rage>=RAGE.Bloodthirst) or (ww<=win and rage>=RAGE.Whirlwind)
    local opening=enc and not firstHit and elapsed<5 and coreReady and not finish
    local pack=intoCleaveMode and count>=2

    -- 主手排队与瞬发共享怒气。高怒提前排，低怒临近挥砍再次检查，已排队不重复按。
    local strikeCost=intoCleaveMode and RAGE.Cleave or RAGE.HeroicStrike
    local strike=intoCleaveMode and S.Cleave or S.HeroicStrike
    local swingRemain=getSwingRemain()
    local canQueue=LiuyueChrono.RotationSkills.Allowed("fury_warrior",strike)
    local queuedHS,queuedCL=IsCurrentSpell(S.HeroicStrike),IsCurrentSpell(S.Cleave)
    local queued=queuedHS or queuedCL
    local reserveWindow=math.max(win, swingRemain-gcdRemain+win)
    local function reserve(skip,horizon)
        local look=math.max(reserveWindow,horizon or 0)
        return math.max(skip~=S.Bloodthirst and bt<=look and RAGE.Bloodthirst or 0,
                        skip~=S.Whirlwind and ww<=look and RAGE.Whirlwind or 0)
    end
    local nearSwing=not SwingTimer.isPaused and swingRemain<=.4
    if queued and (not canQueue or (queuedHS and intoCleaveMode) or (queuedCL and not intoCleaveMode)
        or (nearSwing and rage<strikeCost+reserve())) then return S.CancelStrike end
    local function fitsStrike(id,cost)
        if queued or not canQueue or SwingTimer.isPaused then return false end
        local spare=rage-cost-strikeCost-reserve(id)
        if spare<0 then return false end
        -- 单体扣掉本次技能后，够付英勇并留出一次旋风斩，就从主手落刀后立即续排。
        -- 怒气吃紧时仍等临近挥砍再判；顺劈沿用原来的聚怪窗口。
        if not intoCleaveMode and rage-cost>=strikeCost+RAGE.Whirlwind then return true end
        -- 尚未观测到第一刀主手时，满怒接怪允许直接把顺劈绑到首个旋风。
        if opening and pack and id==S.Whirlwind and rage>=90 and elapsed<3 then return true end
        local lead=math.max(.4,math.min(.65,win+.32))
        if spare>=15 or rage>=80 then
            lead=math.max(lead,math.min(pack and 1.35 or 1.0,SwingTimer.baseSpeed*.60))
        end
        return swingRemain<=lead
    end
    local function selectAttack(id,cost,hsId,clId)
        if fitsStrike(id,cost) then return intoCleaveMode and clId or hsId end
        return id
    end

    -- 邪蹄、莫罗斯等起手已有双目标时，第一刀旋风先于鲁莽、猛击及嗜血。
    -- 双目标消失即恢复单体优先级。起手之后到点的旋风同样不让填充挤掉。
    if opening and pack and ww<=win and rage>=RAGE.Whirlwind then
        return selectAttack(S.Whirlwind,RAGE.Whirlwind,M_HS.Whirlwind,M_CL.Whirlwind)
    end

    if canBurst and deathWishKnown and dw<=win and not deathWishActive then
        dwReadySince=dwReadySince or now
        local lust=(CS:GetBuff("player",S.Heroism,"HELPFUL") or 0)~=0
            or (CS:GetBuff("player",S.Bloodlust,"HELPFUL") or 0)~=0
        local wait=5
        if enc==649 or enc==653 or enc==650 then wait=2
        elseif enc==657 then wait=pack and 3 or 5
        elseif enc==659 and (CS:GetBuff("player",30423,"HELPFUL") or 0)>0 then wait=0 end
        -- 后续转好不再等起手条件。可再开一次的临界战斗也不拖延。
        local risk=remaining>=120.6 and remaining<=120.6+wait
        local hold=isBoss and APL:IsInGroup() and elapsed<8 and now-dwReadySince<wait
            and not lust and not finish and remaining>20 and not risk
        if not hold and rage>=10 and not (coreReady and rage<10+reserve()) then
            return LiuyueChrono:GetConfig("auxRacial")==false and S.DeathWish or S.BurstMacro
        end
    else
        dwReadySince=nil
    end

    -- 智能跟随死亡之愿、鲁莽或团队嗜血。卡冷却和手动交由各槽的公共设置处理。
    if canBurst and aux and aux.CheckEquipment then
        local item=aux:CheckEquipment("fury_warrior",deathWishActive or reckless,finish,remaining)
        if item then return item end
    end
    -- 手套和炸弹仍使用公共管理器，首轮让出打断、位移和多目标旋风。
    if aux and isBoss then
        local gloves=aux:CheckGloves()
        if gloves then return gloves end
        local gate=LiuyueChrono.V2 and LiuyueChrono.V2.Burst
        if not unsafe and (not gate or gate:AllowedOnTarget()) then
            local bomb=aux:CheckBombs()
            if bomb then return bomb end
        end
    end
    if canBurst and LiuyueChrono:GetSpecConfig("autoRecklessness")~=false and IsSpellKnown(S.Recklessness)
        and LiuyueChrono.RotationSkills.Allowed("fury_warrior",S.Recklessness) and rk<=win and not reckless then
        rkReadySince=rkReadySince or now
        local waited=now-rkReadySince
        local useNow=deathWishActive or not deathWishKnown or (waited>=6 and dw>5)
        if enc and useNow and not finish and remaining>12 then
            -- 邪蹄、馆长、玛瑟里顿跟随已开启的死亡之愿，不为尚未出现的怪群扣鲁莽。
            -- 就绪的近身多目标旋风仍先出手。
            if enc==653 or enc==649 then
                useNow=pack or waited>=5
            elseif enc==652 and LiuyueChrono:GetSpecConfig("raidPair")~=false then
                useNow=pack or waited>=10
            end
            if opening or (pack and ww<=win and rage>=RAGE.Whirlwind) then useNow=false end
        end
        if finish or remaining<=12 or useNow then return S.Recklessness end
    else
        rkReadySince=nil
    end

    if pack and ww<=win and rage>=RAGE.Whirlwind then
        return selectAttack(S.Whirlwind,RAGE.Whirlwind,M_HS.Whirlwind,M_CL.Whirlwind)
    end
    -- 冷却只差一小截时先把下次挥砍排好，避免抢一个公共冷却导致每轮旋风后移。
    local alignWW=pack and ww>win and ww<=math.min(.55,win+.22) and rage>=RAGE.Whirlwind
    local slamReady=bsRemain>0 and rage>=RAGE.Slam and cd(S.Slam)<=win
        and LiuyueChrono.RotationSkills.Allowed("fury_warrior",S.Slam)
    if alignWW then
        if fitsStrike(nil,0) and rage>=strikeCost+RAGE.Whirlwind then return strike end
        if rage<45 and br<=win and IsSpellKnown(S.Bloodrage) then return S.Bloodrage end
        return S.StartAttack
    end
    if slamReady and ((bsStacks or 0)>=2 or bsRemain<=1.5+win)
        and (not pack or ww>1.5 or rage>=RAGE.Slam+RAGE.Whirlwind) then
        return selectAttack(S.Slam,RAGE.Slam,M_HS.Slam,M_CL.Slam)
    end
    if bt<=win and rage>=RAGE.Bloodthirst then
        return selectAttack(S.Bloodthirst,RAGE.Bloodthirst,M_HS.Bloodthirst,M_CL.Bloodthirst)
    end
    if ww<=win and rage>=RAGE.Whirlwind then
        return selectAttack(S.Whirlwind,RAGE.Whirlwind,M_HS.Whirlwind,M_CL.Whirlwind)
    end
    if rage<70 and br<=win and IsSpellKnown(S.Bloodrage) then return S.Bloodrage end
    if slamReady and rage>=RAGE.Slam+reserve(nil,1.5) and (not pack or ww>=1.2) then
        return selectAttack(S.Slam,RAGE.Slam,M_HS.Slam,M_CL.Slam)
    end
    if LiuyueChrono:GetSpecConfig("executeFinisher") and hp>0 and hp<20 and bt>=1.5 and ww>=1.5
        and cd(S.Execute)<=win and rage>=60 and LiuyueChrono.RotationSkills.Allowed("fury_warrior",S.Execute) then
        return selectAttack(S.Execute,RAGE.Execute,M_HS.Execute,M_CL.Execute)
    end
    -- 小怪死亡后的免费填充只用在真空档，未获得胜利状态时绝不推。
    if enc and packs[enc] and bt>=1.5 and ww>=1.5 and IsSpellKnown(S.VictoryRush)
        and IsUsableSpell(S.VictoryRush)
        and cd(S.VictoryRush)<=win and LiuyueChrono.RotationSkills.Allowed("fury_warrior",S.VictoryRush) then
        return S.VictoryRush
    end
    if isBoss and Util.SceneBurstOK() and LiuyueChrono:GetSpecConfig("useShatteringThrow")~=false
        and IsSpellKnown(S.ShatteringThrow) and cd(S.ShatteringThrow)<=win and HasShatterGlyph(now)
        and now-lastShatterCastAt>=SHATTER_RETRY_SEC and rage>=25+reserve(nil,1.5)
        and remaining>5 and not finish and (not pack or (bt>=1.5 and ww>=1.5))
        and (CS:GetDebuff("target",S.ShatteringThrow,"HARMFUL") or 0)==0 then
        if not intoCleaveMode and fitsStrike(S.ShatteringThrow,25) then return S.ShatterMacro end
        return S.ShatteringThrow
    end
    if fitsStrike(nil,0) then return strike end
    return S.StartAttack
end

-- ============================================================
-- 狂暴战专精动作席位表（按专精独立组表）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1
-- ============================================================
local FURY_ACTIONS = {
    -- 捆绑英勇打击宏（高怒单体）
    {-431, "macro", "/cast 嗜血\n/cast !英勇打击"},
    {-432, "macro", "/cast 旋风斩\n/cast !英勇打击"},
    {-433, "macro", "/cast 猛击\n/cast !英勇打击"},
    {-434, "macro", "/cast 斩杀\n/cast !英勇打击"},
    {-435, "macro", "/cast 碎裂投掷\n/cast !英勇打击"},   -- 碎裂投掷瞬发穿插（低优先级 weave，捆英勇不留挥砍空窗）
    -- 捆绑顺劈斩宏（高怒AOE）
    {-441, "macro", "/cast 嗜血\n/cast !顺劈斩"},
    {-442, "macro", "/cast 旋风斩\n/cast !顺劈斩"},
    {-443, "macro", "/cast 猛击\n/cast !顺劈斩"},
    {-444, "macro", "/cast 斩杀\n/cast !顺劈斩"},
    -- 死亡之愿与已学种族技能。手套走冷却计划，饰品和戒指独立调度。
    {-450, "macro", "/cast 死亡之愿\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    -- 平砍前取消英勇/顺劈
    {-455, "macro", "/stopcasting\n/startattack"},
    -- 战前冲锋（宏自动切战斗姿态；进战后循环强制切回狂暴姿态）
    {-460, "macro", "/cast [stance:2/3] !战斗姿态\n/cast 冲锋"},
    -- 本体技能
    {34428, "spell", "乘胜追击"},
    {23881, "spell", "嗜血"},
    {1680,  "spell", "旋风斩"},
    {47475, "spell", "猛击"},
    {47471, "spell", "斩杀"},
    {47450, "macro", "/cast !英勇打击"}, -- 和捆绑宏一致，连按不撤销已排队的英勇。
    {47520, "spell", "顺劈斩"},
    {2687,  "spell", "血性狂暴"},
    {18499, "spell", "狂暴之怒"},
    {6552,  "spell", "拳击"},
    {-755,  "macro", "#showtooltip 拳击\n/cast [@boss1] 拳击"},   -- 离目标打断（boss1..5 + focus，APL:GetOffTargetKickSeat 按令牌选席位）
    {-756,  "macro", "#showtooltip 拳击\n/cast [@boss2] 拳击"},
    {-757,  "macro", "#showtooltip 拳击\n/cast [@boss3] 拳击"},
    {-758,  "macro", "#showtooltip 拳击\n/cast [@boss4] 拳击"},
    {-759,  "macro", "#showtooltip 拳击\n/cast [@boss5] 拳击"},
    {-760,  "macro", "#showtooltip 拳击\n/cast [@focus] 拳击"},
    {-762,  "macro", "#showtooltip 拳击\n/target 维扎克斯将军\n/cast 拳击\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
    {1719,  "spell", "鲁莽"},
    {20252, "macro", "/cast [stance:1/2] !狂暴姿态\n/cast 拦截"},
    {57755, "spell", "英勇投掷"},
    {64382, "spell", "碎裂投掷"},
    {12292, "spell", "死亡之愿"},
    {2458,  "spell", "狂暴姿态"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("fury_warrior", {
    meta = {
        class = "WARRIOR", tab = 2, order = 2, label = "狂暴战",
        keyTalents = {
            -- 泰坦之握(51点天赋)、死亡之愿(31点天赋)
            { tab = 2, spellID = 46917, name = "泰坦之握" },
            { tab = 2, spellID = 12292, name = "死亡之愿" },
        },
    },
    ActionEntries = FURY_ACTIONS,
    name = "小六月（战士-狂暴）",

    GetDefaultConfig = function()
        return {
            smartAOE = true,
            aoeThreshold = 2,
            autoBurst = true,
            autoBurstNonBoss = false,
            autoInterrupt = true,
            prePullCharge = true,
            autoRecklessness = true,
            executeFinisher = false,
            autoHeroicThrow = true,    -- 英勇投掷远程起手开关，默认开；关闭后 Boss 战够不着目标也不推荐英勇投掷
        }
    end,

    GetOptions = function()
        return {
            furyHeader = {
                type = "header",
                name = "【狂暴战专精设置】",
                order = 1,
            },
            useShatteringThrow = {
                type = "toggle",
                name = "使用碎裂投掷",
                desc = "插有碎裂投掷雕文时，在首领战且核心技能有怒气预留的情况下穿插。",
                order = 3.5,
                get = function() return LiuyueChrono:GetSpecConfig("useShatteringThrow") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useShatteringThrow", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "按近身目标数量切换顺劈。P7 只计入本场已接战的有效目标，附近有受控目标时暂停群伤。",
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
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "死亡之愿优先配合嗜血，长战斗按冷却衔接。饰品和橙戒遵循各自的使用模式。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoRecklessness = {
                type = "toggle",
                name = "自动鲁莽",
                desc = "单体配合死亡之愿，多目标给聚怪留出时间。首领收尾时放行。",
                order = 7.1,
                get = function() return LiuyueChrono:GetSpecConfig("autoRecklessness") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoRecklessness", v) end,
            },
            executeFinisher = {
                type = "toggle",
                name = "斩杀收尾",
                desc = "目标低于20%且怒气充足时，可在嗜血和旋风斩的空档打斩杀。默认关闭。",
                order = 7.2,
                get = function() return LiuyueChrono:GetSpecConfig("executeFinisher") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("executeFinisher", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "开启后允许在场景许可的小怪战使用死亡之愿和鲁莽。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            prePullCharge = {
                type = "toggle",
                name = "战前冲锋",
                desc = "脱战且目标在冲锋射程内时推荐冲锋接近（宏自动切战斗姿态，进战后循环切回狂暴姿态）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("prePullCharge") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("prePullCharge", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断（拳击）",
                desc = "目标读条时自动推荐拳击打断（狂暴姿态原生可用）：非Boss战打断所有可打断施法，Boss战仅打断白名单关键法术；维扎克斯「灼热烈焰」按界面打断选择器轮流。需≥10怒气、近战射程",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
            autoHeroicThrow = {
                type = "toggle",
                name = "英勇投掷（远程起手）",
                desc = "开启：Boss 战且目标不在近战范围时自动推荐英勇投掷远程起手；关闭：助手完全不推荐英勇投掷，由你自己手动施放",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("autoHeroicThrow") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoHeroicThrow", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
