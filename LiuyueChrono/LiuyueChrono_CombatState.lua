local _, Sharpener = ...

Sharpener.CombatState = {}
local CS = Sharpener.CombatState

-- ============================================================
-- 帧级缓存：同一帧内相同查询复用结果，下一帧自动失效
-- 避免战斗中 GetNextSpell 反复 O(n) 遍历 UnitBuff/UnitDebuff
-- ============================================================
local csFrameTime = -1
local buffDurCache = {}    -- key -> dur (标量，避免每帧创建 {dur,count} 表)
local buffCountCache = {}  -- key -> count
local debuffDurCache = {}  -- key -> dur
local debuffCountCache = {} -- key -> count
local spellCDCache = {}    -- key -> cd
-- 【11-03】背包数量 / 单位名字的 tick 级缓存：同一 tick 内同参数结果必然相同
local itemCountCache = {}  -- itemID -> count
local unitNameCache = {}   -- unit  -> name
local castSnapCache = {}   -- unit  -> 读条快照表（false = 没在读条）

local function InvalidateCacheIfNeeded()
    local now = GetTime()
    if now ~= csFrameTime then
        csFrameTime = now
        if wipe then
            wipe(buffDurCache); wipe(buffCountCache)
            wipe(debuffDurCache); wipe(debuffCountCache)
            wipe(spellCDCache)
            wipe(unitNameCache)
            wipe(castSnapCache)
        else
            for k in pairs(buffDurCache) do buffDurCache[k] = nil end
            for k in pairs(buffCountCache) do buffCountCache[k] = nil end
            for k in pairs(debuffDurCache) do debuffDurCache[k] = nil end
            for k in pairs(debuffCountCache) do debuffCountCache[k] = nil end
            for k in pairs(spellCDCache) do spellCDCache[k] = nil end
        end
    end
end

CS.ID = {
    Ambush = 48691,
    Envenom = 57993,
    Eviscerate = 48668,
    FanOfKnives = 51723,
    Premeditation = 14183,
    Redirect = 1282538,
    Vanish = 26889,
    Shadowstep = 36554,
    Hemorrhage = 48660,
    Garrote = 1284409,
    Rupture = 48672,
    SliceAndDice = 6774,
    ExposeArmor = 8647,
    BladeFlurry = 13877,
    ShadowDance = 51713,
    Stealth = 1784,
    TricksOfTrade = 57934,
    DeathImprint = 1284398,
    GhostlyStrike = 14278,
    Preparation = 14185,
    MasterOfSubtlety = 31665,
    RedirectCharge = 1282539,
    SunderArmor = 7386,
    -- 同 APL.ID.T9Buff：T9 两件套 proc「节能」= 67210（已确认；下个技能 -40 能量，15 秒）
    T9Buff = 67210,
}

function CS:GetSpellCD(spellID)
    InvalidateCacheIfNeeded()
    local cached = spellCDCache[spellID]
    if cached then return cached end
    local start, duration = GetSpellCooldown(spellID)
    local result
    -- 兼容处理：start=0 或 duration=0 均表示技能就绪
    if (not start or start == 0) or (duration and duration == 0) then
        result = 0
    else
        result = math.max(0, (start + duration) - GetTime())
    end
    spellCDCache[spellID] = result
    return result
end

-- 当前目标是否正在读条/引导/挂有指定名称的法术（按名匹配，不依赖法术ID）
-- 用途：具名机制的保命触发（如祖尔金旋风斩，2026-08-31）；读条、引导、瞬发挂buff三口径全覆盖，
-- 不做缓存（保命判断需要每帧新鲜度）
function CS:TargetHasNamedSpell(name)
    if not UnitExists("target") then return false end
    local castName = UnitCastingInfo("target")
    if castName == name then return true end
    local chanName = UnitChannelInfo("target")
    if chanName == name then return true end
    -- 瞬发机制：法术以buff形式挂在Boss身上（对敌对单位而言是它的增益，用HELPFUL过滤器）
    local i = 1
    while true do
        local auraName = UnitAura("target", i, "HELPFUL")
        if not auraName then break end
        if auraName == name then return true end
        i = i + 1
        if i > 40 then break end
    end
    return false
end

-- ============================================================
-- 性能重构（2026-10-29 周期性卡帧排查）：scan-once 光环快照
-- 旧实现两大 GC/CPU 热点：
--   ① 每次调用拼 unit..":"..spellID..":"..filter 字符串键——缓存命中也分配，
--      战斗中 15~20 查询 × 10Hz ≈ 每秒近 200 次字符串分配；
--   ② 结果缓存只存「找到了」（resultDur>0 才写入）——查不存在的 buff 永远
--      缓存未命中，每 tick 每查询都整表重扫 UnitBuff/UnitDebuff（无上限扫到
--      nil），且每次都重调 GetSpellInfo。贼循环查的大多是「不在身」的 buff，
--      等于每 tick 十几趟全表扫描 + 每秒上千次原生 API 调用。
-- 新实现：每 tick 对每个 (unit, filter) 只扫一遍光环，建 spellID→/名字→ 的
-- 数值键快照（表跨 tick 复用 wipe，零字符串分配）；所有查询降为 O(1) 表查，
-- 「不在身」也命中快照（d=0 负缓存）。到期时间解析口径与旧实现逐字段一致
-- （arg7→arg8→第6位 expTime6 三级兜底，剩余≤0 绝不返回时间戳原值——记忆
-- 4a07fe3f/2026-10 刺杀木桩事故红线），层数错位清洗（r4 优先、r3≤100 兜底、
-- 非数字归 1）原样保留。新增 100 条扫描护栏（旧实现无上界，异常客户端可死循环）。
-- ============================================================
local spellNameCache = {}   -- spellID -> name|false（GetSpellInfo 名字恒定，持久缓存免每 tick 重查）
local function GetSpellNameCached(spellID)
    local n = spellNameCache[spellID]
    if n == nil then
        n = GetSpellInfo(spellID) or false
        spellNameCache[spellID] = n
    end
    return n or nil
end

local AURA_SCAN_CAP = 100   -- 单次快照扫描的光环条数硬上限（护栏，正常远低于此）
local buffScan, debuffScan = {}, {}   -- 快照根表：unit -> filter -> scan
-- 快照内五张数值/名字键映射（同 tick 内复用，跨 tick wipe）：
--   scanDur[spellID]/scanNameDur[name] -> dur（>0 剩余秒；-1 存在但时间无法解析；0 不存在）
--   scanCnt[spellID]/scanNameCnt[name] -> 层数
local function NewScanEntry()
    return { byID = {}, byIDDur = {}, byName = {}, byNameDur = {}, names = {}, nameTaken = {} }
