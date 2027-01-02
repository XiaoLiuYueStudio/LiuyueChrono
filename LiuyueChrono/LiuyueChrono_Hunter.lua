-- 猎人远程群攻、目标与战前共用判定
local _, L = ...
local H = {}
L.Hunter = H

function H.PetMode()
    return L:GetSpecConfig("petStance") or "smart"
end

-- 只在补攻和脱战准备时读取暴雪宠物条。旧接口在图标前多返回一个副标题。
-- 只取命令令牌和实际激活位，不能把“允许自动施放”当成正在执行。
local function flag(v)
    if v == 1 or v == true then return true end
    if v == 0 or v == false then return false end
end
local function petFields(name, icon, token, active, legacyActive, ...)
    if not name then return end
    if type(token) == "boolean" or (flag(token) ~= nil and icon ~= nil)
        or (token == nil and icon ~= nil and select("#", ...) == 2) then
        return name, flag(token), flag(active)
    end
    return name, flag(active), flag(legacyActive)
end
function L.PetActionState(slot)
    if GetPetActionInfo then return petFields(GetPetActionInfo(slot)) end
end
local stances = { PET_MODE_AGGRESSIVE="aggressive", PET_MODE_PASSIVE="passive",
    PET_MODE_DEFENSIVE="defensive", PET_MODE_ASSIST="assist",
    ["主动"]="aggressive", ["被动"]="passive", ["防御"]="defensive", ["协助"]="assist" }
function L.ActualPetStance()
    if not GetPetActionInfo or not UnitExists("pet") then return end
    for i=1,10 do
        local name, token, active = L.PetActionState(i)
        if token and active then
            local mode = stances[name] or stances[_G[name]]
            if mode then return mode end
        end
    end
end
function H.PetAttacking()
    for i=1,10 do
        local name, token, active = L.PetActionState(i)
        if token and (name == "PET_ACTION_ATTACK" or name == "攻击") then return active end
    end
end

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
    for _,id in ipairs(LOCKDOWN_AURAS) do
        if L.CombatState:GetDebuff("target",id,"HARMFUL")~=0 then return false end
    end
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

-- 远程武器存在近距离盲区。只用真实的近战距离证据放行地面技。
function H.InMeleeRange()
    return H.InRange("猛禽一击","target")==true or H.InRange("猫鼬撕咬","target")==true
        or (L.Util.WithinYardsStrict and L.Util.WithinYardsStrict("target",5))
end

-- 国服替换法术偶尔只接受名称查询。仅在已学等级查不到状态时回查同名技能。
function H.GroundUsable(rank, name)
    if not rank then return false end
    if not IsUsableSpell then return true end
    local usable,noMana=IsUsableSpell(rank)
    if noMana and noMana~=0 then return false end
    if usable==nil then return H.Usable(name,name) end
    return usable~=false and usable~=0
end

function H.TrapReady(spec, gcd, window)
    local cd, rank = H.TrapCooldown(gcd)
    if not rank or cd > window or not L.RotationSkills.Allowed(spec, TRAP)
        or not H.GroundUsable(rank, TRAP_NAME) then return false end
    -- 发射器按地面落点施放，对单位查射程可能返回 0。此时须有普通射击确认目标在射程内。
    if H.InRange(TRAP_NAME, "target") == false and H.InRange(MULTI_NAME, "target") ~= true
        and H.InRange("稳固射击", "target") ~= true
        and not (spec=="beast_mastery" and H.InMeleeRange()) then return false end
    return H.CleaveSafe(), cd
end

-- 射击/生存：无效落点没有成功回执时，让出一轮给其它技能，再尝试。兽王有独立重试状态。
local trapOffered, trapRetry, trapTarget = nil, 0, nil
function H.OfferTrap(spec, gcd, window, scene, pack)
    local option=L:GetSpecConfig("hunterGround")
    local ground=option==3 and "hover" or option==2 and "manual" or "cursor"
    if not H.GroundOK(ground,scene,pack) then return false end
    local now, target = GetTime(), UnitGUID("target")
    if now < trapRetry then return false, "retry" end
    if not H.TrapReady(spec, gcd, window) then trapOffered = nil; return false end
    if target ~= trapTarget or not trapOffered or now - trapOffered > 2.5 then
        local casting = L.Util.CastingRemain and L.Util.CastingRemain() or 0
        trapTarget, trapOffered = target, now + math.max(gcd, casting)
    elseif now - trapOffered >= 1.15 then
        trapOffered, trapRetry = nil, now + 0.65
        return false, "retry"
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

