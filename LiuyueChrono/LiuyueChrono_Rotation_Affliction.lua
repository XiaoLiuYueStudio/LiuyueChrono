-- ============================================================
-- 痛苦术输出循环
-- 四dot维持（鬼影/无常/痛苦诅咒/腐蚀）+ 生命分流蓝量管理，
-- 目标≤25%吸取灵魂，AOE腐蚀之种，Boss战地狱火。
-- 09-13 定稿（其 ID 表为 base+K 偏移编码，
-- 已反解 K=26846 并逐条校验：腐蚀术47813/痛苦无常47843/痛苦诅咒47864/鬼影缠身59164/
-- 暗影箭47809/生命分流57946/吸取灵魂47855/GCD61304 与本工程完全一致）：
-- ① 真 bug 修正：原 CurseMarker=17800 注释写"诅咒标记"，17800 实为「暗影掌握」
--   （强化暗影箭暴击触发的增伤 debuff），拿它当诅咒位判据会让痛苦诅咒长期不补；
--   改为查痛苦/厄运/元素三个诅咒 debuff 本体（3.3.5 诅咒位互斥）。
-- ② 夜幕（暗影冥思17941）触发的瞬发暗影箭立刻泄，有时限且移动中也能放。
-- ③ 移动窗口只推瞬发链（夜幕暗影箭 > 补腐蚀 > 补诅咒 > 分流兜底），不再推读条技能空转。
-- ④ 无常 TTD≥20s、痛苦诅咒 TTD≥30s（濒死目标不浪费读条）。
-- 09-13 二轮吸收（用户确认三项全做）：
-- ⑤ 焦点双线维护（focusDot 开关，恶魔术同口径）：焦点敌对且在 30 码射程内时，主目标
--   dot 维护完再给焦点铺/续 鬼影/无常/腐蚀/痛苦诅咒，焦点血≤25% 引导吸取灵魂。
--   未做焦点暗影箭填充：填充永远打主目标，焦点侧铺 dot 才是双线的意义所在。
-- ⑥ 4T9 刷新腐蚀（t9Refresh 开关 + 套装检测双门控）：套装效果让暗影箭暴击刷新腐蚀，
--   故腐蚀剩≤5秒时改推一发暗影箭续上，省下重铺的 GCD。时光服有物品 ID 重映射历史，
--   拿不到可靠 T9 物品 ID，改为扫装备 tooltip 套装段 "(n/4)" 判激活（通用免 ID）。
-- 【10-04 修复“起手一直分流不往下走”】：生命分流旧判据误把雕文 buff 的第二返回值当“层数”
--   （tapStacks<=5），而雕文 buff 不叠层→该条恒真；起手 dot 未上时 dotsHealthy 又为真，
--   于是每帧只推生命分流、整条循环卡死。改读雕文 buff 剩余时长，判据经多轮测试定稿
--   （M<=30 或 W<10：低蓝或雕文 buff 将掉才分流），并加“从未见过雕文 buff 则只按低蓝分流”
--   的无雕文防抖，杜绝再次死循环。
-- 仍未采纳：种族/炸弹席位（工程已有爆发链路）。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local Dots = LiuyueChrono.WarlockDots
local nextNetCheck, latency = 0, 0.15
local function RefreshLead(win)
    local now = GetTime()
    if now >= nextNetCheck then
        nextNetCheck = now + 3
        if GetNetStats then
            local _, _, _, world = GetNetStats()
            latency = math.min(0.5, math.max(0.05, (world or 150) / 1000))
        end
    end
    local margin = math.max(win, latency)
    -- 鬼影需留飞行时间。用保守余量，不在每次选技时扫描距离。
    local haunt = Util.CastTime(59164)
    local ua = Util.CastTime(47843)
    return (haunt > 0 and haunt or 1.5) + 1.5 + margin, (ua > 0 and ua or 1.5) + latency
end