end

-- 对 (unit, filter) 建/取本 tick 光环快照。isDebuff 选 UnitDebuff/UnitBuff 通道。
local function GetAuraScan(unit, filter, isDebuff, scanRoot)
    local byUnit = scanRoot[unit]
    if not byUnit then byUnit = {}; scanRoot[unit] = byUnit end
    local fkey = filter or ""
    local scan = byUnit[fkey]
    if scan and scan.t == csFrameTime then return scan end
    if not scan then scan = NewScanEntry(); byUnit[fkey] = scan end
    scan.t = csFrameTime
    local byIDDur, byIDCnt = scan.byIDDur, scan.byID
    local byNameDur, byNameCnt = scan.byNameDur, scan.byName
    local names, nameTaken = scan.names, scan.nameTaken
    for k in pairs(byIDDur) do byIDDur[k] = nil end
    for k in pairs(byIDCnt) do byIDCnt[k] = nil end
    for k in pairs(byNameDur) do byNameDur[k] = nil end
    for k in pairs(byNameCnt) do byNameCnt[k] = nil end
    for k in pairs(names) do names[k] = nil end
    for k in pairs(nameTaken) do nameTaken[k] = nil end
    local fetch = isDebuff and UnitDebuff or UnitBuff
    local now = GetTime()
    local i = 1
    while i <= AURA_SCAN_CAP do
        local name, _, r3, r4, _, exp6, arg7, arg8, _, r10, r11 = fetch(unit, i, filter)
        if not name then break end
        -- 层数清洗（口径与旧实现逐行一致）：第4位优先，非数字回退第3位（错位布局层数在 r3，
        -- 图标ID均>1000 用 ≤100 过滤），仍非数字归 1（惩戒骑字符串层数崩溃事故红线）
        local count = r4
        if type(count) ~= "number" and type(r3) == "number" and r3 <= 100 then count = r3 end
        if type(count) ~= "number" then count = 1 end
        -- 到期时间三级兜底（口径与旧实现一致）：arg7 → arg8 → 第6位 expTime6。
        -- 旧实现命中后为此再调一次 UnitBuff 取第6位，这里首行调用就捕获 exp6 省掉二次调用。
        -- ★剩余≤0（已过期）绝不返回时间戳原值，dur 保持 0 → 下方归 -1 哨兵（记忆 4a07fe3f）
        local dur = 0
        local expTime = nil
        if type(arg7) == "number" then
            expTime = arg7
        elseif type(arg8) == "number" then
            expTime = arg8
        end
        if expTime and expTime > 0 then
            local remaining = expTime - now
            if remaining > 0 then dur = remaining end
        end
        if dur == 0 and type(exp6) == "number" and exp6 > 0 then
            local remaining = exp6 - now
            if remaining > 0 then dur = remaining end
        end
        if dur == 0 then dur = -1 end   -- 光环存在但时间无法解析：-1 哨兵（同旧实现）
        -- 双通道索引：名字 + 技能ID（错位布局第10位/标准布局第11位，两个位置都收）。
        -- 同键首条生效，且名字命中优先于 ID 命中（nameTaken 拦截）——严格复刻旧实现
        -- 「按索引序扫描，name==spellName or r10/r10==spellID 首条命中即 break」的优先级：
        -- 若低位序光环的名字已被某查询占用，高位序光环即使 ID 匹配也不得抢先（同 tick 内
        -- 多查询时旧实现总是低位序优先）。
        if byNameDur[name] == nil then
            byNameDur[name] = dur; byNameCnt[name] = count; names[name] = true; nameTaken[i] = true
        end
        -- 战士回血和团队加速同名“嗜血”。这两条光环始终保留各自的 ID，即使名字已登记。
        if not nameTaken[i] or r10==23885 or r10==2825 or r11==23885 or r11==2825 then
            -- nameTaken 只标记「名字首次登记」的光环：重名光环（如同名 DoT 多条）不封锁自己的
            -- ID 通道——旧实现里查询按 ID 命中时从不比对名字，重名不影响 ID 匹配。
            if type(r10) == "number" and byIDDur[r10] == nil then byIDDur[r10] = dur; byIDCnt[r10] = count end
            if type(r11) == "number" and byIDDur[r11] == nil then byIDDur[r11] = dur; byIDCnt[r11] = count end
        end
        i = i + 1
    end
    return scan
end

function CS:GetBuff(unit, spellID, filter)
    InvalidateCacheIfNeeded()
    -- 每 tick 每 (unit,filter) 只扫一遍，查询全部 O(1) 命中快照（含「不在身」d=0 负结果）。
    -- 不再另设结果缓存：纯 spellID 键会让同 tick 内不同 (unit,filter) 的同 ID 查询互相污染，
    -- 而快照查表本身已是 O(1) 零分配，叠加结果缓存无增益反有正确性风险。
    local scan = GetAuraScan(unit, filter, false, buffScan)
    -- 严格等价旧实现：GetSpellInfo 无名字时直接返回 0（旧代码 `if spellName then` 门控，
    -- ID 通道也不走），避免快照新增「无名字但 ID 匹配」路径改变行为
    local nm = GetSpellNameCached(spellID)
    if not nm then return 0, 0 end
    local dur = scan.byIDDur[spellID]
    local cnt = dur and scan.byID[spellID] or 0
    -- 有对方的 ID 证据时禁止同名回退。旧客户端若没有 ID，沿用原来的名称查询。
    if dur==nil and ((spellID==2825 and scan.byIDDur[23885]) or
        (spellID==23885 and scan.byIDDur[2825])) then return 0,0 end
    if dur == nil then
        -- ID 通道未命中 → 名字通道兜底（GetSpellInfo 名称映射不可靠，双通道口径同旧实现）
        dur = scan.byNameDur[nm]
        cnt = dur and scan.byName[nm] or 0
    end
    return dur or 0, cnt or 0
end

-- 同时检查一组控场效果时只取一次单位快照，避免每个姓名板反复查询同一帧。
function CS:HasAnyDebuff(unit, ids)
    InvalidateCacheIfNeeded()
    local scan=GetAuraScan(unit,"HARMFUL",true,debuffScan)
    if not next(scan.names) then return false end
    for i=1,#ids do
        local id=ids[i]
        if scan.byIDDur[id] or scan.names[GetSpellNameCached(id)] then return true end
    end
    return false
end