-- 只统计实际交战的同群单位。默认三目标用多重，四目标起才考虑乱射。
-- 部件战补计姓名板漏掉的首领部件。场景内的碎石、星体、地狱火等不抬高计数。
local packNames = {
    [649] = "莫加尔大王 盲眼先知 克洛什·火拳 召唤者沃尔姆 疯狂的基戈尔",
    [650] = "屠龙者格鲁尔 格鲁尔",
    [651] = "玛瑟里顿 地狱火导魔者 深渊燃魔",
    [652] = "猎手阿图门 午夜",
    [653] = "莫罗斯 吉拉·拜瑞巴克女伯爵 卡翠欧娜·沃宁迪女伯爵 克里斯宾·费伦斯伯爵 拉弗·德鲁格尔男爵 杜萝希·米尔斯迪普女伯爵 罗宾·达尼斯伯爵",
    [654] = "贞节圣女",
    [655] = "歌剧院 大灰狼 罗密欧 朱丽叶 多萝茜 铁皮人 稻草人 胆小的狮子 托托 巫婆",
    [656] = "馆长 星界光芒",
    [657] = "特雷斯坦·邪蹄 恶魔小鬼 基尔里克",
    [658] = "埃兰之影 被召唤的元素 水元素",
    [659] = "虚空幽龙",
    [661] = "玛克扎尔王子",
    [662] = "无法安息的骷髅",
    [3762] = "特里斯·黯血王子",
    [747] = "XT-002拆解者 XS-013废料机器人 生命火花",
    [748] = "钢铁议会 断钢者 符文大师莫尔基姆 符文大师莫尔格姆 唤雷者布隆迪尔",
    [750] = "欧尔莉亚 圣所警卫 群居护卫者",
    [753] = "弗蕾亚 爆炸鞭笞者 迅疾鞭笞者 风暴鞭笞者 古代水之精魂",
    [755] = "维扎克斯将军 萨隆邪铁畸体",
    [757] = "观察者奥尔加隆",
}
local parts = {
    [749] = {"科隆加恩", "左臂", "右臂"},
    [754] = {"巨兽二型", "VX-001", "空中指挥单位"},
}
local sceneOf, sceneBoss = {["夜之魇"]=662, ["Prince Tenris Mirkblood"]=3762}, {[662]="夜之魇", [754]="米米尔隆"}
for id, names in pairs(packNames) do
    local group = {}
    for name in names:gmatch("%S+") do
        sceneBoss[id] = sceneBoss[id] or name
        group[name] = true
        -- 水元素等通用怪名只在已确认的遭遇中生效。
        if name ~= "水元素" and name ~= "被召唤的元素" and name ~= "午夜" then sceneOf[name] = id end
    end
    packNames[id] = group
end
for id, names in pairs(parts) do
    sceneBoss[id] = sceneBoss[id] or names[1]
    for _, name in ipairs(names) do sceneOf[name] = id end
end

function H.Scene()
    if not L:GetConfig("bossStratsEnabled") then return end
    local id, name = L.currentEncounterID or 0, UnitName("target")
    if id >= 100000 then id = id - 100000 end
    if id == 0 then id = sceneOf[name] end
    if not sceneBoss[id] then return end
    local off = L:GetConfig("disabledBosses")
    if off and (off[id] or off[id + 100000] or off[name] or off[sceneBoss[id]]) then return end
    return id, packNames[id]
end


H.SceneBoss = sceneBoss
local scan = {}
function H.Count(scene, limit, pack)
    local apl = L.APL
    if parts[scene] and apl.CountNamedUnits then
        local now = GetTime()
        if scene ~= scan.partScene or not scan.nextPartScan or now >= scan.nextPartScan then
            scan.partScene, scan.nextPartScan = scene, now + 0.15
            scan.partCount = apl:CountNamedUnits(parts[scene]) or 0
        end
        local n = scan.partCount
        if scene == 749 then return math.min(3, n) end
        if n >= 2 then return math.min(3, n) end
    end
    return H.RangedCount(limit, pack)
end