-- ============================================================
-- 法术 ID 表
-- ============================================================
local ID = {
    FelArmor       = 47893,   -- 邪甲术
    Felhunter      = 53651,   -- 召唤地狱猎犬（09-13 曾用 691，待游戏内技能书探针定案）
    Infernal       = 1122,    -- 地狱火
    Seed           = 47836,   -- 腐蚀之种
    -- 09-13 修正：此处原为 CurseMarker=17800，注释写"目标带诅咒标记"；解码实锤
    -- 17800 是「暗影掌握」（强化暗影箭暴击触发的增伤 debuff），暗影箭一暴击就常驻，
    -- 拿它当诅咒位判据会让痛苦诅咒长期不补（真 bug）。诅咒位互斥改查三个诅咒本体。
    ShadowMastery  = 17800,   -- 暗影掌握：强化暗影箭暴击触发，目标受到的暗影伤害提高
    CurseOfDoom    = 47867,   -- 厄运诅咒（他人挂的诅咒，占诅咒位）
    CurseOfElements = 47865,  -- 元素诅咒（他人挂的诅咒，占诅咒位）
    ShadowTrance   = 17941,   -- 暗影冥思（夜幕）：触发后下一发暗影箭瞬发，有时限须立刻泄
    ShadowEmbrace  = 32391,   -- 暗影之拥：暗影伤害命中触发，目标受到的暗影伤害提高（最多5层）
    LifeTapGlyph   = 63321,   -- 生命分流雕文 buff
    LifeTap        = 57946,   -- 生命分流
    Corruption     = 47813,   -- 腐蚀术
    Haunt          = 59164,   -- 鬼影缠身
    UnstableAff    = 47843,   -- 痛苦无常
    CurseAgony     = 47864,   -- 痛苦诅咒
    ShadowBolt     = 47809,   -- 暗影箭
    DrainSoul      = 47855,   -- 吸取灵魂
    StartAttack    = 6603,
    -- 焦点双线宏席位（09-13 新增）。ID 取 9 前缀而非恶魔术那套 -spellID：
    -- 本表 -59164/-47843 已被鬼影/无常的饰品快照爆发宏占用，负 ID 会撞席位。
    -- 席位 ID 只需本表内唯一（索引由 ActionList 位置决定），9 段无人占用。
    F_Haunt        = 9059164, -- [@focus] 鬼影缠身
    F_UnstableAff  = 9047843, -- [@focus] 痛苦无常
    F_Corruption   = 9047813, -- [@focus] 腐蚀术
    F_CurseAgony   = 9047864, -- [@focus] 痛苦诅咒
    F_DrainSoul    = 9047855, -- [@focus] 吸取灵魂
    -- 09-13 正名：5565 是「地狱火石」而非灵魂碎片（碎片是 6265）。
    -- 3.3.5 召唤地狱火消耗地狱火石，所以原门槛查 5565 的行为是对的，仅变量名/注释错了。
    InfernalStone  = 5565,    -- 地狱火石（地狱火门槛用）
    SoulShard      = 6265,    -- 灵魂碎片（召地狱猎犬需碎片，待探针确认后再接门槛）
    -- 爆发宏席位（饰品手套+技能快照）
    M_HauntBurst   = -59164,
    M_UABurst      = -47843,
}

-- 引导保护名称集（GetSpellInfo 不可靠，多候选+字面兜底）
local drainSoulNames = {
    [Util.SpellName(ID.DrainSoul) or "\0"] = true,
    ["吸取灵魂"] = true,
}
local seedNames = {
    [Util.SpellName(ID.Seed) or "\0"] = true,
    ["腐蚀之种"] = true,
}
local function IsChanneling(names)
    local channelName = UnitChannelInfo("player")
    if not channelName then return false end
    return names[channelName] == true
end

