-- 法师三系共用的首领应对。只选已注册的动作，不切换当前目标。
local _, L = ...
local M, CS, Util = {}, L.CombatState, L.Util
L.MageMechanics = M
local isMage = select(2,UnitClass("player"))=="MAGE"
M.active=isMage
local plans = { arcane_mage=true, fire_mage=true, frost_mage=true }
local BLOCK, HUMAN, UNDEAD, STEAL, BLINK, INVIS, SHEEP, MIRROR, CANCEL =
    -87501,-87502,-87503,-87504,-87505,-87506,-87507,-87508,-87509
local WAIT,STOP = -761,-87510
local options = {
    {"mageSteal", "目标法术吸取", 1, "只偷取当前目标的虚空之能、法术之怒和高热。火法的焦点高热单独设置。", {"首领和通用","仅虚空之能","仅通用","禁用"}},
    {"mageWaitVoid", "偷到虚空之能再爆发", true, "加拉克苏斯起手最多等 3 秒。增益被驱散、技能不可用或进入收尾就放行。"},
    {"mageFearRace", "种族解恐惧", true, "人类生存意志或亡灵被遗忘者的意志。只在本人受到恐惧控制时使用。"},
    {"autoIceBlock", "寒冰屏障", true, "首领机制冰箱总开关。机制冰箱不提前取消。"},
    {"mageIceParty", "五人本解控冰箱", false, "把已启用的恐惧、致盲和瘫痪规则扩展到五人副本。"},
    {"mageIceStun", "昏迷时冰箱兜底", false, "仅在客户端确认本人昏迷时尝试，五人本需同时启用五人本解控冰箱。"},
    {"mageIceCrash", "冰吼 · 重型撞击", true, "读条剩余不足 3 秒时使用。"},
    {"mageIceFlesh", "大王 · 血肉成灰", true},
    {"mageIceFlame", "大王 · 军团烈焰", true, "注意避开地面残留火焰。"},
    {"mageIceCold", "小强 · 刺骨之寒", true, "同时有吸血虫群和刺骨之寒才用。"},
    {"mageIceMaiden", "圣女 · 忏悔", true},
    {"mageIceFear", "恐惧时冰箱兜底", true, "默认限团本，可扩展到五人本。优先使用种族解控。"},
    {"mageIceGas", "烂肠 · 刺鼻毒气", true, "读条剩余不足 2 秒时使用。"},
    {"mageIceWater", "水之墓穴 / 水之墓", true},
    {"mageIceShadow", "灵魂倒映 / 蜂拥之影", true},
    {"mageIceDamage", "血沸 / 星术师之怒", true},
    {"mageIceCC", "致盲 / 瘫痪", true},
    {"mageIceWhirl", "旋风斩", true, "只在奥术、火焰方案生效。"},
    {"mageIceLegacy", "压缩 / 麻痹 / 利爪之怒", true, "保留原火法冰箱规则。"},
    {"mageBlink", "击飞后闪现", false, "仅限名单内首领，离地时朝当前方向闪现。开启前请确认站位。"},
    {"mageWeb", "迈克斯纳 · 隐形术", true, "观测到第一次蛛网喷射后，下一轮提前留手，最后 2.6 秒使用隐形术。"},
    {"mageSheep", "变形被控队友", false, "仅对手动选中的、已被敌方控制的小队或团队玩家使用。"},
    {"mageOTFirst", "OT 首选", 1, "跟随战斗设置的 OT 停手开关。", {"冰箱","镜像","停手","跳过"}},
    {"mageOTSecond", "OT 备选", 2, "首选不可用时使用，两个都不可用则停手。", {"冰箱","镜像","停手","跳过"}},
    {"mageOTCancel", "OT 解除后提示取消冰箱", false, "只处理本轮 OT 触发的冰箱。存在危险机制时不取消。"},
    {"mageStop", "首领机制停手", true, "本人中曼多基尔凝视时停手。火法也会避开当前目标的魔法反射。"},
}
local function default(plan, row)
    if row[1]=="mageSteal" and plan~="frost_mage" then return 4 end
    if row[1]=="mageWeb" and plan=="frost_mage" then return false end
    return row[3]
