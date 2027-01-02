-- ============================================================
-- 辅助执行管理器（AuxManager）
-- 六类辅助动作统一数据/判定/席位/开关，全职业可单独拆分执行：
--   炸弹 / 手套 / 治疗石 = 卡CD类（APL:GetNextSpell 统一注入，全职业立即生效）
--   种族 / 装备         = 种族随爆发窗，主动饰品与橙戒由 CheckEquipment 独立调度
--   保命技能           = 手动席位（数据整理+按职业注册，不自动推荐，供场景机制/手动引用）
--   药水               = 委托 PotionManager（已全职业统一，本模块不重复实现）
-- 设计先例：盗贼三系 -112 手套炸弹卡CD（认领/乐观探测/SceneBurstOK/潜行门控），
--   本模块收编该机制推广全职业；手套认领状态 glovesEverUsed 留在 CombatState 不动。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.AuxManager = LiuyueChrono.AuxManager or {}
local Aux = LiuyueChrono.AuxManager

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local PM = LiuyueChrono.PotionManager

-- ============================================================
-- 数据层（全职业整理；保命技能ID初版按3.3.5标准，时光服差异待实测校准）
-- ============================================================

-- 近战专精白名单（按方案 key）：这些专精用「热力 → 萨隆邪铁」顺序。
-- 远程专精一律不用热力；近战冰（碎冰法贴身打法）按距离判近战。
Aux.MeleePlans = {
    subtlety = true, assassination = true, combat = true,
    feral_cat = true, feral_bear = true,
    retribution = true, protection = true, protection_warrior = true,
    arms_warrior = true, fury_warrior = true,
    frost_dk = true, blood_dk = true, unholy_dk = true,
    enhancement = true,
}

-- 当前是否近战语境：近战专精恒真；碎冰法看是否站近战位（8 码内）；其余为假
function Aux:IsMeleeContext()
    local plan = (LiuyueChrono.Registry and LiuyueChrono.Registry.ResolveActivePlan)
        and LiuyueChrono.Registry.ResolveActivePlan()
        or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
    local rot=plan and LiuyueChrono.Rotations and LiuyueChrono.Rotations[plan]
    plan=rot and rot.meta and rot.meta.baseSpec or plan
    if plan and self.MeleePlans[plan] then return true end
    -- 近战冰：站到近战位（8 码）就按近战处理；远程冰站远处自然为 false。
    -- 补充（2026-11-02 用户确认）：通用热力工程炸药是**以自身为中心、半径 15 码**的范围爆炸，
    -- 近战身位（贴身~8码）一定覆盖到目标，所以近战用热力不存在「半径够不到」的问题。
    if plan == "frost_mage" then
        if CheckInteractDistance and UnitExists("target") then
            return CheckInteractDistance("target", 3) == true
        end
    end
    return false
end

-- 工程炸弹（从高到低，优先高级；宏按名 /use 兼容，背包无货行静默失效）
-- 通用热力工程炸药（只近战席位 -113 使用；远程席位 -116 不含，门控要按席位过滤）
Aux.BOMB_HEAT_ID = 42641
Aux.BombItems = {
    { id = 42641, name = "通用热力工程炸药" },
    { id = 41119, name = "萨隆邪铁炸弹" },
}

-- 工程手套附魔（超级加速器）：使用效果挂在附魔上，/use 10 按装备槽触发
Aux.GloveSlot = 10

-- 种族爆发（收编 Util.RACE_BURST_IDS 同口径；Util 原表保留不动）：
-- 德莱尼纳鲁之赐20599/矮人石像20594/巨魔狂暴26297/兽人血怒20572+33697/
-- 血精灵奥术洪流三版本：法力28730/能量25046/符能50613
Aux.RacialIDs = { 20599, 20594, 26297, 20572, 33697, 28730, 25046, 50613 }

-- 主动饰品槽
Aux.TrinketSlots = { 13, 14 }