-- ============================================================
-- 4T9 套装检测（09-13 新增，tooltip 扫描，免硬编码物品 ID）
-- ============================================================
-- 为什么不硬编码 T9 物品 ID：时光服等魔改客户端对物品 ID 做过重映射（速度药水本服
-- 40211 ≠ 标准 22829、不灭药水本服 40093 ≠ 标准 53905，均有实测记录），网上查到的
-- 标准 T9 ID 不可信。改为扫装备 tooltip 的套装段——WoW 会把套装奖励列成
-- “套装名 (当前件数/需要件数)”，直接读出 4 件套是否激活，通用且不依赖任何 ID。
-- 扫描有开销（每槽位一次 SetInventoryItem），用 60 秒节流缓存；私有 tooltip 照抄
-- DebugLog.lua 的 LyCdScanTip 惯例，不污染全局 GameTooltip。
local SET_TIP_NAME = "LyAffSetTip"
local SET_SCAN_THROTTLE = 60
local has4T9Cache = nil        -- nil=未检测过，true/false=4T9 是否激活
local setScanAt = 0
-- 套装件会落的槽位全扫（头1/颈2/肩3/胸5/腰6/腿7/脚8/腕9/手10/戒指饰品披风武器），
-- 宁多扫不漏；套装段只出现在真属于套装的装备上，多扫不会误判
local SET_SCAN_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17 }

local function ScanSetBonusActive(needPieces)
    -- pcall 兜底：tooltip 相关 API 在部分魔改客户端可能缺失或报错，
    -- 出错一律按“没有套装”处理（宁可少推一条优化，不能让循环报错中断）
    local ok, res = pcall(function()
        if not _G[SET_TIP_NAME] then
            CreateFrame("GameTooltip", SET_TIP_NAME, nil, "GameTooltipTemplate")
        end
        local tip = _G[SET_TIP_NAME]
        if not tip or not tip.SetInventoryItem then return false end
        tip:SetOwner(UIParent, "ANCHOR_NONE")
        for _, slot in ipairs(SET_SCAN_SLOTS) do
            tip:ClearLines()
            tip:SetInventoryItem("player", slot)
            for i = 1, tip:NumLines() do
                local left = _G[SET_TIP_NAME .. "TextLeft" .. i]
                local txt = left and left:GetText()
                if txt then
                    local cur, need = string.match(txt, "%((%d+)/(%d+)%)" )
                    if cur and tonumber(need) == needPieces and tonumber(cur) >= needPieces then
                        return true
                    end
                end
            end
        end
        return false
    end)
    if not ok then return false end
    return res
end

local function Has4T9()
    local now = GetTime()
    if has4T9Cache ~= nil and (now - setScanAt) < SET_SCAN_THROTTLE then
        return has4T9Cache
    end
    setScanAt = now
    has4T9Cache = ScanSetBonusActive(4)
    return has4T9Cache
end

-- ============================================================
-- 生命分流防抖状态（10-04）：无雕文玩家避免每帧空分流死循环
-- ============================================================
local lastLifeTapRecAt = 0      -- 上次推荐生命分流的时刻（GetTime）
local tapGlyphConfirmed = false -- 是否已确认玩家带生命分流雕文（见过 buff 即置真，跨战斗保留）
local lastOpenerSBAt = 0        -- 上次为“起手第一发暗影箭”让路的时刻（防卡死：3s 内只让路 1 发）

