-- ============================================================
-- 冰法（碎冰）变体数据层 · 近战冰 / 远程冰
-- ============================================================
-- 与主循环共用天赋选择、垫箭进度和近身目标统计。只在实际施法成功后累计寒冰箭。
-- 当前读条是否能接瞬发由 ShatterWindow 判断，技能优先级由主循环决定。
-- 变体怎么定（优先级）：
--   ① 专精设置「冰法变体」强制指定（frostVariantForce = melee / ranged）
--   ② 否则用天赋检测结果（LiuyueChrono.frostMageVariant，TalentCheck 写入）
-- ============================================================
local _, LiuyueChrono = ...

local FV = {}

FV.VARIANT_TAG = {
    melee  = "近战冰",
    ranged = "远程冰",
}

-- ------------------------------------------------------------
-- 各变体的能力位（主循环只认这些布尔值，不再认 isMeleeIce）
-- ------------------------------------------------------------
FV.VARIANTS = {
    melee = {
        label           = "近战冰",
        -- 冰枪：近战冰永远不打（用户 2026-10-23 定案）
        iceLance        = false,
        -- 霜火（脑冻结）：走 2+1 垫箭（先垫 2 发寒冰箭再甩）
        frostfirePad    = true,
        -- 冰锥（吹风）：单体和双目标采用 2+1，近身三目标起优先吹风
        coneMeleeWeave  = true,
        coneAoeOnly     = false,
        -- 冰环：2+1 同帧，单体也打（冰锥 CD 时替代 +1）
        novaMeleeWeave  = true,
        novaAoeOnly     = false,
        -- 深度冻结：2+1 骨架（2 层寒冰指先垫箭耗到 1 层）
        deepFreezePad   = true,
    },
    ranged = {
        label           = "远程冰",
        -- 冰枪仅作为最后一层的远程候选，保留高急速、距离和移动判断。
        iceLance        = true,
        -- 远程与近战共用最后一层。没有寒冰指时立即用霜火。
        frostfirePad    = true,
        -- 冰锥：不做 2+1，只多目标（≥2）时打
        coneMeleeWeave  = false,
        coneAoeOnly     = true,
        -- 冰环：同上，只多目标
        novaMeleeWeave  = false,
        novaAoeOnly     = true,
        -- 深冻：保留 2+1 骨架（两条路都靠它吃碎冰窗）
        deepFreezePad   = true,
    },
}

-- 当前变体 key（"melee" / "ranged"）
-- ------------------------------------------------------------
function FV:VariantKey()
    -- 优先进主循环暴露的解析器（它已处理「强制 > 天赋」）
    local resolve = LiuyueChrono.FrostResolveVariant
    if type(resolve) == "function" then
        local ok, v = pcall(resolve)
        if ok then return (v == "ranged") and "ranged" or "melee" end
    end
    -- 兜底：自己判一次
    local force = LiuyueChrono.GetSpecConfig and LiuyueChrono:GetSpecConfig("frostVariantForce")
    if force == "melee" or force == "ranged" then return force end
    return (LiuyueChrono.frostMageVariant == "ranged") and "ranged" or "melee"
end

-- 当前变体的能力位表（永远返回一张有效表）
function FV:Get()
    local key = self:VariantKey()
    return self.VARIANTS[key] or self.VARIANTS.ranged
end

-- 诊断：当前变体 + 能力位一行（/lyc frost 用）
function FV:Status()
    local key = self:VariantKey()
    local v = self.VARIANTS[key]
    return string.format("冰法变体=%s(%s) 冰枪=%s 霜火垫箭=%s 冰锥2+1=%s 冰环2+1=%s 深冻2+1=%s",
        tostring(key), tostring(v.label),
        tostring(v.iceLance), tostring(v.frostfirePad),
        tostring(v.coneMeleeWeave), tostring(v.novaMeleeWeave), tostring(v.deepFreezePad))
end

-- 近战冰按玩家身边已经接战的目标分档。统计实际聚怪，避免把副本时间轴当成出手条件。
local apl = LiuyueChrono.APL
local control = {}
for _, id in ipairs({9484,9485,10955,118,12824,12825,12826,28271,28272,710,18647,
    3355,14308,14309,6770,2070,11297,51724,20066,5782,6213,6215,51514,2637,18657,18658}) do
    control[id] = true
