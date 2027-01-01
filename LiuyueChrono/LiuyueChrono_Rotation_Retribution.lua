-- ============================================================
-- 惩戒骑输出循环
-- 圣印切换/审判双 CD 保险/祈求圣光引导的综合优先级决策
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
local SpellId = {
    SealCommand    = 20375,  -- 命令圣印
    -- 【2026-10-30 圣印补全】公正/光明/正义/智慧四印加入固定可选（选哪个打哪个、绝不自动切），与防骑/UI面板三系一致
    SealJustice    = 20164,  -- 公正圣印
    SealLight      = 20165,  -- 光明圣印
    SealRighteous  = 20154,  -- 正义圣印
    SealWisdom     = 20166,  -- 智慧圣印（攻击回蓝）
    DivinePlea     = 54428,  -- 神圣恳求
    Judgement      = 20186,  -- 智慧审判（实测：53408 等级放不出来，
                             -- Boss 身上实际 debuff 为 20186，用其施放）
    JudgementLight = 20271,  -- 圣光审判（智能切换用：队友已盖智慧审判时补圣光，
                             -- 口径用 rank1 ID）
    JudgementJustice = 53407, -- 公正审判（用户游戏内 tooltip 实测施放 ID；IconID 236258，10 秒 CD）
    JudgementCD    = 53408,  -- 审判冷却查询 ID：实测 GetSpellCooldown(20186) 恒返
                             -- 0,0，而 53408/20271 能查到真实 8 秒 CD
    HammerOfWrath  = 48806,  -- 愤怒之锤
    CrusaderStrike = 35395,  -- 十字军打击
    DivineStorm    = 53385,  -- 神圣风暴
    Consecration   = 48819,  -- 奉献
    Exorcism       = 48801,  -- 驱邪术
    AvengingWrath  = 31884,  -- 复仇之怒
    Salvation      = 1038,   -- 拯救之手（真实 ID，仅用于 CD 查询与已放 buff 判定）
    SalvationMacro = -1038,  -- 拯救之手自施宏席位：友善技能，spell 席位默认对敌方目标
                             -- 释放会被客户端拒绝（2026-08-19 用户实测放不出），
                             -- 改宏 /cast [@player] 强制对自己释放
    DivinePrayer   = 1298728,-- 祈求圣光
    HolyWrath      = 48817,  -- 神圣愤怒
    AutoAttack     = 6603,
    ArtOfWar       = 59578,  -- 圣光出鞘
    GCD            = 61304,
    -- 爆发宏占位（负 ID 宏席位，见 RETRIBUTION_ACTIONS；原 9999998 无席位映射，
    -- 导致查索引失败兜底成 /startattack）
    BurstMacro     = -310,
    -- v6.02 吸纳：光环掌握/取消嫁祸/工程炸弹 席位 + buff 探针
    AuraMastery    = 31821,  -- 光环掌握（祈求引导中 justiceSt>=3 时插）
    CancelMacro    = -311,   -- 取消嫁祸诀窍/邪恶狂热宏席位
    BigBomb        = -42641, -- 通用热力工程炸药（打目标）
    SmallBomb      = -41119, -- 萨隆邪铁炸弹（[@player] 打脚下）
    UnholyFrenzy   = 49016,  -- 邪恶狂热（被强塞，需取消）
    Tricks         = 57933,  -- 嫁祸诀窍（被贼嫁祸，需取消）
    HolyStr        = 67371,  -- 骁勇圣契触发 buff（圣印舞计时用）
    IdolBrave      = 47661,  -- 骁勇圣契（圣印舞门槛，圣物槽18）
}

local AuraId = {
    Justice        = 1299090, -- 正义
    SanctifiedWrath = 1298723,-- 裁决之锤 buff
    BurdenOfLight  = 1299086, -- 光明之负 debuff
    ArtOfWar       = 59578,
    Piety          = 1298725, -- 虔诚
    Forbearance    = 25771,   -- 自律 debuff
    JudgeLightBuf  = 20185,   -- 圣光审判效果（目标身上，含队友放的）
    JudgeWisdomBuf = 20186,   -- 智慧审判效果（目标身上，含队友放的）
}

-- 阵营差异化（复仇/腐蚀圣印）
local faction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
if faction == "Horde" then
    SpellId.SealVengeance = 348704  -- 腐蚀圣印
    AuraId.SealVengeance = 348704
    AuraId.DebuffVengeance = 53742
else
    SpellId.SealVengeance = 31801   -- 复仇圣印
    AuraId.SealVengeance = 31801
    AuraId.DebuffVengeance = 31803
end

-- ============================================================
-- 每 boss 场景规则表（吸纳五月 v6.02，键=encounterID）
-- 取 LiuyueChrono.currentEncounterID（DataCollector 进战设/脱战清）
-- 749 科隆加恩 / 756 尤格萨隆 不在 SealTwList → 自动关闭圣印舞（v6.02 改动）
-- ============================================================
local ENC = {
    noFirstPrayer  = {[791]=true,[724]=true,[747]=true,[756]=true},             -- 不做首次爆发祈求
    noFollowPrayer = {[629]=true,[754]=true,[756]=true},                        -- 不做后续祈求
    deadPrayer     = {[727]=true,[728]=true,[1192]=true,[748]=true,[749]=true}, -- 即使将死也强制祈求
    noDeadWings    = {[629]=true,[637]=true,[789]=true,[791]=true,[724]=true,[727]=true,[728]=true,[1192]=true,[748]=true,[749]=true,[753]=true,[754]=true}, -- 将死不甩翅膀
    SealTwList     = {[633]=true,[637]=true,[645]=true,[629]=true,[1191]=true,[1193]=true,[728]=true,[729]=true,[747]=true,[750]=true,[754]=true}, -- 允许圣印舞
    WclList        = {[637]=true},                                              -- 非DamageFirst时只在此boss舞
    addBoss        = {[645]=3,[1192]=2,[1191]=10,[728]=5,[729]=4},             -- 扔炸弹的AOE阈值
}

-- ============================================================
-- 平砍计时（简化版）
-- ============================================================
local SwingTimers = { player = nil }
-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local FirstBurst = true
local lastBombRec, lastPack = -math.huge, -math.huge
local combatStartTime, wingsReadyAt, wingsCastAt
local sawRomeo, flightMark, flightAt
-- P7 只识别本场可打的单位。计数不切目标，也不依赖当前目标有姓名板。
local bossNames = {
    [649]="莫加尔大王", [650]="屠龙者格鲁尔", [651]="玛瑟里顿", [652]="猎手阿图门",
    [653]="莫罗斯", [654]="贞节圣女", [655]="歌剧院", [656]="馆长",
    [657]="特雷斯坦·邪蹄", [658]="埃兰之影", [659]="虚空幽龙", [661]="玛克扎尔王子",
    [662]="夜之魇", [3762]="特里斯·黯血王子",
}
local groups = {
    [649]="盲眼先知 克洛什·火拳 召唤者沃尔姆 疯狂的基戈尔 野蛮的魔能猎犬",
    [651]="地狱火导魔者 深渊燃魔", [652]="午夜",
    [653]="吉拉·拜瑞巴克女伯爵 卡翠欧娜·沃宁迪女伯爵 克里斯宾·费伦斯伯爵 拉弗·德鲁格尔男爵 杜萝希·米尔斯迪普女伯爵 罗宾·达尼斯伯爵",
    [655]="罗密欧 朱丽叶 多萝茜 胆小的狮子 稻草人 铁皮人 托托 巫婆 大灰狼",
    [656]="星界光芒", [657]="基尔里克 恶魔小鬼 恶魔之链", [658]="被召唤的元素",
    [662]="无法安息的骷髅",
}
local byName={["格鲁尔"]=650,["Prince Tenris Mirkblood"]=3762}
for id,name in pairs(bossNames) do
    byName[name]=id
    if groups[id] then
        local group={[name]=true}
        for unit in groups[id]:gmatch("%S+") do group[unit]=true end
        groups[id]=group
    end
end
local function encounter(name)
    local id=LiuyueChrono.currentEncounterID or 0
    if id>=100000 then id=id-100000 end
    if id==0 then
        id=byName[name]
        if not id and groups[655][name] and GetInstanceInfo and select(8, GetInstanceInfo())==532 then id=655 end
    end
    if not bossNames[id] or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return end
    local off=LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[bossNames[id]] or off[name]) then return end
    return id
