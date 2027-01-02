-- 碎冰法。近战冰单体保留 2+1，双目标只对已确认的组合放宽嗜血限制。
-- 常规近身群攻优先深结和快过期的霜火。莫罗斯嗜血或英勇期间优先连续引导暴风雪。
-- 近战和远程共用寒冰指的垫箭进度。装备由 AuxManager 按独立模式处理。
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local PM = LiuyueChrono.PotionManager
local FE = LiuyueChrono.FightEstimator  -- 【10-27】战斗时长预估器：血脉/饰品按预估总时长分档（第二次血脉是否等第二轮SP触发）

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    Frostbolt      = 42842,  -- 寒冰箭
    IceLance       = 42914,  -- 冰枪术
    DeepFreeze     = 44572,  -- 深度冻结
    Frostfire      = 47610,  -- 霜火之箭
    IcyVeins       = 12472,  -- 冰冷血脉
    MoltenArmor    = 43046,  -- 熔岩护甲
    FrostNova      = 42917,  -- 冰霜新星（等级9）
    ConeOfCold     = 42931,  -- 冰锥术（等级8）
    Blizzard       = 42940,  -- 暴风雪（09-29 手动AOE按键新增：8秒引导地面AOE）
    ColdSnap       = 11958,  -- 急速冷却
    Evocation      = 12051,  -- 唤醒
    SummonWaterEl  = 31687,  -- 召唤水元素
    ArcaneIntellect = 42995, -- 奥术智慧
    DalaranBrilliance = 61316, -- 达拉然光辉
    ArcaneBrilliance = 43002,  -- 奥术光辉
    MirrorImage    = 55342,  -- 镜像
    ManaGem        = 42985,  -- 制造法力宝石
    ManaSapphire   = 33312,  -- 法力青玉（物品）
    GCD            = 61304,
    RacialBerserk      = 26297,  -- 狂暴（巨魔）
    -- 宏席位（负 ID，见 FROST_MAGE_ACTIONS）
    RacialBurst = -300, OtherRacial = -33410,
    ConeHeat = -33406, ConeSaron = -33407, NovaHeat = -33408, NovaSaron = -33409,
    IcyVeinsBurstMacro = -12472, -- 冰冷血脉、法力青玉和可选的工程手套
    ColdSnapMirrorMacro = -11958, -- 镜像+急速冷却合并宏（急速冷却不占GCD）
    FrostboltGemMacro  = -33312, -- 寒冰箭+法力青玉（物品使用不占GCD，搭寒冰箭顺带回蓝）
    BombCombo          = -33400, -- 【11-14】炸弹+寒冰箭合并宏（炸弹出不来时照样读寒冰箭）
    BombComboGem       = -33401, -- 低蓝变体：炸弹+寒冰箭+法力青玉
    PotionComboSpeed   = -33402, -- 速度药水+寒冰箭
    PotionComboWild    = -33403, -- 狂野魔法药水+寒冰箭
    PotionComboUndying = -33404, -- 不灭药水+寒冰箭
    PotionComboMojo    = -33405, -- 狂野魔精药水+寒冰箭
    -- 【P0 独立饰品席位】主动饰品脱离冰脉宏寄生、独立成席（治「读条中按冰脉宏→off-GCD血脉放出但占GCD的/use13被客户端挡→饰品就绪却漏开」，上次诊断病根）；ID 对齐 FrostDK 的 -7108/-7109 便于跨专精一致
    Trinket13          = -7108,  -- 13号主动饰品独立席位（/use 13，非读条的干净GCD边界独立开出）
    Trinket14          = -7109,  -- 14号主动饰品独立席位（/use 14）
    -- 工程手套(/use 10)+萨隆邪铁炸弹(/use [@cursor])已改挂寒冰箭填充宏（09-17 用户拍板简化：
    -- 卡CD随填充顺手丢，删掉独立席位 + GetGlovesCD自愈认领/KnowsEngineering/GetItemCount 复杂门控，恢复流畅感）
}

local spellBookIDs
local firstRanks = {
    [S.Frostbolt] = 116, [S.IceLance] = 30455, [S.Frostfire] = 44614,
    [S.MoltenArmor] = 30482, [S.FrostNova] = 122, [S.ConeOfCold] = 120,
    [S.Blizzard] = 10, [133] = 133,
}
local function RefreshFrostSpellBook()
    spellBookIDs = {}
    if not (GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName and GetSpellBookItemInfo) then return end
    for tab = 1, GetNumSpellTabs() do
        local _, _, offset, count = GetSpellTabInfo(tab)
        for slot = (offset or 0) + 1, (offset or 0) + (count or 0) do
            local kind, id = GetSpellBookItemInfo(slot, BOOKTYPE_SPELL or "spell")
            local name = GetSpellBookItemName(slot, BOOKTYPE_SPELL or "spell")
            if kind == "SPELL" and name and type(id) == "number" then spellBookIDs[name] = id end
        end
    end
end

local function LearnedFrostSpell(id)
    if IsSpellKnown and IsSpellKnown(id) then return id end
    if not spellBookIDs then RefreshFrostSpellBook() end
    local name = Util.SpellName(id)
    if name and spellBookIDs[name] then return spellBookIDs[name] end
    local first = firstRanks[id]
    if first and IsSpellKnown and IsSpellKnown(first) then return first end
end

local frostBookEvents = CreateFrame("Frame")
frostBookEvents:RegisterEvent("SPELLS_CHANGED")
frostBookEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
frostBookEvents:SetScript("OnEvent", function() spellBookIDs = nil end)

local function FrostCD(id, gcd)
    local learned = LearnedFrostSpell(id)
    return learned and Util.CD(learned, gcd) or 999
end


local B = {
    Fireball_Proc  = 57761,  -- 火球！buff（霜火之箭瞬发）
    FingersOfFrost = 74396,  -- 寒冰指
    WinterChill    = 12579,  -- 深冬之寒（冻结窗口debuff：深度冻结只能对挂着它的目标使用，2026-08-17实测）
    MoltenArmor    = 43046,  -- 熔岩护甲
    ArcaneIntellect = 42995,
    ArcaneBrilliance = 43002,
    IcyVeins       = 12472,
    DalaranBrilliance = 61316,
    DalaranIntellect = 61024,  -- 达拉然智慧（与光辉同为+60智力城buff；任一在身即视为已有奥术智慧，起手不补）
    Heroism        = 32182,  -- 英勇
    Bloodlust      = 2825,   -- 嗜血
}

-- 饰品触发 buff（爆发窗口驱动：刚触发即开冰冷血脉爆发宏）
-- 38348 不稳定急流=逆流六分仪（2026-08-17实测）；
-- 377749 欢乐时光=哈扎拉尔的魔法护符（同批dump实测，归属待用户确认）
local TRINKET_PROC_BUFFS = { 38348, 377749, 1334288 }  -- 包括格罗玛什之戒的奏响战歌

-- 【11-14 用户要求】近战冰 / 远程冰 彻底隔离的入口
--   原来变体只由天赋自动检测（frostMageVariant）；一旦检测抖动或用户打法与天赋不符，
--   远程冰就会跑进近战冰分支（2+1 垫箭、不打冰枪…）→ 互相影响。
--   现在允许在本专精设置里强制指定：自动 / 近战冰 / 远程冰。
--   引擎所有判定只认 ResolveFrostVariant()，不再直接读 frostMageVariant。
-- ============================================================
local function ResolveFrostVariant()
    local force = LiuyueChrono:GetSpecConfig("frostVariantForce")
    if force == "melee" or force == "ranged" then return force end
    return LiuyueChrono.frostMageVariant
end
-- 暴露给变体数据层（LiuyueChrono_Rotation_FrostMageVariant.lua 读取）
LiuyueChrono.FrostResolveVariant = ResolveFrostVariant

-- 变体数据层（LiuyueChrono_Rotation_FrostMageVariant.lua，TOC 里排在本文件之后）：
-- 运行时取，避免加载时序依赖；取不到就退化为 nil（各判定按"不启用该能力位"处理）。
local function FrostVariant()
    return LiuyueChrono._frostVariant
end


local DF_RELAX_CAST_CT = 1.1   -- 【10-31三修·用户阈值】含急速寒冰箭读条<1.1s=嗜血段(2+1骨架+深结可占GCD必打); >=1.1s(含1.1)=非嗜血=严格2+1同帧

-- ============================================================
-- 辅助函数
-- ============================================================

-- 按索引遍历 UnitBuff/UnitDebuff，用 spellId（部分客户端在第10位，标准在第11位）或名称匹配
-- 注意：第二个参数必须是数字索引，传技能名字符串会在新客户端触发
--       C.UnitAuras.GetBuffDataByIndex 参数范围报错（0~4294967295）
local function ScanAuraById(unit, spellId, isDebuff)
    local wantName = Util.SpellName(spellId)
    local fn = isDebuff and UnitDebuff or UnitBuff
    local i = 1
    while i <= 40 do
        local r1, r2, r3, r4, r5, r6, r7, r8, r9, r10, r11 = fn(unit, i)
        if not r1 then break end
        local sid = (type(r10) == "number" and r10) or (type(r11) == "number" and r11) or nil
        if sid == spellId or r1 == wantName then
            -- 剩余时间：字段错位时第6位是到期时间戳；标准客户端第7位是到期时间戳
            local remain = 0
            if type(r7) == "number" and r7 > 0 then
                remain = r7 - GetTime()
            elseif type(r6) == "number" and r6 > 0 then
                remain = r6 - GetTime()
            end
            if remain < 0 then remain = 0 end
            return true, (type(r4) == "number" and r4) or (type(r3) == "number" and r3) or 0, remain
        end
        i = i + 1
    end
    return false, 0, 0
end

-- 只有正数余时才用于临期判断，无法确定过期时间的光环仍按实际层数处理。
local function GetFingersOfFrostInfo()
    local found, count, remain = ScanAuraById("player", B.FingersOfFrost, false)
    if not found then return 0, 0 end
    return (count > 0) and count or 1, remain
end


local function GetFireballProcDuration()
    local found, _, remain = ScanAuraById("player", B.Fireball_Proc, false)
    if found then
        -- 时间字段解析失败（remain=0）时返回-1表示"存在但时间未知"，避免漏判
        return (remain > 0) and remain or -1
    end
    return 0
end

