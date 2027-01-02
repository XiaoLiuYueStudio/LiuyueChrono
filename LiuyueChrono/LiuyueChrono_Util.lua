-- ============================================================
-- 小六月输出助手 公共工具层
-- 各专精循环共用的判定与换算函数集中于此，循环文件只做
-- 本专精的优先级决策，避免同类逻辑在多个文件里各写一份。
-- ============================================================
local _, LiuyueChrono = ...

local CS = LiuyueChrono.CombatState

local Util = {}
LiuyueChrono.Util = Util

-- ============================================================
-- 施法窗口：客户端 SpellQueueWindow（毫秒）换算为秒，
-- 设 0 时 tonumber("0")=0 是有效值不会走 or 兜底，故保留下限保护。
-- floor 可选（09-14 新增），默认 0.4 —— 既有全部调用方不传参，口径完全不变。
-- 需要更贴合自身 meta.sqw 的专精可显式传更小的下限：0.4 会把近战推荐值
-- （猫150/近战180）整体托平，使「临掉」判定比真实施法队列窗口宽 0.22~0.25 秒。
-- 旧写法同位置是 `CVar/1000 or .1`，并无 0.4 下限。
-- 只改下限不动默认值：各专精的循环阈值多是在 0.4 现实下实战调定的，
-- 全局降下限会一次性改变所有近战专精的补 dot/buff 时机，须逐个专精显式选择。
-- ============================================================
function Util.CastWindow(floor)
    -- 显式传 0 的循环跟随客户端真实窗口。保留其他专精已有的下限。
    if floor == 0 and C_Spell and C_Spell.GetSpellQueueWindow then
        local ok, ms = pcall(C_Spell.GetSpellQueueWindow)
        if ok and type(ms) == "number" and ms >= 0 then return ms / 1000 end
    end
    return math.max((tonumber(GetCVar("SpellQueueWindow")) or 400) / 1000, floor or 0.4)
end

-- ============================================================
-- 动态施法队列窗口：按专精写客户端 SpellQueueWindow（毫秒）。
-- 推荐值：法系 400 / 猎人 250 / 近战 180 / 猫 150——长窗口利于
-- 读条预排（法系锁队列），短窗口防近战高频 GCD 下误排队。
-- 天赋检测确认专精后调用；当前值已一致时不重复写。
-- APL/Util 的 CastWindow 读同一 CVar 会自动跟随，无需改动。
-- ============================================================
-- 推荐值与分类标签已收编至各循环文件 meta（sqw/sqwLabel），
-- 经 Registry 统一派生（无声明时近战180/“近战180”兜底不变，见 LiuyueChrono_Registry.lua）。
-- 注：本文件加载早于 Registry，只能在调用时（运行时）动态访问。

-- 查询某专精的推荐默认值（无覆盖时的应用值）
function Util.DefaultSpellQueueWindow(spec)
    local Registry = LiuyueChrono.Registry
    if Registry then
        return Registry.GetSQW(spec)
    end
    return 180
end

-- 查询某专精的推荐分类标签（如“法系400”）
function Util.SpellQueueWindowLabel(spec)
    local Registry = LiuyueChrono.Registry
    if Registry then
        return Registry.GetSQWLabel(spec)
    end
    return "近战180"
end

function Util.ApplySpellQueueWindow() end

-- ============================================================
-- 战斗判定：实测打木桩读条攻击时玩家战斗位为 false，
-- 玩家战斗位 / 宠物战斗位 / 正在对敌读条引导，任一成立即在战
-- ============================================================
function Util.InCombat()
    if UnitAffectingCombat("player") or UnitAffectingCombat("pet") then
        return true
    end
    return (UnitCastingInfo("player") or UnitChannelInfo("player")) ~= nil
        and UnitExists("target") and UnitCanAttack("player", "target")
end

-- ============================================================
-- 资源与血量百分比
-- ============================================================
function Util.ManaPercent()
    local maxMana = UnitPowerMax("player", 0)
    return maxMana > 0 and (UnitPower("player", 0) / maxMana) * 100 or 100