end

local near={seen={},at=-1}
local control = {
    [118]=true,[12824]=true,[12825]=true,[12826]=true,[28271]=true,[28272]=true,
    [9484]=true,[9485]=true,[10955]=true,[3355]=true,[14308]=true,[14309]=true,
    [6770]=true,[2070]=true,[11297]=true,[51724]=true,[51514]=true,[20066]=true,
    [710]=true,[18647]=true,[2094]=true,[2637]=true,[18657]=true,[18658]=true,
}
local function inspect(u,rec)
    if not UnitExists(u) then return end
    local guid=UnitGUID(u)
    if not guid or near.seen[guid] or UnitIsDead(u) or not UnitCanAttack("player",u) then return end
    if not CheckInteractDistance(u,3) and IsSpellInRange(near.attack,u)~=1 then return end
    near.seen[guid]=true
    if guid~=near.guid and not UnitAffectingCombat(u) then near.unsafe=true; return end
    if UnitDebuff then
        for i=1,40 do
            local aura,_,_,_,_,_,_,_,_,id,oldID=UnitDebuff(u,i)
            if not aura then break end
            if control[id] or control[oldID] then near.unsafe=true; return end
        end
    end
    local name=UnitName(u)
    if not groups[near.id][name] or APL:IsAOEIgnoredUnit(u) then return end
    if not rec and near.en and near.en.IsBlacklisted and near.en:IsBlacklisted(u) then return end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.CountsForAoe and not policy:CountsForAoe(name) then return end
    near.count=near.count+1
    if guid==near.guid then near.valid=true end
    if name=="无法安息的骷髅" then near.bones=near.bones+1 end
end
local function around(id)
    if not groups[id] then return 1,false,0 end
    local now,guid=GetTime(),UnitGUID("target")
    if now-near.at>=0.1 or near.guid~=guid or near.id~=id then
        near.at,near.guid,near.id=now,guid,id
        near.count,near.bones,near.unsafe,near.valid=0,0,false,false
        near.attack=Util.SpellName(SpellId.CrusaderStrike) or "十字军打击"
        for k in pairs(near.seen) do near.seen[k]=nil end
        local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        near.en=en and en.IsActive and en:IsActive() and en or nil
        inspect("target")
        if near.en and near.en.Each then near.en:Each(inspect) end
        for u in pairs(APL.activePlates or {}) do inspect(u) end
        for i=1,5 do inspect("boss"..i) end
        inspect("focus")
    end
    return near.valid and near.count or 0,near.unsafe,near.bones
end

-- 只在对应首领战中放行导魔者和已聚拢的骷髅。目标黑名单、危险读条仍由通用门控优先处理。
local function allowBomb()
    if LiuyueChrono:GetSpecConfig("autoBomb")==false or LiuyueChrono:GetSpecConfig("autoBurst")==false
        or LiuyueChrono:GetSpecConfig("enableAutoBurst")==false then return false end
    local id=encounter(UnitName("target"))
    if not id then return true end
    local n,unsafe=around(id)
    return not unsafe and n>0 and LiuyueChrono:GetAOEMode()~="single" and Util.SceneBurstOK()
end

-- 夜之魇转阶段前不新起长引导。只短等一次，停血或错误血量不能一直压住爆发。
local function beforeFlight(now,hp)
    if LiuyueChrono.RaidMechanics then
        return LiuyueChrono.RaidMechanics.Hold(LiuyueChrono.Registry.ResolveActivePlan(),"夜之魇")
    end
    if not hp or hp<=0 then return false end
    local mark=math.floor(hp/25)*25
    if mark<25 or mark>75 or hp-mark>2.5 then return false end
    if flightMark~=mark then flightMark,flightAt=mark,now end
    return now-flightAt<5
end


-- 仅在用户开启落盘日志时记录翅膀开始与装备实际状态，不往聊天区打印。
local gearTraceAt
local function traceWings(now, name, sanctified, wings)
    if not LiuyueChrono.IsDebugLogEnabled or not LiuyueChrono:IsDebugLogEnabled() then return end
    if gearTraceAt and now-gearTraceAt<8 then return end
    gearTraceAt=now
    local function describe(slot)
        local id=GetInventoryItemID("player",slot)
        if not id then return "空" end
        local start,duration,enabled=GetInventoryItemCooldown("player",slot)
        local left=math.max(0,(start or 0)+(duration or 0)-now)
        return string.format("%s/CD%.1f/可用标记%s", tostring(id), left, tostring(enabled))
    end
    LiuyueChrono:DebugLog("RET","目标=%s 翅膀=%.1f 裁决=%.1f 模式=%s 饰品许可=%s 13=%s 14=%s",
        name or "-",wings,sanctified,LiuyueChrono:EquipmentMode("auxTrinketMode"),
        tostring(LiuyueChrono:IsTrinketEnabled()),describe(13),describe(14))
end


local function allowed(id)
    local skills=LiuyueChrono.RotationSkills
    return not skills or skills.Allowed("retribution",id)
end
local function learned(id)
    local skills=LiuyueChrono.RotationSkills
    if skills and skills.Learned then return skills.Learned(Util.SpellName(id) or "",id) end
    return not IsSpellKnown or IsSpellKnown(id)
end
local function remain(id,gcd)
    local t=CS:GetBuff("player",id,"HELPFUL|PLAYER") or 0
    return t==-1 and 999 or math.max(0,t-gcd)
end
local function inRange(id)
    local name=Util.SpellName(id)
    return not name or IsSpellInRange(name,"target")~=0
end
local swingFrame = CreateFrame("Frame")
swingFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
swingFrame:RegisterEvent("PLAYER_REGEN_ENABLED")   -- 脱战重置首发爆发标记
swingFrame:SetScript("OnEvent", function(_, event)
    if not LiuyueChrono:IsSpecListening("retribution") then return end   -- 关闭态/非惩戒：静默短路
    if event == "PLAYER_REGEN_ENABLED" then
        FirstBurst = true
        combatStartTime,wingsReadyAt,wingsCastAt=nil,nil,nil
        sawRomeo,flightMark,flightAt=nil,nil,nil
        lastPack,lastBombRec,near.at,SwingTimers.player=-math.huge,-math.huge,-1,nil
        return
    end
    if CombatLogGetCurrentEventInfo then
        local _, subEvent, _, srcGUID, _, _, _, _, _, _, _, eventSpell = CombatLogGetCurrentEventInfo()
        playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存
        if srcGUID == playerGUID and subEvent == "SPELL_CAST_SUCCESS" and eventSpell == SpellId.AvengingWrath then
            wingsCastAt, FirstBurst = GetTime(), false
        end
        if srcGUID == playerGUID and (subEvent == "SWING_DAMAGE" or subEvent == "SWING_MISSED") then
            SwingTimers.player = GetTime()
        end
    end
end)

local function GetNextSwingTimeMS()
    local last = SwingTimers.player
    if not last then return nil end
    local weaponSpeed = UnitAttackSpeed("player")
    if not weaponSpeed or weaponSpeed <= 0 then weaponSpeed = 4.0 end
    local remaining = (last + weaponSpeed) - GetTime()
    if remaining < 0 then remaining = 0 end
    return math.floor(remaining * 1000 + 0.5)
end

-- ============================================================
-- 辅助函数
-- ============================================================
local function GetAOECount(range)
    local count = 0
    for u in pairs(APL.activePlates) do
        if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
            if CheckInteractDistance(u, 3) and not APL:IsAOEIgnoredUnit(u) then
                count = count + 1
            end
        end
    end
    return count
end

local function IsTargetUndeadOrDemon()
    if not UnitExists("target") or UnitIsPlayer("target") then return false end
    local ct = UnitCreatureType("target")
    return ct == "Undead" or ct == "Demon" or ct == "亡灵" or ct == "恶魔"
end

local function GetTargetDistance()
    if not UnitExists("target") or not UnitCanAttack("player", "target") then return 999 end
    local inRange = IsSpellInRange(Util.SpellName(SpellId.CrusaderStrike) or "十字军打击", "target")
    if inRange == 1 then return 2 end  -- 近战范围内
    if CheckInteractDistance("target", 3) then return 7 end
    if CheckInteractDistance("target", 2) then return 10 end
    return 30