function CS:GetDebuff(unit, spellID, filter)
    InvalidateCacheIfNeeded()
    local scan = GetAuraScan(unit, filter, true, debuffScan)
    local nm = GetSpellNameCached(spellID)
    if not nm then return 0, 0 end
    local dur = scan.byIDDur[spellID]
    local cnt = dur and scan.byID[spellID] or 0
    if dur == nil then
        dur = scan.byNameDur[nm]
        cnt = dur and scan.byName[nm] or 0
    end
    return dur or 0, cnt or 0
end

-- 「自己维持的减益」专用读取：**不靠 HARMFUL|PLAYER 过滤器**，改逐条判施法者。
-- 当前环境部分 debuff（献祭 47811、暗牧噬灵疫病、暗影/余烬印记等自定义光环）的
-- **施法者字段是空的**，带 |PLAYER 过滤器一条都枚举不到 → 恒读 0 → 手法以为
-- 「没上」无限补同一发（毁灭术「一直打献祭」与暗牧「断渊」同源根因）。
-- 这里扫全量 HARMFUL，按 ID/名字命中后判源（DebuffMine 口径）：
--   * source 为空 → 默认算自己的（空源自发 DoT 救回来）；
--   * source 有值 → 只认 player（外来源明确的同名 debuff 被排除，堵 08-28 卡燃烧）。
-- source 读出来不是字符串（布局意外）时不拦，退化成「去 |PLAYER」的宽松口径，
-- 保证最坏也只等于摘掉过滤器的效果，绝不会比现状更差。
function CS:GetDebuffMine(unit, spellID)
    InvalidateCacheIfNeeded()
    local key = unit .. ":" .. spellID .. ":MINE"
    local cachedDur = debuffDurCache[key]
    if cachedDur and cachedDur > 0 then return cachedDur, (debuffCountCache[key] or 0) end

    local resultDur, resultCount = 0, 0
    local spellName = GetSpellInfo(spellID)
    if spellName and UnitExists(unit) then
        local playerGUID = UnitGUID("player")
        local i = 1
        while true do
            -- 零售布局：1名字 3层数 4驱散类型 5duration 6expirationTime 7source 10/11spellID
            local name, _, r3, r4, r5, r6, source, arg8, _, r10, r11 = UnitDebuff(unit, i, "HARMFUL")
            if not name then break end
            local matched = (name == spellName)
                or (type(r10) == "number" and r10 == spellID)
                or (type(r11) == "number" and r11 == spellID)
            if matched then
                -- 施法者判定（见函数头）：仅当 source 是非空字符串时才严格比对
                local mine = true
                if type(source) == "string" and source ~= "" then
                    mine = (source == "player") or (source == playerGUID)
                        or (playerGUID ~= nil and UnitGUID(source) == playerGUID)
                end
                if mine then
                    local count = r4
                    if type(count) ~= "number" and type(r3) == "number" and r3 <= 100 then count = r3 end
                    if type(count) ~= "number" then count = 1 end
                    -- 到期时间：优先第6位(expirationTime)，再退第7/8位探测
                    local expTime = nil
                    if type(r6) == "number" and r6 > 0 then
                        expTime = r6
                    elseif type(source) == "number" and source > 0 then
                        expTime = source
                    elseif type(arg8) == "number" and arg8 > 0 then
                        expTime = arg8
                    end
                    if expTime and expTime > 0 then
                        local remaining = expTime - GetTime()
                        if remaining > 0 then
                            resultDur = remaining
                            resultCount = count
                        end
                    end
                    if resultDur == 0 and type(r5) == "number" and r5 > 0 then
                        resultDur = r5   -- 第5位=duration（总时长），只读得到总时长时报总时长好过报 -1
                        resultCount = count
                    end
                    if resultDur == 0 then
                        resultDur = -1   -- 存在但时间解析失败：哨兵
                        resultCount = count
                    end
                    break
                end
            end
            i = i + 1
        end
    end
    debuffDurCache[key] = resultDur > 0 and resultDur or nil
    debuffCountCache[key] = resultDur > 0 and resultCount or nil
    return resultDur, resultCount
end

function CS:GetItemCD(slot)
    if slot >= 1 and slot <= 19 then
        local start, duration = GetInventoryItemCooldown("player", slot)
        if not start or start == 0 then return 0 end
        return math.max(0, (start + duration) - GetTime())
    end
    return 0
end

-- ============================================================
-- 物品真实CD通用查询（2026-08-18 v6探测实锤的通道）：
-- 本客户端把旧式全局 GetItemCooldown/GetContainerItemCooldown 砍了，
-- 但提供了现代命名空间 API C_Container.GetItemCooldown(itemID)，
-- 返回 start/duration/enabled（与 GetTime() 同时钟基准），按物品ID直查，
-- 天然覆盖共享冷却类别（速度/狂野药水同start）。API 缺失时返 nil，
-- 调用方各自保留自建闩定/熔断作为兜底。
-- ============================================================
local ccGetItemCooldown = nil
do
    local cc = rawget(_G, "C_Container")
    if type(cc) == "table" and type(cc.GetItemCooldown) == "function" then
        ccGetItemCooldown = cc.GetItemCooldown
    end
end

--- 背包物品剩余真实CD（秒）；API缺失或无CD返回0/nil区分：
--- 返回 nil = API不可用（调用方走自建闩定），返回数字 = 真实剩余秒数
--- 命名注意：与上方按装备槽查询的 CS:GetItemCD(slot) 区分，勿同名覆盖
function CS:GetBagItemCD(itemID)
    if not ccGetItemCooldown then return nil end
    local ok, start, duration = pcall(ccGetItemCooldown, itemID)
    if not ok or type(start) ~= "number" then return nil end
    if start <= 0 or not duration or duration <= 0 then return 0 end
    return math.max(0, start + duration - GetTime())
end

-- ============================================================
-- 菊花茶消耗检测（辅助闩定，真实CD已由 GetItemCD 接管）：
-- 1. 权威源 = C_Container.GetItemCooldown(7676)，天然跨/reload、覆盖共享CD
-- 2. 物品使用不发 SPELL_CAST_SUCCESS → CLEU 闩定仅作API缺失时的辅助路径
-- 3. BAG_UPDATE 背包计数减少 = 喝过（API缺失时的兜底闩）
-- 4. TEA_CD=300 与实测真实CD一致
-- ============================================================
local TEA_SPELL_ID = 9512
local TEA_CD = 300
local TEA_ITEM_ID = 7676
local teaUsedTime = 0