-- 全职业保命技能表（手动席位：spellID+中文名+备注；不自动推荐）
Aux.Defensives = {
    ROGUE = {
        { id = 26669, name = "闪避" },
        { id = 48659, name = "佯攻" },
        { id = 31224, name = "暗影斗篷" },
        { id = 26889, name = "消失" },
        { id = 14185, name = "伺机待发" },
    },
    MAGE = {
        { id = 43039, name = "寒冰护体" },
        { id = 1463,  name = "法力护盾" },
        { id = 45438, name = "寒冰屏障" },   -- 冰箱
        { id = 1953,  name = "闪现术" },
        { id = 66,    name = "隐形术" },
        { id = 543,   name = "防护火焰结界" },
        { id = 6143,  name = "防护冰霜结界" },
    },
    DRUID = {
        { id = 22812, name = "树皮术" },
        { id = 61336, name = "生存本能" },
        { id = 22842, name = "狂暴回复" },
        { id = 17116, name = "自然迅捷" },
        { id = 20484, name = "复生" },
    },
    DEATHKNIGHT = {
        { id = 48792, name = "冰封之韧" },
        { id = 48982, name = "符文分流" },
        { id = 48743, name = "天灾契约" },
        { id = 49028, name = "铜墙铁壁" },
        { id = 48707, name = "反魔法护罩" },
        { id = 49039, name = "巫妖之躯" },
    },
    WARRIOR = {
        { id = 871,   name = "盾墙" },
        { id = 12975, name = "破釜沉舟" },
        { id = 18499, name = "狂暴回复" },
        { id = 23920, name = "法术反射" },
    },
    PALADIN = {
        { id = 642,   name = "圣盾术" },
        { id = 498,   name = "圣佑术" },
        { id = 6940,  name = "神圣牺牲" },
        { id = 633,   name = "圣疗术" },
        { id = 10278, name = "保护之手" },
        { id = 1044,  name = "自由之手" },
    },
    HUNTER = {
        { id = 19263, name = "威慑" },
        { id = 5384,  name = "假死" },
        { id = 781,   name = "逃脱" },
        { id = 136,   name = "治疗宠物" },
    },
    SHAMAN = {
        { id = 30823, name = "萨满之怒" },
        { id = 16188, name = "自然迅捷" },
        -- 土元素图腾待实测校准ID后补
    },
    PRIEST = {
        { id = 586,   name = "渐隐术" },
        { id = 17,    name = "真言术：盾" },
        { id = 33206, name = "痛苦压制" },
        { id = 19236, name = "绝望祷言" },
        { id = 47788, name = "守护之魂" },
    },
    WARLOCK = {
        { id = 29858, name = "灵魂碎裂" },
        { id = 48018, name = "恶魔法阵：传送" },
        { id = 6229,  name = "暗影防护结界" },
        { id = 6789,  name = "死亡缠绕" },
    },
}

-- ============================================================
-- 席位常量（与 RotationButton COMMON_ACTIONS 公共席位一致）
-- ============================================================
Aux.SEAT_GLOVES      = -112   -- 纯手套（炸弹已拆出）
Aux.SEAT_BOMB        = -113   -- 炸弹独立（近战：热力 → 萨隆邪铁）
Aux.SEAT_BOMB_RANGED = -116   -- 远程专用（只萨隆邪铁，不含热力）
Aux.SEAT_RACIAL      = -114   -- 种族爆发独立
Aux.SEAT_HEALTHSTONE = -115   -- 治疗石
-- 饰品席位 = 装备槽正ID（13/14），与盗贼共享表同形，公共区首匹配

-- ============================================================
-- 认领/乐观探测状态（收编自盗贼，全职业通用）
-- 非工程代附手套/BOE炸弹 /use 静默失败不进CD → 不认领 → 探测窗口后30s再试，
-- 不恒推荐卡宏（窗口2s给玩家点击时机 + 30s冷却）。
-- ============================================================
local PROBE_WINDOW = 2
local PROBE_COOLDOWN = 30
local gloveProbeAt = -1000
local gloveProbeUntil = 0
local bombProbeAt = -1000
local bombProbeUntil = 0
local bombEverUsed = {}          -- bombID -> true（进过CD = /use 生效 = 认领）
-- 【11-20 用户需求】背包实际没炸弹时，推荐不会进 CD、也不会消耗，
--   表现为「图标一直挂着炸弹、按了没反应」。做法：连续 2 次推荐都没消耗 → 停推 30s。
local BOMB_VERIFY_SEC = 2.5      -- 推荐后多久检查一次是否真的用了
local BOMB_SKIP_SEC   = 30       -- 连续失败后停推多久
local bombStrikes     = 0        -- 连续未消耗次数（2 次即停推）
local bombRecItem     = nil
local bombRecTime     = 0
local bombRecBag      = 0
local bombRecAt       = 0        -- 本次「2.5s 校验窗」起点
local bombSkipUntil   = 0

-- 治疗石推荐熔断（独立于 PM）：2.5s背包无消耗 → 30s停推自愈
local HS_VERIFY_SEC = 2.5
local HS_SKIP_SEC = 30
local hsRecItem = nil
local hsRecTime = 0
local hsRecBag = 0
local hsSkipUntil = 0

-- ============================================================
-- 公共门控
-- ============================================================
-- 【11-14 用户定案】手套 / 炸弹只对首领目标用，小怪一律不用
local function isBossTarget()
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst then return burst:AllowedOnTarget() end
    local apl = LiuyueChrono.APL
    return apl and apl.IsTargetBossUnit and apl:IsTargetBossUnit() or false
end

local function sceneOK()
    return not (Util and Util.SceneBurstOK) or Util.SceneBurstOK()
end

-- 读条门控（保守起步）：手套/炸弹/主动饰品读条中按必被挡或断条，CastingRemain>0 不推
local function notCasting()
    return not (Util and Util.CastingRemain) or (Util.CastingRemain() <= 0)
end