end

local meleeGcd = 1.5

-- cd() 已扣除当前公共冷却。缺蓝时保留救急机会，其余时候留出下个核心技能的位置。
local function PleaWindow(mana, cs, judge, storm, cons, exo)
    local top = tonumber(LiuyueChrono:GetSpecConfig("divinePleaManaThreshold")) or 95
    if top <= 0 or mana >= top then return false end
    if mana < top * 40 / 95 then return true end
    if math.min(cs, judge, storm, cons) < meleeGcd then return false end
    return mana < top * 60 / 95 or exo >= meleeGcd
end

-- 祈求圣光引导保护：引导是可被打断的，期间一律不推荐任何技能，
-- 防止玩家按下推荐的技能（神圣恳求/拯救之手/循环技能）把引导打掉。
-- 部分客户端 GetSpellInfo 不可靠，用多候选名比较（含字面兜底）防判定失效
local divinePrayerNames = {
    [Util.SpellName(SpellId.DivinePrayer) or "\0"] = true,
    ["祈求圣光"] = true,
}
local function IsChannelingDivinePrayer()
    local channelName = UnitChannelInfo("player")
    if not channelName then return false end
    return divinePrayerNames[channelName] == true
end

-- 审判 CD 双保险：查询走 JudgementCD(53408，实测可靠)；内部 8 秒时间窗
-- 保留作兜底（防 CD 查询再失效时卡 CD 强推）。
-- 注意：计时起点必须是"实际施放成功"而非"推荐时刻"——推荐时记录会
-- 导致图标一闪而过（推荐即自销），玩家根本来不及按（2026-08-12 实测事故）
local lastJudgeUntil = 0
do
    local judgeCastFrame = CreateFrame("Frame")
    judgeCastFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    judgeCastFrame:SetScript("OnEvent", function(_, _, unit, name, spellID)
        if unit~="player" or not LiuyueChrono:IsSpecListening("retribution") then return end
        if type(name)=="number" then spellID=name end
        if spellID==SpellId.AvengingWrath or name=="复仇之怒" then
            wingsCastAt, FirstBurst = GetTime(), false
        elseif spellID==53407 or name=="公正审判" then
            lastJudgeUntil=GetTime()+10
        elseif spellID==53408 or spellID==20271 or spellID==20186 or name=="圣光审判" or name=="智慧审判" then
            lastJudgeUntil=GetTime()+8
        end
    end)
end
local function pickJudge(gcd)
    local choice=LiuyueChrono:GetSpecConfig("judgementChoice")
    local wisdom=allowed(SpellId.Judgement) and learned(SpellId.JudgementCD)
    local light=allowed(SpellId.JudgementLight) and learned(SpellId.JudgementLight)
    if choice=="justice" then
        if learned(SpellId.JudgementJustice) then return SpellId.JudgementJustice end
    elseif choice=="light" then
        if light then return SpellId.JudgementLight end
    elseif choice=="wisdom" then
        if wisdom then return SpellId.Judgement end
    else
        if light and (not wisdom or ((CS:GetDebuff("target",AuraId.JudgeWisdomBuf,"HARMFUL") or 0)>12+gcd
            and (CS:GetDebuff("target",AuraId.JudgeLightBuf,"HARMFUL") or 0)<=9+gcd)) then
            return SpellId.JudgementLight
        end
        if wisdom then return SpellId.Judgement end
    end
