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
    if not action then return "等待" end
    if labels[action] then return labels[action] end
    if items[action] then return equipment(items[action]) end
    local rotation = L.Rotations[plan]
    local qualifier
    for _,a in ipairs(rotation and rotation.ActionEntries or {}) do
        if a[1] == action and type(a[3]) == "string" then
            if a[2] == "item" then return a[3] end
            if L.TargetPolicy and L.TargetPolicy:ChangesEnemyTarget(a) then return "请检查目标" end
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
        action = L.APL:GetNextSpell()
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
        if p then
            body:SetText(display(invoke(p),1800))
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
    window.title:SetText("小六月 · 时光    1.2.0")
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
            L:Print(lastProblem or ("v1.2.0 · "..tostring(current.plan)))
            for id,why in pairs(faults) do L:Print(id.." "..why) end
        else window:SetShown(not window:IsShown()) end
    end
end)