-- ============================================================
-- 输出循环
-- ============================================================
local function GetNextSpell()
    local win = Util.CastWindow()
    local gcdRemain = Util.GCDCover(CS:GetSpellCD(61304) or 0)

    local function cd(id)
        return Util.CD(id, gcdRemain)
    end

    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst")
    local autoInferno = LiuyueChrono:GetSpecConfig("autoInferno")
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 4
    local focusDot = LiuyueChrono:GetSpecConfig("focusDot")
    local t9Refresh = LiuyueChrono:GetSpecConfig("t9Refresh")
    local isBoss = APL:IsBossFight()
    -- 场景门控：基尔加丹起始小怪期不走饰品快照宏（Util.SceneBurstOK），鬼影/无常改裸放不丢维护
    local burstOK = autoBurst and (isBoss or LiuyueChrono:GetSpecConfig("autoBurstNonBoss")) and Util.SceneBurstOK()
    local burstReady = burstOK and Util.BurstReadyCD() <= win

    -- 脱战/无目标：补邪甲术、召宠物
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        local armorRem = Util.Remain(CS:GetBuff("player", ID.FelArmor, "HELPFUL|PLAYER"), 1800)
        if armorRem < 300 and cd(ID.FelArmor) <= win and not (LiuyueChrono.Preparation and LiuyueChrono.Preparation:OtherArmor(true)) then
            return ID.FelArmor
        end
        if not (UnitExists("pet") and not UnitIsDead("pet")) and cd(ID.Felhunter) <= win then
            return ID.Felhunter
        end
        return ID.StartAttack
    end

    -- 引导保护：吸取灵魂/腐蚀之种引导中不推荐任何技能
    if IsChanneling(drainSoulNames) or IsChanneling(seedNames) then
        return nil
    end

    local ttd = Util.TargetDeadTime()
    local manaPct = Util.ManaPercent()
    local aoeCount = APL:GetEnemyCount(10)
    local targetHP = APL:GetHPPercent("target")

    -- 四dot剩余（哨兵防御按 5 秒算）
    local hauntRem = math.max(0, Util.Remain(CS:GetDebuff("target", ID.Haunt, "HARMFUL|PLAYER"), 5) - gcdRemain)
    local uaRem = math.max(0, Util.Remain(CS:GetDebuff("target", ID.UnstableAff, "HARMFUL|PLAYER"), 5) - gcdRemain)
    local corrRem = math.max(0, Util.Remain(CS:GetDebuff("target", ID.Corruption, "HARMFUL|PLAYER"), 5) - gcdRemain)
    local agonyRem = math.max(0, Util.Remain(CS:GetDebuff("target", ID.CurseAgony, "HARMFUL|PLAYER"), 5) - gcdRemain)

    -- dot健康：没有 dot 处于 (0,5] 秒的濒断窗口（此时分流不打断dot节奏）
    local function dotHealthy(rem)
        return rem == 0 or rem > 5
    end
    local dotsHealthy = dotHealthy(hauntRem) and dotHealthy(uaRem) and dotHealthy(corrRem) and dotHealthy(agonyRem)

    -- 生命分流雕文 buff 剩余时长（不是层数！雕文 buff 不叠层，10-04 修正：旧实现误取第二
    -- 返回值当层数，tapStacks<=5 恒真→起手无限分流卡死整条循环）。同夜幕 buff 读法。
    local tapBuffRem = Util.Remain(CS:GetBuff("player", ID.LifeTapGlyph, "HELPFUL|PLAYER"), 0) or 0
    if tapBuffRem > 0 then tapGlyphConfirmed = true end

    -- 诅咒位互斥（09-13 真 bug 修正）：3.3.5 一个目标只能挂一个诅咒，自己或他人
    -- 已挂痛苦/厄运/元素任一诅咒都不再补痛苦诅咒。原实现查 17800（实为暗影掌握，
    -- 暗影箭暴击后常驻）→ 痛苦诅咒几乎永不补。
    local curseTaken = (CS:GetDebuff("target", ID.CurseAgony, "HARMFUL") or 0) > 0
        or (CS:GetDebuff("target", ID.CurseOfDoom, "HARMFUL") or 0) > 0
        or (CS:GetDebuff("target", ID.CurseOfElements, "HARMFUL") or 0) > 0

    -- 增伤触发（09-13 定稿）：暗影冥思（夜幕）触发后下一发暗影箭瞬发，
    -- 有时限必须立刻泄，且移动中也能放（不占读条）——放在维护链最前。
    local tranceRem = Util.Remain(CS:GetBuff("player", ID.ShadowTrance, "HELPFUL|PLAYER"), 0) or 0

    local isMoving = (IsPlayerMoving and IsPlayerMoving()) or (GetUnitSpeed and GetUnitSpeed("player") > 0)
    local hauntLead, uaLead = RefreshLead(win)
    local hasFocus = focusDot and not LiuyueChrono:IsForceSingle() and UnitExists("focus")
        and UnitName("target") ~= "恶魔之链" and Dots.Eligible("focus", UnitGUID("target"))
    -- 射程门控：焦点不在 30 码内推了也是空转（传技能名而非 ID，恶魔术已验证该服可靠）
    local focusInRange = hasFocus
        and IsSpellInRange(Util.SpellName(ID.ShadowBolt) or "暗影箭", "focus") == 1
    -- 无焦点时均取“永远不需要补”的哨兵值（999/false/100），让下方链条天然不命中
    local focusLife = focusInRange and Dots.FocusLifetime(hasFocus) or 0
    local fHauntRem, fUaRem, fCorrRem, fAgonyRem = 999, 999, 999, 999
    local fCurseTaken, fHp = false, 100
    if focusInRange then
        fHauntRem = math.max(0, Util.Remain(CS:GetDebuff("focus", ID.Haunt, "HARMFUL|PLAYER"), 5) - gcdRemain)
        fUaRem = math.max(0, Util.Remain(CS:GetDebuff("focus", ID.UnstableAff, "HARMFUL|PLAYER"), 5) - gcdRemain)
        fCorrRem = math.max(0, Util.Remain(CS:GetDebuff("focus", ID.Corruption, "HARMFUL|PLAYER"), 5) - gcdRemain)
        fAgonyRem = math.max(0, Util.Remain(CS:GetDebuff("focus", ID.CurseAgony, "HARMFUL|PLAYER"), 5) - gcdRemain)
        -- 焦点侧诅咒位同样互斥（他人挂的厄运/元素诅咒占位时不抢）
        fCurseTaken = (CS:GetDebuff("focus", ID.CurseAgony, "HARMFUL") or 0) > 0
            or (CS:GetDebuff("focus", ID.CurseOfDoom, "HARMFUL") or 0) > 0
            or (CS:GetDebuff("focus", ID.CurseOfElements, "HARMFUL") or 0) > 0
        fHp = Util.HPPercent("focus")
    end

    -- 鬼影在主副目标间共用冷却。焦点瞬发不挤占主目标下一次鬼影。
    local function FocusInstantChain()
        if not focusInRange or fHp <= 8 then return end
        if focusLife >= 7 and fCorrRem == 0 and cd(ID.Corruption) <= win and Dots.Direct("affliction", ID.Corruption, "focus") then
            return ID.F_Corruption
        end
        if focusLife >= 24 and fAgonyRem == 0 and not fCurseTaken and cd(ID.CurseAgony) <= win
            and Dots.Direct("affliction", ID.CurseAgony, "focus") then return ID.F_CurseAgony end
    end
    local function FocusCastChain()
        if not focusInRange or fHp <= 8 or isMoving or targetHP <= 25 then return end
        if focusLife >= 8 and fHauntRem <= hauntLead and hauntRem > 8 + hauntLead and cd(ID.Haunt) <= win
            and Dots.Direct("affliction", ID.Haunt, "focus") then return ID.F_Haunt end
        if focusLife >= 15 and fUaRem <= uaLead and fHp > 30 and cd(ID.UnstableAff) <= win
            and Dots.Direct("affliction", ID.UnstableAff, "focus") then return ID.F_UnstableAff end
        if focusLife >= 3 and fHp <= 25 and cd(ID.DrainSoul) <= win and Dots.Direct("affliction", ID.DrainSoul, "focus") then
            return ID.F_DrainSoul
        end
    end

    -- 移动窗口（09-13 定稿）：读条/引导技能移动中一律放不出，推了就是空转，
    -- 改用瞬发链填时间：夜幕暗影箭 > 补腐蚀 > 补痛苦诅咒 > 生命分流兜底（顺带回蓝）。
    if isMoving then
        if tranceRem > 0 and cd(ID.ShadowBolt) <= win then
            return ID.ShadowBolt
        end
        if corrRem == 0 and ttd > 5 and cd(ID.Corruption) <= win then
            return ID.Corruption
        end
        if agonyRem == 0 and ttd >= 30 and not curseTaken and cd(ID.CurseAgony) <= win then
            return ID.CurseAgony
        end
        -- 跑位只允许真正的瞬发焦点法术。
        local fInst = FocusInstantChain()
        if fInst then return fInst end
        -- 分流兜底：移动中读条/引导都放不出，分流是瞬发填充（回蓝+刷雕文 buff）。
        -- 满蓝且雕文 buff 未将掉时不白流血，退回自动攻击占位（旧 tapStacks<=5 恒真会一直空分流）
        if (manaPct <= 90 or (tapBuffRem > 0 and tapBuffRem < 10)) and ttd > 10 and cd(ID.LifeTap) <= win then
            lastLifeTapRecAt = GetTime()
            return ID.LifeTap
        end
        return ID.StartAttack
    end

    -- 夜幕：瞬发暗影箭立刻泄（09-13 定稿；有时限，压在读条维护之前）
    if tranceRem > 0 and cd(ID.ShadowBolt) <= win then
        return ID.ShadowBolt
    end

    -- 生命分流（10-04 定稿 M<=30 or W<10）：低蓝 OR 分流雕文 buff 将掉（<10s）才分流，
    -- 顺带刷新雕文 +20% 精神法伤 buff。dot 健康 + 目标活得够久时才分流（不打断 dot 节奏）。
    local tapForMana = manaPct <= 30
    local tapForGlyph = tapBuffRem > 0 and tapBuffRem < 10   -- 已有雕文 buff：将掉就续上
    -- 无雕文保护：从未确认过雕文（tapGlyphConfirmed=false 且 buff 不在）时，每 6 秒最多试一发
    -- 建立 buff（有雕文→buff 随即出现即确认；无雕文→只慢速试，不会每帧空分流死循环）
    if not tapGlyphConfirmed and tapBuffRem <= 0 and manaPct > 30
        and GetTime() - lastLifeTapRecAt >= 6 then
        tapForGlyph = true
    end
    if (tapForMana or tapForGlyph) and dotsHealthy and ttd > 10 and cd(ID.LifeTap) <= win then
        lastLifeTapRecAt = GetTime()
        return ID.LifeTap
    end

    -- 起手第一发暗影箭（时光服痛苦术极限起手，用户口径）：暗影箭给目标挂【暗影掌握】(17800，
    -- 强化暗影箭触发、常驻30s)。腐蚀术/鬼影等是快照 DoT，会吃下施法瞬间目标身上的这个 debuff，
    -- 裸身上腐蚀快照伤害低一截。故目标没有暗影掌握时，抢在鬼影/无常/腐蚀之前先补一发暗影箭挂上，
    -- 让整套 DoT 都吃到快照。防卡死：最多让路 1 发（3s 内不重复强制），这发没暴击也照常进 DoT 链。
    if (CS:GetDebuff("target", ID.ShadowMastery, "HARMFUL") or 0) <= 0
        and cd(ID.ShadowBolt) <= win
        and (GetTime() - lastOpenerSBAt) > 3 then
        lastOpenerSBAt = GetTime()
        return ID.ShadowBolt
    end

    -- 鬼影按读条、飞行余量和网络延迟预留时间。
    if hauntRem <= hauntLead and cd(ID.Haunt) <= win then
        if burstReady then
            return ID.M_HauntBurst
        end
        return ID.Haunt
    end

    if uaRem <= uaLead and ttd >= 20 and cd(ID.UnstableAff) <= win then
        if burstReady then
            return ID.M_UABurst
        end
        return ID.UnstableAff
    end

    -- 痛苦诅咒：断咒且目标活得够久（09-13 定稿 TTD≥30s；诅咒位互斥改查三个诅咒本体）
    if agonyRem == 0 and ttd >= 30 and not curseTaken and cd(ID.CurseAgony) <= win then
        return ID.CurseAgony
    end

    -- 4T9 刷新腐蚀（09-13 定稿，双门控）：套装效果让暗影箭暴击刷新腐蚀，
    -- 所以腐蚀快掉时不必重铺，一发暗影箭续上即可（省下重铺的 GCD）。
    -- Has4T9() 排在最后：前面任一条件不成立就不走 tooltip 扫描，白省开销
    if t9Refresh and corrRem > 0 and corrRem <= 5 and ttd > 10 and Has4T9() and cd(ID.ShadowBolt) <= win then
        return ID.ShadowBolt
    end

    -- 腐蚀术：断dot即补
    if corrRem == 0 and ttd > 5 and cd(ID.Corruption) <= win then
        return ID.Corruption
    end

    -- 焦点双线（09-13 定稿）：主目标 dot 维护完才轮到焦点，不抢主输出；
    -- 读条部分已内含移动门控（FocusCastChain 只在站定时有意义）
    do
        local reserveMain = hauntRem <= hauntLead + 1.5 and cd(ID.Haunt) <= 1.5
        local fPick = not reserveMain and targetHP > 25 and (FocusInstantChain() or FocusCastChain())
        if fPick then return fPick end
    end

    -- 地狱火：Boss战 + 目标将死（<65秒）+ 有地狱火石（09-13 正名：5565=地狱火石非碎片）
    if autoInferno and isBoss and Util.SceneBurstOK() and ttd < 65 and GetItemCount(ID.InfernalStone) > 0 and cd(ID.Infernal) <= win then
        return ID.Infernal
    end

    -- 斩杀：目标≤25%吸取灵魂
    if targetHP <= 25 and cd(ID.DrainSoul) <= win then
        return ID.DrainSoul
    end

    -- AOE：腐蚀之种（Boss战仅1目标时走单体）；09-29 手动AOE按键 OR 并入：
    -- 远程站位下 GetEnemyCount 恒 0，本门槛原本永远不成立，手动按键即用户的计数兜底
    local manualAOE = LiuyueChrono:IsManualAOE()
    if (manualAOE or aoeCount >= aoeThreshold) and not LiuyueChrono:IsForceSingle() and not ((not manualAOE) and isBoss and aoeCount <= 1) then
        if cd(ID.Seed) <= win then
            return ID.Seed
        end
    end

    -- 填充：暗影箭
    if cd(ID.ShadowBolt) <= win then
        return ID.ShadowBolt
    end

    return ID.StartAttack
