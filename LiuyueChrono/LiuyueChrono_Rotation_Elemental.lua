-- ============================================================
-- 元素萨输出循环
-- 战前准备与战斗优先级分开。火元素由实际召唤确认，副目标火震不能抢它的攻击目标。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local PM = LiuyueChrono.PotionManager

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    FlameShock        = 49233,  -- 烈焰震击
    LavaBurst         = 60043,  -- 熔岩爆裂
    LightningBolt     = 49238,  -- 闪电箭
    ChainLightning    = 49271,  -- 闪电链
    FlametongueWeapon = 58790,  -- 火舌武器
    ElementalMastery  = 16166,  -- 元素掌握
    Volcano           = 1320276, -- 火山（元素系新终极天赋；地板技[@cursor]，40秒CD；09-29 目标位置变体-1321已删，客户端不支持地面技目标宏）
    FireNova          = 61657,  -- 火焰新星（AOE，需火系图腾在场，CD 10秒）
    FireElemental     = 2894,   -- 火元素图腾（终极爆发，召唤火元素宠物，CD 10分钟）
    FireElementalTrinket = 1275836, -- 职业饰品替换版火元素（时光服饰品；与2894二选一，CD两者都查、按名施放通用）
    SearingTotem      = 58704,  -- 灼热图腾（火系单体远程图腾；火元素不可用时>8码回退，type=spell 按名施放自动取最高等级）
    MagmaTotem        = 58734,
    TotemOfWrath      = 57722,
    Thunderstorm      = 59159,  -- 雷霆风暴（现免天赋普通技能；回蓝+AOE，插雕文57253不击退）
    Bloodlust         = 2825,   -- 嗜血（团队急速爆发，可选入爆发宏）
    LightningShield   = 49281,  -- 闪电之盾
    WaterShield       = 57960,  -- 水之护盾
    Hex               = 51514,  -- 妖术
    WindShear         = 57994,  -- 风剪（打断）
    FrostShock        = 49236,  -- 冰霜震击（瞬发，丝血收尾用；标准 3.3.5 最高级 ID）
    CallOfElements    = 66842,  -- 元素的召唤
    GCD               = 61304,
    StartAttack       = 6603,
    -- 独立的种族与嗜血席位，不附加装备
    BurstMacro        = -320,
    BurstMacroLust    = -321,
    EngineeringGlove  = -322,  -- 工程手套独立席位（10-12 方案乙：从填充宏/爆发宏拆出，主循环带急速门推荐）
    -- 焦点/鼠标烈焰震击 multidot 宏席位（多目标保火震覆盖）
    FocusFlameShock     = -601,
    MouseoverFlameShock = -602,
}

-- 常用爆发 Buff ID（判断是否处于爆发期，爆发期不刷水盾）
local BURST_BUFF_IDS = {
    64701,  -- 元素掌握
    2825,   -- 嗜血
    32182,  -- 英勇
    26297,  -- 狂暴（巨魔）
    33697,  -- 血性狂怒（兽人）
    54758,  -- 工程加速手套
}

-- ============================================================
-- 辅助函数（通用判定见 Util 公共工具层）
-- ============================================================

local function Known(id)
    local skills = LiuyueChrono.RotationSkills
    if skills then
        local name = Util.SpellName(id) or (id==S.Volcano and "火山")
        return name and skills.Learned(name, id)
    end
    return not IsSpellKnown or IsSpellKnown(id)
end

local CROWDCONTROL = { 9484, 9485, 10955, 118, 12824, 12825, 12826, 28271, 28272, 710, 18647, 3355, 14308, 14309, 6770, 2070, 11297, 51724, 51514, 2637, 18657, 18658, 20066, 6213, 6215, 2094, 1776, 5782, 6358, 28270, 61305, 61721, 61780 }
local function CharmedAlly(unit)
    return UnitIsCharmed and UnitIsCharmed(unit) and UnitIsPlayer(unit)
        and ((UnitInRaid and UnitInRaid(unit)) or (UnitInParty and UnitInParty(unit)))
end
local function Controlled(unit)
    if CS.HasAnyDebuff then return CS:HasAnyDebuff(unit,CROWDCONTROL) end
    for _, spellID in ipairs(CROWDCONTROL) do
        if (CS:GetDebuff(unit, spellID, "HARMFUL") or 0) ~= 0 then return true end
    end
    return false
end

-- 对焦点、指向和小怪分别计时。没有可靠血量斜率时沿用原有的血量门槛。
local samples, cleanAt = {}, 0
local function LifeEstimate(unit, now)
    local guid, hp = UnitGUID(unit), UnitHealth(unit)
    if not guid or not hp or hp<=0 then return end
    if now>=cleanAt then
        cleanAt=now+8
        for id,s in pairs(samples) do if now-s.at>6 then samples[id]=nil end end
    end
    local s=samples[guid]
    if not s or hp>s.hp or now-s.at>6 then
        samples[guid]={at=now,hp=hp}
        return
    end
    if now-s.at>=1 then
        s.rate=(s.hp-hp)/(now-s.at)
        s.hp,s.at=hp,now
    end
    if s.rate and s.rate>0 then return hp/s.rate end
end

-- 只采信本人本次施法后 1 秒内的不同受击者。样本只能下调智能群攻计数。
local probe
local cycle = {}
local pack, seen, extraUnits = {}, {}, {"focus","mouseover","boss1","boss2","boss3","boss4","boss5",
    "party1target","party2target","party3target","party4target"}
local function RecordChain(event,dest,now)
    if event=="SPELL_CAST_SUCCESS" then
        local target=UnitGUID("target")
        probe=nil
        if target and (not dest or dest==target) and UnitAffectingCombat("player") then
            local group={}
            for guid,p in pairs(seen) do
                if p.reached then group[guid]={x=p.x,y=p.y} end
            end
            if group[target] then probe={at=now,guid=target,group=group,hits={},count=0} end
        end
    elseif event=="SPELL_DAMAGE" and probe and now-probe.at<=1 and dest and not probe.hits[dest] then
        probe.hits[dest]=true
        probe.count=probe.count+1
    end
end

local function AddEnemy(unit,n)
    local guid=UnitGUID(unit)
    if not guid or seen[guid] or not UnitCanAttack("player",unit) or UnitIsDeadOrGhost(unit) then return n end
    local p=pack[n+1] or {}
    pack[n+1],seen[guid]=p,p
    p.guid,p.unit,p.reached,p.x,p.y,p.map,p.risk=guid,unit,nil,nil,nil,nil,nil
    if UnitPosition then
        local x,y,_,map=UnitPosition(unit)
        if x and y then p.x,p.y,p.map=x,y,map end
    end
    return n+1
end
local function Unsafe(unit)
    return not UnitAffectingCombat(unit) or CharmedAlly(unit) or APL:IsAOEIgnoredUnit(unit) or Controlled(unit)
end

-- 先看首跳，再沿可达的单位检查后续弹跳。不能在凑够群攻数量时提前结束安全检查。
local function InspectPack(now,moving,targetLife)
    for guid in pairs(seen) do seen[guid]=nil end
    local n=AddEnemy("target",0)
    if n==0 then probe=nil; return 0,false,0,0,false end
    for unit in pairs(APL.activePlates or {}) do n=AddEnemy(unit,n) end
    for _,unit in ipairs(extraUnits) do n=AddEnemy(unit,n) end
    -- 在震击冷却期间持续观察指定副目标，等到可补时已有血量样本。
    if LiuyueChrono:GetSpecConfig("multidotFlameShock") then
        for i=1,2 do
            local unit=extraUnits[i]
            if UnitCanAttack("player",unit) and UnitAffectingCombat(unit) and not UnitIsUnit(unit,"target") then
                LifeEstimate(unit,now)
            end
        end
    end
    local main=pack[1]
    if moving or (probe and (now-probe.at>7 or probe.guid~=main.guid)) then probe=nil end
    main.reached=0
    for i=2,n do
        local p=pack[i]
        if not main.x or not p.x or (main.x==0 and main.y==0 and p.x==0 and p.y==0) then
            if CheckInteractDistance(p.unit,1) or CheckInteractDistance(p.unit,3) then
                p.reached=1
            elseif APL.activePlates and APL.activePlates[p.unit] and IsSpellInRange
                and IsSpellInRange(Util.SpellName(S.LightningBolt) or "闪电箭",p.unit)==1 then
                -- 远程姓名板在射程内但位置未知，仅作为风险检查，不当作可靠的额外命中。
                p.risk=true
            end
        end
    end
    -- 有坐标才扩展跳点。未提供坐标时使用交互距离估算，不能把整个副本当成一个怪群。
    for depth=0,2 do
        local advanced=false
        for i=1,n do
            local a=pack[i]
            if a.reached==depth and a.x then
                for j=2,n do
                    local p=pack[j]
                    if not p.reached and p.x and a.map==p.map
                        and not (a.x==0 and a.y==0 and p.x==0 and p.y==0)
                        and (a.x-p.x)^2+(a.y-p.y)^2<=144 then
                        p.reached=depth+1
                        advanced=true
                    end
                end
            end
        end
        if not advanced then break end
    end
    local count,safe,near,sum,localSafe=0,true,0,0,true
    for i=1,n do
        local p=pack[i]
        local close=CheckInteractDistance(p.unit,3)
        if close or p.reached or p.risk then
            if Unsafe(p.unit) then
                if p.reached or p.risk then safe=false end
                if close then localSafe=false end
                probe=nil
            else
                if p.reached then
                    count=count+1
                    if probe then
                        local old=probe.group[p.guid]
                        if not old or (old.x==nil)~=(p.x==nil)
                            or (old.x and (old.x-p.x)^2+(old.y-p.y)^2>9)
                            or (GetUnitSpeed(p.unit) or 0)>0 then probe=nil end
                    end
                end
                if close then
                    near=near+1
                    local life=i==1 and targetLife or LifeEstimate(p.unit,now) or targetLife
                    sum=sum+math.min(60,life)
                end
            end
        end
    end
    local effective=count
    if probe then
        for id in pairs(probe.group) do
            if not seen[id] or not seen[id].reached then probe=nil; break end
        end
        -- 已打满基础三跳时，不能据此否定玩家设置的四/五目标起用阈值。
        if probe and now-probe.at>1 and probe.count<3 and probe.hits[main.guid] then
            effective=math.min(count,probe.count)
        end
    end
    return count,safe,near,near>0 and sum/near or targetLife,localSafe,effective
