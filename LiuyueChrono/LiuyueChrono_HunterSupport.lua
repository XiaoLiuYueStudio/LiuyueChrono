-- 射击、生存、兽王的保命与装备判断。所有动作战前登记，战斗中只选择已有动作。
local _,L=...
local H,CS,U=L.Hunter,L.CombatState,L.Util
local SET,RISE,DANCE,FOOD,TRAP,INTERRUPT=-87701,-87702,-87703,-87704,-87705,-87706
local hunter=select(2,UnitClass("player"))=="HUNTER"
local plans={beast_mastery=true,marksmanship=true,survival=true}
local function cfg(k) return L:GetSpecConfig(k) end
local function addAction(r,id,spell,label)
    local a={id,"spell",GetSpellInfo(spell) or label,GetSpellTexture(spell),displayLabel=label,hint=label}
    r.ActionEntries[#r.ActionEntries+1]=a
end
function H.Urgent(id)
    return id==5384 or id==19263 or id==RISE or id==INTERRUPT
end
function H.Protected(id)
    return id==5384 or id==19263 or (type(id)=="number" and id<=SET and id>=INTERRUPT)
end
function H.AttachSupport(plan,r,add)
    local bm=plan=="beast_mastery"
    local ot={"假死","威慑","停手","跳过"}
    add("hunterOTFirst","OT 首选",1,"跟随公共 OT 停手开关。假死和威慑只在已学、可用时尝试。",ot)
    add("hunterOTSecond","OT 备选",2,"首选不可用时回退，两项都不可用则停手。",ot)
    add("hunterSetFeign","恶魔追猎者两件套假死",false,"仅团本首领本体，留给下一发射击。OT 时优先保命，不主动取消手动假死。")
    add("hunterMDTiming","战斗中误导",bm and 2 or 1,"倒数误导单独设置。空闲时仅替换普通填充。",{"空闲","卡冷却","不使用"})
    addAction(r,5384,5384,"假死")
    addAction(r,19263,19263,"威慑")
    addAction(r,SET,5384,"套装假死")
    addAction(r,RISE,1290165,"结束套装假死")
    if bm then return end
    r.GroupActions=L.Rotations.beast_mastery.GroupActions
    add("hunterDance","多重蝰蛇舞",true,"保留本次多重，在缺蓝时短切蝰蛇。低蓝继续回蓝，充足时切回龙鹰。")
    add("hunterPetCare","战斗中宠物维护",true,"目标还会存活足够久才提示召唤或复活。宠物手动模式不接管。")
    add("hunterPetHealth","治疗宠物血线",2,"宠物已有治疗效果时不重复施放。",{"禁用","35%","50%","65%"})
    add("hunterPetFood","团本宠物小吃",false,"仅团本内脱战、无倒数、宠物在身边且没有食物效果时提示。")
    add("hunterGround","爆炸陷阱落点",1,"遵守自动爆炸陷阱开关。手动选落点需要再次点击。",{"鼠标位置","手动选落点","指向交战敌人"})
    add("hunterMarkMode","猎人印记",1,"倒数印记仍遵守设置的秒数。交给其他猎人时选择手动。",{"自动","仅倒数","手动"})
    add("hunterReviveMode","复活宠物时机",1,"战斗中仍需开启宠物维护。智能模式先打可以立即命中的杀戮射击，避开急速射击和危险读条。",{"智能","仅脱战"})
    add("hunterStingLife","主目标钉刺存活",1,"自动保留原专精判定。射击已学奇美拉时，允许给存活至少 5 秒的目标挂钉刺。",{"自动","8 秒","12 秒","15 秒","21 秒"})
    addAction(r,DANCE,49048,"多重射击 · 蝰蛇舞")
    addAction(r,FOOD,48990,"宠物小吃")
    addAction(r,TRAP,425777,"选择爆炸陷阱落点")
    addAction(r,48990,48990,"治疗宠物")
    addAction(r,982,982,"复活宠物")
    if plan=="marksmanship" then
        add("hunterSilence","沉默射击用途",1,"仅打断时处理当前目标可打断读条，首领战遵守关键技能和轮次分工。手动模式不推荐。",{"输出","仅打断","手动"})
        addAction(r,INTERRUPT,34490,"沉默射击 · 打断")
    end
end
local retry={}
local function offer(id,delay)
    local now=GetTime()
    local first=retry[id]
    if not first or now-first>=delay then first=now;retry[id]=now end
    if now-first<0.55 then return id end
end
local function ready(id,name,unit)
    return H.Ready(id,CS:GetSpellCD(61304),U.CastWindow(),unit,name)
end
local function firstThreat(u)
    if not H.Hostile(u) or not UnitAffectingCombat(u) then return false end
    local threat=UnitThreatSituation("player",u)
    if threat~=3 and threat~=2 then return false end
    local raid=IsInRaid()
    for i=1,(raid and GetNumGroupMembers() or GetNumSubgroupMembers()) do
        local t=(raid and "raid" or "party")..i
        if UnitExists(t) and not UnitIsUnit("player",t) and not UnitIsDeadOrGhost(t) then
            local other=UnitThreatSituation(t,u)
            if other==3 or other==2 then return false end
        end
    end
    return true
end
local otherThreat,checkAt=false,-1
function H.Threat(mode)
    if not UnitThreatSituation or mode=="none" then return false end
    if firstThreat("target") then return true end
    if mode~="any" then return false end
    local now=GetTime()
    if now-checkAt<0.15 then return otherThreat end
    checkAt,otherThreat=now,false
    if firstThreat("focus") then otherThreat=true end
    for i=1,5 do if firstThreat("boss"..i) then otherThreat=true;break end end
    if not otherThreat then
        for i=1,40 do if firstThreat("nameplate"..i) then otherThreat=true;break end end
    end
    return otherThreat
end
function H.Feigning()
    return (UnitIsFeignDeath and UnitIsFeignDeath("player")) or CS:GetBuff("player",5384,"HELPFUL")~=0
end
function H.OTAction()
    if H.Feigning() or CS:GetBuff("player",19263,"HELPFUL")~=0 then return H.Wait end
    for i=1,2 do
        local choice=cfg(i==1 and "hunterOTFirst" or "hunterOTSecond") or i
        if choice==3 then break end
        local id=choice==1 and 5384 or choice==2 and 19263
        if id and CS:GetBuff("player",id,"HELPFUL")==0 and ready(id) then
            local a=offer(id,2)
            if a then return a end
        end
    end
    return L.RaidMechanics.Stop
end
function H.Interrupt()
    if cfg("hunterSilence")~=2 or not H.Hostile("target") or not UnitAffectingCombat("target") then return end
    local name,_,_,_,finish,_,_,locked,spell=UnitCastingInfo("target")
    if not name then name,_,_,_,finish,_,locked,spell=UnitChannelInfo("target") end
    if not name or (locked~=false and locked~=0) or type(finish)~="number" or finish<=GetTime()*1000 then return end
    local policy=L.TargetPolicy
    local heal=policy and policy.IsP7Heal and policy:IsP7Heal("target",spell)
    if (heal or L.APL:ShouldKick(name,L.APL:IsBossFight(),spell))
        and L.RotationSkills.Allowed("marksmanship",34490) and ready(34490,"沉默射击","target")
        and H.InRange("沉默射击","target")==true then return offer(INTERRUPT,1.5) end
end

-- 假死必须由套装动作的真实按键发起。提示过、手动施法或 OT 假死都不算。
local slots={1,3,5,7,10}
local count,pressed,confirmed,guid,planAtPress,lastDance
local function setPieces()
    if count==nil then
        count=0
        for _,slot in ipairs(slots) do
            local id=GetInventoryItemID("player",slot)
            if id and id>=29081 and id<=29085 then count=count+1 end
        end
    end
    return count
end
local function clear()
    pressed,confirmed,guid,planAtPress=nil,nil,nil,nil
end
function H.NotePress(a)
    if not hunter or not a or (L.WAHost and L.WAHost:IsWA()) then return end
    if a[1]==SET then
        if not confirmed and cfg("hunterSetFeign")==true and setPieces()>=2 then pressed,guid,planAtPress=GetTime(),UnitGUID("target"),L.Registry.ResolveActivePlan() end
    elseif a[1]==5384 or a[1]==19263 then clear() end
end
if hunter then
    L:RegisterEvent("PLAYER_EQUIPMENT_CHANGED",function() count=nil;clear() end)
    L:RegisterEvent("PLAYER_ENTERING_WORLD",function() count=nil;clear();wipe(retry);checkAt=-1 end)
    L:RegisterEvent("ENCOUNTER_END",function() clear();wipe(retry);checkAt=-1 end)
    L:RegisterEvent("PLAYER_REGEN_DISABLED",function() checkAt=-1 end)
    L:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED",function(u,_,id)
        if u~="player" then return end
        if id==5384 then
            if pressed and GetTime()-pressed<=0.85 then confirmed=GetTime();pressed=nil else clear() end
        elseif id==34074 and retry[DANCE] and GetTime()-retry[DANCE]<1.5 then lastDance=GetTime()
        elseif id==61847 then lastDance=nil end
    end)