end

function Util.HPPercent(unit)
    if not UnitExists(unit) then return 100 end
    local maxHP = UnitHealthMax(unit)
    return (maxHP and maxHP > 0) and (UnitHealth(unit) / maxHP * 100) or 100
end

-- ============================================================
-- buff/debuff 剩余时间哨兵防御：存在但时间解析失败返回 -1，
-- 按给定兜底值（近满时长）计算，避免误判为不存在
-- ============================================================
-- ============================================================
-- 法术名字静态缓存（2026-11-03 性能）
--   GetSpellInfo 的第 1 返回值（名字）永远不会变，缓存后战斗中零 C 调用。
--   注意：多返回值用法（rank/icon/castTime…）不能用本函数，必须直接调 GetSpellInfo。
-- ============================================================
local _spellNameCache = {}
function Util.SpellName(spellID)
    if not spellID then return nil end
    local v = _spellNameCache[spellID]
    if v == nil then
        v = GetSpellInfo(spellID) or false
        _spellNameCache[spellID] = v
    end
    return v or nil
end


-- ============================================================
-- 距离判定（2026-11-03）：多方法兜底
--   背景：本服 UnitPosition 对敌方单位恒返回 nil，CheckInteractDistance 只有 8 码一档，
--   单靠任一方法都不可靠（冰法"近战位"、AOE 计数、冲锋判定都受影响）。
--   这里按可靠性从高到低依次尝试，任一命中即返回，并记录来源便于诊断。
-- ============================================================
-- 物品射程候选表：{ 码数, {候选物品ID...} }，按码数升序。
-- 注意 IsItemInRange 依赖**背包里有该物品**，所以每档放多个候选（老插件实测可用的那批 +
-- LibRangeCheck HarmItems 里的备选），任一命中即算该档。
local RANGE_ITEMS = {
    { 5,  { 8149, 17117, 1191 } },                  -- 巫毒护符 / 捕鼠笛 / 石块
    { 8,  { 3434 } },                               -- 煤块
    { 10, { 9606, 10699, 17626, 17689 } },          -- 树人容器 / 耶金荆棘 / 霜狼口套 / 雷矛项圈
    { 11, { 12404 } },                              -- 粗糙的石头
    { 15, { 4559, 5956 } },                         -- 丘的宝物 / 铁匠锤
    { 20, { 2901 } },                               -- 矿工锄
}

local function tryLibRangeCheck(unit)
    local lib = LibStub and LibStub("LibRangeCheck-3.0", true)
    if not lib or not lib.GetRange then return nil end
    local ok, minR, maxR = pcall(lib.GetRange, lib, unit)
    if ok and type(maxR) == "number" then
        return { dist = maxR, yards = maxR, src = "LibRangeCheck" }
    end
    return nil
end

local function tryUnitDistance(unit)
    if not UnitDistanceSquared then return nil end
    local ok, sq = pcall(UnitDistanceSquared, unit)
    if ok and type(sq) == "number" and sq > 0 then
        return { dist = math.sqrt(sq), yards = nil, src = "UnitDistanceSquared" }
    end
    return nil
end

local function tryItems(unit, wantYards)
    if not IsItemInRange then return nil end
    -- 【11-11】IsItemInRange 在本服是**保护函数**：战斗中调用会触发
    --   ADDON_ACTION_BLOCKED（插件 'LiuyueChrono' 尝试调用保护功能），
    --   把安全按钮的执行链污染 → 之后按绑定键不放技能、推荐也卡住。
    --   距离探测还有 UnitDistanceSquared / 姓名板 / IsSpellInRange 等非保护路径，
    --   战斗中直接放弃这一路即可。
    if InCombatLockdown and InCombatLockdown() then return nil end
    local best
    for _, it in ipairs(RANGE_ITEMS) do
        local yard, ids = it[1], it[2]
        if wantYards and yard > wantYards then break end
        for _, item in ipairs(ids) do
            local ok, r = pcall(IsItemInRange, item, unit)
            if ok and r == true then best = yard; break end
        end
    end
    if best then return { dist = best, yards = best, src = "IsItemInRange" } end
    return nil
