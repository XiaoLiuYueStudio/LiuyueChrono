-- 猎人远程群攻、目标与战前共用判定
local _, L = ...
local H = {}
L.Hunter = H

local PROTECTED_CLEAVE = {
    ["动力炸弹"] = true, ["黑暗之核"] = true, ["凯雷塞斯王子"] = true,
    ["塔达拉姆王子"] = true, ["瓦拉纳王子"] = true, ["血兽"] = true,
}
-- 限制的是顶级冷却。短命小怪仍可用即时伤害、斩杀或群攻处理。
local P7_BURST_HOLDS = {
    [651] = {["地狱火导魔者"] = true, ["深渊燃魔"] = true},
    [656] = {["星界光芒"] = true},
    [657] = {["基尔里克"] = true, ["恶魔小鬼"] = true, ["恶魔之链"] = true},
    [658] = {["水元素"] = true, ["被召唤的元素"] = true},
    [662] = {["无法安息的骷髅"] = true},
}
-- 全职业爆发判断共用，保留猎人单独查询接口。
L.P7BurstHolds = P7_BURST_HOLDS
local LOCKDOWN_AURAS = {9484, 118, 6770, 2637, 3355, 20066, 51514}
local cleaveCheck = {at = -1}

local THORIDAL_IDS = {[34334]=true,[269842]=true,[269845]=true,[269846]=true,[269847]=true,[269848]=true,[269849]=true}
local MULTI_NAME = "多重射击"
local VOLLEY_NAME = "乱射"
local TRAP, TRAP_NAME = 425777, "陷阱发射器：爆炸陷阱"
H.Volley = 58434
H.VolleyMinTargets = 4
H.Wait = -761

function H.Hostile(unit)
    return UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit)
end

function H.InRange(name, unit)
    local value = IsSpellInRange and IsSpellInRange(name, unit)
    if value == 0 or value == false then return false end
    if value == 1 or value == true then return true end
end

function H.Learned(id, name)
    name = name or L.Util.SpellName(id)
    return name and L.RotationSkills.Learned(name, id)
end

function H.Usable(id, name, unit)
    if IsUsableSpell then
        local usable, noMana = IsUsableSpell(id)
        if not usable or usable == 0 or (noMana and noMana ~= 0) then return false end
    end
    return not unit or H.InRange(name, unit) ~= false
end

function H.Cooldown(id, gcd, name)
    local learned = H.Learned(id, name)
    if not learned then return 999 end
    if gcd ~= nil then return L.Util.CD(learned, gcd) end
    return L.CombatState:GetSpellCD(learned) or 999
end

function H.Ready(id, gcd, win, unit, name)
    name = name or L.Util.SpellName(id)
    local learned = H.Learned(id, name)
    return learned and L.Util.CD(learned, gcd) <= win and H.Usable(learned, name, unit)
end

function H.HasLegendaryBow()
    local item = GetInventoryItemID and GetInventoryItemID("player", 18)
    return THORIDAL_IDS[item] == true or L:GetSpecConfig("orangeBowManual") == true
end

function H.Worth(ttd, seconds)
    return not ttd or ttd <= 0 or ttd >= seconds
end

function H.TargetLifetime()
    return L.GetDeathPredictTime and L:GetDeathPredictTime()
end

function H.DotAllowed(unit)
    local name = UnitName(unit)
    local policy = L.TargetPolicy
    return not L.APL:IsDotIgnoredUnit(unit) and (not policy or policy:ShouldDot(name))
end

function H.CleaveBlocked(unit)
    local name = UnitName(unit)
    local policy = L.TargetPolicy
    return PROTECTED_CLEAVE[name] or L.APL:IsAOEIgnoredUnit(unit)
        or (policy and not policy:CountsForAoe(name))
end

function H.HoldBurst(name)
    if not L:GetConfig("bossStratsEnabled") then return false end
    local id = L.currentEncounterID or 0
    local holds = P7_BURST_HOLDS[id >= 100000 and id - 100000 or id]
    return holds and holds[name] == true
