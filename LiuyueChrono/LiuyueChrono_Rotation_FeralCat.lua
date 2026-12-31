-- ============================================================
-- 猫德输出循环
-- 单体维护咆哮、割裂与斜掠。根据下一次续期预留能量，首领爆发按场景放行。
-- 群体优先野蛮咆哮和横扫。姓名板暂缺时，用最近一次横扫的实际命中数兜底。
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
    CatForm        = 768,    -- 猎豹形态
    Berserk        = 50334,  -- 狂暴
    FaerieFire     = 16857,  -- 精灵之火（野性）
    Rip            = 49800,  -- 割裂（等级5）（原误写 48574 与斜掠重复，导致永远不打割裂）
    SavageRoar     = 52610,  -- 野蛮咆哮
    Mangle         = 48566,  -- 裂伤（豹）（等级4）
    TigersFury     = 50213,  -- 猛虎之怒（等级4，3.3.5标准ID）
    Rake           = 48574,  -- 斜掠（等级5）
    Swipe          = 62078,  -- 横扫（豹）
    FerociousBite  = 48577,  -- 凶猛撕咬（等级6）
    Shred          = 48572,  -- 撕碎（等级8）
    BerserkFuryMacro = -50334, -- 猛虎之怒后接狂暴
    FuryFireMacro  = -16857, -- 精灵之火+猛虎之怒合并宏（猛虎不占GCD，省一个GCD）
    GlovesMacro    = -112,
    OpenerBurstMacro = -50335, -- 进战爆发整合宏（种族特长+手套+双饰品+双炸弹，一键同开）
    AutoAttack     = 6603,
    GCD            = 61304,
    -- 流血检测用
    RakeDebuff     = 48574,  -- 斜掠 debuff
    RipDebuff      = 49800,  -- 割裂 debuff（原误写 48574：一直查的是斜掠 buff，误判割裂已挂上）
    LacerateDebuff = 48568,  -- 裂伤 debuff（战士）
    RogueRipDebuff = 48672,  -- 贼割裂
    HemorrhageDebuff = 48660, -- 出血
    WoundDebuff    = 47465,  -- 重伤
    NewWoundDebuff = 413763, -- 新重伤
    OOCBuff        = 16870,  -- 清晰预兆
}

-- 重要饰品 buff 列表（用于判断爆发窗口）
local ImportantBuffList = {
    75456, 75458,  -- 龙鳞
    71561, 71560, 71556, -- 277意志
    71484, 71492, 71485, -- 264意志
    71541, 71401,  -- 尖牙
    67772, 67703,  -- 裁决
    1249838, 67671, -- 旌旗
    65019, 65024,  -- 雷神/黑暗物质
    71403, 60233,  -- 毒蝎/伟大
    72412, 59620,  -- 戒指/狂暴附魔
    55775,         -- 剑刃刺绣
}

-- ============================================================
-- 状态追踪
-- ============================================================
local isFirstBerserkDone = false
local swipeAt, swipeCount = -math.huge, 0
local swipeTargets = {}
local ripExtensions = {}
local clarityGlyph, shredGlyph = false, false
local combatStartTime = nil   -- 战斗计时（PM 战斗中药水用，脱战重置）
-- 09-14：进战爆发整合宏的防重推闩锁（推荐后 2 秒内不重推，冰DK 炸弹席位同款口径）。
-- 宏没真把东西放出去时（各件都卡在共享 CD、或可用性探针漏判）每帧重推会顶掉
-- 后续所有填充分支，实测表现是按钮卡在宏上不动
local lastOpenerBurstAt = 0
-- 天赋/种族缓存的惰性刷新时间戳（判据见 GetNextSpell 开头处注释）
local talentCacheRefreshAt = 0

-- CLEU 事件追踪（横扫 AOE 检测）
-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local cleuFrame = CreateFrame("Frame")
cleuFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
cleuFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
cleuFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        swipeAt, swipeCount = -math.huge, 0
        swipeTargets, ripExtensions = {}, {}
        isFirstBerserkDone = false
        return
    end
    if not LiuyueChrono:IsSpecListening("feral_cat") then return end   -- 关闭态/非猫德：静默短路
    if not CombatLogGetCurrentEventInfo then return end
    local _, subEvent, _, srcGUID, _, _, _, destGUID, _, _, _, spellID = CombatLogGetCurrentEventInfo()
    playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存
    if not playerGUID or srcGUID ~= playerGUID then return end

    if subEvent == "SPELL_CAST_SUCCESS" then
        if spellID == S.Swipe then
            swipeAt, swipeCount, swipeTargets = GetTime(), 0, {}
        elseif spellID == S.Berserk then
            isFirstBerserkDone = true
        elseif spellID == S.Rip and destGUID then
            ripExtensions[destGUID] = 0
        end
    elseif subEvent == "SPELL_DAMAGE" and destGUID then
        if spellID == S.Swipe and GetTime() - swipeAt <= 0.5 and not swipeTargets[destGUID] then
            swipeTargets[destGUID] = true
            swipeCount = swipeCount + 1
        elseif spellID == S.Shred and shredGlyph and ripExtensions[destGUID] then
            ripExtensions[destGUID] = math.min(6, ripExtensions[destGUID] + 2)
        end
    elseif subEvent == "SPELL_AURA_REMOVED" and spellID == S.Rip and destGUID then
        ripExtensions[destGUID] = nil
    end