end

local wrathGlyph, stormGlyph, sunwellSet = false, false, false
local gearCheckedAt = -math.huge
local function RefreshGear(now)
    if now - gearCheckedAt < 2 then return end
    gearCheckedAt = now
    wrathGlyph, stormGlyph = false, false
    if GetGlyphSocketInfo then
        for slot = 1, 6 do
            local enabled, _, _, spell = GetGlyphSocketInfo(slot)
            if enabled and enabled ~= 0 then
                if spell == 63280 or spell == 63926 then wrathGlyph = true end
                if spell == 62132 or spell == 62133 then stormGlyph = true end
            end
        end
    end
    local sunwellPieces = 0
    for _, slot in ipairs({ 6, 8, 9 }) do
        local item = GetInventoryItemID("player", slot)
        if item == 34437 or item == 34542 or item == 34566 then sunwellPieces = sunwellPieces + 1 end
    end
    sunwellSet = sunwellPieces >= 2
    -- 大地之怒（2008，四件奖励 1262427）。只供玩家主动选择验证，默认不改动单体循环。
    local pieces=0
    for _,slot in ipairs({9,6,3,7,1,10,8,5}) do
        local id=GetInventoryItemID("player",slot)
        if id and id>=257667 and id<=257674 then pieces=pieces+1 end
    end
    cycle.earthSet=pieces>=4
end

-- 火槽已由 ReadFireTotem 检查，只需再检查土、水、风。
local function CountTotems(fireName, now)
    local count = fireName and 1 or 0
    for slot = 2, 4 do
        local active, name, start, duration = GetTotemInfo(slot)
        if active and name and name ~= ""
            and not (start and duration and duration > 0 and start + duration <= now) then
            count = count + 1
        end
    end
    return count
end

local fireTotemStart, fireTotemName, fireTotemStanding = nil, nil, false
local fireTotemX, fireTotemY, fireTotemMap
local function ReadFireTotem(now, moving)
    if not GetTotemInfo then return nil, false, false, false end
    local active, name, start, duration = GetTotemInfo(1)
    if not active or not name or name == "" or (start and duration and duration > 0 and start + duration <= now) then
        fireTotemStart, fireTotemName = nil, nil
        return nil, false, false, false
    end
    if start ~= fireTotemStart or name ~= fireTotemName then
        fireTotemStart, fireTotemName = start, name
        fireTotemStanding = start and now - start <= 0.75 and not moving
        fireTotemX, fireTotemY, fireTotemMap = nil, nil, nil
        if fireTotemStanding and UnitPosition then
            local x, y, _, map = UnitPosition("player")
            fireTotemX, fireTotemY, fireTotemMap = x, y, map
        end
    elseif moving then
        fireTotemStanding = false
    end
    local nearTotem = fireTotemStanding
    if fireTotemX and fireTotemY and UnitPosition then
        local x, y, _, map = UnitPosition("player")
        if x and y and map == fireTotemMap then
            nearTotem = (x - fireTotemX)^2 + (y - fireTotemY)^2 <= 4
        end
    end
    return name, name:find("火元素", 1, true) ~= nil, name:find("熔岩图腾", 1, true) ~= nil, nearTotem
end

-- 元素萨爆发目标判据（IsBurstTarget）：在 IsBossFight 基础上排除「普通训练假人/木桩」，
-- 只放行英雄假人 + 真 Boss（遭遇/世界Boss/稀有精英/骷髅级）。明确“小怪和非英雄训练假人不推荐
-- 火山/元素掌握/火元素/饰品/手套/种族爆发”——普通假人血少秒杀，浪费火山尤其火元素(10分钟CD)。
-- 复用外部传入的 isBoss（IsBossFight 结果），仅在目标是假人时细分英雄/普通，其余保持 isBoss 判断。
-- 注：不动公共 APL:IsBossFight（全专精+药水共用），只在本专精收紧 burstOK，避免误伤其他专精与假人测试。
local function ElemBurstTarget(isBoss)
    if not isBoss then return false end
    local name = UnitName("target") or ""
    if name == "英雄训练假人" or name == "英雄木桩"
        or name == "英雄训练木桩" or name == "Heroic Training Dummy" then
        return true                                  -- 英雄假人：够肉，可当爆发目标测试
    end
    if string.find(name, "假人", 1, true) or string.find(name, "木桩", 1, true)
        or string.find(string.lower(name), "dummy", 1, true) then
        return false                                 -- 普通假人/木桩：排除
    end
    return true                                      -- 真 Boss（非假人）：保持 isBoss 判断
end

local function AuraUp(remain)
    return remain and remain ~= 0
end

local function NeedsSecondaryFlameShock(unit, name, gcd)
    if not UnitExists(unit) or UnitIsUnit(unit, "target") or not UnitCanAttack("player", unit)
        or UnitIsDeadOrGhost(unit) or not UnitAffectingCombat(unit) or IsSpellInRange(name, unit) ~= 1
        or CharmedAlly(unit) or Util.HPPercent(unit) < 35 or APL:IsDotIgnoredUnit(unit) then return false end
    local policy = LiuyueChrono.TargetPolicy
    if not APL.dotUsesPolicy and policy and not policy:ShouldDot(UnitName(unit),unit) then return false end
    local minimum=LiuyueChrono.Tuning and LiuyueChrono:Tuning("shockLife")
        or tonumber(LiuyueChrono:GetSpecConfig("shockLife")) or 0
    if minimum<=0 then
        -- 智能档按三次跳伤预算，正数仍采用玩家填写的最低余命。
        minimum=math.max(5,9/(1+(UnitSpellHaste and UnitSpellHaste("player") or 0)/100))
    end
    local life=LifeEstimate(unit,GetTime())
    if life and life<minimum then return false end
    local remaining = CS:GetDebuffMine(unit, S.FlameShock) or 0
    return remaining ~= -1 and remaining - gcd <= 0.25 and not Controlled(unit)
end

local function MultidotFlameShock(gcd)
    local name = Util.SpellName(S.FlameShock)
    if not name or not IsSpellInRange then return nil end
    if NeedsSecondaryFlameShock("focus", name, gcd) then return S.FocusFlameShock end
    if NeedsSecondaryFlameShock("mouseover", name, gcd) then return S.MouseoverFlameShock end
end

local function KarazhanEncounter()
    if GetInstanceInfo and select(8, GetInstanceInfo()) == 532 and LiuyueChrono:GetConfig("bossStratsEnabled") then
        local id = LiuyueChrono.currentEncounterID
        if not (LiuyueChrono:GetConfig("disabledBosses") or {})["elemental:" .. tostring(id)] then return id end
    end
end

local function LavaFlight(near)
    -- 馆长日志中出手到命中约 0.33–0.70 秒。未拿到精确距离时保留近/远两档。
    return (near and 0.3 or 0.6) + math.min(0.2, (GetNetStats and select(4, GetNetStats()) or 0) / 1000)
end

-- 是否处于爆发期（有任一爆发 buff；-1 哨兵视为存在）
local function InBurstWindow()
    for _, buffId in ipairs(BURST_BUFF_IDS) do
        local rem = CS:GetBuff("player", buffId, "HELPFUL")
        if rem > 0 or rem == -1 then
            return true
        end
    end
    return false
end

-- 嗜血及同类团队急速增益。
-- 嗜血 2825 / 英勇 32182 / 时间扭曲 80353 / 远古狂乱 90355
local BLOODLUST_BUFF_IDS = { 2825, 32182, 80353, 90355 }
local function HasBloodlust()
    for _, buffId in ipairs(BLOODLUST_BUFF_IDS) do
        local rem = CS:GetBuff("player", buffId, "HELPFUL")
        if rem > 0 or rem == -1 then
            return true
        end
    end
    return false
end

local FE_CD = 600
local feSummonedTime, feReadySince = nil, nil
local feOfferUntil, feRetryAt = 0, 0
local lastFireElementalOut = false
local feGuardUntil, feKilledAt = 0, -math.huge
local feLongCD = {}
local call = {offerUntil=0,retryAt=0}

local function ResetFireMemory()
    feSummonedTime, feReadySince, feOfferUntil, feRetryAt = nil, nil, 0, 0
    feLongCD[S.FireElemental], feLongCD[S.FireElementalTrinket] = nil, nil
end

local function RememberFire(start)
    if not feSummonedTime or math.abs(start - feSummonedTime) > 5 then ResetFireMemory() end
    feSummonedTime, feReadySince, feOfferUntil = start, nil, 0
    feGuardUntil = start + 5
end

-- 未知技能的冷却 API 可能返回空值。曾经读到长冷却的那一项必须明确恢复。
local function FireCD(id, observe)
    local start, duration, enabled = GetSpellCooldown(id)
    if not start or not duration then return feLongCD[id] and math.huge or 0 end
    local cd = start > 0 and duration > 0 and math.max(0, start + duration - GetTime()) or 0
    if enabled == 0 and cd == 0 and feLongCD[id] then return math.huge end
    if observe and cd > 30 then feLongCD[id] = true end
    return cd
end
local function FireCooldown(observe)
    return math.max(FireCD(S.FireElemental, observe), FireCD(S.FireElementalTrinket, observe))
end
local volcanoRetryAt = 0
local trinketWaitAt, trinketWaitSlot, trinketWaitItem
local function ResetVolcano()
    cycle.volcanoExpectTime, volcanoRetryAt, cycle.volcanoWaitAt, cycle.volcanoTarget, cycle.volcanoLockUntil = nil, 0, nil, nil, nil
    cycle.volcanoPotionAt=nil
    trinketWaitAt, trinketWaitSlot, trinketWaitItem = nil, nil, nil