-- 潜行门控：炸弹投掷破潜，潜行/消失中不推（IsStealthed 覆盖两态，1784 buff 兜底）
local function isStealthed()
    if IsStealthed and IsStealthed() then return true end
    return CS and ((CS:GetBuff("player", 1784, "HELPFUL|PLAYER") or 0) > 0)
end

-- 四个装备槽分别记录就绪时间。预测只决定是否短等，实际就绪始终由装备冷却判定。
local WARSONG_ITEM, WARSONG_SPELL = 292883, 1334288
local equipmentSeats = { [11]=-117, [12]=-118, [13]=13, [14]=14 }
local slots = { [11]={}, [12]={}, [13]={}, [14]={} }
local anchorUntil, channelHold = 0, 0
local anchors = {
    subtlety={51713,1284398,13877}, shadow={1299469},
    frost_mage={12472}, fire_mage={11129,12472}, arcane_mage={12042},
    combat={13750,13877}, assassination={51662}, feral_cat={50334}, balance={1309397,53201},
    fury_warrior={12292,1719}, arms_warrior={46924,1719}, retribution={31884},
    marksmanship={3045}, beast_mastery={19574,3045}, survival={3045},
    demonology={47241}, elemental={16166,2894}, enhancement={51533},
    frost_dk={51271}, unholy_dk={49206},
}
local function resetOffer(s)
    s.ready, s.untilAt, s.retry, s.tries = nil, nil, nil, nil
end
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
events:SetScript("OnEvent", function(_, event, unit, ...)
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        if slots[unit] then slots[unit] = {} end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit ~= "player" then return end
        local key = LiuyueChrono._currentSpecKey
        local rotation = LiuyueChrono.Rotations and LiuyueChrono.Rotations[key]
        local ids = anchors[key] or (rotation and rotation.meta and anchors[rotation.meta.baseSpec])
        for j = 1, select("#", ...) do
            local id = select(j, ...)
            if id == 1299469 or id == "暗言术：渊" then channelHold = GetTime()+2 end
            if ids then
                for _, spell in ipairs(ids) do
                    if id == spell or (type(id) == "string" and id == GetSpellInfo(spell)) then
                        anchorUntil = GetTime()+4
                    end
                end
            end
            for slot, s in pairs(slots) do
                if id and (id == s.spell or id == s.name or (slot <= 12 and id == WARSONG_SPELL)) then
                    resetOffer(s)
                    if slot <= 12 then s.usedAt = GetTime() end
                    s.retry = GetTime()+1.5
                end
            end
        end
    else
        anchorUntil, channelHold = 0, 0
        for k, s in pairs(slots) do
            if event == "PLAYER_ENTERING_WORLD" then slots[k] = {} else resetOffer(s) end
        end
    end
end)

local function readySlot(slot, now, retryMissing, queueAhead)
    local s = slots[slot]
    if not s.scanned and now >= (s.nextScan or 0) then
        local item = GetInventoryItemID("player",slot)
        s.item, s.scanned = item, true
        -- 初次读槽为空时可能还没收到装备数据。空戒指槽低频复查，换装事件仍即时重置。
        if not item and (slot<=12 or retryMissing) then s.scanned, s.nextScan = false, now+2 end
        if item then
            if GetItemSpell then s.name, s.spell = GetItemSpell(item) end
            if slot <= 12 then
                s.active = item == WARSONG_ITEM or s.spell == WARSONG_SPELL or s.name == "奏响战歌"
            else
                s.active = type(s.name) == "string" and s.name ~= ""
                -- 有些触发型饰品也返回技能名，不能据此当作可点击的主动效果。
                local db=LiuyueChrono.Trinkets
                local info=db and db.ByItem and db:ByItem(item)
                s.passive=info and (info.kind=="INTERNAL" or info.kind=="NO_CD")
                if retryMissing and not s.active and not s.passive then
                    -- 装备信息可能先于使用效果到达。只对已核实的主动效果补全，未知物品延后重查。
                    if item==33831 and info and info.kind=="ON_USE" then
                        s.name, s.spell, s.active = info.name, info.spells[1], true
                    else
                        s.scanned, s.nextScan = false, now+2
                    end
                end
            end
            if s.active and s.spell and GetSpellBaseCooldown then
                local ok, ms = pcall(GetSpellBaseCooldown,s.spell)
                if ok and type(ms)=="number" and ms>=30000 then s.period=ms/1000 end
            end
            if not s.active and GetItemInfo and not GetItemInfo(item) then
                s.scanned, s.nextScan = false, now+2
            end
        end
    end
    if not s.active then return end
    local start, duration, enabled = GetInventoryItemCooldown("player",slot)
    if type(start) ~= "number" or type(duration) ~= "number" or enabled == 0 or enabled == false
        -- 鸟德的炮前戒指可能只剩本次公共冷却。允许在排队窗内预告，长冷却绝不提前。
        or (start > 0 and start+duration > now + (duration <= 1.6 and queueAhead or 0)) then
        if type(start)=="number" and start>0 and type(duration)=="number" and duration>=30 then
            s.period = math.max(s.period or 0,duration)
            -- 推荐本身不算使用。施放事件漏报时以真实长冷却的起点为准。
            if slot <= 12 and start <= now then s.usedAt = start end
        end
        resetOffer(s)
        return
    end
    if IsUsableItem and not IsUsableItem(s.item) then return end
    s.ready = s.ready or now
    if s.retry and now < s.retry and now >= (s.untilAt or 0) then return end
    return s