end

local function tryInteract(unit, wantYards)
    if not CheckInteractDistance then return nil end
    -- CheckInteractDistance 档位：1≈28码 / 2≈11码 / 3≈8码
    local tiers = { { 3, 8 }, { 2, 11 }, { 1, 28 } }
    for _, t in ipairs(tiers) do
        local yard = t[2]
        if not wantYards or yard <= wantYards then
            local ok, r = pcall(CheckInteractDistance, unit, t[1])
            if ok and r == true then
                return { dist = yard, yards = yard, src = "CheckInteractDistance" }
            end
        end
    end
    return nil
end

-- A) 姓名板距离：目标 GUID ↔ nameplateN，再取 UnitDistanceSquared
local function tryNameplateDistance(unit)
    if not UnitDistanceSquared then return nil end
    local g = UnitGUID(unit)
    if not g then return nil end
    for i = 1, 40 do
        local p = "nameplate" .. i
        if UnitExists(p) and UnitGUID(p) == g then
            local ok, sq = pcall(UnitDistanceSquared, p)
            if ok and type(sq) == "number" and sq > 0 then
                return { dist = math.sqrt(sq), yards = nil, src = "nameplate距离" }
            end
            break
        end
    end
    return nil
end

-- B) 施法结果推断：最近一次对目标施法成功/失败（距离原因），8 秒有效
local castHint = { guid = nil, inRange = false, yards = nil, t = 0 }

function Util.NoteCastResult(guid, ok, spellRangeYards)
    if not guid then return end
    local r = tonumber(spellRangeYards)
    if r and r > 40 then return end            -- 只关心近战/短射程技能（远程技能不能证明近战位）
    castHint.guid = guid
    castHint.inRange = ok and true or false
    castHint.yards = (ok and r) or nil          -- 成功：至少在该技能射程内
    castHint.t = GetTime()
end

local function tryCastHint(unit, wantYards)
    if not castHint.guid or (GetTime() - castHint.t) > 8 then return nil end
    if UnitGUID(unit) ~= castHint.guid then return nil end
    if castHint.inRange then
        local shown = castHint.yards or 5
        if wantYards and shown > wantYards then return nil end
        return { dist = shown, yards = shown, src = "施法成功推断" }
    end
    return nil                                   -- 失败只用于证明"超出"，不能证明"在内"
end

-- 返回 { dist, yards, src } 或 nil（都不命中=超出所有可判定档位）
function Util.RangeProbe(unit, wantYards, spellName)
    if not unit or not UnitExists(unit) then return nil end
    local r = tryLibRangeCheck(unit)
    if r and (not wantYards or (r.yards or r.dist) <= wantYards) then return r end
    r = tryUnitDistance(unit)
    if r and (not wantYards or r.dist <= wantYards) then return r end
    r = tryNameplateDistance(unit)
    if r and (not wantYards or r.dist <= wantYards) then return r end
    r = tryItems(unit, wantYards)
    if r then return r end
    r = tryInteract(unit, wantYards)
    if r then return r end
    r = tryCastHint(unit, wantYards)
    if r then return r end
    -- 最后兜底：已知射程技能判定（本服近战技能按 2~3 码误判，只作最后一路）
    if spellName and IsSpellInRange then
        local ok, res = pcall(IsSpellInRange, spellName, unit)
        if ok and res == 1 then
            return { dist = wantYards or 10, yards = wantYards or 10, src = "IsSpellInRange:" .. tostring(spellName) }
        end
    end
    return nil
end

-- 是否在指定码内（多方法任一命中即真）
function Util.WithinYards(unit, yards, spellName)
    return Util.RangeProbe(unit, yards, spellName) ~= nil
end