end

-- ============================================================
-- 痛苦术动作席位表
-- ============================================================
local AFFLICTION_ACTIONS = {
    {59164, "macro", "/startattack\n/cast 鬼影缠身\n/petattack [combat] "},
    {-59164, "macro", "/use 10\n/use 13\n/use 14\n/cast 鬼影缠身\n/petattack [combat] ", 59164},
    {47843, "macro", "/startattack\n/cast 痛苦无常\n/petattack [combat] "},
    {-47843, "macro", "/use 10\n/use 13\n/use 14\n/cast 痛苦无常\n/petattack [combat] ", 47843},
    {47864, "macro", "/startattack\n/cast 痛苦诅咒\n/petattack [combat] "},
    {47813, "macro", "/startattack\n/cast 腐蚀术\n/petattack [combat] "},
    {57946, "macro", "/startattack\n/cast 生命分流\n/petattack [combat] "},
    {47809, "macro", "/startattack\n/cast 暗影箭\n/petattack [combat] "},
    {47855, "macro", "/startattack\n/cast 吸取灵魂\n/petattack [combat] "},
    {47836, "macro", "/startattack\n/cast 腐蚀之种\n/petattack [combat] "},
    {1122, "macro", "/startattack\n/cast [@cursor] 地狱火"},
    {47893, "macro", "/startattack\n/cast 邪甲术"},
    {53651, "macro", "/startattack\n/cast 召唤地狱猎犬"},
    -- 焦点双线宏席位（09-13 新增，恶魔术 -47813 那套同写法）：
    -- ID 用 9 前缀避开本表已被爆发宏占用的 -59164/-47843
    {9059164, "macro", "/startattack\n/cast [@focus] 鬼影缠身"},
    {9047843, "macro", "/startattack\n/cast [@focus] 痛苦无常"},
    {9047813, "macro", "/startattack\n/cast [@focus] 腐蚀术"},
    {9047864, "macro", "/startattack\n/cast [@focus] 痛苦诅咒"},
    {9047855, "macro", "/startattack\n/cast [@focus] 吸取灵魂"},
}