-- 获取饰品触发 buff 剩余（任一身上传奇饰品触发即视为爆发窗口）
local function GetTrinketProcRemain()
    for _, id in ipairs(TRINKET_PROC_BUFFS) do
        local found, _, remain = ScanAuraById("player", id, false)
        if found then
            return (remain > 0) and remain or -1
        end
    end
    return 0
end

-- 获取自身 buff 剩余时间（存在但时间未知返回-1）
local function GetMyBuff(buffId)
    local found, _, remain = ScanAuraById("player", buffId, false)
    if found then
        return (remain > 0) and remain or -1
    end
    return 0
end

-- 光环存在但剩余时间未知时保留 -1，避免被另一种未生效的增益覆盖。
local function HeroDuration()
    local hero = GetMyBuff(B.Heroism)
    if hero ~= 0 then return hero end
    return GetMyBuff(B.Bloodlust)
end

local function BlizzardReady()
    local id = LearnedFrostSpell(S.Blizzard)
    local skills = LiuyueChrono.RotationSkills
    return id and (not skills or not skills.Allowed or skills.Allowed("frost_mage",S.Blizzard))
        and (not IsUsableSpell or IsUsableSpell(id))
end

-- 目标深冬之寒（冻结窗口）剩余：>0=在，-1=在但时长解析失败，0=不在
local function GetWinterChillRemain()
    local found, _, remain = ScanAuraById("target", B.WinterChill, true)
    if found then
        return (remain > 0) and remain or -1
    end
    return 0
end

-- 获取寒冰箭基础施法时间（秒，不含急速；冻结窗口兜底判定用）
local function GetFrostboltCastTime()
    local _, _, _, castTime = GetSpellInfo(LearnedFrostSpell(S.Frostbolt) or S.Frostbolt)
    return (castTime and castTime > 0) and castTime / 1000 or 2.2
end

-- 不计入群体数的单位：统一走中枢共享谓词 APL:IsAOEIgnoredUnit(u)
-- （训练假人/图腾/气体云/小动物不参与冰环等AOE决策，避免单刷假人或
-- ZAM 腐化闪电图腾、米米尔隆气体云误切群体策略）

-- 约8码内敌人数（冰环半径判定；CheckInteractDistance(3)=8码实测，
-- 与惩戒骑/元素萨 GetAOECount 同口径；忽略名单内单位不计入）
-- 【11-03 性能】AOE 计数加 0.1s 缓存：
--   原实现对每个姓名板调 UnitExists/UnitCanAttack/UnitIsDead/CheckInteractDistance/
--   IsAOEIgnoredUnit，小怪多的战斗（穆鲁/双子/哈尔拉兹）单 tick 上百次 API 调用，
--   实测把法师循环评估峰值推到 9~13ms。计数本身 0.1s 才变一次，缓存完全够用。
local aoeCountCache, aoeCountCacheAt = nil, 0
local function GetAOECount()
    if LiuyueChrono:IsForceSingle() then return 0 end  -- 单体输出键（09-29）：计数恒0
    local now = GetTime()
    if aoeCountCache and (now - aoeCountCacheAt) < 0.1 then return aoeCountCache end
    local count = 0
    for u in pairs(APL.activePlates) do
        if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
            if CheckInteractDistance(u, 3) then
                if not APL:IsAOEIgnoredUnit(u) then
                    count = count + 1
                end
            end
        end
    end
    aoeCountCache, aoeCountCacheAt = count, now
    return count
end

-- 目标是否在近战位（≤10码含10，冰锥能吹到 boss）：CheckInteractDistance(3)=8码快速命中；
-- 8~10码带本服 UnitPosition 读不到敌方坐标(target 恒 nil)，改用 IsItemInRange(10码物品)精确补判——
-- 借鉴 RangeDisplay/LibRangeCheck：物品射程查询不需背包持有，返回真值即目标在该物品射程(10码)内。
-- 2026-10-23 用户令：8码→10码(被放大 boss 基尔加丹站8码内会被击飞)；2026-10-26 实测坐实物品判据可用。
local MELEE_RANGE_ITEM = 9606  -- 树人缪塞克容器(LibRangeCheck HarmItems[10]，DBC射程=10码)；备用 17626/17689/10699
-- 近战位判定（码数可配，默认 10）
--   【11-03 条件化兜底】原来只有「8码交互 + 10码物品」两路，本服 UnitPosition 对敌方恒 nil，
--   单路失败整条 false → 超大模型（站脚下中心距离 12~15 码）永远判不到近战位。
--   现在：多方法兜底 + 码数上限由调用方给（BossStrats[enc].nearYards 或默认 10）。
--   ★必须条件化：只对已知超大模型把上限提到 15，否则中等模型 10~15 码的真远程会被误判成近战位。
local function IsShortRange(yards)
    if not UnitExists("target") then return false end
    local want = tonumber(yards) or 10
    local U = LiuyueChrono.Util
    if U and U.WithinYards then
        return U.WithinYards("target", want, S.ConeOfCold and GetSpellInfo(S.ConeOfCold))
    end
    if CheckInteractDistance("target", 3) then return true end
    if IsItemInRange and not (InCombatLockdown and InCombatLockdown())
        and (select(2, pcall(IsItemInRange, MELEE_RANGE_ITEM, "target")) == true) then return true end
    return false
end

-- ============================================================
-- 模块状态
-- ============================================================
local combatStartTime = nil   -- 战斗计时（PM 用）
local deepFreezeLatch = false -- 深度冻结「已推荐」闩锁：推荐DF时置位、急速冷却放出时清除（09-03：推荐≠施放，急速冷却另需 deepFreezeCD>0 确认DF真进CD才重置）
-- 单体/双目标的一次垫箭完成后，保持该瞬发的推荐，直到实际进冷却。
local coneLatch, novaLatch = false, false
local icyVeinsOpened, veinsReadyAt = false, nil
local racialID, racialOfferAt, heroSeen
local openerBase, lastBoltAt, lastBoltGUID
local lastFrostSig = ""       -- 【诊断日志 10-21】深结/霜火决策日志限流签名：离散状态(near/casting/fingers/aoe/预判)变化才记一行，防每帧刷屏
local lastCastingForPad, frostboltPadCount, conePadCount = false, 0, 0
local lastFrostCast, lastFrostCastAt
local boltStartGUID,boltCast,mirrorOffer,mirrorCastAt
local unitBoltCount = 0  -- 战斗日志计数不可用时，仍以本机施法成功事件补计。

-- ============================================================
-- 战斗结束施法统计（2026-11-03）：与 WCL 的 Casts 页对账用
--   冰锥/冰环到底放了几次，仅在排查模式下输出。
--   计数来自 CastWatch:PlayerCastCount（CLEU 玩家施法成功，精确）。
-- ============================================================
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("ENCOUNTER_START")
    f:RegisterEvent("ENCOUNTER_END")
    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:RegisterEvent("PLAYER_REGEN_ENABLED")
    f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    f:RegisterEvent("UNIT_SPELLCAST_START")
    f:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
    f:RegisterEvent("UNIT_SPELLCAST_FAILED")
    local fightStart = 0
    local baseCone, baseNova, baseBolt = 0, 0, 0
    f:SetScript("OnEvent", function(_, event, unit, castID, spell)
        if event=="UNIT_SPELLCAST_START" then
            if unit=="player" then
                lastBoltAt=nil
                boltStartGUID,boltCast=nil,nil
                if spell==S.Frostbolt then boltStartGUID,boltCast=UnitGUID("target"),castID end
            end
            return
        elseif event=="UNIT_SPELLCAST_INTERRUPTED" or event=="UNIT_SPELLCAST_FAILED" then
            if unit=="player" and spell==S.Frostbolt and castID==boltCast then
                boltStartGUID,boltCast,lastBoltAt=nil,nil,nil
            end
            return
        end
        if event=="UNIT_SPELLCAST_SUCCEEDED" then
            if unit=="player" and spell==S.MirrorImage then mirrorCastAt=GetTime() end
            if unit=="player" and (spell==S.Frostbolt or spell==S.DeepFreeze or spell==S.Frostfire
                or spell==S.ConeOfCold or spell==S.FrostNova or spell==S.IceLance) then
                lastFrostCast,lastFrostCastAt=spell,GetTime()
            end
            if unit=="player" and spell==S.Frostbolt then
                unitBoltCount=unitBoltCount+1
                lastBoltAt=GetTime()
                lastBoltGUID=(castID==boltCast and boltStartGUID) or UnitGUID("target")
                boltStartGUID,boltCast=nil,nil
            end
            return
        end
        if event=="PLAYER_REGEN_ENABLED" then
            combatStartTime,openerBase,lastBoltAt,racialOfferAt,heroSeen=nil,nil,nil,nil,nil
            veinsReadyAt=nil
            icyVeinsOpened,deepFreezeLatch,coneLatch,novaLatch=false,false,false,false
            conePadCount,lastCastingForPad,frostboltPadCount=0,false,0
            lastFrostCast,lastFrostCastAt=nil,nil
            mirrorOffer,mirrorCastAt,boltStartGUID,boltCast=nil,nil,nil,nil
            unitBoltCount=0
            local fv=FrostVariant()
            if fv then fv:ResetCombat() end
            return
        end
        local CW = LiuyueChrono.CastWatch
        if not (CW and CW.PlayerCastCount) then return end
        if event == "ENCOUNTER_START" or event == "PLAYER_REGEN_DISABLED" then
            fightStart = GetTime()
            baseCone = CW:PlayerCastCount(S.ConeOfCold) or 0
            baseNova = CW:PlayerCastCount(S.FrostNova) or 0
            baseBolt = CW:PlayerCastCount(S.Frostbolt) or 0
            return
        end
        if not LiuyueChrono:IsVerbose() then return end
        local cCone = (CW:PlayerCastCount(S.ConeOfCold) or 0) - baseCone
        local cNova = (CW:PlayerCastCount(S.FrostNova) or 0) - baseNova
        local cBolt = (CW:PlayerCastCount(S.Frostbolt) or 0) - baseBolt
        if cBolt <= 0 and cCone <= 0 and cNova <= 0 then return end   -- 本场没放法术（非冰法/没进战）
        local dur = fightStart > 0 and (GetTime() - fightStart) or 0
        LiuyueChrono:Print(string.format(
            "|cff00adf0【本场施法】|r 时长 %.0fs　寒冰箭 %d　|cff66ccff冰锥 %d|r　|cff66ccff冰环 %d|r　（可与 WCL Casts 页对账）",
            dur, cBolt, cCone, cNova))
    end)
end