end

-- 只认首领本体的收尾。过滤无效估时、假人和多首领战里先死的副目标。
function Aux:BossFinish()
    local apl = LiuyueChrono.APL
    if not apl:IsTargetBossUnit() then
        local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        if not (LiuyueChrono.currentEncounterID==3762 and en and en.IsBossTarget and en:IsBossTarget("target",true)) then
            return false
        end
    end
    local name = UnitName("target") or ""
    if name:find("假人",1,true) or name:find("Training Dummy",1,true)
        or name == "地狱火导魔者" or name == "深渊燃魔" or name == "午夜"
        or name == "基尔里克" or name == "星界光芒" then return false end
    local hp = apl:GetHPPercent("target") or 0
    if hp <= 0 then return false end
    local enc = LiuyueChrono.currentEncounterID or 0
    if enc >= 100000 then enc = enc - 100000 end
    local bs = LiuyueChrono.BossStrats
    if bs and bs.IsMultiTargetEncounter and bs:IsMultiTargetEncounter(enc) then
        if (enc == 649 and name ~= "莫加尔大王") or (enc == 653 and name ~= "莫罗斯") then return false end
        for i=1,5 do
            local u = "boss"..i
            if UnitExists(u) and not UnitIsUnit(u,"target") and not UnitIsDead(u)
                and UnitCanAttack("player",u) and (apl:GetHPPercent(u) or 0) > 15 then return false end
        end
    end
    local fe = LiuyueChrono.FightEstimator
    local remaining = fe and fe.GetFusionEstimate and fe:GetFusionEstimate() or 0
    if remaining >= 999 or remaining ~= remaining then remaining = 0 end
    if remaining <= 0 then
        local clock = LiuyueChrono.BossClock
        local elapsed = clock and clock.Time and clock:Time() or 0
        if elapsed >= 8 and hp < 100 then remaining = elapsed * hp / (100-hp) end
    end
    return hp <= 5 or (remaining > 0 and remaining <= 15 and hp <= 35)
        or (remaining <= 0 and hp <= 8), remaining
end

local function shouldOffer(s, mode, now, window, finish, remaining, align)
    if mode == "cd" or finish or window or not align then return true end
    -- 智能最多等 12 秒；若等满会挤掉下一次使用，立即释放。
    local catalogue = LiuyueChrono.Trinkets
    local entry = catalogue and catalogue.ByItem and catalogue:ByItem(s.item)
    local period = s.period or (entry and entry.kind == "ON_USE" and entry.cd)
    if period and period > 0 and remaining and remaining >= period and remaining % period <= 12 then return true end
    return now - s.ready >= 12
end