end
local function controlled(u)
    if not UnitDebuff then return false end
    for j=1,40 do
        local name,_,_,_,_,_,_,_,_,id,alt = UnitDebuff(u,j)
        if not name then break end
        if control[id] or control[alt] then return true end
    end
    return false
end

local encounterNames = {
    ["屠龙者格鲁尔"]=650, ["虚空幽龙"]=659, ["玛克扎尔王子"]=661,
    ["特里斯·黯血王子"]=3762, ["黯血王子"]=3762, ["暗血王子"]=3762,
    ["无法安息的骷髅"]=662, ["恶魔小鬼"]=657, ["基尔里克"]=657,
    ["莫加尔大王"]=649, ["玛瑟里顿"]=651, ["地狱火导魔者"]=651, ["深渊燃魔"]=651,
    ["猎手阿图门"]=652, ["午夜"]=652, ["莫罗斯"]=653, ["罗密欧"]=655, ["朱丽叶"]=655,
    ["馆长"]=656, ["特雷斯坦·邪蹄"]=657, ["夜之魇"]=662, ["埃兰之影"]=658,
}
-- 只有开场已有聚怪的战斗允许为吹环延后急速冷却。莫加尔的分散随从不预留重置。
local resetBoss = { [651]="玛瑟里顿", [653]="莫罗斯", [655]="歌剧院" }
local snowBoss = { [651]="玛瑟里顿", [653]="莫罗斯", [657]="特雷斯坦·邪蹄", [662]="夜之魇" }
local weaveBoss = { [650]="屠龙者格鲁尔", [659]="虚空幽龙", [661]="玛克扎尔王子", [3762]="特里斯·黯血王子" }
local function ruleEnabled(enc, boss)
    if not boss or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return false end
    local off = LiuyueChrono:GetConfig("disabledBosses")
    return not (off and (off[enc] or off[enc+100000] or off[boss] or off[UnitName("target")]))
end
local pack = { at=-1, n=0, seen={}, names={} }
local function countUnit(u)
    if not UnitExists(u) or not UnitCanAttack("player",u) or UnitIsDead(u)
        or not CheckInteractDistance(u,3) then return end
    local guid = UnitGUID(u)
    if not guid or pack.seen[guid] then return end
    pack.seen[guid] = true
    if controlled(u) then pack.unsafe=true; return end
    if apl:IsAOEIgnoredUnit(u) then return end
    if not UnitAffectingCombat(u) then
        if UnitAffectingCombat("player") then pack.unsafe=true end
        return
    end
    local name = UnitName(u)
    local policy = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    if name and policy and policy[name] and policy[name].aoe == false then return end
    if name then pack.names[name] = true end
    pack.n = pack.n+1
    -- 只给仍有血量的怪群提示地面引导，不改变吹环的有效目标数。
    if snowBoss[pack.enc] and apl:GetHPPercent(u) > 15 then pack.healthy=pack.healthy+1 end
end

-- 远程候选按 GUID 合并。只有能确认聚在一起的目标才触发智能暴风雪。
-- 近身技能独立以玩家为中心检查，未进战和受控单位即使不计数也必须挡住群攻。
local ranged={at=-1,seen={},points={}}
local function position(u)
    if not UnitPosition then return end
    local ok,x,y,z,map=pcall(UnitPosition,u)
    if ok and type(x)=="number" and type(y)=="number" and (x~=0 or y~=0) then return x,y,map end
end
local function rangeUnit(u)
    if not UnitExists(u) or UnitIsDeadOrGhost(u) or not UnitCanAttack("player",u) then return end
    local g=UnitGUID(u)
    if not g or ranged.seen[g] then return end
    local x,y,map=position(u)
    local distance,forward
    if x and ranged.x and ranged.map==map then
        local dx,dy=x-ranged.x,y-ranged.y
        distance=math.sqrt(dx*dx+dy*dy)
        if ranged.facing then
            forward=distance==0 or dx*math.cos(ranged.facing)+dy*math.sin(ranged.facing)>=distance*0.7071
        end
    end
    local strict=LiuyueChrono.Util.WithinYardsStrict
    local close,ring,wide
    if distance then
        wide,close,ring=distance<=40,distance<=8,distance<=5
    else
        close=strict(u,8)
        ring=close and strict(u,5)
        wide=close or strict(u,40)
        if not wide and IsSpellInRange then
            local name,_,_,_,_,max=GetSpellInfo(42842)
            wide=name and max and max<=40 and IsSpellInRange(name,u)==1
        end
    end
    local bad=not UnitAffectingCombat(u) or controlled(u)
    if bad then
        if close or (distance and distance<=10) or (not distance and (not wide or strict(u,10))) then ranged.unsafe=true end
        if wide or not distance then ranged.snowUnsafe=true end
        return
    end
    if not wide or apl:IsAOEIgnoredUnit(u) or apl:GetHPPercent(u)<=15 then return end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.CountsForAoe and not policy:CountsForAoe(UnitName(u),u) then return end
    ranged.seen[g]=true
    ranged.n=ranged.n+1
    if close then
        ranged.near=ranged.near+1
        if forward==true or (forward==nil and g==ranged.guid) then ranged.cone=true end
    end
    if ring then ranged.ring=true end
    if x and y then
        local i=ranged.located+1
        local point=ranged.points[i] or {}
        point.x,point.y,point.map=x,y,map
        ranged.points[i],ranged.located=point,i
    end
