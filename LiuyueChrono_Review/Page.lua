-- 社区版复盘窗口。复盘只消费本机可见事件，不改变当前目标或技能提示。
local _,R=...
local UI={}
local skin={tex={white="Interface\\Buttons\\WHITE8X8"},font=STANDARD_TEXT_FONT}
local colors={
    panel={.09,.13,.19},control={.13,.18,.25},panelHi={.16,.29,.38},
    text={.95,.97,1},textDim={.74,.8,.88},accent={.44,.87,1},
    good={.55,1,.73},warn={1,.8,.41},bad={1,.52,.5}
}
local function tint(region,tone,kind)
    local c=colors[tone] or colors.text
    if kind=="text" then region:SetTextColor(c[1],c[2],c[3])
    else region:SetVertexColor(c[1],c[2],c[3]) end
end
local window,dialog
local function panel(name,w,h,parent)
    local box=AzeUI:Panel(name,w,h,parent)
    box.close:SetScript("OnClick",function() box:Hide() end)
    if UISpecialFrames then table.insert(UISpecialFrames,name) end
    return box
end
function UI:ShowTextDialog(opts)
    if not dialog then
        dialog=panel("LiuyueChronoReportCopy",620,390,window)
        dialog:SetFrameStrata("FULLSCREEN_DIALOG")
        local view=CreateFrame("ScrollFrame",nil,dialog,"UIPanelScrollFrameTemplate")
        view:SetPoint("TOPLEFT",12,-38)
        view:SetPoint("BOTTOMRIGHT",-34,14)
        local input=CreateFrame("EditBox",nil,view)
        input:SetMultiLine(true)
        input:SetAutoFocus(false)
        input:SetFontObject(ChatFontNormal)
        input:SetWidth(560)
        input:SetMaxLetters(0)
        input:SetScript("OnEscapePressed",function() dialog:Hide() end)
        view:SetScrollChild(input)
        dialog:SetScript("OnHide",function() input:ClearFocus() end)
        dialog.input=input
    end
    dialog.title:SetText(opts.title.."   "..opts.hint)
    dialog:Show()
    dialog.input:SetText(opts.text)
    dialog.input:SetFocus()
    dialog.input:HighlightText()
end

local tabs={"总览","评价","手法","建议","伤害","时间轴","对比","历史","设置"}
local fmt,num=string.format,R.Number
local function place(w,x,y,width,height)
    w:SetPoint("TOPLEFT",x,-y)
    w:SetSize(width,height)
    return w
end
local function fill(parent,tone)
    local bg=parent:CreateTexture(nil,"BACKGROUND")
    bg:SetTexture(skin.tex.white)
    bg:SetAllPoints()
    tint(bg,tone)
    return bg
end
local function text(parent,x,y,w,h,size,tone,align)
    local s=place(parent:CreateFontString(nil,"OVERLAY"),x,y,w,h)
    s:SetFont(skin.font,size,"")
    s:SetJustifyH(align or "LEFT")
    s:SetWordWrap(false)
    tint(s,tone or "text","text")
    return s