-- 先判装备和各自模式，再检查昂贵的场景条件。共享冷却由客户端逐槽反馈。
-- 冰法首轮单独对齐智能饰品。nil 沿用普通窗口，false 仍保留卡 CD、少一次风险及超时兜底。
function Aux:CheckEquipment(plan, window, finish, remaining, holdSmart, trinketWindow, group, queueAhead)
    if not isBossTarget() then return end
    if not UnitAffectingCombat("player") or not UnitExists("target") or UnitIsDead("target")
        or not UnitCanAttack("player","target") or not LiuyueChrono.APL:IsBossFight() then return end
    local now = GetTime()
    local ring = LiuyueChrono:EquipmentMode("auxRingMode") ~= "manual"
    local trinketMode = LiuyueChrono:EquipmentMode("auxTrinketMode")
    -- 鸟德分开询问炮前橙戒和常规饰品。其余调用不传 group，沿用原顺序。
    local trinket = trinketMode ~= "manual" and group ~= "ring"
    if group == "trinket" then ring = false end
    -- 坦克的主动饰品常为生存技能，不在智能输出窗口抢用。显式选择卡 CD 仍可使用。
    if trinketMode == "smart" and (plan == "protection" or plan == "protection_warrior"
        or plan == "feral_bear" or plan == "blood_dk") then trinket = false end
    if not ring and not trinket then return end
    local rotation = LiuyueChrono.Rotations and LiuyueChrono.Rotations[plan]
    if rotation and rotation.meta and rotation.meta.baseSpec then plan = rotation.meta.baseSpec end
    local first = ring and 11 or 13
    local last = trinket and 14 or 12
    local checked = false
    local ret = plan == "retribution"
    local fire = plan == "fire_mage"
    local trinketFirst = trinketWindow and ring and trinket and trinketMode=="smart"
        and (ret or LiuyueChrono:EquipmentMode("auxRingMode")=="smart")
    for index=first,last do
        local slot = trinketFirst and (index<=12 and index+2 or index-2) or index
        local s = readySlot(slot, now, ret or fire or plan=="elemental", queueAhead)
        if s and slot>=13 and rotation and rotation.AllowTrinket and not rotation.AllowTrinket(s.item) then s=nil end
        if s and not ((ret or fire or plan=="arms_warrior") and s.passive) and ((slot <= 12 and LiuyueChrono:IsRingEnabled())
            or (slot >= 13 and LiuyueChrono:IsTrinketEnabled())) then
            if not checked then
                -- 连续排队的法术可能完全没有空闲帧。只在读条尾预告，不用停读宏。
                local queueEdge = (fire or plan == "elemental" or plan == "frost_mage" or plan == "balance" or plan == "shadow") and Util.CastingRemain() <= Util.CastWindow()
                if now < channelHold or (not queueEdge and not notCasting()) or UnitChannelInfo("player") or isStealthed()
                    or (CS:GetBuff("player",51690,"HELPFUL") or 0)>0 or not sceneOK() then return end
                if finish == nil then finish, remaining = self:BossFinish() end
                -- 起手嗜血可能早于月蚀或渊，优先等专精窗口，仍保留防少开和 12 秒兜底。
                -- 武器战自行判定首轮，开场鲁莽和嗜血不抢在撕裂、致死前交智能装备。
                window = window or (not ret and plan ~= "arms_warrior" and (now < anchorUntil or (plan ~= "balance" and plan ~= "shadow" and (
                    (CS:GetBuff("player",32182,"HELPFUL") or 0)>0 or (CS:GetBuff("player",2825,"HELPFUL") or 0)>0))))
                checked = true
            end
            local isRing = slot <= 12
            local mode = LiuyueChrono:EquipmentMode(isRing and "auxRingMode" or "auxTrinketMode")
            local slotWindow = window
            -- 兽王的野性呼唤来自宠物。以玩家身上的实际增益补足施法事件和读条期间错过的窗口。
            if isRing and plan == "beast_mastery" and mode == "smart" and not slotWindow then
                slotWindow = (CS:GetBuff("player", 34471, "HELPFUL") or 0) > 0
                    or (CS:GetBuff("player", 53434, "HELPFUL") or 0) > 0
            end
            if not isRing and trinketWindow ~= nil then slotWindow=trinketWindow end
            local reserved = not isRing and mode == "smart" and not finish and CS.GetRenatakiSlot
                and select(2, UnitClass("player")) == "ROGUE" and CS:GetRenatakiSlot() == slot
            local offer
            if isRing and rotation and rotation.ShouldUseRing then
                -- 专精同时判断接敌和时机。手动、装备、场景、冷却、重试依旧由公共层控制。
                offer = rotation.ShouldUseRing(mode, now, s.ready, finish, remaining, s.period, s.usedAt)
            else
                offer = shouldOffer(s, mode, now, slotWindow, finish, remaining, anchors[plan] ~= nil)
            end
            if offer and not (holdSmart and mode=="smart" and not finish) and not reserved
                and (not isRing or (CS:GetBuff("player",WARSONG_SPELL,"HELPFUL") or 0)<=0) then
                -- 无法使用时让出循环，独立重试计时不影响其他槽。
                if not s.untilAt or now >= s.untilAt then
                    if ret or (isRing and plan=="assassination") then
                        -- 短暂失败让出输出，重试时重新检查专精窗口。
                        s.untilAt, s.retry = now+0.6, now+2
                    elseif fire or plan=="arms_warrior" then
                        -- 按键未生效、冷却也没变化时尽快归还输出。换装、冷却或施放成功会清空次数。
                        s.tries=(s.tries or 0)+1
                        s.untilAt=now+.6
                        s.retry=now+(s.tries==1 and 4 or s.tries==2 and 12 or 30)
                    else
                        s.untilAt, s.retry = now+0.9, now+4
                    end
                end
                return equipmentSeats[slot]
            end
        end
    end
end

local function dbg(tag, fmt, ...)
    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog(tag, fmt, ...)
    end
end

-- ============================================================
-- 卡CD类（APL 统一注入，全职业立即生效）
-- ============================================================

--- 工程手套：开关 useGloves（沿用专精键，默认开）+ 场景门控 + 读条门控 + 认领/探测
--- 统一"手套该不该推"：专精开关 + 冷却 + 冷却计划（爆发对齐）
--- 各专精自己那套手套条件全部收敛到这里，避免"某个专精单独一套逻辑"。
--- win：容许施法窗（一般传 CastWindow）
--- 返回 true = 现在推荐手套；false = 关闭 / 冷却中 / 计划要求憋到爆发
function Aux:GlovesOK(win)
    if not isBossTarget() then return false end
    if not LiuyueChrono:IsGlovesEnabled() then return false end
    if not CS then return false end
    local cd = CS:GetGlovesCD()
    if cd > (win or 0) then return false end
    local plan = LiuyueChrono.CDPlan
    if plan and plan.ShouldUseGlovesNow then
        local ok, useNow = pcall(plan.ShouldUseGlovesNow, plan, cd)
        if ok and useNow == false then return false end
    end
    return true