-- 权威检测：背包茶数量减少 = 喝过（不依赖战斗日志，不受客户端 API 差异影响）
local teaBaseline = GetItemCount(TEA_ITEM_ID) or 0
local teaBagFrame = CreateFrame("Frame")
-- 防抖（2026-09-03）：背包插件整理/合并/刷新/搜索高亮时会高频触发 BAG_UPDATE，
-- 旧写法每个事件都 GetItemCount 全背包扫描（~180 格逐格比对）→ 事件风暴叠加导致掉帧。
-- 改为：OnEvent 只置脏标，实际扫描由 OnUpdate 节流到最多每 0.3s 一次，把风暴塌缩成
-- ≤3 次/秒；茶消耗检测延迟 ≤0.3s，对 TeaUsedRecent(8) 的 8s 互斥窗无影响，语义完全保留。
local TEA_BAG_SCAN_MIN = 0.3
local teaBagDirty = false
local teaBagElapsed = 0
teaBagFrame:RegisterEvent("BAG_UPDATE")
teaBagFrame:SetScript("OnEvent", function()
    teaBagDirty = true  -- 只置脏标，不立即扫描（合并背包插件的 BAG_UPDATE 风暴）
end)
teaBagFrame:SetScript("OnUpdate", function(self, elapsed)
    if not teaBagDirty then return end
    teaBagElapsed = teaBagElapsed + elapsed
    if teaBagElapsed < TEA_BAG_SCAN_MIN then return end
    teaBagElapsed = 0
    teaBagDirty = false
    local c = GetItemCount(TEA_ITEM_ID) or 0
    if c < teaBaseline then
        teaUsedTime = GetTime()
        teaBaseline = c
    elseif c > teaBaseline then
        teaBaseline = c  -- 补货/拾取：只移锚点，不误闩
    end
end)

-- 辅助检测：CLEU 9512（若未来客户端恢复物品施法日志可自动生效）

local teaFrame = CreateFrame("Frame")
teaFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
teaFrame:SetScript("OnEvent", function()
    if not LiuyueChrono:GetConfig("enabled") then return end   -- 关闭态静默：不检测、不建表（CLEU 高频）
    if not CombatLogGetCurrentEventInfo then return end
    -- 零分配快速路径（2026-09-06）：先廉价取前3字段找 SPELL_CAST_SUCCESS，绝大多数 CLEU 非施法成功立即返回，
    -- 不再每条都 pcall 一个闭包 + 建整表（沿用 RotationButton castFailProbe 范式）
    local ok, a, b, c = pcall(CombatLogGetCurrentEventInfo)
    if not ok then return end
    if a ~= "SPELL_CAST_SUCCESS" and b ~= "SPELL_CAST_SUCCESS" and c ~= "SPELL_CAST_SUCCESS" then return end
    -- 命中施法成功才建完整表：防御化解析（不同客户端版本可能导致 CLEU 字段位移）
    local info = { CombatLogGetCurrentEventInfo() }
    -- 来源校验：候选区[2..6]命中玩家GUID或名字即视为本人（防其他盗贼喝茶误闩）
    local pguid, pname = UnitGUID("player"), UnitName("player")
    local mine = false
    for i = 2, 6 do
        local v = info[i]
        if v == pguid or v == pname then mine = true break end
    end
    if not mine then return end
    -- spellId：实测在[12]，防御扫描[8..14]覆盖位移
    for i = 8, 14 do
        if info[i] == TEA_SPELL_ID then
            teaUsedTime = GetTime()
            return
        end
    end
end)

--- 菊花茶剩余 CD：真实API优先（跨/reload、覆盖共享CD），自建闩定兜底，取较大者
function CS:GetTeaCD()
    local real = CS.GetBagItemCD and CS:GetBagItemCD(TEA_ITEM_ID)
    local latch = 0
    if teaUsedTime > 0 then
        latch = math.max(0, teaUsedTime + TEA_CD - GetTime())
    end
    if real == nil then return latch end  -- API缺失：退化为纯闩定
    return math.max(real, latch)
end

-- ============================================================
-- 菊花茶推荐失败熔断：兑底宏静默失败等边缘场景（茶数量异常/宏失效）。
-- 同药水熔断同型：背包消耗验证，推荐后超时未消耗则停推自愈。
-- ============================================================
local TEA_REC_VERIFY = 2.5   -- 推荐验证窗口（秒）
local TEA_REC_SKIP = 60      -- 失败后停推时长（秒）
local teaRecTime = 0
local teaRecBag = 0
local teaSkipUntil = 0

--- 菊花茶推荐闸门：true=可推荐（首次调用记录快照），false=验证窗口已过/失败停推
--- 调用方必须把本闸门放在条件链最后一环（前面条件不过时不消耗跟踪状态）
function CS:TeaGateOK()
    -- 真实CD硬门控：茶在CD中直接拒绝推荐（不再走2.5s试错窗口）
    local teaRealCD = CS.GetBagItemCD and CS:GetBagItemCD(TEA_ITEM_ID)
    if teaRealCD and teaRealCD > 0 then return false end
    local now = GetTime()
    if now < teaSkipUntil then return false end
    if teaRecTime > 0 then
        if (GetItemCount(TEA_ITEM_ID) or 0) < teaRecBag then
            teaRecTime = 0  -- 已喝掉：后续 CD 闩定交给 GetTeaCD
        elseif now - teaRecTime >= TEA_REC_VERIFY then
            -- 推荐超时未消耗 → 茶在CD（可能是与药水共享CD）→ 停推自愈
            teaRecTime = 0
            teaSkipUntil = now + TEA_REC_SKIP
            if Sharpener.DebugLog then
                Sharpener:DebugLog("TEA", "菊花茶推荐失败(背包无消耗,可能在CD) → 停推%.0fs", TEA_REC_SKIP)
            end
            return false
        else
            return true  -- 验证窗口内继续展示，等玩家按键
        end
    end
    teaRecTime = now
    teaRecBag = GetItemCount(TEA_ITEM_ID) or 0
    return true
end

