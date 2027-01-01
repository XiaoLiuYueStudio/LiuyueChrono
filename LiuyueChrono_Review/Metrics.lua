-- 仅在有战斗时每 0.25 秒采样。未知、死亡、目标切换、长帧缺口都不补算。
local _,R=...
local max,min=math.max,math.min
local rotations={
    -- 维护效果（触发、爆发另作展示），短冷却，常用施法
    subtlety={"切割","","背刺 出血 伏击"},
    combat={"切割","","影袭 邪恶攻击"},
    assassination={"切割","","毁伤"},
    feral_cat={"野蛮咆哮 割裂 斜掠","","撕碎 裂伤（豹）"},
    balance={"月火术 虫群","","星火术 愤怒"},
    shadow={"暗言术：痛 吸血鬼之触 噬灵疫病","","精神鞭笞"},
    enhancement={"烈焰震击","风暴打击 熔岩猛击 熔岩强击","闪电箭"},
    elemental={"烈焰震击","熔岩爆裂","闪电箭"},
    arms_warrior={"撕裂","致死打击","猛击"},
    fury_warrior={"","嗜血 旋风斩","猛击 英勇打击"},
    retribution={"神圣复仇 血之腐蚀","十字军打击 神圣风暴","审判 圣光审判 智慧审判"},
    beast_mastery={"毒蛇钉刺 雄鹰射击 巨兽之力","豪猪诱饵","稳固射击"},
    marksmanship={"毒蛇钉刺","奇美拉射击","稳固射击"},
    survival={"毒蛇钉刺","爆炸射击","稳固射击"},
    fire_mage={"活动炸弹","","火球术 霜火之箭"},
    frost_mage={"","深度冻结","寒冰箭 霜火之箭"},
    arcane_mage={"","","奥术冲击 奥术飞弹"},
    demonology={"献祭 腐蚀术","","暗影箭 烧尽 灵魂之火"},
    destruction={"献祭","混乱之箭 燃烧","烧尽"},
    affliction={"痛苦无常 腐蚀术 鬼影缠身","","暗影箭 吸取灵魂"},
    blood_dk_dps={"冰霜疫病 血之疫病","","心脏打击 灵界打击"},
    frost_dk={"冰霜疫病 血之疫病","","湮灭 冰霜打击"},
    unholy_dk={"冰霜疫病 血之疫病","","天灾打击 凋零缠绕"},
}
local finishers={["毒伤"]=true,["刺骨"]=true,["凶猛撕咬"]=true}
local function words(s)
    local t={}
    for k in s:gmatch("%S+") do t[k]=true end
    return t
end
function R.Metrics(f)
    local p,r=f.p,f.r
    local config=rotations[p.base]
    r.role=config and "输出" or p.role
    local def=config or {"","",""}
    p.keep,p.core,p.fill=words(def[1]),words(def[2]),words(def[3])
    p.power=(p.class=="ROGUE" or p.base=="feral_cat") and 3 or p.class=="WARRIOR" and 1
        or p.class=="DEATHKNIGHT" and 6 or nil
    r.metrics={seen=0,resource=0,cap=0,action=0,idle=0,started=0,done=0,checks=0,low=0,cool={},switches=0}
    f.cds={}
end
function R.SkillCast(f,id,name,now)
    local m=f.r.metrics
    f.action=now
    if f.p.core[name] then
        f.cds[name]=nil
        if not m.cool[name] then m.cool[name]={id=id,seen=0,delay=0} end
    end
    if f.p.fill[name] then f.fill=id end
    if finishers[name] and f.cpSpell==id and now-f.cpTime<1.5 and f.cp and f.cp>0 then
        m.checks=m.checks+1
        if f.cp<4 then m.low=m.low+1; m.lastLow=now-f.start end
        f.cpSpell=nil
    end
end
function R.UnitSpell(f,ev,unit,a,b,id)
    if unit~="player" or f.r.role~="输出" then return end
    local m=f.r.metrics
    if ev=="UNIT_SPELLCAST_SENT" then
        if f.p.power==3 and GetComboPoints then
            f.cpSpell,f.cpTime,f.cp=id,GetTime(),GetComboPoints("player","target")
        end
    elseif ev=="UNIT_SPELLCAST_START" then
        f.reading=a
    elseif a and a==f.reading then
        if ev=="UNIT_SPELLCAST_SUCCEEDED" then m.done=m.done+1 end
        m.started=m.started+1
        f.reading=nil
    end
end
local function ready(id,now)
    if not id then return end
    local s,d,on
    if GetSpellCooldown then s,d,on=GetSpellCooldown(id)
    elseif C_Spell and C_Spell.GetSpellCooldown then
        local cd=C_Spell.GetSpellCooldown(id)
        if cd then s,d,on=cd.startTime,cd.duration,cd.isEnabled end
    end
    if not s or not d or on==0 or on==false then return end
    if s>0 and d>0 and now<s+d then return false end
    local use
    if IsUsableSpell then use=IsUsableSpell(id)
    elseif C_Spell and C_Spell.IsSpellUsable then use=C_Spell.IsSpellUsable(id) end
    if not (use==1 or use==true) then return end
    local range
    if C_Spell and C_Spell.IsSpellInRange then range=C_Spell.IsSpellInRange(id,"target")
    elseif IsSpellInRange and GetSpellInfo then
        local name=GetSpellInfo(id)
        if name then range=IsSpellInRange(name,"target") end
    end
    if range==1 or range==true then return true end
