-- 目标策略。根据本项目首领与单位规则、角色设定判断目标用途。
-- 旧版外部黑名单和冲锋表未分发。对应字段保留为可选接口。
-- API：
--   P:Of(name)              返回 flags 表 { aoe=false, dot=false, burst=false, charge=false, boss=true }
--   P:ShouldDot(name)       是否值得上 DOT
--   P:ShouldBurst(name)     是否值得开爆发
--   P:CountsForAoe(name)    是否计入 AOE 目标数
--   P:CanCharge(name)       是否可以冲锋/拦截
--   P:IsBoss(name)
--   P:Diagnose()            /lyc policy
--
-- 语义说明（重要）：
--   · 「不 AOE」≠「不能打」——这些单位照常可以用单体技能输出，只是不要切 AOE 循环/不要把
--     它们算进"几个目标"（蛛网、图腾、分身、碎石这类）。
--   · 「不上 DOT」通常是短命召唤物/无效单位，挂 DOT 是纯浪费，但单体直伤照打。
--   · 「不爆发」= 这类单位不值得交长 CD（列表 = DOT 黑名单 ∪ 不计数名单），
--     目标若是它们，V2 爆发门控会拦下。
-- ============================================================
local _, LiuyueChrono = ...

local P = {}
LiuyueChrono.TargetPolicy = P

P.meta = { source = "LiuyueChrono" }

local function BL()
    return LiuyueChrono.Blacklists
end

local function Charge()
    return LiuyueChrono.ChargeRules
end

-- BOSS 名单（BossStrats 的 name/aliases，惰性构建）
local bossSet
local function BossNameSet()
    if bossSet then return bossSet end
    bossSet = {}
    local V2 = LiuyueChrono.V2
    if V2 and V2.Enemies and V2.Enemies.GetBossNameSet then
        bossSet = V2.Enemies.GetBossNameSet() or {}
    end
    return bossSet
end

-- ============================================================
-- 用户自定义名单（SavedVariables：LiuyueChronoCommunityDB.targetPolicy）
--   [名字] = { dot = false, aoe = false, burst = false, charge = false }
-- ============================================================
function P:UserDB()
    if not LiuyueChronoCommunityDB then LiuyueChronoCommunityDB = {} end
    if type(LiuyueChronoCommunityDB.targetPolicy) ~= "table" then LiuyueChronoCommunityDB.targetPolicy = {} end
    return LiuyueChronoCommunityDB.targetPolicy
end

-- kind: "dot" / "aoe" / "burst" / "charge" / "all"（默认 all）
local function InvalidateBurstTarget()
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst then burst:Invalidate() end
end

function P:AddUser(name, kind)
    if type(name) ~= "string" or name == "" then return false, "名字为空" end
    local db = self:UserDB()
    local e = db[name] or {}
    kind = (kind or "all"):lower()
    if kind == "all" then
        e.dot, e.aoe, e.burst = false, false, false
    elseif kind == "dot" then
        e.dot = false
    elseif kind == "aoe" then
        e.aoe = false
    elseif kind == "burst" then
        e.burst = false
    elseif kind == "charge" then
        e.charge = false
    else
        return false, "未知类型：" .. tostring(kind)
    end
    db[name] = e
    InvalidateBurstTarget()
    return true
end

function P:DelUser(name)
    local db = self:UserDB()
    if db[name] then
        db[name] = nil
        InvalidateBurstTarget()
        return true
    end
    return false
end