end

local function SamePack(unit, tx, ty, map)
    if not tx or not ty then return true end
    local x, y, _, unitMap = UnitPosition(unit)
    if not x or not y or map ~= unitMap then return true end
    return (x - tx)^2 + (y - ty)^2 <= 100
end

function H.CleaveSafe()
    if H.CleaveBlocked("target") then return false end
    local guid, now = UnitGUID("target"), GetTime()
    if cleaveCheck.guid == guid and now - cleaveCheck.at < 0.15 then return cleaveCheck.safe end
    local tx, ty, _, map
    if UnitPosition then tx, ty, _, map = UnitPosition("target") end
    local safe = true
    for unit in pairs(L.APL.activePlates or {}) do
        if H.Hostile(unit) and not UnitIsUnit(unit, "target") and H.InRange(MULTI_NAME, unit) == true
            and SamePack(unit, tx, ty, map) then
            if PROTECTED_CLEAVE[UnitName(unit)] then safe = false; break end
            for _, id in ipairs(LOCKDOWN_AURAS) do
                if L.CombatState:GetDebuff(unit, id, "HARMFUL") ~= 0 then safe = false; break end
            end
            if not safe then break end
        end
    end
    cleaveCheck.at, cleaveCheck.guid, cleaveCheck.safe = now, guid, safe
    return safe
end

-- 宏席位固定，冷却和可用性以法术书里实际学到的发射器为准。
function H.TrapCooldown(gcd)
    local rank = H.Learned(TRAP, TRAP_NAME)
    H.trapRank = rank -- 施法回执可能带实际等级的 ID，不能只认宏席位。
    if not rank then return 999 end
    if GetSpellCooldown then
        local start, duration, enabled = GetSpellCooldown(rank)
        if enabled == 0 then return 999 end
        if start and start > 0 and duration and duration > 2 then
            return math.max(0, start + duration - GetTime() - gcd), rank
        end
    end
    return L.Util.CD(rank, gcd), rank
end

function H.TrapReady(spec, gcd, window)
    local cd, rank = H.TrapCooldown(gcd)
    if not rank or cd > window or not L.RotationSkills.Allowed(spec, TRAP)
        or not H.Usable(rank, TRAP_NAME) then return false end
    -- 发射器按地面落点施放，对单位查射程可能返回 0。此时须有普通射击确认目标在射程内。
    if H.InRange(TRAP_NAME, "target") == false and H.InRange(MULTI_NAME, "target") ~= true
        and H.InRange("稳固射击", "target") ~= true then return false end
    return H.CleaveSafe(), cd
end

-- 射击/生存：无效落点没有成功回执时，让出一轮给其它技能，再尝试。兽王有独立重试状态。
local trapOffered, trapRetry, trapTarget = nil, 0, nil
function H.OfferTrap(spec, gcd, window)
    if L:GetSpecConfig("hunterGround")==3 and not H.SafeHover() then return false end
    local now, target = GetTime(), UnitGUID("target")
    if now < trapRetry then return false end
    if not H.TrapReady(spec, gcd, window) then trapOffered = nil; return false end
    if target ~= trapTarget or not trapOffered or now - trapOffered > 2.5 then
        local casting = L.Util.CastingRemain and L.Util.CastingRemain() or 0
        trapTarget, trapOffered = target, now + math.max(gcd, casting)
    elseif now - trapOffered >= 1.15 then
        trapOffered, trapRetry = nil, now + 0.65
        return false
    end
    return true
end