end

function Aux:CheckGloves(queueAtEnd, specWindow)
    -- 【11-14】统一开关判定（与各专精直推席位的门控同源）
    if not LiuyueChrono:IsGlovesEnabled() then return nil end
    -- 【11-14】只对首领目标用：小怪不推荐手套
    if not isBossTarget() then return nil end
    -- 【11-14】每帧校准冷却计划（专精变了 / TTD 变化 >15s / 表超 30 秒 才真重建）
    do
        local plan = LiuyueChrono.CDPlan
        if plan and plan.Tick then pcall(plan.Tick, plan) end
    end
    local queue = queueAtEnd and not UnitChannelInfo("player") and Util.CastingRemain() <= Util.CastWindow()
    if not sceneOK() or (not queue and not notCasting()) or not CS then return nil end
    local now = GetTime()
    -- 已认领：GetGlovesCD==0 就绪即推（用掉进CD→>0 自然停推）
    -- 【11-14】冷却计划（CDPlan）：到期就用、该憋就憋（爆发对齐）——
    --   计划表按"剩余战斗时长"预先排好，战斗内由 CDPlan:Correct() 修正；
    --   计划不可用（时长未知/无爆发定义）时退回"卡 CD"。
    if CS:GetGlovesCD() == 0 then
        local plan = LiuyueChrono.CDPlan
        if plan and plan.ShouldUseGlovesNow then
            local ok, useNow = pcall(plan.ShouldUseGlovesNow, plan, 0, specWindow)
            if ok and useNow == false then return nil end
        end
        return Aux.SEAT_GLOVES
    end
    -- 未认领（GetGlovesCD 返999）且手套槽有使用效果不在CD → 乐观探测窗口
    local start, _, enable = GetInventoryItemCooldown("player", Aux.GloveSlot)
    local gloveOffCD = (enable == 1) and (not start or start == 0)
    if gloveOffCD and (now - gloveProbeAt) > PROBE_COOLDOWN then
        gloveProbeAt = now
        gloveProbeUntil = now + PROBE_WINDOW
    end
    if gloveOffCD and now < gloveProbeUntil then return Aux.SEAT_GLOVES end
    -- 手套 CD 时长同步给计划表（不同手套 60s/90s/120s 都有）
    do
        local plan = LiuyueChrono.CDPlan
        if plan and plan.SetGloveCD then
            local _, gDur = GetInventoryItemCooldown("player", Aux.GloveSlot)
            if type(gDur) == "number" and gDur > 1 then plan:SetGloveCD(gDur) end
        end
    end
    return nil
end

-- ============================================================
-- 炸弹播报统计（2026-11-03）：每场记录各门是否挡住/是否推过，
-- 战斗结束自动打印一行，用户不需要敲任何命令。
-- ============================================================
-- ============================================================
-- 炸弹场景门控（2026-11-14 用户定案）
--   炸弹只有两种：通用热力工程炸药(42641) / 萨隆邪铁炸弹(41119)，普通战斗一律卡 CD。
--   唯一需要憋的已知场景：拆解者(747) —— 心脏出现前不丢，心脏期只丢心脏本体，
--   心脏打完（锁存）恢复卡 CD。以后用户点名再加。
-- ============================================================
local xtHeartSeen, xtHeartDone = false, false
local HEART_NAME_BOMB = "拆解者之心"

local function bombSceneHold()
    local enc = LiuyueChrono.currentEncounterID or 0
    local tName = UnitName("target") or ""
    -- 非拆解者：不憋
    if enc ~= 747 and not tName:find("XT-002", 1, true) then
        xtHeartSeen, xtHeartDone = false, false
        return false
    end
    if not UnitAffectingCombat("player") then xtHeartSeen, xtHeartDone = false, false end
    local U = LiuyueChrono.Util
    local heart = U and U.FindUnitByName and U.FindUnitByName(HEART_NAME_BOMB) or nil
    if heart then xtHeartSeen = true end
    if xtHeartSeen and not heart then xtHeartDone = true end
    if xtHeartDone then return false end          -- 心脏打完 → 恢复卡 CD
    if heart then return tName ~= HEART_NAME_BOMB end  -- 心脏期：只丢心脏本体
    return true                                    -- 心脏还没出现 → 憋
end

-- 对外暴露（/lyc bomb 诊断用）
function Aux:BombSceneHold()
    return bombSceneHold()
end

local bombTrace = { reset = true }
local function btReset()
    bombTrace = { used = 0, off = 0, scene = 0, cast = 0, stealth = 0, ranged = 0,
                  noBag = 0, cdBlock = 0, ticks = 0, reset = false }
end