end)

-- ============================================================
-- 辅助函数
-- ============================================================
-- 判断是否处于猎豹形态：实测猎豹形态带 id 768 的 buff（时间字段可能错位，
-- GetBuff 返回 -1 哨兵，用双判接住）；buff 查不到时兜底形态栏索引 3 与名称匹配
local function IsInCatForm()
    local dur = CS:GetBuff("player", S.CatForm, "HELPFUL|PLAYER")
    if dur > 0 or dur == -1 then return true end
    local form = GetShapeshiftForm()
    if form == 0 then return false end
    if form == 3 then return true end
    if GetShapeshiftFormInfo then
        local name = GetShapeshiftFormInfo(form)
        if name == "猎豹形态" or name == "Cat Form" then return true end
    end
    return false
end

-- ============================================================
-- 进战爆发整合宏支撑（09-14 ⑤，jinzhanbaofa 席位）
-- 冰DK 的 RACIAL_TABLE / GetRacialBurst / FN.* 全是那个文件的 local（FN 是
-- `local FN = {}` 而非公共表），在别的文件里不可见；且 FN.ShouldRecommendBurstItem
-- 依赖冰DK 私有的 burstItemClosed/burstItemRecAt 闭包状态，猫德复用会与冰DK
-- 互相污染证据窗，故此处按同口径自建精简版，CD 查询一律走 CombatState 公共接口。
-- ============================================================
-- 五种族特长（与冰DK BURST_RACIAL_LINES 的用户定稿口径逐字一致；
-- 宏内非本族种族的那几行静默失败，无害）
local BURST_RACIAL_LINES = "/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"
local RACIAL_TABLE = {
    Orc      = { id = 20572, fallback = "血性狂怒" },
    Troll    = { id = 26297, fallback = "狂暴" },
    BloodElf = { id = 50613, fallback = "奥术洪流" },
    Human    = { id = 20599, fallback = "狮心" },
    Dwarf    = { id = 20594, fallback = "石像形态" },
}
local BOMB_IDS = { 41119, 42641 }      -- 萨隆邪铁炸弹 / 通用热力工程炸药（冰DK 同口径）
local TRINKET_SLOTS = { 13, 14 }       -- 上下饰品槽

-- 已学判据：IsPlayerSpell 先行、IsSpellKnown 回落（项目 KnowsTalent 规范的前两层同款），
-- 两层都带 pcall：这两个 API 在本客户端对部分技能会直接报错。
-- 不用 GetSpellInfo 判已学——它按 ID 查法术数据库，对未学技能同样返回完整信息
-- （冰DK 黑锋冰寒旧口径因此误判已学、推了个放不出的技能卡死循环，同一根因）
local function KnowsAny(ids)
    for _, id in ipairs(ids) do
        local known = false
        if IsPlayerSpell then
            local ok, r = pcall(IsPlayerSpell, id)
            if ok and r then known = true end
        end
        if not known and IsSpellKnown then
            local ok, r = pcall(IsSpellKnown, id)
            if ok and r then known = true end
        end
        if known then return true end
    end
    return false
end

local function GetRacialBurst()
    local _, raceKey = UnitRace("player")
    local racial = raceKey and RACIAL_TABLE[raceKey]
    if not racial or not KnowsAny({ racial.id }) then return nil end
    return { id = racial.id, name = Util.SpellName(racial.id) or racial.fallback }
end

-- 加载期缓存，脱战刷新（防每帧 pcall；WLK 战斗外才能改天赋，脱战刷新足够）
local cachedRacial = GetRacialBurst()
-- 咆哮未学防御（09-14 ⑦）：详见下方 roarDuration 赋值处注释
local cachedRoarKnown = KnowsAny({ S.SavageRoar })
local cachedBerserkKnown = KnowsAny({ S.Berserk })
local cachedFuryKnown = KnowsAny({ 5217, S.TigersFury })

local function ReadFeralGlyphs()
    clarityGlyph, shredGlyph = false, false
    if not GetGlyphSocketInfo then return end
    for slot = 1, 6 do
        local enabled, _, _, spell = GetGlyphSocketInfo(slot)
        if enabled and enabled ~= 0 then
            if spell == 413895 or spell == 413898 then clarityGlyph = true end
            if spell == 54815 or spell == 54859 then shredGlyph = true end
        end
    end
end

local ARMOR_REDUCTION = { S.FaerieFire, 770, 50511, 56631 }
local function NeedsArmorDebuff(window)
    for _, id in ipairs(ARMOR_REDUCTION) do
        local remain = CS:GetDebuff("target", id, "HARMFUL") or 0
        if remain == -1 or remain > window then return false end
    end
    return true
end

local function EnergyReserve(roarDue, ripDue, rakeDue, roarCost, ripCost, rakeCost)
    -- 到任一期限时，至少要付清该时间前的所有续期费用。
    local forRoar = roarCost + (ripDue <= roarDue and ripCost or 0) + (rakeDue <= roarDue and rakeCost or 0)
    local forRip = ripCost + (roarDue <= ripDue and roarCost or 0) + (rakeDue <= ripDue and rakeCost or 0)
    local forRake = rakeCost + (roarDue <= rakeDue and roarCost or 0) + (ripDue <= rakeDue and ripCost or 0)
    return math.max(0, forRoar - 10 * roarDue, forRip - 10 * ripDue, forRake - 10 * rakeDue)