end

-- 时光服同名物品可能有不同光环。没有完整目录时也能区分常见法强触发和主动槽。
local passivePowerAura = {
    [30626]=38348, [40255]=60494, [40682]=60064, [256068]=1259908,
}
local onUsePowerAura = { [255126]=1265532, [46087]=64525 }
local function PowerAura(id, info)
    local aura = passivePowerAura[id] or onUsePowerAura[id]
    if aura then return CS:GetBuff("player",aura,"HELPFUL") or 0 end
    if info and info.cat=="spell_power" then
        for _, spell in ipairs(info.spells or {}) do
            local left = CS:GetBuff("player",spell,"HELPFUL") or 0
            if left>0 then return left end
        end
    end
    return 0
end
local function AllowTrinket(id)
    if not id or passivePowerAura[id] then return false end
    local db = LiuyueChrono.Trinkets
    local info = db and db.ByItem and db:ByItem(id)
    if info and (info.kind=="INTERNAL" or info.kind=="NO_CD") then return false end
    -- 增益先于冷却返回时，不重复推荐同一件主动饰品。
    return PowerAura(id,info)<=0
end
local function PowerWindow()
    local db = LiuyueChrono.Trinkets
    local cloak = CS:GetBuff("player",55637,"HELPFUL") or 0
    local remaining = cloak>0 and cloak or nil
    local passive = false
    for slot=13,14 do
        local id = GetInventoryItemID("player",slot)
        local info = db and db.ByItem and db:ByItem(id)
        if passivePowerAura[id] or (info and info.kind=="INTERNAL" and info.cat=="spell_power") then
            passive = true
        end
        local left = PowerAura(id,info)
        if left>0 then remaining=math.min(remaining or left,left) end
    end
    return remaining,passive
end

-- 公共调度器按可用性和模式发出装备建议。仅对马上转好的主动槽留一个短窗口，
-- 不将公共冷却当成交过饰品，也不为了另一个槽的共享冷却一直等。
local function PendingTrinket(now, window)
    local L = LiuyueChrono
    if not L.IsTrinketEnabled or not GetInventoryItemCooldown then return false end
    for slot=13,14 do
        if L:IsTrinketEnabled(slot) then
            local item = GetInventoryItemID("player",slot)
            local db = L.Trinkets
            if AllowTrinket(item)
                and ((GetItemSpell and GetItemSpell(item)) or (db and db.IsOnUse and db:IsOnUse(item))) then
                local start,duration,enabled = GetInventoryItemCooldown("player",slot)
                local left = start and duration and start+duration-now or 0
                if enabled~=0 and enabled~=false and start and start>0 and left>0 and left<=window then
                    if trinketWaitSlot~=slot or trinketWaitItem~=item or not trinketWaitAt then
                        trinketWaitSlot, trinketWaitItem, trinketWaitAt = slot, item, now
                    end
                    return now-trinketWaitAt < math.min(0.4,window)
                end
            end
        end
    end
    trinketWaitAt, trinketWaitSlot, trinketWaitItem = nil, nil, nil
    return false
end

local function VolcanoPlacement()
    local value = LiuyueChrono:GetSpecConfig("volcanoPlacement")
    return value==2 and 2 or value==3 and 3 or 1
end
local appliedPlacement
local function VolcanoAimOK()
    if (appliedPlacement or VolcanoPlacement())~=3 then return true end
    local u="mouseover"
    return UnitExists(u) and UnitCanAttack("player",u) and not UnitIsDeadOrGhost(u)
        and UnitAffectingCombat(u) and not Controlled(u) and not APL:IsAOEIgnoredUnit(u)
end

local burstMacroTime, lastBurstMacroOffer = 0, -math.huge
local combatStartTime, pullSpellPower
local lastEmHasteUp = false

-- 只接受实际施法事件。震击成功与目标减益回执之间不排入填充闪电箭。
local feFrame = CreateFrame("Frame")
feFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
feFrame:RegisterEvent("ENCOUNTER_END")
feFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
feFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
feFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
feFrame:SetScript("OnEvent", function(_, kind, ...)
    if kind=="PLAYER_TARGET_CHANGED" or kind=="GROUP_ROSTER_UPDATE" then
        probe=nil
        if kind=="PLAYER_TARGET_CHANGED" then cycle.lavaWaitAt,cycle.lavaWaitGUID=nil,nil end
        return
    end
    if kind=="PLAYER_REGEN_ENABLED" then
        cycle.recallAt=combatStartTime and GetTime() or nil
        cycle.holdTotems,cycle.hexAt,cycle.hexGUID=nil,nil,nil
        probe,cycle.lavaWaitAt,cycle.lavaWaitGUID=nil,nil,nil
        for id in pairs(samples) do samples[id]=nil end
        cycle.shockTarget,cycle.shockAt,cycle.boltAt=nil,nil,nil
        combatStartTime, pullSpellPower, feReadySince = nil, nil, nil
        ResetVolcano()
        cycle.sawLust,cycle.ringWindow,cycle.gloveAt,cycle.potAt=nil,nil,nil,nil
        burstMacroTime,cycle.finChainDone,cycle.finChainCasting,cycle.finFrostDone,cycle.finTargetGUID=0,false,false,false,nil
        return
    end

    if kind == "ENCOUNTER_END" then
        local success = select(5, ...)
        if success == 1 or success == true then
            feKilledAt = GetTime()
            ResetFireMemory()
        end
        return
    end
    if not LiuyueChrono:IsSpecListening("elemental") or not CombatLogGetCurrentEventInfo then return end
    local _, event, _, source, _, _, _, dest, _, _, _, spellID, spellName = CombatLogGetCurrentEventInfo()
    if source==UnitGUID("player") and (spellID==S.ChainLightning or spellName=="闪电链") then
        RecordChain(event,dest,GetTime())
        return
    end
    if source==UnitGUID("player") and (spellID==S.Volcano or spellName=="火山") then
        if event=="SPELL_CAST_START" or event=="SPELL_CAST_SUCCESS" then
            cycle.volcanoExpectTime, cycle.volcanoWaitAt = nil, nil
            cycle.volcanoLockUntil = GetTime() + (event=="SPELL_CAST_START" and math.max(1,Util.CastTime(S.Volcano)+0.3) or 0.7)
        elseif event=="SPELL_CAST_FAILED" then
            cycle.volcanoLockUntil = nil
        end
        return
    end
    if event ~= "SPELL_CAST_SUCCESS" or source ~= UnitGUID("player") then return end
    if spellID==36936 and cycle.recallAt and not UnitAffectingCombat("player") then
        cycle.holdTotems,cycle.recallAt=true,nil
        return
    end
    if spellID==S.FlameShock or spellName=="烈焰震击" then
        cycle.shockTarget,cycle.shockAt=dest,GetTime()
    elseif spellID==S.LightningBolt or spellName=="闪电箭" then
        cycle.boltAt=GetTime()
    elseif spellID == S.FireElemental or spellID == S.FireElementalTrinket then
        RememberFire(GetTime())
    elseif spellID == S.CallOfElements then
        call.offerUntil, call.retryAt = 0, GetTime() + 15
        call.offeredBeforePull = false
    end
end)

-- 在公共装备管理器的冷却、模式和熔断之后，才选择元素萨的智能窗口。
local function LastChance(left,period,wait)
    return left and left>0 and left<999 and (left<=15 or (left>=period and left%period<=wait))
end
local function HasteClips(cast,rating)
    if not cast or cast<=0 then return false end
    local K=CR_HASTE_SPELL or 20
    local bonus=GetCombatRatingBonus and GetCombatRatingBonus(K) or 0
    local delta=GetCombatRatingBonusForCombatRatingValue and GetCombatRatingBonusForCombatRatingValue(K,rating)
    if not delta or delta<=0 then delta=rating/32.79 end -- 80 级换算
    return cast*(100+bonus)/(100+bonus+delta)<1
end
local function RingClips(cast,now)
    if not cast or cast<=0 then return false end
    if not cycle.descAt or now-cycle.descAt>15 then
        cycle.descAt=now
        local describe=GetSpellDescription or (C_Spell and C_Spell.GetSpellDescription)
        local desc=describe and describe(1334288) or ""
        cycle.ringPct=tonumber(desc:match("急速提高(%d+)%%") or desc:match("施法速度提高(%d+)%%"))
        cycle.ringRating=tonumber(desc:match("急速等级提高(%d+)点") or desc:match("急速提高(%d+)点"))
    end
    if cycle.ringPct then return cast/(1+cycle.ringPct/100)<1 end
    if cycle.ringRating then return HasteClips(cast,cycle.ringRating) end
    -- 未取得技能说明时只保护已经接近一秒的读条，不猜测橙戒的加成数值。
    return cast<1.10
end
local function ShouldUseRing(mode,now,ready,finish,remaining,period)
    if mode~="smart" then return mode=="cd" end
    local elapsed=now-(ready or now)
    if finish or LastChance(remaining,period or 120,12) then return true end
    local strategy=tonumber(LiuyueChrono:GetSpecConfig("elementalRing")) or 1
    local lust=HasBloodlust()
    if strategy==2 and lust then return true end
    if strategy==3 and lust and elapsed<45 then return LastChance(remaining,period or 120,45-elapsed) end
    if elapsed>=12 then return true end
    if strategy~=2 and RingClips(Util.CastTime(S.LightningBolt),now) then return false end
    if strategy==3 then return cycle.sawLust==true end
    return strategy==1 and (lust or cycle.ringWindow)
end
local function Gloves(aux,now,boltCast,life)
    if not aux.CheckGloves or not LiuyueChrono:IsGlovesEnabled() or CS:GetGlovesCD()~=0 then
        cycle.gloveAt=nil
        return
    end
    local plan=LiuyueChrono.CDPlan
    if HasBloodlust() and LiuyueChrono:GetSpecConfig("glovesNoBloodlust")~=false then
        cycle.gloveAt=nil
        return
    end
    cycle.gloveAt=cycle.gloveAt or now
    local cap=plan and plan.HoldMax and plan:HoldMax() or 15
    local release=LastChance(life,60,cap) or now-cycle.gloveAt>=cap
        or (plan and plan.InExecuteWindow and plan:InExecuteWindow())
    if not release and HasteClips(boltCast,340) then return end
    return aux:CheckGloves(true,release)