-- 是否学过工程学：手套宏三个使用组件（手套工程附魔/热力工程炸药/
-- 萨隆邪铁炸弹）全部要求工程学，非工程玩家按下=静默无动作、不进GCD不进CD，
-- 图标永久闩死在手套宏上（2026-09-07 狂暴战非工程卡宏案）。
-- ★2026-10 修正：原用 GetNumTradeSkills/GetTradeSkillInfo 检测专业名是错的——那是【制作窗口】API，
--   没开窗口返 0、开工程窗口返 48 条配方（“超级加速器”“硝化甘油推进器”…），永远匹配不到“工程学”→恒 false
--   （用户实测坐实：工程号 GetNumTradeSkills=48 仍判 false）。改用【技能行】GetNumSkillLines/GetSkillLineInfo
--   （专业属技能行、name=“工程学”、不依赖窗口）为主，GetProfessions/GetProfessionInfo 兜底；专业名用
--   GetSpellInfo(4036)（工程学 profession spellID）取本地化串，防繁体/英文漏配。
--   true 缓存不重查，false 每次重查。
local engineeringKnown = false
function CS:KnowsEngineering()
    if engineeringKnown then return true end
    local engName = GetSpellInfo(4036)   -- 工程学 profession spellID=4036
    local function isEng(name)
        return type(name) == "string"
            and ((engName ~= nil and name == engName) or name == "工程学" or name == "Engineering")
    end
    -- 方式1：技能行扫描（3.3.5 始终可查、不依赖制作窗口；GetSkillLineInfo 第1返回值=技能行名）
    if GetNumSkillLines and GetSkillLineInfo then
        local ok, n = pcall(GetNumSkillLines)
        if ok and type(n) == "number" then
            for i = 1, n do
                local ok2, skillName = pcall(GetSkillLineInfo, i)
                if ok2 and isEng(skillName) then
                    engineeringKnown = true
                    break
                end
            end
        end
    end
    -- 方式2：GetProfessions 兜底（返回主专业索引；GetProfessionInfo(idx) 第1返回值=专业名）
    if not engineeringKnown and GetProfessions and GetProfessionInfo then
        local ok3, p1, p2 = pcall(GetProfessions)
        if ok3 then
            for _, idx in ipairs({ p1, p2 }) do
                if type(idx) == "number" then
                    local ok4, name = pcall(GetProfessionInfo, idx)
                    if ok4 and isEng(name) then
                        engineeringKnown = true
                        break
                    end
                end
            end
        end
    end
    return engineeringKnown
end

-- 手套槽（10号）带使用效果物品检测：空槽/无使用效果时冷却API恒返0，
-- 会导致手套宏每帧被推荐却放不出任何东西，循环卡死；无效时返回 999 放行后续技能。
-- ★2026-10 重构（弃用 KnowsEngineering/附魔ID 3604/GetItemSpell 三重静态猜测）：
--   本服专业检测 API 不可靠（GetNumTradeSkills 是制作窗口配方恒 false）、附魔 ID 3604 时光服漂移、
--   GetItemSpell 认不出工程附魔——三者皆废。改用 LiuyueToolbox 消耗品监控验证过的 enable 标志：
--   GetInventoryItemCooldown("player",10) 第3返回值 enable==1 即「手套槽有主动使用效果」（工程手套），
--   enable~=1（空槽/普通手套）→999 不推荐。可用性再叠「用过即认领」（进过 CD = /use 10 真生效）：
--   非工程代附手套 enable==1 但 /use 静默失败不进 CD → 不认领 → 由 RogueGloveBombReady 乐观探测
--   （30s 间隔）试探首次 /use，避免恒推荐卡宏（记忆 0a3178e2）。
-- 用过即认领表（cacheKey -> true）：手套槽真进过 CD = /use 10 确实生效 = 认领它可用。
local glovesEverUsed = {}
-- ============================================================
-- 法术名 → ID（CDPlan 用；本服 ID 有漂移，一律按名字查）
--   ① 先试 GetSpellInfo(name) 的第 7 返回（部分客户端支持名字直查）
--   ② 不行再扫技能书（去掉「(等级 N)」后缀，前缀匹配），再取 ID
--   结果缓存（false = 查不到，避免每帧重复扫书）
-- ============================================================
local _spellIDByName = {}
function CS:GetSpellIDByName(name)
    if type(name) ~= "string" or name == "" then return nil end
    local hit = _spellIDByName[name]
    if hit ~= nil then
        return hit or nil
    end
    local okD, id = pcall(function() return select(7, GetSpellInfo(name)) end)
    if okD and type(id) == "number" and id > 0 then
        _spellIDByName[name] = id
        return id
    end
    if GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName then
        local numTabs = GetNumSpellTabs() or 0
        for page = 1, math.min(numTabs, 20) do
            local okT, _tabName, _tabIcon, tabOff, tabNum = pcall(GetSpellTabInfo, page)
            if okT and tabNum and tabNum > 0 then
                for i = (tabOff or 0) + 1, (tabOff or 0) + tabNum do
                    local okN, nm = pcall(GetSpellBookItemName, i, BOOKTYPE_SPELL or 1)
                    if okN and nm then
                        local base = nm:gsub("%s*%(等级%s*%d+%)%s*$", "")
                        if base:find(name, 1, true) then
                            local okI, sid = pcall(function() return select(7, GetSpellInfo(base)) end)
                            if okI and type(sid) == "number" and sid > 0 then
                                _spellIDByName[name] = sid
                                return sid
                            end
                        end
                    end
                end
            end
        end
    end
    _spellIDByName[name] = false
    return nil
end

function CS:GetGlovesCD()
    local start, duration, enable = GetInventoryItemCooldown("player", 10)
    if enable ~= 1 then return 999 end          -- 无主动使用效果（空槽/普通手套）→ 不推荐
    local cd = 0
    if start and start > 0 and duration then
        cd = math.max(0, (start + duration) - GetTime())
    end
    local itemID = GetInventoryItemID and GetInventoryItemID("player", 10)
    local cacheKey = (itemID or 0) .. ":glove"
    if cd > 0 then glovesEverUsed[cacheKey] = true end   -- 进过 CD = /use 10 生效过（保留认领标记/统计）
    -- 【11-14 修复「学了工程手套却从不自动用」】
    --   旧逻辑：没认领过（玩家从没手动按过 /use 10）就恒返回 999 ⇒ 各专精里
    --   `CS:GetGlovesCD() <= win` 永远不成立，只有 AuxManager 每 30 秒一次的 2 秒探测窗口才推，
    --   玩家体感就是「装了手套也不开」。
    --   现逻辑：槽位有主动使用效果（enable==1）就按真实 CD 返回 ——
    --   0 = 就绪（装上就会用），>0 = 冷却剩余（好了自然放行）；enable~=1 才返回 999。
    return cd
end