-- ============================================================
-- 输出循环
-- ============================================================
-- ============================================================
-- 状态导出（2026-11-03）：给 /lyc frost 用，纯读取、不参与判定
-- ============================================================
local function FrostNear()
    local bs = LiuyueChrono.BossStrats
    local st = bs and bs.GetStrategy and bs:GetStrategy(CS:UnitNameCached("target") or "", LiuyueChrono.currentEncounterID or 0)
    return IsShortRange(tonumber(st and st.nearYards) or tonumber(LiuyueChrono:GetSpecConfig("nearYards")) or 10)
end

function LiuyueChrono.FrostState()
    local win, gcd = Util.CastWindow(), CS:GetSpellCD(S.GCD)
    local fingers, fingerSeconds = GetFingersOfFrostInfo()
    local dfCD = FrostCD(S.DeepFreeze, gcd)
    local skills = LiuyueChrono.RotationSkills
    if skills and skills.Allowed and not skills.Allowed("frost_mage",S.DeepFreeze) then dfCD=999 end
    local coneCD = FrostCD(S.ConeOfCold, gcd)
    local novaCD = FrostCD(S.FrostNova, gcd)
    local heroBuff = HeroDuration()
    local effFBCT = GetFrostboltCastTime()
    local fv = FrostVariant()
    local moroesSnow = heroBuff~=0 and fv and APL:IsBossFight() and fv:MoroesSnow()
    local wave = fv and (fv:VariantKey()=="melee" or moroesSnow) and fv:Nearby()
    local rangedPack=not wave and LiuyueChrono.FrostResolveVariant()=="ranged" and LiuyueChrono._frostVariant and LiuyueChrono._frostVariant:RangedPack()
    local aoeCount = LiuyueChrono:IsForceSingle() and 0 or wave and wave.n or rangedPack and rangedPack.n or GetAOECount()
    local pair = wave and aoeCount==2 and wave.pair
    local coneCastGate = (aoeCount >= 3) or pair or
        (heroBuff == 0 and effFBCT > (aoeCount == 2 and 1.2 or 1.4))
    local moving = (type(IsPlayerMoving) == "function" and IsPlayerMoving()) or ((GetUnitSpeed and GetUnitSpeed("player") or 0)>0)
    local aux = LiuyueChrono.AuxManager
    return {
        fingers = fingers, fingerSeconds = fingerSeconds, brainSeconds = GetFireballProcDuration(),
        boltPads = fingers>0 and frostboltPadCount or 0,
        lastCast = lastFrostCastAt and GetTime()-lastFrostCastAt<=4 and Util.SpellName(lastFrostCast) or nil,
        dfCD = dfCD,
        coneCD = coneCD,
        novaCD = novaCD,
        win = win,
        heroBuff = heroBuff,
        moroesSnow = moroesSnow and not wave.unsafe and not moving and BlizzardReady(),
        effFBCT = effFBCT,
        aoeCount = aoeCount,
        coneCastGate = coneCastGate,
        conePad = conePadCount,
        coneLatch = coneLatch,
        novaLatch = novaLatch,
        meleeWeaveOK = aoeCount>=3 or fingers==0 or (fingers==1 and dfCD>win),
        useCone = LiuyueChrono:GetSpecConfig("useConeOfCold"),
        finish = aux and aux.BossFinish and aux:BossFinish(),
        fast = aoeCount>=3 or (aoeCount>=2 and moving),
        isMeleeIce = (ResolveFrostVariant() ~= "ranged"),
        useFrostNova = LiuyueChrono:GetSpecConfig("useFrostNova"),
        packSafe = not (wave and wave.unsafe or rangedPack and rangedPack.unsafe), packStable = not wave or wave.stable,
        pair = pair,
        near = FrostNear(),
    }
end

-- 只有近战冰首轮短等。继续正常读箭，从成功施放计数，不依赖读条帧数。
local function HoldFirstVeins(elapsed, duration, remaining, short, dense, aligned, bolts)
    if short or elapsed>=9 or duration<=45 or (remaining and remaining>0 and remaining<=40) then return false end
    if dense and (bolts>=2 or elapsed>=4) then return false end
    return bolts<5 and not (aligned and (bolts>=3 or elapsed>=5))
end

local function RacialMode()
    if not LiuyueChrono:GetSpecConfig("autoBurst") or LiuyueChrono:GetConfig("auxRacial")==false then return end
    local cfg=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.racial
    local mode=cfg and cfg.mode
    if mode=="off" then return end
    if mode=="cd" or LiuyueChrono:GetConfig("auxRacialMode")=="cd" then return "cd" end
    return mode or "smart"
end

-- 卡 CD 尊重玩家选择。智能狂暴让过嗜血，允许叠在第二段冰脉尾部。
-- 未使用的推荐短暂退让，后续仍能重试。战斗药水仅由 PotionManager 调度。
local function RacialAction(mode, combatTime, win, hero, veins, proc, ct, finish, remaining, autoVeins)
    if not mode or not racialID then return end
    local cd=CS:GetSpellCD(racialID) or 999
    if cd>win then racialOfferAt=nil;return end
    local troll=racialID==S.RacialBerserk
    if mode~="cd" and not finish then
        if troll then
            local risk=remaining and remaining>=180 and remaining<190
            if not risk and (hero~=0 or (veins~=0 and ct<1.1)) then return end
            if not risk and not heroSeen and (combatTime<8 or
                (veins~=0 and combatTime<20) or (proc==0 and combatTime<30)) then return end
        elseif veins==0 and (autoVeins or (proc==0 and hero==0 and combatTime<10)) then
            if mode=="burst" or combatTime<30 then return end
        end
    end
    local now=GetTime()
    if not racialOfferAt or now-racialOfferAt>=4 then racialOfferAt=now end
    if now-racialOfferAt<0.75 then return troll and S.RacialBurst or S.OtherRacial end
end

local function BombReady(id)
    return (GetItemCount(id,false,false) or 0)>0 and CS.GetBagItemCD and (CS:GetBagItemCD(id) or 999)<=0
        and (not IsUsableItem or IsUsableItem(id))
end

local function CanPairBomb()
    return LiuyueChrono:IsBombsEnabled() and LiuyueChrono:GetSpecConfig("gloveBombPlacement")~="off"
        and APL:IsTargetBossUnit() and not (LiuyueChrono.AuxManager and LiuyueChrono.AuxManager.BombSceneHold
        and LiuyueChrono.AuxManager:BombSceneHold())
end

local function MeleeAction(id, burst, wave)
    if not burst or not wave or wave.unsafe or wave.n<1 or not CanPairBomb() then return id end
    -- 自定义宏优先，不能让工程变体替换玩家的施法内容。
    local custom=LiuyueChrono:GetSpecConfig("skillMacroOverrides")
    local old=LiuyueChrono:GetSpecConfig("macroOverrides")
    if (custom and custom[id]) or (old and old[id]) then return id end
    local cone=id==S.ConeOfCold
    if BombReady(42641) then return cone and S.ConeHeat or S.NovaHeat end
    if BombReady(41119) then return cone and S.ConeSaron or S.NovaSaron end
    return id
end

-- 阈值为零的老配置也关闭自动青玉。手动编辑的宏由通用覆盖逻辑保留。
local function ManaGemThreshold()
    return tonumber(LiuyueChrono:GetSpecConfig("manaGemThreshold")) or 60
end

local function AutoManaGem()
    return LiuyueChrono:GetSpecConfig("autoManaGem")~=false and ManaGemThreshold()>0
end

local function FrostboltWithGem(manaPercent)
    if manaPercent<ManaGemThreshold() and LiuyueChrono:GetSpecConfig("autoManaGem")~=false
        and (GetItemCount(S.ManaSapphire,false,false) or 0)>0 then
        return S.FrostboltGemMacro
    end
    return S.Frostbolt
end