-- 三系共享首领判定。保留本人控制及首领特殊施法，不从固定时间轴猜测。
local casters = {"target","focus","boss1","boss2","boss3","boss4","boss5"}
local protectedCasts = {
    [650] = { [33525]=true, [33654]=true, ["大地冲击"]=true, ["碎裂"]=true, ["Ground Slam"]=true, ["Shatter"]=true },
    [654] = { [29511]=true, ["忏悔"]=true, ["Repentance"]=true },
    [658] = { [29973]=true, ["魔爆术"]=true, ["奥术爆炸"]=true, ["超强奥爆"]=true, ["超强奥术爆炸"]=true, ["Arcane Explosion"]=true },
}
local gruulDebuffs = {33525,39187,33572,33652}
function H.ControlWindow(scene)
    if not scene then return false end
    local cs = L.CombatState
    if scene == 653 then
        return UnitName("target")=="莫罗斯" and cs:GetBuff("target",29448,"HELPFUL")~=0
    end
    local spells = protectedCasts[scene]
    if not spells then return false end
    if scene == 650 then
        for _,id in ipairs(gruulDebuffs) do
            if cs:GetDebuff("player",id,"HARMFUL")~=0 then return true end
        end
    elseif scene == 654 and cs:GetDebuff("player",29511,"HARMFUL")~=0 then
        return true
    end
    for _,u in ipairs(casters) do
        if H.Hostile(u) and (u=="target" or UnitName(u)==sceneBoss[scene] or sceneOf[UnitName(u)]==scene) then
            local spell,_,_,_,_,_,_,_,id=UnitCastingInfo(u)
            local known=L.BossStrats and L.BossStrats.DodgeBySpell
            local rule=known and known[scene==658 and 29973 or scene==650 and 33654 or 0]
            if spells[id] or spells[spell] or (rule and rule.names and rule.names[spell]) then return true end
        end
    end
    return false
end

local dangerNames = { ["烈焰喷射"]=true, ["大地震颤"]=true, ["震耳咆哮"]=true, ["恐怖咆哮"]=true,
    ["Ground Tremor"]=true, ["Flame Jets"]=true, ["Terrifying Roar"]=true, [63473]=true, [64189]=true }
local dangerAt, dangerEnd, dangerGUID, dangerEncounter
function H.Danger(now)
    if not UnitCastingInfo or not L:GetConfig("bossStratsEnabled") then return 999 end
    local id, guid = L.currentEncounterID or 0, UnitGUID("target")
    if id >= 100000 then id = id - 100000 end
    local off = L:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[sceneBoss[id]] or off[UnitName("target")]) then return 999 end
    if dangerAt and now>=dangerAt and now-dangerAt<0.1 and id==dangerEncounter and guid==dangerGUID then
        return dangerEnd-now
    end
    local earliest=now+999
    for _,u in ipairs(casters) do
        if H.Hostile(u) and (u~="focus" or UnitAffectingCombat(u)) and not (off and off[UnitName(u)]) then
            local spell,_,_,_,finish,_,_,_,sid=UnitCastingInfo(u)
            if (dangerNames[spell] or dangerNames[sid]) and type(finish)=="number" and finish>now*1000 then
                earliest=math.min(earliest,finish/1000)
            end
        end
    end
    dangerAt,dangerEnd,dangerGUID,dangerEncounter=now,earliest,guid,id
    return earliest-now
end

function H.CanSteady(danger,gcd)
    return danger > gcd + L.Util.CastTime(49052) + 0.4
end

-- 只有下一发确实能打出的技能才值得暂停稳固。保留真实 CD 供准备就绪判断。
function H.WaitCD(spec,id,gcd,name)
    if not L.RotationSkills.Allowed(spec,id) then return 999 end
    name=name or L.Util.SpellName(id)
    local rank=H.Learned(id,name)
    if not rank or not H.Usable(rank,name,"target") then return 999 end
    return L.Util.CD(rank,gcd)
end

local blockedCursor = {["科隆加恩"]=true, ["左臂"]=true, ["右臂"]=true}
function H.GroundOK(mode,scene,pack)
    if mode=="off" then return false end
    if mode=="manual" then return true end
    if scene==749 and blockedCursor[UnitName("mouseover")] then return false end
    return mode~="hover" or H.SafeHover(pack)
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
    if not bossTarget or not H.Worth(ttd, minimum) or H.ControlWindow(H.Scene()) then return false end
    local name = UnitName("target")
    local policy = L.TargetPolicy
    local hold = L.BossStrats and L.BossStrats.BurstHoldAddNames
    if H.HoldBurst(name) or (hold and hold[name]) or (policy and not policy:ShouldBurst(name, bossTarget)) then return false end
    local burst = L.V2 and L.V2.Burst
    return L.Util.SceneBurstOK() and (not burst or burst:AllowedOnTarget())
end