end
local function reset(f,guid)
    if guid and f.guid and guid~=f.guid then f.r.metrics.switches=f.r.metrics.switches+1 end
    f.guid,f.full,f.idle=guid,nil,nil
    for k in pairs(f.cds) do f.cds[k]=nil end
end
function R.Sample(f,now)
    local r=f.r
    if r.role~="输出" then return end
    local dt=now-(f.sample or now)
    f.sample=now
    local guid=UnitGUID("target")
    if not guid or not f.targets[guid] or not UnitCanAttack("player","target")
        or UnitIsDeadOrGhost("player")~=false or UnitIsDeadOrGhost("target")~=false then
        if f.guid then reset(f) end
        return
    end
    if f.guid~=guid or dt<=0 or dt>.6 then reset(f,guid); return end
    local p,m=f.p,r.metrics
    m.seen=m.seen+dt
    local v=f.targets[guid]
    v.seen=(v.seen or 0)+dt
    for name in pairs(p.keep) do
        local a=r.effects[name]
        if a and not a.partial then
            local up=a.active[guid] or (a.scope=="self" and a.active[f.me]) or (a.scope=="pet" and a.active[f.pet])
            local eligible=a.scope=="target" and v[name] or a.scope~="target" and (a.scope~="pet" or f.pet)
            if up and a.scope=="target" then v[name]=true end
            if up or eligible then
                a.seen=(a.seen or 0)+dt
                a.present=(a.present or 0)+(up and dt or 0)
            end
        end
    end
    local pool=false
    local power=p.power
    if power and UnitPowerType("player")==power then
        local val,cap=UnitPower("player",power),UnitPowerMax("player",power)
        if val and cap and cap>0 then
            m.resource=m.resource+dt
            if val>=cap then
                f.full=f.full or now
                if now-f.full>=1.5 then m.cap=m.cap+dt end
            else f.full=nil end
            pool=power==3 and val<55
        else f.full=nil end
    else f.full=nil end
    local busy=(UnitCastingInfo and UnitCastingInfo("player")) or (UnitChannelInfo and UnitChannelInfo("player"))
    local can,held=false,false
    for name,a in pairs(m.cool) do
        local ok=ready(a.id,now)
        if ok~=nil then a.seen=a.seen+dt end
        if ok and not busy and not pool then
            can=true
            f.cds[name]=f.cds[name] or now
            if now-f.cds[name]>=3 then a.delay=a.delay+dt; held=true end
        else f.cds[name]=nil end
    end
    if busy or can or ready(f.fill,now) then
        m.action=m.action+dt
        if not busy and not pool and not held and f.action and now-f.action>1.5 then
            f.idle=f.idle or now
            if now-f.idle>=1.25 then m.idle=m.idle+dt end
        else f.idle=nil end
    else f.idle=nil end
end
function R.Evaluate(r)
    local m=r.metrics
    local total,weight=0,0
    m.dims={}
    local function dim(name,w,n,d,unit)
        local value=math.floor(100*max(0,min(1,n/d))+.5)
        m.dims[#m.dims+1]={name,value,w,n,d,unit}
        weight=weight+w
        total=total+w*value
    end
    local seen,up,cd,delayed=0,0,0,0
    for _,a in pairs(r.effects) do
        if (a.seen or 0)>=8 and not a.partial then seen=seen+a.seen;up=up+a.present end
    end
    for _,a in pairs(m.cool) do cd=cd+a.seen;delayed=delayed+a.delay end
    if m.checks>=3 then dim("高星终结",30,m.checks-m.low,m.checks,"次") end
    if seen>=10 then dim("效果维护",20,up,seen,"秒") end
    if m.resource>=8 then dim("资源管理",15,m.resource-m.cap,m.resource,"秒") end
    if cd>=10 then dim("短冷却利用",15,cd-delayed,cd,"秒") end
    if m.action>=5 then dim("施法节奏",10,m.action-m.idle,m.action,"秒") end
    if m.started>=3 then dim("读条完成",15,m.done,m.started,"次") end
    if r.role~="输出" then m.reason=r.role.."仅展示伤害"
    elseif r.partial then m.reason="记录不完整"
    elseif r.kind~="boss" and r.kind~="dummy" then m.reason="仅分析首领与木桩"
    elseif r.duration<10 or r.casts<3 then m.reason="战斗样本过短"
    elseif m.seen<max(8,r.duration*.45) then m.reason="目标观测不足"
    elseif #m.dims<2 or weight<25 then m.reason="有效指标不足"
    else
        m.score=math.floor(total/weight+.5)
        local s=m.score
        m.grade=s>=95 and "S+" or s>=90 and "S" or s>=80 and "A" or s>=70 and "B" or s>=60 and "C" or "D"
    end
end