local function GetNextSpell()
    local frostbolt = LearnedFrostSpell(S.Frostbolt)
    if not frostbolt then
        if LearnedFrostSpell(133) and UnitCanAttack("player", "target") and not UnitIsDead("target") then return 133 end
        return nil
    end
    local FV = FrostVariant()      -- 变体数据层（近战冰/远程冰能力位）
    local GCD = CS:GetSpellCD(S.GCD)
    local CastWindow = Util.CastWindow()
    local inCombat = UnitAffectingCombat("player")
    local isBoss = APL:IsBossFight()
    local manaPercent = Util.ManaPercent()
    local targetHPPercent = APL:GetHPPercent("target")
    local channel=UnitChannelInfo("player")

    -- 唤醒引导期间一律不推荐，防止读条被打断（脱战/战斗内通用）
    -- 【11-14 诊断】这里 return nil → 按钮会显示「自动攻击」，很容易被误认为"插件卡了"。
    --   现在每次进入引导只写一条日志，排查时能立刻看到不是循环死了。
    local evocationName = Util.SpellName(S.Evocation)
    if evocationName and channel == evocationName then
        if LiuyueChrono.DebugLog and not LiuyueChrono._frostEvoLogged then
            LiuyueChrono._frostEvoLogged = true
            LiuyueChrono:DebugLog("FROST", "唤醒引导中 → 不推荐技能（按钮显示自动攻击属正常）")
        end
        return nil
    end
    if LiuyueChrono._frostEvoLogged then
        LiuyueChrono._frostEvoLogged = false
    end

    if channel then return nil end

    -- 技能 CD
    local deepFreezeCD = FrostCD(S.DeepFreeze, GCD)
    local coneCD = FrostCD(S.ConeOfCold, GCD)
    local novaCD = FrostCD(S.FrostNova, GCD)
    local icyVeinsCD = FrostCD(S.IcyVeins, GCD)
    local coldSnapCD = FrostCD(S.ColdSnap, GCD)
    local waterEleCD = FrostCD(S.SummonWaterEl, GCD)
    local mirrorImageCD = FrostCD(S.MirrorImage, GCD)
    -- 战斗计时（脱战重置，含闩锁）
    if inCombat and not combatStartTime then
        combatStartTime = GetTime()
    elseif not inCombat then
        combatStartTime = nil
        deepFreezeLatch = false
        coneLatch = false  -- 【10-27】脱战重置冰锥闩锁(参deepFreezeLatch)
        novaLatch = false  -- 【10-27】脱战重置冰环闩锁(补上次遗漏，参coneLatch；虽靠novaCD>CastWindow自解锁，脱战仍清一致性)
        icyVeinsOpened,veinsReadyAt = false,nil
        conePadCount, lastCastingForPad, frostboltPadCount = 0, false, 0
        if FV then FV:ResetCombat() end
        openerBase,lastBoltAt,racialOfferAt,heroSeen=nil,nil,nil,nil
        mirrorOffer,mirrorCastAt=nil,nil
    end
    local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0
    local CW = LiuyueChrono.CastWatch
    local fbEventCount = CW and CW.PlayerCastCount and CW:PlayerCastCount(frostbolt) or nil
    -- 两路事件可能到达顺序不同，不相加；战斗日志缺失时仍认可本机施法成功。
    if unitBoltCount>0 then fbEventCount=math.max(unitBoltCount,fbEventCount or 0) end
    if inCombat and fbEventCount and (not openerBase or fbEventCount<openerBase) then openerBase=fbEventCount end

    -- Buff
    local fingers, fingerSeconds = GetFingersOfFrostInfo()
    local fireballProc = GetFireballProcDuration()
    local trinketProc = GetTrinketProcRemain()
    local heroBuff = HeroDuration()
    local moltenArmorBuff = GetMyBuff(B.MoltenArmor)
    if LiuyueChrono.Preparation and LiuyueChrono.Preparation:OtherArmor(false) then moltenArmorBuff=math.huge end
    -- 【11-01·用户拍板】加智力/做宝石改玩家手动，不再自动推荐（原 arcaneBuff 四buff查询一并删除省每帧扫描）
    local icyVeinsBuff = GetMyBuff(B.IcyVeins)
    local frostboltCT = GetFrostboltCastTime()

    -- ====== 脱战：战前检查 ======
    if not inCombat then
        -- 【11-01·用户拍板】造宝石/补智力改玩家手动，原两条脱战推荐已删除（战斗中吃现有青玉的宏不受影响）
        -- 召唤水元素
        if not UnitExists("pet") and waterEleCD <= CastWindow and fingers < 2 then
            return S.SummonWaterEl
        end
        -- 补熔岩护甲
        if moltenArmorBuff < 300 and LearnedFrostSpell(S.MoltenArmor) then
            return S.MoltenArmor
        end
        -- 唤醒（蓝量低于阈值回蓝）
        local evocationThreshold = LiuyueChrono:GetSpecConfig("evocationThreshold") or 30
        if manaPercent < evocationThreshold and LearnedFrostSpell(S.Evocation)
            and FrostCD(S.Evocation, GCD) <= CastWindow then
            return S.Evocation
        end
        -- 战前偷药（PM 统一调度）
        if PM then
            local prePot = PM:CheckPreCombatPotion({
                potionType = LiuyueChrono:GetConfig("preCombatPotion"),
                inCombat = false,
                EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
            })
            if prePot then return prePot end
        end
        -- 预读寒冰箭：检查全部完成后推荐，倒数时机由玩家自己把握；
        -- 读条中返回 nil（释放链路支持空推荐，不重复刷屏）
        if Util.CastingRemain() > 0 then
            return nil
        end
        return S.Frostbolt
    end

    -- ====== 战斗中 ======

    -- 蓝量见底用唤醒回蓝（引导期间由顶部守卫保护不推荐任何技能）
    local evocationCombatThreshold = LiuyueChrono:GetSpecConfig("evocationCombatThreshold") or 10
    if evocationCombatThreshold > 0 and manaPercent <= evocationCombatThreshold
        and LearnedFrostSpell(S.Evocation) and FrostCD(S.Evocation, GCD) <= CastWindow then
        return S.Evocation
    end

    -- 开场按战前估时决定冰脉节奏，收尾依赖首领剩余时间与血量。
    local fightDur = (FE and FE:GetPredictedFightDuration() or 0)
    if fightDur <= 0 then fightDur = LiuyueChrono:GetConfig("manualBossTime") or 999 end
    local aux = LiuyueChrono.AuxManager
    local deathDump, remaining = false, nil
    if aux and aux.BossFinish and isBoss then deathDump, remaining = aux:BossFinish() end
    local lowBoss = remaining ~= nil and targetHPPercent > 0 and targetHPPercent < 15
    local isMeleeIce = ResolveFrostVariant() ~= "ranged"
    local moroesSnow = heroBuff~=0 and isBoss and FV and FV:MoroesSnow()
    local wave = FV and (isMeleeIce or moroesSnow) and FV:Nearby()
    if wave and wave.snowOffer and GetTime()-wave.snowOffer<2 and SpellIsTargeting and SpellIsTargeting() then
        return -761
    end
    local rangedPack=not wave and LiuyueChrono.FrostResolveVariant()=="ranged" and LiuyueChrono._frostVariant and LiuyueChrono._frostVariant:RangedPack()
    local aoeCount = LiuyueChrono:IsForceSingle() and 0 or wave and wave.n or rangedPack and rangedPack.n or GetAOECount()
    local dense = isMeleeIce and aoeCount >= 3 and not (wave and wave.unsafe)
    local pair = wave and aoeCount == 2 and wave.pair and not wave.unsafe
    local near = FrostNear()
    local gate=LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    local canBurst = not (LiuyueChrono.MageMechanics and LiuyueChrono.MageMechanics.hold)
        and isBoss and Util.SceneBurstOK() and (not gate or gate:AllowedOnTarget())
    -- 嗜血期间每次引导结束直接续雪，不等吹环冷却、聚怪计时或常规暴风雪重试间隔。
    -- 读条和引导由客户端保护，走位时暂留吹环。未学、禁用或缺蓝时回到常规循环。
    local moving = (IsPlayerMoving and IsPlayerMoving()) or (GetUnitSpeed and GetUnitSpeed("player") or 0)>0
    if heroBuff~=0 then heroSeen=true end
    -- 镜像和急冷合并宏共用同一许可。只认本人当前嗜血/英勇，疲劳不触发。
    if mirrorImageCD>CastWindow then mirrorOffer=nil end
    local function mirrorReady(hold)
        if not canBurst or not inCombat or not LiuyueChrono:GetSpecConfig("autoMirror")
            or LiuyueChrono:GetSpecConfig("enableAutoBurst")==false or not APL:IsTargetBossUnit()
            or (wave and wave.unsafe) or (rangedPack and rangedPack.unsafe)
            or mirrorImageCD>CastWindow or not LearnedFrostSpell(S.MirrorImage)
            or (IsUsableSpell and IsUsableSpell(S.MirrorImage)==false)
            or (LiuyueChrono.RotationSkills and LiuyueChrono.RotationSkills.Allowed
                and not LiuyueChrono.RotationSkills.Allowed("frost_mage",S.MirrorImage)) then return false end
        -- 收尾已交深结，双层且没有瞬发可接时，不必为下一轮碎冰错过镜像。
        local finishPair=(deathDump or lowBoss) and fingers>=2 and deepFreezeCD>CastWindow
        if (fingers>0 and not finishPair) or fireballProc~=0 or (GCD or 0)>CastWindow
            or Util.CastingRemain()>CastWindow then return false end
        local timing=tonumber(LiuyueChrono:GetSpecConfig("mirrorTiming")) or 1
        if timing~=3 and heroBuff==0 and not deathDump and not lowBoss then
            if hold or (timing==2 and not heroSeen and combatTime<10) then return false end
            if trinketProc==0 and icyVeinsBuff==0 and not (timing==2 and combatTime>=10) then return false end
        end
        local now=GetTime()
        if mirrorCastAt and now-mirrorCastAt<2 then return false end
        if not mirrorOffer or now-mirrorOffer>=4 then mirrorOffer=now end
        return now-mirrorOffer<=.75
    end
    local snowWindow = moroesSnow and not wave.unsafe and BlizzardReady()
    if snowWindow and not moving and not (SpellIsTargeting and SpellIsTargeting()) then
        -- 暴风雪占用输出技能的优先级。保留原有装备开关，只在引导之间检查非公共冷却动作。
        if canBurst and aux then
            local seat = aux.CheckGloves and aux:CheckGloves()
            if not seat and aux.CheckEquipment then
                seat = aux:CheckEquipment("frost_mage",true,deathDump,remaining)
            end
            if seat then return seat end
        end
        if mirrorReady(false) then return S.MirrorImage end
        return S.Blizzard
    end
    local useCone = not snowWindow and LiuyueChrono:GetSpecConfig("useConeOfCold") and not (wave and wave.unsafe)
    local useFrostNova = not snowWindow and LiuyueChrono:GetSpecConfig("useFrostNova") and not (wave and wave.unsafe)
    if rangedPack then
        local permit=not rangedPack.unsafe and not LiuyueChrono:IsForceSingle()
        useCone=useCone and permit and rangedPack.cone
        useFrostNova=useFrostNova and permit and rangedPack.ring
    end
    local coneReady = useCone and (rangedPack or near) and coneCD <= CastWindow and LearnedFrostSpell(S.ConeOfCold)
    if coneReady and IsUsableSpell and not IsUsableSpell(coneReady) then coneReady=false end
    local novaAvailable = useFrostNova and (rangedPack or near or dense or pair) and novaCD <= CastWindow
        and LearnedFrostSpell(S.FrostNova)
    if novaAvailable and IsUsableSpell and not IsUsableSpell(novaAvailable) then novaAvailable=false end
    local novaReady = novaAvailable and (not wave or wave.stable)
    local autoIcyVeins = LiuyueChrono:GetSpecConfig("autoIcyVeins")
    local skills = LiuyueChrono.RotationSkills
    if skills and skills.Allowed then
        if not skills.Allowed("frost_mage",S.DeepFreeze) then deepFreezeCD = 999 end
        if not skills.Allowed("frost_mage",S.Frostfire) then fireballProc = 0 end
    end
    if icyVeinsBuff~=0 then icyVeinsOpened=true end
    local castLeft = Util.CastingRemain()
    local casting = castLeft>0
    local reading = false
    if casting then
        local name,_,_,_,_,_,_,_,id = UnitCastingInfo("player")
        reading = (id==frostbolt or (name~=nil and name==Util.SpellName(frostbolt)))
            and (not boltStartGUID or boltStartGUID==UnitGUID("target"))
    end
    local recent = not casting and lastFrostCast==S.Frostbolt and lastBoltAt
        and GetTime()-lastBoltAt<=math.min(.35,math.max(.12,CastWindow)) and lastBoltGUID==UnitGUID("target")
    local fast = dense or (isMeleeIce and (pair or aoeCount>=2) and moving)
    if fireballProc~=0 and not LearnedFrostSpell(S.Frostfire) then fireballProc=0 end
    local fbProcActive = fireballProc~=0
    local fbUrgent = fbProcActive and fireballProc>0 and fireballProc<=math.max(castLeft,GCD or 0)+frostboltCT+0.1
    local last, rescue = false, false
    if FV then
        last,rescue,frostboltPadCount = FV:ShatterWindow(fingers,fingerSeconds,fbEventCount or unitBoltCount,reading,
            castLeft,recent,moving,frostboltCT,GCD,CastWindow)
    else
        last,rescue = fingers==1 and (reading or recent), fingers>0 and moving
    end
    -- 急速段可提前排深结，但必须确实正在读同目标的下一发寒冰箭。
    local highHasteDF = frostboltCT<DF_RELAX_CAST_CT and fingers==1 and reading and frostboltPadCount>=1
    local coneCastGate = dense or pair or (heroBuff==0 and frostboltCT>(aoeCount==2 and 1.2 or 1.4))
    local hasteWeave = not coneCastGate and wave and wave.weave and near and aoeCount==1
        and isBoss and APL:IsTargetBossUnit() and frostboltCT>=1
        and LiuyueChrono:GetSpecConfig("hasteWeave")~=false
    local coneReadyForPad = isMeleeIce and not dense and (coneCastGate or hasteWeave) and (coneReady or novaReady)
    if not coneReadyForPad then conePadCount,coneLatch,novaLatch=0,false,false end
    if (coneCD>CastWindow and coneLatch) or (novaCD>CastWindow and novaLatch) then
        conePadCount=0
        if FV then FV:CountPads(false,nil,false,false,0) end
    end
    if coneCD>CastWindow then coneLatch=false end
    if novaCD>CastWindow then novaLatch=false end
    if FV and isMeleeIce then
        conePadCount=FV:CountPads(coneReadyForPad,fbEventCount,reading,reading and not lastCastingForPad,conePadCount)
    end
    lastCastingForPad=reading

    -- 先认领本次可以兑现的碎冰瞬发，再让急冷镜像、冰脉、饰品和消耗品选择下一次机会。
    -- 三目标沿用聚怪爆发，只有可用的深结和快过期的霜火优先于吹风、冰环。
    if fingers>0 and deepFreezeCD<=CastWindow and (deathDump or aoeCount>=2 or last or highHasteDF or rescue) then
        deepFreezeLatch=true
        return S.DeepFreeze
    end
    if fbProcActive and (fbUrgent or deathDump or (not dense and (last or rescue or moving or (fingers==0 and recent)))) then
        return S.Frostfire
    end
    if not dense and (last or rescue) then
        if isMeleeIce then
            -- 移动或寒冰指即将消失时不再要求额外垫箭，仍须通过距离、控怪、技能开关检查。
            if coneCastGate or rescue then
                if coneReady then
                    coneLatch=true
                    return MeleeAction(S.ConeOfCold,canBurst,wave)
                end
                if novaReady then
                    novaLatch=true
                    return MeleeAction(S.FrostNova,canBurst,wave)
                end
            end
        elseif not fbProcActive and (rescue or frostboltCT>=1.2)
            and LiuyueChrono:GetSpecConfig("useIceLance")~=false
            and FrostCD(S.IceLance,GCD)<=CastWindow
            and (not skills or not skills.Allowed or skills.Allowed("frost_mage",S.IceLance))
            and not (Util.WithinYardsStrict and Util.WithinYardsStrict("target",15)) then
            return S.IceLance
        end
    end
    -- 单体先完成两箭和瞬发；没有可接瞬发时照常推进，群攻和收尾不等。
    local shatterBusy=not fast and aoeCount<2 and fingers>0 and not moving and not deathDump
        and (fbProcActive or deepFreezeCD<=CastWindow)
    if shatterBusy and not last and not rescue then return frostbolt end
    -- 冰法自行检查手套，保持原冷却计划，避免通用装备入口抢先返回。
    if canBurst and aux and aux.CheckGloves then
        local seat=aux:CheckGloves()
        if seat then return seat end
    end

    -- 急速冷却重置后，从上一段冰脉结束时起最多再等六秒；转火或关闭爆发时不累计。
    if isMeleeIce and icyVeinsOpened and autoIcyVeins and canBurst and icyVeinsBuff==0 and icyVeinsCD<=CastWindow then
        veinsReadyAt=veinsReadyAt or GetTime()
    else
        veinsReadyAt=nil
    end
    local holdFirst = isMeleeIce and autoIcyVeins and canBurst and not icyVeinsOpened and icyVeinsCD<=CastWindow
        and HoldFirstVeins(combatTime,fightDur,remaining,deathDump or lowBoss,dense,
            heroBuff~=0 or trinketProc~=0,(fbEventCount or 0)-(openerBase or 0))
    if autoIcyVeins and canBurst and not holdFirst and icyVeinsCD <= CastWindow
        and (icyVeinsBuff == 0 or (deathDump and icyVeinsBuff > 0 and icyVeinsBuff < 1))
        and not (near and fingers > 0 and deepFreezeCD <= CastWindow) then
        local trinketAligned = trinketProc ~= 0 or heroBuff ~= 0 or dense
        local shortFight = fightDur <= 80                             -- ②短战斗：双冰脉不等SP
        local longOpenerDouble = fightDur > 180 and combatTime <= 30  -- ③长战斗起手双冰脉窗口(含急速冷却重置的血脉2)
        if (not icyVeinsOpened) or shortFight or longOpenerDouble or deathDump or trinketAligned
            or combatTime > 180 or lowBoss or (veinsReadyAt and GetTime()-veinsReadyAt>=6) then
            return S.IcyVeinsBurstMacro
        end
    end
    -- 不在冰脉宏里强绑装备。卡 CD 模式独立于冰脉开关，智能可跟多目标、冰脉和触发增益。
    if canBurst and aux and aux.CheckEquipment
        and not (fingers > 0 and deepFreezeCD <= CastWindow)
        and not (fireballProc > 0 and fireballProc <= frostboltCT) then
        local trinketWindow
        if holdFirst then trinketWindow=false
        elseif isMeleeIce and icyVeinsBuff~=0 then trinketWindow=true end
        local seat = aux:CheckEquipment("frost_mage", icyVeinsBuff ~= 0 or trinketProc ~= 0
            or heroBuff ~= 0 or dense or pair, deathDump, remaining, nil, trinketWindow)
        if seat then return seat end
    end

    -- 战斗中药水：PM 状态机，窗口锚定冰冷血脉（参数名沿用 PM 通用接口，
    -- ShadowDance* 语义映射为冰冷血脉；饰品CD=0 表示饰品正在触发）
    if PM and canBurst then
        local trollBuff = racialID==S.RacialBerserk and GetMyBuff(S.RacialBerserk) or 0
        local combatPotion = PM:CheckCombatPotion({
            potionType = LiuyueChrono:GetConfig("combatPotion"),
            inBossFight = isBoss,
            combatTime = combatTime,
            ShadowDanceCD = icyVeinsCD,
            ShadowDanceDur = icyVeinsBuff,
            ShadowDanceAllowed = autoIcyVeins and not holdFirst,
            bfSync = trollBuff~=0, BladeFlurryDur = trollBuff,
            TrinketCD = (trinketProc > 0 or trinketProc == -1) and 0 or 999,
            TrinketDur = trinketProc,
            HpPct = targetHPPercent,
            CastWindow = CastWindow,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
            EstExecuteTime = 999,  -- 法师无斩杀期，层级0/3斩杀窗口不适用
        })
        if combatPotion then return combatPotion end
    end
    -- 仅在开场已有可用群伤时短等。未知/禁用的深结不等同于“刚交过”。
    local autoColdSnap = LiuyueChrono:GetSpecConfig("autoColdSnap")
    local dfSpent = deepFreezeCD > CastWindow and deepFreezeCD < 999 and (deepFreezeLatch or deepFreezeCD > 15)
    local veinsSpent = icyVeinsCD > CastWindow and icyVeinsCD < 999
    local waveSpent = dense and useCone and useFrostNova and coneCD > CastWindow and coneCD < 999
        and novaCD > CastWindow and novaCD < 999
    local normalReset = veinsSpent and (dfSpent or (deepFreezeCD == 999 and waveSpent))
    local finishReset = deathDump and (dfSpent or waveSpent or
        (autoIcyVeins and veinsSpent and icyVeinsBuff == 0))
    if autoColdSnap and canBurst and fingers==0 and not fbProcActive and coldSnapCD <= CastWindow and (normalReset or finishReset)
        and not (FV and FV:WaitForWave(not deathDump and dense and wave.resetWave and combatTime <= 25
            and (coneReady or novaAvailable))) then
        deepFreezeLatch = false
        if mirrorReady(holdFirst) then return S.ColdSnapMirrorMacro end
        return S.ColdSnap
    end

    if mirrorReady(holdFirst) then return S.MirrorImage end

    -- 有效首领窗口内，按种族和玩家配置单独安排。
    if canBurst and targetHPPercent>0 and racialID and (fingers~=1 or deathDump)
        and not (fingers>0 and deepFreezeCD<=CastWindow)
        and not (fireballProc>0 and fireballProc<=frostboltCT) then
        local race=RacialAction(RacialMode(),combatTime,CastWindow,heroBuff,icyVeinsBuff,trinketProc,
            frostboltCT,deathDump or lowBoss,remaining,autoIcyVeins)
        if race then return race end
    end
    local manualAOE = LiuyueChrono:IsManualAOE()
    if LiuyueChrono.DebugLog and LiuyueChrono.debugMode then
        local sig = string.format("%d/%d/%d/%s/%s/%s/%s/%s",aoeCount,fingers,frostboltPadCount,
            tostring(fbProcActive),tostring(not not coneReady),tostring(not not novaReady),
            tostring(not not (wave and wave.unsafe)),tostring(not not deathDump))
        if sig~=lastFrostSig then
            lastFrostSig=sig
            LiuyueChrono:DebugLog("FROST","目标/寒冰指/成功箭/脑冻结/吹风/冰环/控怪/收尾 %s",sig)
        end
    end
    -- 3–4 目标在当前读条结束时接瞬发，5+ 直接用下一次可施法机会。
    -- 不强制停读。冰锥须有近身朝向目标，冰环只看身周，二者独立检查。
    if fast and (aoeCount>=5 or castLeft<=CastWindow) then
        if coneReady then return MeleeAction(S.ConeOfCold,canBurst,wave) end
        if novaReady then return MeleeAction(S.FrostNova,canBurst,wave) end
    end
    -- 无寒冰指时仍直接用瞬发霜火。带寒冰指时由上面的共享窗口决定。
    if fbProcActive and (fingers==0 or last or rescue or moving) then return S.Frostfire end
    if hasteWeave and fingers==0 and not fbProcActive and deepFreezeCD>1.5 and not moving
        and ((reading and castLeft<=CastWindow) or (not casting and recent)) then
        coneCastGate=true
    end
    if isMeleeIce and not dense and coneCastGate and fingers==0 and (not casting or reading) then
        if coneReady and (coneLatch or conePadCount>=2) then
            coneLatch=true
            return MeleeAction(S.ConeOfCold,canBurst,wave)
        end
        local reserveNova = deepFreezeCD<=CastWindow and aoeCount<2
        if novaReady and not reserveNova and (novaLatch or conePadCount>=2) then
            novaLatch=true
            return MeleeAction(S.FrostNova,canBurst,wave)
        end
    end
    -- 聚怪短窗内不抢开一整轮暴风雪，保留已有读条。
    if manualAOE and dense and novaAvailable and not novaReady and not coneReady and not casting then
        return -761  -- 惰性席位，防止被法系兜底改成一整发寒冰箭
    end
    local smartSnow = not manualAOE and dense and wave and wave.snow and isBoss and not moving
        and LiuyueChrono:GetSpecConfig("smartBlizzard")~=false
        and (not useCone or coneCD>=2) and (not useFrostNova or novaCD>=2)
        and not (fingers>0 and deepFreezeCD<2) and fireballProc==0
        and not (remaining and remaining>0 and remaining<3)
        and castLeft<=CastWindow
    if rangedPack and not manualAOE and not LiuyueChrono:IsForceSingle() and rangedPack.snow and aoeCount>=3
        and not coneReady and not novaReady and not fbProcActive and castLeft<=CastWindow
        and not (remaining and remaining>0 and remaining<3)
        and LiuyueChrono:GetSpecConfig("smartAOE")~=false and LiuyueChrono:GetSpecConfig("smartBlizzard")~=false then
        smartSnow=true
    end
    if (manualAOE or smartSnow) and not moving and not (wave and wave.unsafe or rangedPack and rangedPack.snowUnsafe)
        and not (SpellIsTargeting and SpellIsTargeting())
        and not (deepFreezeCD <= CastWindow and fingers > 0)
        and not (fast and (coneReady or novaAvailable))
        and BlizzardReady() and (manualAOE or FV:OfferSnow()) then return S.Blizzard end
    if not isMeleeIce and aoeCount >= 2 then
        if coneReady then return S.ConeOfCold end
        if novaReady then return S.FrostNova end
    end

    -- 仅在没有最后一层寒冰指要消耗时补护甲。
    if moltenArmorBuff == 0 and LearnedFrostSpell(S.MoltenArmor) and fingers ~= 1 then
        return S.MoltenArmor
    end

    -- ⑧ 兜底寒冰箭（炸弹合流 · 2026-11-14 用户方案）
    --   炸弹可用时改用「炸弹+寒冰箭」合并宏：炸弹放得出来就顺手丢，放不出来
    --   （[@cursor] 无效 / 超距 / CD / 背包没货）也照样读寒冰箭，不会空转等熔断。
    --   这里自己判「开关 + 首领目标 + 背包有萨隆邪铁 + 不在 CD + 不在场景停推窗」，
    --   **不看 10 码距离**（合并宏在远处只是炸弹失败，寒冰箭照读，不会有任何损失）。
    -- 即将吹环时预留炸弹，其他时段保留萨隆邪铁炸弹随寒冰箭的回退。
    local saveBomb = isMeleeIce and wave and wave.n>0 and (dense or pair or coneCastGate or hasteWeave)
        and ((useCone and coneCD<=1.5) or (useFrostNova and novaCD<=1.5))
    local comboOK = canBurst and not saveBomb and not (wave and wave.unsafe)
        and CanPairBomb() and BombReady(41119)
    if comboOK then
        -- 低蓝且包里有青玉 → 用带青玉的变体（不丢回蓝）
        local gemSeat = FrostboltWithGem(manaPercent)
        if gemSeat == S.FrostboltGemMacro then return S.BombComboGem end
        return S.BombCombo
    end
    return FrostboltWithGem(manaPercent)
