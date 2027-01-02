-- SPDX-License-Identifier: GPL-3.0-only
-- 准备阶段只使用独立模板。战斗宏、用户宏和 WA 动作不参与拼接。
local _,L=...
local P={actions={},bySeat={},skip={},attempts={}}
L.Preparation=P
local _,class=UnitClass("player")
local function cfg(k,default)
    local v=L:GetSpecConfig(k)
    if v==nil then return default end
    return v
end
function P:Mode()
    local m=L:GetConfig("pullProtection")
    return (m=="timed" or m=="off") and m or "strict"
end
function P:Options(plan)
    local out={}
    local function option(k,text,default,keys,values,desc,global)
        local function get()
            if global then return P:Mode() end
            return cfg(k,default)
        end
        local function set(v)
            if global then L:SetConfig(k,v) else L:SetSpecConfig(k,v) end
            P:Reset()
        end
        out[#out+1]={key=k,text=text,get=get,set=set,order=keys,values=values,desc=desc}
    end
    option("pullProtection","首领开怪保护","strict",{"strict","timed","off"},
        {strict="进战后输出",timed="允许倒数预读",off="关闭保护"},
        "全职业共用。默认本人进战才输出。倒数预读只在有效倒数末段开放。主坦可手动开怪。",true)
    if class~="WARRIOR" and plan~="holy_paladin" then
        option("prepCheck","脱战准备巡检",true,nil,nil,"按方案保存。无目标也检查。关闭后保留原有职业设置和首领保护。")
    end
    if class=="ROGUE" then
        for i,k in ipairs({"prepMain","prepOff"}) do
            local deadly=(plan=="assassination")==(i==1)
            option(k,(i==1 and "主手" or "副手").."毒药",deadly and "deadly" or "instant",
                {"deadly","instant","manual"},{deadly="致命",instant="速效",manual="手动"},
                "优先使用背包中已达等级的最高级药膏。保留有效附魔，潜行时不提示。")
        end
    elseif class=="MAGE" then
        option("prepInt","脱战补智慧",false,nil,nil,"识别奥术光辉、达拉然智慧和达拉然光辉。")
        option("prepGem","制造法力宝石",false,nil,nil,"脱战且宝石总可用次数少于 3 时提示。")
        if plan=="frost_mage" then
            option("prepBarrier","倒数寒冰护体",false,nil,nil,"倒数最后 10 秒内缺盾时提示。")
        end
    elseif class=="SHAMAN" and plan=="resto_shaman" then
        option("prepEarthliving","脱战大地生命武器",false,nil,nil,"无须覆盖其他有效武器附魔。优先救急。")
    end
    return out
end
local function hostile()
    return UnitExists("target") and not UnitIsDeadOrGhost("target") and UnitCanAttack("player","target")
end
function P:Boss()
    if not hostile() or (UnitIsPlayer and UnitIsPlayer("target")) then return end
    local name=UnitName("target") or ""
    local e=L.V2 and L.V2.Enemies
    if name:find("木桩",1,true) or name:find("假人",1,true) or name:find("Training Dummy",1,true)
        or (e and e.IsTrainingDummy and e.IsTrainingDummy("target",name)) then return end
    local policy=L.TargetPolicy
    if policy and policy.BossIdentity then
        local boss=policy:BossIdentity("target")
        if boss==false then return end
        if boss then return "首领身份" end
    end
    local guid=UnitGUID("target")
    if guid then
        for i=1,5 do if guid==UnitGUID("boss"..i) then return "首领框" end end
    end
    local kind=UnitClassification("target")
    if kind=="worldboss" or kind=="boss" then return "首领分类" end
    local bs=L.BossStrats
    local key=bs and bs.AliasIndex and bs.AliasIndex[name]
    local st=bs and bs.Strategies and (bs.Strategies[key] or bs.Strategies[name])
    if st and st.p7Map and GetInstanceInfo then
        local map=select(8,GetInstanceInfo())
        if map and map>0 and map~=st.p7Map then return end
    end
    if st or (policy and policy.IsBoss and policy:IsBoss(name)) then return "首领名录" end
end
local function pull()
    local timer=L.Prepull or L.HealPrepull
    return timer and timer:Remain() or 0
end
local function paused()
    if not L:GetConfig("enabled") or UnitIsDeadOrGhost("player") then return true end
    local surv=L.V2 and L.V2.Survive
    return (IsMounted and IsMounted()) or (surv and surv:ShouldIdle())
end
local function moving()
    return GetUnitSpeed and (GetUnitSpeed("player") or 0)>0
end
local function busy()
    return UnitCastingInfo("player") or UnitChannelInfo("player") or (SpellIsTargeting and SpellIsTargeting())
end
local function add(id,label,body,spell,item)
    local a={id,"macro",body,displayLabel=label,prep=true,displaySpell=spell,prepItem=item}
    P.actions[#P.actions+1]=a
    P.bySeat[id]=a
    return a
end
local names,bySpell={},{}
local function define(id,name,unit)
    names[id]=name
    local seat=-6000000-id
    local cond=unit=="enemy" and "[@target,harm,nodead]" or unit=="pet" and "[@pet,help,nodead]"
        or unit=="plain" and "" or "[@player]"
    local a=add(seat,name,"/cast "..(cond~="" and cond.." " or "")..name,id)
    a.precast=unit=="enemy"
    bySpell[id]=a
    return a
end
local function learned(id)
    return L.RotationSkills.Learned(names[id],id)
end
local function ready(id,plan)
    if (P.skip[bySpell[id][1]] or 0)>GetTime() then return end
    local rank=learned(id)
    if not rank or not L.RotationSkills.Allowed(plan,id) then return end
    if IsUsableSpell and not IsUsableSpell(rank) then return end
    local start,dur,enabled=GetSpellCooldown(rank)
    if enabled==0 or (start and dur and start>0 and start+dur-GetTime()>0.25) then return end
    if moving() and (select(4,GetSpellInfo(rank)) or 0)>0 then return end
    return bySpell[id][1]
end
-- 只扫一次自身增益。同名低等级和团体版本也算，0 时长为常驻。
local auras={}
local function scanAuras()
    for k in pairs(auras) do auras[k]=nil end
    for i=1,40 do
        local name,_,_,_,duration,expires,_,_,_,id,alt=UnitBuff("player",i)
        if not name then break end
        local left=(duration and duration>300 and expires and expires>0) and expires-GetTime() or math.huge
        auras[name]=math.max(auras[name] or 0,left)
        if type(id)=="number" then auras[id]=left end
        if type(alt)=="number" then auras[alt]=left end
    end
end
local function buff(id)
    return auras[id] or auras[names[id]]
end
local function due(id,...)
    if (buff(id) or 0)>=300 then return false end
    for i=1,select("#",...) do
        local k=select(i,...)
        if (auras[k] or 0)>=300 then return false end
    end
    return true
end
local function enchant()
    if not GetWeaponEnchantInfo then return end
    local result={GetWeaponEnchantInfo()}
    local off=type(result[4])=="number" or type(result[5])=="boolean" or result[7]~=nil or result[8]~=nil
    return result[1],result[2],result[off and 5 or 4],result[off and 6 or 5]
end
function P:Enchants() return enchant() end
function P:OtherArmor(warlock)
    local cs=L.CombatState
    if warlock then
        return cs:GetBuff("player",47889,"HELPFUL")~=0 or cs:GetBuff("player",696,"HELPFUL")~=0
    end
    return cs:GetBuff("player",43024,"HELPFUL")~=0 or cs:GetBuff("player",43008,"HELPFUL")~=0
        or cs:GetBuff("player",7301,"HELPFUL")~=0
end
local function expiring(has,ms)
    return not has or has==0 or (type(ms)=="number" and ms>0 and ms<300000)
end
local function weapon(slot)
    if not GetInventoryItemID then return false end
    local item=GetInventoryItemID("player",slot)
    if not item then return false end
    local equip=GetItemInfo and select(9,GetItemInfo(item))
    return equip=="INVTYPE_WEAPON" or equip=="INVTYPE_WEAPONMAINHAND" or equip=="INVTYPE_WEAPONOFFHAND"
        or (slot==16 and equip=="INVTYPE_2HWEAPON")
end
local function stealth()
    return class=="ROGUE" and ((IsStealthed and IsStealthed()) or auras[1784] or auras["潜行"] or auras["消失"])
end
local function petManual()
    return cfg("petStance")=="manual"
end
local function petAlive()
    return UnitExists("pet") and not UnitIsDeadOrGhost("pet")
end

-- 真实背包，不读银行。把每个等级的物品绑定到独立模板，换包无需重写战斗宏。
local poisons={deadly={},instant={}}
local poisonSeat={}
local poisonDirty=true
local function bagScan()
    if not poisonDirty then return end
    poisonDirty=false
    local container=C_Container or {}
    local slots=container.GetContainerNumSlots or GetContainerNumSlots
    local itemAt=container.GetContainerItemID or GetContainerItemID
    poisons={deadly={},instant={}}
    if not slots or not itemAt or not GetItemInfo then return end
    local seen={}
    for b=0,4 do
        for i=1,(slots(b) or 0) do
            local id=itemAt(b,i)
            if id and not seen[id] then
                seen[id]=true
                local name,_,_,lvl,min=GetItemInfo(id)
                local kind=name and ((name:match("^致命药膏") or name:match("^致命毒药")) and "deadly"
                    or (name:match("^速效药膏") or name:match("^速效毒药")) and "instant")
                if kind and min and min<=(UnitLevel("player") or 0) then
                    local rows=poisons[kind]
                    rows[#rows+1]={id=id,level=min*10000+(lvl or 0),name=name}
                end
            end
        end
    end
    for _,rows in pairs(poisons) do
        table.sort(rows,function(a,b) return a.level>b.level or (a.level==b.level and a.id>b.id) end)
    end
end
local function poisonsForButton()
    bagScan()
    for _,kind in ipairs({"instant","deadly"}) do
        for _,row in ipairs(poisons[kind]) do
            if not poisonSeat[row.id] then
                local slots={}
                poisonSeat[row.id]=slots
                for slot=16,17 do
                    local label=(slot==16 and "主手 · " or "副手 · ")..row.name
                    local a=add(-8000000-#P.actions,label,"/use item:"..row.id.."\n/use "..slot,nil,row.id)
                    a.hand=slot
                    slots[slot]=a[1]
                end
            end
        end
    end
end
local function poison(plan)
    if not GetWeaponEnchantInfo or stealth() or moving() then return end
    local main,ms,off,os=enchant()
    bagScan()
    for slot=16,17 do
        local first=slot==16
        local default=(plan=="assassination")==first and "deadly" or "instant"
        local list=poisons[cfg(first and "prepMain" or "prepOff",default)]
        if list and weapon(slot) and ((first and expiring(main,ms)) or (not first and expiring(off,os))) then
            for _,row in ipairs(list) do
                local id=row.id
                local seat=poisonSeat[id] and poisonSeat[id][slot]
                if not seat then
                    P.needBags=true
                    break
                end
                if (P.skip[seat] or 0)>GetTime() then break end
                local start,duration,enabled
                if GetItemCooldown then start,duration,enabled=GetItemCooldown(id) end
                if enabled~=0 and (not start or start+(duration or 0)<=GetTime())
                    and (not GetItemCount or GetItemCount(id)>0) then return seat end
            end
        end
    end
end
local function imbue(id,name,slot,rank)
    local a=define(id,name)
    a[3]="/cast "..name..(rank or "").."\n/use "..slot
    a.displayLabel=(slot==16 and "主手 · " or "副手 · ")..name
    a.hand=slot
end
local function addSelf(list)
    for _,v in ipairs(list) do define(v[1],v[2],v[3]) end
end
if class=="SHAMAN" then
    imbue(58790,"火舌武器",16)
    imbue(58804,"风怒武器",16)
    imbue(51994,"大地生命武器",16)
    addSelf({{57960,"水之护盾"},{49281,"闪电之盾"},{66842,"元素的召唤","plain"},{49238,"闪电箭","enemy"}})
    local mh=add(-6100001,"主手 · 火舌武器","/cast 火舌武器(等级 9)\n/use 16",58789)
    local oh=add(-6100002,"副手 · 火舌武器","/cast 火舌武器(等级 10)\n/use 17",58790)
    mh.hand,oh.hand=16,17
    define(36936,GetSpellInfo(36936) or "收回图腾","plain")
elseif class=="DRUID" then
    addSelf({{48469,"野性印记"},{24858,"枭兽形态","plain"},{48465,"星火术","enemy"}})
elseif class=="PALADIN" then
    addSelf({{25780,"正义之怒"},{348704,"腐蚀圣印"},{53736,"腐蚀圣印"},{31801,"复仇圣印"},
        {20154,"正义圣印"},{20375,"命令圣印"},{20164,"公正圣印"},{20165,"光明圣印"},{20166,"智慧圣印"}})
elseif class=="PRIEST" then
    addSelf({{48161,"真言术：韧"},{48073,"神圣之灵"},{48168,"心灵之火"},{15473,"暗影形态","plain"},
        {15286,"吸血鬼的拥抱"},{48127,"心灵震爆","enemy"}})
elseif class=="MAGE" then
    addSelf({{42995,"奥术智慧"},{43046,"熔岩护甲"},{43024,"法师护甲"},{43008,"冰甲术"},{7301,"霜甲术"},
        {43039,"寒冰护体"},{31687,"召唤水元素","plain"},{42985,"制造法力宝石","plain"},
        {42842,"寒冰箭","enemy"},{42833,"火球术","enemy"},{42891,"炎爆术","enemy"},{42897,"奥术冲击","enemy"}})
elseif class=="WARLOCK" then
    addSelf({{47893,"邪甲术"},{47889,"魔甲术"},{696,"恶魔皮肤"},{30146,"召唤恶魔卫士","plain"},
        {688,"召唤小鬼","plain"},{691,"召唤地狱猎犬","plain"},{47809,"暗影箭","enemy"},{47838,"烧尽","enemy"}})
elseif class=="HUNTER" then
    addSelf({{883,"召唤宠物","plain"},{982,"复活宠物","plain"},{34074,"蝰蛇守护"},{61847,"龙鹰守护"},
        {49052,"稳固射击","enemy"},{53338,"猎人印记","enemy"},{1284199,"雄鹰射击","enemy"}})
elseif class=="ROGUE" then
    define(1784,"潜行","plain")[3]="/cast [nostealth] 潜行"
elseif class=="WARRIOR" then
    addSelf({{71,"防御姿态","plain"},{2458,"狂暴姿态","plain"},{2457,"战斗姿态","plain"},{47440,"命令怒吼","plain"}})
elseif class=="DEATHKNIGHT" then
    addSelf({{42650,"亡者大军","plain"},{48266,"鲜血灵气"},{48265,"邪恶灵气"},{48263,"冰霜灵气"},
        {57623,"寒冬号角"},{49222,"白骨之盾"},{46584,"亡者复生","plain"}})
end
function P:Append(actions)
    if class=="ROGUE" then poisonsForButton() end
    for _,a in ipairs(self.actions) do actions[#actions+1]=a end
end
local enhEnd
local function enhRecall(left)
    if not enhEnd or not GetTotemInfo or not cfg("recallAfterFight",false) then return false end
    local elapsed=GetTime()-enhEnd
    if elapsed>7 or left>0 or hostile() or UnitAffectingCombat("player")
        or (IsEncounterInProgress and IsEncounterInProgress()) then enhEnd=nil; return false end
    local any=false
    for i=1,4 do
        local active,name,start=GetTotemInfo(i)
        if active then
            if not name or name=="" or name:find("元素",1,true) or not start or start>=enhEnd then
                enhEnd=nil
                return false
            end
            any=true
        end
    end
    if not any then enhEnd=nil end
    return any and elapsed>=1.5
end
local function allowedTotems(plan)
    if not GetTotemInfo or moving() then return false end
    if plan=="enhancement" then
        if cfg("enhCallMode",1)==3 or not P:Boss() or L.Util.ManaPercent()<=20 then return false end
    elseif not cfg("autoTotems",true) then return false end
    local n=0
    for i=1,4 do
        local active,name=GetTotemInfo(i)
        if active and (plan~="enhancement" or (name and name~="")) then
            if i==1 and (not name or name:find("火元素",1,true) or name:find("熔岩",1,true)) then return false end
            n=n+1
        end
    end
    -- 只允许确认过的非攻击火图腾。读取不到配置时留给原战斗逻辑。
    if n>=3 or (plan=="enhancement" and n>0) then return false end
    local fire
    if GetMultiCastBarOffset and GetActionInfo then
        local offset=GetMultiCastBarOffset()
        if type(offset)=="number" and offset>0 then
            local kind,id=GetActionInfo(offset+1)
            if kind=="spell" then fire=id end
        end
    end
    if not fire and GetMultiCastTotemSpells then
        local configured=GetMultiCastTotemSpells(1)
        if type(configured)=="number" then fire=configured end
    end
    local name=type(fire)=="number" and fire>0 and GetSpellInfo(fire)
    return name=="天怒图腾" or name=="火舌图腾" or name=="抗寒图腾"
end
local function shaman(plan,healer,left)
    local ele=plan=="elemental" and L.Rotations[plan].Preparation
    if (ele and ele.Recall(left)) or (plan=="enhancement" and enhRecall(left)) then
        local action=ready(36936,plan)
        if action then return action end
    end
    local enh=plan=="enhancement"
    if GetWeaponEnchantInfo and weapon(16) then
        local main,ms,off,os=enchant()
        local dw=enh and weapon(17)
        if dw and cfg("preCombatFT",false) then
            if expiring(main,ms) and IsSpellKnown(58789) and ready(58790,plan) and (P.skip[-6100001] or 0)<=GetTime() then return -6100001 end
            if expiring(off,os) and IsSpellKnown(58790) and ready(58790,plan) and (P.skip[-6100002] or 0)<=GetTime() then return -6100002 end
        elseif not dw and ((ele and ele.Imbue(main,ms)) or (not ele and expiring(main,ms))) then
            local id
            if enh then
                if cfg("preCombatWF",true) then id=58804 end
            elseif healer then
                if cfg("prepEarthliving",false) then id=51994 end
            else id=58790 end
            local action=id and ready(id,plan)
            if action then return action end
        end
    end
    if healer then return end
    local shield=enh and 49281 or 57960
    if ele then shield=ele.Shield() end
    if shield and (enh or cfg("autoWaterShield",true)) and (not ele or ele.Due("shieldPull",left))
        and due(shield) and not auras["大地之盾"] and not auras[49284] then
        local action=ready(shield,plan)
        if action then return action end
    end
    if (not ele or (not ele.Hold(left) and ele.Due("totemPull",left))) and allowedTotems(plan) then return ready(66842,plan) end
end
local mageArmor={43046,43024,43008,7301}
local arcaneArmor={43024,43046,43008,7301}
local felArmor={47893,47889,696}
local function armor(plan,ids)
    for _,id in ipairs(ids) do
        if buff(id) then
            if due(id) then return ready(id,plan) end
            return
        end
    end
    for _,id in ipairs(ids) do
        local a=ready(id,plan)
        if a then return a end
    end
end
local function summon(plan)
    if petAlive() or petManual() then return end
    if class=="HUNTER" then
        local dead=UnitExists("pet") or (HasPetUI and select(2,HasPetUI()))
        if dead and moving() then return end
        return ready(dead and 982 or 883,plan)
    elseif class=="MAGE" then
        if plan=="frost_mage" then return ready(31687,plan) end
    elseif class=="WARLOCK" then
        local id=plan=="affliction" and 691 or plan=="demonology" and 30146 or 688
        if id~=688 and (not learned(id) or (GetItemCount and GetItemCount(6265)==0)) then id=688 end
        return ready(id,plan)
    end
end
local seals={command=20375,justice=20164,light=20165,righteous=20154,wisdom=20166}
local function paladin(plan)
    if plan=="protection" and not buff(25780) then
        local action=ready(25780,plan)
        if action then return action end
    end
    local choice=cfg("sealChoice","smart")
    local id=seals[choice]
    if not id then
        if choice=="smart" and not due(20375) then return end
        if UnitFactionGroup and UnitFactionGroup("player")=="Alliance" and learned(31801) then id=31801
        elseif learned(348704) then id=348704
        elseif learned(53736) then id=53736
        elseif learned(31801) then id=31801
        else id=20154 end
    end
    if due(id) then return ready(id,plan) end
end
local function dragon(plan,left)
    local bm=plan=="beast_mastery"
    if not cfg(bm and "enableSmartAspect" or "enableAutoViper",true) then return end
    local seconds=bm and tonumber(cfg("bmPullAspect",5)) or L.Hunter.PullAspectTime()
    if left>0 and seconds and seconds>0 and left<=seconds and not buff(61847) then return ready(61847,plan) end
    local low=tonumber(cfg("hunterOocMana",0)) or 0
    if left==0 and low>0 then
        if not buff(34074) and L.Util.ManaPercent()<=low then return ready(34074,plan) end
        if buff(34074) and L.Util.ManaPercent()>=math.min(100,low+10) then
            return ready(61847,plan)
        end
    end
end
local function roomForGem()
    local slots=(C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if not slots then return true end
    for bag=0,4 do
        local count,family=slots(bag)
        if count and count>0 and (not family or family==0) then return true end
    end
    return false
end
local function maintenance(plan,healer,left)
    scanAuras()
    if class=="DEATHKNIGHT" then
        if plan:find("^unholy_dk") then
            local raise=not petAlive() and not petManual() and ready(46584,plan)
            if raise then return raise end
            local bone=not buff(49222) and ready(49222,plan)
            if bone then return bone end
        end
        if not buff(57623) and not auras["大地之力图腾"] then return ready(57623,plan) end
    elseif class=="SHAMAN" then return shaman(plan,healer,left)
    elseif class=="DRUID" then
        if due(48469,"野性赐福",48470) then
            local id=ready(48469,plan)
            if id then return id end
        end
        if plan=="balance" and hostile() and not buff(24858) then return ready(24858,plan) end
    elseif class=="ROGUE" then
        local a=poison(plan)
        if a then return a end
        if hostile() and not stealth() and not buff(1784) then return ready(1784,plan) end
    elseif class=="PALADIN" and not healer then return paladin(plan)
    elseif class=="PRIEST" then
        for _,id in ipairs({48161,48073,48168,15286,15473}) do
            local need=due(id)
            if id==48161 then need=due(id,"坚韧祷言",48162)
            elseif id==48073 then need=due(id,"精神祷言",48074)
            elseif id==15286 or id==15473 then need=plan=="shadow" and need end
            if need then
                local a=ready(id,plan)
                if a then return a end
            end
        end
    elseif class=="MAGE" then
        if cfg("prepInt",false) and due(42995,"奥术光辉","达拉然智慧","达拉然光辉",43002,61024,61316) then
            local a=ready(42995,plan)
            if a then return a end
        end
        local a=armor(plan,plan=="arcane_mage" and arcaneArmor or mageArmor) or summon(plan)
        if a then return a end
        if left>0 and left<=10 and cfg("prepBarrier",false) and not buff(43039) then return ready(43039,plan) end
        if left==0 and cfg("prepGem",false) and GetItemCount then
            local charges=0
            for _,id in ipairs({33312,22044,8008,8007,5513,5514}) do charges=charges+(GetItemCount(id,false,true) or 0) end
            if charges<3 and (charges>0 or roomForGem()) then return ready(42985,plan) end
        end
    elseif class=="WARLOCK" then return armor(plan,felArmor) or summon(plan)
    elseif class=="HUNTER" then return dragon(plan,left) or summon(plan)
    end
end

-- 所有倒数动作受实时计时器约束。预读只采纳有施法时间的法术。
local casts={frost_mage=42842,arcane_mage=42897,elemental=49238,shadow=48127,
    affliction=47809,destruction=47838,demonology=47809}
local function timedCast(plan,left)
    if left<=0 or moving() or P:Mode()~="timed" then return end
    local id=casts[plan]
    if plan=="fire_mage" then
        local mode=cfg("preCastMode",1)
        id=mode==1 and 42891 or mode==2 and 42833 or nil
    elseif plan=="balance" and cfg("Prepull",false) then id=48465 end
    if not id or not bySpell[id] then return end
    local rank=learned(id)
    local ms=rank and select(4,GetSpellInfo(rank))
    if plan=="elemental" and ms and not L.Rotations[plan].Preparation.Bolt(left,ms/1000) then return end
    if ms and ms>0 and left<=ms/1000 and (not IsSpellInRange or IsSpellInRange(names[id],"target")~=0) then
        return ready(id,plan)
    end
end
local helpSpells={}
for name in ("圣光术 圣光闪现 圣光道标 神圣震击 圣洁护盾 自然迅捷 治疗之触 治疗链 治疗波 次级治疗波 激流 水之护盾 大地之盾 "..
    "回春术 愈合 生命绽放 野性成长 迅捷治愈 滋养 激活 树皮术 误导 真言术：盾 真言术:盾 苦修 愈合祷言 恢复 "..
    "联结治疗 治疗祷言 快速治疗 强效治疗术 守护之魂 治疗之环 治疗术 痛苦压制 绝望祷言"):gmatch("%S+") do helpSpells[name]=true end
local function safeFriendly(a)
    if not a or a[2]~="macro" then return false end
    local text=a[3]
    if type(text)~="string" or text:find("[\r;]") or text:find("@NL@",1,true) then return false end
    -- 保留治疗急救模板。只允许明确的保护行和前置技能，拒绝任意附加宏。
    text=text:gsub("^/stopmacro %b[][^\n/]*\n","")
    if text=="/cast !生命之树" or text=="/cast 绝望祷言" or text=="/cast 神圣恳求"
        or text=="/cast 法力之泉图腾" then return true end
    for _,prefix in ipairs({"/cast 自然迅捷\n","/cast [@player] 自然迅捷\n","/cast [@player] 心灵专注\n"}) do
        if text:sub(1,#prefix)==prefix then text=text:sub(#prefix+1);break end
    end
    if text:find("\n",1,true) then return false end
    local unit=text:match("^/cast%s+%[@(%w+),help,nodead%]%s+[^%[%]/]+$")
        or text:match("^/cast%s+%[@(player)%]%s+[^%[%]/]+$")
    local spell=text:match("%]%s+([^%[%]/]+)$")
    return unit~=nil and helpSpells[spell]==true and unit~="target" and (unit=="player" or UnitIsFriend("player",unit))
end
local function original(plan,id)
    local r=L.Rotations[plan]
    if not r then return end
    for _,a in ipairs(r.ActionEntries or {}) do if a[1]==id then return a end end
    for _,a in ipairs(r.GroupActions or {}) do if a[1]==id then return a end end
end
local function guardedPotion()
    local pm=L.PotionManager
    if not pm or not pm.CheckPreCombatPotion then return end
    return pm:CheckPreCombatPotion({potionType=L:GetConfig("preCombatPotion"),inCombat=false,
        EstTotalT=L:GetConfig("manualBossTime") or 999})
end
local function potion(id)
    return id==-205 or id==-219 or id==-221 or id==-222
end
local function checkOn(plan)
    return cfg("prepCheck",true) and class~="WARRIOR" and not L.Registry.IsHealerPlan(plan)
end
-- 独立准备动作，不能附加攻击、召宠或输出宏。按键时再次核对宠物和倒数。
local passiveSeat = -6100014
local function passiveDue(plan,wa)
    if plan~="beast_mastery" or wa or not cfg("bmPassiveOOC",false)
        or not cfg("prepCheck",true) or cfg("petStance","smart")~="smart"
        or not UnitExists("pet") or UnitIsDeadOrGhost("pet") or UnitAffectingCombat("pet")
        or (P.skip[passiveSeat] or 0)>GetTime() or paused() or busy() or pull()>0 then return false end
    local mode=L.ActualPetStance()
    return mode~=nil and mode~="passive"
end
local function before(plan,wa)
    if UnitAffectingCombat("player") then return end
    local healer=L.Registry.IsHealerPlan(plan)
    local target=hostile()
    local guard=target and P:Mode()~="off" and P:Boss()
    if class=="HUNTER" and passiveDue(plan,wa) then return passiveSeat end
    if not guard and target and not wa then return end
    if paused() then return -761 end
    if not guard and target then return end
    if healer and not wa then return end
    if busy() or (class=="DRUID" and IsStealthed and IsStealthed()) then return -761 end
    local left=pull()
    local waitArmy
    if left>0 then
        if guard and class=="DEATHKNIGHT" and L.ArmyBeforePull and L.Rotations[plan].armyPrepull then
            local id,hold=L:ArmyBeforePull(plan)
            if id and bySpell[id] then return bySpell[id][1] end
            waitArmy=hold
        end
        if not wa and (guard or (L.PotionManager and L.PotionManager.UntargetedPull and L.PotionManager:UntargetedPull())) then
            local id=guardedPotion()
            if id then return id end
        end
        if waitArmy then return -761 end
        if plan=="beast_mastery" and not wa and not cfg("bmPrepull",true) then return -761 end
        if guard and not wa then
            if class=="HUNTER" then
                scanAuras()
                local hawk=dragon(plan,left)
                if hawk then return hawk end
                -- 误导、标记和陷阱沿用原有时序，再在出口转换为单一动作。
                return
            end
            local id=timedCast(plan,left)
            if id then return id end
        end
    end
    if checkOn(plan) then
        local id=maintenance(plan,false,left)
        if id then return id end
    end
    if guard and not wa and (class=="WARRIOR" or class=="DEATHKNIGHT") then return end
    return -761
end
if class=="HUNTER" then
    add(passiveSeat,"宠物被动","/petpassive [nocombat,pet]")[4]="Interface\\Icons\\Ability_Seal"
    add(-6100011,"爆炸陷阱","/cast [@cursor] 陷阱发射器：爆炸陷阱",425777).precast=true
    add(-6100012,"爆炸陷阱","/cast 陷阱发射器：爆炸陷阱",425777).precast=true
    add(-6100013,"误导","/cast [@focus,help,nodead][@targettarget,help,nodead] 误导",34477).pullOnly=true
end
local function after(plan,id,wa)
    if UnitAffectingCombat("player") then return id end
    local healer=L.Registry.IsHealerPlan(plan)
    local guard=P:Mode()~="off" and P:Boss()
    if not guard and not healer then return id end
    local a=original(plan,id)
    if not wa and healer and (not id or id==6603 or id==-761 or (a and a[3]=="/stopmacro")
        or (L.Rotations[plan].meta and id==L.Rotations[plan].meta.idleAction))
        and cfg("prepCheck",true) and not paused() and not busy() and pull()==0 then
        local extra=maintenance(plan,true,0)
        if extra then return extra end
    end
    if not guard then return id end
    if not wa and healer and safeFriendly(a) then return id end
    if not wa and (class=="WARRIOR" or class=="DEATHKNIGHT") and bySpell[id]
        and id~=42650 and id~=46584 and (class=="WARRIOR" or checkOn(plan)) then
        return ready(id,plan) or -761
    end
    if not wa and class=="HUNTER" and pull()>0 then
        if id==34477 then return -6100013 end
        if safeFriendly(a) and a[3]:find("误导",1,true) then return id end
        if P:Mode()=="timed" then
            if id==49052 or id==53338 or id==1284199 then return ready(id,plan) or -761 end
            if a and a[2]=="macro" and a[3]:find("陷阱发射器：爆炸陷阱",1,true)
                and L.RotationSkills.Allowed(plan,425777) then
                if a[3]:find("[@cursor]",1,true) then return -6100011 end
                if a[3]:find("/cast 陷阱发射器：爆炸陷阱",1,true) then return -6100012 end
            end
        end
        if checkOn(plan) then return maintenance(plan,false,pull()) or -761 end
    end
    return -761
end
function P:Before(plan,wa)
    if not plan or not L.Rotations[plan] or L.Registry.GetPlanClass(plan)~=class then return end
    return before(plan,wa)
end
function P:Recommend(apl,raw)
    if UnitAffectingCombat("player") then return raw(apl) end
    local plan=L.Registry.ResolveActivePlan()
    if not plan or not L.Rotations[plan] or L.Registry.GetPlanClass(plan)~=class then return raw(apl) end
    local wa=L.WAHost and L.WAHost:IsWA()
    local id=before(plan,wa)
    if id then return id end
    return after(plan,raw(apl),wa)
end
-- 目标可能在最后一帧与按键之间改变。过期动作不得回落平砍。
function P:Permit(a,plan,wa)
    if not a then return false end
    local id=a[1]
    if UnitAffectingCombat("player") then return not a.prep end
    if id==-761 and a[3]=="#showtooltip" then return true end
    if paused() then return false end
    if plan=="beast_mastery" and not wa and not cfg("bmPrepull",true)
        and pull()>0 and not potion(id) then return false end
    if a.prep and self.bySeat[id]==a then
        if busy() or (self.skip[id] or 0)>GetTime() then return false end
        if a.precast and (self:Mode()~="timed" or not self:Boss() or pull()<=0 or wa) then return false end
        if a.pullOnly and pull()<=0 then return false end
        if a.hand and not weapon(a.hand) then return false end
        if a.prepItem and (stealth() or not GetItemCount or GetItemCount(a.prepItem)<=0) then return false end
        return true
    end
    if self:Mode()=="off" or not self:Boss() then return true end
    if wa then return false end
    if potion(id) then return pull()>0 and L.PotionManager and L.PotionManager.preSeat==id end
    if L.Registry.IsHealerPlan(plan) then return safeFriendly(a) end
    return class=="HUNTER" and pull()>0 and safeFriendly(a) and a[3]:find("误导",1,true)~=nil
end
function P:Remember(a,plan)
    self.last=a and a.prep and a.displayLabel or nil
    if a and a.prep then
        a.plan,a.guid,a.at,a.serial=plan,UnitGUID("target"),GetTime(),self.serial
        local left=pull()
        a.deadline=left>0 and GetTime()+left or nil
    end
end
function P:StillValid(a,plan,wa)
    if a.serial~=self.serial or a.plan~=plan or a.guid~=UnitGUID("target") or not a.at or GetTime()-a.at>1.2 then return false end
    local left=pull()
    if a.deadline then
        if left<=0 or math.abs(a.deadline-GetTime()-left)>0.15 then return false end
    elseif left>0 then return false end
    if a[1]==passiveSeat then return passiveDue(plan,wa) end
    if a.hand or a.prepItem then
        if not cfg("prepCheck",true) then return false end
        return maintenance(plan,L.Registry.IsHealerPlan(plan),left)==a[1]
    end
    if a.displaySpell==42650 then return L.ArmyBeforePull and L:ArmyBeforePull(plan)==42650 end
    if plan=="enhancement" and (a.displaySpell==36936 or a.displaySpell==66842) then
        return cfg("prepCheck",true) and maintenance(plan,false,left)==a[1]
    end
    if plan=="elemental" and (a.displaySpell==36936 or a.displaySpell==66842 or a.displaySpell==57960 or a.displaySpell==49281) then
        return cfg("prepCheck",true) and maintenance(plan,false,left)==a[1]
    end
    if a.displaySpell==66842 then return allowedTotems(plan) end
    if a.precast and class~="HUNTER" then return timedCast(plan,left)==a[1] end
    if a.displaySpell==61847 or a.displaySpell==34074 then
        scanAuras()
        return dragon(plan,left)==a[1]
    end
    if a.displaySpell==31687 or a.displaySpell==883 or a.displaySpell==982
        or class=="WARLOCK" and (a.displaySpell==688 or a.displaySpell==691 or a.displaySpell==30146) then
        return summon(plan)==a[1]
    end
    return true
end
function P:Observe(a)
    if not a or not a.prep or a.precast or a.pullOnly then return end
    local id,now=a[1],GetTime()
    local attempt=self.attempts[id]
    if not attempt or now-attempt.first>10 then
        self.attempts[id]={first=now,last=now,count=1}
    elseif now-attempt.last>=0.8 then
        attempt.count,attempt.last=attempt.count+1,now
        if attempt.count>=3 then self.skip[id]=now+12;self.attempts[id]=nil end
    end
end
function P:Reset()
    self.skip,self.attempts={},{}
    self.serial=(self.serial or 0)+1
    self.last=nil
    L._pullChanged=true
end
local events=CreateFrame("Frame")
for _,event in ipairs({"PLAYER_ENTERING_WORLD","PLAYER_EQUIPMENT_CHANGED","PLAYER_REGEN_ENABLED",
    "PLAYER_REGEN_DISABLED","PLAYER_TARGET_CHANGED","PLAYER_TALENT_UPDATE","SPELLS_CHANGED"}) do events:RegisterEvent(event) end
if class=="ROGUE" then
    events:RegisterEvent("BAG_UPDATE_DELAYED")
    events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    events:RegisterEvent("PLAYER_LEVEL_UP")
end
events:SetScript("OnEvent",function(_,event)
    if class=="SHAMAN" then
        if event=="PLAYER_REGEN_ENABLED" then enhEnd=GetTime()
        elseif event=="PLAYER_REGEN_DISABLED" or event=="PLAYER_ENTERING_WORLD" then enhEnd=nil end
    end
    if event=="PLAYER_ENTERING_WORLD" then poisonDirty=true end
    if event=="BAG_UPDATE_DELAYED" or event=="GET_ITEM_INFO_RECEIVED" or event=="PLAYER_LEVEL_UP" then
        poisonDirty=true
    elseif event~="PLAYER_TARGET_CHANGED" then P:Reset() end
    if not UnitAffectingCombat("player") then L._pullChanged=true end
end)
function P:RefreshBagActions()
    if class~="ROGUE" or InCombatLockdown() or UnitAffectingCombat("player") then return end
    if poisonDirty or self.needBags then
        self.needBags=nil
        local n=#self.actions
        poisonsForButton()
        if #self.actions~=n and L.RotationButton then L.RotationButton:OnSpecChanged(L.Registry.ResolveActivePlan()) end
    end
end
local function diagnostic()
    local plan=L.Registry.ResolveActivePlan()
    local main,ms,off,os=enchant()
    local function remain(has,t)
        if not has then return "无" end
        return t and string.format("%.1f 分钟",t/60000) or "时间未知"
    end
    L:Print(string.format("%s · %s  进战 %s  骑乘 %s  死亡 %s",class,tostring(plan),
        UnitAffectingCombat("player") and "是" or "否",IsMounted() and "是" or "否",UnitIsDeadOrGhost("player") and "是" or "否"))
    L:Print(string.format("首领保护 %s · %s  倒数 %.1f 秒  最近推荐 %s",
        ({strict="进战后输出",timed="允许倒数预读",off="关闭"})[P:Mode()],P:Boss() or "未命中",
        pull(),P.last or "无准备动作"))
    L:Print("主手 "..remain(main,ms).."  副手 "..remain(off,os))
    if class=="ROGUE" then
        bagScan()
        for _,kind in ipairs({"deadly","instant"}) do
            local ids={}
            for _,row in ipairs(poisons[kind]) do ids[#ids+1]=tostring(row.id) end
            L:Print((kind=="deadly" and "致命 " or "速效 ")..(#ids>0 and table.concat(ids,"、") or "无可用药膏"))
        end
    end
    for seat,untilTime in pairs(P.skip) do
        if untilTime>GetTime() then L:Print(P.bySeat[seat].displayLabel.." 跳过 "..math.ceil(untilTime-GetTime()).." 秒") end
    end
end
SLASH_LIUYUECHRONOPREP1="/lyprep"
SlashCmdList.LIUYUECHRONOPREP=diagnostic