end

-- 智能战斗药才对齐火山。只短留已转好的第二瓶，不等待尚在冷却的药，也不阻塞地面技能。
local function CombatPotion(now,age,queue,life,boltCast,atVolcano,volcanoSoon)
    local L=LiuyueChrono
    if not PM or not PM.CheckCombatPotion then return end
    local kind=L:GetConfig("combatPotion")
    local smart=(L:GetConfig("potion2Mode") or "auto")=="auto"
    if atVolcano and not smart then return end
    if not kind or kind=="none" or L:GetConfig("autoCombatPotion")==false then cycle.potAt=nil; return end
    local burstCD=math.min(Util.CD(S.ElementalMastery,queue),Util.BurstReadyCD(true))
    local burstRemain=burstMacroTime>0 and math.max(0,20-(now-burstMacroTime)) or 0
    local hp=Util.HPPercent("target")
    local potionWindow
    if smart then
        local item=PM:GetPotionItemID(kind)
        if CS.GetBagItemCD and (CS:GetBagItemCD(item) or 0)>0 then cycle.potAt=nil; return end
        cycle.potAt=cycle.potAt or now
        local waited=now-cycle.potAt
        local urgent=hp<=30 or life<=15 or waited>=12
        local second=PM.IsPrePotUsed and PM:IsPrePotUsed()
        if not urgent and kind=="speed" and HasteClips(boltCast,500) then return end
        if not urgent and not atVolcano and second and volcanoSoon and waited<5 then return end
        potionWindow=urgent or atVolcano or nil
    end
    return PM:CheckCombatPotion({
        potionType=kind, inBossFight=true, combatTime=age, HpPct=hp,
        ShadowDanceCD=burstCD, ShadowDanceDur=burstRemain, ShadowDanceAllowed=true,
        elementalWindow=potionWindow,
    })
end

-- 脱战巡检、旧的自行开怪路径和战中补盾共用同一份设置。
local Prep={}
function Prep.Shield()
    if LiuyueChrono:GetSpecConfig("autoWaterShield")==false then return end
    return LiuyueChrono:GetSpecConfig("elementalLightningShield") and S.LightningShield or S.WaterShield
end
function Prep.Imbue(has,ms)
    local mode=tonumber(LiuyueChrono:GetSpecConfig("flameImbue")) or 1
    if mode==6 then return false end
    return not has or has==0 or (mode<=4 and type(ms)=="number" and ms>0 and ms<mode*300000)
end
function Prep.Due(key,left)
    local mode=tonumber(LiuyueChrono:GetSpecConfig(key)) or 1
    if mode==1 then return true end
    if not left or left<=0 then return false end
    return left<=(key=="shieldPull" and 4.5 or 3)+(mode-2)*0.5
end
function Prep.Bolt(left,cast)
    local mode=tonumber(LiuyueChrono:GetSpecConfig("boltPull")) or 1
    if mode==2 or (cycle.boltAt and GetTime()-cycle.boltAt<4) then return false end
    -- 自定阈值也不能早于实际读条，避免高急速时提前命中。
    local actual=Util.CastTime(S.LightningBolt)
    if actual>0 then cast=math.min(actual,cast) end
    if mode>=3 then cast=math.min(cast,1.5+(mode-3)*0.5) end
    return left>0 and left<=cast
end
function Prep.Missing()
    local id=Prep.Shield()
    if not id or not Known(id) or (IsUsableSpell and not IsUsableSpell(id)) or AuraUp(CS:GetBuff("player",49284,"HELPFUL"))
        or AuraUp(CS:GetBuff("player",id,"HELPFUL")) then return end
    return id
end
-- 只在刚结束的战斗后短暂提示，保留召唤物和战前布置。收回后等待新目标或倒数再铺。
function Prep.Recall(left)
    if left>0 or UnitAffectingCombat("player") or (IsEncounterInProgress and IsEncounterInProgress())
        or (UnitCanAttack("player","target") and not UnitIsDeadOrGhost("target")) then
        cycle.recallAt,cycle.holdTotems=nil,nil
        return false
    end
    if not cycle.recallAt or not GetTotemInfo or LiuyueChrono:GetSpecConfig("autoTotems")==false
        or not LiuyueChrono:GetSpecConfig("recallAfterFight") then return false end
    local now=GetTime()
    if now-cycle.recallAt>7 or now<feGuardUntil then return false end
    local any=false
    for slot=1,4 do
        local active,name,start=GetTotemInfo(slot)
        if active then
            if not name or name=="" or name:find("元素",1,true) or (start and start>cycle.recallAt) then
                cycle.recallAt=nil
                return false
            end
            any=true
        end
    end
    if not any then cycle.recallAt=nil; return false end
    return now-cycle.recallAt>=1.5
end
function Prep.Hold(left)
    return left<=0 and cycle.holdTotems and LiuyueChrono:GetSpecConfig("recallAfterFight")
        and not (UnitCanAttack("player","target") and not UnitIsDeadOrGhost("target"))
end

-- 只处理玩家指定的团员，不改当前目标，不给普通敌人自动上妖术。
function Prep.Hex(unit)
    if not CharmedAlly(unit) or UnitIsDeadOrGhost(unit) or not UnitCanAttack("player",unit)
        or Controlled(unit) or not IsSpellInRange or IsSpellInRange(Util.SpellName(S.Hex) or "妖术",unit)~=1 then return end
    local now=GetTime()
    if cycle.hexGUID~=UnitGUID(unit) then cycle.hexGUID,cycle.hexAt=UnitGUID(unit),nil end
    if not cycle.hexAt or now-cycle.hexAt>6 then cycle.hexAt=now end
    if now-cycle.hexAt<1.2 then return unit=="focus" and -603 or -604 end
end

local function Choice(key,name,order,values,desc,default,scale,offset)
    scale,offset=scale or 1,offset or 0
    return {
        type="select",name=name,order=order,values=values,desc=desc,
        get=function()
            local v=tonumber(LiuyueChrono:GetSpecConfig(key))
            local index=v and (v-offset)/scale
            return index and values[index] and index or default
        end,
        set=function(_,i)
            if values[i] then LiuyueChrono:SetSpecConfig(key,i*scale+offset) end
        end,
    }
end