-- 复用 V2 的时限快照；同一 GUID 可能同时出现在首领框和姓名板。
local counted = {}
function H.RangedCount(limit, pack)
    if not H.Hostile("target") or H.CleaveBlocked("target") then return 0 end
    if pack and not pack[UnitName("target")] then return 1 end
    local enemies = L.V2 and L.V2.Enemies
    if not enemies then return 1 end
    local tx, ty, _, map
    if UnitPosition then tx, ty, _, map = UnitPosition("target") end
    local count = 1
    wipe(counted)
    local current = UnitGUID("target")
    for _, record in ipairs(enemies:Snapshot().units) do
        local unit = record.token
        local guid = UnitGUID(unit)
        if guid and guid ~= current and not counted[guid] and H.Hostile(unit) and UnitAffectingCombat(unit)
            and H.InRange(MULTI_NAME, unit) == true and not H.CleaveBlocked(unit) then
            if (not pack or pack[UnitName(unit)]) and SamePack(unit, tx, ty, map) then
                counted[guid] = true
                count = count + 1
                if count >= limit then break end
            end
        end
    end
    return count
end

-- 返回实际学会的等级作 CD/可用性探针。循环仍返回已注册的固定宏席位。
function H.MultiRank(spec)
    if L:GetSpecConfig("autoMultiShot") == false or H.CleaveBlocked("target")
        or not L.RotationSkills.Allowed(spec, 49048) then return nil end
    return H.Learned(49048, MULTI_NAME)
end

function H.MultiReady(rank, cd, window, moving)
    return rank and not moving and cd <= window and H.Usable(rank, MULTI_NAME, "target") and H.CleaveSafe()
end

function H.BurstAllowed(bossTarget, allowTrash, ttd, minimum)
    if not bossTarget or not H.Worth(ttd, minimum) then return false end
    local name = UnitName("target")
    local policy = L.TargetPolicy
    local hold = L.BossStrats and L.BossStrats.BurstHoldAddNames
    if H.HoldBurst(name) or (hold and hold[name]) or (policy and not policy:ShouldBurst(name, bossTarget)) then return false end
    local burst = L.V2 and L.V2.Burst
    return L.Util.SceneBurstOK() and (not burst or burst:AllowedOnTarget())
end

function H.VolleyChannel()
    local cast = UnitChannelInfo and UnitChannelInfo("player")
    return cast == VOLLEY_NAME or cast == "Volley"
end

function H.SafeHover(pack)
    if not H.Hostile("mouseover") or not UnitAffectingCombat("mouseover")
        or H.CleaveBlocked("mouseover") or (pack and not pack[UnitName("mouseover")])
        or H.InRange(MULTI_NAME, "mouseover") ~= true then return false end
    if UnitPosition then
        local x,y,_,map = UnitPosition("target")
        if not SamePack("mouseover", x, y, map) then return false end
    end
    for _, id in ipairs(LOCKDOWN_AURAS) do
        if L.CombatState:GetDebuff("mouseover", id, "HARMFUL") ~= 0 then return false end
    end
    return true
end

function H.CanVolley(gcd, window, moving, mode, count, pack, groundMode)
    -- 兽王复用本轮的同群计数。首领名单只筛选有效目标，所有场景共用乱射下限。
    local hover = not groundMode or groundMode == "hover"
    return mode ~= "single" and not moving and L:GetSpecConfig("autoVolley") == true
        and (not hover or H.SafeHover(pack))
        and H.Ready(H.Volley, gcd, window, nil, VOLLEY_NAME)
        and (count or H.RangedCount(H.VolleyMinTargets)) >= H.VolleyMinTargets and H.CleaveSafe()
end

function H.VolleyOption(order, description)
    return {
        type = "toggle", order = order, name = "密集群怪推荐乱射",
        desc = description or "光标指向已交战的有效敌人、至少四个有效目标且站定时推荐；单体键禁用。",
        get = function() return L:GetSpecConfig("autoVolley") == true end,
        set = function(_, value) L:SetSpecConfig("autoVolley", value) end,
    }
end