end
local function flag(k) return L:GetSpecConfig(k) == true end
local function option(plan,row,i)
    local key=row[1]
    return {type=row[5] and "select" or "toggle", name=row[2], desc=row[4], values=row[5], order=180+i,
        get=function()
            local v=L:GetSpecConfig(key)
            if v==nil then return default(plan,row) end
            return v
        end,
        set=function(_,v)
            if row[5] then v=tonumber(v); if not row[5][v] then return end end
            L:SetSpecConfig(key,v)
        end}
end
local commands = {}
local def = {}
local function add(seat,id,name)
    local a={seat,"spell",GetSpellInfo(id) or name,GetSpellTexture(id),hint=name}
    commands[#commands+1]=a
    if seat==HUMAN or seat==UNDEAD or seat==MIRROR then def[seat]=a end
end
add(BLOCK,45438,"寒冰屏障")
add(HUMAN,59752,"生存意志")
add(UNDEAD,7744,"被遗忘者的意志")
add(STEAL,30449,"法术吸取")
add(BLINK,1953,"闪现术")
add(INVIS,66,"隐形术")
add(SHEEP,118,"变形术")
add(MIRROR,55342,"镜像")
add(CANCEL,45438,"取消寒冰屏障")
add(STOP,24314,"停止施法")
function M.IsDefense(a) return a and a[2]=="spell" and def[a[1]]==a end
function M.IsAction(id) return type(id)=="number" and id<=BLOCK and id>=STOP end

local function attach(plan,r)
    local defaults,opts=r.GetDefaultConfig,r.GetOptions
    local rows={}
    for i,row in ipairs(options) do
        if row[1]~="mageIceWhirl" or plan~="frost_mage" then rows[#rows+1]=row end
    end
    r.mageSettings=rows
    for _,a in ipairs(commands) do r.ActionEntries[#r.ActionEntries+1]=a end
    r.GetDefaultConfig=function()
        local cfg=defaults and defaults() or {}
        for _,row in ipairs(rows) do cfg[row[1]]=default(plan,row) end
        return cfg
    end
    r.GetOptions=function()
        local o=opts and opts() or {}
        o.mageEncounter={type="header",name="首领机制与保命",order=180}
        for i,row in ipairs(rows) do o[row[1]]=option(plan,row,i) end
        return o
    end
end
for plan in pairs(plans) do attach(plan,L.Rotations[plan]) end

local function npc(unit)
    local guid=UnitGUID(unit)
    return guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-") or "")
end
local function enabled(enc,name)
    if L:GetConfig("bossStratsEnabled")==false then return false end
    local off=L:GetConfig("disabledBosses")
    if not off or not next(off) then return true end
    local bs=L.BossStrats
    local key=bs and bs.EncounterKey and bs:EncounterKey(enc,name) or enc
    local alias=bs and bs.AliasIndex and bs.AliasIndex[name]
    local strat=bs and bs.Strategies and bs.Strategies[key or alias]
    return not (off[name] or off[key] or off[alias] or (strat and (off[strat.name]
        or (strat.p7ID and off[100000+strat.p7ID]))))
end
local function hostile(u)
    return UnitExists(u) and not UnitIsDeadOrGhost(u) and UnitCanAttack("player",u)
end
local failedUntil={}
local function ready(id,unit)
    if (failedUntil[id] or 0)>GetTime() then return false end
    local name=GetSpellInfo(id)
    local known=name and L.RotationSkills.Learned(name,id)
    if not known or Util.CD(known,CS:GetSpellCD(61304))>0.05 then return false end
    if IsUsableSpell and not IsUsableSpell(known) then return false end
    if not unit then return true end
    local r=IsSpellInRange(name,unit)
    return r==1 or r==true
end
local function buff(u,id) return (CS:GetBuff(u,id,"HELPFUL") or 0)~=0 end
local flags={
    [24314]="gaze",["威慑凝视"]="gaze",["威吓凝视"]="gaze",
    [66237]="mageIceFlesh",["血肉成灰"]="mageIceFlesh",
    [66197]="mageIceFlame",[66199]="mageIceFlame",["军团烈焰"]="mageIceFlame",
    [29511]="mageIceMaiden",["忏悔"]="mageIceMaiden",
    ["水之墓穴"]="mageIceWater",["水之墓"]="mageIceWater",
    ["灵魂倒映"]="mageIceShadow",["蜂拥之影"]="mageIceShadow",
    ["血沸"]="mageIceDamage",["星术师之怒"]="mageIceDamage",
    ["致盲"]="mageIceCC",["瘫痪"]="mageIceCC",["旋风斩"]="mageIceWhirl",
    [1312621]="mageIceLegacy",[43437]="mageIceLegacy",[43150]="mageIceLegacy",
    [66013]="cold",["刺骨之寒"]="cold",[66118]="swarm",["吸血虫群"]="swarm",
    [41425]="hypothermia",["低温"]="hypothermia",
}
local watch={"target","focus","boss1","boss2","boss3","boss4","boss5"}
local blinkNPC={ [15956]=true,[11502]=true,[32857]=true,[12056]=true,[15114]=true }
local state,scanAt={},-1
local function scan(now)
    if now-scanAt<0.08 then return state end
    scanAt=now
    wipe(state)
    for i=1,40 do
        local name,_,_,_,_,e6,e7,e8,_,id,alt=UnitDebuff("player",i)
        if not name then break end
        local expires=type(e7)=="number" and e7 or type(e8)=="number" and e8 or e6
        if type(expires)~="number" or expires==0 or expires>now then
            local key=flags[id] or flags[alt] or flags[name]
            if key then state[key]=true end
            if Util.FearAura and Util.FearAura(name,id,alt) and
                (type(expires)~="number" or expires==0 or expires-now>0.25) then state.fear=true end
        end
    end
    local loc=Util.ControlKind and Util.ControlKind()
    if loc=="fear" or (not Util.ControlKind and Util.HasFear and Util.HasFear()) then state.fear=true end
    if loc=="stun" and not state.mageIceMaiden then state.mageIceStun=true end
    for _,u in ipairs(watch) do
        if hostile(u) then
            local name,_,_,_,finish,_,_,_,id=UnitCastingInfo(u)
            if name and type(finish)=="number" and finish>now*1000 then
                local left=finish/1000-now
                if (id==66683 or name=="重型撞击") and left<3 and enabled(649,"诺森德猛兽")
                    and Util.WithinYards(u,45) then state.mageIceCrash=true end
                if (id==69195 or name=="刺鼻毒气") and left<2 and enabled(nil,"烂肠")
                    and Util.WithinYards(u,45) then state.mageIceGas=true end
            end
        end
    end
    if state.cold and state.swarm then state.mageIceCold=true end
    return state
end

local webDue,webBoss,otOffered,otConfirmed,otClear
local threatAt,threat=-1,false
local pull,voidSeen,voidReleased,voidGained
local lastOffer,offerAt,lastFear
local function reset()
    webDue,webBoss,otOffered,otConfirmed,otClear=nil,nil,nil,nil,nil
    pull,voidSeen,voidReleased,voidGained=nil,nil,nil,nil
    threatAt,threat=-1,false
    lastOffer,offerAt,lastFear,scanAt=nil,nil,nil,-1
    M.hold=false
end
-- 只有观察到迈克斯纳成功施放过喷射，才预测下一轮。
local function observe(_,event,_,src,_,_,_,_,_,_,_,id)
    if event=="SPELL_CAST_SUCCESS" and (id==29484 or id==54125)
        and src and src:match("^Creature%-%d+%-%d+%-%d+%-%d+%-15952%-") then
        webDue,webBoss=GetTime()+40,src
    end
end
if isMage then
    L:RegisterEvent("PLAYER_REGEN_DISABLED",function() pull=GetTime() end)
    L:RegisterEvent("ENCOUNTER_START",function() reset(); pull=GetTime() end)
    L:RegisterEvent("PLAYER_REGEN_ENABLED",reset)
    L:RegisterEvent("ENCOUNTER_END",reset)
    L:RegisterEvent("PLAYER_ENTERING_WORLD",reset)
    L:RegisterEvent("UNIT_SPELLCAST_FAILED",function(u,_,id)
        if u=="player" and (id==59752 or id==7744 or id==45438) then failedUntil[id]=GetTime()+1.5 end
    end)
    L:RegisterEvent("PLAYER_REGEN_ENABLED",function() wipe(failedUntil) end)
    L:RegisterEvent("UNIT_AURA",function(u) if u=="player" then scanAt=-1 end end)
    L:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED",function(u,_,id)
        if u~="player" then return end
        if id==45438 then
            local now=GetTime()
            otConfirmed=otOffered and now-otOffered<0.6 and now or nil
            otOffered=nil
        end
        if id==59752 or id==7744 then lastFear=GetTime() end
        if id==66 then webDue=nil end
    end)
    L:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED",function()
        if CombatLogGetCurrentEventInfo then observe(CombatLogGetCurrentEventInfo()) end
    end)
end

-- 短时间内反复推荐却未施放成功时，放行常规输出，避免距离、免疫或视线问题卡住循环。
local function offer(id,now)
    if id~=lastOffer or now-offerAt>=2 then lastOffer,offerAt=id,now end
    if now-offerAt<0.55 then return id end
end
local function hasVoid(unit) return buff(unit,66228) or buff(unit,67009) end
local function steal(now)
    local mode=L:GetSpecConfig("mageSteal")
    if not mode or mode==4 or not hostile("target") or not UnitAffectingCombat("target") then return end
    local jar=npc("target")==34780 or UnitName("target")=="加拉克苏斯大王"
    if jar then
        if mode==3 or not enabled(661,"加拉克苏斯大王") then return end
        local left=Util.TargetDeadTime()
        if left>0 and left<20 then voidReleased=true;return end
        local active=hasVoid("target")
        if active then voidSeen=true end
        if hasVoid("player") then voidGained=voidGained or now end
        if (voidSeen and not active) or voidGained or now-pull>=3 then voidReleased=true end
        if not ready(30449,"target") then return end
        M.hold=not voidReleased and flag("mageWaitVoid")
        if not active or (voidGained and now-voidGained<2) then return end
    elseif mode==2 or not (buff("target",46102) or buff("target",45230)
        or buff("target",62343) or buff("target",65667)) or not ready(30449,"target") then return end
    if not UnitChannelInfo("player") and Util.CastingRemain()<=Util.CastWindow()
        and CS:GetSpellCD(61304)<=Util.CastWindow() then return offer(STEAL,now) end
end

local function threatened(u)
    if not hostile(u) or not UnitAffectingCombat(u) or UnitThreatSituation("player",u)~=3 then return false end
    -- 同时有其他队员也是最高威胁时，不按个人抢仇恨处理。
    local raid=IsInRaid()
    local count=raid and GetNumGroupMembers() or GetNumSubgroupMembers()
    for i=1,count do
        local token=(raid and "raid" or "party")..i
        if UnitExists(token) and not UnitIsUnit(token,"player") and UnitThreatSituation(token,u)==3 then return false end
    end
    return true
end
local function isOT(now)
    local sv=L.V2 and L.V2:Config().survive
    if not sv or sv.enable==false or not UnitThreatSituation then return false end
    if sv.otMode~="target" and sv.otMode~="any" then return false end
    M.handlesOT=true
    if sv.otMode=="target" then return threatened("target") end
    if now-threatAt<0.15 then return threat end
    threatAt,threat=now,false
    for _,u in ipairs(watch) do if threatened(u) then threat=true;return true end end
    for i=1,40 do if threatened("nameplate"..i) then threat=true;return true end end
    return false
end
local function otAction(now,canBlock)
    for i=1,2 do
        local choice=L:GetSpecConfig(i==1 and "mageOTFirst" or "mageOTSecond")
        if choice==1 and canBlock then otOffered=now;return BLOCK end
        if choice==2 and ready(55342) and L:GetSpecConfigRaw("autoMirror")~=false
            and L:GetSpecConfigRaw("skillEnabled:镜像")~=false then return MIRROR end
        if choice==3 then break end
    end
    return WAIT
end
local function webWindow(now,plan)
    if not webDue or not flag("mageWeb") or not enabled(nil,"迈克斯纳") then return end
    local left=webDue-now
    if left<=0 then webDue=nil;return end
    if left>6 or not ready(66) then return end
    local present=false
    for _,u in ipairs(watch) do if UnitGUID(u)==webBoss and hostile(u) then present=true;break end end
    if not present then return end
    if left<2.6 then return INVIS end
    local filler=plan=="arcane_mage" and 42897 or plan=="fire_mage" and 42833 or 42842
    if left<2.7+math.max(1,Util.CastTime(filler)) then return WAIT end
end
local function fearRacial()
    local _,race=UnitRace("player")
    if race=="Human" and ready(59752) then
        local name=GetSpellInfo(59752)
        if name=="生存意志" or name=="自利" or name=="Every Man for Himself" or name=="Will to Survive" then return HUMAN end
    elseif race=="Scourge" and ready(7744) then
        local name=GetSpellInfo(7744)
        if name=="被遗忘者的意志" or name=="亡灵意志" or name=="Will of the Forsaken" then return UNDEAD end
    end
end
local function sheep(now)
    if not flag("mageSheep") or not hostile("target") or not UnitIsPlayer("target")
        or not UnitIsCharmed or not UnitIsCharmed("target") or UnitIsUnit("target","player")
        or not ((UnitInParty and UnitInParty("target")) or (UnitInRaid and UnitInRaid("target"))) then return end
    if (CS:GetDebuff("target",118,"HARMFUL") or 0)~=0 or not ready(118,"target")
        or GetUnitSpeed("player")>0 or UnitCastingInfo("player") or UnitChannelInfo("player") then return WAIT end
    return offer(SHEEP,now) or WAIT
end
function M.Evaluate()
    M.hold,M.handlesOT=false,false
    if not isMage or not UnitAffectingCombat("player") or UnitIsDeadOrGhost("player")
        or (L.WAHost and L.WAHost:IsWA()) then return end
    local plan=L.Registry.ResolveActivePlan()
    if not plans[plan] then return end
    local now=GetTime()
    pull=pull or now
    local s=scan(now)
    local enc=L.currentEncounterID
    local rules=enabled(enc,UnitName("boss1") or UnitName("target"))
    local raid=rules and (enc and enc>0 or (IsInInstance and select(2,IsInInstance())=="raid") or L.APL:IsBossFight())
    local party=rules and flag("mageIceParty") and IsInInstance and select(2,IsInInstance())=="party"
    local stop=rules and (s.gaze or (plan=="fire_mage" and hostile("target") and buff("target",20619)))
        and flag("mageStop")
    local danger=false
    for key in pairs(s) do
        if rules and key:match("^mageIce") and (key~="mageIceWhirl" or plan~="frost_mage")
            and (raid or (party and (key=="mageIceCC" or key=="mageIceStun")) or key=="mageIceLegacy" or key=="mageIceCrash" or key=="mageIceGas")
            and flag(key) then danger=true;break end
    end
    local ot=isOT(now)
    if buff("player",45438) then
        if danger or stop or s.fear or s.cold or s.swarm then otConfirmed=nil end
        if otConfirmed and now-otConfirmed<10 and flag("mageOTCancel") and not ot then
            otClear=otClear or now
            if now-otClear>0.5 then return CANCEL end
        else otClear=nil end
        return WAIT
    end
    if otConfirmed and now-otConfirmed>0.6 then otConfirmed=nil end
    otClear=nil
    if buff("player",66) or buff("player",32612) then return WAIT end
    if stop then otOffered=nil;return STOP end
    if s.fear or ((raid or party) and s.mageIceStun and flag("mageIceStun")) then
        if lastFear and now-lastFear<0.9 then return WAIT end
        local race=flag("mageFearRace") and (s.fear or select(2,UnitRace("player"))=="Human") and fearRacial()
        if race then return offer(race,now) or WAIT end
        if (raid or party) and flag("mageIceFear") then danger=true end
    end
    local canBlock=(danger or ot) and not s.hypothermia and flag("autoIceBlock") and ready(45438)
    if danger and canBlock then otOffered=nil;return offer(BLOCK,now) end
    if ot then return otAction(now,canBlock) end
    otOffered=nil
    if rules then
        if L:GetSpecConfig("mageBlink") and blinkNPC[npc("target")] and hostile("target")
            and IsFalling() and not IsFlying() and ready(1953) then return offer(BLINK,now) end
        local web=webWindow(now,plan)
        if web then return web end
        local cc=sheep(now)
        if cc then return cc end
        return steal(now)
    end
end
