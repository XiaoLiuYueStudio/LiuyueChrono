local _, R = ...
local fmt, max, min = string.format, math.max, math.min
function R.Number(n)
    if n>=1e8 then return fmt("%.2f 亿",n/1e8) end
    if n>=1e4 then return fmt("%.2f 万",n/1e4) end
    return fmt("%.0f",n)
end
local num=R.Number
local function pct(n,d) return d>0 and fmt("%.1f%%",100*n/d) or "—" end
local function sec(n) return n and fmt("%.1f 秒",n) or "—" end
local function dateOf(r) return date("%m/%d %H:%M",r.time) end
local function label(a)
    return (a.pet and "随从 · " or "")..a.name..(a.dot and " · 持续" or "")
end
local function dps(r) return r.total/r.duration end
local function delta(a,b)
    if not b or b==0 then return "—" end
    return fmt("%+.1f%%",100*(a/b-1))
end
local function sorted(dict)
    local rows={}
    for _,a in pairs(dict) do rows[#rows+1]=a end
    table.sort(rows,function(a,b)
        if a.amount~=b.amount then return a.amount>b.amount end
        if a.casts~=b.casts then return a.casts>b.casts end
        return a.key<b.key
    end)
    return rows
end
local function keys(dict)
    local a={}
    for name in pairs(dict) do a[#a+1]=name end
    table.sort(a)
    return a
end
local function comparable(a,b)
    if a==b or a.partial or b.partial or a.plan~=b.plan or a.variant~=b.variant or a.kind~=b.kind or a.map~=b.map
        or a.diff~=b.diff or a.result~=b.result then return false end
    if a.kind=="boss" then return a.encounter==b.encounter end
    if a.kind~="dummy" then return false end
    return a.npc==b.npc and a.title==b.title
end
function R.Comparisons(r)
    local list={}
    for _,other in ipairs(R.db.history) do
        if comparable(r,other) then list[#list+1]=other end
    end
    return list
end
-- 与离线工具相同的 Wilson 区间，只作波动提示，暴击不参与手法扣分。
local function interval(a)
    local n=a.hits
    local p=a.crits/n
    local z2=1.96^2
    local mid=p+z2/(2*n)
    local gap=1.96*math.sqrt((p*(1-p)+z2/(4*n))/n)
    return (mid-gap)/(1+z2/n),(mid+gap)/(1+z2/n)
end
function R.Crit(a,b)
    if not b or not a.id or min(a.hits,b.hits)<30 then return "样本不足" end
    local lo,hi=interval(a)
    local bl,bh=interval(b)
    if lo>bh then return "暴击偏高" elseif hi<bl then return "暴击偏低" end
    return "差异不明显"
end
local function grade(r)
    local m=r.metrics
    return m.score and (m.grade.."  "..m.score.." 分") or m.reason
end
R.Grade=grade
local function advice(r)
    local list={}
    local at={}
    local function note(s,t) list[#list+1]=s;at[#list]=t end
    if r.partial then note("本场仅记录了部分战斗，已排除在两场对比之外。") end
    if r.death then note(fmt("%.1f 秒时阵亡。先检查生存和复活时间，再判断施法间隔。",r.death),r.death) end
    local m=r.metrics
    if m.low>0 then note(fmt("观察到 %d 次不足四星的伤害终结技，最近一次在 %.1f 秒。核对收尾和奖励星。",m.low,m.lastLow),m.lastLow) end
    if m.cap>1 then note(fmt("资源满值超过宽限期累计 %.1f 秒，可检查是否需要提前消耗。",m.cap)) end
    local worst
    for _,name in ipairs(keys(r.effects)) do
        local a=r.effects[name]
        if a.seen and not a.partial and a.longest>=2 and
            (not worst or a.longest>r.effects[worst].longest) then worst=name end
    end
    if worst then
        local a=r.effects[worst]
        note(fmt("%s 在 %.1f 秒起中断 %.1f 秒。查看当时是否转火、走位或需要提前续上。",worst,a.gapAt,a.longest),a.gapAt)
    end
    local slice=r.effects["切割"]
    if slice and not slice.partial and r.duration>=30 and slice.up/r.duration<.9 then
        note("切割覆盖低于九成。检查起手和终结技顺序，留意不可攻击阶段。")
    end
    for _,name in ipairs(keys(m.cool)) do
        local a=m.cool[name]
        if a.delay>1 then note(fmt("%s 可用超过 3 秒后累计又等了 %.1f 秒。检查转阶段或爆发预留。",name,a.delay)) end
    end
    if m.started>m.done then note(fmt("%d 次普通读条未完成。查看移动或打断是否必要。",m.started-m.done)) end
    if r.longest>=4 then
        note(fmt("%.1f 秒起两次成功施法相隔 %.1f 秒，可回看时间轴核对读条、引导或转阶段。",r.gapAt,r.longest),r.gapAt)
    end
    if #list==0 then note(m.reason or "未发现明显的施法间隔或效果中断。可与同一首领或木桩的其他记录对比。") end
    return list,at
end
local function page(headers,hint)
    return {headers=headers,hint=hint}
end
local scopes={self="自身",pet="宠物",raid="增益",target="任一目标"}
function R.Describe(tab,r,b,filter)
    local rows
    if tab=="历史" then
        rows=page({"点击查看战斗","方案","结果","时长 / DPS","记录时间"},"只保存在当前角色。首领 30 场、木桩与副本小怪各 10 场、野外 5 场。")
        for _,v in ipairs(R.db.history) do
            if not filter or v.kind==filter then
                rows[#rows+1]={v.title,v.label,v.partial and "片段" or v.result,
                    fmt("%.0fs / %s",v.duration,num(dps(v))),dateOf(v),fight=v,
                    tip=R.labels[v.kind].." · "..(v.zone or "").." · "..v.title}
            end
        end
        return rows
    end
    if not r then return page({},"尚无记录。打完一场首领战或练习木桩，脱战后再查看。") end
    local skills=sorted(r.skills)
    if tab=="总览" then
        rows=page({"输出目标","身份","伤害","占比","秒伤贡献"},"按整场计算，已扣除过量，含吸收 "..num(r.absorbed).."。随从包含宠物和召唤物。")
        for _,v in ipairs(r.targets) do
            rows[#rows+1]={v.name,v.role or "—",num(v.amount),pct(v.amount,r.total),num(v.amount/r.duration),
                ratio=v.amount/r.total,target=v,tip=v.name.."  "..(v.npc or "").."    伤害 "..v.amount.."    点击查看伤害构成"}
        end
        rows.note=advice(r)[1]
    elseif tab=="评价" then
        local m=r.metrics
        rows=page({"本地手法评价","分项","权重","有效表现","观测样本"},
            "满 10 秒、3 次施法、观测达 8 秒且占 45%，至少两项且权重达 25。缺失项不计零分。")
        local tips={
            ["高星终结"]="按下技能时至少四星的毒伤、刺骨或凶猛撕咬占比。切割等维护技能不计。",
            ["效果维护"]="只统计在当前目标首次确认后、可观察期间的维持时间。多种效果分别累计。",
            ["资源管理"]="只采集能量、怒气或符能。连续满值超过 1.5 秒的部分计入浪费。",
            ["短冷却利用"]="已施放过的核心短冷却技能，可用且在射程内，连续等待超过 3 秒才记延迟。",
            ["施法节奏"]="读条、引导和攒能不算空档。可施法且长时间无动作时才记空档。",
            ["读条完成"]="按匹配到的普通读条成功或失败事件统计，引导技能和瞬发不计。"}
        for _,v in ipairs(m.dims) do
            rows[#rows+1]={v[1],v[2].." 分",v[3],fmt("%.1f %s",v[4],v[6]),fmt("%.1f %s",v[5],v[6]),ratio=v[2]/100,tip=tips[v[1]]}
        end
        rows.note=fmt("%s    ·    可观察目标 %.1f / %.1f 秒    ·    切换 %d 次    ·    暴击和 DPS 不参与评分",grade(r),m.seen,r.duration,m.switches)
    elseif tab=="建议" then
        rows=page({},"根据实际事件复查，不把转阶段、移动或团队停手直接判作失误。")
        local list,at=advice(r)
        for i,s in ipairs(list) do rows[#rows+1]={s,wide=true,at=at[i]} end
    elseif tab=="手法" then
        rows=page({"效果 / 关键技能","范围 / 次数","首次出现","覆盖 / 末次","最长中断 / 间隔"},
            "覆盖按整场计算，多目标重叠只计一次。* 表示记录不全。中断只统计两段效果之间。")
        for _,name in ipairs(keys(r.effects)) do
            local a=r.effects[name]
            rows[#rows+1]={name..(a.partial and " *" or ""),scopes[a.scope],sec(a.first),pct(a.up,r.duration),
                a.gaps>0 and sec(a.longest) or "—",ratio=a.up/r.duration,at=a.gapAt or a.first,
                tip=fmt("%s    累计 %.1f 秒    中断 %d 次",name,a.up,a.gaps)..(a.gapAt and "    最长中断始于 "..sec(a.gapAt) or "")}
        end
        for _,a in ipairs(skills) do
            if a.important then
                rows[#rows+1]={a.name,a.casts.." 次",sec(a.first),sec(a.last),sec(a.maxGap),at=a.first}
            end
        end

    elseif tab=="伤害" and type(filter)=="table" then
        rows=page({"技能","目标伤害","目标占比","该技能总伤害","打向该目标"},
            "点击右上角返回全部目标。最后一列显示该技能有多少伤害打在当前目标上。")
        rows.note=fmt("%s    ·    伤害 %s    ·    随从 %s    ·    可观察时间 %s",filter.name,num(filter.amount),
            pct(filter.pet or 0,filter.amount),sec(filter.seen))
        for _,a in ipairs(skills) do
            local value=filter.bySkill[a.key]
            if value then rows[#rows+1]={label(a),num(value),pct(value,filter.amount),num(a.amount),
                pct(value,a.amount),ratio=value/filter.amount,value=value} end
        end
        table.sort(rows,function(x,y) return x.value>y.value end)
    elseif tab=="伤害" then
        rows=page({"技能","伤害 / 占比","施法次数","命中 / 未中","暴击率"},
            "施法按本人成功事件统计。持续伤害与直接伤害分开，暴击率按该行命中次数计算。")
        for _,a in ipairs(skills) do
            rows[#rows+1]={label(a),num(a.amount).." / "..pct(a.amount,r.total),a.casts>0 and a.casts or "—",
                a.hits.." / "..a.miss,pct(a.crits,a.hits),ratio=a.amount/r.total,
                tip=fmt("%s   ID %s   伤害 %d   暴击 %d 次   首次施法 %s",label(a),a.id or "—",a.amount,a.crits,sec(a.first))}
        end
    elseif tab=="时间轴" then
        rows=page({"技能 / 事件","时间","类型","距上次施法","目标"},
            r.clipped and "仅保留前 450 条，整场汇总仍完整。" or "记录本人成功施法、重要增益和阵亡。间隔包含读条、引导和走位。")
        local last
        for _,v in ipairs(r.events) do
            local cast=v[2]=="施法" or v[2]=="关键"
            if not filter or v[2]~="施法" then
                rows[#rows+1]={v[3],sec(v[1]),v[2],cast and last and sec(v[1]-last) or "—",v[4] or "—",emphasis=v[2]~="施法"}
            end
            if cast then last=v[1] end
        end
    elseif tab=="对比" then
        if not b then
            return page({},"需要同方案、同难度、同结果的另一场完整首领战，或同一木桩的完整记录。")
        end
        rows=page({"指标 / 技能暴击率","本场","参照场","变化 / 样本数","对比结论"},
            "同技能双方各满 30 次命中后比较 95% 区间。装备、增益和战斗时长都可能影响结果。")
        rows[1]={"每秒伤害",num(dps(r)),num(dps(b)),delta(dps(r),dps(b))}
        rows[2]={"战斗时长",sec(r.duration),sec(b.duration),delta(r.duration,b.duration)}
        rows[3]={"每分钟施法",fmt("%.1f",r.casts*60/r.duration),fmt("%.1f",b.casts*60/b.duration),
            delta(r.casts/r.duration,b.casts/b.duration)}
        for _,name in ipairs(keys(r.effects)) do
            local a,c=r.effects[name],b.effects[name]
            if c and not a.partial and not c.partial then
                rows[#rows+1]={name.." · 覆盖",pct(a.up,r.duration),pct(c.up,b.duration),
                    fmt("%+.1f 个百分点",100*(a.up/r.duration-c.up/b.duration))}
            end
        end
        for _,a in ipairs(skills) do
            local c=b.skills[a.key]
            if a.hits>0 and a.id and c and c.hits>0 then
                rows[#rows+1]={label(a),pct(a.crits,a.hits),pct(c.crits,c.hits),
                    a.hits.." / "..c.hits,R.Crit(a,c)}
            end
        end
    end
    return rows
end
function R.Export(r,b)
    local lines={r.title.."  "..r.label.."  "..r.result.."  "..dateOf(r),
        fmt("战斗 %.1f 秒   DPS %.0f   伤害 %d   随从占比 %s   本人施法 %d 次",r.duration,dps(r),r.total,pct(r.pet,r.total),r.casts)}
    local list=advice(r)
    for _,s in ipairs(list) do lines[#lines+1]=s end
    for _,tab in ipairs({"总览","评价","手法","伤害","对比"}) do
        if tab~="对比" or b then
            local rows=R.Describe(tab,r,b)
            lines[#lines+1]=""
            if tab=="对比" then lines[#lines+1]="参照场  "..dateOf(b) end
            if rows.note then lines[#lines+1]=rows.note end
            lines[#lines+1]=table.concat(rows.headers,"    ")
            for _,row in ipairs(rows) do lines[#lines+1]=table.concat(row,"    ") end
            lines[#lines+1]=rows.hint
        end
    end
    return table.concat(lines,"\n")
end