-- 只调度输出种族技。名称、图标和冷却使用玩家实际学会的技能。
local racialNames = { Orc="血性狂怒", Troll="狂暴", Dwarf="石像形态", Human="狮心" }
local racialDefaults = { Orc=20572, Troll=26297, Dwarf=20594 }
local racialID, racialCastAt, racialOfferAt, rapidWaitAt
function H.RacialMode()
    local cfg = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.racial
    local legacy = cfg and cfg.mode
    local timing = L:GetConfig("auxRacialMode")
    if L:GetConfig("auxRacial") == false or timing == "manual" or legacy == "off" then return end
    if timing == "cd" or legacy == "cd" then return "cd" end
    return legacy or "smart"
end

local function racialSpell()
    local race = UnitRace and select(2, UnitRace("player"))
    local name = racialNames[race]
    if not name then return end
    local skills = L.RotationSkills
    local id
    if skills.LearnedRacial then id = skills.LearnedRacial(name)
    else id = H.Learned(racialDefaults[race], name) end
    if race == "Dwarf" and id ~= 20594 then id = nil end
    return id, name
end

H.RacialSpell = racialSpell

function H.RacialReady(seat)
    if not UnitAffectingCombat("player") then return end
    local id, name = racialSpell()
    if not id then return end
    if racialCastAt and GetTime() - racialCastAt < 1 then return end
    if (L.CombatState:GetSpellCD(id) or 999) > 0.05 or not H.Usable(id, name) then return end
    if GetSpellCooldown then
        local start, duration, enabled = GetSpellCooldown(id)
        if enabled == 0 or (start and start > 0 and duration and start + duration > GetTime() + 0.05) then return end
    end
    if id == 20594 and L.CombatState:GetBuff("player",65116,"HELPFUL") ~= 0 then return end
    racialID = id
    return id
end

-- 射击、生存使用公共独立席位。急速射击即使手动或处于冷却也不会挡住种族技。
function H.RacialAction(burst, isBoss, ttd, rapidReady)
    if not L:GetSpecConfig("enableAutoBurst") then return end
    local mode = H.RacialMode()
    if not mode or not isBoss then return end
    -- 随爆发时先开急速射击。即使未收到急速射击成功回执，最多也只等一次按键窗口。
    if not burst and not (ttd and ttd > 0 and ttd < 7 and H.BurstAllowed(isBoss, false, ttd, 2)) then return end
    if not H.RacialReady(-114) then return end
    local now = GetTime()
    if mode ~= "cd" and rapidReady then
        rapidWaitAt = rapidWaitAt or now
        if now - rapidWaitAt < 0.5 then return end
    else
        rapidWaitAt = nil
    end
    if not racialOfferAt or now - racialOfferAt >= 1.5 then racialOfferAt = now end
    if now - racialOfferAt < 0.4 then return -114 end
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

-- 一个落点菜单兼容老版开关。已关闭的角色不会因更新重新开启乱射。
function H.VolleyLimit()
    return math.max(3,math.min(7,math.floor(tonumber(L:GetSpecConfig("hunterVolleyCount")) or H.VolleyMinTargets)))
end

function H.VolleyMode()
    if not L:GetSpecConfig("autoVolley") then return "off" end
    local mode = L:GetSpecConfig("bmVolleyMode")
    if mode=="off" or mode=="manual" or mode=="cursor" then return mode end
    return "hover"
end

function H.CanVolley(gcd, window, moving, mode, count, pack, groundMode)
    if mode=="single" or moving or groundMode=="off" or not L:GetSpecConfig("autoVolley") then return false end
    local limit=H.VolleyLimit()
    return ((groundMode or "hover")~="hover" or H.SafeHover(pack))
        and H.Ready(H.Volley, gcd, window, nil, VOLLEY_NAME)
        and (count or H.RangedCount(limit,pack)) >= limit and H.CleaveSafe()
end

function H.VolleyAction(gcd,win,moving,mode,scene,pack,control,danger)
    if moving or mode=="single" or control or danger<=gcd+6.4 then return end
    local ground=H.VolleyMode()
    if not H.GroundOK(ground,scene,pack) then return end
    local count=H.Count(scene,H.VolleyLimit(),pack)
    if H.CanVolley(gcd,win,moving,mode,count,pack,ground) then
        return ground=="manual" and -8916 or H.Volley
    end
end