-- 【11-14 修复】背包真实计数：ItemCountCached 有 2 秒 TTL，刚用完/刚扔掉的
-- 那一小段时间会报"还有货"→ 推荐炸弹 → /use 静默失败 → 卡住。
-- 炸弹判定一律走真实 GetItemCount；发现与缓存不一致时顺手让缓存失效。
local function bombRealCount(id)
    local real = GetItemCount and (GetItemCount(id, false, false) or 0) or nil
    if real == nil then return (CS and CS.ItemCountCached and CS:ItemCountCached(id)) or 0 end
    if CS and CS.ItemCountCached then
        local cached = CS:ItemCountCached(id) or 0
        if cached ~= real and CS.ClearItemCache then CS:ClearItemCache() end
    end
    return real
end

--- 工程炸弹：开关 useBombs + 场景门控 + 潜行门控 + 读条门控 + 背包有货/认领/探测
function Aux:CheckBombs()
    if bombTrace.reset then btReset() end
    bombTrace.ticks = bombTrace.ticks + 1
    -- 【11-14】统一开关：useBombs（新）/ useBomb（增强萨历史键）任一关掉都算关
    if not LiuyueChrono:IsBombsEnabled() then bombTrace.off = bombTrace.off + 1; return nil end
    -- 【11-14】只对首领目标用：小怪不丢炸弹
    if not isBossTarget() then bombTrace.add = (bombTrace.add or 0) + 1; return nil end
    if not notCasting() then bombTrace.cast = bombTrace.cast + 1; return nil end
    -- 【11-14 用户定案】炸弹场景门控只保留明确要求的 BOSS：拆解者(747) 等心脏。
    --   其余战斗一律卡 CD（不再套用通用爆发门控，避免 BurstGate 窗口把炸弹全憋死）。
    --   心脏前：不丢；心脏期：只对「拆解者之心」本体丢；心脏打完：恢复正常卡 CD。
    if bombSceneHold() then bombTrace.scene = (bombTrace.scene or 0) + 1; return nil end
    if not CS then return nil end
    if isStealthed() then bombTrace.stealth = bombTrace.stealth + 1; return nil end   -- 炸弹破潜，潜行中不推
    -- 【11-04 用户定案·卡CD用】照手套写法：背包有货 + 不在 CD 就推，不再等场景/认领/探测
    -- 【2026-11-05 修复·人类法师远程冰"宏动作(-116)卡住"】
    --   病根：远程席位宏体只有 萨隆邪铁，**不含热力**；
    --   而下面门控原先遍历全部 BombItems（含 通用热力工程炸药 42641）——
    --   玩家包里只有热力时门控判"有货且就绪"→ 推荐 -116 → 宏两行都 /use 失败 →
    --   按了没有任何反应，推荐还一直挂着（表现为"卡住不放技能"）。
    --   现在：门控按「该席位宏体内真正用到的物品」过滤，远程排除热力。
    -- 【11-18 用户口径】炸弹有投掷/爆炸半径限制：目标超过 10 码就别丢了（远程尤其明显，
    --   萨隆邪铁炸弹只有 10 码投掷距离；热力虽是自身 15 码半径，但远程站位同样够不到）。
    --   判定放在「背包/CD 检查」之前，省一次背包遍历。
    local bombInRange = false
    if UnitExists("target") then
        local U = LiuyueChrono.Util
        bombInRange = (U and U.WithinYards and U.WithinYards("target", 10))
            or (CheckInteractDistance and not (InCombatLockdown and InCombatLockdown())
                and (select(2, pcall(CheckInteractDistance, "target", 3)) == true))
    end
    if not bombInRange then
        bombTrace.ranged = (bombTrace.ranged or 0) + 1
        return nil
    end
    local melee = self:IsMeleeContext()
    -- 【2026-11-05 二修·去重】远程曾经单独占一个 -116 席位，导致「快捷设置」面板里
    --   出现两个一模一样的炸弹图标（-113 与 -116）。现合并为单一 -113 席位：
    --   宏体在注入时按上下文剔掉「热力」行（远程不丢热力），门控下面同样按上下文过滤，
    --   语义不变、面板只剩一个炸弹开关。
    local seat = Aux.SEAT_BOMB
    local anyBag, anyReady = false, false
    for _, b in ipairs(Aux.BombItems) do
        local usedBySeat = melee or (b.id ~= Aux.BOMB_HEAT_ID)   -- 热力仅近战席位使用
        if usedBySeat then
            local cnt = bombRealCount(b.id)
            if cnt > 0 then
                anyBag = true
                local cd = CS:GetBagItemCD(b.id) or 0
                if cd <= 0 then anyReady = true; break end
            end
        end
    end
    -- 【11-20】停推窗口内直接跳过（上次连续 2 次推荐都没真放出来）
    local nowT = GetTime()
    if nowT < bombSkipUntil then
        bombTrace.strikeSkip = (bombTrace.strikeSkip or 0) + 1
        return nil
    end
    -- 上次推荐之后做一次「有没有真的消耗」的校验（2.5s 窗口）
    if bombRecItem and nowT - bombRecAt >= BOMB_VERIFY_SEC then
        local bagNow = bombRealCount(bombRecItem)
        if bagNow < bombRecBag then
            bombStrikes = 0            -- 真的用了 → 清零
        else
            bombStrikes = bombStrikes + 1
            if bombStrikes >= 1 then   -- 【11-14】1 次没消耗就停推（背包空时不再先卡一帧）
                bombSkipUntil = nowT + BOMB_SKIP_SEC
                bombStrikes = 0
                bombTrace.strikeStop = (bombTrace.strikeStop or 0) + 1
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("AUX", "[炸弹] 连续2次没放出来(item=%s) → 停推%ds",
                        tostring(bombRecItem), BOMB_SKIP_SEC)
                end
            end
        end
        bombRecItem = nil
    end

    if anyReady then
        -- 记录本次推荐的物品与背包数量，供 2.5s 后校验
        for _, b in ipairs(Aux.BombItems) do
            local usedBySeat = melee or (b.id ~= Aux.BOMB_HEAT_ID)
            if usedBySeat then
                local cnt = bombRealCount(b.id)
                if cnt > 0 and (CS:GetBagItemCD(b.id) or 0) <= 0 then
                    bombRecItem = b.id
                    bombRecBag = cnt
                    bombRecAt = nowT
                    break
                end
            end
        end
        bombTrace.used = bombTrace.used + 1
        return seat
    end
    if anyBag then
        bombTrace.cdBlock = bombTrace.cdBlock + 1
    else
        bombTrace.noBag = bombTrace.noBag + 1
    end
    return nil