-- 【11-20】严格距离判定：**丢弃「施法成功推断」**
--   起因：tryCastHint 在任意法术(寒冰箭 30 码)成功命中后 8 秒内都会返回 { yards = castHint.yards or 5 }，
--   即"默认 5 码"——于是 RangeProbe 对任何 wantYards>=5 都恒真（远距离冰法被判成"贴脸"）。
--   本函数只认「有真实档位依据」的几路：LibRangeCheck / UnitDistanceSquared / 姓名板 / 射程物品 / 交互档。
--   注意：本服 UnitPosition 读不到敌方坐标，精确距离常不可得，此时退化为档位判定
--   （交互档 8/11/28，物品档 5/8/10/11/15/20——取决于背包里有没有这些物品）。
function Util.WithinYardsStrict(unit, yards)
    if not unit or not UnitExists(unit) then return false end
    local want = tonumber(yards)
    local r = tryLibRangeCheck(unit)
    if r and (r.yards or r.dist) then
        return (not want) or ((r.yards or r.dist) <= want)
    end
    r = tryUnitDistance(unit)
    if r and r.dist then return (not want) or (r.dist <= want) end
    r = tryNameplateDistance(unit)
    if r and r.dist then return (not want) or (r.dist <= want) end
    r = tryItems(unit, want)
    if r then return true end
    r = tryInteract(unit, want)
    if r then return true end
    return false        -- 判定不出来 → 当作"不在指定码内"（宁可多打冰枪，也不永久不出）
end

