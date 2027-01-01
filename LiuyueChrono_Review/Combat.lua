-- 游戏 CLEU 的伤害参数不同于磁盘高级日志。按事件位置读取，不生成原始事件数组。
local _, R = ...
local L=LiuyueChrono
local max,min,floor=math.max,math.min,math.floor
local hit={SWING_DAMAGE=true, SPELL_DAMAGE=true, SPELL_PERIODIC_DAMAGE=true,
    RANGE_DAMAGE=true, DAMAGE_SHIELD=true, SPELL_BUILDING_DAMAGE=true}
local missed={SWING_MISSED=true, SPELL_MISSED=true, SPELL_PERIODIC_MISSED=true,
    RANGE_MISSED=true, DAMAGE_SHIELD_MISSED=true}
local aura={SPELL_AURA_APPLIED=true, SPELL_AURA_REFRESH=true, SPELL_AURA_APPLIED_DOSE=true,
    SPELL_AURA_REMOVED_DOSE=true, SPELL_AURA_REMOVED=true, SPELL_AURA_BROKEN=true, SPELL_AURA_BROKEN_SPELL=true}
local function tenth(sec) return floor(sec*10+.5)/10 end
local function npc(guid) return guid and guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-") end
local function dummy(name)
    return name and (name:find("训练假人",1,true) or name:find("训练木桩",1,true)
        or name:find("Training Dummy",1,true) or name=="Raids Dummy" or name=="木桩" or name=="假人"
        or name=="首领木桩" or name=="首领假人" or name=="英雄假人" or name=="团队假人")
end
local function mark(f,t,kind,spell,target)
    local list=f.r.events
    if #list<450 then list[#list+1]={tenth(t),kind,spell,target} else f.r.clipped=true end
end
-- 不同敌人上的同名效果取并集。刷新不断档，最后一个目标丢失效果时才关闭区间。
local function close(a,guid,t)
    if not a.active[guid] then return end
    a.active[guid]=nil
    a.count=a.count-1
    if a.count==0 then
        a.up=a.up+max(0,t-a.start)
        a.stop=t
    end
end
local function observe(f,t,guid,name,scope,removed,refresh)
    local a=f.r.effects[name]
    if removed then
        if a then close(a,guid,t) end
        return
    end
    if not a then
        a={scope=scope,up=0,first=tenth(t),count=0,active={},gaps=0,longest=0,partial=refresh or nil}
        f.r.effects[name]=a
    end
    if a.active[guid] then return end
    if a.count==0 then
        if a.stop and t-a.stop>=.1 then
            a.gaps=a.gaps+1
            if t-a.stop>a.longest then a.longest=t-a.stop; a.gapAt=tenth(a.stop) end
        end
        a.start=t
    end
    if a.count>=64 then a.partial=true; return end
    a.active[guid]=true
    a.count=a.count+1
end
local function snapshot(f,unit,guid,t)
    if not UnitBuff or not guid then return end
    for i=1,40 do
        local name,_,_,_,_,_,caster,rankCaster,_,id,rankId=UnitBuff(unit,i)
        if type(rankId)=="number" then id,caster=rankId,rankCaster end
        if not name then break end
        local key=f.p.watch[id] or name
        local scope=f.p.watch[key]
        if (unit=="player" and (scope=="raid" or (scope=="self" and caster=="player")))
            or (unit=="pet" and scope=="pet") then
            observe(f,t or 0,guid,key,scope)
        end
    end
end
function R.SetPet(f,initial)
    local guid=UnitGUID("pet")
    if f.pet==guid then return end
    local t=initial and 0 or max(0,GetTime()-f.start)
    if f.pet then
        for _,a in pairs(f.r.effects) do
            if a.scope=="pet" then close(a,f.pet,t) end
        end
    end
    f.pet=guid
    if guid then snapshot(f,"pet",guid,t) end
