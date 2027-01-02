-- SPDX-License-Identifier: GPL-3.0-only
-- 提示层。旧方案的动作表只用于解析名称和图标，不向游戏提交动作。
local _, L = ...
local API = { version = 1 }
_G.LiuyueChronoAPI = API
local providers, panels, listeners, ids, faults = {}, {}, {}, {}, {}
local current = {}
local target, initial, startTime, lastHealth
function L:GetDeathPredictTime()
    local name=UnitName("target")
    local guid=UnitGUID("target")
    local hp=UnitHealth("target")
    if self.currentEncounterID==1192 or name=="哈尔拉兹" or name=="山猫之灵" or
       not guid or not hp or hp<=0 or not UnitAffectingCombat("player") then
        target=nil
        return 0
    end
    if target~=guid or hp>lastHealth*1.05 then
        target,initial,startTime=guid,hp,GetTime()
    end
    lastHealth=hp
    local dt=GetTime()-startTime
    if dt<3 or hp>=initial then return 0 end
    return hp*dt/(initial-hp)
end
local function copy()
    local result = {}
    for k,v in pairs(current) do result[k] = v end
    return result
end
function API.Snapshot() return copy() end
local function register(list, id, fn)
    if type(id) ~= "string" or #id > 64 or not id:match("^[a-z][a-z0-9_]*$") or type(fn) ~= "function" then
        return nil, "invalid"
    end
    if ids[id] then return nil, "duplicate" end
    ids[id] = true
    list[#list+1] = {id=id, fn=fn}
    return true
end
function API.RegisterHint(id, fn) return register(providers, id, fn) end
function API.Subscribe(id, fn) return register(listeners, id, fn) end
function API.RegisterPanel(id, title, fn)
    if type(title) ~= "string" or title == "" or #title > 54 then return nil,"invalid" end
    local ok, why = register(panels, id, fn)
    if ok then panels[#panels].title = title end
    return ok,why
end
local function invoke(entry)
    if faults[entry.id] then return end
    local ok, result = pcall(entry.fn, copy())
    if ok then return result end
    faults[entry.id] = tostring(result)
end
local function display(value, limit)
    if type(value) ~= "string" or #value > limit then return "" end
    return (value:gsub("|","||"))
end

local items = { [13]=13,[14]=14,[-112]=10,[-117]=11,[-118]=12 }
local labels = {
    [-113]="工程炸弹", [-116]="萨隆邪铁炸弹", [-114]="种族技能", [-115]="治疗石",
    [-205]="速度药水", [-219]="狂野魔法药水", [-221]="不灭药水", [-222]="狂野魔精药水",
    [6603]="等待技能", [-761]="等待"
}
local function equipment(slot)
    if not slot then return end
    local id = GetInventoryItemID("player",slot)
    return (id and GetItemInfo(id)) or ("装备栏 "..slot), GetInventoryItemTexture("player",slot)
end
local function describe(plan, action)
    local prep=L.Preparation and L.Preparation.bySeat[action]
    if prep then return prep.displayLabel,prep.prepItem and GetItemIcon and GetItemIcon(prep.prepItem) or (prep.displaySpell and GetSpellTexture(prep.displaySpell)) end
    if action==-761 and not UnitAffectingCombat("player") then return "" end
    if not action then return "等待" end
    if (action==-114 or action==9300001) and (plan=="beast_mastery" or plan=="marksmanship" or plan=="survival") then
        local id,name=L.Hunter.RacialSpell()
        if id then return name,GetSpellTexture(id) end
        return "等待"
    end
    if labels[action] then return labels[action] end
    local rotation = L.Rotations[plan]
    if rotation and rotation.GroupActions and type(action)=="number" and action<=-9101 and action>=-9144 then
        local i=-9100-action
        local unit=i<=40 and "raid"..i or "party"..(i-40)
        return "误导 · "..(UnitName(unit) or unit),GetSpellTexture(34477)
    end
    if rotation and ((L.MageMechanics and L.MageMechanics.IsAction(action))
        or (L.RaidMechanics and L.RaidMechanics.Protected(action))) then
        for _,a in ipairs(rotation.ActionEntries) do
            if a[1]==action and a.hint then return a.hint,a[4] end
        end
    end
    -- 治疗动作编号也可能是 13 / 14，先按治疗方案识别，避免误报饰品。
    if rotation and rotation.meta and rotation.meta.healer then
        local a = rotation.ActionEntries and rotation.ActionEntries[action]
        if not a or a[1]~=action then
            for _,v in ipairs(rotation.ActionEntries or {}) do if v[1]==action then a=v; break end end
        end
        if not a and plan=="discipline" and rotation.GroupActions then
            a=rotation.GroupActions[action-3600+1]
        end
        if a and a[1] == action then
            if a[3] == "/stopmacro" then return "等待" end
            if not a.hint and (plan=="resto_shaman" or plan=="holy_paladin") then
                local target=a[3]:match("@(%w+)")
                local name=a[3]:match("/cast%s+([^\n]+)")
                if target and name then
                    local who=UnitIsUnit(target,"player") and "自己" or UnitName(target)
                    return (name:gsub("%b[]%s*","")).." · "..(who or target),a[4]
                end
            end
            if a.hint then
                local who = UnitIsUnit(a.unit,"player") and "自己" or UnitName(a.unit)
                return a.hint.." · "..(who or "当前目标"), a[4]
            end
        end
    elseif items[action] then return equipment(items[action]) end
    local qualifier
    for _,a in ipairs(rotation and rotation.ActionEntries or {}) do
        if a[1] == action and type(a[3]) == "string" then
            if a[2] == "item" then return a[3] end
            if L.TargetPolicy and L.TargetPolicy:ChangesEnemyTarget(a) then return "请检查目标" end
            if rotation.meta.class=="HUNTER" and a.displayLabel then return a.displayLabel,a[4] end
            local text = a[3]:gsub("@NL@", "\n")
            if a[2] == "macro" then text = L.RotationSkills.FilterEquipmentAndRace(text) end
            local best, icon
            for line in text:gmatch("[^\n\r]+") do
                local cmd = line:match("^%s*/cast%s+(.+)") or line:match("^%s*/use%s+(.+)")
                if a[2]=="spell" then cmd = line end
                if cmd then
                    local name = cmd:gsub("%b[]",""):match("^%s*!?([^;]+)")
                    if name then
                        if tonumber(name) and tonumber(name) <= 19 then
                            if not best then best,icon = equipment(tonumber(name)) end
                        else
                            local spell,_,image = GetSpellInfo(name)
                            if cmd:find("@focus",1,true) then qualifier="焦点 · "
                            elseif cmd:find("@mouseover",1,true) then qualifier="指向 · " end
                            if spell or not best then
                                best, icon = spell or name,image
                                if spell then break end
                            end
                        end
                    end
                end
            end
            if best then return (qualifier or "")..best, icon end
        end
    end
    if type(action)=="number" and action>0 then
        local name,_,image = GetSpellInfo(action)
        if name then return name,image end
    end
    if type(action)=="number" and action<0 then return "请检查目标或技能" end
    return "查看技能状态"
end

local window, hud, icon, skill, note, body, planButton, modeButton, enabledButton, pageButton
local page, elapsed, lastProblem = 0, 0
local rescuePanel
local function buildRescuePanel(rot)
    local panel = CreateFrame("Frame",nil,window)
    panel:SetPoint("BOTTOMLEFT",18,18)
    panel:SetSize(484,60)
    local opts = rot.GetOptions()
    local function control(key,caption,x,y,width)
        local o = opts[key]
        local button = AzeUI:Button(panel,"","normal",width,26)
        button:SetPoint("TOPLEFT",x,y)
        button:RegisterForClicks("LeftButtonUp","RightButtonUp")
        local function update()
            local value = o.get()
            button:SetText(caption.." · "..(o.values and o.values[value] or value.."%"))
        end
        button:SetScript("OnClick",function(_,which)
            if L.Registry.ResolveActivePlan() ~= "resto_druid" then return end
            local delta = which == "RightButton" and -1 or 1
            local lo, hi = o.min or 1, o.max or #o.values
            local value = o.get() + delta * (o.step or 1)
            o.set(nil,value > hi and lo or value < lo and hi or value)
            update()
        end)
        update()
    end
    if L.Preparation then
        local toggle=AzeUI:Button(panel,"","normal",133,26)
        toggle:SetPoint("TOPLEFT",351,0)
        local function update()
            toggle:SetText("脱战准备 · "..(L:GetSpecConfig("prepCheck")==false and "关" or "开"))
        end
        toggle:SetScript("OnClick",function()
            if L.Registry.ResolveActivePlan()~="resto_druid" then return end
            L:SetSpecConfig("prepCheck",L:GetSpecConfig("prepCheck")==false)
            L.Preparation:Reset()
            update()
        end)
        update()
    end
    control("nsMode","自然迅捷",0,0,202)
    control("nsPercent","血线",210,0,133)
    control("innervateMode","激活",0,-34,202)
    control("innervateManaPct","自身蓝量",210,-34,133)
    control("innervateAllyPct","队友蓝量",351,-34,133)
    return panel
end
local raidPanel
local function buildRaidPanel()
    local panel = CreateFrame("Frame",nil,window)
    panel:SetPoint("BOTTOMLEFT",18,14)
    panel:SetSize(484,130)
    local buttons,entries,active,group={},{},nil,1
    local function draw()
        local pages=math.ceil(#entries/6)
        for i,b in ipairs(buttons) do
            local o=entries[(group-1)*6+i]
            b:SetShown(o~=nil)
            if o then
                local v=o.get()
                b:SetText(o.name.." · "..(o.values and o.values[v] or (v and "开" or "关")))
            end
        end
        panel.nextPage:SetText(((active=="holy_paladin" or active=="resto_shaman" or active=="discipline") and "治疗设置    " or (active=="enhancement" or active=="arms_warrior" or active=="frost_mage" or active:find("^frost_dk")) and "专精与首领设置    " or "首领机制与保命    ")..group.." / "..pages.."    ›")
    end
    for i=1,6 do
        local b=AzeUI:Button(panel,"","normal",238,26)
        b:SetPoint("TOPLEFT",((i-1)%2)*246,-math.floor((i-1)/2)*33)
        b:RegisterForClicks("LeftButtonUp","RightButtonUp")
        b:SetScript("OnClick",function(_,which)
            if L.Registry.ResolveActivePlan()~=active then return end
            local o=entries[(group-1)*6+i]
            if not o then return end
            if o.values then
                o.set(nil,(o.get()-1+(which=="RightButton" and -1 or 1))%#o.values+1)
            else o.set(nil,not o.get()) end
            draw()
        end)
        buttons[i]=b
    end
    panel.nextPage=AzeUI:Button(panel,"","normal",484,26)
    panel.nextPage:SetPoint("TOPLEFT",0,-99)
    panel.nextPage:RegisterForClicks("LeftButtonUp","RightButtonUp")
    panel.nextPage:SetScript("OnClick",function(_,which)
        group=(group-1+(which=="RightButton" and -1 or 1))%math.ceil(#entries/6)+1
        draw()
    end)
    function panel:Load(plan,rot)
        if active==plan then return end
        active,group,entries=plan,1,{}
        local opts=rot.GetOptions and rot.GetOptions() or {}
        if plan=="holy_paladin" or plan=="resto_shaman" then
            local keys=plan=="holy_paladin" and {
                "autoBeaconFocus","autoSacredShield","enableFlash","preCast","useHolyShock","shockMode",
                "emergencyPct","directBeacon","beaconEarly","sacredEarly","judgementTiming","pullBeacon","pullSacred","useManaRestore"
            } or {"autoWaterShield","pullWater","enableEarthShield","preferChain","autoTotems","useManaTide",
                "manaTidePct","useManaTotem","manaTotemPct","useSwiftChain","swiftPercent","useTidalForce"}
            for _,key in ipairs({"healIntensity","healBurst","burstHealPct","partyHurtCount","raidHurtCount"}) do keys[#keys+1]=key end
            for _,key in ipairs(keys) do
                local opt=opts[key]
                if key=="autoBeaconFocus" or key=="autoSacredShield" or key=="enableEarthShield" then
                    local ids={1,2,3,8,7}
                    entries[#entries+1]={name=opt.name,values={"自动","自己","手动后续","指定队友","关闭"},
                        get=function()
                            for i,mode in ipairs(ids) do if mode==opt.get() then return i end end
                            return 1
                        end,
                        set=function(_,v)
                            if ids[v]==8 and not UnitIsFriend("player","target") then v=opt.get()==7 and 3 or 5 end
                            opt.set(nil,ids[v])
                        end}
                elseif opt.type=="range" then
                    local values={}
                    for v=opt.min,opt.max,opt.step do values[#values+1]=tostring(v) end
                    entries[#entries+1]={name=opt.name,values=values,
                        get=function() return 1+math.floor((opt.get()-opt.min)/opt.step+0.5) end,
                        set=function(_,v) opt.set(nil,opt.min+(v-1)*opt.step) end}
                else entries[#entries+1]=opt end
            end
        elseif plan=="elemental" then
            for _,key in ipairs({"autoTotems","autoBurst","useFireElemental","autoVolcano",
                "volcanoPlacement","volcanoTiming","useElementalMastery","protectMasteryHaste",
                "elementalRing","autoThunderstorm","stormMana","autoWaterShield","flameImbue",
                "shieldPull","totemPull","boltPull","recallAfterFight","hexCharmed","smartChainLightning","chainMinimum",
                "sunwellSingleChain","earthSingleChain","enableFlameShock","multidotFlameShock"}) do
                entries[#entries+1]=opts[key]
            end
        elseif plan=="enhancement" or plan=="arms_warrior" or plan=="frost_mage" then
            local keys=plan=="enhancement" and {"enhCallMode","enhMagmaMode","enhMagmaLife","enableFireNova","enhNovaMana","useFireElemental","recallAfterFight"}
                or plan=="arms_warrior" and {"armsThunder","armsThunderCount","heroicFloor","heroicLustFloor","armsSlamCap","armsPauseQueued"}
                or {"autoMirror","mirrorTiming"}
            for _,key in ipairs(keys) do
                local opt=opts[key]
                if opt.type=="range" then
                    local values={}
                    for n=opt.min,opt.max,opt.step do values[#values+1]=tostring(n) end
                    entries[#entries+1]={name=opt.name,values=values,
                        get=function() return 1+math.floor((opt.get()-opt.min)/opt.step+.5) end,
                        set=function(_,v) opt.set(nil,opt.min+(v-1)*opt.step) end}
                else entries[#entries+1]=opt end
            end
        elseif opts.autoTotems then entries[#entries+1]=opts.autoTotems end
        for _,row in ipairs(rot.mageSettings or {}) do entries[#entries+1]=opts[row[1]] end
        for _,row in ipairs(rot.raidSettings or {}) do entries[#entries+1]=opts[row[1]] end
        if rot.meta.class=="MAGE" or rot.meta.class=="HUNTER" then
        local modes={"none","target","any"}
        entries[#entries+1]={name="公共 OT 检测",values={"关","当前目标","周围敌人"},
            get=function()
                local mode=L.V2:Config().survive.otMode
                return mode=="target" and 2 or mode=="any" and 3 or 1
            end,
            set=function(_,value) L.V2:Config().survive.otMode=modes[value] end}
        end
        if plan=="fire_mage" then entries[#entries+1]=opts.autoSpellsteal end
        local function choice(key,labels,keys,default)
            local o=opts[key]
            if not o then return end
            entries[#entries+1]={name=o.name,values=labels,get=function()
                for i,value in ipairs(keys) do if o.get()==value then return i end end
                return default
            end,set=function(_,v) o.set(nil,keys[v]) end}
        end
        if plan:find("^frost_dk") then
            choice("pestilenceMode",{"续病与扩散","仅主目标续病","关闭"},{"auto","refresh","off"},1)
        elseif plan=="discipline" then
            for _,key in ipairs({"priorityShield","shieldPercent","useShadowfiend","fiendManaPct",
                "enablePrayer","prayerCount","prayerPercent","innerFocusMode","enableBinding",
                "bindingSelfPercent","bindingTargetPercent"}) do
                local o=opts[key]
                if o and o.type=="range" then
                    local values,keys={},{}
                    for n=o.min,o.max,o.step do
                        values[#values+1],keys[#keys+1]=tostring(n),n
                    end
                    choice(key,values,keys,1)
                elseif o then entries[#entries+1]=o end
            end
        end
        if rot.meta.class=="HUNTER" then
            choice("bmVolleyMode",{"关","指向","鼠标","手动"},{"off","hover","cursor","manual"},1)
            choice("hunterVolleyCount",{"3","4","5","6","7"},{3,4,5,6,7},2)
            choice("hunterOocMana",{"关","30","50","60","70","80","90"},{0,30,50,60,70,80,90},1)
            choice("bmHawkLead",{"动态","2","3","4","5"},{0,2,3,4,5},1)
            choice("hunterViperEnter",{"5","8","10","12","15","22"},{5,8,10,12,15,22},6)
            choice("hunterViperExit",{"30","35","40","45","55","65"},{30,35,40,45,55,65},5)

            entries[#entries+1]={name="种族技能",values={"随爆发","冷却即用","手动"},
                get=function()
                    local mode=L.Hunter.RacialMode()
                    return not mode and 3 or mode=="cd" and 2 or 1
                end,
                set=function(_,v)
                    L:SetConfig("auxRacial",v~=3)
                    if v~=3 then
                        L:SetConfig("auxRacialMode",v==2 and "cd" or "burst")
                        if L.Racial then L.Racial.CFG().mode="smart" end
                    end
                end}
            if plan=="beast_mastery" then
                for _,key in ipairs({"autoBossBurst","autoRacialBurst","enableSmartAspect","autoDragonhawk","bmPrepull","bmPetAssist","bmPassiveOOC","wildCallMode"}) do
                    entries[#entries+1]=opts[key]
                end
            else
                for _,key in ipairs({"enableAutoBurst","enableAutoViper","hunterDance"}) do entries[#entries+1]=opts[key] end
            end
            choice("hunterMisdirectionTarget",{"自动","焦点","坦克","宠物"},{"auto","focus","tank","pet"},1)
            if plan=="survival" then choice("hunterAimedMode",{"自动","优先瞄准","只用多重","仅移动瞄准","仅站定瞄准"},{"always","prefer","off","moving","stationary"},1) end
        end
        if L.Preparation then
            for _,row in ipairs(L.Preparation:Options(plan)) do
                local r=row
                local labels={}
                for i,k in ipairs(r.order or {}) do labels[i]=r.values[k] end
                entries[#entries+1]={name=r.text,values=r.order and labels or nil,
                    get=function()
                        if not r.order then return r.get() end
                        for i,k in ipairs(r.order) do if k==r.get() then return i end end
                        return 1
                    end,
                    set=function(_,v) r.set(r.order and r.order[v] or v) end}
            end
        end
        draw()
    end
    return panel
end
local function refresh()
    local _, class = UnitClass("player")
    local plan = L.Registry.ResolveActivePlan()
    local action, label, image
    if not L:GetConfig("enabled") then
        label = "提示已暂停"
    elseif not L.Rotations[plan] or L.Registry.GetPlanClass(plan) ~= class then
        label = "请选择专精"
    else
        L._lastAPLError=nil
        if L.Preparation then L.Preparation:RefreshBagActions() end
        action = L.APL:GetNextSpell()
        if L.Preparation then
            local a=L.Preparation.bySeat[action]
            L.Preparation.last=a and a.displayLabel or nil
        end
        if L._lastAPLError then error(L._lastAPLError) end
        label,image = describe(plan,action)
    end
    local max = UnitHealthMax("player") or 0
    local hp = max>0 and math.floor(100*UnitHealth("player")/max) or 0
    local previous = current
    current = {class=class,plan=plan,action=action,label=label,health=hp,
        combat=not not UnitAffectingCombat("player"),encounter=L.currentEncounterID or 0,
        mode=L:GetAOEMode(),enabled=not not L:GetConfig("enabled")}
    local changed = false
    for k,v in pairs(current) do if previous[k] ~= v then changed=true break end end
    if previous.action ~= action then changed=true end
    if changed then
        for i=1,#listeners do invoke(listeners[i]) end
    end
    if hud:IsShown() then
        icon:SetTexture(image or 134400)
        skill:SetText(label)
        local message = ""
        for i=1,#providers do
            message = display(invoke(providers[i]),120)
            if message ~= "" then break end
        end
        note:SetText(message)
    end
    if window:IsShown() then
        local rot=L.Rotations[plan]
        local name=rot and (rot.meta.planLabel or rot.meta.label) or plan
        planButton:SetText((L:GetManualPlan() and "手选 · " or "自动 · ")..tostring(name))
        modeButton:SetText(({smart="智能",aoe="群体",single="单体"})[current.mode])
        enabledButton:SetText(current.enabled and "暂停提示" or "启用提示")
        local p=panels[page]
        pageButton:SetText(p and p.title or "概览")
        local rescue = not p and plan == "resto_druid" and class == "DRUID" and rot ~= nil
        local raid = not p and rot and rot.meta.class==class and not rescue and (L.Preparation or rot.mageSettings~=nil or rot.raidSettings~=nil or plan=="resto_shaman" or plan=="holy_paladin")
        if raid then
            if not raidPanel then raidPanel=buildRaidPanel() end
            raidPanel:Load(plan,rot)
        end
        if raidPanel then raidPanel:SetShown(not not raid) end
        if rescue and not rescuePanel then rescuePanel = buildRescuePanel(rot) end
        if rescuePanel then rescuePanel:SetShown(rescue) end
        if p then
            body:SetText(display(invoke(p),1800))
        elseif raid and (plan=="holy_paladin" or plan=="resto_shaman") then
            body:SetText("当前建议    "..label.."\n\n左键切换，右键反向调整。指定队友前请先选中对方。\n仅提示下一步操作，需手动选择目标和施法。")
        elseif raid then
            body:SetText("当前建议    "..label.."\n\n左键切换，右键反向调整。团本设置按专精保存，OT 检测全职业共用。\n只提示操作，请手动施法。")
        elseif rescue then
            body:SetText("当前建议    "..label.."\n\n自然迅捷配合治疗之触，按预计血量选择急救目标。\n激活只在战斗中提示，队友需由你选中。\n请手动选择目标并施法。\n\n左键切换或增加 5%，右键反向调整。")
        else
            local names={}
            for id in pairs(faults) do names[#names+1]=id end
            body:SetText("当前建议    "..label.."\n\n单击上方专精切换方案，末项后恢复自动识别。\n单击右侧页签切换扩展，拖动提示栏可调整位置。\n\n已加载    "..#providers.." 条提示    "..#panels.." 个面板    "..#listeners.." 个订阅\n\n"..(#names>0 and "已暂停异常扩展    "..table.concat(names,", ") or "技能、目标与装备由玩家手动操作。"))
        end
    end
end
local function tick(_,dt)
    elapsed=elapsed+dt
    if elapsed < 0.16 then return end
    elapsed=0
    if not window:IsShown() and not hud:IsShown() and #listeners==0 then return end
    local ok,why=pcall(refresh)
    if not ok then
        lastProblem=tostring(why)
        skill:SetText("暂无建议")
        note:SetText("/lyc status 查看原因")
        icon:SetTexture(134400)
    else lastProblem=nil end
end
local function label(parent,x,y,w,h)
    local text=parent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    text:SetPoint("TOPLEFT",x,y)
    text:SetSize(w,h)
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")
    return text
end
local function build()
    window=AzeUI:Panel("LiuyueChronoWindow",520,340)
    window.title:SetText("小六月 · 时光    1.2.7")
    window:SetClampedToScreen(true)
    local function button(x,w,cb)
        local b=AzeUI:Button(window,"","normal",w,26)
        b:SetPoint("TOPLEFT",x,-42)
        b:SetScript("OnClick",cb)
        return b
    end
    planButton=button(14,160,function()
        local plans=L.Registry.ClassPlans(select(2,UnitClass("player")))
        local now=L:GetManualPlan()
        local idx=1
        for i,p in ipairs(plans) do if p.id==now then idx=i+1 end end
        L:SetManualPlan(plans[idx] and plans[idx].id or nil)
    end)
    modeButton=button(180,76,function() L.pressMode=(L.pressMode or 1)%3+1 end)
    enabledButton=button(262,100,function()
        L:SetConfig("enabled",not L:GetConfig("enabled"))
        hud:SetShown(L:GetConfig("enabled"))
    end)
    pageButton=button(368,138,function() page=(page+1)%(#panels+1) end)
    body=label(window,19,-89,478,235)
    window:Hide()
    hud=CreateFrame("Frame",nil,UIParent)
    hud:SetSize(284,54)
    local pos=LiuyueChronoCommunityCharDB.anchor
    hud:SetPoint("CENTER",UIParent,"CENTER",pos and pos.x or 0,pos and pos.y or -134)
    hud:EnableMouse(true)
    hud:SetMovable(true)
    hud:SetClampedToScreen(true)
    hud:RegisterForDrag("LeftButton")
    hud:SetScript("OnDragStart",hud.StartMoving)
    hud:SetScript("OnDragStop",function(f)
        f:StopMovingOrSizing()
        local x,y=f:GetCenter()
        local u,v=UIParent:GetCenter()
        LiuyueChronoCommunityCharDB.anchor={x=x-u,y=y-v}
    end)
    local bg=hud:CreateTexture(nil,"BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(.025,.04,.075,.86)
    icon=hud:CreateTexture(nil,"ARTWORK")
    icon:SetPoint("TOPLEFT",6,-6)
    icon:SetSize(42,42)
    skill=label(hud,58,-9,220,18)
    note=label(hud,58,-30,220,19)
    note:SetTextColor(1,.83,.38)
    hud:SetShown(L:GetConfig("enabled"))
    local driver=CreateFrame("Frame")
    driver:SetScript("OnUpdate",tick)
end
L:RegisterEvent("ADDON_LOADED",function(name)
    if name~="LiuyueChrono" then return end
    LiuyueChronoCommunityCharDB=LiuyueChronoCommunityCharDB or {}
    L:InitConfig()
end)
L:RegisterEvent("PLAYER_LOGIN",function()
    L:CheckTalents()
    build()
    SLASH_LIUYUECHRONO1="/lyc"
    SlashCmdList.LIUYUECHRONO=function(msg)
        if msg=="status" then
            L:Print(lastProblem or ("v1.2.7 · "..tostring(current.plan)))
            for id,why in pairs(faults) do L:Print(id.." "..why) end
        else window:SetShown(not window:IsShown()) end
    end
end)