end
local FIXED_SEAL = {
    vengeance=SpellId.SealVengeance, command=SpellId.SealCommand, justice=SpellId.SealJustice,
    light=SpellId.SealLight, righteous=SpellId.SealRighteous, wisdom=SpellId.SealWisdom,
}

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local function GetNextSpell()
    local win = Util.CastWindow()
    local gcdRemain = CS:GetSpellCD(SpellId.GCD) or 0

    -- 虔诚 buff
    local pietyRem, pietyStacks = CS:GetBuff("player", AuraId.Piety, "HELPFUL")

    -- 引导保护：祈求圣光引导中不推荐任何技能（任何施放都会打断引导），
    -- 神圣恳求/拯救之手等引导结束后自然会进入推荐队列
    -- 例外（吸纳 v6.02 F）：引导中正义>=3层且光环掌握就绪 → 插一发光环掌握（autoAuraMastery 可关）
    if IsChannelingDivinePrayer() then
        if LiuyueChrono:GetSpecConfig("autoAuraMastery") ~= false then
            local _, jSt = CS:GetBuff("player", AuraId.Justice, "HELPFUL")
            if (jSt or 0) >= 3 and learned(SpellId.AuraMastery) and Util.CD(SpellId.AuraMastery, gcdRemain) <= win then
                return SpellId.AuraMastery
            end
        end
        return nil
    end

    -- 战前偷药（PM 统一调度，法师/贼/猫同口径）：倒数窗口由玩家自己把握时机按下；
    -- 脱战期循环其余部分照常跑（圣印/审判维护），仅药水抢在脱战帧推荐
    if PM and not UnitAffectingCombat("player") then
        local prePot = PM:CheckPreCombatPotion({
            potionType = LiuyueChrono:GetConfig("preCombatPotion"),
            inCombat = false,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
        })
        if prePot then return prePot end
    end

    -- 战斗计时（PM 战斗中药水用；脱战重置）
    local inCombatNow = UnitAffectingCombat("player")
    if inCombatNow and not combatStartTime then
        combatStartTime = GetTime()
    elseif not inCombatNow then
        combatStartTime = nil
    end
    local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0

    local NextSpellID = SpellId.AutoAttack
    local judgeAction

    for i = 1, 1 do
        local weaponSpeed = UnitAttackSpeed("player")
        if not weaponSpeed or weaponSpeed <= 0 then weaponSpeed = 4.0 end

        local isBoss = APL:IsBossFight()
        local encID = LiuyueChrono.currentEncounterID or 0   -- 每boss规则表键（吸纳 v6.02）
        local targetDeadTime = Util.TargetDeadTime()
        local targetDist = GetTargetDistance()
        local targetOutOfMelee = targetDist > 2
        local name=UnitName("target")
        local p7=isBoss and encounter(name)
        local clock=LiuyueChrono.BossClock
        if p7 and clock and clock.SinceCombat then combatTime=math.max(combatTime,clock:SinceCombat()) end
        local aoMode=LiuyueChrono:GetAOEMode()
        local aoeCount,unsafe,bones
        if p7 then
            aoeCount,unsafe,bones=around(p7)
            if unsafe or aoMode=="single" then aoeCount,bones=1,0 end
        else
            aoeCount=GetAOECount(8)
        end
        local manaPct = Util.ManaPercent()

        -- CD 辅助
        local function cd(id)
            if not allowed(id) then return math.huge end
            return Util.CD(id,gcdRemain)
        end

        local pleaCd = cd(SpellId.DivinePlea)
        judgeAction=pickJudge(gcdRemain)
        local judgeSpell=judgeAction==SpellId.Judgement and SpellId.JudgementCD or judgeAction
        local judgeCd=math.huge
        local range=judgeSpell and IsSpellInRange(Util.SpellName(judgeSpell) or "智慧审判","target")
        if judgeSpell and (range==1 or (range==nil and targetDist<=10)) then
            judgeCd=math.max(cd(judgeSpell),lastJudgeUntil-GetTime()-gcdRemain)
        end
        local howCd=learned(SpellId.HammerOfWrath) and cd(SpellId.HammerOfWrath) or math.huge
        local csCd = cd(SpellId.CrusaderStrike)
        local dsCd = cd(SpellId.DivineStorm)
        local consCd = cd(SpellId.Consecration)
        local exoCd = cd(SpellId.Exorcism)
        local wingsCd = cd(SpellId.AvengingWrath)
        local hwCd = learned(SpellId.HolyWrath) and cd(SpellId.HolyWrath) or math.huge
        local prayerCd = cd(SpellId.DivinePrayer)

        local aowRem=remain(AuraId.ArtOfWar,gcdRemain)
        local sealVenRem=remain(AuraId.SealVengeance,gcdRemain)
        local sealCmdRem=remain(SpellId.SealCommand,gcdRemain)
        local _, justiceSt = CS:GetBuff("player", AuraId.Justice, "HELPFUL")
        local sanctifiedBuffRem = CS:GetBuff("player", AuraId.SanctifiedWrath, "HELPFUL") or 0
        if sanctifiedBuffRem == -1 then sanctifiedBuffRem = 999 end
        local burdenRem = CS:GetDebuff("player", AuraId.BurdenOfLight, "HARMFUL")
        local targetSealRem, targetSealSt = CS:GetDebuff("target", AuraId.DebuffVengeance, "HARMFUL|PLAYER")
        targetSealRem = math.max(0, (targetSealRem or 0) - gcdRemain)
        -- 圣光重担：祈求圣光的代价，背上后 2 分钟内禁放祈求圣光。
        -- -1 哨兵防御：debuff 存在但时间字段解析失败时也视为"已背重担"，
        -- 否则会误推被禁的祈求圣光（放了也失败）
        local hasBurden = (burdenRem == -1) or (burdenRem > win and burdenRem <= 140)
        local forbRem = CS:GetDebuff("player", AuraId.Forbearance, "HARMFUL") or 0

        local enableDivinePrayer = LiuyueChrono:GetSpecConfig("enableDivinePrayer")
        local enableSealTwisting = LiuyueChrono:GetSpecConfig("enableSealTwisting")
        local enableConsecration = LiuyueChrono:GetSpecConfig("enableConsecration")
        local autoWings=LiuyueChrono:GetSpecConfig("autoWings")~=false and allowed(SpellId.BurstMacro)
            and allowed(SpellId.AvengingWrath) and learned(SpellId.AvengingWrath)
        local damageFirst = LiuyueChrono:GetSpecConfig("damageFirst") ~= false      -- AOE优先（圣印舞白名单/伤害模式，吸纳 v6.02）
        local damageMode = tonumber(LiuyueChrono:GetSpecConfig("damageMode")) or 1  -- 1=常规/2=风暴赌脸（吸纳 v6.02 G）
        -- 爆发窗口：默认仅Boss战；勾选「非Boss战也爆发」后小怪战同样生效
        -- 场景门控：策略表按目标名直压（SWP1外场卡雷苟斯压爆发只给内场萨索瓦尔，2026-09-08）
        local verified=isBoss and APL:IsTargetBossUnit()
        if p7 and not verified then
            local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
            verified=(en and en.IsBossTarget and en:IsBossTarget("target",true))
        end
        local burstOK=((isBoss and verified and LiuyueChrono:GetSpecConfig("autoBurst")~=false)
            or (not isBoss and LiuyueChrono:GetSpecConfig("autoBurstNonBoss")))
            and LiuyueChrono:GetSpecConfig("enableAutoBurst")~=false and Util.SceneBurstOK()
        -- 移动中：引导无法起手，移动帧不推祈求圣光防无效按键；
        -- 爆发宏不受影响（瞬发不吃移动限制）
        local isMoving = (GetUnitSpeed and GetUnitSpeed("player") or 0) > 0

        -- 取消嫁祸/邪恶狂热（吸纳 v6.02 E）：被贼嫁祸或DK邪恶狂热强塞时自动取消（自保）
        local uhfRem = CS:GetBuff("player", SpellId.UnholyFrenzy, "HELPFUL") or 0
        local tricksRem = CS:GetBuff("player", SpellId.Tricks, "HELPFUL") or 0
        if LiuyueChrono:GetSpecConfig("autoCancelTricks") ~= false and (uhfRem > 0 or tricksRem > 0) then
            NextSpellID = SpellId.CancelMacro; break
        end

        -- 用裁决实际出现来区分首轮和后续轮。单次两层祈求只蓄虔诚，不算一次爆发。
        local now=GetTime()
        local aux=LiuyueChrono.AuxManager
        -- 施法成功与光环可能不在同一帧。只有本人成功事件或实际光环能确认翅膀，推荐本身不算。
        local wingsBuffRem=CS:GetBuff("player",SpellId.AvengingWrath,"HELPFUL") or 0
        local justCast=wingsCastAt and now-wingsCastAt<4
        if wingsBuffRem==-1 then wingsBuffRem=999 end
        if justCast then wingsBuffRem=math.max(wingsBuffRem,4-(now-wingsCastAt)) end
        local wingsUp=wingsBuffRem>0
        if wingsUp then
            FirstBurst=false
            traceWings(now,name,sanctifiedBuffRem,wingsBuffRem)
        end
        local first=FirstBurst
        if sanctifiedBuffRem>0 then
            FirstBurst=false
        end
        local prayerEnabled=enableDivinePrayer and learned(SpellId.DivinePrayer) and allowed(SpellId.CrusaderStrike)
            and ((first and LiuyueChrono:GetSpecConfig("enableFirstPrayer")~=false and not ENC.noFirstPrayer[encID])
            or (not first and LiuyueChrono:GetSpecConfig("enableFollowPrayer")~=false and not ENC.noFollowPrayer[encID]))
        local finish,remaining=false,nil
        if isBoss and burstOK and aux and aux.BossFinish then finish,remaining=aux:BossFinish() end
        -- 导魔者和骷髅的个人存活时间不能代表整场战斗的剩余时间。
        local phaseTarget=(p7==651 and name=="地狱火导魔者") or (p7==662 and name=="无法安息的骷髅")
        if p7==655 and inCombatNow and (name=="罗密欧" or (name=="朱丽叶" and aoeCount>=2)) then sawRomeo=true end
        local openingJuliet=p7==655 and name=="朱丽叶" and not sawRomeo and combatTime<45
        if phaseTarget or openingJuliet then finish,remaining=false,nil end
        local life=remaining and remaining>0 and remaining or (phaseTarget and 999 or targetDeadTime)
        local closeRange=not targetOutOfMelee
        local wingsReady=autoWings and wingsCd<=win and wingsBuffRem==0 and forbRem<90
        local deathWings=LiuyueChrono:GetSpecConfig("deathWings")~=false
        local retiring=isBoss and not ENC.noDeadWings[encID] and
            (p7 and finish or (not p7 and targetDeadTime<15 and targetDeadTime>3))
        local canOpen=burstOK and (not p7 or (inCombatNow and closeRange))
        local holdPhase=openingJuliet or (p7==662 and name==bossNames[662] and not retiring
            and LiuyueChrono:GetSpecConfig("raidFlight")~=false and beforeFlight(now, APL:GetHPPercent("target")))
        -- 已经有裁决时尽快兑现。还未开始祈求时，转阶段短等不占用超时计时。
        if sanctifiedBuffRem>0 or wingsUp then holdPhase=false end
        if p7 and wingsReady and canOpen and not holdPhase then wingsReadyAt=wingsReadyAt or now
        else wingsReadyAt=nil end
        local shortPull=p7==649 and name==bossNames[649] and life>0 and life+combatTime<=32 and first and combatTime>=2
        local canPray=canOpen and isBoss and prayerEnabled and not hasBurden and not holdPhase
            and not isMoving and prayerCd<=win and sanctifiedBuffRem<=0
            and not shortPull and not retiring and wingsBuffRem<=0 and (life>13 or ENC.deadPrayer[encID])
        if canPray then
            local full=justiceSt>=5 or (pietyStacks>0 and pietyRem>=3 and justiceSt+pietyStacks>=5)
            -- P7 单体常见 2+3，圣女、大灰狼、导魔者转本体和密集群攻用满层。
            -- 上一场刚开翅膀、还要等完整一轮时保留独立首轮祈求。否则让裁决贴近翅膀。
            local split=not p7 or (p7~=654 and p7~=651 and p7~=662 and name~="大灰狼" and aoeCount<3 and life>23)
            local waitWings=p7 and autoWings and not (first and wingsCd>=110)
            local nearWings=not waitWings or wingsCd<=(pietyStacks>0 and 2.5 or 5.5)
            if (full and nearWings) or (split and pietyStacks==0 and justiceSt==2 and (not waitWings or wingsCd<=18)) then
                NextSpellID=SpellId.DivinePrayer; break
            end
        end

        -- 允许首轮/后续祈求各自关闭。没学祈求、移动太久或叠层异常时，翅膀不会一直空等。
        local timeout=wingsReadyAt and now-wingsReadyAt>=36
        local fallback=p7 and not retiring and
            (shortPull or timeout or (not prayerEnabled and combatTime>=3) or (hasBurden and burdenRem>12))
        if wingsReady and canOpen and not holdPhase and (sanctifiedBuffRem>0 or not isBoss or fallback or (deathWings and retiring)) then
            if sanctifiedBuffRem>0 and not retiring and LiuyueChrono:GetSpecConfig("enableSalvation")~=false
                and learned(SpellId.Salvation) and remain(SpellId.Salvation,0)==0 and cd(SpellId.Salvation)<=win then
                NextSpellID=SpellId.SalvationMacro; break
            end
            NextSpellID=SpellId.BurstMacro; break
        end
        -- 智能饰品优先跟随实际翅膀。开场嗜血、裁决先亮、等满 12 秒都不能代替翅膀。
        -- 翅膀关闭或未学习时可跟裁决。手动与卡 CD 仍由装备调度器逐槽判断。
        if isBoss and burstOK and inCombatNow and (canOpen or justCast) and aux and aux.CheckEquipment then
            local align=wingsUp or (not autoWings and sanctifiedBuffRem>0)
            local hold=not align and not finish and (autoWings or holdPhase or (prayerEnabled and not hasBurden and combatTime<36))
            local item=aux:CheckEquipment("retribution",align,finish,remaining,hold,align)
            if item then return item end
        end

        if isBoss and PM and canOpen then
            local combatPotion = PM:CheckCombatPotion({
                potionType = LiuyueChrono:GetConfig("combatPotion"),
                inBossFight = isBoss,
                combatTime = combatTime,
                ShadowDanceCD = wingsCd,
                ShadowDanceDur = wingsBuffRem,
                ShadowDanceAllowed = burstOK,
                TrinketCD = math.min(CS:GetActiveTrinketCD(), CS:GetPassiveProcCD()),
                TrinketDur = 0,
                HpPct = APL:GetHPPercent("target"),
                CastWindow = win,
                EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                EstExecuteTime = 999,  -- 惩戒骑无斩杀期（愤怒之锤是技能非阶段），层级0/3不适用
            })
            if combatPotion then NextSpellID = combatPotion; break end
        end
        
        -- 圣印切换（2026-10-30 统一固定档，与防骑/UI面板三系共用一致）：
        --   固定档(vengeance/command/justice/light/righteous/wisdom)=全程维持指定圣印、绝不自动切；
        --   smart=原圣印舞 twist 逻辑。修复上轮遗留：旧版只认复仇/命令，公正/光明/正义/智慧误落 smart。
        local sealChoice = LiuyueChrono:GetSpecConfig("sealChoice") or "smart"
        local fixedSealID = FIXED_SEAL[sealChoice]
        if fixedSealID then
            if remain(fixedSealID,gcdRemain)<=0 and learned(fixedSealID) and cd(fixedSealID)<=win then
                NextSpellID=fixedSealID; break
            end
        -- P7 智能换印只看近身有效敌人。已有固定选择时不改配置，不把命令圣印带回单体。
        elseif p7 then
            local pack=not unsafe and aoMode~="single" and
                (aoMode=="aoe" or (damageFirst and (aoeCount>=3 or (p7==662 and bones>=2))))
            local empty=sealVenRem<=0 and sealCmdRem<=0
            local wantCmd=pack and learned(SpellId.SealCommand)
            if wantCmd then lastPack=GetTime() end
            if empty or (enableSealTwisting and (manaPct>=30 or unsafe or aoMode=="single")) then
                if wantCmd and sealCmdRem<=0 and cd(SpellId.SealCommand)<=win then
                    NextSpellID=SpellId.SealCommand; break
                elseif not wantCmd and sealVenRem<=0 and (empty or unsafe or aoMode=="single" or GetTime()-lastPack>=1.8) then
                    if learned(SpellId.SealVengeance) and cd(SpellId.SealVengeance)<=win then
                        NextSpellID=SpellId.SealVengeance; break
                    elseif empty and learned(SpellId.SealRighteous) and remain(SpellId.SealRighteous,gcdRemain)==0
                        and cd(SpellId.SealRighteous)<=win then
                        NextSpellID=SpellId.SealRighteous; break
                    end
                end
            end
        else
            -- smart：圣印舞白名单 + 骁勇圣契门槛（吸纳 v6.02 C，参考 L424-476）
            -- 骁勇圣契(47661,圣物槽18)+Boss战才开圣印舞；749科隆加恩/756尤格萨隆不在SealTwList→自动关舞
            local hasIdol = (GetInventoryItemID("player", 18) == SpellId.IdolBrave)
            local holyStrRem = CS:GetBuff("player", SpellId.HolyStr, "HELPFUL|PLAYER") or 0
            local sealCmdCd = cd(SpellId.SealCommand)
            local sealVenCd = cd(SpellId.SealVengeance)
            if hasIdol and (isBoss or IsResting()) then
                if aoeCount >= 3 then
                    -- 身上无任何圣印：按骁勇buff剩余与武器速度比较补命令/腐蚀
                    if sealVenRem <= 0 and sealCmdRem <= 0 and sealCmdCd <= win then
                        if holyStrRem > (weaponSpeed + 0.2) then
                            NextSpellID = SpellId.SealCommand; break
                        else
                            NextSpellID = SpellId.SealVengeance; break
                        end
                    -- 圣印舞（白名单）：命令↔腐蚀/复仇 卡平砍DOT窗口
                    elseif enableSealTwisting and ((damageFirst and ENC.SealTwList[encID]) or (not damageFirst and ENC.WclList[encID])) then
                        if targetSealSt > 0 and targetSealRem >= 10 and sealCmdRem <= 0 and sealCmdCd <= win and manaPct >= 40 then
                            NextSpellID = SpellId.SealCommand; break
                        elseif targetSealSt >= 4 and targetSealRem <= (weaponSpeed + 0.2) and targetSealRem > 0 then
                            if sealVenRem <= 0 and sealVenCd <= win then
                                NextSpellID = SpellId.SealVengeance; break
                            end
                        elseif targetSealSt == 0 and holyStrRem <= (weaponSpeed + 0.2) then
                            if sealVenRem <= 0 and sealVenCd <= win then
                                NextSpellID = SpellId.SealVengeance; break
                            end
                        end
                    end
                else
                    -- 非AOE：维持腐蚀/复仇
                    if sealVenRem <= 0 and sealVenCd <= win then
                        NextSpellID = SpellId.SealVengeance; break
                    end
                end
            else
                -- 非骁勇圣契/非Boss：AOE≥3补命令、否则补腐蚀
                if aoeCount >= 3 then
                    if sealVenRem <= 0 and sealCmdRem <= 0 and sealCmdCd <= win then
                        NextSpellID = SpellId.SealCommand; break
                    end
                else
                    if sealVenRem <= 0 and sealCmdRem <= 0 and sealVenCd <= win then
                        NextSpellID = SpellId.SealVengeance; break
                    end
                end
            end
        end

        -- 首领战炸弹就绪即用，受控目标和手动单体不挂炸弹。合并宏走同一个判定。
        if isBoss and inCombatNow and burstOK and APL:IsTargetBossUnit() and not targetOutOfMelee
            and LiuyueChrono:IsBombsEnabled() and allowBomb() then
            local thr = ENC.addBoss[encID]
            local now = GetTime()
            if thr and aoeCount >= thr then
                if (GetItemCount(42641) or 0) > 0 and (CS:GetBagItemCD(42641) or 999) <= win and (now - lastBombRec) > 2 then
                    lastBombRec = now; NextSpellID = SpellId.BigBomb; break
                end
                if (GetItemCount(41119) or 0) > 0 and (CS:GetBagItemCD(41119) or 999) <= win and (now - lastBombRec) > 2 then
                    lastBombRec = now; NextSpellID = SpellId.SmallBomb; break
                end
            elseif isBoss then
                if (now - lastBombRec) > 2 then
                    if (GetItemCount(42641) or 0) > 0 and (CS:GetBagItemCD(42641) or 999) <= win then
                        lastBombRec = now; NextSpellID = SpellId.BigBomb; break
                    elseif (GetItemCount(41119) or 0) > 0 and (CS:GetBagItemCD(41119) or 999) <= win then
                        lastBombRec = now; NextSpellID = SpellId.SmallBomb; break
                    end
                end
            end
        end
        if canOpen and aux and aux.CheckGloves then
            local gloves=aux:CheckGloves()
            if gloves then return gloves end
        end
        if p7 then
            local hp=APL:GetHPPercent("target")
            local multi=not unsafe and aoMode~="single" and (aoMode=="aoe" or (damageFirst and aoeCount>=2))
            local dense=multi and (aoMode=="aoe" or aoeCount>=3 or bones>=2)
            local canCons=enableConsecration and consCd<=win and manaPct>=40 and not isMoving
                and targetDist<=7 and not unsafe and (targetDeadTime>3 or dense)
            local storm=not unsafe and dsCd<=win and targetDist<=7
            local hammer=hp>0 and hp<=20 and howCd<=win and inRange(SpellId.HammerOfWrath)
            local instant=aowRem>0 and exoCd<=win and inRange(SpellId.Exorcism)
            -- 近战外只用实际够得到的技能。没有战争艺术时不在跑位中硬读驱邪。
            if targetOutOfMelee then
                if hammer then NextSpellID=SpellId.HammerOfWrath
                elseif judgeCd<=win then NextSpellID=SpellId.Judgement
                elseif storm then NextSpellID=SpellId.DivineStorm
                elseif instant then NextSpellID=SpellId.Exorcism end
                break
            end
            if manaPct<30 and judgeCd<=win then NextSpellID=SpellId.Judgement; break end
            if hammer and not dense then NextSpellID=SpellId.HammerOfWrath; break end
            local build=prayerEnabled and not hasBurden and sanctifiedBuffRem<=0 and not retiring
                and justiceSt+pietyStacks<5
            local swing=GetNextSwingTimeMS()
            local resetSoon=swing and swing>0 and swing<=1700
            -- 起手十字军先攒正义，密集目标风暴、奉献提前。双目标保留复仇/腐蚀。
            if csCd<=win and ((build and justiceSt==0) or
                (not dense and (sanctifiedBuffRem>0 or wingsBuffRem>0) and justiceSt<2)) then
                NextSpellID=SpellId.CrusaderStrike; break
            end
            if multi and storm then NextSpellID=SpellId.DivineStorm; break end
            if dense and canCons then NextSpellID=SpellId.Consecration; break end
            if hammer then NextSpellID=SpellId.HammerOfWrath; break end
            if damageMode==2 and storm and resetSoon then NextSpellID=SpellId.DivineStorm; break end
            if csCd<=win and (build or (not hasBurden and justiceSt<2)) then
                NextSpellID=SpellId.CrusaderStrike; break
            end
            if judgeCd<=win and (sanctifiedBuffRem>0 or targetSealSt>=5 or combatTime<5) then
                NextSpellID=SpellId.Judgement; break
            end
            if storm and (resetSoon or damageMode==2) then NextSpellID=SpellId.DivineStorm; break end
            if judgeCd<=win then NextSpellID=SpellId.Judgement; break end
            if storm then NextSpellID=SpellId.DivineStorm; break end
            if csCd<=win then NextSpellID=SpellId.CrusaderStrike; break end
            if hasBurden and pleaCd <= win and PleaWindow(manaPct, csCd, judgeCd, dsCd,
                (enableConsecration and not unsafe and not isMoving) and consCd or math.huge,
                aowRem > 0 and exoCd or math.huge) then
                NextSpellID = SpellId.DivinePlea; break
            end
            if instant and (damageMode==2 or isMoving) then NextSpellID=SpellId.Exorcism; break end
            if canCons then NextSpellID=SpellId.Consecration; break end
            if instant then NextSpellID=SpellId.Exorcism; break end
            if not unsafe and hwCd<=win and IsTargetUndeadOrDemon() then NextSpellID=SpellId.HolyWrath; break end
            break
        end
        -- ===== 风暴赌脸模式（吸纳 v6.02 Mode2，参考 L489-530 前导 + L605-678 核心）=====
        -- damageMode==2 走此分支并 break；否则落到下方常规模式（沿用现有顺序，无回退）
        if damageMode == 2 then
            local targetHP = APL:GetHPPercent("target")
            -- 神圣恳求（待爆发，三档蓝量门限，复用常规口径）
            if hasBurden and pleaCd <= win and math.min(csCd, judgeCd, dsCd) > win
                and PleaWindow(manaPct, csCd, judgeCd, dsCd, enableConsecration and consCd or math.huge,
                    aowRem > 0 and exoCd or math.huge) then
                NextSpellID = SpellId.DivinePlea; break
            end
            -- 目标在近战范围外：远程审判/风暴/愤怒之锤/驱邪（待爆发状态不打）
            if targetOutOfMelee and (not isBoss or hasBurden or not (pietyStacks == 0 and justiceSt < 2)) then
                if judgeCd <= win and targetDist <= 10 then
                    NextSpellID = SpellId.Judgement; break
                end
                if dsCd <= win and targetDist <= 7 then
                    NextSpellID = SpellId.DivineStorm; break
                end
                if howCd <= win and targetHP < 20 then
                    NextSpellID = SpellId.HammerOfWrath; break
                end
                if exoCd <= win and aowRem > 0 then
                    NextSpellID = SpellId.Exorcism; break
                end
            end
            -- 可爆发状态，正义不满5层 → 十字军打击
            if not hasBurden and justiceSt < 5 and csCd <= win then
                NextSpellID = SpellId.CrusaderStrike; break
            end
            -- 低蓝量 → 审判
            if manaPct < 30 and judgeCd <= win then
                NextSpellID = SpellId.Judgement; break
            end
            -- 双目标以上且 damageFirst → 风暴
            if aoeCount >= 2 and damageFirst and dsCd <= win then
                NextSpellID = SpellId.DivineStorm; break
            end
            -- 即将平砍（≤1700ms）→ 风暴
            local nextSwingMS = GetNextSwingTimeMS()
            if nextSwingMS and nextSwingMS <= 1700 and dsCd <= win then
                NextSpellID = SpellId.DivineStorm; break
            end
            -- 爆发中（裁决buff）→ 审判
            if sanctifiedBuffRem > 0 and judgeCd <= win then
                NextSpellID = SpellId.Judgement; break
            end
            -- 5目标以上且 damageFirst → 奉献
            if aoeCount >= 5 and damageFirst and enableConsecration and manaPct >= 40 and consCd <= win and targetDist <= 8 then
                NextSpellID = SpellId.Consecration; break
            end
            -- 腐蚀5层 → 审判
            if targetSealSt == 5 and judgeCd <= win then
                NextSpellID = SpellId.Judgement; break
            end
            -- 愤怒之锤（<20%）
            if targetHP < 20 and howCd <= win then
                NextSpellID = SpellId.HammerOfWrath; break
            end
            -- 填充序：风暴 → 十字军 → 审判 → 驱邪（圣光出鞘）→ 奉献 → 神圣愤怒
            if dsCd <= win then
                NextSpellID = SpellId.DivineStorm; break
            end
            if csCd <= win then
                NextSpellID = SpellId.CrusaderStrike; break
            end
            if judgeCd <= win then
                NextSpellID = SpellId.Judgement; break
            end
            if aowRem > 0 and exoCd <= win then
                NextSpellID = SpellId.Exorcism; break
            end
            if enableConsecration and manaPct >= 40 and consCd <= win and targetDist <= 8 then
                NextSpellID = SpellId.Consecration; break
            end
            if IsTargetUndeadOrDemon() and hwCd <= win then
                NextSpellID = SpellId.HolyWrath; break
            end
            break
        end

        -- 5 目标以上 AOE ============ 模式决议（09-29 三键并联，本分支唯一入口）============
        -- aoe=群体按键按次强制 / single=单体按键按次强制 / smart=姓名板计数≥5；
        -- 与改前 (M or C≥5) and not F 逐条等价。aoeCount 是本文件手写遍历（GetAOECount），
        -- 不受按次模式门控；上方圣印选择分支也消费它，既有口径不动。
        -- 2026-10 接场景override（对齐狂暴/武器）：科隆加恩/米米尔隆P4/双子类多Boss同场
        -- 按boss令牌判群体（公共层 GetSceneAOEOverride 通用≥2令牌分支）；姓名板数不到boss框架，旧裸口径必漏AOE。
        local aoMode = LiuyueChrono:GetAOEMode(APL:GetSceneAOEOverride(2))
        local inAOE = false
        if aoMode == "aoe" then
            inAOE = true
        elseif aoMode == "smart" then
            inAOE = aoeCount >= 5
        end
        if inAOE then
            if dsCd <= win then
                NextSpellID = SpellId.DivineStorm; break
            elseif enableConsecration and manaPct >= 40 and consCd <= win then
                NextSpellID = SpellId.Consecration; break
            end
        end

        -- 愤怒之锤（目标 <20%）
        local targetHP = APL:GetHPPercent("target")
        if targetHP < 20 and howCd <= win then
            NextSpellID = SpellId.HammerOfWrath; break
        end

        -- 【11-03 吸纳（哀东 1103 / 五月 v6.02）】爆发阶段（圣光裁决 buff 或 复仇之怒 在身）
        -- 且「正义」层数不满 2 时，优先十字军打击叠层：先把层数叠起来，再让审判/风暴吃加成。
        -- 位置对齐参考实现：愤怒之锤之后、审判之前。
        if burstOK and ((sanctifiedBuffRem > 0) or (wingsBuffRem > 0))
            and justiceSt < 2 and csCd <= win then
            NextSpellID = SpellId.CrusaderStrike; break
        end

        -- 审判：目标在近战范围外
        if not isBoss or hasBurden or not (pietyStacks == 0 and justiceSt < 2) then
            if judgeCd <= win and targetOutOfMelee and targetDist <= 10 then
                NextSpellID = SpellId.Judgement; break
            end
        end
        -- 神圣风暴：目标在近战范围外
        if not isBoss or hasBurden or not (pietyStacks == 0 and justiceSt < 2) then
            if dsCd <= win and targetOutOfMelee and targetDist <= 7 then
                NextSpellID = SpellId.DivineStorm; break
            end
        end
        -- 驱邪术：目标在近战范围外
        if not isBoss or hasBurden or not (pietyStacks == 0 and justiceSt < 2) then
            if exoCd <= win and targetOutOfMelee and targetDist <= 30 then
                NextSpellID = SpellId.Exorcism; break
            end
        end

        -- 低蓝量或爆发中审判优先
        if (manaPct < 30 or sanctifiedBuffRem > 0) and judgeCd <= win then
            NextSpellID = SpellId.Judgement; break
        end

        -- 正义/腐蚀不满 5 层，优先十字军打击（吸纳 v6.02 L563：兼顾腐蚀叠层）
        if (justiceSt < 5 or targetSealSt < 5) and csCd <= win then
            NextSpellID = SpellId.CrusaderStrike; break
        end
        -- 腐蚀/复仇不满 5 层，优先神圣风暴（吸纳 v6.02 L568）
        if targetSealSt < 5 and dsCd <= win then
            NextSpellID = SpellId.DivineStorm; break
        end

        -- AOE 或接近下一次平砍（窗口 1500→1700ms 对齐参考 L556，吸纳 v6.02）
        local nextSwingMS = GetNextSwingTimeMS()
        if (aoeCount >= 2 or (nextSwingMS and nextSwingMS <= 1700)) and dsCd <= win then
            NextSpellID = SpellId.DivineStorm; break
        end

        -- 填充序：审判→神圣风暴→十字军打击（旧序 CS 优先会把智慧审判的回蓝/正义叠层拖后一个 8 秒轴）
        if judgeCd <= win then
            NextSpellID = SpellId.Judgement; break
        end
        if dsCd <= win then
            NextSpellID = SpellId.DivineStorm; break
        end
        if csCd <= win then
            NextSpellID = SpellId.CrusaderStrike; break
        end


        -- 神圣恳求：三档蓝量门限按配置顶档等比缩放（默认 40/60/95）；
        -- 短轴 Boss 不缺蓝时可调低顶档省 GCD，设 0 则全程不推荐
        if hasBurden and pleaCd <= win and math.min(csCd, judgeCd, dsCd) > win
            and PleaWindow(manaPct, csCd, judgeCd, dsCd, enableConsecration and consCd or math.huge,
                aowRem > 0 and exoCd or math.huge) then
            NextSpellID = SpellId.DivinePlea; break
        end

        -- 奉献
        if enableConsecration and manaPct >= 40 and consCd <= win and targetDist <= 8 then
            NextSpellID = SpellId.Consecration; break
        end

        -- 驱邪术（圣光出鞘 proc）
        if aowRem > 0 and exoCd <= win then
            if hasBurden then
                NextSpellID = SpellId.Exorcism; break
            elseif csCd > (win + meleeGcd) and judgeCd > (win + meleeGcd) and dsCd > (win + meleeGcd) and consCd > (win + meleeGcd) then
                NextSpellID = SpellId.Exorcism; break
            end
        end

        -- 神圣愤怒（亡灵/恶魔）
        if IsTargetUndeadOrDemon() and hwCd <= win then
            NextSpellID = SpellId.HolyWrath; break
        end
        break
    end
    if NextSpellID==SpellId.Judgement then return judgeAction or SpellId.AutoAttack end
    return NextSpellID