-- 诊断文本：把每路方法的结果列出来（排查"为什么没判成近战位"）
function Util.RangeDiag(unit, wantYards, spellName)
    unit = unit or "target"
    local parts = {}
    if not UnitExists(unit) then return "无目标" end
    local lib = tryLibRangeCheck(unit)
    parts[#parts + 1] = "LibRangeCheck=" .. (lib and tostring(lib.dist) or "无/未装")
    local ud = tryUnitDistance(unit)
    parts[#parts + 1] = "UnitDistSq=" .. (ud and string.format("%.1f", ud.dist) or "不支持")
    local it = tryItems(unit, wantYards)
    parts[#parts + 1] = "物品射程=" .. (it and tostring(it.yards) or "超范围")
    local ic = tryInteract(unit, wantYards)
    parts[#parts + 1] = "交互档=" .. (ic and tostring(ic.yards) or "超范围")
    if spellName and IsSpellInRange then
        local ok, res = pcall(IsSpellInRange, spellName, unit)
        parts[#parts + 1] = "技能射程=" .. (ok and tostring(res) or "err")
    end
    local np = tryNameplateDistance(unit)
    parts[#parts + 1] = "姓名板距离=" .. (np and string.format("%.1f", np.dist) or "无")
    local ch = tryCastHint(unit, wantYards)
    parts[#parts + 1] = "施法推断=" .. (ch and (tostring(ch.yards or "?") .. "码") or "无")
    local hit = Util.RangeProbe(unit, wantYards, spellName)
    parts[#parts + 1] = "结论=" .. (hit and (tostring(hit.yards or hit.dist) .. "码(" .. hit.src .. ")") or "全不命中")
    return table.concat(parts, " ")
end

function Util.Remain(raw, fallback)
    if raw == -1 then return fallback end
    return raw
end

-- ============================================================
-- 目标是否正在施法且可打断
-- UnitCastingInfo 第8个返回值 notInterruptible: nil/false=可断, true=钢条
-- ============================================================
function Util.TargetIsCasting()
    local name, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
    if name and not notInterruptible then
        return true
    end
    local channelName, _, _, _, _, _, notInterruptible2 = UnitChannelInfo("target")
    if channelName and not notInterruptible2 then
        return true
    end
    return false
end

-- ============================================================
-- 本人失控状态检测
-- ============================================================
-- 失控接口因客户端版本而异；没有接口时继续按本人减益确认。
local fearAura={[36922]=true,[64386]=true,[5246]=true,[8122]=true,[8124]=true,[10888]=true,[10890]=true,
    ["恐惧"]=true,["惊骇尖啸"]=true,["恐惧尖啸"]=true,["心灵尖啸"]=true,["恐惧嚎叫"]=true,
    ["低沉咆哮"]=true,["破胆咆哮"]=true,["破胆怒吼"]=true,["煽动惊恐"]=true,["恐吓"]=true,["恐慌"]=true}
function Util.FearAura(name,id,alt) return fearAura[id] or fearAura[alt] or fearAura[name] end
local function lossType(count,info,byUnit)
    if not count or not info then return end
    local ok,n
    if byUnit then ok,n=pcall(count,"player") else ok,n=pcall(count) end
    if not ok or type(n)~="number" then return end
    local other
    for i=1,math.min(40,n) do
        local success,data
        if byUnit then success,data=pcall(info,"player",i) else success,data=pcall(info,i) end
        if success and type(data)=="table" and (type(data.timeRemaining)~="number" or data.timeRemaining>0.25) then
            if data.locType=="FEAR" then return "fear" end
            if data.locType=="STUN" then other="stun" end
        end
    end
    return other
end
function Util.ControlKind()
    local api=C_LossOfControl
    if api then
        return lossType(api.GetActiveLossOfControlDataCountByUnit,api.GetActiveLossOfControlDataByUnit,true)
            or lossType(api.GetActiveLossOfControlDataCount,api.GetActiveLossOfControlData,false)
    end
end
function Util.HasFear() return Util.ControlKind()=="fear" end

-- ============================================================
-- 目标预估存活时间（秒）：与敏锐贼同款的战斗中死亡预估（最简单版）
-- 掉血速率预估（GetDeathPredictTime，移动平均外推）> 血量百分比估算（每秒0.5%线性）> 999 兜底
-- 不掺手填时长/FE融合（那些只服务于敏锐贼的消失计划）
-- 踩坑：旧实现调用 BossTimer.GetTargetDeadTime（该方法不存在）恒兜底 999，
-- 导致厄运诅咒门槛形同虚设，短战斗也上厄运（2026-08-18 修复）
-- ============================================================
function Util.TargetDeadTime()
    -- 1. 战斗中掉血速率预估：基于目标掉血移动平均外推，开打几秒后即可用
    if LiuyueChrono.GetDeathPredictTime then
        local pred = LiuyueChrono:GetDeathPredictTime()
        if pred and pred > 0 then return pred end
    end

    -- 2. 血量百分比估算：剩余血量百分比 × 2（假设每秒掉0.5%）
    if CS and CS.GetTargetDeadTime then
        local est = CS:GetTargetDeadTime()
        if est and est > 0 then return est end
    end

    -- 3. 完全无数据（木桩/目标未掉血）：兜底 999 不拦截 DOT/CD 决策
    return 999
end

-- ============================================================
-- 当前读条/引导剩余时间（秒），无读条返回 0
-- ============================================================
function Util.CastingRemain()
    local _, _, _, _, endTime = UnitCastingInfo("player")
    if not endTime then
        _, _, _, _, endTime = UnitChannelInfo("player")
    end
    if not endTime then return 0 end
    return math.max(0, endTime / 1000 - GetTime())
end

-- ============================================================
-- 读条职业 GCD 延展：读条期间把剩余读条时间计入公共冷却，
-- 保证只推荐「当前条读完时正好就绪」的技能
-- ============================================================
function Util.GCDCover(baseGCD)
    return math.max(Util.CastingRemain(), baseGCD or 0)
end

-- 两种白字事件的副手标记字段不同，英勇和顺劈也会替代一次主手挥砍。
function Util.WarriorSwingEvent(...)
    local _, event, _, guid = ...
    if event == "SWING_DAMAGE" or event == "SWING_MISSED" then
        local offHand = select(event == "SWING_DAMAGE" and 21 or 13, ...)
        return guid, event, nil, offHand ~= true and offHand ~= 1
    end
    local spell = select(12, ...)
    local mainHand = (event == "SPELL_DAMAGE" or event == "SPELL_MISSED")
        and (spell == 47450 or spell == 47520)
    return guid, event, spell, mainHand
end

-- ============================================================
-- 含急速的动态读条时间（秒）
-- ============================================================
function Util.CastTime(spellId)
    local baseCastTimeMS = select(4, GetSpellInfo(spellId)) or 0
    if baseCastTimeMS == 0 then return 0 end
    local haste = UnitSpellHaste("player") or 0
    return baseCastTimeMS / (1 + haste / 100) / 1000
end

-- ============================================================
-- 技能冷却换算：扣除 GCD 剩余后的就绪倒计时
-- ============================================================
function Util.CD(spellId, gcdRemain)
    return math.max(0, (CS:GetSpellCD(spellId) or 999) - (gcdRemain or 0))
end

-- 按名称查找单位帧：target/focus/boss1-4/姓名板（提取自敏锐贼 TocFindUnit，公共化供 SceneBurstOK 检测 XT-002 心脏）
function Util.FindUnitByName(name)
    if UnitExists("target") and UnitName("target") == name then return "target" end
    if UnitExists("focus") and UnitName("focus") == name then return "focus" end
    for i = 1, 4 do
        local u = "boss" .. i
        if UnitExists(u) and UnitName(u) == name then return u end
    end
    local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
    if plates then
        for u in pairs(plates) do
            if UnitExists(u) and UnitName(u) == name then return u end
        end
    end
    return nil
end

-- ============================================================
-- 场景爆发门控：策略表标记 burstNeedsBossTarget 的战斗（如基尔加丹729）中，
-- 目标非Boss级单位（起始小怪期）时压制爆发，切目标到Boss本体才放行；
-- 目标将死（≤20秒）兜底放行，避免小怪波拖死爆发。
-- 坦克/治疗专精不接本门控（爆发属仇恨/生存资源），各 DPS 循环的
-- 大爆发技能推荐处 and 本函数即可；本文件加载早于 APL，运行时访问。
-- ============================================================

-- XT-002(747)心脏锁存：心脏 unit「拆解者之心」出现过即置位，脱战重置。
--   区分「心脏还没出(前压制)」vs「心脏已打完(恢复正常)」——时光服心脏只暴露一次，打完后
--   heartUnit 消失，若无此锁存会误判回「心脏前」把剩余战斗爆发全死压（2026-10-18 修复）。
local xtHeartEverSeen = false

function Util.SceneBurstOK(unit)
    unit = unit or "target"
    local v2 = LiuyueChrono.V2
    local burst = v2 and v2.Burst
    if burst and not burst:AllowedOnTarget(unit) then return false end
    local APL = LiuyueChrono.APL
    local BS = LiuyueChrono.BossStrats
    -- 小怪名直接压制（不依赖 ENCOUNTER_START 是否已 firing / Boss战判定）：
    -- 基尔加丹起始 3 个虚空使者当小怪处理，切到 Boss 本体前禁爆发（2026-09-05 实测泄漏修复）
    if BS and BS.BurstHoldAddNames then
        local tName = UnitName(unit) or ""
        if tName ~= "" and BS.BurstHoldAddNames[tName] then return false end
    end
    -- XT-002(747) 心脏场景门控（2026-10-13 公共化全职业生效；2026-10-18 修心脏打完后死压 bug）
    --   心脏出现前(xtHeartEverSeen=false)：压制全职业爆发（憋到心脏期一起交，最大化心脏伤害）
    --   心脏期(heartUnit 在场)：只放行打心脏本体「拆解者之心」，周围小怪(XM-024等)压制（Q1 剑刃乱舞不为小怪）
    --   心脏打完后(xtHeartEverSeen 且 heartUnit 消失)：恢复正常爆发——时光服心脏只暴露一次，之后近2分钟
    --     战斗若继续压制会把第二轮冰脉/爆发全憋死（实测 01:39 心脏后开第二轮冰脉）
    local HEART_NAME = "拆解者之心"
    local xtName = UnitName(unit) or ""
    local xtEnc = LiuyueChrono.currentEncounterID or 0
    local heartUnit = Util.FindUnitByName(HEART_NAME)
    if not UnitAffectingCombat("player") then xtHeartEverSeen = false end  -- 脱战重置锁存（防跨战斗污染）
    if heartUnit then xtHeartEverSeen = true end                            -- 心脏出现过就锁存
    if xtEnc == 747 or xtName:find("XT-002", 1, true) or xtHeartEverSeen then
        if heartUnit then
            return xtName == HEART_NAME          -- 心脏期只放行心脏本体
        elseif not xtHeartEverSeen then
            return false                         -- 心脏还没出现 → 心脏前压制
        end
        -- 心脏已打完(xtHeartEverSeen 且 heartUnit 消失) → 不压制，落到下方常规 boss 逻辑
    end
    -- 爆发门控（BurstGate）：boss 关键技能窗口内全职业统一禁爆发
    --   数据来源：LiuyueChrono_BurstGate（FOHL burstBlock 9 条）
    --   放在所有场景门控之后、返回放行之前：只做"额外否决"，不放行任何原本被压制的场景
    local function burstGateBlocked()
        local G = LiuyueChrono.BurstGate
        if not G then return false end
        local ok = G:ShouldBlock()
        return ok and true or false
    end
    if not (APL and APL.IsBossFight and APL:IsBossFight()) then return not burstGateBlocked() end
    if not (BS and BS.GetStrategy) then return not burstGateBlocked() end
    local strategy = BS:GetStrategy(UnitName(unit) or "", LiuyueChrono.currentEncounterID or 0)
    -- burstNeedsBossTarget：Boss战内目标是Boss级单位才放行（与敏锐贼语义一致）；
    -- 移除旧 TargetDeadTime<=20 兜底：小怪血薄实测死亡预测很快<20秒，兜底反而把爆发放行到小怪身上
    if strategy and strategy.burstNeedsBossTarget then
        local boss = unit == "target" and APL:IsTargetBossUnit()
            or (unit ~= "target" and burst and burst:IsVerifiedTarget(unit))
        return boss and not burstGateBlocked()
    end
    return not burstGateBlocked()
end

-- ============================================================
-- 爆发就绪判定：只计入真正能放出的爆发源。
-- 未学种族、空槽/无使用效果装备的冷却 API 恒返 0（就绪），
-- 不过滤会让爆发宏每帧被推荐却放不出东西；无可用源返回 999
-- ============================================================
-- 种族爆发：兽人血怒20572/33697、巨魔狂暴26297、德莱尼纳鲁之赐20599、矮人石像20594
-- 血精灵奥术洪流三版本：法力28730/能量25046/符能50613（与FireMage席位一致，覆盖全职业）
local RACE_BURST_IDS = { 20599, 20594, 26297, 20572, 33697, 28730, 25046, 50613 }
local TRINKET_SLOTS = { 13, 14 }

local function UseSlotCD(slot)
    if not LiuyueChrono:IsTrinketEnabled() then return 999 end
    local itemID = GetInventoryItemID and GetInventoryItemID("player", slot)
    if not itemID then return 999 end
    local ok, spellName = pcall(GetItemSpell, itemID)
    if not (ok and spellName) then return 999 end
    return CS:GetItemCD(slot)
end

-- excludeGloves=true 时排除工程手套（元素萨 10-12 方案乙：手套已从爆发宏拆出为独立席位 -322，
-- 爆发宏触发不应再被“仅手套就绪”点燃，否则宏里已无手套 → 空放卡一拍）。默认 nil=含手套，其他专精调用不受影响。
function Util.BurstReadyCD(excludeGloves, excludeRacials)
    local best = 999
    if not excludeRacials then
        for _, id in ipairs(RACE_BURST_IDS) do
            if IsSpellKnown(id) then
                local raceCD = CS:GetSpellCD(id) or 999
                if raceCD < best then best = raceCD end
            end
        end
    end
    if not excludeGloves then
        local glovesCD = CS:GetGlovesCD()
        if glovesCD < best then best = glovesCD end
    end
    for _, slot in ipairs(TRINKET_SLOTS) do
        local slotCD = UseSlotCD(slot)
        if slotCD < best then best = slotCD end
    end
    return best
end