local function GetNextSpell()
    local now = GetTime()
    local window = Util.CastWindow()
    local configured = LiuyueChrono
    local autoTotems = configured:GetSpecConfig("autoTotems") ~= false
    local allowFireTotem = autoTotems or configured:GetSpecConfig("fireTotemOnly")==true
    RefreshGear(now)
    local gcd = CS:GetSpellCD(S.GCD) or 0
    local casting = UnitCastingInfo("player")
    local queue = casting and Util.GCDCover(gcd) or gcd
    local function ready(id) return Util.CD(id, queue) <= window end

    local inCombat = UnitAffectingCombat("player")
    if inCombat then cycle.holdTotems,cycle.recallAt=nil,nil end
    local moving = GetUnitSpeed("player") > 0
    local nearTarget = CheckInteractDistance("target", 3)
    local fireName, feOut, magmaOut, nearTotem = ReadFireTotem(now, moving)
    if feOut and not lastFireElementalOut then
        local start = fireTotemStart and fireTotemStart > 0 and fireTotemStart or feSummonedTime or now
        if start > feKilledAt then RememberFire(start) end
    end
    lastFireElementalOut = feOut
    local feGuard = now < feGuardUntil
    local searingOut=fireName and fireName:find("灼热图腾",1,true)
    local realCD
    if feSummonedTime then
        if now - feSummonedTime >= FE_CD then
            ResetFireMemory()
        else
            realCD = FireCooldown(true)
            if not feOut and not feGuard and realCD <= window
                and (feLongCD[S.FireElemental] or feLongCD[S.FireElementalTrinket]) then
                ResetFireMemory()
            end
        end
    end

    if not autoTotems then
        -- 只撤销尚未执行的推荐，不清除手动火元素的召唤时间及真实冷却记录。
        call.offerUntil, call.retryAt, call.count, call.offeredBeforePull = 0, 0, nil, false
    end
    local function needCall()
        if not autoTotems or moving or feOut or feGuard or magmaOut or not GetTotemInfo
            or (casting and queue > window) then return false end
        local count = CountTotems(fireName, now)
        if count >= 3 then
            call.offerUntil, call.retryAt, call.count = 0, 0, nil
            call.offeredBeforePull = false
            return false
        end
        -- 开战前只显示过提示、实际没放，进战后立即给一次补放机会。
        if inCombat and call.offeredBeforePull then
            call.offerUntil, call.retryAt, call.offeredBeforePull = 0, 0, false
        end
        -- 配置少于三根、施法失败或图腾数据延迟时不能连续占住输出。
        if call.count and count < call.count then call.retryAt = 0 end
        call.count = count
        if now >= call.offerUntil and now < call.retryAt then return false end
        if not ready(S.CallOfElements) or not Known(S.CallOfElements) then return false end
        if now >= call.offerUntil then
            call.offerUntil, call.retryAt = now + 1.5, now + 15
            call.offeredBeforePull = not inCombat
        end
        return true
    end

    local shield=Prep.Missing()
    local hasWrath = AuraUp(CS:GetBuff("player", 63283, "HELPFUL"))
    local function needWrath()
        return autoTotems and wrathGlyph and not hasWrath and not feOut and not feGuard and not magmaOut and not searingOut
            and not (fireName and fireName:find("天怒图腾", 1, true)) and Known(S.TotemOfWrath)
    end

    local spellPower = GetSpellBonusDamage and GetSpellBonusDamage(3) or 0
    if not inCombat then
        combatStartTime, pullSpellPower, feReadySince = nil, nil, nil
        ResetVolcano()
        cycle.sawLust,cycle.ringWindow,cycle.gloveAt,cycle.potAt=nil,nil,nil,nil
        burstMacroTime = 0
        cycle.finChainDone, cycle.finChainCasting, cycle.finFrostDone, cycle.finTargetGUID = false, false, false, nil
        if GetWeaponEnchantInfo then
            local enchanted, remaining = GetWeaponEnchantInfo()
            if Prep.Imbue(enchanted,remaining) and Known(S.FlametongueWeapon) then
                return S.FlametongueWeapon
            end
        end
        local timer=configured.Prepull or configured.HealPrepull
        local left=timer and timer:Remain() or 0
        if shield and Prep.Due("shieldPull",left) then return shield end
        if not Prep.Hold(left) and Prep.Due("totemPull",left) then
            if needCall() then return S.CallOfElements end
            if needWrath() then return S.TotemOfWrath end
        end
        if PM then
            local prePot = PM:CheckPreCombatPotion({
                potionType = configured:GetConfig("preCombatPotion"),
                inCombat = false,
                EstTotalT = configured:GetConfig("manualBossTime") or 999,
            })
            if prePot then return prePot end
        end
        -- 允许倒数预读由 Preparation 单独处理。自行开怪优先火震，避免预读后重复排闪电箭。
        if UnitExists("target") and UnitCanAttack("player","target") and not UnitIsDeadOrGhost("target") then
            if casting or (cycle.boltAt and now-cycle.boltAt<0.8) then return -761 end
            local shock=configured:GetSpecConfig("enableFlameShock") and Known(S.FlameShock)
            local skills=configured.RotationSkills
            if shock and ready(type(shock)=="number" and shock or S.FlameShock)
                and (not skills or not skills.Allowed or skills.Allowed("elemental",S.FlameShock))
                and (not IsSpellInRange or IsSpellInRange(Util.SpellName(S.FlameShock) or "烈焰震击","target")~=0)
                and (CS:GetDebuffMine("target",S.FlameShock) or 0)==0 then return S.FlameShock end
            if not moving then return S.LightningBolt end
        end
        return S.StartAttack
    end

    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        feReadySince = nil
        return S.StartAttack
    end
    if not combatStartTime then
        combatStartTime, pullSpellPower = now, spellPower
    end
    local combatAge = now - combatStartTime
    -- 手动点圈期间不重复按火山，也不让其他攻击取消落点。
    if SpellIsTargeting and SpellIsTargeting() then return -761 end
    if configured:GetSpecConfig("autoWindShear") and Util.TargetIsCasting() and ready(S.WindShear) and Known(S.WindShear) then
        return S.WindShear
    end

    if configured:GetSpecConfig("hexCharmed") and not moving and not casting and ready(S.Hex)
        and Known(S.Hex) and (not IsUsableSpell or IsUsableSpell(S.Hex)) then
        local hex=Prep.Hex("focus") or Prep.Hex("mouseover")
        if hex then return hex end
    end
    if CharmedAlly("target") then return -761 end

    -- 读条队列中的法术会消耗瞬发，不能把尚未同步的光环算到后续技能上。
    local consumingInstant = casting and (casting == Util.SpellName(S.LightningBolt)
        or casting == Util.SpellName(S.ChainLightning) or casting == Util.SpellName(S.LavaBurst))
    local emInstant = not consumingInstant and AuraUp(CS:GetBuff("player", 16166, "HELPFUL"))
    local emHaste = AuraUp(CS:GetBuff("player", 64701, "HELPFUL"))
    if emHaste and not lastEmHasteUp then burstMacroTime = now end
    lastEmHasteUp = emHaste
    local lavaCast = math.max(Util.CastTime(S.LavaBurst), 0.1)
    local lavaCasting = casting and casting == Util.SpellName(S.LavaBurst)
    local lavaCD = lavaCasting and 8 or Util.CD(S.LavaBurst, queue)
    local flameRaw = CS:GetDebuffMine("target", S.FlameShock) or 0
    local flame = flameRaw == -1 and 8 or math.max(0, flameRaw - queue)
    if cycle.shockAt and cycle.shockTarget and cycle.shockTarget==UnitGUID("target") then
        if flameRaw>0 or now-cycle.shockAt>=0.7 then cycle.shockAt,cycle.shockTarget=nil,nil
        elseif flameRaw==0 then flame=8 end
    end
    local flight = LavaFlight(nearTarget)
    local flameRank = configured:GetSpecConfig("enableFlameShock") and Known(S.FlameShock)
    local skills = configured.RotationSkills
    local autoFlame = flameRank and (not skills or not skills.Allowed or skills.Allowed("elemental", S.FlameShock))
    local flameReady = autoFlame and ready(type(flameRank) == "number" and flameRank or S.FlameShock)
    local lavaKnown = Known(S.LavaBurst) and (not skills or not skills.Allowed or skills.Allowed("elemental",S.LavaBurst))
    local lavaInstant = emInstant and lavaKnown and lavaCD <= window and (flame > lavaCD+flight or not autoFlame)
    local lavaReady = lavaKnown and lavaCD <= window
        and (lavaInstant or (not moving and (flame > lavaCD+lavaCast+flight or not autoFlame)))
    local chainCast = math.max(Util.CastTime(S.ChainLightning), 0.1)
    local boltCast = Util.CastTime(S.LightningBolt)
    local nextGCD = math.max(1,1.5/(1+(UnitSpellHaste and UnitSpellHaste("player") or 0)/100))
    local filler = math.max(boltCast,nextGCD)
    local impact = lavaCD + (lavaInstant and 0 or lavaCast) + flight
    if cycle.lavaWaitGUID~=UnitGUID("target") or lavaCD<=window or lavaCD>1 or lavaCasting then
        cycle.lavaWaitAt,cycle.lavaWaitGUID=nil,nil
    end

    local targetName = UnitName("target")
    local targetLife = Util.TargetDeadTime()
    local mode = configured:GetAOEMode()
    local manualAOE = mode == "aoe"
    local intelligentAOE = mode == "smart" and configured:GetSpecConfig("smartAOE")
    local chainBonus = (sunwellSet and configured:GetSpecConfig("sunwellSingleChain") ~= false)
        or (cycle.earthSet and configured:GetSpecConfig("earthSingleChain")==true)
    local chainCount,chainSafe,nearCount,packLife,nearSafe,actualCount=InspectPack(now,moving,targetLife)
    local chainLimit=math.max(2,math.min(5,tonumber(configured:GetSpecConfig("chainMinimum")) or 2))
    local chainAOE = chainSafe and (manualAOE or (mode=="smart" and configured:GetSpecConfig("smartChainLightning")
        and (actualCount or 0)>=chainLimit))
    local novaAOE = nearSafe and configured:GetSpecConfig("enableFireNova") ~= false and (magmaOut or feOut)
        and (manualAOE or (intelligentAOE and nearTotem and nearCount >= 3))
    local inAOE = manualAOE or chainAOE or novaAOE
    local chainReady = chainSafe and ready(S.ChainLightning) and Known(S.ChainLightning)
        and (not skills or not skills.Allowed or skills.Allowed("elemental",S.ChainLightning))
    local karazhan = KarazhanEncounter()
    local bossFight = APL:IsBossFight()
    local confirmedBoss = ElemBurstTarget(bossFight)
    local autoBurst = configured:GetSpecConfig("autoBurst")~=false
    local burstOK = autoBurst and (confirmedBoss or configured:GetSpecConfig("autoBurstNonBoss")) and Util.SceneBurstOK()
    local isAddPhase = (karazhan == 662 and targetName == "无法安息的骷髅")
        or (karazhan == 657 and (targetName == "恶魔之链" or targetName == "恶魔小鬼"))
    local magtheridon = configured.currentEncounterID == 651 and GetInstanceInfo
        and select(8, GetInstanceInfo()) == 544 and configured:GetConfig("bossStratsEnabled")
        and not (configured:GetConfig("disabledBosses") or {})["elemental:651"]
    isAddPhase = isAddPhase or (magtheridon and targetName ~= "玛瑟里顿")

    local volcanoRank = Known(S.Volcano)
    local volcanoCD = Util.CD(type(volcanoRank)=="number" and volcanoRank or S.Volcano, queue)
    local volcanoCasting = casting and casting==Util.SpellName(S.Volcano)
    local volcanoEnabled = configured:GetSpecConfig("autoVolcano") and burstOK and not isAddPhase and volcanoRank
        and (not skills or not skills.Allowed or skills.Allowed("elemental", S.Volcano))
    local volcanoAim = volcanoEnabled and volcanoCD<=5 and VolcanoAimOK()
    local volcanoReady = volcanoAim and not volcanoCasting and now >= (cycle.volcanoLockUntil or 0)
        and not moving and (not UnitChannelInfo or not UnitChannelInfo("player")) and (not casting or queue <= window)
        and volcanoCD <= window and targetLife >= 5
    local targetGUID=UnitGUID("target")
    -- 读填充技能时只暂停推荐，不能每一发都把等触发的计时重新归零。
    if cycle.volcanoTarget~=targetGUID or not volcanoEnabled or volcanoCD>window or volcanoCasting then
        cycle.volcanoExpectTime, cycle.volcanoWaitAt, cycle.volcanoTarget = nil,nil,targetGUID
        cycle.volcanoPotionAt=nil
    end
    if not burstOK or isAddPhase or not allowFireTotem or not configured:GetSpecConfig("useFireElemental") then
        feReadySince, feOfferUntil, feRetryAt = nil, 0, 0
    end
    local aux=configured.AuxManager
    local function equipment(trinketWindow,group)
        if burstOK and not isAddPhase and aux and aux.CheckEquipment then
            return aux:CheckEquipment("elemental",nil,nil,nil,false,trinketWindow,group,window)
        end
    end
    local function trinketBeforeCast()
        local item=equipment(true,"trinket")
        if item then return item end
        if aux and aux.CheckEquipment and PendingTrinket(now,window) then return -761 end
    end
    local feReady = allowFireTotem and configured:GetSpecConfig("useFireElemental") and burstOK
        and not isAddPhase and not feOut and not feGuard and targetLife>8
        and (not feSummonedTime or now-feSummonedTime>=FE_CD)
    if feReady then
        feReady = (Known(S.FireElemental) or Known(S.FireElementalTrinket))
            and (realCD or FireCooldown(false))-queue<=window
            and (not skills or not skills.Allowed or skills.Allowed("elemental",S.FireElemental))
    end
    if not feReady then feReadySince=nil end
    local firstMoroes = karazhan == 653 and targetName == "莫罗斯" and combatAge < 5 and chainSafe and chainCount >= 3
    -- 只在下一发填充会挤掉续火震的机会时提前补。队列已从火震剩余与熔岩冷却两边扣除。
    local protectLava=autoFlame and lavaKnown and targetLife>impact
    local refreshNow=protectLava and flame<=impact and not lavaReady and not lavaCasting
        and (lavaCD<=window or (lavaCD<=filler+nextGCD and (flame<=filler+nextGCD or lavaCD<filler+nextGCD-window)))
    -- 副目标震击和冰震共享冷却。读不到基础冷却时按六秒保守估计。
    local shockCD=autoFlame and GetSpellBaseCooldown and GetSpellBaseCooldown(S.FlameShock)
    shockCD=shockCD and shockCD>0 and math.min(6,shockCD/1000) or 6
    local reserveShock=protectLava and flame<=impact and lavaCD<shockCD+nextGCD
    -- 熔岩未学或暂不能施放时，不让恒为零的 CD 永久阻塞火山。
    local volcanoFits = not lavaKnown or lavaCasting or lavaCD > Util.CastTime(S.Volcano)
        or firstMoroes or (not lavaReady and combatAge>=5 and (not flameReady or flame>lavaCast+flight))
    -- 单体优先本人的烈焰震击与熔岩爆裂，保留莫罗斯群怪的先手火山。
    if not firstMoroes and flameReady and (targetLife>=3 or feOut) and (flame<=0 or refreshNow) then return S.FlameShock end
    if not firstMoroes and lavaReady and not inAOE and combatAge<4 then return S.LavaBurst end
    local powerLeft, passivePower
    if feReady or volcanoReady then powerLeft,passivePower=PowerWindow() end
    local snapshot = spellPower>pullSpellPower or powerLeft~=nil
    local fireWindow = feReady and (flame>0 or not autoFlame)
        and (not casting or queue<=window) and not (UnitChannelInfo and UnitChannelInfo("player"))
    if feReady then feReadySince=feReadySince or now end
    local fireDue = fireWindow and (snapshot or now-feReadySince>=3 or combatAge>=10 or targetLife<=13)
    local lust=HasBloodlust()
    cycle.sawLust=cycle.sawLust or lust
    cycle.ringWindow=emHaste or feOut or (burstMacroTime>0 and now-burstMacroTime<12)
    local fireUrgent = fireDue and powerLeft and powerLeft<=math.max(1.5,Util.CastTime(S.Volcano))+queue+0.3
        and (now<feOfferUntil or now>=feRetryAt)
    if not volcanoFits then cycle.volcanoExpectTime=nil end
    if volcanoReady and volcanoFits and now>=volcanoRetryAt and not fireUrgent then
        -- 未进实际排队窗口时不锁定地面技。公共冷却结束或主动槽刚转好时再次核对。
        local smart = configured:GetSpecConfig("volcanoTiming")~=2
        local align = smart and passivePower and not snapshot and not firstMoroes and targetLife>13
        cycle.volcanoWaitAt=cycle.volcanoWaitAt or now
        if not cycle.volcanoExpectTime or now<=cycle.volcanoExpectTime+0.35 then
            local item=trinketBeforeCast()
            if item then return item end
        end
        if cycle.volcanoExpectTime or not align or now-cycle.volcanoWaitAt>=3 then
            -- 宏未执行或背包回执延迟时，药水不能连续占住火山。
            if bossFight and not cycle.volcanoExpectTime and queue<=window
                and (not cycle.volcanoPotionAt or now-cycle.volcanoPotionAt<0.6) then
                local pot=CombatPotion(now,combatAge,queue,targetLife,boltCast,true)
                if pot then
                    cycle.volcanoPotionAt=cycle.volcanoPotionAt or now
                    return pot
                end
            end
            if queue<=window then cycle.volcanoExpectTime=cycle.volcanoExpectTime or (now+queue) end
            if not cycle.volcanoExpectTime or now-cycle.volcanoExpectTime<=2 then return S.Volcano end
            cycle.volcanoExpectTime,cycle.volcanoWaitAt,volcanoRetryAt=nil,nil,now+8
        end
    end

    if flameReady and (targetLife >= 3 or feOut) and (
        flame <= 0 or (lavaKnown and lavaCD <= window and flame <= impact and not lavaInstant)
        or refreshNow) then
        return S.FlameShock
    end

    local wantEM = burstOK and not isAddPhase and configured:GetSpecConfig("useElementalMastery") ~= false
        and not emInstant and not emHaste and not casting and ready(S.ElementalMastery) and Known(S.ElementalMastery)
    -- 元素掌握额外提供约 15% 急速。站定时避开低于 1 秒的读条，跑位瞬发和收尾例外。
    if wantEM and configured:GetSpecConfig("protectMasteryHaste")~=false and not moving
        and targetLife>8 and boltCast>0 and boltCast/1.15<1 then wantEM=false end
    if wantEM and not fireUrgent and ((moving and ((lavaKnown and lavaCD <= window and (flame > lavaCD+flight or not autoFlame)) or (chainAOE and chainReady)))
        or (not moving and ((not lust and lavaReady) or (chainAOE and chainReady)))) then
        return S.ElementalMastery
    end

    if emInstant and chainAOE and chainReady and chainCount >= 3 then return S.ChainLightning end
    if lavaReady and not fireUrgent then return S.LavaBurst end

    -- 普通补图腾照常执行。已有法强窗口或正在召唤时，避免与火元素抢火槽。
    local protectFire = fireDue and (now<feOfferUntil or (snapshot and now>=feRetryAt))
    if not protectFire and (targetLife>3 or nearCount>=4 or packLife>10) and needCall() then return S.CallOfElements end

    if PM and bossFight and burstOK and not isAddPhase and not fireUrgent then
        local combatPotion=CombatPotion(now,combatAge,queue,targetLife,boltCast,false,
            volcanoAim and not moving and now>=volcanoRetryAt and targetLife>=5)
        if combatPotion then return combatPotion end
    end

    local useLust = configured:GetSpecConfig("useBloodlust")
    local canLust = useLust and not lust and (ready(S.Bloodlust) and Known(S.Bloodlust)
        or (ready(32182) and Known(32182))) and not AuraUp(CS:GetBuff("player", 57723, "HARMFUL"))
        and not AuraUp(CS:GetBuff("player", 57724, "HARMFUL"))
    local allowBurstMacro = not casting and burstOK and not fireUrgent and not isAddPhase and now - lastBurstMacroOffer >= 1.5
        and (volcanoCD > window or not configured:GetSpecConfig("autoVolcano") or now < volcanoRetryAt or combatAge >= 5)
    -- 种族和嗜血保留各自席位。主动饰品只交给逐槽调度，避免绕过手动档。
    local raceReady=false
    if allowBurstMacro and configured:GetConfig("auxRacial")~=false and configured:GetConfig("auxRacialMode")~="manual"
        and skills and skills.LearnedRacial and UnitRace then
        local rc=configured.Racial
        local mode=rc and rc.CFG and rc.CFG().mode
        if mode~="off" then
            local race=select(2,UnitRace("player"))
            local label=race=="Orc" and "血性狂怒" or race=="Troll" and "狂暴" or race=="Dwarf" and "石像形态" or race=="Human" and "狮心"
            local id=label and skills.LearnedRacial(label)
            raceReady=id and ready(id) and (not IsUsableSpell or IsUsableSpell(id))
        end
    end
    if allowBurstMacro and (raceReady or canLust) then
        lastBurstMacroOffer, burstMacroTime = now, now
        return canLust and S.BurstMacroLust or S.BurstMacro
    end

    -- 火山即将转好时也要先核对法强饰品。连续给出推荐不等于成功，沿用公共逐槽退让。
    if fireDue then
        if now<feOfferUntil then return S.FireElemental end
        if now>=feRetryAt then
            local item=not fireUrgent and trinketBeforeCast()
            if item then return item end
            feOfferUntil,feRetryAt=now+2,now+7
            return S.FireElemental
        end
    end

    -- 火山即将就绪时智能档留给下一次地面技。卡 CD、收尾与防少开仍走公共规则。
    local reserve=volcanoAim and not moving and targetLife>=5 and now>=volcanoRetryAt
    local trinketWindow
    if reserve then trinketWindow=false end
    local item=equipment(trinketWindow)
    if item then return item end
    if burstOK and not isAddPhase and aux then
        local other=Gloves(aux,now,boltCast,targetLife) or (aux.CheckBombs and aux:CheckBombs())
        if other then return other end
    end
    local mana = Util.ManaPercent()
    if configured:GetSpecConfig("autoThunderstorm") and ready(S.Thunderstorm) and Known(S.Thunderstorm) then
        local stormAOE = nearSafe and (manualAOE or intelligentAOE) and nearCount >= 2
        if (stormAOE and stormGlyph)
            or (nearSafe and mana < (tonumber(configured:GetSpecConfig("stormMana")) or 40) and (stormGlyph or (not nearTarget and APL:GetEnemyCountRaw(8) == 0))) then
            return S.Thunderstorm
        end
    end

    if novaAOE and ready(S.FireNova) and Known(S.FireNova) then return S.FireNova end
    if chainAOE and chainReady and (not moving or emInstant) then return S.ChainLightning end

    if autoTotems and not moving and not feOut and not feGuard
        and (not feReady or (now >= feOfferUntil and now < feRetryAt)) then
        local meleePack = nearSafe and (manualAOE or intelligentAOE) and nearTarget
            and (nearCount>=4 or (nearCount>=2 and packLife>10))
        if meleePack and not magmaOut and not searingOut and ready(S.MagmaTotem) and Known(S.MagmaTotem) then return S.MagmaTotem end
        if not meleePack and targetLife>3 and needWrath() then return S.TotemOfWrath end
        if not fireName and nearCount<2 and ready(S.SearingTotem) and targetLife>25 and (nearTarget or Util.WithinYardsStrict("target", 20)) and Known(S.SearingTotem) then
            return S.SearingTotem
        end
    end

    -- 焦点和鼠标指向由玩家指定，分散站位时也能补火震，无需闪电链或新星判定成立。
    if mode ~= "single" and not reserveShock and flameReady and not feOut and not feGuard
        and configured:GetSpecConfig("multidotFlameShock") then
        local secondary = MultidotFlameShock(queue)
        if secondary then return secondary end
    end

    if shield and not InBurstWindow() then return shield end
    if moving then
        if emInstant then return S.LightningBolt end
        if not reserveShock and configured:GetSpecConfig("movingFrostShock") and ready(S.FrostShock) and Known(S.FrostShock) then
            return S.FrostShock
        end
        return S.StartAttack
    end

    local finisher = not inAOE and configured:GetSpecConfig("executeFinisher") and Util.HPPercent("target") < 3
    local newFinTarget = finisher and UnitGUID("target") or nil
    if newFinTarget ~= cycle.finTargetGUID then
        cycle.finChainDone, cycle.finChainCasting, cycle.finFrostDone, cycle.finTargetGUID = false, false, false, newFinTarget
    end
    if finisher and not cycle.finChainDone then
        if casting == Util.SpellName(S.ChainLightning) then
            cycle.finChainCasting = true
        elseif cycle.finChainCasting then
            cycle.finChainCasting, cycle.finChainDone = false, true
        elseif chainReady then
            return S.ChainLightning
        else
            cycle.finChainDone = true
        end
    end
    if finisher and cycle.finChainDone and not cycle.finFrostDone then
        if not reserveShock and ready(S.FrostShock) and Known(S.FrostShock) then
            return S.FrostShock
        end
        cycle.finFrostDone = true
    end
    if mode ~= "aoe" and chainBonus and chainCount == 1 and chainReady and mana > 40
        and lavaCD > chainCast + window and targetLife > chainCast + 1 then
        return S.ChainLightning
    end
    -- 只在单体填充位等很短的队列空隙。冷却数据冻结时不续等，恢复正常填充。
    if not inAOE and not emInstant and lavaKnown and lavaCD>window and lavaCD<=math.min(1,window+0.5)
        and filler-lavaCD>=0.55 and targetLife>impact and (not autoFlame or flame>impact)
        and (not IsSpellInRange or IsSpellInRange(Util.SpellName(S.LavaBurst),"target")~=0)
        and (not IsUsableSpell or IsUsableSpell(S.LavaBurst)) then
        cycle.lavaWaitAt,cycle.lavaWaitGUID=cycle.lavaWaitAt or (now+queue), targetGUID
        if now-cycle.lavaWaitAt<0.55 then return -761 end
    end
    return S.LightningBolt