end

-- 装备槽是否带可用的使用效果。空槽/无使用效果时 GetInventoryItemCooldown 恒返 0，
-- 会把整合宏推成每帧空转的死按钮（与手套槽同款陷阱，见 CombatState 的 GetGlovesCD
-- 注释「无效时返回 999 放行后续技能」）。手套槽额外认超级加速器附魔 3604——
-- 附魔型使用效果没有物品法术，GetItemSpell 查不到
local function InventoryEnchantID(slot)
    local link = GetInventoryItemLink("player", slot)
    return link and tonumber(link:match("item:%-?%d+:(%-?%d+)")) or nil
end
local function SlotHasUsableEffect(slot)
    local itemID = GetInventoryItemID and GetInventoryItemID("player", slot)
    if not itemID then return false end
    if slot == 10 and InventoryEnchantID(10) == 3604 then return true end
    if GetItemSpell and GetItemSpell(itemID) then return true end
    return false
end

-- 任一件爆发品真就绪才推整合宏：宏内不可用的行静默失败，全在 CD 时推进去就是空转，
-- 每帧重推会顶掉后续所有填充分支（下方另有 2 秒闩锁兜第二道）
local function OpenerBurstReady(CastWindow)
    -- 种族特长：非五种族或未学时 cachedRacial 为 nil，本行直接跳过
    if cachedRacial and (CS:GetSpellCD(cachedRacial.id) or 999) <= CastWindow then return true end
    -- 手套：GetGlovesCD 自带可用性探针（非工程/无使用效果返 999），不会误判就绪
    if CS:GetGlovesCD() <= CastWindow then return true end
    for _, slot in ipairs(TRINKET_SLOTS) do
        if SlotHasUsableEffect(slot) and CS:GetItemCD(slot) <= CastWindow then return true end
    end
    for _, itemID in ipairs(BOMB_IDS) do
        if (GetItemCount(itemID) or 0) > 0 then
            local cd = CS:GetBagItemCD(itemID)
            -- nil = 本客户端物品 CD API 不可用（GetBagItemCD 的返回约定），此时不拿
            -- 炸弹当就绪证据：查不到 CD 就推宏，等于每帧空推
            if cd and cd <= CastWindow then return true end
        end
    end
    return false
end

-- ============================================================
-- 撕碎黑名单（09-14 ⑥，md_notUseSisui）
-- 名单是用户自填的逗号分隔字符串（配置面板输入），不是内置 Boss 表：需要正面坦、
-- 或机制上打不到背后的目标因服因团而异，交给用户按实战填。
-- 比对口径：UnitName 小写化后精确相等，不做子串包含——防「拉格纳罗斯」
-- 误伤「拉格纳罗斯的仆人」这类同前缀单位。target 与 focus 任一命中即生效
-- （焦点上常挂着那个需要特殊处理的目标）。
-- 解析结果按配置串缓存，串没变时不重复切分（本函数在返回前每帧都会走到）
-- ============================================================
local shredBlacklistRaw, shredBlacklistSet = nil, nil
local function IsInShredBlacklist(unit)
    if not UnitExists(unit) then return false end
    local name = UnitName(unit)
    if not name then return false end
    local raw = LiuyueChrono:GetSpecConfig("shredBlacklist")
    if not raw or raw == "" then return false end
    if raw ~= shredBlacklistRaw then
        shredBlacklistRaw = raw
        shredBlacklistSet = {}
        for token in string.gmatch(raw:lower(), "[^,]+") do
            token = strtrim(token)
            if token ~= "" then shredBlacklistSet[token] = true end
        end
    end
    return shredBlacklistSet[name:lower()] == true
end
local function ShredBlacklisted()
    return IsInShredBlacklist("target") or IsInShredBlacklist("focus")