end

-- ============================================================
-- 碎冰法专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local FROST_MAGE_ACTIONS = {
    -- 主打技能宏挂 /petattack：每次施放同步命令水元素攻击玩家目标，
    -- 旧版水元素无攻击指令常打别的目标（08-26 用户反馈）
    {133, "macro", "/cast 火球术"},
    {42842, "macro", "#showtooltip 寒冰箭\n/startattack\n/cast 寒冰箭\n/petattack\n/cqs"},
    {42914, "macro", "/startattack\n/cast 冰枪术\n/petattack"},
    {44572, "macro", "/startattack\n/cast 深度冻结"},
    {47610, "macro", "/startattack\n/cast 霜火之箭\n/petattack"},
    {12472, "macro", "/startattack\n/cast 冰冷血脉"},
    {43046, "macro", "/startattack\n/cast 熔岩护甲"},
    {42917, "macro", "/startattack\n/cast 冰霜新星"},
    {42931, "macro", "/startattack\n/cast 冰锥术"},
    {42940, "macro", "/startattack\n/cast [@cursor,nochanneling] 暴风雪"},
    {11958, "macro", "/startattack\n/cast 急速冷却"},
    {12051, "macro", "/startattack\n/cast 唤醒"},
    {31687, "macro", "/startattack\n/cast 召唤水元素"},
    {42995, "macro", "/startattack\n/cast 奥术智慧"},
    {55342, "macro", "/startattack\n/cast 镜像"},
    {42985, "macro", "/startattack\n/cast 制造法力宝石"},
    {-7108, "macro", "/startattack\n/use 13"},
    {-7109, "macro", "/startattack\n/use 14"},
    {S.RacialBurst, "macro", "/cast 狂暴(种族特长)"},
    {S.OtherRacial, "macro", "#showtooltip"},
    {-12472, "macro", "#showtooltip 冰冷血脉\n/cast 冰冷血脉\n/use 法力青玉"},
    {S.ConeHeat, "macro", "/startattack\n/use [combat] 通用热力工程炸药\n/cast 冰锥术"},
    {S.ConeSaron, "macro", "/startattack\n/use [@cursor,combat] 萨隆邪铁炸弹\n/cast 冰锥术"},
    {S.NovaHeat, "macro", "/startattack\n/use [combat] 通用热力工程炸药\n/cast 冰霜新星"},
    {S.NovaSaron, "macro", "/startattack\n/use [@cursor,combat] 萨隆邪铁炸弹\n/cast 冰霜新星"},
    {-11958, "macro", "#showtooltip 镜像\n/startattack\n/cast 镜像\n/cast 急速冷却"},
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
    {-221, "macro", "/startattack\n/use 不灭药水"},
    {-222, "macro", "/startattack\n/use 狂野魔精药水"},
    {-33312, "macro", "#showtooltip 寒冰箭\n/startattack\n/use 法力青玉\n/cast 寒冰箭\n/petattack\n/cqs"},
    -- 【11-14 用户方案】炸弹 + 寒冰箭合并席位：炸弹能放就顺手丢，放不出来也照样读寒冰箭，
    --   避免"推荐炸弹 → 按了没反应 → 等熔断/停推"造成的 1~2 秒发呆（嗜血期尤其亏）。
    {-33400, "macro", "#showtooltip 寒冰箭\n/startattack\n/use [@cursor] 萨隆邪铁炸弹\n/cast 寒冰箭\n/cqs"},
    -- 低蓝变体：炸弹 + 寒冰箭 + 法力青玉（物品不占 GCD，顺带回蓝）
    {-33401, "macro", "#showtooltip 寒冰箭\n/startattack\n/use [@cursor] 萨隆邪铁炸弹\n/use 法力青玉\n/cast 寒冰箭\n/cqs"},
    -- 【11-14 用户方案】药水 + 寒冰箭合并席位：喝得下去就喝，喝不下去（CD/以喝过/没带）
    --   也照样读寒冰箭，不会因为"推荐药水按了没反应"发呆。
    {-33402, "macro", "#showtooltip 寒冰箭\n/startattack\n/use 速度药水\n/cast 寒冰箭\n/cqs"},
    {-33403, "macro", "#showtooltip 寒冰箭\n/startattack\n/use 狂野魔法药水\n/cast 寒冰箭\n/cqs"},
    {-33404, "macro", "#showtooltip 寒冰箭\n/startattack\n/use 不灭药水\n/cast 寒冰箭\n/cqs"},
    {-33405, "macro", "#showtooltip 寒冰箭\n/startattack\n/use 狂野魔精药水\n/cast 寒冰箭\n/cqs"},
}

