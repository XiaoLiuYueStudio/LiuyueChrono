-- ============================================================
-- 治疗循环公共工具箱（HealKit）
-- 四个治疗专精（奶德/奶骑/戒律/奶萨）共享的单位池展开、施法就绪
-- 判定、任意单位光环查询、角色推断、危险Debuff表与在途施法追踪，
-- 避免四份循环各自重复一套基础设施。
--
-- 席位容量约束：位帧通道位宽上限 8 位（容量 2^8-2=254 席），
-- 单位池默认展开 player + party1-4 + raid1-25 共 30 单位；
-- 奶德 7 技能宏 + 空转 = 211 席为四治疗最大占用。40人战场扩展
-- 会把奶德顶到 316 席超界，故默认关闭、启用需 /reload 重建席位。
-- ============================================================
local _, LiuyueChrono = ...

local HealKit = {}
LiuyueChrono.HealKit = HealKit

-- ============================================================
-- 单位池：预展开全部可能的治疗目标单位（战斗中不动态生成宏）
-- ============================================================
-- B1(2026-10-28)：BuildUnits 返回的是静态 token 列表（"player"/"party1-4"/"raid1-25"），
-- 输出纯由 (includeFocus, support40) 两入参决定，与真实 roster 无关（单位是否存在由消费方
-- 遍历时 UnitExists 现查）。故按两入参缓存复用同一张表，消除四治疗 Decide 每 tick（raid 模式）
-- 新建 30 元素表的 GC 压力。行为等价：同入参→同 token 序列；所有调用方仅 ipairs 只读遍历、
-- 不 mutate 返回表（module-load 的 UNITS 与每 tick 的 unitList 皆然）；最多缓存 4 张表（两布尔组合）。
local buildUnitsCache = {}
function HealKit.BuildUnits(includeFocus, support40)
    local key = (includeFocus and 1 or 0) * 2 + (support40 and 1 or 0)
    local cached = buildUnitsCache[key]
    if cached then return cached end
    local units = { "player" }
    if includeFocus then units[#units + 1] = "focus" end
    for i = 1, 4 do units[#units + 1] = "party" .. i end
    local raidMax = support40 and 40 or 25
    for i = 1, raidMax do units[#units + 1] = "raid" .. i end
    buildUnitsCache[key] = units
    return units
end

-- ============================================================
-- 分组形态："raid" / "party" / "solo"
--
-- GetNumRaidMembers / GetNumPartyMembers 在 5.0.4 就被移除了。当前环境是现代
-- 引擎底子（CombatLogEvent 已移除、CLEU 是零售布局、UnitBuff 第10位是
-- spellID），这两个全局恒为 nil → 四个治疗原先的
--     local inRaid = GetNumRaidMembers and GetNumRaidMembers() > 0
--     ...
--     else unitList = { "player" }
-- 三段判定**永远落到 else**，单位池恒等于只有自己：25人本里也只奶自己，
-- 从不给队友上盾/上HoT。这就是用户反馈的「不会自动选目标治疗」。
--
-- 现代 API 优先（IsInRaid / GetNumGroupMembers，口径同 APL:IsInGroup），
-- 老 API 兜底，最后用 UnitExists 探单位token——三层都不成立才算单人。
-- ============================================================
function HealKit.GroupMode()
    local inRaid
    if type(IsInRaid) == "function" then
        inRaid = IsInRaid()
    elseif GetNumRaidMembers then
        inRaid = GetNumRaidMembers() > 0
    else
        inRaid = UnitExists("raid1")
    end
    if inRaid then return "raid" end

    local members
    if type(GetNumGroupMembers) == "function" then
        members = GetNumGroupMembers()
    elseif GetNumPartyMembers then
        members = GetNumPartyMembers()
    else
        members = UnitExists("party1") and 5 or 0
    end
    if members and members > 0 then return "party" end
    return "solo"
end

-- ============================================================
-- 施法就绪：冷却 ≤1.5 秒视作 GCD 允许排队（与输出循环的
-- Util.CD 口径不同——治疗需要把"转 GCD"当就绪才能预排下一个）
-- ============================================================
function HealKit.SpellReady(spellId)
    local start, duration, enabled = GetSpellCooldown(spellId)
    if enabled == 0 then return false end
    if start and start > 0 and duration and duration > 0 then
        if duration <= 1.5 then return true end
        return (start + duration - GetTime()) <= 0
    end
    return true
end

-- ============================================================
-- 任意单位光环查询（UnitBuff/UnitDebuff 直接扫，带字段错位
-- 兼容：ID 在第10/11位两处探测，同 CombatState 双通道口径）
-- AuraRemain 返回剩余秒数：>0 正常 / -1 哨兵(存在但时限读不出) / 0 无
-- ============================================================
local function ScanAura(queryFn, unit, spellId, filter)
    local spellName = GetSpellInfo(spellId)
    if not spellName then return nil end
    local i = 1
    while true do
        -- r5/r6 一并取出来做二次尝试，见下面注释
        local name, _, r3, r4, r5, r6, arg7, arg8, _, r10, r11 = queryFn(unit, i, filter)
        if not name then break end
        local matched = (name == spellName)
            or (type(r10) == "number" and r10 == spellId)
            or (type(r11) == "number" and r11 == spellId)
        -- 奶骑只维护自己的长期光环。58597 是同名的短时吸收效果，不是 53601。
        if matched and (spellId == 53563 or spellId == 53601) then
            if spellId == 53601 and (r10 == 58597 or r11 == 58597) then matched = false end
            local source = type(arg7) == "string" and arg7 or (type(arg8) == "string" and arg8)
            if source and filter == "HELPFUL|PLAYER" and source ~= "player"
                and source ~= UnitGUID("player") and not UnitIsUnit(source,"player") then matched = false end
            -- 已过期而尚未移除的光环不能把到期时间戳当成剩余秒数。
            local expiry = type(arg7) == "number" and arg7 or r6
            if source and type(expiry) == "number" and expiry > 0 and expiry <= GetTime() then matched = false end
        end
        if matched then
            local expTime = nil
            if type(arg7) == "number" then expTime = arg7
            elseif type(arg8) == "number" then expTime = arg8 end
            local count = r4
            if type(count) ~= "number" and type(r3) == "number" and r3 <= 100 then count = r3 end
            if type(count) ~= "number" then count = 1 end
            if expTime and expTime > 0 then
                local rem = expTime - GetTime()
                if rem > 0 then return rem, count end
            end
            -- 二次尝试（同 CS:GetBuff 口径，原先这里缺了一段）：零售/Classic
            -- 现代布局是 1名字 2图标 3层数 4驱散类型 5duration 6expirationTime
            -- 7source 8isStealable 10spellID——第7位是 source（字符串GUID）、
            -- 第8位是布尔，上面那两位探测恒落空 → 治疗侧所有光环一律返 -1
            -- 哨兵。HasAura 靠 `~= 0` 判定不受影响，但凡是要比时长的（奶骑
            -- 道标「快到期就提前刷」）永久失效。
            -- 第6位不管客户端当它是到期时刻还是总时长，先减 GetTime() 取正数
            -- 分支，减出来不合理再当总时长报——和 CS:GetBuff 的兜底一致。
            if type(r6) == "number" and r6 > 0 then
                local rem6 = r6 - GetTime()
                if rem6 > 0 then return rem6, count end
                return r6, count
            end
            if type(r5) == "number" and r5 > 0 then
                return r5, count   -- 只读得到总时长，报总时长好过报 -1
            end
            return -1, count   -- 哨兵：存在但读不出时限（字段错位先例）
        end
        i = i + 1
        if i > 40 then break end
    end
    return nil
end

-- fromPlayer=true 时只认自己施放的光环（"PLAYER"过滤器）
function HealKit.AuraRemain(unit, spellId, isDebuff, fromPlayer)
    local filter = isDebuff and "HARMFUL" or "HELPFUL"
    if fromPlayer then filter = filter .. "|PLAYER" end
    local queryFn = isDebuff and UnitDebuff or UnitBuff
    local rem = ScanAura(queryFn, unit, spellId, filter)
    return rem or 0
end

function HealKit.HasAura(unit, spellId, isDebuff, fromPlayer)
    return HealKit.AuraRemain(unit, spellId, isDebuff, fromPlayer) ~= 0
end

-- 按名称查光环（无spellId只有名字时用）。不能用 UnitBuff(unit, name) 的
-- 老式名字索引——新客户端第二参只收数字索引，传字符串会触发
-- C_UnitAuras.GetBuffDataByIndex 参数范围报错（冰法同型报错先例）
function HealKit.HasAuraByName(unit, name, isDebuff)
    local queryFn = isDebuff and UnitDebuff or UnitBuff
    for i = 1, 40 do
        local n = queryFn(unit, i)
        if not n then return false end
        if n == name then return true end
    end
    return false
end

-- ============================================================
-- 距离与存活：单位可治疗判定（玩家自身永真，其余走法术射程）
-- ============================================================
function HealKit.Healable(unit, probeSpellId)
    if unit == "player" then return not UnitIsDeadOrGhost(unit) end
    if not UnitExists(unit) or not UnitIsConnected or not UnitIsConnected(unit) then return false end
    if not UnitIsFriend("player", unit) or UnitIsDeadOrGhost(unit) then return false end
    local name = GetSpellInfo(probeSpellId)
    if name then
        local range = IsSpellInRange(name, unit)
        if range ~= nil then return range == 1 end
    end
    if UnitInRange then
        local ok = UnitInRange(unit)
        if ok ~= nil then return ok end
    end
    return true
end

function HealKit.IsMoving()
    return (GetUnitSpeed and GetUnitSpeed("player") or 0) > 0
end

-- ============================================================
-- 角色推断：无团队标记时的坦克/近战启发式
-- 坦克 = 队内最高血量单位；或带韧/怒吼等坦克向buff且血量超
-- 阈值×1.1；或血量超阈值；熊德(怒气)亦计坦克。
-- 近战 = 战/贼/死骑；惩戒骑(低蓝上限)/增强萨(闪电盾)/猫德(能量)。
-- ============================================================
local TANK_BUFF_NAMES = { "真言术：韧", "坚韧祷言", "命令怒吼" }

-- ============================================================
-- 职业特判稳态光环缓存（2026-10-29 性能优化）
-- 正义之怒(防骑坦克姿态)/闪电盾(增强萨)都是姿态/专精标志 buff，战斗中不会亚秒级翻转。
-- 原 GuessRole 每 tick 对每个圣骑/萨满单位裸扫 40 槽 UnitBuff（名字通道 + ID 通道各一趟），
-- 是血量短路之后治疗专精残留的主要原生调用点。这里用 GUID 键 + TTL 缓存「存在性布尔」：
--   • 判据表达式与旧实现逐字一致（仍是 HasAuraByName or HasAura / HasAura），只是外包一层缓存；
--     姿态切换至多滞后 CLASS_AURA_TTL，且进战/脱战/进出团队/进图事件整表清空兜底。
--   • HP 主判据仍每 tick 精确读，缓存只覆盖这两个稳态姿态布尔 → 角色结论对 HP/职业/能量
--     变化实时响应，仅稳态姿态走缓存。roster/战斗事件清缓存，防陈旧 GUID 累积（上限约 40 条）。
-- ============================================================
local CLASS_AURA_TTL = 0.5
local classAuraCache = {}   -- guid -> { t = GetTime(), paladin = bool|nil, shaman = bool|nil }
do
    local f = CreateFrame("Frame")
    -- 2026-10-30 修：本客户端（时光服 Interface 38002）无 PARTY_MEMBERS_CHANGED 事件（6.0 后已改名 GROUP_ROSTER_UPDATE），
    --   RegisterEvent 注册未知事件会直接抛错 → 本 do 块中止 → 整个 HealKit.lua 加载被截断在
    --   此处（BuildUnits 已定义、NewCastTracker 未定义）→ 四个治疗文件调 HK.NewCastTracker
    --   报 "attempt to call a nil value" 全崩 → holy_paladin 等未注册 → 奶骑被误判防骑。
    --   改用 pcall 逐个安全注册（参考同服 GF_Nameplates 驱动同款写法）：未知事件静默跳过、
    --   绝不中断文件加载；团队变更事件新旧三名全挂，通吃各客户端。
    for _, ev in ipairs({
        "GROUP_ROSTER_UPDATE", "RAID_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED",
        "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    }) do
        pcall(f.RegisterEvent, f, ev)
    end
    f:SetScript("OnEvent", function()
        for k in pairs(classAuraCache) do classAuraCache[k] = nil end
    end)
end

local function PaladinHasRighteousFury(unit)
    local guid = UnitGUID(unit)
    local now = GetTime()
    if guid then
        local c = classAuraCache[guid]
        if c and c.paladin ~= nil and (now - c.t) < CLASS_AURA_TTL then return c.paladin end
    end
    -- 判据与旧实现逐字一致：名字优先抗 ID 漂移，ID 兜底
    local found = HealKit.HasAuraByName(unit, "正义之怒", false) or HealKit.HasAura(unit, 25780, false, false)
    if guid then
        local c = classAuraCache[guid]
        if not c then c = {}; classAuraCache[guid] = c end
        c.t = now; c.paladin = found
    end
    return found
end

local function ShamanHasLightningShield(unit)
    local guid = UnitGUID(unit)
    local now = GetTime()
    if guid then
        local c = classAuraCache[guid]
        if c and c.shaman ~= nil and (now - c.t) < CLASS_AURA_TTL then return c.shaman end
    end
    local found = HealKit.HasAura(unit, 49281, false, false)   -- 闪电盾=增强
    if guid then
        local c = classAuraCache[guid]
        if not c then c = {}; classAuraCache[guid] = c end
        c.t = now; c.shaman = found
    end
    return found
end

function HealKit.GuessRole(unit, maxHealthUnit, unitHealthMax, tankHealth)
    if unit == maxHealthUnit then return "TANK" end
    -- 血量判据短路（2026-10-29 性能优化，逐分支等价）：
    -- 原式 threshold = hasTankBuff and (tankHealth*1.1) or tankHealth; if unitHealthMax>threshold then TANK。
    -- hasTankBuff 只把阈值从 tankHealth 抬到 tankHealth*1.1，故坦克 buff 仅在 unitHealthMax 落于
    -- (tankHealth, tankHealth*1.1] 这条窄带内才可能改变结论：
    --   • > 1.1倍 → 无论有无坦克 buff 都 >threshold → TANK（免扫光环）
    --   • ≤ 1倍   → 无论有无坦克 buff 都 ≤threshold → 非此路 TANK（免扫光环）
    --   • 窄带内  → 才扫坦克 buff：有 buff 本路不成立落职业特判，无 buff 则 TANK
    -- 绝大多数单位血量在带外 → 省掉每 tick 每单位 3 趟 40 槽 HasAuraByName 裸扫。
    local hiThreshold = tankHealth * 1.1
    if unitHealthMax > hiThreshold then return "TANK" end
    if unitHealthMax > tankHealth then
        local hasTankBuff = false
        for _, n in ipairs(TANK_BUFF_NAMES) do
            if HealKit.HasAuraByName(unit, n, false) then hasTankBuff = true break end
        end
        if not hasTankBuff then return "TANK" end
    end

    local _, class = UnitClass(unit)
    local powerType = UnitPowerType and UnitPowerType(unit)
    if class == "WARRIOR" or class == "ROGUE" or class == "DEATHKNIGHT" then
        return "MELEE"
    elseif class == "PALADIN" then
        -- 防骑判据（2026-10-14 用户加）：正义之怒(25780)是坦克圣骑士标志 buff（增仇恨、常驻、无时长），
        -- 命中即 TANK。防骑不熊德、不一定最高血、蓝也不短，旧血量启发式最易漏判防骑，故补此判据。
        -- 名字优先抗 ID 漂移，ID 兜底；正义之怒=25780 见 Protection.lua 席位表(L31/L281)。
        if PaladinHasRighteousFury(unit) then
            return "TANK"
        end
        if UnitPowerMax(unit, 0) < 15000 then return "MELEE" end  -- 惩戒骑蓝短
    elseif class == "SHAMAN" then
        if ShamanHasLightningShield(unit) then return "MELEE" end  -- 闪电盾=增强
    elseif class == "DRUID" then
        if powerType == 3 then return "MELEE"    -- 能量=猫德
        elseif powerType == 1 then return "TANK"  -- 怒气=熊德
        end
    end
    return "RANGE"
end

-- ============================================================
-- TOC/ICC 危险Debuff表：命中即视为"马上要大掉血"，优先预读/优先盾
-- ============================================================
HealKit.DangerDebuffs = {
    [66331] = true, -- 穿刺
    [66406] = true, -- 狗头人上身
    [66320] = true, -- 燃烧弹
    [66823] = true, -- 麻痹毒素
    [66869] = true, -- 灼热胆汁
    [66689] = true, -- 极寒吐息
    [66334] = true, -- 女王之吻
    [66197] = true, -- 军团烈焰1
    [66199] = true, -- 军团烈焰2
    [66283] = true, -- 旋压痛击
    [66001] = true, -- 黑暗之触
    [65950] = true, -- 光明之触
    [66013] = true, -- 刺骨之寒
    [66012] = true, -- 寒冰打击
    [65775] = true, -- 酸腺撕咬
    [69065] = true, -- 白骨贯体
    [72385] = true, -- 沸腾之血
    [72293] = true, -- 阵亡勇士的印记
    [69240] = true, -- 邪恶毒气
    [69290] = true, -- 枯萎的孢子
    [69674] = true, -- 畸变感染
    [69789] = true, -- 软泥洪流
    [69778] = true, -- 粘稠的软泥
    [71278] = true, -- 窒息毒气
    [72451] = true, -- 畸变瘟疫
    [70447] = true, -- 不稳定的软泥怪粘合剂
    [71807] = true, -- 闪耀火花
    [71265] = true, -- 蜂拥之影
    [71623] = true, -- 疯狂斩杀
    [71304] = true, -- 黑暗堕落者的契约
    [70744] = true, -- 酸性爆炸
    [70633] = true, -- 胆汁喷溅
    [72963] = true, -- 血肉腐烂
    [69766] = true, -- 动荡
    [70126] = true, -- 冰霜道标
    [70106] = true, -- 寒霜刺骨
    [72546] = true, -- 收割灵魂
    [69409] = true, -- 灵魂收割
    [69242] = true, -- 灵魂尖啸
    [68980] = true, -- 收割灵魂
    [72754] = true, -- 污染
}

function HealKit.HasDangerDebuff(unit)
    for i = 1, 40 do
        local _, _, _, _, _, _, _, _, _, spellID = UnitDebuff(unit, i)
        if not spellID then break end
        if HealKit.DangerDebuffs[spellID] then return true end
    end
    return false
end

-- 血肉成灰（66237）特判：必须先集火刷掉的目标，不进通用表
function HealKit.HasIncinerateFlesh(unit)
    return HealKit.HasAura(unit, 66237, true, false)
end

-- ============================================================
-- 在途施法追踪器：读条中的治疗法术记录目标，血量缺口计算时
-- 扣除其预计治疗量，防止多奶一口/抢同一目标。
-- rules 每个条目：{ id = 法术ID, predict = 预计治疗量,
--   unlockOnSuccess = 是否 SUCCEEDED 即解锁（引导类法术如苦修
--   SUCCEEDED 时引导才刚开始，必须等 CHANNEL_STOP/FAILED 解锁） }
-- ============================================================
local trackerFrame = CreateFrame("Frame")
trackerFrame:RegisterEvent("UNIT_SPELLCAST_SENT")
trackerFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
trackerFrame:RegisterEvent("UNIT_SPELLCAST_FAILED")
trackerFrame:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
trackerFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")

local trackers = {}

-- 记录时间戳（双保险兜底用）：部分客户端施法事件的 castGUID 可能为空或
-- 与 SENT 时对不上，guid 匹配清除会永久失效，导致在途抵扣永久挂账、
-- 目标缺口被永久压低，直接治疗（滋养/愈合类）再也无法触发。
-- 故所有记录带时间戳，超过6秒（最长读条+容错）强制作废。
local recordTimes = {}

local function ClearRecord(t, spellId)
    t.unit[spellId] = nil
    t.targetGuid[spellId] = nil
    t.guid[spellId] = nil
    t.time[spellId] = nil
    recordTimes[t] = recordTimes[t] or {}
    recordTimes[t][spellId] = nil
end

-- 施法事件中的目标是角色名，可能含服务器后缀。只在发出时解析一次。
local function TargetGUID(target)
    if not target or target == "" then return end
    local short, realm = target:match("^([^-]+)%-(.+)$")
    local match
    for _, unit in ipairs(HealKit.BuildUnits(true, true)) do
        if UnitExists(unit) then
            local name, server = UnitName(unit)
            if name == (short or target) then
                if realm and (not server or server == "") and GetNormalizedRealmName then
                    server = GetNormalizedRealmName()
                end
                if not realm or (server and server:gsub("%s","") == realm:gsub("%s","")) then
                    local guid = UnitGUID(unit)
                    if match and guid and guid ~= match then return end -- 跨服同名，不能抵扣两人
                    match = guid or match
                end
            end
        end
    end
    return match
end

trackerFrame:SetScript("OnEvent", function(_, event, unit, ...)
    if unit ~= "player" then return end
    local sent = event == "UNIT_SPELLCAST_SENT"
    local first, second = ...
    local target, cast, spell
    -- 常规 SENT 为 target, castGUID, spellID。旧客户端也可能把 GUID 放在前面。
    if sent then
        if type(first)=="string" and first:match("^Cast%-") then
            cast, target = first, second
        else
            target, cast = first, second
        end
    else
        cast = first
    end
    if type(cast)~="string" or cast=="" then cast=nil end
    for i=select("#",...),1,-1 do
        local v=select(i,...)
        if type(v)=="number" then spell=v; break end
    end
    if not spell and not cast then return end
    local resolved, targetGuid
    for _,t in ipairs(trackers) do
        local id = spell
        if spell and not t.byId[spell] then
            local name=GetSpellInfo(spell)
            id=name and t.byName[name]
        end
        local rule = id and t.byId[id]
        if sent and rule then
            if type(target)~="string" then target="" end
            if not resolved then targetGuid=TargetGUID(target); resolved=true end
            t.unit[id],t.targetGuid[id],t.guid[id]=target,targetGuid,cast
            t.time[id]=GetTime()
            recordTimes[t]=recordTimes[t] or {}
            recordTimes[t][id]=t.time[id]
        elseif not sent then
            for key,r in pairs(t.byId) do
                local pending=t.guid[key]
                local same = (pending and cast and pending==cast)
                    or (key==id and (not pending or not cast))
                if t.time[key] and same and (event~="UNIT_SPELLCAST_SUCCEEDED" or r.unlockOnSuccess) then
                    ClearRecord(t,key)
                end
            end
        end
    end
end)

function HealKit.NewCastTracker(rules)
    local t={byId={},byName={},unit={},guid={},targetGuid={},time={}}
    for _,r in ipairs(rules) do
        t.byId[r.id]=r
        local name=GetSpellInfo(r.id)
        if name then t.byName[name]=r.id end
    end
    trackers[#trackers+1]=t
    return t
end

function HealKit.TrackerTargets(t, spellId, unit)
    local guid=t.targetGuid[spellId]
    return guid and guid==UnitGUID(unit) or false
end

function HealKit.TrackerIncoming(t, unit)
    local total = 0
    for id, rule in pairs(t.byId) do
        if HealKit.TrackerTargets(t, id, unit) then
            total = total + (rule.predict or 0)
        end
    end
    return total
end

-- 该法术是否存在未结束的在途记录
function HealKit.TrackerPending(t, spellId)
    return t.time[spellId] ~= nil
end

-- 距最近一次记录该法术经过的秒数（引导超时自解锁用）
function HealKit.TrackerElapsed(t, spellId)
    local ts = t.time[spellId]
    if not ts then return 999 end
    return GetTime() - ts
end

-- 强制清除某法术的在途记录（引导类超时自解锁用）
function HealKit.TrackerClear(t, spellId)
    ClearRecord(t, spellId)
end

-- 超时清扫：超过6秒的在途记录强制作废（每秒最多一趟）。
-- 事件全部丢失/失配时的最后防线，防止在途抵扣永久挂账压低缺口。
local TRACKER_TIMEOUT = 6
local lastSweep = 0
local function SweepStaleRecords()
    local now = GetTime()
    if now - lastSweep < 1 then return end
    lastSweep = now
    for _, t in ipairs(trackers) do
        local ts = recordTimes[t]
        if ts then
            for id, recTime in pairs(ts) do
                if now - recTime > TRACKER_TIMEOUT then
                    ClearRecord(t, id)
                end
            end
        end
    end
end

-- 血量缺口：最大血量 - 当前血量 - 在途预计治疗量，下限 0
function HealKit.HealthGap(unit, tracker)
    SweepStaleRecords()
    if not UnitExists(unit) then return 0 end
    local gap = UnitHealthMax(unit) - UnitHealth(unit)
    if tracker then gap = gap - HealKit.TrackerIncoming(tracker, unit) end
    return (gap > 0) and gap or 0
end

-- ============================================================
-- 优先治疗目标（2026-10-12 用户加）：3 槽自定义优先目标，套盾/道标/
-- 回春/大地盾及团刷全部优先给这些目标，不再仅依赖焦点。
-- 存全局 config priorityHealTargets（数组，最多 3 个 {guid=, name=}）；
-- GUID 主匹配防重名/错字，名字仅面板显示用。仅治疗职业面板可维护。
-- ============================================================
local PRIORITY_HEAL_MAX = 3

-- 读优先治疗目标列表（拷贝防污染：GetConfig 缺项可能返回默认表引用本身；最多取前 3 个）
function HealKit.GetPriorityTargets()
    local t = LiuyueChrono:GetConfig("priorityHealTargets")
    if type(t) ~= "table" then return {} end
    local copy = {}
    for _, e in ipairs(t) do
        if #copy >= PRIORITY_HEAL_MAX then break end
        if type(e) == "table" and e.guid then
            copy[#copy + 1] = { guid = e.guid, name = e.name or "" }
        end
    end
    return copy
end

-- 把优先目标 GUID 解析成当前 unitList 里的 unit token，按优先级（槽位顺序）排序。
-- 只返回存在/存活的单位；治疗侧 Decide 用它在缺口逻辑之前插「优先档」。
-- 热路径：每次 Decide 调一次，遍历 unitList（≤45）×优先列表（≤3），开销可控。
function HealKit.ResolvePriorityUnits(unitList)
    -- 2026-10-30 复用并强化「显示优先治疗面板」开关：关闭(==false)时优先治疗整体停用
    --   （直接返空，四循环自然退回普通缺口逻辑），但 priorityHealTargets 名单内容保留、重开即恢复。
    --   与面板显隐同一开关、同一判据（与 UI PanelEnabled 逐字一致：nil 也视为开）。
    if LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showPriorityHealPanel == false then return {} end
    local targets = HealKit.GetPriorityTargets()
    if #targets == 0 or type(unitList) ~= "table" then return {} end
    -- guid → 槽位优先级（1 最高）
    local guidPrio = {}
    for i, e in ipairs(targets) do guidPrio[e.guid] = i end
    -- 遍历单位池，命中优先 GUID 的收集起来
    local found = {}
    for _, unit in ipairs(unitList) do
        if UnitExists(unit) and not UnitIsDeadOrGhost(unit) then
            local g = UnitGUID(unit)
            local p = g and guidPrio[g]
            if p then found[#found + 1] = { prio = p, unit = unit } end
        end
    end
    if #found == 0 then return {} end
    table.sort(found, function(a, b) return a.prio < b.prio end)
    local result = {}
    for i, e in ipairs(found) do result[i] = e.unit end
    return result
end

-- ============================================================
-- 不治疗名单（2026-10-16）：面板里取消
-- 勾选/右键排除的队友 GUID 存 healExcludeTargets（数组 {guid,name}），
-- 运行时从单位池剔除，不再作为任何治疗目标。默认空=全员可治疗。
-- ============================================================
function HealKit.GetHealExcludes()
    local set = {}
    local t = LiuyueChrono:GetConfig("healExcludeTargets")
    if type(t) == "table" then
        for _, e in ipairs(t) do
            if type(e) == "table" and e.guid then set[e.guid] = true end
        end
    end
    return set
end

-- ============================================================
-- 通用停疗光环（2026-10-16）：配置
-- stopHealAuraIds（法术ID数组），目标身上带任一即整目标从治疗候选剔除。
-- 与戒律的虚弱灵魂(6788)不同：虚弱灵魂只禁真言盾、不禁其它治疗，属法术级
-- 门控已在戒律循环内处理；此处是“整目标停疗”的通用兜底。默认空=零开销。
-- ============================================================
function HealKit.GetStopHealAuraIds()
    local set = {}
    local t = LiuyueChrono:GetConfig("stopHealAuraIds")
    if type(t) == "table" then
        for _, id in ipairs(t) do
            if type(id) == "number" then set[id] = true end
        end
    end
    return set
end

-- 单位是否带任一停疗光环：单趟扫 buff+debuff，ID 在第10/11位（同 ScanAura
-- 字段错位口径）。stopSet 为空时直接返回 false（零扫描）。
function HealKit.HasStopHealAura(unit, stopSet)
    if not stopSet or not next(stopSet) then return false end
    for _, queryFn in ipairs({ UnitBuff, UnitDebuff }) do
        for i = 1, 40 do
            local name, _, _, _, _, _, _, _, _, id10, id11 = queryFn(unit, i)
            if not name then break end
            if (type(id10) == "number" and stopSet[id10])
                or (type(id11) == "number" and stopSet[id11]) then
                return true
            end
        end
    end
    return false
end

-- ============================================================
-- 运行时过滤单位池：剔除“不治疗名单”与“带停疗光环”者。返回 unitList
-- 子集，席位口径不变（被剔除单位的宏席位仍在加载期展开的 UNITS 里，
-- 只是不再被 Decide 选中，不会落 NOOP）。两个开关都为空时走零开销快路径
-- （直接返回原表）。四治疗 GetNextSpell 在 Decide 前调一次。
-- ============================================================
function HealKit.FilterUnits(unitList)
    if type(unitList) ~= "table" then return unitList end
    -- 2026-10-30 复用并强化「显示不治疗名单面板」开关：关闭(==false)时停用不治疗名单过滤
    --   （healExcludeTargets 名单内容保留、重开即恢复）；但不影响「通用停疗光环」这一独立功能。
    local excludeOn = not (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showHealExcludePanel == false)
    local exCfg = excludeOn and LiuyueChrono:GetConfig("healExcludeTargets") or nil
    local stopCfg = LiuyueChrono:GetConfig("stopHealAuraIds")
    local hasExclude = type(exCfg) == "table" and #exCfg > 0
    local hasStop = type(stopCfg) == "table" and #stopCfg > 0
    if not hasExclude and not hasStop then return unitList end
    local excludes = hasExclude and HealKit.GetHealExcludes() or nil
    local stopSet = hasStop and HealKit.GetStopHealAuraIds() or nil
    local out = {}
    for _, unit in ipairs(unitList) do
        local keep = true
        if UnitExists(unit) and not UnitIsDeadOrGhost(unit) then
            if excludes then
                local g = UnitGUID(unit)
                if g and excludes[g] then keep = false end
            end
            if keep and stopSet and HealKit.HasStopHealAura(unit, stopSet) then keep = false end
        end
        if keep then out[#out + 1] = unit end
    end
    return out
end

-- 全部开放时无需额外猜职责。明确分配的坦克和治疗优先，未分工的单位保持可治疗。
function HealKit.ProfileAllows(unit)
    local cfg=LiuyueChrono:GetSpecConfig()
    if type(cfg)~="table" then return true end
    local n=tonumber(unit:match("^raid(%d+)$"))
    if not n and UnitInRaid then n=UnitInRaid(unit) end
    if type(n)=="number" and GetRaidRosterInfo then
        local sub=select(3,GetRaidRosterInfo(n))
        if sub and cfg["healTeam"..sub]==false then return false end
    end
    local role=UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
    if role=="TANK" or (GetPartyAssignment and GetPartyAssignment("MAINTANK",unit)) then return cfg.healRoleTank~=false end
    if role=="HEALER" then return cfg.healRoleHealer~=false end
    if role=="DAMAGER" and (cfg.healRoleMelee==false or cfg.healRoleRanged==false) then
        local guessed=HealKit.GuessRole(unit,nil,UnitHealthMax(unit),math.huge)
        if guessed=="MELEE" then return cfg.healRoleMelee~=false end
        if guessed=="RANGE" or guessed=="RANGED" then return cfg.healRoleRanged~=false end
    end
    return true
end

-- 有多个单位代号时优先保留稳定的团队/小队代号。焦点切换不会把排队中的治疗带走。
function HealKit.DistinctUnits(units)
    local seen, result = {}, {}
    for _,unit in ipairs(units) do
        local guid=UnitExists(unit) and UnitGUID(unit)
        if guid then
            -- 团队优先 raidN，治疗祷言和联结治疗需要所属小队，包括自己。
            local rank=unit:match("^raid") and 4 or unit=="player" and 3 or unit=="focus" and 1 or 2
            local found=seen[guid]
            if not found then
                result[#result+1]=unit
                seen[guid]={index=#result,rank=rank}
            elseif rank>found.rank then
                result[found.index]=unit
                found.rank=rank
            end
        end
    end
    return result
end

function HealKit.ReadyRank(id)
    local skills=LiuyueChrono.RotationSkills
    local rank
    if skills and skills.Learned then rank=skills.Learned(GetSpellInfo(id) or "",id)
    elseif not IsSpellKnown or IsSpellKnown(id) then rank=id end
    if rank==true then rank=id end
    if rank and HealKit.SpellReady(rank) and (not IsUsableSpell or IsUsableSpell(rank)) then return rank end
end

local function cfg(key, fallback)
    local value=LiuyueChrono:GetSpecConfig(key)
    if value==nil then return fallback end
    return value
end

function HealKit.PullWindow(key, default)
    local pp=LiuyueChrono.HealPrepull or LiuyueChrono.Prepull
    if UnitAffectingCombat("player") or not pp or not pp:Active() then return true end
    local sec=cfg(key,default)
    return sec>0 and pp:Within(sec)
end

-- 开关与目标合并。已保存的旧开关保持生效，用户改选后同时更新旧键。
local modes={"自动","自己","手动后续","优先位 1","优先位 2","优先位 3","关闭","指定当前队友"}
function HealKit.CareMode(key,enabled,gate)
    if not cfg(enabled,true) or (gate and not cfg(gate,true)) then return 7 end
    return cfg(key,1)
end

function HealKit.CareOption(key,enabled,gate,title,order)
    local labels={}
    for i,label in ipairs(modes) do labels[i]=label end
    local function caption()
        local name=cfg(key.."Name","")
        labels[8]=name~="" and ("指定·"..name) or modes[8]
    end
    caption()
    return {type="select",name=title,order=order,values=labels,
        desc="自动按优先名单、友方焦点、主坦或坦克选人。手动后续只维护本人已挂的目标。优先位跟随名单。先选中友方队友再选指定，换人时先切回自动。",
        get=function() return HealKit.CareMode(key,enabled,gate) end,
        set=function(_,v)
            v=tonumber(v)
            if not modes[v] then return end
            if v==8 then
                if not UnitExists("target") or not UnitIsFriend("player","target") or not UnitGUID("target") then return end
                LiuyueChrono:SetSpecConfig(key.."Guid",UnitGUID("target"))
                LiuyueChrono:SetSpecConfig(key.."Name",UnitName("target") or "")
                caption()
            end
            LiuyueChrono:SetSpecConfig(key,v)
            LiuyueChrono:SetSpecConfig(enabled,v~=7)
            if gate then LiuyueChrono:SetSpecConfig(gate,v~=7) end
        end}
end

function HealKit.Choice(key,title,order,labels,default,desc)
    return {type="select",name=title,order=order,values=labels,desc=desc,
        get=function() return cfg(key,default) end,
        set=function(_,v)
            v=tonumber(v)
            if labels[v] then LiuyueChrono:SetSpecConfig(key,v) end
        end}
end
function HealKit.Range(key,title,order,min,max,step,default,desc)
    return {type="range",name=title,order=order,min=min,max=max,step=step,desc=desc,
        get=function() return cfg(key,default) end,
        set=function(_,v)
            v=tonumber(v)
            if v then LiuyueChrono:SetSpecConfig(key,math.max(min,math.min(max,v))) end
        end}
end

-- 只从通过停疗、排除名单、职责及小队过滤的单位中挑选。不会向失效焦点直接施法。
-- 记录的是已观察到的本人光环，提示一次不算成功。手动续期模式不会另找替代者。
function HealKit.CareTarget(state,mode,units,spell,fallback)
    local map,active,main,tank={},nil,nil,nil
    local activeBlocked=false
    local previous=state.mode
    state.mode=mode
    if previous~=mode then state.last=nil;state.nextTry=nil;state.misses=0 end
    if mode==7 then return end
    for _,unit in ipairs(units) do
        local friendly=unit=="player" or (UnitIsConnected and UnitIsConnected(unit) and UnitIsFriend("player",unit))
        if friendly and not UnitIsDeadOrGhost(unit) and HealKit.ProfileAllows(unit) then
            local guid=UnitGUID(unit)
            if guid then
                local has=HealKit.HasAura(unit,spell,false,true)
                if has then active=unit;state.last=guid end
                if HealKit.Healable(unit,spell) then
                    map[guid]=unit
                    if GetPartyAssignment and GetPartyAssignment("MAINTANK",unit) then main=main or unit end
                    if UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)=="TANK" then tank=tank or unit end
                elseif has then activeBlocked=true end
            end
        end
    end
    if mode==8 then return map[cfg(state.key.."Guid")],active end
    if mode==3 then return map[state.last],active end
    if mode==2 then return map[UnitGUID("player")],active end
    local useList=not LiuyueChronoCommunityDB or LiuyueChronoCommunityDB.showPriorityHealPanel~=false
    local targets=useList and HealKit.GetPriorityTargets() or {}
    if mode>=4 then
        local entry=targets[mode-3]
        return entry and map[entry.guid],active
    end
    for _,entry in ipairs(targets) do
        if map[entry.guid] then return map[entry.guid],active end
    end
    local focus=UnitExists("focus") and map[UnitGUID("focus")]
    if focus then return focus,active end
    if active and not activeBlocked then state.outSince=nil; return active,active end
    if activeBlocked then
        state.outSince=state.outSince or GetTime()
        if GetTime()-state.outSince<3 then return nil,active end
    else state.outSince=nil end
    local pick=main or tank or (fallback and map[UnitGUID(fallback)])
    return pick,active
end

-- 缺失光环时先让其他治疗通过，再有限重试。按 GUID 隔离换人，避免一直占用推荐。
function HealKit.Offer(state,unit,due)
    local guid=unit and UnitGUID(unit)
    if not due or not guid or guid~=state.offer then
        state.nextTry,state.misses,state.offer,state.untilTime=nil,0,guid,nil
    end
    if not due or not guid then return false end
    local now=GetTime()
    if state.nextTry and now-state.nextTry>5 then state.misses=0 end
    if state.untilTime and now<state.untilTime then return true end
    if state.nextTry and now<state.nextTry then return false end
    state.untilTime=now+0.85
    state.misses=(state.misses or 0)+1
    state.nextTry=now+(state.misses>=3 and 12 or 1.6)
    return true
end

-- 按当前小队或团队规模决定群伤；每个 GUID 只统计一次。
function HealKit.Pressure(pool)
    if not UnitAffectingCombat("player") or not cfg("healBurst",true) then return false end
    local raid=HealKit.GroupMode()=="raid"
    local needed=raid and cfg("raidHurtCount",8) or cfg("partyHurtCount",3)
    local line=cfg("burstHealPct",70)
    for _,info in ipairs(pool) do
        if info.pct<line then
            needed=needed-1
            if needed<=0 then return true end
        end
    end
    return false
end

-- 设置变化时清掉该专精的上一条推荐，避免切换目标模式后继续使用旧宏。
function HealKit.RefreshOnEdit(options,reset)
    for _,option in pairs(options) do
        local setter=option.set
        if setter then
            option.set=function(...)
                setter(...)
                reset()
            end
        end
    end
    return options
end

function HealKit.PressureOptions(t)
    t.healBurst={type="toggle",name="群伤强化治疗",order=30,
        desc="血线和受伤人数达到条件时提高治疗优先级。保留急救、技能开关和各自冷却限制。",
        get=function() return cfg("healBurst",true) end,
        set=function(_,v) LiuyueChrono:SetSpecConfig("healBurst",not not v) end}
    t.burstHealPct=HealKit.Range("burstHealPct","群伤血线（%）",31,40,95,5,70,"低于此血线的队员计入群伤人数。")
    t.partyHurtCount=HealKit.Range("partyHurtCount","小队群伤人数",32,1,5,1,3)
    t.raidHurtCount=HealKit.Range("raidHurtCount","团队群伤人数",33,2,25,1,8)
end