end

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local function GetNextSpell()
    -- 不在猎豹形态 → 推荐变形
    if not IsInCatForm() then
        return S.CatForm
    end

    local NextSpellID = S.AutoAttack
    -- 传 0.15 下限：贴合本专精 meta.sqw=150（`CVar/1000 or .1`，无 0.4
    -- 下限）。全局默认 0.4 会把 150 托平，所有 `<= CastWindow` 的「临掉」判定比真实
    -- 施法队列窗口宽 0.25 秒。Util.CastWindow 的 floor 是可选参数，其余专精不传参、口径不变
    local CastWindow = Util.CastWindow(0.15)

    for i = 1, 1 do
        -- 惰性刷新，覆盖技能书载入、洗天赋及换雕文，避免每帧扫描。
        if GetTime() - talentCacheRefreshAt >= 5 then
            talentCacheRefreshAt = GetTime()
            cachedRacial = GetRacialBurst()
            cachedRoarKnown = KnowsAny({ S.SavageRoar })
            cachedBerserkKnown = KnowsAny({ S.Berserk })
            cachedFuryKnown = KnowsAny({ 5217, S.TigersFury })
            ReadFeralGlyphs()
        end
        if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then break end
        local GCD = CS:GetSpellCD(S.GCD)
        local rawPower = UnitPower("player", 3)
        local Energy = math.min(100, rawPower + math.ceil(GCD * 10))
        local CP = GetComboPoints("player", "target")
        local inMeleeRange = IsSpellInRange(Util.SpellName(S.Mangle) or "裂伤", "target") == 1
        local inCombat = UnitAffectingCombat("player")
        local isBoss = APL:IsBossFight()

        -- 战斗计时（PM 战斗中药水用；脱战重置）
        if inCombat and not combatStartTime then
            combatStartTime = GetTime()
        elseif not inCombat then
            combatStartTime = nil
        end
        local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0

        local ffCD = math.max(0, CS:GetSpellCD(S.FaerieFire) - GCD)
        local furyCD = CS:GetSpellCD(S.TigersFury)
        local berserkCD = math.max(0, GCD, CS:GetSpellCD(S.Berserk) - GCD)

        local oocDuration = CS:GetBuff("player", S.OOCBuff, "HELPFUL|PLAYER") or 0
        local clearcasting = oocDuration == -1 or oocDuration > GCD
        -- 咆哮未学防御（09-14 ⑦）：未学野蛮咆哮（52610，野性 51 点天赋）时 GetBuff 恒 0，
        -- 若按 0 参与判定，救急条款 `CP>=1 and roarDuration<2` 每帧成立 → 永远推荐一个
        -- 放不出的技能 → 死按钮卡整场。故取 999 哨兵：所有 `roarDuration > X` 的门控
        -- （撕碎/横扫/斜掠攒星/首次狂暴/撕咬）自然放行，所有 `roarDuration < X` 的补咆哮
        -- 条款自然关闭。若反向置 0，撕碎与横扫的 `roarDuration > CastWindow` 会恒假，
        -- 未学咆哮的猫德整场只剩防溢出阀能泄能、大部分时间空转平砍。
        -- 999 下全部 roarDuration 用法已逐条推演：min() 池化公式里它不会是最小值，
        -- 加法条款（ripDuration < roarDuration+6）已被同条的 roarDuration<=6 挡在前面
        local roarDuration = cachedRoarKnown
            and math.max(0, (CS:GetBuff("player", S.SavageRoar, "HELPFUL|PLAYER") or 0) - GCD)
            or 999
        local furyDuration = math.max(0, (CS:GetBuff("player", S.TigersFury, "HELPFUL|PLAYER") or 0) - GCD)
        local berserkDuration = math.max(0, (CS:GetBuff("player", S.Berserk, "HELPFUL|PLAYER") or 0) - GCD)

        local rakeDuration = math.max(0, (CS:GetDebuff("target", S.RakeDebuff, "HARMFUL|PLAYER") or 0) - GCD)
        local ripDuration = math.max(0, (CS:GetDebuff("target", S.RipDebuff, "HARMFUL|PLAYER") or 0) - GCD)

        -- 裂伤（多种来源）
        local mangleDuration = math.max(0,
            (CS:GetDebuff("target", S.Mangle, "HARMFUL") or 0) - GCD,
            (CS:GetDebuff("target", 48564, "HARMFUL") or 0) - GCD,
            (CS:GetDebuff("target", 46857, "HARMFUL") or 0) - GCD,
            (CS:GetDebuff("target", 46855, "HARMFUL") or 0) - GCD
        )

        -- 流血检测（-1哨兵同样视为流血在身：时间字段错位时 GetDebuff 返回 -1，
        -- 若不接住会误判无流血→撕碎主条款封死→攢星停摆、割裂重建卡死，08-21 实测）
        local isBleeding = false
        local bleedIDs = { S.RipDebuff, S.RakeDebuff, S.LacerateDebuff, S.RogueRipDebuff, S.HemorrhageDebuff, S.WoundDebuff, S.NewWoundDebuff }
        for _, bid in ipairs(bleedIDs) do
            local bd = CS:GetDebuff("target", bid, "HARMFUL") or 0
            if bd > GCD or bd == -1 then
                isBleeding = true
                break
            end
        end

        local importantBuffCount = 0
        local importantBuffRemain = 0   -- 在场触发中最长剩余（PM 喝药对齐用）
        local targetDeadTime = Util.TargetDeadTime()

        local smartAOEOn = LiuyueChrono:GetSpecConfig("smartSwipe") ~= false
        local swipeThreshold = LiuyueChrono:GetSpecConfig("swipeThreshold") or 3
        local aoMode = LiuyueChrono:GetAOEMode(APL:GetSceneAOEOverride(2))
        local inAOE = aoMode == "aoe"
        if aoMode == "smart" and smartAOEOn then
            local aoeCount = APL:GetEnemyCount(8)
            inAOE = aoeCount >= swipeThreshold
                or (aoeCount == 0 and GetTime() - swipeAt <= 1.5 and swipeCount >= swipeThreshold)
        end

        -- 重要饰品 buff 检测（饰品/附魔触发：快照 timing 判定 + 药水对齐窗口）
        for _, buffId in ipairs(ImportantBuffList) do
            local buffDur = math.max(0, (CS:GetBuff("player", buffId, "HELPFUL|PLAYER") or 0) - GCD)
            if buffDur > 0 then
                importantBuffCount = importantBuffCount + 1
                if buffDur > importantBuffRemain then importantBuffRemain = buffDur end
            end
        end

        -- ── 脱战 ──
        if not inCombat then
            -- 战前偷药（PM 统一调度，法师/贼同口径）：倒数窗口由玩家自己把握时机按下
            if PM then
                local prePot = PM:CheckPreCombatPotion({
                    potionType = LiuyueChrono:GetConfig("preCombatPotion"),
                    inCombat = false,
                    EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                })
                if prePot then NextSpellID = prePot; break end
            end
            if LiuyueChrono:GetSpecConfig("autoFaerieFire") and not clearcasting
                and (clarityGlyph or NeedsArmorDebuff(CastWindow)) then
                NextSpellID = S.FaerieFire; break
            elseif mangleDuration == 0 and inMeleeRange then
                NextSpellID = S.Mangle; break
            end
        end

        -- ── 战斗中 ──
        if inCombat then
            -- 进战爆发整合宏（09-14 ⑤，jinzhanbaofa）：种族特长+手套+双饰品+双炸弹
            -- 一键同开，宏内不可用的行静默失败。门控与首次狂暴同口径（Boss 战 + 当前
            -- 目标是 Boss 本体）：起始小怪期不泄爆发（08-28 基尔加丹教训）。
            -- 防卡死双保险：① OpenerBurstReady 对每件都做了可用性探针（空槽/无使用效果时
            -- GetInventoryItemCooldown 恒返 0，会把宏推成每帧空转的死按钮）；② 推荐后 2 秒
            -- 内不重推（冰DK 炸弹席位同款闩锁，宏没真放出去时不顶掉后续填充）。
            -- 药水不进本宏：项目由 PM 统一调度（下方 CheckCombatPotion 锚定狂暴窗口），
            -- 宏内再塞 /use 速度药水 会与 PM 的闩锁叠成双份喝药
            if LiuyueChrono:GetSpecConfig("autoOpenerBurst") and isBoss and APL:IsTargetBossUnit()
                and (GetTime() - lastOpenerBurstAt) > 2 and OpenerBurstReady(CastWindow)
                and Util.SceneBurstOK() then  -- 场景门控：XT-002心脏前憋住整合宏(含双炸弹)，与首次狂暴 L508 同口径
                lastOpenerBurstAt = GetTime()
                NextSpellID = S.OpenerBurstMacro; break
            end

            -- 工程手套（整合宏已含 /use 10，本分支是 autoOpenerBurst 关闭时的后备路径）
            -- 场景门控：手套宏(-112)含炸弹，XT-002心脏前一并憋住
            -- 【11-14】手套统一判定（开关 + CD + 冷却计划）；不再要求野蛮咆哮在身
        local AuxG = LiuyueChrono.AuxManager
        if AuxG and AuxG.GlovesOK and AuxG:GlovesOK(CastWindow) and isBoss and Util.SceneBurstOK() then
                NextSpellID = S.GlovesMacro; break
            end

            local autoBerserk = cachedBerserkKnown and LiuyueChrono:GetSpecConfig("autoBerserk")
            local canTiger = cachedFuryKnown and inMeleeRange and berserkDuration == 0 and furyCD <= CastWindow
            local tigerEnergy = clearcasting and 15 or 30
            local burstAllowed = autoBerserk and isBoss and inMeleeRange and APL:IsTargetBossUnit() and Util.SceneBurstOK()
            local openerReady = roarDuration > 5 and (ripDuration > 0 or inAOE
                or (furyDuration > 0 and CP >= 3 and CP < 5 and targetDeadTime >= 15))
            if burstAllowed and berserkDuration == 0 and berserkCD <= CastWindow
                and (isFirstBerserkDone or openerReady) and not clearcasting and targetDeadTime > 5 then
                if canTiger and rawPower < tigerEnergy then
                    NextSpellID = S.BerserkFuryMacro; break
                end
                -- 猛虎快转好还来得及对齐时，继续打填充，短战则直接交狂暴。
                if furyDuration > 0 or not cachedFuryKnown or furyCD > 3 or targetDeadTime < 15 then
                    NextSpellID = S.Berserk; break
                end
            end

            -- 猛虎独立回能。首轮狂暴尚未满足条件时也可以使用。
            if canTiger and rawPower < tigerEnergy then
                local bindFire = LiuyueChrono:GetSpecConfig("autoFaerieFire")
                    and LiuyueChrono:GetSpecConfig("bindFireToTiger") and not clearcasting
                    and ffCD <= CastWindow and not (CP >= 5 and ripDuration <= CastWindow and not inAOE)
                    and (clarityGlyph or NeedsArmorDebuff(CastWindow))
                NextSpellID = bindFire and S.FuryFireMacro or S.TigersFury
                break
            end

            -- 战斗中药水（PM 统一调度，锚定狂暴窗口——同法师锚定冰冷血脉）：
            -- 重要饰品触发在身按饰品就绪处理直喝；药水席位是物品宏不占 GCD，
            -- 出手后由 PM 闩锁；放在狂暴/猛虎分支之后，爆发技能永远优先于药水
            if isBoss and PM then
                local combatPotion = PM:CheckCombatPotion({
                    potionType = LiuyueChrono:GetConfig("combatPotion"),
                    inBossFight = isBoss,
                    combatTime = combatTime,
                    ShadowDanceCD = berserkCD,
                    ShadowDanceDur = berserkDuration,
                    ShadowDanceAllowed = autoBerserk,
                    TrinketCD = importantBuffCount > 0 and 0 or 999,
                    TrinketDur = importantBuffRemain,
                    HpPct = APL:GetHPPercent("target"),
                    CastWindow = CastWindow,
                    EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                    EstExecuteTime = 999,  -- 猫德无斩杀期，层级0/3斩杀窗口不适用
                })
                if combatPotion then NextSpellID = combatPotion; break end
            end

            local berserking = berserkDuration > 0
            local costScale = berserking and 0.5 or 1
            local shredCost, rakeCost, ripCost, roarCost = 42 * costScale, 35 * costScale, 30 * costScale, 25 * costScale
            local swipeCost, biteCost = 45 * costScale, 35 * costScale
            local ripWorth = targetDeadTime >= 10
            local rakeWorth = targetDeadTime >= 9
            local needRoar = cachedRoarKnown and roarDuration <= CastWindow
            local needRip = not inAOE and CP >= 5 and ripWorth and ripDuration <= CastWindow
            local needRake = not inAOE and rakeWorth and rakeDuration <= CastWindow

            if inMeleeRange and needRoar and CP > 0 and (clearcasting or Energy >= roarCost) then
                NextSpellID = S.SavageRoar; break
            end
            if inMeleeRange and needRip and not needRoar and (not clearcasting or roarDuration <= 2)
                and (clearcasting or Energy >= ripCost) then
                NextSpellID = S.Rip; break
            end

            -- 确认目标剩余时间时尽量把最后一组星打成直伤。
            local closing = not inAOE and (targetDeadTime < 10 or (ripDuration > 0 and targetDeadTime < ripDuration + 5))
            if inMeleeRange and closing and not clearcasting and Energy >= biteCost
                and (CP >= 5 or (CP >= 4 and targetDeadTime < 3)) then
                NextSpellID = S.FerociousBite; break
            end

            if inMeleeRange and not inAOE and mangleDuration <= CastWindow and targetDeadTime > 2
                and (clearcasting or Energy >= 40 * costScale) then
                NextSpellID = S.Mangle; break
            end

            local goalRake = needRake and (not berserking or berserkDuration <= 2 or not isBleeding)
            if inMeleeRange and clearcasting then
                if not inAOE and goalRake and not isBleeding then
                    NextSpellID = S.Rake; break
                elseif inAOE and not needRoar then
                    NextSpellID = S.Swipe; break
                elseif not inAOE then
                    NextSpellID = isBleeding and S.Shred or S.Mangle; break
                end
            end

            -- 无雕文时只维持减甲。已有免费攻击时不给精灵火占用 GCD。
            local canFire = LiuyueChrono:GetSpecConfig("autoFaerieFire") and not clearcasting and ffCD <= CastWindow
                and (not inMeleeRange or Energy < (berserking and 35 or 87))
                and (not needRip or Energy < ripCost)
            if canFire and ((clarityGlyph and targetDeadTime > 2)
                or (not clarityGlyph and NeedsArmorDebuff(CastWindow))) then
                NextSpellID = S.FaerieFire; break
            end

            if inMeleeRange then
                local roarDue = cachedRoarKnown and CP > 0 and roarDuration or math.huge
                local ripDue = not inAOE and ripWorth and CP >= 4 and ripDuration or math.huge
                local rakeDue = not inAOE and rakeWorth and (not berserking or not isBleeding) and rakeDuration or math.huge
                local reserve = EnergyReserve(roarDue, ripDue, rakeDue, roarCost, ripCost, rakeCost)
                local willCap = Energy >= 90

                if inAOE then
                    if needRoar and CP == 0 and (clearcasting or Energy >= 40 * costScale) then
                        NextSpellID = S.Mangle; break
                    elseif not needRoar and (clearcasting or Energy >= swipeCost + reserve or willCap) then
                        NextSpellID = S.Swipe; break
                    end
                else
                    local extension = ripExtensions[UnitGUID("target")]
                    local ripMax = ripDuration
                    if shredGlyph and extension and ripDuration > CastWindow and ripDuration >= 2 and CP >= 4 then
                        ripMax = ripMax + 6 - extension
                    end
                    local roarCanDesync = CP >= 4 and ripDuration > 6 and roarDuration <= ripMax + 1
                        and roarDuration > CastWindow and roarDuration <= 10 and targetDeadTime > roarDuration
                    if cachedRoarKnown and roarCanDesync and Energy >= roarCost then
                        NextSpellID = S.SavageRoar; break
                    end

                    -- 用实际剩余的割裂和咆哮判断撕咬，预留重攒五星及续期的时间与能量。
                    local rebuildTime = 3 + math.max(0, (ripCost + shredCost * 2 - math.max(0, Energy - 65)) / 10)
                    if CP >= 5 and not berserking and not clearcasting and Energy >= biteCost and Energy < 67
                        and ripDuration > rebuildTime and roarDuration > rebuildTime + 1 then
                        NextSpellID = S.FerociousBite; break
                    end

                    if goalRake and Energy >= rakeCost and (CP < 5 or not isBleeding) then
                        NextSpellID = S.Rake; break
                    elseif (CP < 5 or willCap or berserking or (closing and Energy >= 65))
                        and (Energy >= shredCost + reserve or willCap or (needRoar and CP == 0 and Energy >= shredCost)) then
                        NextSpellID = isBleeding and S.Shred or S.Mangle; break
                    end
                end
            end
        end

        NextSpellID = S.AutoAttack
    end
    -- 撕碎 → 裂伤的四条改判（都只在返回前换席位，不额外消耗 GCD）：
    -- ① 撕碎总开关关闭（09-24）：练级/单人刷怪/任何无法稳定绕背的场景，全程裂伤替代撕碎
    -- ② 单人且目标在打自己：正面相对打不到背后，撕碎会 miss
    -- ③ 命中撕碎黑名单（09-14 ⑥，用户自填名单，判据见 IsInShredBlacklist 处注释）
    -- ④ NoBack 名单（2026-10-24 用户定案）：科隆加恩/塔迪乌斯 固定正面打不了背，撕碎要求背后会一直 miss
    --    → 命中名单直接换裂伤(Mangle，不查朝向)。名单=BossStrats.NoBackList（与贼/战共用同一份）
    if NextSpellID == S.Shred then
        local _nbList = LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.NoBackList
        local _tgtName = UnitName("target")
        if LiuyueChrono:GetSpecConfig("shredEnabled") == false
            or (not APL:IsInGroup() and UnitExists("targettarget") and UnitIsUnit("targettarget", "player"))
            or ShredBlacklisted()
            or (_nbList and _tgtName and _nbList[_tgtName]) then
            NextSpellID = S.Mangle
        end
    end
    return NextSpellID