function P:ListUser()
    local out = {}
    for nm, e in pairs(self:UserDB()) do
        local tags = {}
        if e.dot == false then tags[#tags + 1] = "DOT" end
        if e.aoe == false then tags[#tags + 1] = "AOE" end
        if e.burst == false then tags[#tags + 1] = "爆发" end
        if e.charge == false then tags[#tags + 1] = "冲锋" end
        out[#out + 1] = string.format("%s（%s）", nm, #tags > 0 and table.concat(tags, "/") or "空")
    end
    table.sort(out)
    return out
end

function P:ResetUser()
    LiuyueChronoCommunityDB.targetPolicy = {}
    InvalidateBurstTarget()
end

-- 返回某目标的策略表；未知目标返回 nil
function P:Of(name)
    if type(name) ~= "string" or name == "" then return nil end
    local bl = BL()
    local flags = {}
    local known = false

    if bl then
        if bl.aoeIgnore and bl.aoeIgnore[name] then flags.aoe = false; known = true end
        if bl.aoeIgnoreWCL and bl.aoeIgnoreWCL[name] then flags.aoe = false; known = true end
        if bl.dotIgnore and bl.dotIgnore[name] then flags.dot = false; known = true end
        if bl.dotIgnoreWCL and bl.dotIgnoreWCL[name] then flags.dot = false; known = true end
    end

    local cr = Charge()
    if cr and cr.targetNames and cr.targetNames[name] then
        flags.charge = false
        known = true
    end

    local bs = BossNameSet()
    if bs and bs[name] then flags.boss = true; known = true end

    -- 用户自定义层（最高优先级，/lyc policy add 维护）
    local u = self:UserDB()[name]
    if type(u) == "table" then
        if u.dot == false then flags.dot = false end
        if u.aoe == false then flags.aoe = false end
        if u.charge == false then flags.charge = false end
        if u.boss == true then flags.boss = true end
        known = true
    end

    -- 不值得交爆发的单位 = 不计数/不 AOE/DOT 那批（召唤物、图腾、分身、碎石…），
    -- 或用户显式标记（u.burst == false）
    if flags.aoe == false or flags.dot == false or (type(u) == "table" and u.burst == false) then
        flags.burst = false
    end

    if not known then return nil end
    return flags
end

-- 是否值得上 DOT（默认可以）
function P:ShouldDot(name, unit)
    if unit and self:IgnoreActor(unit,"dot") then return false end
    local f = self:Of(name)
    if not f then return true end
    return f.dot ~= false
end

-- 是否值得开爆发（默认可以）
function P:ShouldBurst(name, verifiedBoss)
    if verifiedBoss then
        local db = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
        local rule = db and name and db[name]
        return type(rule) ~= "table" or rule.burst ~= false
    end
    local f = self:Of(name)
    if not f then return true end
    return f.burst ~= false
end

-- 是否计入 AOE 目标数（默认计入）
function P:CountsForAoe(name, unit)
    if unit and self:IgnoreActor(unit,"aoe") then return false end
    local f = self:Of(name)
    if not f then return true end
    return f.aoe ~= false
end

-- 能否冲锋/拦截（默认可以）
function P:CanCharge(name)
    local f = self:Of(name)
    if not f then return true end
    return f.charge ~= false
end

function P:IsBoss(name)
    local f = self:Of(name)
    return f and f.boss == true
end

-- 当前目标一句话结论（给诊断/按钮提示用）
function P:Describe(name)
    name = name or (UnitName and UnitName("target"))
    if not name then return nil end
    local f = self:Of(name)
    if not f then return string.format("%s：无特殊策略（正常输出）", name) end
    local parts = {}
    if f.boss then parts[#parts + 1] = "BOSS" end
    if f.dot == false then parts[#parts + 1] = "不挂DOT" end
    if f.aoe == false then parts[#parts + 1] = "不计AOE" end
    if f.burst == false then parts[#parts + 1] = "不爆发" end
    if f.charge == false then parts[#parts + 1] = "禁冲锋" end
    if #parts == 0 then return string.format("%s：无特殊策略（正常输出）", name) end
    return string.format("%s：%s", name, table.concat(parts, " / "))
end

function P:Diagnose()
    local lines = {}
    local bl = BL()
    local function n(t) local c = 0 for _ in pairs(t or {}) do c = c + 1 end return c end
    if bl then
        lines[#lines + 1] = string.format("名单规模：AOE 忽略 %d（WCL %d）　DOT 忽略 %d（WCL %d）",
            n(bl.aoeIgnore), n(bl.aoeIgnoreWCL), n(bl.dotIgnore), n(bl.dotIgnoreWCL))
    else
        lines[#lines + 1] = "Blacklists 未加载"
    end
    local cr = Charge()
    lines[#lines + 1] = string.format("禁冲目标 %d 条　BOSS 名单 %d 条",
        n(cr and cr.targetNames), n(BossNameSet()))
    local un = 0
    for _ in pairs(self:UserDB()) do un = un + 1 end
    lines[#lines + 1] = string.format("用户自定义 %d 条（/lyc policy add <名字> [dot|aoe|burst|all]）", un)
    local rule, id, enc = self:Actor("target")
    if rule then
        local name = UnitName("target")
        lines[#lines+1] = name
        local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
        local allowed = burst and burst.AllowedOnTarget and burst:AllowedOnTarget()
        lines[#lines+1] = string.format("遭遇 %d · NPC %d · %s · 群攻%s · DOT%s · 公共爆发%s",enc,id,rule.label,
            self:CountsForAoe(name,"target") and "可计入" or "忽略", self:ShouldDot(name,"target") and "可用" or "忽略",
            allowed and "放行" or "保留")
    else
        lines[#lines + 1] = self:Describe() or "当前无目标"
    end
    return lines
end


-- 主目标、DOT、群攻和爆发分别判定。只推荐预先登记的单位，不按名字 Tab 找怪。
local councilOrder = {32857,32927,32867}
local councilMembers = {[32857]=true,[32927]=true,[32867]=true}
local kologarnParts = {[32930]=true,[32933]=true,[32934]=true}
local councilDead = {}
local tank = {blood_dk=true,feral_bear=true,protection=true,protection_warrior=true,protection_warrior_revenge=true}
local melee = {WARRIOR=true,ROGUE=true,DEATHKNIGHT=true,PALADIN=true}
local function NpcID(guid)
    if not guid then return end
    local kind,id=guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind=="Creature" or kind=="Vehicle" then return tonumber(id) end
end

local function encounter(id)
    local n=tonumber(id or LiuyueChrono.currentEncounterID) or 0
    if n>=100000 then n=n-100000 end
    if n==2444 then return 652 end
    return n
end

local function currentPlan()
    local registry=LiuyueChrono.Registry
    return (registry and registry.ResolveActivePlan and registry.ResolveActivePlan())
        or LiuyueChrono._currentSpecKey or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
end

function P:EnemyMode(key)
    key=key or currentPlan()
    local specs=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.specs
    local mode=specs and specs[key] and specs[key].enemyTargetMode
    if mode=="manual" or mode=="recover" or mode=="active" then return mode end
    local legacy=LiuyueChrono:GetConfig("autoEnemyTarget")
    if legacy~=nil then return legacy==true and "active" or "manual" end
    local rot=key and LiuyueChrono.Rotations[key]
    if not rot or not rot.meta or rot.meta.healer or tank[rot.meta.baseSpec or key] then return "manual" end
    return "recover"
end
function P:AutoTargetEnabled()
    return self:EnemyMode()=="active"
end
function P:IsKologarnPart(unit)
    return encounter()~=749 or kologarnParts[NpcID(UnitGUID(unit))]==true
end

-- 前六个保持原公共索引。额外单位只追加在非治疗方案末尾，不改变导入动作索引。
local slots,byUnit={},{}
local function register(unit,id,owner)
    local a={id,"macro","/target [@"..unit..",harm,nodead]",enemyUnit=unit,owner=owner}
    slots[#slots+1]=a
    byUnit[unit]=a
end
for i=1,5 do register("boss"..i,-8730-i) end
register("focus",-8736)
register("focustarget",-8737,"focus")
register("pettarget",-8738,"pet")
for i=1,4 do register("party"..i.."target",-8740-i,"party"..i) end
for i=1,40 do register("raid"..i.."target",-8750-i,"raid"..i) end
function P:AddEncounterTargetActions(actions)
    for i=1,6 do actions[#actions+1]=slots[i] end
end
function P:AddRecoveryActions(actions,rot)
    if not rot or not rot.meta or rot.meta.healer then return end
    for i=7,#slots do actions[#actions+1]=slots[i] end
end

local bossNames={
    [649]="莫加尔大王",[650]="屠龙者格鲁尔",[651]="玛瑟里顿",[652]="猎手阿图门",
    [653]="莫罗斯",[654]="贞节圣女",[656]="馆长",[657]="特雷斯坦·邪蹄",
    [658]="埃兰之影",[659]="虚空幽龙",[661]="玛克扎尔王子",[662]="夜之魇",[3762]="特里斯·黯血王子",
    [746]="锋鳞",[750]="欧尔莉亚",[752]="托里姆",[755]="维扎克斯将军",
}
local mimi={["巨兽二型"]=true,["VX-001"]=true,["空中指挥单位"]=true,["空中指挥单元"]=true}
local attumen = {[16151]=true,[15550]=true,[16152]=true} -- 午夜、步行、合体
local function mainBoss(n,name)
    if not name or n<=0 or n==748 or n==749 then return false end
    if n==754 then return mimi[name] end
    local bs=LiuyueChrono.BossStrats
    local strat=bs and bs.Strategies and bs.Strategies[n]
    return name==bossNames[n] or (strat and name==strat.name)
end

-- 只记录玩家选中过的活首领。普通清空目标没有机制证据，不能触发找回。
local function inBossFrame(guid)
    for i=1,5 do
        local unit=slots[i].enemyUnit
        if UnitGUID(unit)==guid and UnitCanAttack("player",unit) and not UnitIsDeadOrGhost(unit) then return true end
    end
    return false
end
local phase,offerRestore
local function trackBoss(guid,enc)
    local id,name,n=NpcID(guid),UnitName("target"),encounter(enc)
    if not id then return end
    if n==0 and attumen[id] then n=652 end -- 战斗中重载可能没收到开战事件。
    if n==652 then
        if not attumen[id] then return end
    else
        local rule=P:Actor("target",n,guid)
        if rule then
            if not rule.recover or n==0 then return end
        elseif not mainBoss(n,name) then return end
    end
    phase={enc=n,id=id,name=name,seen=inBossFrame(guid)}
end
local RESTORE_WINDOW=8

local last, lost, died, blockedUntil, clickedCorpse
local offered,expected,origin,offerMode,offerEncounter
local lastScan,choice
local function forget()
    phase,offerRestore=nil,nil
    last,lost,died,lastScan,choice,offered,clickedCorpse=nil,nil,nil,nil,nil,nil,nil
end
local function observe(now,enc)
    local guid=UnitGUID("target")
    if not guid or (phase and guid==last and not UnitCanAttack("player","target") and not UnitIsDeadOrGhost("target")) then
        if last and not lost then lost=now end
        if phase and lost and now-lost<=0.5 and phase.seen and not phase.vanished then
            phase.vanished=not inBossFrame(last)
        end
        if lost and not died and now-lost>(phase and RESTORE_WINDOW or 0.15) then forget() end
    elseif guid==last and UnitIsDeadOrGhost("target") then
        died=died or now
    elseif guid~=last or lost then
        forget()
        clickedCorpse=UnitIsDeadOrGhost("target")
        if not clickedCorpse and UnitCanAttack("player","target")
            and not (UnitIsPlayer and UnitIsPlayer("target")) then
            last=guid
            trackBoss(guid,enc)
        end
    end
end
local function busy()
    if not LiuyueChrono:GetConfig("enabled") or not UnitAffectingCombat("player")
        or UnitIsDeadOrGhost("player") or (UnitCastingInfo and UnitCastingInfo("player"))
        or (UnitChannelInfo and UnitChannelInfo("player")) or (SpellIsTargeting and SpellIsTargeting())
        or (IsStealthed and IsStealthed()) or (IsMounted and IsMounted())
        or (UnitIsFeignDeath and UnitIsFeignDeath("player")) then return true end
    local sv=LiuyueChrono.V2 and LiuyueChrono.V2.Survive
    return sv and ((sv.ShouldIdle and sv:ShouldIdle()) or (sv.ShouldIdleForOT and sv:ShouldIdleForOT()))
end
local cc={}
for _,id in ipairs({118,12824,12825,12826,28271,28272,61305,61721,61780,9484,9485,10955,
    6770,2070,11297,51724,3355,14308,14309,2637,18657,18658,20066,51514,710,18647,19386,
    24132,24133,27068,49011,49012,2094,31661,6358,5782,6213,6215,33786}) do cc[id]=true end
local function hostile(u, engagedGUID)
    if not UnitExists(u) or not UnitCanAttack("player",u) or UnitIsDeadOrGhost(u)
        or (UnitIsPlayer and UnitIsPlayer(u)) then return false end
    if not UnitAffectingCombat(u) and not (engagedGUID and engagedGUID == UnitGUID(u)
        and UnitAffectingCombat("player")) then return false end
    if UnitDebuff then
        for i=1,40 do
            local aura,_,_,_,_,_,_,_,_,id=UnitDebuff(u,i)
            if not aura then break end
            if cc[id] then return false end
        end
    end
    return true
end
-- 身份按地图、遭遇和 NPC 编号匹配。统计归属不授予转火或爆发权限。
-- 来源：时光服本地敌方名单、P7 采集和原有场景。没有实证的编号仅标记待核。
do
    local roles = {
        main    ={label="首领本体", boss=true, burst=true, recover=true, hp=true},
        phase   ={label="阶段主体", boss=true, burst=true, recover=true},
        actor   ={label="剧目主体", boss=true, burst=true},
        partner ={label="首领同伴", boss=false, guard=true},
        guest   ={label="宴会宾客", boss=false, guard=true},
        channel ={label="导魔者", boss=false},
        add     ={label="随从", boss=false},
        rescue  ={label="救人目标", boss=false, dot=false},
        object  ={label="场景机制", boss=false, dot=false, aoe=false},
        other   ={label="同场杂兵", boss=false, dot=false, aoe=false},
        pending ={label="待核实", boss=false},
        unknown ={label="身份未确认", boss=false},
        council ={label="议会成员", boss=true, burst=true},
        part    ={label="首领部件", boss=true, burst=true},
    }
    local byID, byEncounter = {}, {}
    local function register(map, enc, role, ...)
        byEncounter[enc]=map
        for i=1,select("#",...) do
            local id=select(i,...)
            byID[id]={map=map, enc=enc, rule=roles[role], id=id}
        end
    end
    register(565,649,"main",18831)
    register(565,649,"partner",18832,18834,18835,18836)
    register(565,649,"add",18847)
    register(565,650,"main",19044)
    register(544,651,"main",17257)
    register(544,651,"channel",17256)
    register(544,651,"add",17454)
    register(532,652,"phase",16151,15550)
    register(532,652,"main",16152)
    register(532,653,"main",15687)
    register(532,653,"guest",17007,19872,19873,19874,19875,19876)
    register(532,654,"main",16457)
    register(532,655,"actor",17521,17533,17534,17535,17543,17546,17547,18168)
    register(532,655,"pending",17548)
    register(532,656,"main",15691)
    register(532,656,"add",17096,19781,19782,19783)
    register(532,657,"main",15688)
    register(532,657,"add",17229,17267)
    register(532,657,"rescue",17248)
    register(532,657,"object",17265)
    register(532,658,"main",16524)
    register(532,658,"pending",17167)
    register(532,659,"main",15689)
    register(532,659,"object",16697,17367,17368,17369)
    register(532,660,"pending",21684,21752)
    register(532,661,"main",15690)
    register(532,661,"object",17646)
    register(532,661,"pending",17650)
    register(532,662,"main",17225)
    register(532,662,"add",17261)
    register(532,3762,"main",28194)
    register(532,3762,"object",28232)
    -- 同一只路怪可能出现在多场战斗，限制只在该地图的首领战内生效。
    register(532,652,"other",14881)
    register(532,654,"other",184259,184261)
    register(532,655,"other",16468)
    register(532,656,"other",16492)
    register(532,3762,"other",4075,16407,16414,16424,16425)
    -- 奥杜尔只按已核对的编号分类。心脏保留爆发，议会和左右手另走原有选敌顺序。
    register(603,744,"main",33113)
    register(603,745,"main",33118)
    register(603,745,"add",33121)
    register(603,746,"main",33186)
    register(603,746,"add",33388,33453,33846)
    register(603,747,"main",33293)
    register(603,747,"part",33329)
    register(603,747,"add",33343,33344,33346)
    register(603,748,"council",32857,32927,32867)
    register(603,748,"add",32958)
    register(603,749,"part",32930,32933,32934)
    register(603,749,"other",33768)
    register(603,750,"main",33515)
    register(603,750,"add",34034,34035)
    register(603,751,"main",32845)
    register(603,751,"rescue",32926,32938)
    register(603,752,"main",32865)
    register(603,752,"add",32872,32873,32874,32875,32876,32877,32878,32882,32883,32904,33125)
    register(603,753,"main",32906)
    register(603,753,"add",32916,32918,32919,33202,33203,33228)
    register(603,754,"phase",33432,33651,33670)
    register(603,754,"add",33836,33855,34057)
    register(603,755,"main",33271)
    register(603,755,"add",33488,33524)
    register(603,756,"main",33288)
    register(603,756,"add",33136,33966,33983,33985,33988)
    register(603,757,"main",32871)
    register(603,757,"add",32955,33052,33089)
    register(603,757,"object",32953)
    local stamp, instance, memo, nMemo = -1, nil, {}, 0
    local function scene(enc)
        local t=GetTime()
        if stamp~=t then
            stamp=t
            instance=GetInstanceInfo and select(8,GetInstanceInfo())
            if instance==0 then instance=nil end
        end
        local map=byEncounter[enc]
        if enc==0 then return instance end
        if map and (not instance or map==instance) then return map end
    end
    -- 只缓存 GUID 的固有编号。遭遇、控制状态、用户开关每次另判，避免跨阶段沿用。
    function P:Actor(unit, enc, guid)
        enc=encounter(enc)
        if enc~=0 and not byEncounter[enc] then return end
        local map=scene(enc)
        if map~=532 and map~=544 and map~=565 and map~=603 then return end
        guid=guid or UnitGUID(unit)
        if not guid then return end
        local entry=memo[guid]
        if entry==nil then
            if nMemo>=384 then memo={}; nMemo=0 end
            entry=byID[NpcID(guid)] or false
            memo[guid]=entry
            nMemo=nMemo+1
        end
        -- 确认 P7 地图和遭遇后，未知生物不靠高血量或首领框获得主动转火和爆发许可。
        if not entry or entry.map~=map then
            if enc~=0 and map~=603 and instance==map then
                local id=NpcID(guid)
                if id then return roles.unknown,id,enc end
            end
            return
        end
        if entry.rule==roles.other then
            if enc==0 or (map==603 and enc~=entry.enc) then return end
        elseif enc~=0 and enc~=entry.enc then
            if map~=603 then return roles.unknown,entry.id,enc end
            return
        end
        return entry.rule,entry.id,entry.enc
    end
    function P:BossIdentity(unit, guid)
        local rule=self:Actor(unit,nil,guid)
        if rule then return rule.boss end
    end
    local guards, guardAt = {}, -1
    function P:IgnoreActor(unit, use)
        local custom=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
        if custom and next(custom) then
            local flags=custom[UnitName(unit)]
            if flags and flags[use]==false then return true end
        end
        local rule=self:Actor(unit)
        if not rule then return false end
        if rule[use]==false then return true end
        if not rule.guard then return false end
        -- 只在宾客和可控制的议会随从上查控制，同帧多来源共享结果。
        local t,guid=GetTime(),UnitGUID(unit)
        if guards[guid]==nil or guardAt~=t then
            if guardAt~=t then
                for k in pairs(guards) do guards[k]=nil end
                guardAt=t
            end
            guards[guid]=not hostile(unit)
        end
        return guards[guid]
    end
    function P:IsP7Heal(unit, spell)
        if spell~=33144 and spell~=33152 and spell~=29564 then return false end
        local _,npc,enc=self:Actor(unit)
        if not ((npc==18836 and (spell==33144 or spell==33152)) or (npc==19872 and spell==29564)) then return false end
        local bs=LiuyueChrono.BossStrats
        return bs and bs.GetStrategy and bs:GetStrategy(nil,enc)~=nil
    end
end

local function inGroup(unit)
    return UnitIsUnit(unit,"player") or UnitIsUnit(unit,"pet")
        or (UnitInParty and UnitInParty(unit)) or (UnitInRaid and UnitInRaid(unit))
end
local function engaged(u,owner)
    if UnitExists(u.."target") and inGroup(u.."target") then return true end
    if UnitThreatSituation then
        if UnitThreatSituation("player",u)~=nil then return true end
        if owner and (owner~="focus" or inGroup(owner)) and UnitThreatSituation(owner,u)~=nil then return true end
    end
    return false
end
local rangeSpells={MAGE=116,PRIEST=589,SHAMAN=403,HUNTER=3044,WARLOCK=686,DRUID=8921}
local function rangeOK(u,key)
    local rot=LiuyueChrono.Rotations[key]
    local class=rot and rot.meta and rot.meta.class
    local close=melee[class] or key=="feral_cat" or key=="feral_bear" or key=="enhancement"
    local util=LiuyueChrono.Util
    if util and util.WithinYardsStrict and util.WithinYardsStrict(u,close and 8 or 35) then return true end
    if close then return CheckInteractDistance and CheckInteractDistance(u,3) end
    local spell=rangeSpells[class]
    local name=spell and util and util.SpellName and util.SpellName(spell)
    if name and IsSpellInRange then
        local ok=IsSpellInRange(name,u)
        return ok==true or ok==1
    end
    return false
end

local function nextCouncil()
    for i=1,3 do
        if not councilDead[councilOrder[i]] then return councilOrder[i] end
    end
end
local function rememberCouncil(unit)
    local id=NpcID(UnitGUID(unit))
    if councilMembers[id] and UnitIsDeadOrGhost(unit) then councilDead[id]=true end
end
-- 议会成员仍排除在批量补 DOT 和 AOE 计数之外。仅为当前集火目标查询。
-- 手动选敌尊重玩家的选择，主动纠正目标时沿用自动接敌的死亡记录和顺序。
local councilByName = {["唤雷者布隆迪尔"]=32857, ["符文大师莫尔基姆"]=32927, ["断钢者"]=32867}
function P:CanDotCouncilTarget()
    local name = UnitName("target")
    local expected = councilByName[name]
    if not expected or (UnitIsPlayer and UnitIsPlayer("target")) then return false end
    local id, enc = NpcID(UnitGUID("target")), encounter()
    if id and id ~= expected then return false end
    if enc ~= 748 then
        -- 战斗中重载时没有开战事件，要求地图与 NPC 编号同时匹配。
        if enc ~= 0 or id ~= expected or not GetInstanceInfo or select(8, GetInstanceInfo()) ~= 603 then return false end
    end
    local rule = self:UserDB()[name]
    if type(rule) == "table" and rule.dot == false then return false end
    if enc == 748 and self:AutoTargetEnabled() then
        for i=1,6 do rememberCouncil(slots[i].enemyUnit) end
        return expected == nextCouncil()
    end
    return true
end

local function context()
    local n=encounter()
    if n>0 then return n end
    if (IsEncounterInProgress and IsEncounterInProgress()) or
        (LiuyueChrono.V2 and LiuyueChrono.V2.state and LiuyueChrono.V2.state.inEncounter) then return -1 end
    for i=1,5 do if UnitExists(slots[i].enemyUnit) then return -1 end end
    return 0
end
local function recoveryContext()
    local n=context()
    if n<=0 and phase and phase.enc==652 then return 652 end
    return n
end
local function phaseEventAtLoss()
    if not phase.signal then return false end
    -- 冲锋与清目标的回执可能倒序到达。骑乘动画前后旧单位消失、新单位刷出可能相隔几秒。
    local delta=(died or lost)-phase.signal
    if phase.mount then return math.abs(delta)<=4 end
    return delta>=-0.5 and delta<=1.5
end
local function restorePending(n,now)
    if not phase or phase.enc~=n then return false end
    local at=died or lost
    if not at or now-at>RESTORE_WINDOW then return false end
    if died then return n==652 and phase.id~=16152 end
    -- 无首领框时，新的合体 NPC 本身可证明换阶段，不能据此找回原来手动取消的单位。
    if n==652 and phase.id~=16152 and not phase.seen then return true end
    return phase.vanished or phaseEventAtLoss()
end
local function matchesBoss(u,guid)
    if not phase then return false end
    local id=NpcID(guid)
    if phase.enc==652 then
        -- 同名的步行阿图门与合体阿图门不能混选。冲锋只找原单位，合体只找 16152。
        if phase.id~=16152 and id==16152 then return true end
        return not died and not phase.mount and guid==last and (phase.vanished or phaseEventAtLoss())
    end
    return id==phase.id and UnitName(u)==phase.name
end
local function ownerOK(owner)
    return not owner or (UnitExists(owner) and not UnitIsDeadOrGhost(owner) and not UnitIsUnit(owner,"player"))
end
local function permitted(u,n,owner,checked,restore)
    local name,guid=UnitName(u),UnitGUID(u)
    if not guid or not name or (not checked and not hostile(u)) then return false end
    local user=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    local flags=user and user[name]
    if flags and (flags.aoe==false or flags.dot==false) then return false end
    local id=NpcID(guid)
    if n==748 then return councilMembers[id] and id==nextCouncil() end
    if n==749 then return kologarnParts[id] end
    if n<0 or not P:CountsForAoe(name) or not P:ShouldDot(name) then return false end
    if restore then return matchesBoss(u,guid) end
    local rule=P:Actor(u,n,guid)
    if n==651 and (id==17256 or (not id and name=="地狱火导魔者")) then
        return GetRaidTargetIndex and GetRaidTargetIndex(u)==8 and engaged(u,owner)
    end
    -- 阿图门混合阶段仅允许已有找回逻辑确定合体，剧目不主动猜击杀顺序。
    if rule then
        if n==652 and id~=16152 then return false end
        return n>0 and rule.recover==true
    end
    if n>0 then return mainBoss(n,name) end
    local enemies=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
    return (not enemies or not enemies.IsBlacklisted or not enemies:IsBlacklisted(u)) and engaged(u,owner)
end
local function offer(a,mode,n,restore)
    offerRestore=restore
    local u=a.enemyUnit
    offered,expected,origin,offerMode,offerEncounter=a[1],UnitGUID(u),UnitGUID("target"),mode,n
    return offered
end
local function scan(n,key,restore)
    local raid=IsInRaid and IsInRaid()
    local members=GetNumGroupMembers and GetNumGroupMembers() or 0
    local first=raid and 13 or 9
    local stop=first+math.min(raid and 40 or 4,math.max(0,raid and members or members-1))-1
    if restore then
        -- 优先首领框，缺失再查焦点、宠物、团队。只找原首领或合体单位，无需统计集火或检查近战距离。
        for i=1,stop do
            if i<=8 or i>=first then
                local a=slots[i]
                local guid=UnitGUID(a.enemyUnit)
                if guid and matchesBoss(a.enemyUnit,guid) and ownerOK(a.owner)
                    and permitted(a.enemyUnit,n,a.owner,false,true) then return a end
            end
        end
        return
    end
    local counts,checked={},{}
    for i=first,stop do
        local guid=UnitGUID(slots[i].enemyUnit)
        if guid then counts[guid]=(counts[guid] or 0)+1 end
    end
    local best,weight=nil,-1
    local function consider(a)
        local u,owner=a.enemyUnit,a.owner
        local guid=UnitGUID(u)
        if not guid or guid==last or not ownerOK(owner) then return end
        -- 团员集火同一只怪时只扫描一次控制效果和距离，仇恨仍按各自的来源核实。
        if checked[guid]==nil then checked[guid]=not not (hostile(u) and rangeOK(u,key)) end
        if not checked[guid] or not permitted(u,n,owner,true) then return end
        local score=owner and 10 or 20
        if owner and owner~="pet" and owner~="focus" then score=30+math.min(counts[guid] or 0,40) end
        if GetRaidTargetIndex and GetRaidTargetIndex(u)==8 then score=90 end
        if owner and UnitGroupRolesAssigned and UnitGroupRolesAssigned(owner)=="TANK" then score=100 end
        if (n==749 and NpcID(guid)==32930) or (n==651 and (NpcID(guid)==17257 or UnitName(u)==bossNames[651])) then score=150 end
        if score>weight then weight,best=score,a end
    end
    for i=n>0 and 1 or 6,8 do consider(slots[i]) end
    for i=first,stop do consider(slots[i]) end
    return best
end
function P:RecoveryAction(key)
    if not last then return end
    local now=GetTime()
    observe(now)
    if (not died and not (phase and lost)) or (blockedUntil and now<blockedUntil)
        or (UnitExists("target") and not UnitIsDeadOrGhost("target") and not lost) then return end
    if died and now-died>(phase and RESTORE_WINDOW or 1.5) then return end
    key=key or currentPlan()
    local rot=LiuyueChrono.Rotations[key]
    local mode=self:EnemyMode(key)
    if not rot or not rot.meta or rot.meta.healer or mode=="manual" or busy() then return end
    local n=recoveryContext()
    if n<0 or (phase and phase.enc~=n) then return end
    local restore=restorePending(n,now)
    if not restore and (not died or now-died>1.5) then return end
    if n==748 then
        local id=NpcID(last)
        if councilMembers[id] then councilDead[id]=true end
        for i=1,6 do rememberCouncil(slots[i].enemyUnit) end
    end
    if not lastScan or now-lastScan>=0.1 or n~=offerEncounter or offerRestore~=restore then
        lastScan=now
        choice=scan(n,key,restore)
        offerEncounter,offerRestore=n,restore
        expected=choice and UnitGUID(choice.enemyUnit)
    end
    if choice and expected and expected==UnitGUID(choice.enemyUnit) then return offer(choice,mode,n,restore) end
end

-- 主动模式只纠正议会顺序和科隆加恩的错误敌对目标，绝不接管友方。
function P:EncounterTarget()
    local n=encounter()
    if n~=748 and n~=749 then return nil,false end
    if not self:AutoTargetEnabled() or not UnitCanAttack("player","target")
        or clickedCorpse or (last and UnitIsDeadOrGhost("target")) then return nil,true end
    local current=NpcID(UnitGUID("target"))
    if n==749 and kologarnParts[current] and not UnitIsDeadOrGhost("target") then return nil,true end
    if n==748 then
        rememberCouncil("target")
        for i=1,6 do rememberCouncil(slots[i].enemyUnit) end
        if not nextCouncil() or current==nextCouncil() then return nil,true end
    end
    if busy() then return nil,true end
    local arm
    for i=1,6 do
        local a=slots[i]
        if permitted(a.enemyUnit,n,a.owner) then
            if n==748 or NpcID(UnitGUID(a.enemyUnit))==32930 then return offer(a,"active",n),true end
            arm=arm or a
        end
    end
    if arm then return offer(arm,"active",n),true end
    return nil,true
end
function P:InBossContext()
    return context()~=0
end
function P:ConfirmAction(a)
    local u=a.enemyUnit
    if not u or a[1]~=offered or not expected or UnitGUID(u)~=expected
        or UnitGUID("target")~=origin or self:EnemyMode()~=offerMode or busy() then return false end
    if not ownerOK(a.owner) then return false end
    if offerRestore then
        local n=recoveryContext()
        return n==offerEncounter and restorePending(n,GetTime())
            and not (UnitCanAttack("player","target") and not UnitIsDeadOrGhost("target"))
            and permitted(u,n,a.owner,false,true)
    end
    if died and (GetTime()-died>1.5 or not rangeOK(u,currentPlan())
        or (UnitExists("target") and not UnitIsDeadOrGhost("target"))) then return false end
    local n=context()
    return n==offerEncounter and permitted(u,n,a.owner)
end
function P:ConfirmHunterAction(a)
    local hunter=LiuyueChrono.Hunter
    return hunter and hunter.ConfirmTarget and not busy() and hunter.ConfirmTarget(a[1])
end
-- 宠物只补攻玩家已选中、正在交战的目标，不接管玩家选敌。
function P:HunterPetAllowed(u, engagedGUID)
    -- 仅杀戮命令可传入本宠物已经接敌的证据，补攻与自动选敌仍要求目标进战。
    if not hostile(u, engagedGUID) then return false end
    local n = encounter()
    if n == 748 or n == 749 then return permitted(u, n, nil, true) end
    local rule=self:Actor(u,n)
    return not rule or rule.aoe~=false
end
function P:MarkerAllowed(u)
    local n=context()
    return n~=748 and n~=749 and permitted(u,n)
end

local targetEvents=CreateFrame("Frame")
for _,event in ipairs({"PLAYER_TARGET_CHANGED","PLAYER_REGEN_DISABLED","PLAYER_REGEN_ENABLED",
    "PLAYER_ENTERING_WORLD","ENCOUNTER_START","ENCOUNTER_END","INSTANCE_ENCOUNTER_ENGAGE_UNIT"}) do targetEvents:RegisterEvent(event) end
targetEvents:SetScript("OnEvent",function(frame,event,enc)
    if event=="INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
        if phase and not died then
            if inBossFrame(last) then
                if not lost then phase.seen=true end
            elseif phase.seen and not phase.mount then
                -- 首领框可能比 PLAYER_TARGET_CHANGED 更早消失和恢复。
                if not lost then phase.signal=GetTime()
                elseif GetTime()-lost<=0.5 then phase.vanished=true end
            end
        end
        return
    end
    if event=="COMBAT_LOG_EVENT_UNFILTERED" then
        if not CombatLogGetCurrentEventInfo or (not last and encounter()~=748) then return end
        local _,sub,_,src,_,_,_,dest,_,_,_,spell=CombatLogGetCurrentEventInfo()
        if phase and not died then
            if (sub=="UNIT_DISSIPATES" or sub=="UNIT_DESTROYED") and dest==last then
                phase.signal=GetTime()
            elseif phase.enc==652 and (sub=="SPELL_CAST_SUCCESS" or sub=="SPELL_SUMMON"
                or sub=="SPELL_DAMAGE" or sub=="SPELL_MISSED" or sub=="SPELL_CAST_START") then
                if spell==29847 and src==last then
                    phase.signal=GetTime()
                elseif (spell==29770 or spell==29799) and phase.id~=16152 and attumen[NpcID(src)] then
                    phase.signal,phase.mount=GetTime(),true
                end
            end
        end
        if sub~="UNIT_DIED" and sub~="PARTY_KILL" then return end
        if encounter()==748 then
            local id=NpcID(dest)
            if councilMembers[id] then councilDead[id]=true end
        end
        if last and dest==last and not died then
            local now=GetTime()
            if not lost or now-lost<=0.15 then died=now end
        end
        return
    end
    if event=="PLAYER_TARGET_CHANGED" then observe(GetTime());return end
    forget()
    if event~="PLAYER_REGEN_DISABLED" then wipe(councilDead) end
    if event=="ENCOUNTER_END" then blockedUntil=GetTime()+2
    elseif event~="PLAYER_REGEN_ENABLED" then blockedUntil=nil end
    if event=="PLAYER_REGEN_DISABLED" or event=="ENCOUNTER_START"
        or (event=="PLAYER_ENTERING_WORLD" and UnitAffectingCombat("player")) then
        frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
        observe(GetTime(),event=="ENCOUNTER_START" and enc or nil)
    else
        frame:UnregisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    end
end)

local targetMacroCache = setmetatable({}, {__mode = "k"})
local targetCommands = {
    target=true, tar=true, targetexact=true, targetenemy=true, targetenemyplayer=true,
    targetfriend=true, targetfriendplayer=true, targetparty=true, targetraid=true,
    targetlasttarget=true, targetlastenemy=true, targetlastfriend=true,
    assist=true, a=true, cleartarget=true,
}

function P:GuardStartAttack(macro)
    if type(macro) ~= "string" then return macro end
    local lines, withoutAttack = {}, {}
    for line in (macro .. "\n"):gmatch("(.-)\n") do
        local command, options = line:match("^%s*/([%a]+)%s*(.-)%s*$")
        if command and command:lower() == "startattack" then
            local guards = {}
            for condition in options:gmatch("%b[]") do
                -- 平砍命令始终使用当前敌对目标，保留已有潜行等条件。
                local kept = {}
                for token in condition:sub(2, -2):gmatch("[^,]+") do
                    token = token:match("^%s*(.-)%s*$")
                    if token ~= "harm" and token ~= "nodead"
                        and not token:match("^@") and not token:match("^target%s*=") then
                        kept[#kept + 1] = token
                    end
                end
                kept[#kept + 1] = "harm"
                kept[#kept + 1] = "nodead"
                guards[#guards + 1] = "[" .. table.concat(kept, ",") .. "]"
            end
            if #guards == 0 then guards[1] = "[harm,nodead]" end
            lines[#lines + 1] = "/startattack " .. table.concat(guards)
        else
            lines[#lines + 1] = line
            withoutAttack[#withoutAttack + 1] = line
        end
    end
    local result = table.concat(lines, "\n")
    if #macro <= 255 and #result > 255 then return table.concat(withoutAttack, "\n") end
    return result
end

function P:ChangesEnemyTarget(action)
    if not action or action[2] ~= "macro" or type(action[3]) ~= "string" then return false end
    local cached = targetMacroCache[action]
    if cached and cached.text == action[3] then return cached.changes end
    local changes = false
    for line in action[3]:gmatch("[^\r\n]+") do
        local command = line:match("^%s*/([%a]+)")
        command = command and command:lower()
        if command and targetCommands[command] then
            changes = true
            break
        end
    end
    targetMacroCache[action] = {text=action[3], changes=changes}
    return changes
end
