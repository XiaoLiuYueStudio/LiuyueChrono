-- 团本机制。只延后进攻冷却，普通循环、治疗、打断、保命、转阶段续目标各自照常工作。
local _,L=...
local U,CS=L.Util,L.CombatState
local R={plans={},defense={}}
L.RaidMechanics=R
local _,class=UnitClass("player")
local hunter={beast_mastery=true,marksmanship=true,survival=true}
local pair={arms_warrior=true,fury_warrior=true,frost_mage=true,enhancement=true,elemental=true}
local rogue={combat=true,assassination=true,subtlety=true}
local tanks={blood_dk=true,protection=true,protection_warrior=true,feral_bear=true,protection_warrior_revenge=true}
local STOP,HUMAN,UNDEAD,RAGE,SHIELD=-87601,-87602,-87603,-87604,-87605
local safe={}
local function action(id,spell,label)
    local a={id,"spell",GetSpellInfo(spell) or label,GetSpellTexture(spell),displayLabel=label,hint=label}
    safe[id]=a
    return a
end
local stop=action(STOP,24314,"停止施法")
local human=action(HUMAN,59752,"生存意志")
local undead=action(UNDEAD,7744,"被遗忘者的意志")
local rage=action(RAGE,18499,"狂暴之怒")
local shield=action(SHIELD,642,"圣盾术")
R.Stop=STOP
function R.Urgent(id)
    return safe[id]~=nil or (class=="HUNTER" and L.Hunter and L.Hunter.Urgent and L.Hunter.Urgent(id))
end
function R.IsDefense(a) return a and safe[a[1]]==a and a[2]=="spell" end
function R.Protected(id)
    return safe[id]~=nil or (class=="HUNTER" and L.Hunter and L.Hunter.Protected and L.Hunter.Protected(id))
end
local function enabled(key) return L:GetSpecConfig(key)~=false end
function R.Enabled(id,name)
    if L:GetConfig("bossStratsEnabled")==false then return false end
    local off=L:GetConfig("disabledBosses")
    if not off or not next(off) then return true end
    local bs=L.BossStrats
    local key=bs and bs.EncounterKey and bs:EncounterKey(id,name) or id
    return not (off[name] or off[key] or (id and id<100000 and off[100000+id]))