end

-- ============================================================
-- 猫德专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- 手套宏 -112 由 RotationButton 的公共席位提供（原 item 形态条目曾被
-- 盗贼手套宏首位匹配遮蔽，已删除避免歧义）
-- ============================================================
local FERAL_CAT_ACTIONS = {
    -- 进战爆发整合宏（09-14 ⑤）：种族特长四行沿用冰DK BURST_RACIAL_LINES 的用户定稿口径，
    -- 装备槽与双炸弹的行序固定；宏内不可用的行静默失败。
    -- 不带 /use 速度药水：药水由 PM 统一调度，宏内重复会与 PM 闩锁叠成双份喝药
    -- 【11-14】文本由 RebuildOpenerBurstMacro() 按「工程手套/工程炸弹」开关动态生成
    {-50335, "macro", ""},
    {50334,  "spell", "狂暴"},
    {-50334, "macro", "#showtooltip 狂暴\n/cast 猛虎之怒\n/cast 狂暴"},
    {-16857, "macro", "#showtooltip 精灵之火（野性）\n/cast 精灵之火（野性）\n/cast 猛虎之怒"},
    {16857,  "spell", "精灵之火（野性）"},
    {48574,  "spell", "斜掠"},
    {52610,  "spell", "野蛮咆哮"},
    {48566,  "spell", "裂伤（豹）"},
    {50213,  "spell", "猛虎之怒"},
    {62078,  "spell", "横扫（豹）"},
    {48577,  "spell", "凶猛撕咬"},
    {48572,  "spell", "撕碎"},
    {49800,  "spell", "割裂"},
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
    {-221,   "macro", "/use 不灭药水"},
    {-222,   "macro", "/use 狂野魔精药水"},
    {768,    "spell", "猎豹形态"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("feral_cat", {
    meta = {
        class = "DRUID", tab = 2, order = 2, label = "猫德",
        sqw = 150, sqwLabel = "猫150",
        keyTalents = {
            -- 野性通用：狂暴(51点天赋，猫德/熊T都会点)——仅计 tabCount，不参与猫熊投票
            { tab = 2, spellID = 50334, name = "狂暴" },
            -- 野性：原始精准(11点天赋)
            { tab = 2, spellID = 33873, name = "原始精准" },
            -- 猫德专属特征（catMark，2026-10-30 用户定案：猫点满撕碎攻击+狩猎天性）
            { tab = 2, spellID = 16966, name = "撕碎攻击", catMark = true },
            { tab = 2, spellID = 33867, name = "狩猎天性", catMark = true },
            -- 熊T专属特征（bearMark，2026-10-30 用户定案：熊点满兽群卫士+自然反射+厚皮）
            --   识别后由 TalentCheck 按多数投票（bearMark>catMark）改判走 feral_bear 熊T坦克循环
            { tab = 2, spellID = 57877, name = "兽群卫士", bearMark = true },
            { tab = 2, spellID = 57881, name = "自然反射", bearMark = true },
            { tab = 2, spellID = 16931, name = "厚皮", bearMark = true },
        },
    },
    ActionEntries = FERAL_CAT_ACTIONS,
    name = "小六月（德鲁伊-猫德）",

    GetDefaultConfig = function()
        return {
            autoBerserk = true,
            smartSwipe = true,   -- 09-14：false→true，与冰DK/兽王猎/敏锐贼/防战的 AOE 总开关默认值对齐
            swipeThreshold = 3,
            autoFaerieFire = true,
            bindFireToTiger = true,
            -- 09-14：进战爆发整合宏（种族特长+手套+双饰品+双炸弹）默认开；
            -- 撕碎黑名单默认空串（= 不启用），名单由用户按实战自填
            autoOpenerBurst = true,
            shredBlacklist = "",
            shredEnabled = true,   -- 09-24：撕碎总开关，默认开（用撕碎）；关闭后全程裂伤替代，供练级/无法打背场景
        }
    end,

    GetOptions = function()
        return {
            feralHeader = {
                type = "header",
                name = "【猫德专精设置】",
                order = 1,
            },
            autoBerserk = {
                type = "toggle",
                name = "自动狂暴",
                desc = "首领战按机制放行。首次要求咆哮在身，已有割裂、进入群攻或起手猛虎窗口时可开，优先与猛虎之怒衔接。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBerserk") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBerserk", v) end,
            },
            smartSwipe = {
                type = "toggle",
                name = "智能横扫 AOE",
                desc = "近身目标数达到阈值时切横扫，减少后切回单体。姓名板暂缺时，短暂参考上一发横扫的实际命中数。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("smartSwipe") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartSwipe", v) end,
            },
            swipeThreshold = {
                type = "range",
                name = "横扫触发目标数",
                desc = "近身目标≥该数量时直接切换横扫AOE（需开启智能横扫；关闭时为强制单体，本项失效）",
                min = 2, max = 6, step = 1,
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("swipeThreshold") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("swipeThreshold", v) end,
            },
            autoFaerieFire = {
                type = "toggle",
                name = "自动精灵之火",
                desc = "有清晰预兆雕文时用精灵之火补免费攻击，其余情况只补同类减甲。关闭后不自动推荐精灵之火。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoFaerieFire") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoFaerieFire", v) end,
            },
            bindFireToTiger = {
                type = "toggle",
                name = "精灵之火绑定猛虎之怒",
                desc = "猛虎之怒回能时若也适合打精灵之火，则合在一次推荐里。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("bindFireToTiger") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("bindFireToTiger", v) end,
            },
            autoOpenerBurst = {
                type = "toggle",
                name = "进战爆发整合宏",
                desc = "对 Boss 本体把种族特长（狮心/石像形态/血性狂怒/狂暴/奥术洪流）、工程手套、双饰品、萨隆邪铁与通用热力炸弹整合成一键同开，任一件转好即推荐，宏内没转好的行静默失败。每件都做了可用性探针（空槽或无使用效果不算就绪），推荐后 2 秒内不重推，防宏没真放出去时卡住按钮。药水不在此宏内，由「战斗中药水」统一调度",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoOpenerBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoOpenerBurst", v) end,
            },
            shredEnabled = {
                type = "toggle",
                name = "使用撕碎（需打背）",
                desc = "开启＝正常循环用撕碎（伤害最高，但必须在目标背后施放）；关闭＝全程用裂伤替代撕碎，适合练级、单人刷怪或任何无法稳定绕背的场景（裂伤正面即可施放）。注：即使开启，单人正面相对或命中下方黑名单的目标仍会自动改用裂伤",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("shredEnabled") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shredEnabled", v) end,
            },
            shredBlacklist = {
                type = "input",
                name = "撕碎黑名单",
                desc = "填目标名，多个用英文逗号分隔；命中时把撕碎换成裂伤，用于需要正面坦、或机制上打不到背后的目标。同时比对当前目标与焦点，名字需完全一致（不区分大小写），不做子串包含。留空＝不启用",
                order = 9,
                width = "full",
                get = function() return LiuyueChrono:GetSpecConfig("shredBlacklist") or "" end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shredBlacklist", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})

-- ============================================================
-- 【11-14】进战爆发整合宏 -50335 动态重建
--   旧实现：宏文本写死「/use 10 + 双饰品 + 双炸弹」。用户关掉「工程手套/工程炸弹」后，
--   推荐时门控拦不住**已注入**的宏文本，按下去照样用手套/炸弹。
--   现在：按开关拼行 → 改配置即重建文本 + 重注入安全侧动作条。
-- ============================================================
local OPENER_BURST_ID = -50335

local function OpenerBurstMacroText()
    local lines = { BURST_RACIAL_LINES }
    if LiuyueChrono:IsGlovesEnabled() then
        lines[#lines + 1] = "/use 10"
    end
    lines[#lines + 1] = "/use 13"
    lines[#lines + 1] = "/use 14"
    if LiuyueChrono:IsBombsEnabled() then
        lines[#lines + 1] = "/use 通用热力工程炸药"
        lines[#lines + 1] = "/use [@player] 萨隆邪铁炸弹"
    end
    return table.concat(lines, "\n")
end

local openerBurstSig = nil
function LiuyueChrono.RebuildOpenerBurstMacro(force)
    local sig = tostring(LiuyueChrono:IsGlovesEnabled()) .. "|" .. tostring(LiuyueChrono:IsBombsEnabled())
    if not force and sig == openerBurstSig then return false end
    openerBurstSig = sig
    for _, action in ipairs(FERAL_CAT_ACTIONS) do
        if action[1] == OPENER_BURST_ID then
            action[3] = OpenerBurstMacroText()
            break
        end
    end
    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.ReinjectActions then
        pcall(LiuyueChrono.RotationButton.ReinjectActions)
    end
    return true
end

-- 载入后建一次（SavedVariables 在 ADDON_LOADED 之后可用）+ 脱战再校准
if LiuyueChrono.RegisterEvent then
    pcall(function()
        LiuyueChrono:RegisterEvent("PLAYER_ENTERING_WORLD", function()
            LiuyueChrono.RebuildOpenerBurstMacro(true)
        end)
        LiuyueChrono:RegisterEvent("PLAYER_REGEN_ENABLED", function()
            LiuyueChrono.RebuildOpenerBurstMacro()
        end)
    end)
end