-- ============================================================
-- 饰品 proc 结束追踪（2026-11-03）
--   用途：冷血「踩 proc 窗口」——proc 刚结束时不要立刻用 5 星兜底把它浪费掉，
--   而是憋到下一轮 proc。返回 true 表示"距上次 proc 结束不足 sec 秒"。
--   由各循环每 tick 调用时自维护状态，无需额外事件。
-- ============================================================
local _procWasActive = false
local _procEndAt = 0
function CS:IsProcRecentlyEnded(sec)
    sec = tonumber(sec) or 25
    local dur = self.GetTrinketProcRemain and self:GetTrinketProcRemain() or 0
    local active = (dur ~= 0)                      -- >0 剩余时间；-1 = 在身但时间未知，也算 active
    if _procWasActive and not active then _procEndAt = GetTime() end
    _procWasActive = active
    return (GetTime() - _procEndAt) < sec
end

function CS:GetTargetDeadTime(percent)
    percent = percent or 0
    if not UnitExists("target") then return 0 end
    local hp = UnitHealth("target")
    local maxHp = UnitHealthMax("target")
    if maxHp == 0 then return 0 end
    local currentPercent = (hp / maxHp) * 100
    if currentPercent <= percent then return 0 end
    return (currentPercent - percent) * 2
end

-- 被动触发饰品表（WCL+实测）：name=装备物品名，buff=触发buff名，dur=buff持续秒，icd=内置冷却秒
-- 不进表：雷纳塔基（120s ICD）；海啸护符60s ICD与舞60s周期天然同步，2026-08-31纳入药水同步锚定，
-- 消失锚定仍仅用45s档：双锚点分离（45s档锚定消失/GetMinTrinketCD，全表锚定药水/GetPassiveProcCD；
-- Has45sTrinket按icd==45过滤，口径不变）
local trinket45Table = {
    { name = "死亡的裁决",    buff = "杰出", dur = 15, icd = 45 },
    { name = "死亡的选择",    buff = "杰出", dur = 15, icd = 45 },  -- 部落版裁决，同buff同ICD（物品ID=47303实测）
    { name = "暗月卡片：伟大", buff = "伟大", dur = 15, icd = 45 },
    { name = "死亡之钟",      buff = "死亡之钟", dur = 10, icd = 45 },  -- buff与物品同名（法术ID=60437实测可解析）；用户拍板纳入消失决策（2026-08-15）
    { name = "海啸护符",      buff = "波涛之怒", dur = 10, icd = 60 },  -- 60s ICD（物品监控字典实测）
    -- 灰暗的纳鲁薄片（ItemID 34427）：触发「战斗专注」(spellID 45040)，每次命中 +108 攻强，最多 10 层，20 秒后消失
    { name = "灰暗的纳鲁薄片", buff = "战斗专注", dur = 20, icd = 45, stacks = 10, spellId = 45040 },
    { name = "黑暗物质",      buff = "黑暗物质", dur = 15, icd = 45 },         -- 奥杜尔，攻强触发（2026-11-04 用户补充）
}
-- buff名 → 条目 反查表
local trinket45BuffSet = {}
for _, t in ipairs(trinket45Table) do
    trinket45BuffSet[t.buff] = t
end
-- 自记最近一次触发时刻（GetTime坐标，ICD锚点；饰品ICD实时持续，跨战斗不重置）
-- 双锚点：45s档（trinketProcStart）仅供消失锚定（排除海啸，用户拍板）；
-- 全表（trinketProcStartAll，含海啸）供药水同步（GetPassiveProcCD）
local trinketProcStart = nil
local trinketProcICD = 45
local trinketProcStartAll = nil
local trinketProcICDAll = 45
-- 2分钟主动饰品buff spellID列表（实测全错已弃用，保留备查）
local trinketActive2MinSpells = {60439, 65018}

-- 检测45秒被动饰品buff剩余时间（按buff名直接扫描；GetSpellInfo(spellID)解析不可用）
-- 副作用：记录触发时刻供 ICD 推算
function CS:GetTrinketBuffTime()
    local maxDur = 0
    local i = 1
    while true do
        local name, _, _, _, _, durField, arg7 = UnitBuff("player", i)
        if not name then break end
        local entry = trinket45BuffSet[name]
        if entry then
            -- 字段错位：第6位=到期时间戳，第7位=caster字符串
            local expTime = nil
            if type(durField) == "number" and durField > 0 then
                expTime = durField
            elseif type(arg7) == "number" and arg7 > 0 then
                expTime = arg7
            end
            if expTime then
                local remaining = expTime - GetTime()
                -- 消失口径：仅45s档计入buff剩余（海啸60s不参与消失锚定）
                if (entry.icd or 45) == 45 and remaining > 0 and remaining > maxDur then
                    maxDur = remaining
                end
                -- 触发时刻 ≈ 到期 - 持续（裁决/伟大15秒、死亡之钟/海啸10秒，均实测）
                local procStart = expTime - entry.dur
                if (entry.icd or 45) == 45 and (not trinketProcStart or procStart > trinketProcStart) then
                    trinketProcStart = procStart
                    trinketProcICD = entry.icd or 45
                end
                if not trinketProcStartAll or procStart > trinketProcStartAll then
                    trinketProcStartAll = procStart
                    trinketProcICDAll = entry.icd or 45
                end
            elseif (entry.icd or 45) == 45 and maxDur <= 0 then
                -- buff存在但时间不可解析：按存在处理（保守给1秒，下帧再试；仅45s档影响消失）
                maxDur = 1
            end
        end
        i = i + 1
    end
    return maxDur
end

-- 45s档被动触发饰品ICD剩余（消失锚定口径，排除海啸）：GetSpellCooldown不暴露被动饰品ICD（实测恒0），改用自记触发时刻推算
-- 返回：距ICD结束剩余秒数；0=随时可能触发（含从未触发过：进战即起算ICD）
function CS:GetMinTrinketCD()
    if not trinketProcStart then return 0 end
    local remain = trinketProcStart + trinketProcICD - GetTime()
    return remain > 0 and remain or 0
end

-- 全表被动触发饰品ICD剩余（药水同步口径，含海啸60s档，2026-08-31）：
-- ICD结束=预计随时触发；调用方与主动饰品CD取min传药水状态机，用于「舞窗口多吃一个饰品」同步判定；
-- 与GetMinTrinketCD双锚点分离：海啸触发不污染消失锚定（用户拍板：消失不等海啸）
function CS:GetPassiveProcCD()
    if not trinketProcStartAll then return 0 end
    local remain = trinketProcStartAll + trinketProcICDAll - GetTime()
    return remain > 0 and remain or 0
end