end
function R.New(now,partial,enc,title,diff)
    local p=R.Profile()
    local zone,kind,difficulty,_,_,_,_,map=GetInstanceInfo()
    if kind=="pvp" or kind=="arena" then return end
    local r={time=time(),plan=p.plan,variant=p.variant,label=p.label,zone=zone,map=map,diff=diff or difficulty or 0,
        kind=enc and "boss" or (kind=="party" or kind=="raid") and "pack" or "world",
        encounter=enc,title=title,partial=partial or nil,total=0,absorbed=0,pet=0,casts=0,misses=0,
        skills={},targets={},effects={},events={},buckets={},longest=0}
    local f={p=p,r=r,start=now,me=UnitGUID("player"),owned={},minions=0,auraTargets={},nAuraTargets=0,targets={},nTargets=0,nSkills=0}
    if not f.me then return end
    R.Metrics(f)
    snapshot(f,"player",f.me)
    R.SetPet(f,true)
    return f
end
local function target(f,guid,name)
    local v=f.targets[guid]
    if v then return v end
    local r=f.r
    if f.nTargets>=64 then
        if not f.other then
            f.other={name="其余目标",amount=0}
            r.targets[#r.targets+1]=f.other
        end
        return f.other
    end
    local id=npc(guid)
    local role
    if r.encounter and L.TargetPolicy and L.TargetPolicy.Actor then
        role=L.TargetPolicy:Actor(nil,r.encounter,guid)
    elseif id and dummy(name) then
        r.kind="dummy"
    end
    v={name=name or "未知目标",npc=id,amount=0,role=role and role.label}
    f.nTargets=f.nTargets+1
    f.targets[guid]=v
    r.targets[#r.targets+1]=v
    return v
end
-- 用不同的键区分本人、随从、直接伤害和持续伤害，避免混合暴击样本。
local function skill(f,id,name,pet,dot)
    local key=(pet and "p" or "s")..(dot and "t" or "d")..id
    local list=f.r.skills
    local row=list[key]
    if row then return row end
    if f.nSkills>=96 then
        key="other"
        if list[key] then return list[key] end
        name,id,pet,dot="其余技能",nil,nil,nil
    end
    row={name=name or tostring(id),id=id,pet=pet or nil,dot=dot or nil,
        key=key,hits=0,miss=0,crits=0,casts=0,amount=0}
    f.nSkills=f.nSkills+1
    list[key]=row
    return row
end
local band=bit.band
local function mine(flags)
    -- 仅本人所属的宠物或守护者，不能把同队玩家或任意友方 NPC 计入。
    return flags and band(flags,1)~=0 and band(flags,0x3000)~=0
end
function R.Event(f,now,_,event,_,src,_,sf,_,dst,dn,df,_,id,name,school,x1,x2,x3,x4,x5,x6,x7)
    if not dst and event~="SPELL_CAST_SUCCESS" then return end
    local r=f.r
    local t=max(0,now-f.start)
    if event=="UNIT_DIED" or event=="UNIT_DESTROYED" or event=="UNIT_DISSIPATES" then
        if dst==f.me then
            r.death=tenth(t)
            mark(f,t,"阵亡","本人")
        elseif not f.targets[dst] and not f.auraTargets[dst] and dst~=f.pet then return end
        for _,a in pairs(r.effects) do close(a,dst,t) end
        return
    end
    local own=src==f.me
    if aura[event] then
        local key=f.p.watch[id] or name
        local scope=f.p.watch[key]
        if not scope or (key=="嗜血" and id~=2825) then return end
        local removed=event=="SPELL_AURA_REMOVED" or event=="SPELL_AURA_BROKEN" or event=="SPELL_AURA_BROKEN_SPELL"
        if scope=="target" then
            if not own or dst==f.me or not npc(dst) then return end
            if not f.auraTargets[dst] and f.nAuraTargets<128 then
                f.auraTargets[dst]=true; f.nAuraTargets=f.nAuraTargets+1
            end
        elseif scope=="pet" then
            if dst~=f.pet then return end
        elseif dst~=f.me or (scope=="self" and not own and id~=1284379) then return end
        observe(f,t,dst,key,scope,removed,event~="SPELL_AURA_APPLIED")
        if scope=="raid" and (removed or event=="SPELL_AURA_APPLIED") then
            mark(f,t,removed and "结束" or "获得",key)
        end
        return
    end
    local pet=not own and (src==f.pet and src~=nil or f.owned[src] or mine(sf))
    if not own and not pet then return end
    if event=="SPELL_SUMMON" then
        if npc(dst) and not f.owned[dst] and f.minions<48 then f.owned[dst]=true; f.minions=f.minions+1 end
        return
    end
    if event=="SPELL_CAST_SUCCESS" then
        if not id or not own or id==75 or id==5019 or id==6603 then return end
        local a=skill(f,id,name,false,false)
        a.casts=a.casts+1
        a.first=a.first or tenth(t)
        if a.last then a.maxGap=max(a.maxGap or 0,tenth(t-a.last)) end
        a.last=tenth(t)
        a.important=f.p.key[id] or f.p.key[name] or nil
        r.casts=r.casts+1
        R.SkillCast(f,id,name,now)
        if f.lastCast and t-f.lastCast>r.longest then
            r.longest=t-f.lastCast
            r.gapAt=tenth(f.lastCast)
        end
        f.lastCast=t
        mark(f,t,a.important and "关键" or "施法",a.name,npc(dst) and dn or nil)
        return
    end
    if not hit[event] and not missed[event] then return end
    if (df and band(df,0x60)==0) or not (f.targets[dst] or npc(dst)) then return end
    local swing=event=="SWING_DAMAGE" or event=="SWING_MISSED"
    local amount,over,crit,absorb=x1,x2,x7,x6
    if swing then amount,over,crit,absorb=id,name,x4,x3; id,name=0,"近战普攻" end
    if not id then return end
    local a=skill(f,id,name,pet,event=="SPELL_PERIODIC_DAMAGE" or event=="SPELL_PERIODIC_MISSED")
    if missed[event] then
        if amount~="ABSORB" then
            a.miss=a.miss+1; r.misses=r.misses+1
            return
        end
        amount,over,absorb=0,0,swing and school or x3
    end
    if type(amount)~="number" then return end
    absorb=max(0,tonumber(absorb) or 0)
    local effective=max(0,amount-max(0,tonumber(over) or 0))+absorb
    if effective<=0 then return end
    r.absorbed=r.absorbed+absorb
    local v=target(f,dst,dn)
    v.amount=v.amount+effective
    -- 目标明细只保留每个技能的伤害总数，避免复制整张事件表。
    v.bySkill=v.bySkill or {}
    v.bySkill[a.key]=(v.bySkill[a.key] or 0)+effective
    if pet then v.pet=(v.pet or 0)+effective end
    a.amount=a.amount+effective
    if not missed[event] then
        a.hits=a.hits+1
        if crit==true or crit==1 then a.crits=a.crits+1 end
    end
    r.total=r.total+effective
    if pet then r.pet=r.pet+effective end
    local i=floor(t/5)+1
    if i<=360 then r.buckets[i]=(r.buckets[i] or 0)+effective else r.longFight=true end
end
function R.Finish(f,now,result)
    local r=f.r
    r.duration=max(.1,tenth(now-f.start))
    -- 最后一击可能恰好落到下一段的起点，合并回末个有效时间段。
    local last=math.ceil(r.duration/5)
    if r.buckets[last+1] then
        r.buckets[last]=(r.buckets[last] or 0)+r.buckets[last+1]
        r.buckets[last+1]=nil
    end
    r.result=result or "脱战"
    r.longest=tenth(r.longest)
    for _,a in pairs(r.effects) do
        if a.count>0 then a.up=a.up+max(0,r.duration-a.start) end
        a.up=min(r.duration,tenth(a.up))
        a.longest=tenth(a.longest)
        a.active,a.count,a.start,a.stop=nil,nil,nil,nil
    end
    for _,v in ipairs(r.targets) do
        for name in pairs(f.p.keep) do v[name]=nil end
    end
    R.Evaluate(r)
    table.sort(r.targets,function(a,b) return a.amount>b.amount end)
    local first=r.targets[1]
    if first then
        r.title=r.title or first.name
        r.npc=first.npc
    end
    return r
end