end
function H.Resume()
    if not confirmed then return end
    if GetTime()-confirmed>1.6 or not guid or UnitGUID("target")~=guid or not H.Hostile("target")
        or not UnitAffectingCombat("target") or planAtPress~=L.Registry.ResolveActivePlan()
        or cfg("hunterSetFeign")~=true or H.Threat("any") or UnitIsDead("player") or setPieces()<2 then clear();return end
    if CS:GetBuff("player",5384,"HELPFUL")~=0 and CS:GetBuff("player",1290165,"HELPFUL")~=0 then
        return RISE
    end
end
function H.HawkDue(mana,combat)
    if not combat and L.Prepull and L.Prepull:Active() then
        local seconds=H.PullAspectTime()
        return seconds>0 and L.Prepull:Within(seconds)
    end
    local low,high=H.ManaLimits()
    return mana>=high or (mana>low+4 and lastDance and GetTime()-lastDance>=1 and GetTime()-lastDance<=5)
end
local petHP={0,35,50,65}
function H.PetCare(inCombat,moving,plan)
    if cfg("petStance")=="manual" or UnitChannelInfo("player") or UnitCastingInfo("player")
        or (inCombat and (not cfg("hunterPetCare") or not H.Hostile("target"))) then return end
    local pet=UnitExists("pet")
    local dead=pet and (UnitIsDeadOrGhost("pet") or UnitIsDead("pet"))
    local ttd=inCombat and H.TargetLifetime() or nil
    if inCombat and (not H.Worth(ttd,5) or U.HPPercent("target")<=5) then return end
    if not pet and HasPetUI then
        local ui,owned=HasPetUI()
        dead=ui and owned
    end
    if not pet and not dead then
        if ready(883,"召唤宠物") then return offer(883,5) end
    elseif dead then
        if inCombat and (cfg("hunterReviveMode")==2 or CS:GetBuff("player",3045,"HELPFUL")~=0
            or H.ControlWindow(H.Scene()) or H.Danger(GetTime())<=U.CastTime(982)+0.4
            or (plan and U.HPPercent("target")<=20 and L.RotationSkills.Allowed(plan,61006)
                and ready(61006,"杀戮射击","target"))) then return end
        if not moving and H.Worth(ttd,math.max(10,U.CastTime(982)+5)) and ready(982,"复活宠物") then return offer(982,8) end
    elseif not UnitIsDead("pet") then
        local threshold=petHP[cfg("hunterPetHealth") or 2] or 0
        if threshold>0 and U.HPPercent("pet")<=threshold and CS:GetBuff("pet",48990,"HELPFUL")==0
            and ready(48990,"治疗宠物","pet") then return offer(48990,4) end
        if not inCombat and cfg("hunterPetFood") and IsInRaid() and select(2,IsInInstance())=="raid"
            and not (L.Prepull and L.Prepull:Active()) and GetItemCount(43005)>0 and IsItemInRange
            and IsItemInRange(43005,"pet")==1 and CS:GetBuff("pet",43771,"HELPFUL")==0 then
            local start,duration,ok=GetItemCooldown(43005)
            if ok==1 and start and duration and start+duration<=GetTime() then return offer(FOOD,6) end
        end
    end