end
function FV:RangedPack()
    local now,g=GetTime(),UnitGUID("target")
    if ranged.guid==g and now-ranged.at<0.12 then return ranged end
    ranged.guid,ranged.at=g,now
    ranged.n,ranged.near,ranged.located=0,0,0
    ranged.unsafe,ranged.snowUnsafe,ranged.ring,ranged.cone,ranged.snow=false,false,false,false,false
    for k in pairs(ranged.seen) do ranged.seen[k]=nil end
    ranged.x,ranged.y,ranged.map=position("player")
    ranged.facing=GetPlayerFacing and GetPlayerFacing()
    rangeUnit("target")
    for i=1,5 do rangeUnit("boss"..i) end
    for i=1,4 do rangeUnit("party"..i.."target") end
    for u in pairs(apl.activePlates or {}) do rangeUnit(u) end
    if ranged.n>=3 and not ranged.snowUnsafe then
        if ranged.near>=3 then ranged.snow=true end
        for i=1,ranged.located do
            local center=ranged.points[i]
            local count=0
            for j=1,ranged.located do
                local p=ranged.points[j]
                if p.map==center.map and (p.x-center.x)^2+(p.y-center.y)^2<=64 then count=count+1 end
                if count>=3 then ranged.snow=true;break end
            end
            if ranged.snow then break end
        end
    end
    return ranged
end

local function encounter()
    local enc = LiuyueChrono.currentEncounterID or 0
    if enc >= 100000 then enc=enc-100000 end
    if enc == 0 then enc=encounterNames[UnitName("target")] or 0 end
    return enc
end

-- 暴风雪落在鼠标处，莫罗斯嗜血阶段无需等三个敌人靠近法师。
function FV:MoroesSnow()
    local enc=encounter()
    return enc==653 and ruleEnabled(enc,snowBoss[enc]) and not LiuyueChrono:IsForceSingle()
        and (LiuyueChrono:IsManualAOE() or LiuyueChrono:GetSpecConfig("smartBlizzard")~=false)
end

function FV:Nearby()
    local now, target = GetTime(), UnitGUID("target")
    local enc = encounter()
    if now-pack.at < 0.1 and pack.guid==target and pack.enc==enc then return pack end
    local lastN = pack.n
    if enc ~= pack.enc or now-pack.at > 2 then
        if enc ~= pack.enc then pack.snapAt,pack.snowOffer=nil,nil end
        pack.since, pack.padBase, pack.padGuid, pack.snowSince = nil,nil,nil,nil
    end
    pack.at,pack.guid,pack.enc,pack.n,pack.unsafe = now,target,enc,0,false
    pack.healthy=0
    for k in pairs(pack.seen) do pack.seen[k]=nil end
    for k in pairs(pack.names) do pack.names[k]=nil end
    countUnit("target")
    for u in pairs(apl.activePlates or {}) do countUnit(u) end
    local names = pack.names
    pack.pair = pack.n==2 and (
        (enc==652 and names["猎手阿图门"] and names["午夜"])
        or (enc==655 and names["罗密欧"] and names["朱丽叶"])
        or (enc==656 and names["馆长"] and names["星界光芒"])
        or (enc==657 and names["特雷斯坦·邪蹄"] and names["基尔里克"]))
    -- 聚怪中先吹风。新怪刚进范围时稍等再定身，持续增援最多等一秒。
    if pack.unsafe or pack.n<2 then pack.since,pack.grew=nil,now end
    if not pack.since or lastN<2 then pack.since=now end
    if pack.n>lastN or not pack.grew then pack.grew=now end
    pack.stable = not pack.unsafe and (pack.n<2 or now-pack.grew>=0.35 or now-pack.since>=1)
    pack.resetWave = pack.n>=3 and not pack.unsafe and (enc~=655 or names["稻草人"])
        and ruleEnabled(enc,resetBoss[enc])
    pack.weave = pack.n==1 and not pack.unsafe and ruleEnabled(enc,weaveBoss[enc])
    local snow = pack.healthy>=3 and not pack.unsafe and ruleEnabled(enc,snowBoss[enc])
        and (enc~=662 or names["无法安息的骷髅"])
        and (enc~=657 or names["恶魔小鬼"])
        and (enc~=651 or names["地狱火导魔者"] or names["深渊燃魔"])
    pack.snowSince = snow and (pack.snowSince or now) or nil
    pack.snow = pack.snowSince and pack.stable and now-pack.snowSince >= 0.8
    if not pack.resetWave then pack.snapAt=nil end
    return pack