end

-- ============================================================
-- 惩戒骑专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- 手套宏 -112 由 RotationButton 的公共席位提供
-- 历史事故：旧表 ID 整体错位（标签与 ID 不符+大量死席位），循环返回的
-- 愤怒之锤 48806、驱邪术 48801 等查不到席位 → 兜底 /startattack
-- ============================================================
local RETRIBUTION_ACTIONS = {
    {35395,   "spell", "十字军打击"},
    {53385,   "spell", "神圣风暴"},
    {20186,   "spell", "智慧审判"},
    {20271,   "spell", "圣光审判"},
    {53407,   "spell", "公正审判"},
    {48806,   "spell", "愤怒之锤"},
    {48819,   "spell", "奉献"},
    {48801,   "spell", "驱邪术"},
    {48817,   "spell", "神圣愤怒"},
    {54428,   "spell", "神圣恳求"},
    {-1038,   "macro", "/cast [@player] 拯救之手"},
    {1298728, "spell", "祈求圣光"},
    -- 【11-18 修复】固定圣印档位（公正/光明/正义/智慧）也要有席位：
    --   原来只有复仇(31801)/命令(20375)，选这四个档位时推荐查不到席位 → 回落 /startattack（表现为"按键不放技能"）
    {20164,   "spell", "公正圣印"},
    {20165,   "spell", "光明圣印"},
    {20154,   "spell", "正义圣印"},
    {20166,   "spell", "智慧圣印"},
    {20375,   "spell", "命令圣印"},
    {31801,   "spell", "复仇圣印"},
    {348704,  "spell", "腐蚀圣印"},
    {31884,   "spell", "复仇之怒"},
    {-205,    "macro", "/use 速度药水"},
    {-219,    "macro", "/use 狂野魔法药水"},
    {-221,    "macro", "/use 不灭药水"},
    {-222,    "macro", "/use 狂野魔精药水"},
    {-310,    "macro", "/cqs\n/use 10\n/cast 复仇之怒\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cqs"},
    -- v6.02 吸纳：光环掌握(引导中插)/取消嫁祸·邪恶狂热宏/工程炸弹(大42641打目标·小41119打脚下)
    {31821,   "spell", "光环掌握"},
    {-311,    "macro", "/cancelaura 嫁祸诀窍\n/cancelaura 邪恶狂热\n/ra 请不要嫁祸我"},
    {-42641,  "macro", "/use 通用热力工程炸药"},
    {-41119,  "macro", "/use [@player] 萨隆邪铁炸弹"},
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("retribution", {
    meta = {
        -- tab=3 = 惩戒系页签（WLK 圣骑士：神圣1/保护2/惩戒3）。09-14 修正原填的 2（保护系）：
        -- meta.tab 与下面两条 keyTalents.tab 同错，主路径侥幸自洽（tabCount[2] 累加 →
        -- classSpecMap[PALADIN][2]=retribution → 仍识别为惩戒骑），但面板名扫描兜底
        -- DetectByTalentNameScan 是拿 GetTalentInfo(t.tab, i) 按真实树索引扫的，tab=2 会去
        -- 保护树找「神圣风暴」→ 永远落空，兜底对圣骑士整系静默失效。而双法术 API 漏认时
        -- 兜底是唯一第二道防线（TalentCheck L80 记的「惩戒骑误判防骑根因」正是漏认后本系
        -- 计数偏低、被其他系平票非确定性反超）。三处 tab 必须同批改，只改一处会从
        -- 「同错自洽」变成「真错」（tabCount 累到 A 树、classSpecMap 查 B 树 → 识别失败）。
        class = "PALADIN", tab = 3, order = 1, label = "惩戒骑",
        keyTalents = {
            -- 神圣风暴(惩戒系51点天赋)
            { tab = 3, spellID = 53385, name = "神圣风暴" },
            -- 圣光裁决（惩戒系自定义天赋）
            { tab = 3, spellID = 1299093, name = "圣光裁决" },
        },
    },
    ActionEntries = RETRIBUTION_ACTIONS,
    AllowBomb = allowBomb,
    name = "小六月（圣骑士-惩戒）",

    GetDefaultConfig = function()
        return {
            deathWings = true,   -- Boss 3~15 秒内将死时甩翅膀（关掉则只等圣光裁决 buff 再开）
            enableDivinePrayer = true,
            enableSealTwisting = true,
            enableConsecration = true,
            autoBurstNonBoss = false,
            autoWings = true,
            enableSalvation = true,
            divinePleaManaThreshold = 95,
            judgementChoice = "smart",
            sealChoice = "smart",
            -- v6.02 吸纳：每boss祈求/炸弹/伤害模式/光环掌握/取消嫁祸
            enableFirstPrayer = true,    -- 首次爆发祈求（受 enableDivinePrayer 总开关约束）
            enableFollowPrayer = true,   -- 后续爆发祈求（受 enableDivinePrayer 总开关约束）
            autoBomb = true,             -- 工程炸弹（addBoss 阈值/翅膀窗口）
            damageFirst = true,          -- AOE 优先（圣印舞白名单 + 风暴赌脸模式 AOE 分支）
            damageMode = 1,              -- 1=常规 / 2=风暴赌脸
            autoAuraMastery = true,      -- 祈求引导中正义≥3 层插光环掌握
            autoCancelTricks = true,     -- 被嫁祸/邪恶狂热时自动取消
        }
    end,

    GetOptions = function()
        return {
            deathWings = {
                type = "toggle",
                name = "将死甩翅膀",
                desc = "Boss 3~15 秒内将死时直接开复仇之怒，避免 CD 浪费。\n"
                    .. "哀东 1103 参考实现取消了这条（只在圣光裁决 buff 时才开），如需一致请关闭。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("deathWings") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("deathWings", v and true or false) end,
            },
            retHeader = {
                type = "header",
                name = "【惩戒骑专精设置】",
                order = 1,
            },
            enableDivinePrayer = {
                type = "toggle",
                name = "自动祈求圣光",
                desc = "Boss 战自动引导祈求圣光积累虔诚层数",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("enableDivinePrayer") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableDivinePrayer", v) end,
            },
            enableSealTwisting = {
                type = "toggle",
                name = "圣印切换",
                desc = "根据 AOE 数量自动切换复仇/腐蚀和命令圣印",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("enableSealTwisting") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableSealTwisting", v) end,
            },
            enableConsecration = {
                type = "toggle",
                name = "自动奉献",
                desc = "蓝量达标时自动推荐奉献（5目标以上AOE与填充均使用），关闭则全程不推荐",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableConsecration") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableConsecration", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认复仇之怒（爆发宏）仅Boss战使用；勾选后小怪战翅膀冷却好即开",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            autoWings = {
                type = "toggle",
                name = "自动复仇之怒（翅膀）",
                desc = "首领战优先对齐圣光裁决。智能装备等翅膀生效，优先主动饰品。卡 CD 和手动模式独立生效。",
                order = 5.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoWings") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoWings", v) end,
            },
            enableSalvation = {
                type = "toggle",
                name = "爆发前先放拯救之手",
                desc = "祈求圣光引导结束后先对自己放拯救之手（减仇恨）再进全爆发宏；关闭则爆发链直接进爆发宏不放拯救",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("enableSalvation") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableSalvation", v) end,
            },
            divinePleaManaThreshold = {
                type = "range",
                name = "神圣恳求蓝量阈值",
                desc = "蓝量低于该百分比才考虑使用神圣恳求（仅限背着圣光重担期间）。低档/中档按 40%/60% 比例自动缩放。短轴Boss不缺蓝可调低省GCD；设0则全程不使用",
                order = 7,
                min = 0,
                max = 100,
                step = 5,
                get = function()
                    local v = LiuyueChrono:GetSpecConfig("divinePleaManaThreshold")
                    if type(v) ~= "number" then v = 95 end
                    return v
                end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("divinePleaManaThreshold", v) end,
            },
            showJudgeSelector = {
                type = "toggle",
                name = "显示圣印与审判选择器",
                desc = "点击收起或展开。战斗中可切换，脱战后可拖动。",
                order = 8,
                get = function() return LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.showJudgeSelector ~= false end,
                set = function(_, v)
                    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
                    LiuyueChronoCommunityDB.showJudgeSelector = v
                    if LiuyueChrono.RefreshJudgeSelector then LiuyueChrono:RefreshJudgeSelector() end
                end,
            },
            retV602Header = {
                type = "header",
                name = "【五月 v6.02 吸纳】",
                order = 8.5,
            },
            enableFirstPrayer = {
                type = "toggle",
                name = "首次爆发祈求",
                desc = "首轮爆发前引导祈求圣光（需「自动祈求圣光」总开关开启）。部分Boss（娅尔罗/卡雷苟斯/拆解机器人/尤格萨隆）按每boss表自动跳过",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("enableFirstPrayer") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFirstPrayer", v) end,
            },
            enableFollowPrayer = {
                type = "toggle",
                name = "后续爆发祈求",
                desc = "非首轮爆发前引导祈求圣光（需「自动祈求圣光」总开关开启）。部分Boss（诺森德猛兽/米米尔隆/尤格萨隆）按每boss表自动跳过",
                order = 9.5,
                get = function() return LiuyueChrono:GetSpecConfig("enableFollowPrayer") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableFollowPrayer", v) end,
            },
            damageMode = {
                type = "select",
                name = "伤害模式",
                desc = "常规优先叠正义、审判和斩杀。风暴赌脸会在下一次平砍前提前用神圣风暴。两种模式都支持 P7 首领规则。",
                order = 10,
                width = "normal",
                values = { [1] = "常规", [2] = "风暴赌脸" },
                get = function() return tonumber(LiuyueChrono:GetSpecConfig("damageMode")) or 1 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("damageMode", v) end,
            },
            damageFirst = {
                type = "toggle",
                name = "AOE优先（DamageFirst）",
                desc = "P7 按近身敌人提前风暴和奉献，智能圣印可切命令。关闭后优先打单体，仍可按群体键。旧副本保留圣印舞名单。",
                order = 10.5,
                get = function() return LiuyueChrono:GetSpecConfig("damageFirst") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("damageFirst", v) end,
            },
            autoBomb = {
                type = "toggle",
                name = "工程炸弹",
                desc = "首领战按冷却使用背包里的炸弹。P7 按单体键或附近发现受控目标时暂停。",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("autoBomb") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBomb", v) end,
            },
            autoAuraMastery = {
                type = "toggle",
                name = "引导中光环掌握",
                desc = "祈求圣光引导中正义≥3层且光环掌握就绪时插一发光环掌握（吸纳v6.02 F）。若实测会打断引导可关闭；关闭后引导中维持不推荐任何技能",
                order = 11.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoAuraMastery") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoAuraMastery", v) end,
            },
            autoCancelTricks = {
                type = "toggle",
                name = "自动取消嫁祸/邪恶狂热",
                desc = "被盗贼嫁祸诀窍或DK邪恶狂热强塞时自动推荐取消宏（/cancelaura + 团队提示），避免被迫分担伤害/仇恨",
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("autoCancelTricks") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoCancelTricks", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