end
local function hover(b)
    b:SetScript("OnEnter",function(self)
        if self.bg then tint(self.bg,"panelHi") end
        if self.tip then
            GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
            GameTooltip:SetText(self.tip,1,1,1,true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave",function(self)
        if self.bg then tint(self.bg,self.tone) end
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
end
local function state(b,title,on)
    b.tone=on and "panelHi" or "control"
    tint(b.bg,b.tone)
    tint(b.label,on and "accent" or "text","text")
    b.label:SetText(title)
    b.line:SetShown(on==true)
end
local function button(parent,x,y,w,title,handler)
    local b=place(CreateFrame("Button",nil,parent),x,y,w,30)
    b.bg=fill(b,"control")
    b.line=b:CreateTexture(nil,"ARTWORK")
    b.line:SetPoint("BOTTOMLEFT",5,0)
    b.line:SetPoint("BOTTOMRIGHT",-5,0)
    b.line:SetHeight(2)
    b.line:SetTexture(skin.tex.white)
    tint(b.line,"accent")
    b.label=text(b,2,0,w-4,30,13,"text","CENTER")
    state(b,title,false)
    hover(b)
    b:SetScript("OnClick",handler)
    return b
end
local function build(parent)
    local root=place(CreateFrame("Frame",nil,parent),0,0,808,590)
    root:ClearAllPoints()
    root:SetPoint("TOP",parent,"TOP",0,0)
    local tab,index,compare,filter="总览",1,1,1
    local current,other,rows,per,refresh,confirm
    local filters={false,"boss","dummy","pack","world"}
    local function selectTab(key)
        tab,index,filter,confirm=key,1,1,nil
        refresh()
    end
    local title=text(root,4,0,437,30,17,"text")
    local desc=text(root,4,31,798,22,13,"textDim")
    local function switch()
        if tab=="历史" then filter=filter%#filters+1
        elseif tab=="时间轴" then filter=3-filter
        elseif tab=="对比" then compare=compare+1
        elseif tab=="伤害" and type(filter)=="table" then filter=1
        else current=R.db.history[1];compare=1 end
        index,confirm=1,nil
        refresh()
    end
    local selector=button(root,446,0,166,"最近一场",switch)
    local copy=button(root,620,0,90,"复制战报",function()
        if current then UI:ShowTextDialog({title=current.title.." · 个人战报",hint="按 Ctrl+C 复制战报。",text=R.Export(current,other),okText="关闭"}) end
    end)
    local remove=button(root,718,0,90,"删除本场",function()
        if not current then return end
        if confirm~=current then confirm=current;refresh();return end
        for i,v in ipairs(R.db.history) do
            if v==current then table.remove(R.db.history,i);break end
        end
        current,compare=nil,1
        selectTab("历史")
    end)
    local nav,stats={},{}
    for i,key in ipairs(tabs) do
        nav[i]=button(root,(i-1)*90,60,86,key,function() selectTab(key) end)
    end
    local body=place(CreateFrame("Frame",nil,root),0,99,808,491)
    for i,k in ipairs({"每秒伤害","总伤害","随从占比","施法 / 分钟","手法评价"}) do
        local c=place(CreateFrame("Frame",nil,body),(i-1)*162,0,157,61)
        fill(c,"control")
        text(c,10,4,138,20,12,"textDim"):SetText(k)
        stats[i]=text(c,10,23,142,34,i==5 and 14 or 20,i==1 and "accent" or "text")
    end
    local graph=place(CreateFrame("Frame",nil,body),0,67,805,82)
    fill(graph,"control")
    local legend=text(graph,10,3,780,20,12,"textDim")
    local function seek(t)
        if not current then return end
        tab,index,filter,confirm="时间轴",1,1,nil
        for i,e in ipairs(current.events) do
            index=math.ceil(i/9)
            if e[1]>=t then break end
        end
        refresh()
    end
    local bars={}
    for i=1,48 do
        local b=CreateFrame("Button",nil,graph)
        b:SetHeight(54)
        b.bar=b:CreateTexture(nil,"ARTWORK")
        b.bar:SetTexture(skin.tex.white)
        b.bar:SetPoint("BOTTOMLEFT",1,0)
        b.bar:SetPoint("BOTTOMRIGHT",-1,0)
        tint(b.bar,"accent")
        hover(b)
        b:SetScript("OnClick",function(self) seek(self.from) end)
        bars[i]=b
    end
    local function plot(r)
        local n=math.min(360,math.max(1,math.ceil(r.duration/5)))
        local step=math.ceil(n/48)
        local count=math.ceil(n/step)
        local peak=0
        for i,b in ipairs(bars) do
            b:SetShown(i<=count)
            if i<=count then
                local sum=0
                for j=(i-1)*step+1,math.min(n,i*step) do sum=sum+(r.buckets[j] or 0) end
                b.from=(i-1)*step*5
                local untilT=math.min(i*step*5,r.duration)
                b.value=sum/math.max(.1,untilT-b.from)
                peak=math.max(peak,b.value)
                b:SetWidth(784/count)
                b:ClearAllPoints()
                b:SetPoint("BOTTOMLEFT",graph,"BOTTOMLEFT",10+(i-1)*784/count,6)
                b.tip=fmt("%.0f – %.1f 秒   每秒伤害 %s\n点击查看此处施法",b.from,untilT,num(b.value))
            end
        end
        for i=1,count do
            local b=bars[i]
            b.bar:SetHeight(math.max(1,48*b.value/math.max(1,peak)))
            b.bar:SetAlpha(b.value==peak and 1 or .68)
        end
        legend:SetText(fmt("秒伤走势    每段 %d 秒    峰值 %s    ·    点击柱形定位施法时间轴%s",step*5,num(peak),r.longFight and "    仅前 30 分钟" or ""))
    end
    local note=text(body,6,66,798,32,13,"accent")
    local head=place(CreateFrame("Frame",nil,body),0,100,805,24)
    local columns={10,222,382,496,639,803}
    local function cells(frame,h)
        local list={}
        for i=1,5 do
            list[i]=text(frame,columns[i],0,columns[i+1]-columns[i]-5,h,13,h==24 and "textDim" or "text")
        end
        return list
    end
    local headers=cells(head,24)
    local grid={}
    local function click(self)
        local a=self.data
        if a and a.fight then current=a.fight;compare=1;selectTab("总览")
        elseif a and a.target then tab,index,filter,confirm="伤害",1,a.target,nil;refresh()
        elseif a and a.at then seek(a.at) end
    end
    for i=1,10 do
        local b=CreateFrame("Button",nil,body)
        b:SetSize(805,32)
        b.bg=fill(b,"control")
        b.strip=b:CreateTexture(nil,"BORDER")
        b.strip:SetTexture(skin.tex.white)
        b.strip:SetPoint("BOTTOMLEFT")
        b.strip:SetHeight(2)
        tint(b.strip,"accent")
        b.cells=cells(b,32)
        b:SetScript("OnClick",click)
        hover(b)
        grid[i]=b
    end
    local empty=text(body,6,211,790,34,15,"textDim","CENTER")
    local hint=text(body,4,451,800,32,13,"textDim")
    local pages=text(body,631,418,70,30,13,"textDim","CENTER")
    local function move(step)
        if index+step>=1 and index+step<=math.ceil(#rows/per) then index=index+step;refresh() end
    end
    local prev=button(body,552,418,76,"上一页",function() move(-1) end)
    local nextPage=button(body,705,418,100,"下一页",function() move(1) end)
    local help=text(body,4,418,544,30,13,"textDim")
    local settings=place(CreateFrame("Frame",nil,root),0,104,805,474)
    local opts={
        {"enabled","自动记录","仅影响复盘，关闭后停止当前采集，保留历史。"},
        {"boss","首领战","记录整场首领战，最多保存 30 场。"},
        {"wipes","未击杀","保留未击杀的首领战，与击杀记录分别对比。"},
        {"dummy","木桩练习","保存 10 场，适合检查起手、技能覆盖和爆发。"},
        {"pack","副本小怪","保存 10 场，仅分析伤害和施法。"},
        {"world","野外战斗","保存 5 场，默认关闭。竞技场和战场不记录。"},
        {"minimum","最短时长","点击切换过滤时长，仅对非首领战生效。"},
    }
    for i,a in ipairs(opts) do
        local y=(i-1)*53
        text(settings,10,y,146,34,15):SetText(a[2])
        text(settings,157,y,526,34,13,"textDim"):SetText(a[3])
        a.b=button(settings,687,y,104,"",function()
            local o=R.db.options
            if a[1]=="minimum" then
                o.minimum=({[5]=10,[10]=15,[15]=30,[30]=60,[60]=5})[o.minimum] or 10
            elseif a[1]=="enabled" then R.Enable(not o.enabled)
            else o[a[1]]=not o[a[1]] end
            refresh()
        end)
    end
    text(settings,10,385,785,27,14,"accent"):SetText("记录仅保存在当前角色，无需开启 /combatlog。")
    text(settings,10,416,785,27,13,"textDim"):SetText("使用游戏内战斗事件。可关闭输出助手手动练习，战斗结束后再查看。")
    refresh=function()
        if not R.db then return end
        local h=R.db.history
        if R.newest or not current then current=h[1];index,compare,confirm,filter=1,1,nil,1;R.newest=nil end
        local r=current
        local history=tab=="历史"
        local config=tab=="设置"
        local show=r~=nil and not config and not history
        local refs=r and R.Comparisons(r) or {}
        if compare>#refs then compare=1 end
        other=refs[compare]
        local descText=not R.db.options.enabled and "记录已关闭" or R.recording and "正在记录本场" or "自动记录已开启"
        title:SetText(config and "记录偏好" or history and "本角色的战斗记录" or r and r.title or "个人战斗复盘")
        desc:SetText(descText.."    ·    "..(show and fmt("%s    %s    %s    %.1f 秒    %s%s",r.label,R.labels[r.kind],r.result,r.duration,
            date("%m/%d %H:%M",r.time),r.partial and "    片段" or "") or #h.." 场已保存"))
        for i,key in ipairs(tabs) do state(nav[i],key,tab==key) end
        selector:SetShown(not config and (r~=nil or history))
        state(selector,history and (R.labels[filters[filter]] or "全部战斗").."  ·  切换"
            or tab=="时间轴" and (filter==1 and "全部施法  ·  切换" or "关键事件  ·  切换")
            or tab=="伤害" and type(filter)=="table" and "返回全部目标"
            or tab=="对比" and (other and date("参照 %m/%d %H:%M",other.time) or "暂无参照场") or "回到最近一场")
        selector.tip=tab=="对比" and "点击轮换同条件的参照场" or nil
        copy:SetShown(show);remove:SetShown(show)
        state(remove,confirm and "确认删除" or "删除本场",confirm~=nil)
        settings:SetShown(config);body:SetShown(not config)
        if config then
            for _,a in ipairs(opts) do
                local value=R.db.options[a[1]]
                state(a.b,a[1]=="minimum" and value.." 秒" or value and "已开启" or "已关闭",value==true)
            end
            return
        end
        if show then
            local values={num(r.total/r.duration),num(r.total),fmt("%.1f%%",100*r.pet/r.total),fmt("%.1f",60*r.casts/r.duration),R.Grade(r)}
            for i,s in ipairs(stats) do s:SetText(values[i]) end
        end
        for _,s in ipairs(stats) do s:GetParent():SetShown(show) end
        local overview=show and tab=="总览"
        graph:SetShown(overview)
        if overview then plot(r) end
        rows=R.Describe(tab,r,other,history and filters[filter] or tab=="伤害" and filter or (tab=="时间轴" and filter==2))
        local y=not show and 4 or overview and 184 or rows.note and 100 or 70
        note:ClearAllPoints();note:SetPoint("TOPLEFT",5,overview and -151 or -66)
        note:SetText(rows.note or "")
        head:ClearAllPoints();head:SetPoint("TOPLEFT",0,-y)
        for i,s in ipairs(headers) do s:SetText(rows.headers[i] or "") end
        per=not show and 10 or overview and 6 or rows.note and 8 or 9
        local last=math.max(1,math.ceil(#rows/per))
        index=math.min(index,last)
        for i,b in ipairs(grid) do
            local a=rows[(index-1)*per+i]
            b:SetShown(a~=nil and i<=per)
            if a and i<=per then
                b:ClearAllPoints();b:SetPoint("TOPLEFT",0,-y-25-(i-1)*34)
                b.data=a
                b.tone=a.fight==r and r and "panelHi" or i%2==0 and "panel" or "control"
                tint(b.bg,b.tone)
                b.strip:SetShown(a.ratio~=nil)
                if a.ratio then b.strip:SetWidth(math.max(1,804*a.ratio)) end
                b.cells[1]:SetWidth(a.wide and 786 or columns[2]-15)
                tint(b.cells[1],(a.emphasis or a.at) and "accent" or "text","text")
                for j,s in ipairs(b.cells) do s:SetText(a[j] or "") end
                b.tip=a.tip or (a.at and "点击查看对应时间轴") or a[1]
            end
        end
        pages:SetShown(last>1);prev:SetShown(last>1);nextPage:SetShown(last>1)
        pages:SetText(index.." / "..last)
        help:SetText(tab=="评价" and "悬停查看分项算法。仅供个人练习参考。" or tab=="对比" and "点击右上角参照时间可切换战斗。"
            or history and "点击一行打开战报。" or tab=="总览" and "点击目标查看伤害构成。"
            or tab=="建议" and "点击高亮建议定位到对应的施法时间。" or tab=="手法" and "点击效果查看最长中断，点击关键技能查看首次施法。" or "")
        hint:SetText(rows.hint)
        empty:SetText(#rows>0 and "" or not r and "打完首领战或练习木桩后，在这里查看第一份战报。"
            or tab=="对比" and "尚无符合条件的参照场" or history and "当前分类没有记录" or "本场未观测到相关事件")
    end
    parent.reviewRefresh=refresh
    parent:HookScript("OnHide",function() confirm=nil end)
    R.Refresh=function() if parent:IsVisible() then refresh() end end
    refresh()
end

function R.Show()
    if not window then
        window=panel("LiuyueChronoReviewWindow",840,640)
        window.title:SetText("小六月 · DPS 复盘")
        local canvas=CreateFrame("Frame",nil,window)
        canvas:SetSize(808,590)
        canvas:SetPoint("TOP",0,-36)
        window:SetScript("OnHide",function() if dialog then dialog:Hide() end end)
        build(canvas)
    end
    if UIParent and UIParent.GetWidth and UIParent.GetHeight then
        window:SetScale(math.min(1,UIParent:GetWidth()/870,UIParent:GetHeight()/670))
    end
    window:Show()
    R.Refresh()
end