end

-- 寒冰指以一轮为单位计数。脑冻结可以中途加入，不能让第二发重新变成第一发。
-- 只保存成功次数的基线，读条中断不算成功，切目标也不借用上一个目标的垫箭。
local shatter = { pads=0 }
function FV:ShatterWindow(fingers, seconds, successes, reading, castLeft, recent, moving, ct, gcd, win)
    local guid = UnitGUID("target")
    if fingers==0 or (fingers>=2 and shatter.one) or guid~=shatter.guid or not shatter.active
        or (successes and shatter.base and successes<shatter.base) then
        shatter.base,shatter.guid,shatter.pads=successes,guid,0
        shatter.sawTwo=false
    end
    shatter.active,shatter.one = fingers>0,fingers==1
    if fingers>=2 then shatter.sawTwo=true end
    if fingers>0 and successes then
        shatter.base=shatter.base or successes
        shatter.pads=math.min(2,successes-shatter.base)
    end
    -- 不以其他技能或引导冒充正在读的寒冰箭。只见一层时，允许在真实寒冰箭末尾补接。
    -- 已见双层时，两箭之间的短暂空闲不能当成第二箭已结束。
    -- 成功数只区分第几箭，不能代替当前读条或这发箭的短弹道。
    local last = fingers==1 and (
        (reading and castLeft<=win and (shatter.pads>=1 or not shatter.sawTwo))
        or (castLeft<=0 and recent and (shatter.pads>=2 or not shatter.sawTwo)))
    -- 没有可靠的过期时间就不假定即将消失。读条与公共冷却并行，按较晚的一项计算。
    local expires = seconds and seconds>0 and seconds<=math.max(castLeft,gcd or 0)+ct+0.1
    local rescue = fingers>0 and (moving or expires)
    return last,rescue,shatter.pads
end


function FV:ResetCombat()
    shatter.active,shatter.guid,shatter.base,shatter.pads=false,nil,nil,0
    pack.at,pack.n,pack.since,pack.grew = -1,0,nil,nil
    pack.snapAt,pack.padBase,pack.padGuid = nil,nil,nil
    pack.snowSince,pack.snowOffer = nil,nil
end

-- 常规智能暴风雪保留重试间隔，避免落点无效时卡住。莫罗斯嗜血阶段独立处理。
function FV:OfferSnow()
    local now=GetTime()
    if not pack.snowOffer or now-pack.snowOffer>=4 then pack.snowOffer=now end
    return now-pack.snowOffer<0.7
end

-- 仅第一波已聚齐的目标短等尚未交出的吹环，优先保留深结和冰脉的第二次机会。
function FV:WaitForWave(needed)
    if not needed then pack.snapAt=nil; return false end
    local now=GetTime()
    pack.snapAt=pack.snapAt or now
    return now-pack.snapAt < 1.5
end

-- 连续排队时不一定能采到两发之间的空闲帧，按成功计数补足并把当前读条最多算一次。
function FV:CountPads(ready, successes, reading, edge, previous)
    local guid=UnitGUID("target")
    if not ready or guid~=pack.padGuid or (successes and pack.padBase and successes<pack.padBase) then
        pack.padBase,pack.padGuid=nil,guid
        previous=0
    end
    if not ready then return 0 end
    if successes then
        pack.padBase=pack.padBase or successes
        return successes-pack.padBase+(reading and 1 or 0)
    end
    return previous+(edge and 1 or 0)
end

LiuyueChrono._frostVariant = FV