end

-- ============================================================
-- 元素萨专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local ELEMENTAL_ACTIONS = {
    {49233, "macro", "/startattack\n/cast 烈焰震击"},
    {60043, "macro", "/startattack\n/cast 熔岩爆裂"},
    {49271, "macro", "/startattack\n/cast 闪电链"},
    {49238,  "macro", "#showtooltip 闪电箭\n/cast 闪电箭\n/cqs"},  -- 填充闪电箭（10-12：移除萨隆邪铁炸弹+工程手套——炸弹改手动丢、手套移出 → 独立席位 -322 带急速门）
    {1320276, "macro", "#showtooltip 火山\n/startattack\n/cast [@cursor] 火山"},
    {61657, "macro", "/startattack\n/cast 火焰新星"},
    {2894, "macro", "/startattack\n/cast 火元素图腾"},
    {58704, "macro", "/startattack\n/cast 灼热图腾"},
    {58734, "macro", "/startattack\n/cast 熔岩图腾"},
    {57722, "spell", "天怒图腾"},
    {59159, "macro", "/startattack\n/cast 雷霆风暴"},
    {58790, "macro", "/cast 火舌武器\n/use 16"},
    {57960, "macro", "/cast [@player] 水之护盾"},
    {49281, "macro", "/cast [@player] 闪电之盾"},
    {57994, "macro", "/startattack\n/cast 风剪"},
    {66842, "macro", "/startattack\n/cast 元素的召唤"},
    {49236, "macro", "/startattack\n/cast 冰霜震击"},
    {16166,  "spell", "元素掌握"},
    -- 焦点/鼠标烈焰震击 multidot 宏席位（多目标保火震覆盖）
    {-601, "macro", "#showtooltip 烈焰震击\n/startattack\n/cast [@focus,harm,nodead] 烈焰震击"},
    {-602, "macro", "#showtooltip 烈焰震击\n/startattack\n/cast [@mouseover,harm,nodead] 烈焰震击"},
    {-603, "macro", "#showtooltip 妖术\n/cast [@focus,harm,nodead] 妖术"},
    {-604, "macro", "#showtooltip 妖术\n/cast [@mouseover,harm,nodead] 妖术"},
    -- 药水席位（PM 统一调度，4 个 ID 与 PotionManager 的 POTION_SEATS 一致；按 preCombatPotion/combatPotion 配置选）
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
    {-221,   "macro", "/use 不灭药水"},
    {-222,   "macro", "/use 狂野魔精药水"},
    {-320,   "macro", "#showtooltip\n/cast 狂暴(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)"},
    {-321,   "macro", "#showtooltip\n/cast 嗜血\n/cast " .. (Util.SpellName(32182) or "英勇")},
    {-322,   "macro", "#showtooltip\n/use 10\n/cqs"},  -- 工程手套独立席位（10-12 方案乙：主循环带急速门推荐，对齐 v1.8 P05）；CS:GetGlovesCD 已内建无手套→999 及用后自愈认领
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("elemental", {
    meta = {
        class = "SHAMAN", tab = 1, order = 1, label = "元素萨",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 雷霆风暴(现免天赋普通技能，元素萨人人会，保底锚点)、火山(元素系新终极天赋)、元素掌握(31点天赋)
            { tab = 1, spellID = 59159, name = "雷霆风暴" },
            { tab = 1, spellID = 1320276, name = "火山" },
            { tab = 1, spellID = 16166, name = "元素掌握" },
        },
    },
    ActionEntries = ELEMENTAL_ACTIONS,
    AllowTrinket = AllowTrinket,
    Preparation = Prep,
    ShouldUseRing = ShouldUseRing,
    -- 只在组建动作表时改内置宏。自定义宏不改写，战斗内调整由现有脱战重建流程处理。
    NormalizeAction = function(action)
        if action[1]~=S.Volcano then return action end
        appliedPlacement=VolcanoPlacement()
        if action[3]~="#showtooltip 火山\n/startattack\n/cast [@cursor] 火山" then return action end
        if appliedPlacement==2 then
            return {S.Volcano,"macro","#showtooltip 火山\n/startattack\n/cast 火山"}
        elseif appliedPlacement==3 then
            return {S.Volcano,"macro","#showtooltip 火山\n/stopmacro [@mouseover,noexists][@mouseover,noharm][@mouseover,dead]\n/startattack\n/cast [@cursor] 火山"}
        end
        return action
    end,
    name = "小六月（萨满-元素）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            useElementalMastery = true,
            useBloodlust = false,
            autoVolcano = true,
            volcanoPlacement = 1,
            volcanoTiming = 1,
            protectMasteryHaste = true,
            autoTotems = true,
            fireTotemOnly = false,
            useFireElemental = true,
            autoThunderstorm = true,
            stormMana = 40,
            chainMinimum = 2,
            elementalRing = 1,
            elementalLightningShield = false,
            flameImbue = 1,
            shieldPull = 1,
            totemPull = 1,
            boltPull = 1,
            recallAfterFight = false,
            hexCharmed = false,
            earthSingleChain = false,
            autoWaterShield = true,
            autoWindShear = true,
            smartAOE = true,
            enableFireNova = true,
            smartChainLightning = true,
            sunwellSingleChain = true,
            enableFlameShock = true,
            multidotFlameShock = true,
            autoBurstNonBoss = false,
            executeFinisher = true,
            movingFrostShock = true,
        }
    end,

    GetOptions = function()
        return {
            autoTotems = {
                type = "select", name = "图腾策略", order = 1.5,
                values = {"常规图腾","仅火元素","全部手动"},
                desc = "常规图腾会补元素的召唤和输出图腾。仅火元素由你手动插普通图腾。前两档均需开启自动爆发和自动火元素才会召唤火元素。全部手动仍可使用火焰新星。",
                get = function()
                    if LiuyueChrono:GetSpecConfig("autoTotems")~=false then return 1 end
                    return LiuyueChrono:GetSpecConfig("fireTotemOnly") and 2 or 3
                end,
                set = function(_,v)
                    LiuyueChrono:SetSpecConfig("fireTotemOnly",v==2)
                    LiuyueChrono:SetSpecConfig("autoTotems",v==1 or v==true)
                end,
            },
            eleHeader = {
                type = "header",
                name = "【元素萨专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "关闭后不再自动使用火山、火元素、元素掌握和进攻装备等爆发。普通图腾、打断、烈焰震击和熔岩爆裂照常。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            useElementalMastery = {
                type = "toggle",
                name = "自动元素掌握",
                desc = "分别识别瞬发和持续急速。站定时配合熔岩，跑位或群攻时也可为瞬发熔岩或闪电链开启。",
                order = 2.2,
                get = function() return LiuyueChrono:GetSpecConfig("useElementalMastery") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useElementalMastery", v) end,
            },
            protectMasteryHaste = {
                type = "toggle", name = "元素掌握急速保护", order = 2.3,
                desc = "站定时预估元素掌握后的闪电箭读条，低于 1 秒则暂缓。跑位瞬发和目标预计只剩 8 秒以内时放宽。",
                get = function() return LiuyueChrono:GetSpecConfig("protectMasteryHaste")~=false end,
                set = function(_,v) LiuyueChrono:SetSpecConfig("protectMasteryHaste",v==true) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "小怪战也自动开爆发（火山/饰品爆发宏/元素掌握），关闭则仅Boss战爆发",
                order = 2.5,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            useBloodlust = {
                type = "toggle",
                name = "爆发时开嗜血",
                desc = "允许在爆发时提示嗜血或英勇。团队有专人负责时请关闭。",
                order = 2.8,
                get = function() return LiuyueChrono:GetSpecConfig("useBloodlust") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useBloodlust", v) end,
            },
            autoVolcano = {
                type = "toggle",
                name = "自动火山",
                desc = "需要自动爆发。常规单体先打烈焰震击和熔岩爆裂，莫罗斯聚怪可先放火山。落点失败时暂时回到正常循环。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoVolcano") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoVolcano", v) end,
            },
            volcanoPlacement = {
                type = "select", name = "火山落点", order = 3.05,
                values = {"鼠标位置","手动点圈","指向敌人"},
                desc = "鼠标位置直接落地。手动点圈由你点击地面。指向敌人仅在鼠标指向已接战、未被控制且允许群攻的存活敌人时，在鼠标位置施放。社区版只显示建议，落点由玩家操作。",
                get = VolcanoPlacement,
                set = function(_,v)
                    LiuyueChrono:SetSpecConfig("volcanoPlacement",v==2 and 2 or v==3 and 3 or 1)
                    local button=LiuyueChrono.RotationButton
                    if button and button.OnSpecChanged then button:OnSpecChanged("elemental") end
                end,
            },
            volcanoTiming = {
                type = "select", name = "火山时机", order = 3.1,
                values = {"智能对齐","卡冷却"},
                desc = "智能档在有被动法强饰品时最多等 3 秒，期间继续输出。卡冷却不等被动触发。两档都会优先检查可用主动饰品，尊重装备手动设置和首领限制。",
                get = function() return LiuyueChrono:GetSpecConfig("volcanoTiming")==2 and 2 or 1 end,
                set = function(_,v) LiuyueChrono:SetSpecConfig("volcanoTiming",v==2 and 2 or 1) end,
            },
            useFireElemental = {
                type = "toggle",
                name = "自动火元素",
                desc = "需要自动爆发，图腾策略须为常规图腾或仅火元素。优先检查主动饰品和法强增益，短等后放行。首领击杀或确认冷却刷新后重新判断。",
                order = 3.2,
                get = function() return LiuyueChrono:GetSpecConfig("useFireElemental") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useFireElemental", v) end,
            },
            autoThunderstorm = {
                type = "toggle",
                name = "自动雷霆风暴",
                desc = "装有雷霆风暴雕文时，对近身多目标施放。低蓝时可回蓝，无雕文且附近有敌人时跳过以免击退。",
                order = 3.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoThunderstorm") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoThunderstorm", v) end,
            },
            elementalRing = Choice("elementalRing","智能橙戒时机",3.3,{"读条保护","配合嗜血","嗜血结束后"},
                "仅影响智能橙戒。默认避开接近一秒的闪电箭。配合嗜血优先在嗜血或英勇中开，结束后模式优先错开。没有嗜血时最多等 12 秒，收尾或会少开一次时提前用。",1),
            stormMana = Choice("stormMana","雷霆风暴回蓝",3.6,{"10%","20%","30%","40%","50%","60%","70%","80%","90%"},
                "法力低于此值时回蓝。无防击退雕文且附近有敌人时不放。有雕文的群攻使用不受回蓝阈值限制。",4,10),
            autoWaterShield = {
                type="select", name="自动护盾", order=4, values={"水之护盾","闪电之盾","不补盾"},
                desc="脱战准备和战斗中共用。保留大地之盾，爆发期间不抢输出。旧版关闭水盾的设置保留为不补盾。",
                get=function()
                    local id=Prep.Shield()
                    return id==S.WaterShield and 1 or id==S.LightningShield and 2 or 3
                end,
                set=function(_,i)
                    LiuyueChrono:SetSpecConfig("elementalLightningShield",i==2)
                    LiuyueChrono:SetSpecConfig("autoWaterShield",i==1 or i==2 or i==true)
                end,
            },
            flameImbue = Choice("flameImbue","火舌武器补附魔",4.1,{"5 分钟","10 分钟","15 分钟","20 分钟","仅失效","关闭"},
                "脱战时按主手附魔的剩余时间补火舌。仅失效不提前刷新。",1),
            shieldPull = Choice("shieldPull","战前补盾",4.2,{"常规巡检","倒数 4.5 秒","倒数 5 秒","倒数 5.5 秒","倒数 6 秒","倒数 6.5 秒"},
                "选择倒数后，脱战只在倒数末段补选定的护盾。战斗中仍按护盾设置执行。",1),
            totemPull = Choice("totemPull","战前补图腾",4.3,{"常规巡检","倒数 3 秒","倒数 3.5 秒","倒数 4 秒","倒数 4.5 秒","倒数 5 秒"},
                "按图腾策略补放。选中受保护首领时，只允许确认不会主动攻击的火图腾。",1),
            boltPull = Choice("boltPull","倒数闪电箭",4.4,{"按读条","关闭","1.5 秒","2 秒","2.5 秒","3 秒","3.5 秒"},
                "需在首领开怪保护中允许倒数预读。不会早于实际读条时长，严格进战模式下不预读。",1),
            recallAfterFight = {
                type="toggle",name="脱战收回图腾",order=4.6,
                desc="常规图腾且开启脱战巡检时生效。脱战 1.5 至 7 秒内，无敌对目标和倒数时收回旧图腾，保护火元素、土元素和新插的图腾。",
                get=function() return LiuyueChrono:GetSpecConfig("recallAfterFight")==true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("recallAfterFight",v==true) end,
            },
            hexCharmed = {
                type="toggle",name="妖术控制被心控队友",order=5.1,
                desc="进战后优先风剪，再对焦点或鼠标指向的被心控队友使用妖术。需要可攻击、在射程内且还未被控制，不切换目标。",
                get=function() return LiuyueChrono:GetSpecConfig("hexCharmed")==true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("hexCharmed",v==true) end,
            },
            autoWindShear = {
                type = "toggle",
                name = "自动打断",
                desc = "目标施法时自动风剪打断",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoWindShear") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoWindShear", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "按图腾与近身敌人数使用火焰新星和雷霆风暴。闪电链由独立开关控制。",
                order = 5.5,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            enableFireNova = {
                type = "toggle",
                name = "自动火焰新星",
                desc = "熔岩图腾或火元素图腾在场时使用。智能档需要图腾附近有群怪，群攻键允许手动优先。",
                order = 5.6,
                get = function() return LiuyueChrono:GetSpecConfig("enableFireNova") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFireNova", v) end,
            },
            smartChainLightning = {
                type = "toggle",
                name = "智能闪电链",
                desc = "有可跳转且未受控的副目标时使用闪电链。无法读取敌方相对位置时参考附近有效单位。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("smartChainLightning") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartChainLightning", v) end,
            },
            chainMinimum = Choice("chainMinimum","智能闪电链目标数",6.05,{"2 个","3 个","4 个","5 个"},
                "智能群攻按可能弹到的已接战敌人数判断。强制群攻、套装单体和收尾仍避开受控、未接战或禁止群攻的目标。",1,1,1),
            earthSingleChain = {
                type="toggle",name="大地之怒四件单体试用",order=6.2,
                desc="试用选项，默认关闭。集齐四件后只在蓝量和熔岩空档允许时插入闪电链。单体收益尚待实测。",
                get=function() return LiuyueChrono:GetSpecConfig("earthSingleChain")==true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("earthSingleChain",v==true) end,
            },
            sunwellSingleChain = {
                type = "toggle",
                name = "太阳井两件套单体闪电链",
                desc = "实际装备两件套时，在蓝量足够且不延误熔岩爆裂的空档插入闪电链。附近有被控或未接战单位时跳过。",
                order = 6.1,
                get = function() return LiuyueChrono:GetSpecConfig("sunwellSingleChain") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("sunwellSingleChain", v) end,
            },
            enableFlameShock = {
                type = "toggle",
                name = "自动维护烈焰震击",
                desc = "按熔岩的施法与飞行时间维护主目标火震，为下一发熔岩命中预留火震，避免副目标或移动冰震占用震击冷却。",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("enableFlameShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFlameShock", v) end,
            },
            multidotFlameShock = {
                type = "toggle",
                name = "焦点/鼠标指向烈焰震击",
                desc = "开启自动维护烈焰震击后，智能键和群体键优先补焦点，再补鼠标指向。只选射程内已接战、未受控且血量至少 35% 的副目标，按急速估算所需存活时间。强制单体或火元素在场时暂停。",
                order = 7.2,
                get = function() return LiuyueChrono:GetSpecConfig("multidotFlameShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("multidotFlameShock", v) end,
            },
            executeFinisher = {
                type = "toggle",
                name = "丝血收尾",
                desc = "Boss 血量低于 3% 时，单体填充位改打一套「闪电链→冰霜震击」抢击杀（短读条+瞬发，避免读满 2 秒闪电箭浪费）；只打一套，之后回闪电箭。若冰霜震击在冷却中则跳过不等。仅影响填充位，火震/熔岩/火山等常规优先级不变",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("executeFinisher") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("executeFinisher", v) end,
            },
            movingFrostShock = {
                type = "toggle",
                name = "移动补冰霜震击",
                desc = "移动时先使用可用的瞬发攻击，其余空档用冰霜震击。",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("movingFrostShock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("movingFrostShock", v) end,
            },
        }
    end,

    LearnedSkill = function(id)
        if id==S.FireElemental then return Known(S.FireElementalTrinket) end
    end,
    GetNextSpell = GetNextSpell,
})