-- ============================================================
-- 可编辑宏（暮火式特色，2026-10-26 双轨改造轨道①）：
--   · FROST_EDITABLE_MACROS：声明可在设置页编辑的爆发/填充席位（seat + UI 标签）。
--   · FROST_DEFAULT_MACROS：各可编辑席位的内置默认模板快照（供编辑器占位与「恢复默认」比对；
--     字符串为值拷贝，不随 action[3] 被用户覆盖而变动）。
--   · 填充宏不自动携带种族技或消耗品。冰脉可带手套，炸弹由循环按距离选用。
--   · ApplyFrostMacroChange：改配置后统一「重生默认 → 叠加用户覆盖 → 请求重注入」，供开关/编辑器复用。
-- 由调用方触发 RequestMacroReinject 重注入安全侧（战内锁死→脱战 PLAYER_REGEN_ENABLED 补建）。
-- ============================================================
local FROST_EDITABLE_MACROS = {
    { seat = 42842,  label = "寒冰箭填充" },
    { seat = -33312, label = "寒冰箭+法力青玉" },
    { seat = -12472, label = "冰冷血脉爆发" },
    { seat = -300,   label = "种族爆发" },
}
-- 与全职业技能检查使用同一份种族和已学技能数据。额外的宏只放当前种族的技能。
local frostRacialNames = {Orc="血性狂怒", Human="狮心", Dwarf="石像形态", BloodElf="奥术洪流"}
local function RefreshFrostRacial()
    local race=UnitRace and select(2,UnitRace("player"))
    local skills=LiuyueChrono.RotationSkills
    local name=frostRacialNames[race]
    racialID=nil
    if race=="Troll" then
        racialID=LearnedFrostSpell(S.RacialBerserk)
    elseif name and skills and skills.LearnedRacial then
        racialID=skills.LearnedRacial(name)
    end
    if racialID and name then return "/cast "..name end
    return "#showtooltip"