function H.VolleyOption(order,bm)
    local values={off="关闭",hover="指向交战目标",cursor="鼠标位置",manual="手动选落点"}
    return {
        type="select",name="乱射落点",order=order,values=values,sorting={"off","hover","cursor","manual"},
        desc="默认指向同群交战目标。鼠标位置直接落地，手动模式还需点击地面。强制单体或附近有控场时不推荐。",
        get=function()
            if L:GetSpecConfig("autoVolley")==nil then return bm and "hover" or "off" end
            return H.VolleyMode()
        end,
        set=function(_,v)
            if not values[v] then return end
            L:SetSpecConfig("bmVolleyMode",v)
            L:SetSpecConfig("autoVolley",v~="off")
        end
    }
end

-- 只有明确启用脱战回蓝时才切换，留出回差避免在同一蓝量来回切守护。
function H.RestAspect(mana,viper,gcd,win)
    local threshold=tonumber(L:GetSpecConfig("hunterOocMana")) or 0
    if threshold<=0 or (L.Prepull and L.Prepull:Active()) then return end
    if viper then
        if mana>=math.min(100,threshold+10) and H.Ready(61847,gcd,win,nil,"龙鹰守护") then return true,61847 end
        return true
    end
    if not viper and mana<=threshold and H.Ready(34074,gcd,win,nil,"蝰蛇守护") then return true,34074 end
end

function H.PullAspectTime()
    return tonumber(L:GetSpecConfig("hunterAspectSeconds")) or (L:GetSpecConfig("hunterPullHawk")==false and 0 or 5)
end

function H.ManaLimits()
    local low=math.min(40,math.max(5,tonumber(L:GetSpecConfig("hunterViperEnter")) or 22))
    local high=math.min(100,math.max(low+5,tonumber(L:GetSpecConfig("hunterViperExit")) or 55))
    return low,high
end

function H.Aspect(inCombat,gcd,win)
    if not L:GetSpecConfig("enableAutoViper") then return end
    local cs=L.CombatState
    local viper=cs:GetBuff("player",34074,"HELPFUL")~=0
    local mana=L.Util.ManaPercent()
    local low,high=H.ManaLimits()
    if not inCombat then
        if L.Prepull and L.Prepull:Active() then
            local seconds=H.PullAspectTime()
            if seconds<=0 or not L.Prepull:Within(seconds) then return end
        else
            local hold,action=H.RestAspect(mana,viper,gcd,win)
            if hold then return action end
            return
        end
    elseif not viper and mana<=low and H.Ready(34074,gcd,win) then return 34074 end
    if (not viper or mana>=high or (H.HawkDue and H.HawkDue(mana,inCombat)))
        and cs:GetBuff("player",61847,"HELPFUL")==0 and H.Ready(61847,gcd,win) then return 61847 end
end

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
        if unit == "player" and racialID and spell == racialID then
            racialCastAt, racialOfferAt, rapidWaitAt = GetTime(), nil, nil
        end
        if unit == "player" and (spell == TRAP or (spell and spell == H.trapRank) or castGUID == TRAP_NAME) then
            trapOffered, trapRetry = nil, GetTime() + 3
        end
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        racialID, racialCastAt, racialOfferAt, rapidWaitAt = nil, nil, nil, nil
        trapOffered, trapTarget, trapRetry = nil, nil, 0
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
local bm=options.bmHeader~=nil
    options.bmVolleyMode=H.VolleyOption(90,bm)
    range("hunterVolleyCount","乱射最低目标数","按同群交战目标计数，默认 4。不会绕过控场保护。",90.1,4,7,1)
    options.hunterVolleyCount.min=3
    range("hunterOocMana","脱战蝰蛇蓝量 %","需要开启自动守护。0 关闭，开启后在阈值以上再回 10% 蓝切回龙鹰，倒数优先。",157.1,0,90,5)
    if bm then
        range("bmHawkLead","雄鹰最少提前秒数","0 使用动态计算。两只雄鹰均在场时，可为高延迟额外预留时间。仍保留强快照升级和豪猪续放优先级。",32.1,0,5,0.5)
    else
        range("hunterViperEnter","切蝰蛇蓝量 %","战斗中蓝量不高于此值时切蝰蛇。",2.1,22,40,1)
        options.hunterViperEnter.min=5
        range("hunterViperExit","回龙鹰蓝量 %","常规回蓝结束值。至少比切蝰蛇高 5 个百分点。多重蝰蛇舞仍可提前切回。",2.2,55,100,1)
        options.hunterViperExit.min=10
        options.hunterViperExit.get=function() return select(2,H.ManaLimits()) end
        range("hunterAspectSeconds","倒数切回龙鹰","倒数剩余秒数，0 关闭。继承旧版倒数切回设置。",155.2,5,10,0.5)
        options.hunterAspectSeconds.get=H.PullAspectTime
    end

    return options
end