-- ============================================================
-- 宠物技能链注入：让宠物释放特有技能而非仅普攻
-- 给含 /petattack 的伤害宏追加
-- 宠物技能指令。/cast [@pettarget,exists] 火焰箭 强制小鬼对宠物目标补一发火焰箭；
-- /petautocaston 开启主要伤害宠物自动施放，覆盖 小鬼(火焰箭)/虚空行者(折磨)/
-- 魅魔(剧痛鞭笞)/恶魔卫士(顺劈斩)；宠物没有的技能该指令静默无效、无害（地狱猎犬以
-- 吞噬魔法/法术封锁为主，不属纯伤害自动施放，不强制开启以免乱驱散）。
-- 爆发/焦点宏不含 /petattack，不被追加；petStance=被动/跟随时中央已将 /petattack 改写为
-- /petpassive|/petfollow，宠物不获取目标，上述指令因 [@pettarget,exists] 不成立自然失效。
-- ============================================================
local WARLOCK_PET_ABILITY = "\n/cast [@pettarget,exists] 火焰箭\n/petautocaston 火焰箭\n/petautocaston 折磨\n/petautocaston 剧痛鞭笞\n/petautocaston 顺劈斩"
for _, a in ipairs(AFFLICTION_ACTIONS) do
    if a[2] == "macro" and type(a[3]) == "string" and a[3]:find("/petattack", 1, true) then
        a[3] = a[3] .. WARLOCK_PET_ABILITY
    end