end
LiuyueChrono.ResetFrostRacialCache = RefreshFrostRacial

-- 老编辑器会要求玩家保留模板里的种族特长行。只过滤这些原始生成行，保留自定义内容和存档。
local function NormalizeFrostAction(action)
    local id=action[1]
    if id~=S.Frostbolt and id~=S.FrostboltGemMacro and id~=S.IcyVeinsBurstMacro then return action end
    local text=action[3]
    if type(text)~="string" or not text:find("(种族特长)",1,true) then return action end
    local kept={}
    for line in text:gmatch("[^\r\n]+") do
        local name=line:match("^%s*/cast%s+(.+)%(种族特长%)%s*$")
        if name~="狂暴" and name~="血性狂怒" and name~="狮心" and name~="石像形态" and name~="奥术洪流" then
            kept[#kept+1]=line
        end
    end
    return {id,"macro",table.concat(kept,"\n"),action[4]}
end

local FROST_DEFAULT_MACROS = {}
-- -300（种族爆发）默认模板为席位表内静态文本，不受放置开关影响：加载期捕获一次（此时尚无用户覆盖）
for _, action in ipairs(FROST_MAGE_ACTIONS) do
    if action[1] == -300 then FROST_DEFAULT_MACROS[-300] = action[3] end
end

local PLACEMENT_VALID = { filler = true, burst = true, both = true, off = true }
local function RebuildFrostMageGloveMacro()
    local placement = LiuyueChrono:GetSpecConfig("gloveBombPlacement")
    if not PLACEMENT_VALID[placement] then placement = "burst" end
    local gloveOn = (LiuyueChrono:GetSpecConfig("useGloves") ~= false)
    local inBurst = placement=="burst" or placement=="both"
    local burstInsert = inBurst and gloveOn and "\n/use [combat] 10" or ""
    local fillerPrefix = "#showtooltip 寒冰箭"
    local otherRacial = RefreshFrostRacial()
    local mFiller = fillerPrefix .. "\n/startattack\n/cast 寒冰箭\n/petattack\n/cqs"
    local gem = AutoManaGem() and "\n/use 法力青玉" or ""
    local mGem = fillerPrefix .. "\n/startattack" .. gem .. "\n/cast 寒冰箭\n/petattack\n/cqs"
    local mBombGem = fillerPrefix .. "\n/startattack\n/use [@cursor] 萨隆邪铁炸弹" .. gem .. "\n/cast 寒冰箭\n/cqs"

    local mBurst = "#showtooltip 冰冷血脉\n/cast 冰冷血脉" .. burstInsert .. gem
    -- 刷新默认快照（编辑器占位/恢复默认比对）+ 写回席位表（-300 回退到静态默认，使恢复默认生效）
    -- 【11-16】宏体字节自检：>255 客户端会整条拒绝执行（表现为按钮卡住）
    if LiuyueChrono.DebugLog then
        local function blen(t) return #t end
        if blen(mFiller) > 255 or blen(mBurst) > 255 then
            LiuyueChrono:DebugLog("FROST-MACRO", "宏体超限 filler=%d burst=%d（上限255）",
                blen(mFiller), blen(mBurst))
        end
    end
    FROST_DEFAULT_MACROS[42842]  = mFiller
    FROST_DEFAULT_MACROS[-33312] = mGem
    FROST_DEFAULT_MACROS[-12472] = mBurst
    for _, action in ipairs(FROST_MAGE_ACTIONS) do
        if action[1] == 42842 then
            action[3] = mFiller
        elseif action[1] == -33312 then
            action[3] = mGem
        elseif action[1] == S.BombComboGem then
            action[3] = mBombGem
        elseif action[1] == -12472 then
            action[3] = mBurst
        elseif action[1] == S.OtherRacial then
            action[3] = otherRacial
        elseif action[1] == -300 and FROST_DEFAULT_MACROS[-300] then
            action[3] = FROST_DEFAULT_MACROS[-300]
        end
    end
end
LiuyueChrono.RebuildFrostMageGloveMacro = RebuildFrostMageGloveMacro
RebuildFrostMageGloveMacro()

-- 改配置后统一收尾：重生默认宏 → 叠加用户自定义覆盖 → 请求重注入安全侧（脱战即时/战内置 pending）
local function ApplyFrostMacroChange()
    -- 带炸弹的宏还会生成禁爆发副本。整表重建才能同时更新这些副本，战斗内由按钮模块延迟执行。
    local button = LiuyueChrono.RotationButton
    if button and button.OnSpecChanged then
        button.OnSpecChanged(nil,"frost_mage")
        return
    end
    RebuildFrostMageGloveMacro()
    if LiuyueChrono.ApplyMacroOverrides then LiuyueChrono:ApplyMacroOverrides("frost_mage") end
    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.RequestMacroReinject then
        LiuyueChrono.RotationButton.RequestMacroReinject()
    end
end

-- ============================================================
-- 注册
-- ============================================================
local frostSkillCards = {
    {id=S.Frostbolt, name="寒冰箭", macro=S.Frostbolt},
    {id=S.IceLance, name="冰枪术", key="useIceLance"},
    {id=S.DeepFreeze, name="深度冻结"},
    {id=S.Frostfire, name="霜火之箭"},
    {id=S.Blizzard, name="暴风雪"},
    {id=S.ConeOfCold, name="冰锥术", key="useConeOfCold"},
    {id=S.FrostNova, name="冰霜新星", key="useFrostNova"},
    {id=S.SummonWaterEl, name="水元素"},
    {id=S.IcyVeins, name="冰冷血脉", key="autoIcyVeins", macro=S.IcyVeinsBurstMacro, utility=true},
    {id=S.ColdSnap, name="急速冷却", key="autoColdSnap", utility=true},
    {id=S.MirrorImage, name="镜像", key="autoMirror", utility=true},
    {id=S.Evocation, name="唤醒", utility=true},
    {name="种族爆发", key="autoBurst", macro=S.RacialBurst, utility=true},
    {id=S.Frostbolt, name="寒冰箭＋青玉", macro=S.FrostboltGemMacro, utility=true},
    {id=54758, name="工程手套", key="useGloves", utility=true, item=true},
    {id=56350, name="炸弹", key="useBombs", utility=true, item=true},
}

LiuyueChrono:RegisterRotation("frost_mage", {
    meta = {
        -- 09-14 tab 从 2 修正为 3（接入折磨火/火法时发现的既有错位）：
        -- WLK 法师天赋页签为奥术1/火焰2/冰霜3，深度冻结是冰霜系 51 点天赋，本就该是 3。
        -- tab 在本项目是双重语义：① TalentCheck 主路径 KnowsTalent 只拿它做分组计数键
        -- （tabCount[tab] → bestTab → classSpecMap[class][bestTab]），填 2 也能自洽工作；
        -- ② 兜底路径 DetectByTalentNameScan 会拿它当真页签去 GetTalentInfo(tab, i) 扫天赋名，
        -- 填 2 就是去火焰系树里找「深度冻结」——永远找不到，等于冰法的天赋名扫描兜底一直失效。
        -- 改成 3 同时解决两件事：修好自身兜底扫描，并腾出 tab=2 给火法
        -- （Registry.Rebuild 的 classSpecMap[class][tab]=specKey 是单值覆盖，
        --   两个法师专精共用 tab=2 会让后注册者顶掉先注册者的自动识别）。
        class = "MAGE", tab = 3, order = 1, label = "碎冰法",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 深度冻结(51点天赋)
            { tab = 3, spellID = 44572, name = "深度冻结" },
            -- 近战冰特征：强化冰锥术
            { tab = 3, spellID = 12490, name = "强化冰锥术", frostMeleeMark = true },
            -- 远程冰特征：长枪法师（自定义天赋）
            { tab = 3, spellID = 1284602, name = "长枪法师", frostRangedMark = true },
        },
    },
    ActionEntries = FROST_MAGE_ACTIONS,
    name = "小六月（法师-碎冰）",
    -- 通用可编辑宏接入（轨道①）：RebuildMacros 按 gloveBombPlacement/useGloves 重生默认宏文本；
    -- EditableMacros 声明可在设置页编辑的爆发/填充席位；GetDefaultMacroText 供编辑器占位/恢复默认比对。
    NormalizeAction = NormalizeFrostAction,
    RebuildMacros = RebuildFrostMageGloveMacro,
    EditableMacros = FROST_EDITABLE_MACROS,
    SkillCards = frostSkillCards,
    LearnedSkill = LearnedFrostSpell,
    GetDefaultMacroText = function(seat) return FROST_DEFAULT_MACROS[seat] end,

    GetDefaultConfig = function()
        return {
            autoIcyVeins = true,
            autoColdSnap = true,
            autoMirror = true,
            mirrorTiming = 1,
            autoBurst = true,
            useFrostNova = true,
            smartBlizzard = true,
            hasteWeave = true,
            useIceLance = true,
            frostVariantForce = "auto",
            useConeOfCold = true,            -- 【2026-11-06】冰锥术（吹风）总开关

            useGloves = true,
            useBombs = true,                 -- 【2026-11-05】自动炸弹总开关（快捷设置可点）
            gloveBombPlacement = "burst",    -- 手套/炸弹放置：burst(默认，随冰冷血脉宏=首领战) / filler / both / off
            macroOverrides = {},             -- 用户自定义宏：{ [seatId]=文本 }（仅 EditableMacros 席位）
            evocationThreshold = 30,
            evocationCombatThreshold = 10,
            autoManaGem = true,
            manaGemThreshold = 60,
        }
    end,

    GetOptions = function()
        local opts = {
            frostMageHeader = {
                type = "header",
                name = "【碎冰法专精设置】",
                order = 1,
            },
            smartBlizzard = {
                type = "toggle", order = 9.1, name = "智能暴风雪",
                desc = "莫罗斯嗜血或英勇期间，近战冰和远程冰连续下暴风雪，结束后恢复正常优先级。远程冰识别40码内至少三个聚集的交战目标，避开被控单位。常规群攻时，近战冰在莫罗斯、玛瑟里顿、夜之魇和邪蹄战中等至少三个有效目标聚稳，先吹风、冰环再下雪。社区版仅提示，请自行选择落点施法。",
                get = function() return LiuyueChrono:GetSpecConfig("smartBlizzard") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartBlizzard", v) end,
            },
            hasteWeave = {
                type = "toggle", order = 9.2, name = "P7 高急速单体穿插",
                desc = "格鲁尔、虚空幽龙、玛克扎尔王子和黯血王子近身单体时，允许在两发寒冰箭后补吹风或冰环。优先深结和瞬发霜火。关闭后保留原有急速限制。",
                get = function() return LiuyueChrono:GetSpecConfig("hasteWeave") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("hasteWeave", v) end,
            },
            autoIcyVeins = {
                type = "toggle",
                name = "自动冰冷血脉",
                desc = "近战冰首轮边读寒冰箭边等饰品触发、嗜血或聚怪，最多等 9 秒。短战提前，尽量让主动饰品和镜像跟上冰脉。后续按触发和剩余战斗时间安排。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoIcyVeins") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoIcyVeins", v) end,
            },
            autoColdSnap = {
                type = "toggle",
                name = "自动急速冷却",
                desc = "深度冻结交出、且冰冷血脉已用过进 CD 后自动开急速冷却（急速冷却连血脉一起重置，血脉没用过就放会浪费一轮），重置深度冻结供下一次寒冰指窗口先用",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoColdSnap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoColdSnap", v) end,
            },
            mirrorTiming = {
                type="select", values={"智能","优先嗜血","卡冷却"}, name="镜像时机", order=4.1,
                desc="智能跟随实际嗜血、英勇、冰脉或饰品触发，临近击杀保底。优先嗜血最多等开场 10 秒。卡冷却仍遵守镜像与爆发开关。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("mirrorTiming")) or 1 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("mirrorTiming",v) end,
            },
            autoMirror = {
                type = "toggle",
                name = "自动镜像",
                desc = "仅对首领本体使用，避开碎冰连招和引导。关闭后急速冷却也不附带镜像。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoMirror") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoMirror", v) end,
            },
            autoBurst = {
                type = "toggle",
                name = "自动种族爆发",
                desc = "只在首领窗口推荐已学种族技能。巨魔狂暴优先避开嗜血，其他种族配合冰脉。尊重通用种族开关与卡 CD 设置，药水独立判断。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            evocationThreshold = {
                type = "range",
                name = "唤醒蓝量阈值（脱战）",
                desc = "脱战且蓝量低于该百分比时推荐唤醒回蓝（设为0则不推荐）",
                min = 0, max = 80, step = 5,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("evocationThreshold") or 30 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("evocationThreshold", v) end,
            },
            evocationCombatThreshold = {
                type = "range",
                name = "唤醒蓝量阈值（战斗）",
                desc = "战斗中蓝量低于该百分比时推荐唤醒回蓝（设为0则不推荐）；唤醒引导期间不推荐任何技能，防止打断",
                min = 0, max = 50, step = 5,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("evocationCombatThreshold") or 10 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("evocationCombatThreshold", v) end,
            },
            autoManaGem = {
                type = "toggle", name = "自动法力青玉", order = 7.8,
                desc = "控制默认的冰脉、寒冰箭和炸弹联动宏。关闭保留蓝量设置。自定义宏按编辑内容执行，战斗中改动的宏脱战后生效。",
                get = AutoManaGem,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("autoManaGem",v==true)
                    if v and ManaGemThreshold()<=0 then
                        LiuyueChrono:SetSpecConfig("manaGemThreshold",60)
                    end
                    ApplyFrostMacroChange()
                end,
            },
            manaGemThreshold = {
                type = "range", name = "法力青玉蓝量阈值", order = 8,
                desc = "自动青玉开启时，低于此蓝量才随寒冰箭使用。冰脉可直接使用。设为 0 会同时关闭两种用法，重新开启时默认恢复为 60%。",
                min = 0, max = 100, step = 5,
                get = ManaGemThreshold,
                set = function(_, v)
                    local before=AutoManaGem()
                    LiuyueChrono:SetSpecConfig("manaGemThreshold",v)
                    if AutoManaGem()~=before then ApplyFrostMacroChange() end
                end,
            },
            useConeOfCold = {
                type = "toggle",
                name = "自动冰锥术（吹风）",
                desc = "勾选＝按当前打法自动吹风（近战冰：单体 2+1，近身三目标起优先吹风；远程冰：≥2 目标才吹）。\n"
                    .. "取消＝循环完全不推冰锥，由你自己手动吹——适合怕吹风把怪吹散/打断聚怪时。默认开。",
                order = 8.5,
                get = function() return LiuyueChrono:GetSpecConfig("useConeOfCold") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useConeOfCold", v) end,
            },
            frostVariantForce = {
            type = "select",
            name = "冰法变体",
            desc = "自动＝按天赋判断近战冰/远程冰；也可强制指定，避免天赋检测抖动导致两种打法互相影响。\n"
                .. "近战冰：2+1 垫箭、站近战位用冰锥、永远不打冰枪\n"
                .. "远程冰先接深结和瞬发霜火，再考虑远距离冰枪",
            order = 6.4,
            width = "normal",
            values = {
                auto = "自动检测（默认）",
                melee = "强制近战冰",
                ranged = "强制远程冰",
                __order = { "auto", "melee", "ranged" },
            },
            get = function() return LiuyueChrono:GetSpecConfig("frostVariantForce") or "auto" end,
            set = function(_, v) LiuyueChrono:SetSpecConfig("frostVariantForce", v) end,
        },
        useIceLance = {
            type = "toggle",
            name = "冰枪",
            desc = "远程冰在 15 码外用冰枪接最后一层寒冰指。深结和瞬发霜火优先。寒冰箭读条短于 1.2 秒时仅在移动或寒冰指即将消失时用冰枪。近战冰不打冰枪。",
            order = 6.5,
            get = function() return LiuyueChrono:GetSpecConfig("useIceLance") ~= false end,
            set = function(_, v) LiuyueChrono:SetSpecConfig("useIceLance", v) end,
        },
        useFrostNova = {
                type = "toggle",
                name = "自动冰霜新星（冰环）",
                desc = "近战冰单体按 2+1 补位，三目标起独立判断身周聚怪。远程冰仅在近身多目标使用。关闭后全程手动。",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("useFrostNova") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useFrostNova", v) end,
            },
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "允许通用辅助逻辑使用工程手套。选择冰脉绑定时也会加入冰冷血脉宏。战斗中修改宏绑定会在脱战后生效。",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("useGloves") ~= false end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("useGloves", v)
                    ApplyFrostMacroChange()
                    return true
                end,
            },
            useBombs = {
                type = "toggle",
                name = "自动炸弹",
                desc = "近战冰优先随吹风、冰环使用热力炸药或鼠标位置的萨隆邪铁炸弹。其他时候可随寒冰箭投掷萨隆邪铁炸弹。受首领和场景限制，保留自定义吹环宏。",
                order = 10.6,
                get = function() return LiuyueChrono:GetSpecConfig("useBombs") ~= false end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("useBombs", v)
                    ApplyFrostMacroChange()
                end,
            },
            gloveBombPlacement = {
                type = "select",
                name = "手套/炸弹放置",
                desc = "工程手套可随爆发宏使用。炸弹由循环单独配合吹风、冰环或寒冰箭。选择关闭可禁用这两类宏绑定。",
                values = { filler = "仅绑定炸弹", burst = "冰脉手套和炸弹（默认）", off = "关闭宏绑定" },
                order = 11,
                get = function()
                    local value=LiuyueChrono:GetSpecConfig("gloveBombPlacement")
                    if value=="off" or value=="filler" then return value end
                    return "burst" -- 兼容旧版 both
                end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("gloveBombPlacement", v)
                    ApplyFrostMacroChange()
                end,
            },
            editableMacrosHeader = {
                type = "header",
                name = "【可编辑宏（爆发/填充）】",
                order = 20,
            },
            editableMacrosHint = {
                type = "description",
                name = "直接编辑下列爆发/填充宏的文本（WoW 宏体上限 255 字符，改完点编辑框右侧按钮提交）。\n"
                    .. "战斗中修改将于脱战后自动生效；文本与内置默认一致时视为未自定义；点「恢复默认」还原内置模板。",
                order = 20.5,
                width = "full",
            },
        }
        -- 每个可编辑席位：多行编辑框 + 恢复默认按钮（席位 ID 可能为负，键名加前缀区分）
        local ord = 21
        for _, e in ipairs(FROST_EDITABLE_MACROS) do
            local seat = e.seat
            local label = e.label
            opts["em_" .. seat] = {
                type = "input",
                multiline = 6,
                width = "full",
                name = label .. "（席位 " .. seat .. "）",
                desc = "自定义「" .. label .. "」宏文本。清空并保存＝恢复默认。上限 255 字符。",
                order = ord,
                get = function()
                    local ov = LiuyueChrono:GetSpecConfig("macroOverrides")
                    if type(ov) == "table" and type(ov[seat]) == "string" then
                        return ov[seat]
                    end
                    return FROST_DEFAULT_MACROS[seat] or ""
                end,
                set = function(_, v)
                    local sanitized, why = LiuyueChrono.ValidateEditableMacro(v)
                    local ov = LiuyueChrono:GetSpecConfig("macroOverrides")
                    if type(ov) ~= "table" then ov = {} end
                    if not sanitized then
                        if why ~= "empty" then
                            LiuyueChrono:Print("|cFFFF0000[可编辑宏] " .. label .. "：" .. why .. "|r")
                            return false, why
                        end
                        ov[seat] = nil
                    elseif sanitized == (FROST_DEFAULT_MACROS[seat] or "") then
                        ov[seat] = nil   -- 与默认一致 → 不存覆盖
                    else
                        ov[seat] = sanitized
                    end
                    LiuyueChrono:SetSpecConfig("macroOverrides", ov)
                    ApplyFrostMacroChange()
                end,
            }
            ord = ord + 1
            opts["emr_" .. seat] = {
                type = "execute",
                name = "恢复默认：" .. label,
                desc = "清除「" .. label .. "」的自定义文本，还原为内置默认模板（随后受「手套/炸弹放置」开关重新生成）。",
                order = ord,
                func = function()
                    local ov = LiuyueChrono:GetSpecConfig("macroOverrides")
                    if type(ov) == "table" then
                        ov[seat] = nil
                        LiuyueChrono:SetSpecConfig("macroOverrides", ov)
                    end
                    ApplyFrostMacroChange()
                end,
            }
            ord = ord + 1
        end
        return opts
    end,

    GetNextSpell = GetNextSpell,
})