-- 圣光之花 1.14：副目标走明确单位令牌，免切主目标的技能直接施放。
local secondaryUnits = {"focus", "mouseover", "boss1", "boss2", "boss3", "boss4", "boss5"}
local killSeats, stingSeats, targetSeats = {}, {}, {}
local lastSting = {}
local lifetime = {}
local nextCleanup = 0
local ENRAGES = {66759, 72143, 35361, 19451, 44806}
local TRANQ = 19801
local MONGOOSE = 53339
local FOCUS_TRANQ = -8410
local MD_TARGET = -8411
local MD_PET = -8412
local CHAINS = -8413
local RETURN_TO_ILLHOOF = -8414
local sawChainTarget = false

local function AddAction(actions, id, macro)
    actions[#actions + 1] = {id, "macro", macro}
end

for i, unit in ipairs(secondaryUnits) do
    killSeats[unit] = i == 1 and 9061006 or -8420 - i
    stingSeats[unit] = i == 1 and 9049001 or -8430 - i
    targetSeats[unit] = -8440 - i
end

function H.AddActions(actions)
    local registered = {}
    for _, action in ipairs(actions) do registered[action[1]] = true end
    for _, unit in ipairs(secondaryUnits) do
        if not registered[killSeats[unit]] then
            AddAction(actions, killSeats[unit], "/cast [@" .. unit .. ",harm,nodead] 杀戮射击")
        end
        if not registered[stingSeats[unit]] then
            AddAction(actions, stingSeats[unit], "/cast [@" .. unit .. ",harm,nodead] 毒蛇钉刺")
        end
        AddAction(actions, targetSeats[unit], "/target [@" .. unit .. ",harm,nodead]")
        actions[#actions].hunterTarget=true
    end
    AddAction(actions, MONGOOSE, "/cast [harm,nodead] 猫鼬撕咬")
    AddAction(actions, TRANQ, "/cast [harm,nodead] 宁神射击")
    AddAction(actions, FOCUS_TRANQ, "/cast [@focus,harm,nodead] 宁神射击")
    AddAction(actions, MD_TARGET, "/cast [@targettarget,help,nodead] 误导")
    AddAction(actions, MD_PET, "/cast [@pet,help,nodead] 误导")
    AddAction(actions, CHAINS, "/targetexact 恶魔之链")
    actions[#actions].hunterTarget=true
    AddAction(actions, RETURN_TO_ILLHOOF, "/targetexact 特雷斯坦·邪蹄")
end

local function EligibleSecondary(unit, spell)
    if not H.Hostile(unit) or UnitIsUnit(unit, "target") or not UnitAffectingCombat(unit)
        or not H.DotAllowed(unit) or H.InRange(spell, unit) ~= true then return false end
    for _, id in ipairs(LOCKDOWN_AURAS) do
        if L.CombatState:GetDebuff(unit, id, "HARMFUL") ~= 0 then return false end
    end
    return true
end

function H.SecondaryKill(gcd, window)
    local allowFocus = L:GetSpecConfig("autoFocusKillShot")
    local allowMulti = L:GetSpecConfig("hunterSecondaryKill")
    if not allowFocus and not allowMulti then return nil end
    local rank = H.Learned(61006, "杀戮射击")
    if not rank or L.Util.CD(rank, gcd) > window then return nil end
    if IsUsableSpell then
        local _, noMana = IsUsableSpell(rank)
        if noMana and noMana ~= 0 then return nil end
    end
    for _, unit in ipairs(secondaryUnits) do
        if (allowMulti or unit == "focus") and EligibleSecondary(unit, "杀戮射击")
            and L.Util.HPPercent(unit) <= 20 then return killSeats[unit] end
    end
end

local function WorthSting(guid, unit, now, seconds)
    local hp = UnitHealth(unit)
    local focus = unit == "focus"
    local sample = lifetime[guid]
    if not sample or (focus and now - sample.at > 3) then
        sample = {hp = hp, at = now}
        lifetime[guid] = sample
    end
    sample.seen = now
    local elapsed = now - sample.at
    local lost = sample.hp - hp
    if elapsed >= 1 then
        sample.at, sample.hp = now, hp
        if lost > 0 then
            sample.ttd = hp * elapsed / lost
        elseif focus or lost < 0 or elapsed > 4 then
            sample.ttd = nil
        end
    end
    -- 手选焦点没有近期掉血样本时也能上毒，鼠标和首领框架仍须先确认存活时间。
    if not sample.ttd and not focus then return false end
    return (not sample.ttd or sample.ttd >= seconds) and L.Util.HPPercent(unit) > 20
end

function H.SecondarySting(gcd, window, useFocus, focusRefresh)
    local allowMulti = L:GetSpecConfig("hunterSecondarySting")
    if (not useFocus and not allowMulti) or L:GetAOEMode() == "single" then return nil end
    local rank = H.Learned(49001, "毒蛇钉刺")
    if not rank or L.Util.CD(rank, gcd) > window or not H.Usable(rank, "毒蛇钉刺") then return nil end
    local now = GetTime()
    local minimum = tonumber(L:GetSpecConfig("hunterSecondaryLifetime")) or 12
    if now >= nextCleanup then
        nextCleanup = now + 15
        for guid, sample in pairs(lifetime) do if now - sample.seen > 20 then lifetime[guid] = nil end end
        for guid, at in pairs(lastSting) do if now - at > 3 then lastSting[guid] = nil end end
    end
    for _, unit in ipairs(secondaryUnits) do
        if (allowMulti or unit == "focus") and EligibleSecondary(unit, "毒蛇钉刺") then
            local guid = UnitGUID(unit)
            if guid and UnitName(unit) ~= "恶魔之链" and WorthSting(guid, unit, now, minimum)
                and now - (lastSting[guid] or -10) > 2 then
                local left = L.CombatState:GetDebuff(unit, rank, "HARMFUL|PLAYER")
                local refresh = unit == "focus" and useFocus and focusRefresh or 0
                if left >= 0 and left <= refresh then return stingSeats[unit] end
            end
        end
    end
end

local watcher = CreateFrame("Frame")
if select(2, UnitClass("player")) == "HUNTER" then
    watcher:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    if watcher.RegisterUnitEvent then watcher:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    else watcher:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED") end
    watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
end
watcher:SetScript("OnEvent", function(_, event, unit, castGUID, spell)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit == "player" and (spell == TRAP or (spell and spell == H.trapRank) or castGUID == TRAP_NAME) then
            trapOffered, trapRetry = nil, GetTime() + 3
        end
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        trapOffered, trapTarget = nil, nil
        wipe(lifetime)
        wipe(lastSting)
        sawChainTarget = false
        return
    end
    if not L:GetSpecConfig("hunterSecondarySting") and not L:GetSpecConfig("autoFocusDushedingci") then return end
    if not CombatLogGetCurrentEventInfo then return end
    local _, sub, _, source, _, _, _, target, _, _, _, id, name = CombatLogGetCurrentEventInfo()
    if sub == "SPELL_CAST_SUCCESS" and target and (id == 49001 or name == "毒蛇钉刺")
        and source == UnitGUID("player") then lastSting[target] = GetTime() end
end)

function H.AimedMode(moving, fallback)
    local mode = L:GetSpecConfig("hunterAimedMode") or fallback
    return mode == "always" or (mode == "moving" and moving) or (mode == "stationary" and not moving)
end

function H.MeleeFallback(gcd, window)
    if L:GetSpecConfig("hunterMongoose") and H.InRange("猫鼬撕咬", "target") == true
        and H.InRange("多重射击", "target") == false and H.Ready(MONGOOSE, gcd, window, "target", "猫鼬撕咬") then
        return MONGOOSE
    end
end

function H.Tranquilize(gcd, window)
    if not L:GetSpecConfig("hunterTranquilize") or not H.Ready(TRANQ, gcd, window, nil, "宁神射击") then return nil end
    for _, unit in ipairs({"target", "focus"}) do
        if H.Hostile(unit) and UnitAffectingCombat(unit) and H.InRange("宁神射击", unit) == true then
            for _, id in ipairs(ENRAGES) do
                if L.CombatState:GetBuff(unit, id, "HELPFUL") ~= 0 then
                    return unit == "target" and TRANQ or FOCUS_TRANQ
                end
            end
        end
    end
end

function H.MisdirectionAction(gcd, window)
    if not H.Ready(34477, gcd, window, nil, "误导") or L.CombatState:GetBuff("player", 34477, "HELPFUL") ~= 0 then return nil end
    local mode = L:GetSpecConfig("hunterMisdirectionTarget") or "auto"
    local function recipient(unit)
        return UnitExists(unit) and UnitIsFriend("player", unit) and not UnitIsDead(unit)
            and not UnitIsUnit("player", unit) and (not UnitIsConnected or UnitIsConnected(unit)) and H.InRange("误导", unit) == true
    end
    if (mode == "auto" or mode == "focus") and recipient("focus") then return 34477 end
    if mode == "auto" and recipient("targettarget") then return MD_TARGET end
    if mode == "pet" and recipient("pet") then return MD_PET end
end

local markedAction,markedUnit,markedGUID,markedOrigin
local function markTarget(id,unit)
    markedAction,markedUnit,markedGUID,markedOrigin=id,unit,UnitGUID(unit),UnitGUID("target")
    return id
end
function H.ConfirmTarget(id)
    if id~=markedAction or not markedGUID or UnitGUID("target")~=markedOrigin
        or UnitGUID(markedUnit)~=markedGUID then return false end
    return H.TargetAction()==id
end
function H.TargetAction()
    local policy = L.TargetPolicy
    if policy and policy.AutoTargetEnabled and not policy:AutoTargetEnabled() then return nil end
    if not UnitAffectingCombat("player") then return nil end
    local hasTarget = H.Hostile("target")
    -- 新版由公共逻辑处理已确认死亡的目标，友方、主动取消、消失不会触发接敌。
    if policy and policy.RecoveryAction and not hasTarget then return nil end
    local recover = not hasTarget and L:GetSpecConfig("hunterRecoverTarget")
    local marker = tonumber(L:GetSpecConfig("hunterPriorityMarker")) or 0
    if marker > 0 and hasTarget and GetRaidTargetIndex and GetRaidTargetIndex("target") == marker then marker = 0 end
    if L:GetSpecConfig("hunterPriorityChains") and L:GetConfig("bossStratsEnabled")
        and (L.currentEncounterID == 657 or L.currentEncounterID == 100657) then
        local name = UnitName("target")
        if name == "恶魔之链" then sawChainTarget = true end
        if hasTarget and name ~= "恶魔之链" then sawChainTarget = false end
        if name ~= "恶魔之链" then
            for unit in pairs(L.APL.activePlates or {}) do
                if UnitName(unit) == "恶魔之链" and H.Hostile(unit)
                    and H.InRange("多重射击", unit) == true then return markTarget(CHAINS,unit) end
            end
        end
        if sawChainTarget and not hasTarget then
            for _, unit in ipairs(secondaryUnits) do
                if UnitName(unit) == "特雷斯坦·邪蹄" and H.Hostile(unit)
                    and H.InRange("多重射击", unit) == true then return RETURN_TO_ILLHOOF end
            end
        end
    else
        sawChainTarget = false
    end
    if not recover and marker == 0 then return nil end
    for _, unit in ipairs(secondaryUnits) do
        if EligibleSecondary(unit, "多重射击")
            and (not policy or not policy.MarkerAllowed or policy:MarkerAllowed(unit))
            and (recover or (GetRaidTargetIndex and GetRaidTargetIndex(unit) == marker)) then
            return markTarget(targetSeats[unit],unit)
        end
    end
end

function H.PullWithin(pull, key, fallback)
    local seconds = tonumber(L:GetSpecConfig(key)) or fallback
    return seconds > 0 and pull:Within(seconds)
end

function H.AddOptions(options, aimedDefault)
    local function toggle(key, name, desc, order)
        options[key] = {type="toggle", name=name, desc=desc, order=order,
            get=function() return L:GetSpecConfig(key) == true end,
            set=function(_, value) L:SetSpecConfig(key, value) end}
    end
    local function range(key, name, desc, order, default, maximum, step)
        options[key] = {type="range", name=name, desc=desc, order=order, min=0, max=maximum, step=step,
            get=function() return L:GetSpecConfig(key) or default end,
            set=function(_, value) L:SetSpecConfig(key, value) end}
    end
    toggle("hunterSecondaryKill", "副目标杀戮射击", "寻找交战中、未受控且在射程的焦点、鼠标指向或首领框架目标。", 144)
    toggle("hunterSecondarySting", "副目标毒蛇钉刺", "主循环有空档时优先给已交战的焦点补毒蛇钉刺，再检查鼠标指向和副首领。无需自动转火，强制单体时暂停。", 145)
    range("hunterSecondaryLifetime", "副目标钉刺最低预计存活", "单位秒。焦点血量平稳时允许上毒，有近期掉血记录时按此阈值判断。", 146, 12, 30, 1)
    toggle("hunterTranquilize", "宁神驱散", "只在当前目标或焦点出现已登记的可驱散狂暴时推荐。", 147)
    -- 死亡后接敌在战斗设置中统一选择，不再叠加猎人专用开关。
    toggle("hunterPriorityChains", "优先切邪蹄锁链", "卡拉赞邪蹄战中发现射程内活锁链时推荐切过去。", 149)
    range("hunterPriorityMarker", "团队标记优先级目标", "填对应图标的序号。0 关闭，8 为骷髅。", 150, 0, 8, 1)
    options.hunterMisdirectionTarget = {
        type="select", name="误导目标", order=151,
        values={auto="友方焦点或目标的目标", focus="仅友方焦点", pet="自己的宠物"},
        get=function() return L:GetSpecConfig("hunterMisdirectionTarget") or "auto" end,
        set=function(_, value) L:SetSpecConfig("hunterMisdirectionTarget", value) end,
    }
    do
        options.hunterMisdirectionTarget.values.tank = "当前坦克或团队坦克"
        options.hunterMisdirectionTarget.values.named = "指定队员"
        options.bmMisdirName = {
            type="input", name="指定误导队员", desc="填写队员名或角色名-服务器。未匹配、重名或超出射程时跳过。",
            order=151.5, get=function() return L:GetSpecConfig("bmMisdirName") or "" end,
            set=function(_, value) L:SetSpecConfig("bmMisdirName", strtrim(value or "")) end,
        }
    end
    if options.bmHeader then
        range("bmPullHawk", "倒数雄鹰射击", "可能提前开怪。0 关闭，开启后替代预读稳固。", 155.1, 0, 3.5, 0.5)
        range("bmPullAspect", "倒数龙鹰守护", "倒数时切回龙鹰守护，0 关闭。", 155.2, 5, 10, 0.5)
    end
    range("hunterPullMark", "倒数猎人印记", "倒数剩余时间，0 关闭这一项。", 152, 6.5, 10, 0.5)
    range("hunterPullMisdir", "倒数误导", "倒数剩余时间，0 关闭这一项。", 153, 5, 10, 0.5)
    range("hunterPullTrap", "倒数预铺陷阱", "倒数剩余时间，0 关闭这一项。", 154, 4, 8, 0.5)
    range("hunterPullSteady", "倒数预读稳固", "倒数剩余时间，0 关闭这一项。", 155, 2, 5, 0.5)
    options.hunterAimedMode = {
        type="select", name="瞄准射击时机", order=156,
        values={always="站定或移动", moving="仅移动时", stationary="仅站定时", off="关闭"},
        get=function() return L:GetSpecConfig("hunterAimedMode") or aimedDefault end,
        set=function(_, value) L:SetSpecConfig("hunterAimedMode", value) end,
    }
    toggle("hunterMongoose", "近身补猫鼬撕咬", "目标在近战且超出多重射击的近距离下限时才推荐。", 157)
    return options
end