-- 检测是否装备了任意45秒被动饰品（名单取自trinket45Table的icd==45档，确保buff检测必有对应名；
-- 海啸60s档不计入：消失锚定口径不变，仅药水同步用全表）
local cachedHas45sTrinket = nil
function CS:Has45sTrinket()
    if cachedHas45sTrinket ~= nil then return cachedHas45sTrinket end
    for slot = 13, 14 do
        local link = GetInventoryItemLink("player", slot)
        if link then
            local name = GetItemInfo(link)
            if name then
                for _, t in ipairs(trinket45Table) do
                    if name == t.name and (t.icd or 45) == 45 then
                        cachedHas45sTrinket = true
                        return true
                    end
                end
            end
        end
    end
    cachedHas45sTrinket = false
    return false
end

-- 重置饰品缓存（装备变更/脱战时调用）
function CS:ResetTrinketCache()
    cachedHas45sTrinket = nil
    cachedHasNaru = nil
end

-- ==================== 灰暗的纳鲁薄片（叠层型概率触发饰品，2026-10-22） ====================
-- 与裁决/伟大等 ICD 型饰品不同：攻击概率触发「战斗专注」（20秒），期间每次近战/远程攻击
-- +108攻击强度、最多叠10层——触发时机不定且收益随叠层成长，无法进 trinket45Table 做 ICD 锚定，
-- 独立装备缓存 + buff 扫描。不进 trinketProcStart/All 双锚点（触发是概率非固定 ICD，会污染推算）。
-- 战斗专注从 0 层起跳、靠攻击叠层，连招需在其在场中后段释放才吃满 AP → 对齐口径见 Subtlety 阶段B。
local cachedHasNaru = nil
function CS:HasNaruSliver()
    if cachedHasNaru ~= nil then return cachedHasNaru end
    for slot = 13, 14 do
        local link = GetInventoryItemLink("player", slot)
        if link then
            local name = GetItemInfo(link)
            if name and name:find("纳鲁薄片", 1, true) then
                cachedHasNaru = true
                return true
            end
        end
    end
    cachedHasNaru = false
    return false
end

-- 自记最近一次「战斗专注」触发时刻（GetTime坐标）：从未触发过 = nil
local naruProcStart = nil

-- 扫描「战斗专注」buff：返回 remaining（剩余秒，0=不在场）, stacks（叠层数）
-- 魔改客户端 UnitBuff 签名（rank列被砍，与 GetTrinketBuffTime 同款处理）：
--   第3返回值=count叠层数；到期时间戳在第6位，个别buff错位到第7位 → 双位防御。
-- buff 名以游戏内实际显示为准（用户截图：战斗专注）；若翻译有出入按同名模式改这里即可。
function CS:GetNaruSliverState()
    if not CS:HasNaruSliver() then return 0, 0 end
    local i = 1
    while true do
        local name, _, count, _, _, durField, arg7 = UnitBuff("player", i)
        if not name then break end
        if name == "战斗专注" then
            local expTime = nil
            if type(durField) == "number" and durField > 0 then
                expTime = durField
            elseif type(arg7) == "number" and arg7 > 0 then
                expTime = arg7
            end
            if expTime then
                local remaining = expTime - GetTime()
                if remaining > 0 then
                    -- 触发时刻 ≈ 到期 - 20秒持续
                    local ps = expTime - 20
                    if not naruProcStart or ps > naruProcStart then naruProcStart = ps end
                    return remaining, (type(count) == "number" and count) or 0
                end
            end
            -- buff在场但时间不可解析：保守视为1层在场（下帧重试）
            return 1, (type(count) == "number" and count) or 1
        end
        i = i + 1
    end
    return 0, 0
end

-- 距最近一次战斗专注触发的秒数：-1=装了薄片但本场从未触发（舞软hold据此等待），nil=未装备
function CS:GetNaruProcAge()
    if not CS:HasNaruSliver() then return nil end
    if not naruProcStart then return -1 end
    return GetTime() - naruProcStart
end

-- 检测2分钟主动饰品buff剩余时间（洛影/霸权）
-- 实测60439→洛欧塞布的阴影、65018→NIL，ID全错；暂返回0，待拿到正确buff名后改名字直配
function CS:GetActiveTrinketBuffTime()
    return 0
end

-- 检测2分钟主动饰品最短CD
function CS:GetActiveTrinketCD()
    local minCD = 999
    for _, spellID in ipairs(trinketActive2MinSpells) do
        local cd = math.max(0, CS:GetSpellCD(spellID))
        if cd < minCD then
            minCD = cd
        end
    end
    return minCD
end

-- ==================== 雷纳塔基的狡诈护符检测 ====================
-- 雷纳塔基饰品名称列表（中英文兼容）
local renatakiNames = {"雷纳塔基的狡诈护符", "Renataki's Charm of Trickery"}

-- 检测雷纳塔基饰品所在插槽（13/14），未装备返回nil
function CS:GetRenatakiSlot()
    for slot = 13, 14 do
        local link = GetInventoryItemLink("player", slot)
        if link then
            local name = GetItemInfo(link)
            if name then
                for _, n in ipairs(renatakiNames) do
                    if name == n then return slot end
                end
            end
        end
    end
    return nil
end

-- 检测雷纳塔基饰品CD，未装备返回999
function CS:GetRenatakiCD()
    local slot = CS:GetRenatakiSlot()
    if not slot then return 999 end
    return CS:GetItemCD(slot)
end

-- ==================== 能量回复互斥（菊花茶 × 职业饰品）08-31 ====================
-- 两者都是瞬时大额回能，同个爆发窗口内先后用必溢出 → 8秒互斥窗。
-- 使用侦测口径：CD状态 就绪→转CD 跳变 = 确认已用（推荐/爆发宏/手动通用，不依赖推荐时刻）。
-- 注意：调用方需每帧轮询一次（推荐条件链短路会漏跳变）。
local renatakiUseTime = 0
local renatakiPrevCD = -1   -- -1=未建档（首次查询只建基线不记使用）

--- 雷纳塔基近 sec 秒内是否用过（每次调用自动推进跳变侦测）
function CS:RenatakiUsedRecent(sec)
    local cd = CS:GetRenatakiCD()
    if cd < 900 then
        if renatakiPrevCD >= 0 and renatakiPrevCD <= 0.5 and cd > 0.5 then
            renatakiUseTime = GetTime()
        end
        renatakiPrevCD = cd
    end
    return renatakiUseTime > 0 and (GetTime() - renatakiUseTime) < (sec or 8)
end

--- 菊花茶近 sec 秒内是否喝过（复用茶闩定时间戳，背包消耗+CLEU双通道已覆盖）
function CS:TeaUsedRecent(sec)
    return teaUsedTime > 0 and (GetTime() - teaUsedTime) < (sec or 8)