end
local life={0,8,12,15,21}
function H.StingTime(fallback)
    local value=life[tonumber(cfg("hunterStingLife")) or 1]
    return value and value>0 and value or fallback
end
function H.TrapAction()
    if cfg("hunterGround")==2 then return TRAP end
    return 425777
end
function H.MisdirectNow(gcd,win,early)
    local mode=cfg("hunterMDTiming") or 1
    if mode==3 or (mode==2)~=early then return end
    local md=H.MisdirectionAction(gcd,win)
    if md then return offer(md,3) end
end
local shot={[49052]=true,[49045]=true,[49048]=true,[49050]=true}
function H.Finish(plan,id)
    if not plans[plan] or not UnitAffectingCombat("player") or not H.Hostile("target")
        or UnitChannelInfo("player") or UnitCastingInfo("player") then return id end
    if plan~="beast_mastery" and id==49048 and cfg("hunterDance") and cfg("enableAutoViper")
        and CS:GetBuff("player",61847,"HELPFUL")~=0 and CS:GetBuff("player",34074,"HELPFUL")==0 then
        local overrides=cfg("skillMacroOverrides")
        if overrides and overrides[49048] then return id end
        local mana=U.ManaPercent()
        if mana>H.ManaLimits() and mana<=40 and ready(34074,"蝰蛇守护") and H.Learned(61847,"龙鹰守护")
            and H.Worth(H.TargetLifetime(),10) and offer(DANCE,5) then return DANCE end
    end
    if (id==49052 or id==75) and cfg("hunterMDTiming")==1 and cfg(plan=="beast_mastery" and "autoMisdirection" or "enableMisdirection")~=false then
        local md=H.MisdirectNow(CS:GetSpellCD(61304),U.CastWindow(),false)
        if md then return md end
    end
    if not shot[id] or not cfg("hunterSetFeign") or H.ControlWindow(H.Scene()) or setPieces()<2 or cfg("autoBurst")==false
        or cfg("enableAutoBurst")==false then return id end
    if plan=="beast_mastery" and (cfg("autoBossBurst")==false or (id~=49052 and id~=49045)) then return id end
    if select(2,IsInInstance())~="raid" or not UnitAffectingCombat("target") or not L.APL:IsTargetBossUnit() or not U.SceneBurstOK()
        or not H.Worth(H.TargetLifetime(),8) or U.HPPercent("target")<=5 or H.Threat("any")
        or CS:GetBuff("player",5384,"HELPFUL")~=0 or CS:GetBuff("player",1290165,"HELPFUL")~=0
        or CS:GetSpellCD(5384)>0.05 or not ready(5384,"假死") or not ready(id,nil,"target")
        or H.InRange("稳固射击","target")~=true then return id end
    return offer(SET,5) or id
end