end

--- 治疗石：开关 auxHealthstone（默认开）+ 战斗中 + 血量<=阈值 + 有货CD就绪 + 推荐熔断
--- 保命优先（APL 注入时排在手套/炸弹之前）；从高到低用首个有货的高级石
function Aux:CheckHealthstone()
    if LiuyueChrono:GetConfig("auxHealthstone") == false then return nil end
    if not UnitAffectingCombat("player") then return nil end
    if not (PM and PM.HealthstoneItems and CS and Util) then return nil end
    local pct = LiuyueChrono:GetConfig("auxHealthstonePct") or 40
    local hp = Util.HPPercent("player")
    if not hp or hp > pct then return nil end
    -- 从高到低首个有货的治疗石；在CD（共享冷却类别）则不推
    local itemID = nil
    for _, hs in ipairs(PM.HealthstoneItems) do
        if (CS:ItemCountCached(hs.id) or 0) > 0 then
            local cd = CS:GetBagItemCD(hs.id)
            if cd and cd > 0 then return nil end
            itemID = hs.id
            break
        end
    end
    if not itemID then return nil end
    -- 推荐熔断：真实CD已门控，背包消耗验证作宏空转兜底
    local now = GetTime()
    if now < hsSkipUntil then return nil end
    if hsRecItem == itemID then
        if (CS:ItemCountCached(itemID) or 0) < hsRecBag then
            hsRecItem = nil   -- 已吃：清跟踪
            return nil
        end
        if now - hsRecTime >= HS_VERIFY_SEC then
            hsRecItem = nil
            hsSkipUntil = now + HS_SKIP_SEC
            dbg("AUX", "治疗石推荐失败(背包无消耗) → 停推%.0fs", HS_SKIP_SEC)
            return nil
        end
        return Aux.SEAT_HEALTHSTONE
    end
    hsRecItem = itemID
    hsRecTime = now
    hsRecBag = CS:ItemCountCached(itemID) or 0
    dbg("AUX", "血量%.1f%%<=%d%% → 推荐治疗石 item=%d", hp, pct, itemID)
    return Aux.SEAT_HEALTHSTONE
end

-- ============================================================
-- 随爆发窗类（循环内调用，逐职业接入；APL 不统一注入防空放）
-- ============================================================

--- 种族爆发：开关 auxRacial（默认开）+ 任一种族已学CD就绪 + 场景门控 + 爆发窗
--- inBurstWindow=循环传入的爆发窗布尔；auxRacialMode=="cd" 时卡CD不等窗
function Aux:CheckRacial(inBurstWindow)
    if LiuyueChrono:GetConfig("auxRacial") == false then return nil end
    if not sceneOK() or not CS then return nil end
    local mode = LiuyueChrono:GetConfig("auxRacialMode") or "burst"
    if not inBurstWindow and mode ~= "cd" then return nil end
    for _, id in ipairs(Aux.RacialIDs) do
        if IsSpellKnown(id) then
            local cd = CS:GetSpellCD(id) or 999
            if cd <= 0 then return Aux.SEAT_RACIAL end
        end
    end
    return nil
end

-- ============================================================
-- 保命技能（手动席位：数据查询，供 RotationButton 按职业注册 / 场景机制引用）
-- ============================================================

--- 返回某职业保命技能列表（无则空表）
function Aux:GetDefensives(class)
    return Aux.Defensives[class] or {}
end

--- 校验某技能是否在该职业保命表内（是则返回 spellID 即席位，否则 nil）
function Aux:GetDefensiveSeat(class, spellId)
    for _, d in ipairs(Aux:GetDefensives(class)) do
        if d.id == spellId then return d.id end
    end
    return nil
end