end
local registered={}
local function attach(plan,r)
    local c=r.meta and r.meta.class
    if not c or r.imported then return end
    local support=r.meta.healer or tanks[plan] or r.meta.tank
    -- 治疗和坦克只处理本人解控，不接管输出、停手或仇恨。
    if support and c~="PALADIN" and c~="WARRIOR" and c~="PRIEST" and c~="DEATHKNIGHT" then return end
    if not support then R.plans[plan]=c end
    R.defense[plan]=c
    local rows={}
    local function add(key,label,default,desc,values)
        rows[#rows+1]={key,label,default,desc,values}
    end
    local a=r.ActionEntries
    if c~="MAGE" then
        if not support then add("raidGaze","曼多基尔凝视停手",true,"本人中 24314 时停手，解除后恢复。") end
        add("raidFear",(c=="WARRIOR" or plan=="retribution") and "自动解控" or "恐惧解控",true,
            "本人受到已识别的控制时解控。关闭后停用该项下的种族和职业解控，圣女忏悔由独立开关管理。")
        if c=="WARRIOR" then
            add("warriorBreak","狂暴之怒解控",true,"优先解除恐惧、闷棍和凿击，不用于普通昏迷。")
            add("warriorRaceBreak","种族解控兜底",true,"狂暴之怒不可用时，用人类或亡灵种族技能解恐惧。")
            if plan=="fury_warrior" then
                add("ragePurpose","狂暴之怒用途",1,"回怒档仅在学会强化狂暴之怒、已接敌且缺怒时生效。",{"保留解控","缺怒时回怒"})
            end
        elseif plan=="retribution" then
            add("retBreak","圣盾术解控",2,"副本内本人受到恐惧、致盲、凿击、闷棍或明确昏迷时，优先可用种族解控。智能档保留30秒内的翅膀。自律和翅膀期间均不交。圣女忏悔单独设置。",{"关闭","智能","优先解控"})
        end
        -- 敏锐/奇袭以及部分 DK 方案复用同一动作表。
        if not registered[a] then
            registered[a]=true
            if not support then a[#a+1]=stop end
            a[#a+1]=human
            a[#a+1]=undead
            if c=="WARRIOR" then a[#a+1]=rage end
        end
        if plan=="retribution" or plan=="holy_paladin" then
            add("raidRepent","圣女忏悔用圣盾术",false,"仅本人中贞节圣女忏悔且没有自律时使用。惩戒保留 30 秒内的翅膀。")
            a[#a+1]=shield
        end
    end
    if not support then add("raidFlight","夜之魇起飞前留爆发",true,"接近 75%、50%、25% 时短留进攻冷却。每条血线最多 4 秒，普通技能照常打。") end
    if pair[plan] or rogue[plan] or plan=="demonology" or plan:find("^frost_dk") then
        add("raidPair","阿图门和馆长合击",true,"开场短等人马或星界光芒。只影响相关爆发，技能已进入收尾窗口时放行。")
    end
    if hunter[plan] then L.Hunter.AttachSupport(plan,r,add) end
    local oldOpt,oldCfg=r.GetOptions,r.GetDefaultConfig
    r.raidSettings=rows
    r.GetDefaultConfig=function()
        local cfg=oldCfg and oldCfg() or {}
        for _,row in ipairs(rows) do cfg[row[1]]=row[3] end
        return cfg
    end
    r.GetOptions=function()
        local opts=oldOpt and oldOpt() or {}
        if plan=="survival" and opts.hunterAimedMode then
            local aim=opts.hunterAimedMode
            aim.name="多重与瞄准选择"
            aim.values={always="自动（站定多重、移动瞄准）",prefer="优先瞄准",
                moving="仅移动时瞄准",stationary="仅站定时瞄准",off="仅多重"}
        end
        opts.raidTools={name="团本机制与应对",type="header",order=300}
        for i,row in ipairs(rows) do
            local key,choices=row[1],row[5]
            opts[key]={type=choices and "select" or "toggle",name=row[2],desc=row[4],values=choices,order=300+i,
                get=function()
                    local value=L:GetSpecConfig(key)
                    if value==nil then return row[3] end
                    return value
                end,
                set=function(_,v)
                    if choices then v=tonumber(v);if not choices[v] then return end end
                    L:SetSpecConfig(key,v)
                end}
        end
        return opts
    end
end
for plan,r in pairs(L.Rotations) do attach(plan,r) end

local times={}
local pull,opened,nearAt,nearKey,near,scanAt,feared,gaze,repent,exhausted,lastFear,offered,offeredAt
local function reset()
    wipe(times)
    pull,opened,nearAt,nearKey,near,scanAt,lastFear,offered,offeredAt=nil,nil,nil,nil,nil,nil,nil,nil,nil
end
L:RegisterEvent("PLAYER_REGEN_DISABLED",function() if not pull then pull=GetTime() end end)
L:RegisterEvent("PLAYER_REGEN_ENABLED",function()
    if not L.currentEncounterID or L.currentEncounterID==0 then reset() end
end)
L:RegisterEvent("ENCOUNTER_START",function() reset();pull=GetTime() end)
L:RegisterEvent("ENCOUNTER_END",reset)
L:RegisterEvent("PLAYER_ENTERING_WORLD",reset)
local function hp(u)
    local max=UnitHealthMax(u) or 0
    if max>0 then return (UnitHealth(u) or 0)*100/max end
end
local function npc(u)
    local guid=UnitGUID(u)
    return guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-") or "")
end
local function alive(u)
    return u and UnitExists(u) and UnitCanAttack("player",u) and not UnitIsDeadOrGhost(u) and UnitAffectingCombat(u)
end
local function recognized(id,name)
    local enc=tonumber(L.currentEncounterID) or 0
    if enc>=100000 then enc=enc-100000 end
    local map=GetInstanceInfo and select(8,GetInstanceInfo())
    if map and map~=0 and map~=532 then return false end
    if enc~=id and not (id==652 and enc==2444) and map~=532 then return false end
    return R.Enabled(id,name)
end
local function pairNear(add,range,now)
    if nearKey==add and nearAt and now-nearAt<0.12 then return near end
    nearAt,nearKey,near=now,add,false
    local u=U.FindUnitByName(add)
    if alive(u) and (U.WithinYardsStrict or U.WithinYards)(u,range) then near=true end
    if not near and range<=10 and L.APL.GetEnemyCountWide then
        local _,names=L.APL:GetEnemyCountWide(range)
        for _,n in ipairs(names or {}) do if n==add then near=true;break end end
    end
    return near
end
local function shortFight()
    local t=U.TargetDeadTime()
    return t and t>0 and t<=12
end
-- 首轮信号一旦满足便放行，不会因为转火、光芒死亡或人马合体反复扣技能。
function R.PairHold(limitHorse,limitFlare,range)
    local name=UnitName("target")
    local horse=name=="午夜" or name=="猎手阿图门"
    if not horse and name~="馆长" then return false end
    local now=GetTime()
    if not pull or opened==(horse and 652 or 656) or not UnitAffectingCombat("player") or not alive("target")
        or not enabled("raidPair") or (L.IsForceSingle and L:IsForceSingle())
        or (L.IsManualAOE and L:IsManualAOE()) then return false end
    local elapsed=now-pull
    local id=horse and 652 or 656
    if not recognized(id,horse and "猎手阿图门" or "馆长") then return false end
    local add=horse and (name=="午夜" and "猎手阿图门" or "午夜") or "星界光芒"
    if elapsed>=(horse and limitHorse or limitFlare) or (hp("target") or 100)<=(horse and 25 or 15)
        or (horse and npc("target")==16152)
        or (not horse and (UnitChannelInfo("target")=="唤醒" or UnitCastingInfo("target")=="唤醒"
            or CS:GetBuff("target",30254,"HELPFUL")~=0))
        or pairNear(add,range or 10,now) or shortFight() then
        opened=id
        return false
    end
    return true
end
local carried={frost_dk=51271,frost_dk_blood=51271,frost_dk_unholy=51271,retribution=31884,
    demonology=47241,frost_mage=12472,fire_mage=11129,arcane_mage=12042,beast_mastery=19574,
    fury_warrior=12292,combat=13750,subtlety=51713}
function R.Hold(plan,name)
    if not R.plans[plan] or not UnitAffectingCombat("player") or (L.WAHost and L.WAHost:IsWA()) then return false end
    if hunter[plan] and L.Hunter.ControlWindow(L.Hunter.Scene()) then return true end
    if name=="夜之魇" or name=="Nightbane" then
        if not recognized(662,"夜之魇") or not enabled("raidFlight") then return false end
        local pct=hp("target")
        if not pct then return false end
        local mark=math.floor(pct/25)*25
        if mark<25 or mark>75 or pct-mark>2.5 then return false end
        local now=GetTime()
        times[mark]=times[mark] or now
        if now-times[mark]>=4 or shortFight() then return false end
        if carried[plan] and CS:GetBuff("player",carried[plan],"HELPFUL")~=0 then return false end
        return true
    end
    if not pair[plan] or (name~="午夜" and name~="猎手阿图门" and name~="馆长") then return false end
    if plan=="frost_mage" and L.FrostResolveVariant and L.FrostResolveVariant()=="ranged" then return false end
    if carried[plan] and CS:GetBuff("player",carried[plan],"HELPFUL")~=0 then return false end
    if plan=="elemental" then return R.PairHold(4,3,35) end
    return R.PairHold(7,8,10)
end

local control,failedUntil=nil,{}
local function failed(u,_,id)
    if u=="player" and (id==18499 or id==59752 or id==7744 or id==642) then failedUntil[id]=GetTime()+1.5 end
end
local function scanControl(now)
    control=U.ControlKind and U.ControlKind() or (U.HasFear and U.HasFear() and "fear")
    return control=="fear"
end
local function scan(now)
    if scanAt and now-scanAt<0.3 then return end
    scanAt,feared,gaze,repent,exhausted=now,false,false,false,false
    feared=scanControl(now)
    for i=1,40 do
        local name,_,_,_,_,e6,e7,_,_,a,b=UnitDebuff("player",i)
        if not name then break end
        local expiry=type(e7)=="number" and e7 or e6
        if type(expiry)~="number" or expiry==0 or expiry>now then
            if type(expiry)~="number" or expiry==0 or expiry-now>0.25 then
                if U.FearAura and U.FearAura(name,a,b) then feared=true end
                if name=="闷棍" or name=="凿击" or a==1776 or a==51724 or b==1776 or b==51724 then control="sap"
                elseif name=="致盲" or a==2094 or b==2094 then control="blind" end
            end
            if a==24314 or b==24314 or name=="威慑凝视" or name=="威吓凝视" then gaze=true end
            if a==29511 or b==29511 or name=="忏悔" then repent=true end
            if a==25771 or b==25771 or name=="自律" then exhausted=true end
        end
    end
end
local _,race=UnitRace("player")
local function ready(id)
    if (failedUntil[id] or 0)>GetTime() then return false end
    if not GetSpellInfo(id) or not (IsSpellKnown(id) or (IsPlayerSpell and IsPlayerSpell(id))) then return false end
    local usable=not IsUsableSpell or IsUsableSpell(id)
    return usable and usable~=0 and U.CD(id,CS:GetSpellCD(61304))<=0.05
end
local function offer(id,now)
    if not offeredAt or offered~=id or now-offeredAt>2 then offered,offeredAt=id,now end
    if now-offeredAt<0.6 then return id end
end
if class~="MAGE" then
    L:RegisterEvent("UNIT_SPELLCAST_FAILED",failed)
    L:RegisterEvent("PLAYER_REGEN_ENABLED",function() wipe(failedUntil) end)
    L:RegisterEvent("UNIT_AURA",function(u) if u=="player" then scanAt=nil end end)
    L:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED",function(u,_,id)
        if u=="player" and (id==59752 or id==7744 or id==18499 or id==642) then lastFear=GetTime() end
    end)
end
function R.Evaluate()
    if class=="MAGE" or not UnitAffectingCombat("player") or UnitIsDeadOrGhost("player")
        or (L.WAHost and L.WAHost:IsWA()) then return end
    local plan=L.Registry.ResolveActivePlan()
    if R.defense[plan]~=class then return end
    local now=GetTime()
    scan(now)
    if gaze and R.plans[plan] and enabled("raidGaze") and R.Enabled(787,"血领主曼多基尔") then return STOP end
    local ret=plan=="retribution"
    local shieldMode=ret and (L:GetSpecConfig("retBreak") or 2)
    local canShield=(repent or (ret and (feared or control))) and (ret or plan=="holy_paladin") and not exhausted and (CS:GetBuff("player",31884,"HELPFUL") or 0)==0
    local wingsSafe=canShield and (not ret or not IsSpellKnown(31884) or (CS:GetSpellCD(31884) or 0)>30)
    if (not repent or not ret) and (feared or (class=="WARRIOR" and control=="sap") or (ret and control))
        and enabled("raidFear") then
        if lastFear and now-lastFear<0.8 then return -761 end
        if class=="WARRIOR" and (feared or control=="sap") and enabled("warriorBreak") and ready(18499) then return offer(RAGE,now) or -761 end
        local raceOK=class~="WARRIOR" or enabled("warriorRaceBreak")
        if raceOK and race=="Human" and ready(59752) then
            local n=GetSpellInfo(59752)
            if n=="生存意志" or n=="自利" or n=="Every Man for Himself" or n=="Will to Survive" then return offer(HUMAN,now) or -761 end
        elseif raceOK and feared and race=="Scourge" and ready(7744) then
            local n=GetSpellInfo(7744)
            if n=="被遗忘者的意志" or n=="亡灵意志" or n=="Will of the Forsaken" then return offer(UNDEAD,now) or -761 end
        end
        if ret and shieldMode~=1 and canShield and (shieldMode==3 or wingsSafe) and ready(642) then
            local kind=IsInInstance and select(2,IsInInstance())
            if kind=="raid" or kind=="party" then return offer(SHIELD,now) or -761 end
        end
    end
    if repent and canShield and (plan=="retribution" or plan=="holy_paladin")
        and L:GetSpecConfig("raidRepent")==true
        and (not ret or wingsSafe)
        and (L.currentEncounterID==654 or L.currentEncounterID==100654 or UnitName("target")=="贞节圣女"
            or UnitName("boss1")=="贞节圣女") and recognized(654,"贞节圣女") and ready(642) then return offer(SHIELD,now) end
end