end

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("affliction", {
    meta = {
        class = "WARLOCK", tab = 1, order = 3, label = "痛苦术",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 鬼影缠身(51点天赋)、痛苦无常(31点天赋解锁技能)
            { tab = 1, spellID = 59164, name = "鬼影缠身" },
            { tab = 1, spellID = 47843, name = "痛苦无常" },
        },
    },
    ActionEntries = AFFLICTION_ACTIONS,
    name = "小六月（术士-痛苦）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoBurstNonBoss = false,
            autoInferno = true,
            aoeThreshold = 4,
            focusDot = true,
            t9Refresh = true,
            petStance = "smart",   -- 宠物姿态：智能(默认)/主动/被动/跟随/手动
        }
    end,

    GetOptions = function()
        return {
            affHeader = {
                type = "header",
                name = "【痛苦术专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "爆发就绪时鬼影/无常走饰品快照宏（仅首领目标）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "小怪战也使用饰品快照宏",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            autoInferno = {
                type = "toggle",
                name = "自动地狱火",
                desc = "Boss战且目标预估存活<65秒且包内有地狱火石(5565)时推荐地狱火（@鼠标位置）",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoInferno") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInferno", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该数量敌人时推荐腐蚀之种（默认4）",
                min = 2, max = 8, step = 1,
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 4 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            focusDot = {
                type = "toggle",
                name = "焦点双线维护",
                desc = "焦点为敌对且在30码射程内时，主目标dot维护完再给焦点铺/续鬼影、无常、腐蚀、痛苦诅咒；焦点血≤25%引导吸取灵魂（移动中只补瞬发那几个）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("focusDot") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("focusDot", v) end,
            },
            t9Refresh = {
                type = "toggle",
                name = "4T9刷新腐蚀",
                desc = "腐蚀剩余≤5秒时改推一发暗影箭续上，省下重铺的GCD（靠痛苦术4T9：暗影箭暴击刷新腐蚀）。插件自动扫装备tooltip判断4件套是否激活，未激活时本开关不生效",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("t9Refresh") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("t9Refresh", v) end,
            },
            hPet = { type = "header", name = "— 宠物 —", order = 8 },
            petStance = {
                type = "select",
                name = "宠物姿态",
                desc = "智能（默认）：完全不改写输出宏，宠物指令按循环原样执行（宝宝随猎人正常攻击、自动放技能），即宠物控制器加入前的原始行为，最省心也最安全；主动：宠物（地狱猎犬/小鬼等）随猎人攻击而攻击（点击不立即扑目标）；被动：宠物不主动攻击（姿态设为被动，宏内 /petattack 改写为 /petpassive）；跟随：宠物跟随你不攻击；手动：插件完全不干预宠物（输出宏剥离全部 /petattack、/petautocast 等宠物指令），姿态与攻击全由你自己控制。被动/跟随只停自动攻击，玩家输出技能照常。战斗中可点独立「宠物姿态」面板的智/主/被/跟/手按钮即时切换（面板可拖拽）；此处下拉修改脱战后生效",
                order = 9,
                width = "normal",
                values = { smart = "智能", aggressive = "主动", passive = "被动", follow = "跟随", manual = "手动" },
                sorting = { "smart", "aggressive", "passive", "follow", "manual" },
                get = function() return LiuyueChrono:GetSpecConfig("petStance") or "smart" end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("petStance", v)
                    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.RequestMacroReinject then
                        LiuyueChrono.RotationButton.RequestMacroReinject()
                    end
                end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