end

-- ============================================================
-- 饰品识别（数据表版，2026-11-01）
--
-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
--   itemId / name / spells / cd / dur / buffType / itemType
-- 用途：给诊断和后续判定提供"这个饰品是不是主动型/触发型"的权威答案，
--       替代散落各处的 spellID 白名单。只读，不改变现有判定。
-- ============================================================
function CS:TrinketInfo(itemID)
    local T = LiuyueChrono.Trinkets
    return T and T:ByItem(itemID) or nil
end

-- 某光环 spellID 属于哪个饰品（触发型饰品反查）
function CS:TrinketBySpell(spellID)
    local T = LiuyueChrono.Trinkets
    return T and T:BySpell(spellID) or nil
end

-- 当前装备的两个饰品（13/14 槽）在数据表里的信息
function CS:EquippedTrinkets()
    local out = {}
    for slot = 13, 14 do
        local id = GetInventoryItemID and GetInventoryItemID("player", slot)
        if id and id > 0 then
            local info = CS:TrinketInfo(id)
            out[#out + 1] = {
                slot = slot,
                itemID = id,
                name = info and info.name or (GetItemInfo and select(1, GetItemInfo(id))) or nil,
                cd = info and info.cd or nil,
                dur = info and info.dur or nil,
                kind = info and info.kind or nil,
                known = info ~= nil,
            }
        end
    end
    return out
end

-- 诊断一行
function CS:TrinketDiagnose()
    local list = CS:EquippedTrinkets()
    if #list == 0 then return "饰品：两个槽位都为空" end
    local parts = {}
    for _, t in ipairs(list) do
        if t.known then
            parts[#parts + 1] = string.format("%s（CD %.0fs/持续 %.0fs）", tostring(t.name or t.itemID),
                tonumber(t.cd) or 0, tonumber(t.dur) or 0)
        else
            parts[#parts + 1] = string.format("%s（数据表未收录）", tostring(t.name or t.itemID))
        end
    end
    return "饰品：" .. table.concat(parts, "　")
end



-- ============================================================
-- tick 级缓存查询（2026-11-03）
--   CS:ItemCountCached(itemID)  背包数量（同一 tick 只扫一次）
--   CS:UnitNameCached(unit)     单位名字（同一 tick 只查一次）
-- 二者都是「同 tick 内结果不变」的纯查询，缓存不会影响判定。
-- ============================================================
-- ============================================================
-- 背包计数：事件驱动缓存（2026-11-04）
--   背包变化才失效，不再每帧重扫；另加 2 秒兜底 TTL（事件漏了也不会读到旧值太久）。
--   收益：背包扫描次数从「每帧 × 物品数」降到「背包变动时 × 物品数」。
-- ============================================================
local itemCacheDirty = true
local itemCacheAt = 0
local ITEM_CACHE_TTL = 2.0

local function MarkItemCacheDirty() itemCacheDirty = true end

do
    local f = CreateFrame("Frame")
    f:RegisterEvent("BAG_UPDATE_DELAYED")
    f:RegisterEvent("BAG_UPDATE")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:RegisterEvent("BANKFRAME_OPENED")
    f:SetScript("OnEvent", function()
        itemCacheDirty = true
    end)
end

function CS:ClearItemCache()
    itemCacheDirty = true
end

function CS:ItemCountCached(itemID)
    if not itemID then return 0 end
    local now = GetTime()
    if itemCacheDirty or (now - itemCacheAt) > ITEM_CACHE_TTL then
        if wipe then wipe(itemCountCache) else
            for k in pairs(itemCountCache) do itemCountCache[k] = nil end
        end
        itemCacheDirty = false
        itemCacheAt = now
    end
    local v = itemCountCache[itemID]
    if v == nil then
        v = GetItemCount(itemID) or 0
        itemCountCache[itemID] = v
    end
    return v
end

function CS:UnitNameCached(unit)
    if not unit then return nil end
    InvalidateCacheIfNeeded()
    local v = unitNameCache[unit]
    if v == nil then
        v = UnitName(unit) or false   -- false = 查过但没名字，避免重复查
        unitNameCache[unit] = v
    end
    return v or nil
end

function CS:ClearAuxCache()
    if wipe then wipe(itemCountCache); wipe(unitNameCache) end
end


-- ============================================================
-- 读条快照（2026-11-03 P2：tick 级共享）
--   CS:GetCast(unit) → nil（没在读条）
--                    → { name, elapsed, total, remain, channel, interruptible }
--   口径与原 UnitCastingInfo/UnitChannelInfo 一致；同一 tick 内只查一次。
--   签名自适应：本服 UnitCastingInfo 为零售布局（start=4,end=5），
--   3.3.5 原生布局（start=5,end=6）也兼容——判据是「相邻两位都是数字且差值在 0~60 秒」。
-- ============================================================
local function pickTimes(r4, r5, r6)
    if type(r4) == "number" and type(r5) == "number" and r5 > r4 and (r5 - r4) < 60000 then
        return r4, r5
    end
    if type(r5) == "number" and type(r6) == "number" and r6 > r5 and (r6 - r5) < 60000 then
        return r5, r6
    end
    return nil, nil
end

function CS:GetCast(unit)
    if not unit then return nil end
    InvalidateCacheIfNeeded()
    local cached = castSnapCache[unit]
    if cached ~= nil then return cached or nil end

    local name, _, _, r4, r5, r6, _, notInt = UnitCastingInfo(unit)
    local channel = false
    if not name then
        name, _, _, r4, r5, r6, _, notInt = UnitChannelInfo(unit)
        channel = name ~= nil
    end
    if not name then
        castSnapCache[unit] = false
        return nil
    end
    local startMs, endMs = pickTimes(r4, r5, r6)
    if not startMs then
        -- 拿不到可靠时间戳：名字仍可用（打断/危险名单按名字匹配）
        local entry = { name = name, elapsed = 0, total = 0, remain = 0,
                        channel = channel, interruptible = (notInt ~= true), noTime = true }
        castSnapCache[unit] = entry
        return entry
    end
    local now = GetTime()
    local total = (endMs - startMs) / 1000
    local elapsed = now - startMs / 1000
    if elapsed < 0 or elapsed > total + 0.5 then
        castSnapCache[unit] = false
        return nil
    end
    local entry = {
        name = name,
        elapsed = elapsed,
        total = total,
        remain = math.max(0, total - elapsed),
        channel = channel,
        interruptible = (notInt ~= true),
    }
    castSnapCache[unit] = entry
    return entry
end
