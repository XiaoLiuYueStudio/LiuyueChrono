-- ============================================================
-- 敏锐贼输出循环（由 Sharpener_APL.lua 原循环 1:1 搬迁）
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState

-- 暗影步黑名单（简化版·单一名单）：
-- 生效名单 = shadowStepList（一个数组），默认预设下方 16 个 Boss，用户可增删；精确匹配目标名。
-- 交互：下拉菜单查看+选中，「删除选中项」按钮移除；「选中目标添加/删除」按钮取当前目标；
--       输入框回车手动添加；「恢复默认」一键回到这 16 个预设。所有改动即时生效，无需 /reload。
-- 注：布鲁塔卢斯实测可用暗影步，已从黑名单移除；后续新 Boss 实测结果直接更新此表默认值。
local ShadowStepBossList = {
    "拉格纳罗斯", "塔迪乌斯", "奥", "克尔苏加德", "基尔加丹",
    "科隆加恩", "尤格-萨隆",  -- 奥杜尔：暗影步不适用 Boss（2026-10-08 用户加）
    -- 以下并自 BossStrats.ShadowStepBlacklist（2026-10-08 两表同步：飞行/特殊战暗影步无效）
    "鱼斯拉", "萨菲隆", "辛达苟萨", "奥妮克希亚", "海里昂",
    "菲米斯", "菲米丝", "克苏恩", "克苏恩之眼",
}
local SS_LIST_MAX = 30       -- 名单条目上限（防存档无限增长）
local SS_NAME_MAXLEN = 30    -- 单条名字长度上限（正常 Boss 名远小于此）
local ssCustomNameInput = "" -- 输入框暂存（UI 绑定）
local ssSelectedBoss = ""    -- 下拉菜单当前选中项（供「删除选中项」按钮读取）

-- 默认预设名单的拷贝（恢复默认用；拷贝避免直接引用常量表被写入污染）
local function SSDefaultList()
    local copy = {}
    for i, v in ipairs(ShadowStepBossList) do copy[i] = v end
    return copy
end

-- 读当前黑名单（拷贝防污染：GetSpecConfig 缺项会返回默认表引用本身，写前必须拷一份）
local function GetSSList()
    local t = LiuyueChrono:GetSpecConfig("shadowStepList")
    if type(t) ~= "table" then return SSDefaultList() end
    local copy = {}
    for i, v in ipairs(t) do copy[i] = v end
    return copy
end

local function RefreshSSList(clearInput)
    local ui = LiuyueChrono.UI2
    if ui and ui.RefreshSpecFields then ui:RefreshSpecFields("ssListSelect", clearInput and "ssNameInput") end
    if LiuyueChrono.RebuildSpecOptions then LiuyueChrono:RebuildSpecOptions() end
end

-- 名字是否已在名单中（新增时拒绝重名）
local function IsSSNameInUse(name)
    for _, n in ipairs(GetSSList()) do
        if n == name then return true end
    end
    return false
end

-- 名字合法性校验：去空格后非空、长度受限、不与名单重名。
-- 重名拒绝是关键防线：打错一字的名字虽无法拦截，但重复条目会被当场打回。
local function ValidateSSName(raw)
    if type(raw) ~= "string" then return nil, "名字不能为空" end
    local name = (raw:gsub("^%s+", ""):gsub("%s+$", ""))
    if name == "" then return nil, "名字不能为空" end
    if #name > SS_NAME_MAXLEN then
        return nil, string.format("名字过长（最多%d字节），请核对后重试", SS_NAME_MAXLEN)
    end
    if IsSSNameInUse(name) then return nil, "「" .. name .. "」已在名单中，无需重复添加" end
    return name
end

-- 添加一个 Boss 到名单
local function SSListAdd(name)
    local list = GetSSList()
    if #list >= SS_LIST_MAX then return false, "名单条目已达上限" end
    list[#list + 1] = name
    LiuyueChrono:SetSpecConfig("shadowStepList", list)
    return true
end

-- 从名单移除一个 Boss（逐个匹配删净）
local function SSListRemove(name)
    local list = GetSSList()
    local found = false
    for i = #list, 1, -1 do
        if list[i] == name then table.remove(list, i) found = true end
    end
    if not found then return false, "「" .. tostring(name) .. "」不在名单中" end
    LiuyueChrono:SetSpecConfig("shadowStepList", list)
    return true
end

-- 暗影步「按遭遇 ID 整场禁用」黑名单：本体+部件类 Boss，部件单位名 ≠ 本体名，
-- 名字精确匹配（下方 n == name）拦不住部件 → 改用 encounterID 整场禁用。
-- 科隆加恩 749：打左右手时目标是手臂单位（客户端实测名「右臂」/「左臂」，不含本体名「科隆加恩」），enc 判定不受名字变体影响。
-- 未来其他「本体+部件」Boss 实测暗影步无效时直接加 enc（2026-10-12 用户定案）。
local ShadowStepEncBlacklist = {
    [749] = true,   -- 科隆加恩（本体 + 左右臂整场禁暗影步）
}

-- 检查当前目标是否在暗影步黑名单中（热路径，12+ 处调用共用，签名不变）
-- 零分配：直接只读遍历存档表；缺项时遍历默认常量表。不拷贝（拷贝只在增删冷路径）
-- [10-22 吸纳风引 IsKiljaedenShadowSpikeActive] 基尔加丹（SWP）暗影尖刺引导期检测：整场禁暗影步的唯一例外。
-- 魔改服 UnitChannelInfo 签名不确定，故只用位置1的引导名比对 LiuyueChrono.Util.SpellName(46680)；拿不到引导信息一律
-- 返回 false → 保持“整场禁暗影步”的安全现状（宁可少放不可误放）。
local KILJAEDEN_NAME = "基尔加丹"
local SHADOW_SPIKE_ID = 46680
local function IsKiljaedenShadowSpikeActive()
    if CS:UnitNameCached("target") ~= KILJAEDEN_NAME then return false end
    local channelName = UnitChannelInfo("target")
    if not channelName then return false end
    local spikeName = LiuyueChrono.Util.SpellName(SHADOW_SPIKE_ID)
    return spikeName ~= nil and channelName == spikeName
end

-- ============================================================
-- 钢铁议会 748：玩家是否踩在「力量符文」蓝圈里（符文大师莫尔基姆 Rune of Power）
--   知识库口径（时光-副本攻略）：蓝色「力量符文」= 增伤，踩上去输出；绿色「死亡符文」= 有害，要撤离
--   → 只认有帮助光环（UnitBuff），绿色符文是 debuff 不会出现在这里
--   名字匹配放宽：力量符文 / 能量符文（旧口径），魔改服改名也大概率命中
--   ⚠ 本函数被 IsShadowStepBlocked 引用，必须定义在它之前（Lua 局部变量后声明前不可见）
-- ============================================================
local ENERGY_RUNE_NAMES = { "力量符文", "能量符文" }

local function HasEnergyRuneBuff()
    for i = 1, 40 do
        local name = UnitBuff("player", i)
        if not name then break end
        for k = 1, #ENERGY_RUNE_NAMES do
            if name:find(ENERGY_RUNE_NAMES[k], 1, true) then return true end
        end
    end
    return false
end

-- ============================================================
-- 米米尔隆 754 P2（胸部 VX-001）：「P3Wx2 激光弹幕」读条/引导检测
--   2026-11-13 用户改口径：P2 只在激光弹幕读条期间禁暗影步，其余时间照常用
--   （旧规则：整段 P2 只要目标是 VX-001 就全禁）
--   名称只取子串「激光弹幕」，兼容客户端是否带「P3Wx2」前缀/空格
--   扫 target + boss1-5：P2 玩家可能因切目标不在 VX-001 身上，扫令牌更稳
--   ⚠ 被 IsShadowStepBlocked 引用，必须定义在它之前
-- ============================================================
local LASER_BARRAGE_KEY = "激光弹幕"

local function IsLaserBarrageActive()
    local function casting(unit)
        if not UnitExists(unit) then return false end
        local nm = UnitCastingInfo(unit) or UnitChannelInfo(unit)
        if not nm then return false end
        return nm:find(LASER_BARRAGE_KEY, 1, true) ~= nil
    end
    if casting("target") then return true end
    for i = 1, 5 do
        if casting("boss" .. i) then return true end
    end
    return false
end

-- 卡拉赞：花环从读条开始到地面火环消散，全团保留站位。
local ARAN_WREATH_CAST = 30004
local ARAN_WREATH_DURATION = 20
local ARAN_WREATH_CAST_TIMEOUT = 6
local aranWreathUntil = 0

local function IsAranWreathCasting(unit)
    local boss = CS:UnitNameCached(unit)
    if boss ~= "埃兰之影" and boss ~= "Shade of Aran" then return false end
    local casting = UnitCastingInfo(unit)
    return casting ~= nil and (casting == LiuyueChrono.Util.SpellName(ARAN_WREATH_CAST)
        or casting == "烈焰花环" or casting == "火焰花环" or casting == "Flame Wreath")
end

local function IsAranWreathActive(encounterID, targetName)
    if aranWreathUntil > 0 and GetTime() < aranWreathUntil then return true end
    if encounterID ~= 658 and encounterID ~= 100658
        and targetName ~= "埃兰之影" and targetName ~= "Shade of Aran" then return false end
    -- 重载后补读自身火环。读条检查也覆盖正在打水元素的情况。
    if CS:GetDebuff("player", 29946) ~= 0 or CS:GetDebuff("player", 29947) ~= 0 then return true end
    if IsAranWreathCasting("target") then return true end
    for i = 1, 5 do
        if IsAranWreathCasting("boss" .. i) then return true end
    end
    return false
end
LiuyueChrono.IsAranWreathActive = IsAranWreathActive

local function IsShadowStepBlocked()
    -- 暗影步总开关（autoShadowStep）：关闭时恒拦截，12+ 处推荐点全部走普通替代（刺骨/伏击）（2026-10-12 用户加）
    if LiuyueChrono:GetSpecConfig("autoShadowStep") == false then return true end
    -- 【11-13 用户规则】钢铁议会(748)：身上有蓝圈「力量符文」增伤时不打暗影步。
    --   暗影步会把角色跳出蓝圈 → 白丢增伤；三系敏锐（毒敏/战敏/剑舞敏）共用本门控。
    if (LiuyueChrono.currentEncounterID or 0) == 748 and HasEnergyRuneBuff() then return true end
    local name = CS:UnitNameCached("target")
    local enc = LiuyueChrono.currentEncounterID or 0
    if IsAranWreathActive(enc, name) then return true end
    -- 这里只叠加玩家明确指定的禁冲规则，其余首领仍按暗影步机制窗口处理。
    local rules=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    local rule=rules and rules[name]
    if type(rule)=="table" and rule.charge==false then return true end
    if not name then return false end
    -- 夜之魇扫尾是瞬发的龙尾锥形击飞。只禁跳本体，骷髅照常。
    if name == "夜之魇" or name == "Nightbane" then return true end
    -- [10-22 吸纳风引 CanUseShadowstepOnTarget] 基尔加丹：整场禁暗影步，唯一例外=暗影尖刺(46680)引导期才放行。
    -- 提前返回，优先级高于下方 shadowStepList 的整场禁令。
    if name == KILJAEDEN_NAME then
        return not IsKiljaedenShadowSpikeActive()
    end
    -- 米米尔隆 P2 载具 VX-001：2026-11-13 用户改口径 —— 只在「P3Wx2 激光弹幕」读条/引导期间禁暗影步，
    --   其余时间照常用（旧规则是整段 P2 全禁）。不读条时继续走后面的通用名单检查。
    -- 注意 plain=true：名称含「-」，否则 Lua 模式把「-」当非贪婪量词导致匹配失败
    if name:find("VX-001", 1, true) then
        if IsLaserBarrageActive() then return true end
    end
    -- 按遭遇 ID 整场禁用（本体+部件类 Boss，名字精确匹配拦不住部件单位）
    if ShadowStepEncBlacklist[enc] then return true end
    local t = LiuyueChrono:GetSpecConfig("shadowStepList")
    if type(t) ~= "table" then t = ShadowStepBossList end
    for _, n in ipairs(t) do
        if n == name then return true end
    end
    return false
end

-- 米米尔隆 754 P1 消失时间轴（mimironScene 消费；chunk 级常量免热路径每帧建表）
-- 2026-11-02 用户定案：P1 只交一个消失（7 秒那发），第二个消失留给「震荡冲击」无敌帧躲避。
--   原 {7, 14} 会把两个消失都烧在爆发上，躲技能时无消失可用（锋鳞同款问题）。
--   伺机待发仍在消失1后强制开（重置 BF CD 让 BF2 接上），第二个 BF 照常。
local MIMIRON_P1_VANISH_TL = { 7 }
local mimironAoeLogT = 0   -- SCENE-AOE 米米尔隆宽源计数诊断节流时间戳（1秒/次，防刷屏）

-- 是否使用暗影步刺骨宏（而不是普通刺骨）
-- 条件：(嫁祸buff激活 或 嫁祸放不出) + 暗影步就绪 + 不在黑名单 + 非临死（临死让位毒伤收尾）
-- tricksCantCast（第5参）：嫁祸「放不出」判据——关自动嫁祸 / 木桩 / 无有效焦点(嫁祸目标死或超距) / 未组队。
--   嫁祸与暗影步成组释放：嫁祸在身(ToTDur>0)→放行；嫁祸放不出→不再死等，暗影步照用；
--   仅「嫁祸能放但还没放」时才返回 false（让位常规刺骨，等成组触发）。与优先级5(L4661)同口径。
local function ShouldUseShadowStepEvisc(ToTDur, ShadowstepCD, CastWindow, TargetDeadTime, tricksCantCast, ToTCD)
    -- 黑名单Boss → 普通刺骨
    if IsShadowStepBlocked() then return false end
    -- 暗影步CD中 → 普通刺骨
    if ShadowstepCD > CastWindow then return false end
    -- Boss临死(TTD<=2)：让位毒伤收尾（GetLastHitFinisher 毒伤可用则毒伤），不用暗影步刺骨宏——
    -- 否则嫁祸在身+暗影步就绪时 -209 刺骨宏会绕过毒伤（09-19 用户要求 boss 丝血毒伤收尾）。
    if TargetDeadTime and TargetDeadTime <= 2 then return false end
    -- 嫁祸buff激活 或 嫁祸放不出 → 暗影步刺骨宏（-209）
    if ToTDur > 0 or tricksCantCast then return true end
    -- 【11-04 解绑】嫁祸 CD 还在 10 秒以外 → 等它不划算，暗影步照用（每 20 秒最多丢一次）
    --   嫁祸 CD ≤10 秒时仍等（能对上窗口，值得）
    if ToTCD and ToTCD > 10 then return true end
    return false
end

-- 检测盗贼的尊严是否生效（有天赋 + 在队伍中）
-- 盗贼的尊严天赋spellID=2078，组队时队友暴击自动给连击点
local function IsHaTActive()
    local hasTalent = (IsPlayerSpell and IsPlayerSpell(2078)) or (IsSpellKnown and IsSpellKnown(2078))
    if not hasTalent then return false end
    return LiuyueChrono.APL:IsInGroup()
end

-- 名单统一从 BossStrats 读（唯一数据源），本文件不再维护副本
local function BSList(key)
    local BS = LiuyueChrono.BossStrats
    return (BS and BS[key]) or {}
end
local VanishBlacklist           = setmetatable({}, { __index = function(_, k) return BSList("VanishBlacklist")[k] end })
local NoBackList                = setmetatable({}, { __index = function(_, k) return BSList("NoBackList")[k] end })
local MutiTargetEncounterIDlist = setmetatable({}, { __index = function(_, k) return BSList("MutiTargetEncounterIDlist")[k] end })

local CurrentEncounterID = 0

-- 测试模式：强制模拟状态（2026-10 打包）：原 5 个独立 debugForce* 文件级 local 被 GetNextSpell
-- 引用会各占 1 个 upvalue，主循环 upvalue 触顶 WoW Lua5.1 的 60 硬上限（新增 UlduarBFGarroteOnly
-- 内联裁决后达 61 报「more than 60 upvalues」）。合并进单表 _dbg 后主循环仅占 1 个 upvalue，净省 3 个。
local _dbg = {
    forceExecute = false,   -- 强制斩杀阶段
    forceBoss = nil,        -- nil=不模拟, "瓦格里双子"=模拟双子, "高阶祭司塞卡尔"=模拟老虎
    forceAOE = nil,         -- nil=不模拟, 数字=强制敌人数量
    forceBossHp = nil,      -- nil=不模拟, 数字=强制目标血量百分比（木桩复现临死兜底爆发）
    forceBossTTD = nil,     -- nil=不模拟, 数字=强制死亡预估秒数
}

-- 老虎Boss P1→P2 过渡追踪
local tigerBossWasUntargetable = false  -- 上一tick Boss不可选中
local tigerBossTransitionTime = 0       -- Boss再次可选中时间

-- 获取模拟Boss名称（测试模式用）
local function GetSimBossName()
    return _dbg.forceBoss or CS:UnitNameCached("target") or ""
end

-- 消失爆发/暗影步/能量追踪聚合状态表：17 个文件级 local 合并为 1 个，
-- 给 GetNextSpell 的 upvalue 预算净省 11 个（Lua 5.1 硬上限 60）
local _vs = {
    -- 消失爆发状态机（非潜行脱战时重置；消失/伺机标志均由实际CD派生，按漏推荐不置位，下帧自动重试）
    flagFirstVanishUsed = false,       -- 第一轮消失已释放（由CD起跳计数派生）
    flagPrepUsedAfterVanish = false,   -- 伺机待发已释放（由实际CD派生）
    prepCDAtCombatStart = 0,           -- 进战瞬间伺机待发剩余CD快照（派生锚点，排除跨战斗残留CD）
    flagSecondVanishUsed = false,      -- 第二轮消失已释放
    flagThirdVanishUsed = false,       -- 第三轮消失已释放
    vanishCastCount = 0,               -- 本场战斗消失实际施放次数（CD起跳计数，天然兼容手动施放）
    lastVanishCD = 0,                  -- 上一帧消失剩余CD（起跳检测基线）
    lastVanishTime = 0,                -- 上一次消失施放的战斗时点（窗口防重叠基线，手动消失也记录）
    shadowDanceComplete = false,       -- 暗影之舞完整爆发结束
    shadowDanceWasActive = false,      -- 上一帧暗舞是否激活（用于检测暗舞结束）
    -- 暗影步爆发锁（释放后锁出血，5星刺骨解锁）
    shadowStepUsedLock = false,        -- 暗影步释放后锁出血
    shadowStepWasReady = false,        -- 上一帧暗影步是否就绪（检测施放）
    lastCP = 0,                        -- 上一帧连击点（用于检测HaT涨星）
    lastCPGainTime = -100,             -- 最近一次获得连击点的时间（HaT活性判定）
    -- 能量获取速度追踪（用于动态调整暗舞/池化阈值）
    lastEnergySample = 0,              -- 上次采样的能量值
    lastEnergySampleTime = 0,          -- 上次采样时间
    energyRateSmooth = 0,              -- 平滑后的能量回复速度（能量/秒）
    lastKickDiagTime = 0,              -- 脚踢诊断日志节流（每秒最多1条）
    inFelmystFight = false,            -- 菲米丝战斗锁（方案A）：target匹配菲米丝置位，真正脱战才重置
    inRazorscaleFight = false,         -- 锋鳞战斗锁（同菲米丝方案A）：target匹配锋鳞746置位，真正脱战才重置
}
-- 躲技能链：大爆炸「消失后补闪避」跨帧状态（敏锐/刺杀同款；闪避会破潜行，故等消失无敌帧躲完命中后约3秒再交）
-- 存 _vs 表内而非独立文件级 local：GetNextSpell upvalue 预算紧（Lua5.1 硬上限60，本文件已把17个local并进_vs省11个），复用已有 _vs upvalue 零新增
_vs.pendingDodgeEvasion = false   -- 已武装待触发（大爆炸消失推荐时置位）
_vs.dodgeEvasionArmTime = 0       -- 消失推荐时刻（墙钟，推荐≈实际施放）
_vs.dodgeEvasionDelay = 3         -- 消失后延迟秒数（取自 BossStrats 窗口 evasionAfter）
-- [10-22 吸纳风引 BurstJanalaiObserver] 加亚莱(enc1191)幼崽(NPC23598)累计计数：第二通道伺机待发门控用。
-- 存 _vs 表内零新增 upvalue（GetNextSpell 已持有 _vs）。完整GUID去重、死亡不扣、ENCOUNTER_START/END清零、无reload恢复。
_vs.janalaiEncID = 0              -- 观察帧自记的当前遭遇ID（ENCOUNTER_START写入；0=非战斗/未识别）
_vs.janalaiWhelpCount = 0         -- 本场累计观察到的不同幼崽数（门控阈值28，见 JANALAI_WHELP_GATE）
_vs.openerDanceFired = false      -- 【10-22】本场开场舞是否已放（dance激活时置true，真脱战重置块清false）：木桩脱战重开的假opener窗据此改走储能门
_vs.bladeFlurryReadyTime = nil    -- 【10-25 剑舞敏】剑刃乱舞就绪时间戳（镜像 shadowDanceReadyTime）：BF就绪未开出时记录，供硬储能8秒强开兜底；存 _vs 零新增 upvalue
_vs.bfPoolLogged = false          -- 【10-25 剑舞敏】BF硬储能停手诊断日志一次性开关（镜像 _vs.dancePoolLogged）

-- 起手序列状态
local openerPhase = 0
local openerDone = false
local openerDiagLogged = false
local openerTier = nil  -- 自动检测起手档位：0, 5, 10, 50
local openerTree = nil  -- 起手序列树："stealth"(潜行起手)/"direct"(直进起手)，进战首帧快照定型
local openerTreeLocked = false  -- 起手树已按进战首帧潜行状态定型（防潜行中途掉落后反复翻转）
local openerPreCombatTier = nil  -- 战前检测的档位（切割潜行宏消耗Boss星后，战中检测会丢失信息）
local openerSndDone = false  -- 起手切割已推荐（防止buff检测延迟导致重复推荐）
local openerSndRecommendTime = 0  -- 切割推荐时间戳（用于超时推进）
local openerBuffDumped = false  -- 一次性buff诊断已执行
local openerOocResetDone = false  -- 脱战一次性重置标志：防止脱战期间每帧重置起手状态

-- 剑刃乱舞内部CD追踪（防止buff/CD检测失败导致重复推荐）
local bfLastRecommendTime = 0
-- 种族宏(-300)内部CD追踪：宏无可执行项时防止每帧重复推荐卡死其他技能
local lastRaceMacroTime = 0
-- 药水宏(-205)内部CD追踪：同上，宏空转（无药水/本场已喝过）时放行后续技能
local lastPotionRecommendTime = 0
-- 常量挂到LiuyueChrono表上（全局访问零upvalue成本）：主循环函数upvalue已逼近
-- Lua5.1的60上限，少捕获一个顶层local就少一个upvalue，腾出余量防再次触顶
LiuyueChrono._rotConst = { BF_INTERNAL_CD = 3, RACE_MACRO_INTERNAL_CD = 1.5, POTION_INTERNAL_CD = 3, SD_FORCE_TIMEOUT = 8, ENERGY_RATE_FAST_THRESHOLD = 12.5 }

-- 死印/刺骨交替计数器
local finisherCount = 0

-- 复用运行时表（避免每帧创建3个表字面量，减少GC压力）
local _rt = { opener = {}, vp1 = {}, vp2 = {} }

-- 诊断器可见性（2026-11-03）：暴露状态机与战斗起点，供 /lyc vanish 读取
LiuyueChrono._vs = _vs

local combatStartTime

-- ==================== 消失爆发状态机 ====================
-- 状态标志（非潜行脱战时重置；消失/伺机标志均由实际CD派生，按漏推荐不置位，下帧自动重试）

-- 暗影步爆发锁（释放后锁出血，5星刺骨解锁）

-- 能量获取速度追踪（用于动态调整暗舞/池化阈值）

-- 技能锁标记（起手阶段强制false，起手完成后生效）
local _locks = { tricks = false, shadowStep = false, vanish = false, premeditation = false }

-- 自动保命：被近战物理攻击时间追踪（供闪避判断）
-- 双时间戳：倒数第二次被打也在2秒内 = 2秒内挨了2次以上（持续挨打）
local lastPhysicalHitTime = 0
local prevPhysicalHitTime = 0
-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local defenseFrame = CreateFrame("Frame")
defenseFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
defenseFrame:RegisterEvent("ENCOUNTER_END")
defenseFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
defenseFrame:SetScript("OnEvent", function(_, event)
    if event ~= "COMBAT_LOG_EVENT_UNFILTERED" then
        aranWreathUntil = 0
        return
    end
    local subtlety = LiuyueChrono:IsSpecListening("subtlety")
    local enc = LiuyueChrono.currentEncounterID
    if not subtlety and not ((enc == 658 or enc == 100658)
        and (LiuyueChrono._currentSpecKey == "combat" or LiuyueChrono:IsSpecListening("combat"))) then return end
    if not CombatLogGetCurrentEventInfo then return end
    local _, subevent, _, _, _, _, destGUID, _, p9, p10, p11, p12 = CombatLogGetCurrentEventInfo()
    if (subevent == "SPELL_CAST_START" or subevent == "SPELL_CAST_SUCCESS")
        and (p9 == ARAN_WREATH_CAST or p10 == ARAN_WREATH_CAST
            or p11 == ARAN_WREATH_CAST or p12 == ARAN_WREATH_CAST) then
        -- 兼容简化/标准 CLEU 布局。施法成功后从火环落地重新计时。
        local duration = subevent == "SPELL_CAST_SUCCESS" and ARAN_WREATH_DURATION or ARAN_WREATH_CAST_TIMEOUT
        aranWreathUntil = math.max(aranWreathUntil, GetTime() + duration)
        return
    end
    if not subtlety or (subevent ~= "SWING_DAMAGE" and subevent ~= "SWING_MISSED") then return end
    playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存
    if destGUID ~= playerGUID then return end
    prevPhysicalHitTime = lastPhysicalHitTime
    lastPhysicalHitTime = GetTime()
end)

-- ==================== 加亚莱幼崽观察帧（10-22 吸纳风引 BurstJanalaiObserver）====================
-- 第二通道伺机待发门控：加亚莱(enc1191)本场累计看到28只不同幼崽(NPC23598)才放行伺机待发(重置BF开第二个BF)，
-- 让第二个BF贴合刷怪波次（更多幼崽在场→BF顺劈价值更高）。忠实复刻风引：完整GUID去重(第6段解析NPC ID)、
-- 死亡不扣数、ENCOUNTER_START/END清零、无reload恢复；观察源=nameplate(NAME_PLATE_UNIT_ADDED)+CLEU(source/dest GUID都喂)。
-- 计数条件额外兜底 LiuyueChrono.currentEncounterID==1191：防魔改服 ENCOUNTER_START 不 firing 时漏计。
-- 消费点在 delayedBF 块的 sceneForcePreparation（~L3252），带 dBFFallback 时间兜底，计数失败也不永久锁死伺机待发。
local JANALAI_ENC_ID = 1191
local JANALAI_WHELP_NPC = 23598
local JANALAI_WHELP_GATE = 28
local _janalaiSeen = {}   -- GUID去重集（仅观察帧+JanalaiObserveHatchling共享此upvalue，不进GetNextSpell预算）

local function JanalaiObserveHatchling(guid)
    if type(guid) ~= "string" then return end
    local npcID = tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$"))
    if npcID == JANALAI_WHELP_NPC and not _janalaiSeen[guid] then
        _janalaiSeen[guid] = true
        _vs.janalaiWhelpCount = (_vs.janalaiWhelpCount or 0) + 1
    end
end

local janalaiObserver = CreateFrame("Frame")
janalaiObserver:RegisterEvent("ENCOUNTER_START")
janalaiObserver:RegisterEvent("ENCOUNTER_END")
janalaiObserver:RegisterEvent("NAME_PLATE_UNIT_ADDED")
janalaiObserver:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
janalaiObserver:SetScript("OnEvent", function(self, event, ...)
    if event == "ENCOUNTER_START" then
        local encounterID = ...
        _vs.janalaiEncID = (type(encounterID) == "number" and encounterID > 0) and encounterID or 0
        _janalaiSeen = {}
        _vs.janalaiWhelpCount = 0
        return
    elseif event == "ENCOUNTER_END" then
        _vs.janalaiEncID = 0
        _janalaiSeen = {}
        _vs.janalaiWhelpCount = 0
        return
    end
    -- 高频事件先过敏锐监听门（对齐 defenseFrame），再过滤非加亚莱战斗（绝大多数战斗在此廉价短路）
    if not LiuyueChrono:IsSpecListening("subtlety") then return end
    if _vs.janalaiEncID ~= JANALAI_ENC_ID
        and (LiuyueChrono.currentEncounterID or 0) ~= JANALAI_ENC_ID then return end
    if event == "NAME_PLATE_UNIT_ADDED" then
        local unit = ...
        JanalaiObserveHatchling(UnitGUID(unit))
    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        if not CombatLogGetCurrentEventInfo then return end
        local _, _, _, sourceGUID, _, _, _, destGUID = CombatLogGetCurrentEventInfo()
        JanalaiObserveHatchling(sourceGUID)
        JanalaiObserveHatchling(destGUID)
    end
end)

-- TTL档位评估
local lastTTLEval = -100                 -- 上次TTL评估时间
local currentTier = nil                  -- 当前存活档位（0-5）

-- 雷纳塔基饰品连招状态（0:未触发, 1:饰品已用, 2:伏击已用）
local trinketComboStep = 0

local PM = LiuyueChrono.PotionManager
local VP = LiuyueChrono.VanishPlanner

-- 暗影之舞就绪时间戳（用于 8s 强制释放兜底）
local shadowDanceReadyTime = nil

-- 切割兜底计时器：切割断了或快断时开始计时，超过1.5秒用当前星补
local sndFallbackTimer = nil

-- AOE剑刃乱舞切割等待计时器
local sndWaitStart = nil

-- ==================== TTL档位评估 + 暗舞完成检测 ====================
-- 档位定义：
-- 0: TTL≤25秒(极速)  0.5: 25<TTL≤38(短战)
-- 1: 38<TTL≤55  2: 55<TTL≤90
-- 3: 90<TTL≤135  4: 135<TTL≤180  5: 180<TTL≤230
local function EvalTTLTier(targetDeadTime)
    if targetDeadTime <= 25 then return 0
    elseif targetDeadTime > 25 and targetDeadTime <= 38 then return 0.5
    elseif targetDeadTime > 38 and targetDeadTime <= 55 then return 1
    elseif targetDeadTime > 55 and targetDeadTime <= 90 then return 2
    elseif targetDeadTime > 90 and targetDeadTime <= 135 then return 3
    elseif targetDeadTime > 135 and targetDeadTime <= 180 then return 4
    elseif targetDeadTime > 180 and targetDeadTime <= 230 then return 5
    else return 5 end  -- TTL>230或无法判定，按最长战斗处理
end

-- 每10秒重新评估TTL档位，处理档位切换
local function UpdateTTLTier(combatTime, targetDeadTime)
    if combatTime - lastTTLEval < 10 and currentTier then
        return currentTier
    end
    lastTTLEval = combatTime
    local newTier = EvalTTLTier(targetDeadTime)

    if currentTier ~= newTier then
        -- TTL大幅暴跌（≥2档→0/0.5档）：强制解锁切换
        if currentTier and newTier <= 0.5 and currentTier >= 2 then
            _locks.tricks = false
            _locks.shadowStep = false
            _locks.vanish = false
            _locks.premeditation = false
            currentTier = newTier
        -- 已上锁等待中：本轮不切换
        elseif not (_locks.tricks or _locks.shadowStep or _locks.vanish) then
            currentTier = newTier
        end
        -- 上锁中且未暴跌：保持当前档位
    end

    return currentTier or newTier
end

-- 检测暗影之舞完整爆发结束（ShadowDanceDur从>0变为0）
local function UpdateShadowDanceComplete(shadowDanceDur)
    if shadowDanceDur > 0 then
        _vs.shadowDanceWasActive = true
    elseif _vs.shadowDanceWasActive then
        -- 暗舞刚结束
        _vs.shadowDanceComplete = true
        _vs.shadowDanceWasActive = false
        trinketComboStep = 0  -- 重置饰品连招
    end
end

-- ==================== 消失爆发前置过滤 + 伺机待发独立模块 ====================

-- 消失爆发全局前置校验
local function CanRunVanishBurst(params)
    local inBossFight = params.inBossFight
    local ShadowDanceDur = params.ShadowDanceDur
    local inEnergySave = params.inEnergySave
    local SnDDur = params.SnDDur
    local EADur = params.EADur
    local Energy = params.Energy
    local StealthDur = params.StealthDur

    if not inBossFight then return false end          -- 必须BOSS战
    if ShadowDanceDur > 0 then return false end       -- 暗舞激活中不打消失
    if inEnergySave then return false end             -- 暗舞储能阶段不打消失
    if SnDDur <= 0 then return false end              -- 切割必须存在
    if Energy < 60 then return false end              -- 能量门槛 60
    if StealthDur > 0 then return false end           -- 潜行状态不打消失
    return true
end

-- Boss临死收尾终结技选择：TTD<=2秒用毒伤代替刺骨
-- 毒伤需目标带致命毒药DOT才可释放（否则技能是灰的），IsUsableSpell 实锤可用性，
-- 不可用则回退刺骨；仅临死最后一击生效，不影响常规斩杀阶段
local function GetLastHitFinisher(ID, TargetDeadTime)
    if TargetDeadTime <= 2 and IsUsableSpell(ID.Envenom) then
        return ID.Envenom
    end
    return ID.Eviscerate
end

-- 伺机待发独立释放条件判定
local function CanCastPreparation(params)
    local PreparationCD = params.PreparationCD
    local CastWindow = params.CastWindow
    local ShadowDanceDur = params.ShadowDanceDur
    local StealthDur = params.StealthDur
    local GarroteDur = params.GarroteDur
    local ShadowstepCD = params.ShadowstepCD
    local SnDDur = params.SnDDur
    local EADur = params.EADur
    local tier = params.tier
    local autoAOE = params.autoAOE

    if _vs.flagPrepUsedAfterVanish then return false end     -- 伺机待发已使用
    if PreparationCD > CastWindow then return false end  -- CD未转好
    if not _vs.flagFirstVanishUsed then return false end     -- 首轮消失必须已释放
    -- AOE模式：暗舞不释放，绕过暗舞完成检查
    if not autoAOE then
        if not _vs.shadowDanceComplete then return false end -- 暗舞必须完整爆发结束
    end
    if ShadowDanceDur > 0 then return false end          -- 暗舞激活中不释放
    if StealthDur > 0 then return false end              -- 潜行状态不释放
    -- Tier 0/AOE模式：绕过锁喉DOT和暗影步检查
    if tier ~= 0 and not autoAOE then
        if GarroteDur > 0 then return false end              -- 绞喉DOT未结束不释放
        if ShadowstepCD <= CastWindow then return false end  -- 暗影步必须在CD中
    end
    if SnDDur <= 0 then return false end                 -- 切割必须存在
    return true
end

-- ==================== 常规循环消失：窗口表机制（替换旧兜底25s首次/20s间隔）====================
-- 窗口锚定饰品ICD 45秒循环，宽度8秒 = 嫁祸BUFF 10秒 - 连招预留2秒
-- 轮次计数复用 _vs.vanishCastCount（CD起跳派生，手动施放也计入）
-- 不受影响：场景路径 / VP计划 / TTL档位 / 临死兜底块；伺机待发保持原规则
local VANISH_WINDOWS = {
    { s = 20,  e = 28 },   -- 第1轮：首次消失（不hold嫁祸、不做饰品同步）
    { s = 45,  e = 53 },   -- 第2轮：饰品ICD循环1
    { s = 90,  e = 98 },   -- 第3轮：饰品ICD循环2
    { s = 135, e = 143 },  -- 第4轮：饰品ICD循环3
    { s = 180, e = 188 },  -- 第5轮：饰品ICD循环4
    { s = 225, e = 233 },  -- 第6轮
    { s = 270, e = 278 },  -- 第7轮
    { s = 315, e = 323 },  -- 第8轮
    { s = 360, e = 368 },  -- 第9轮
    { s = 405, e = 413 },  -- 第10轮
    { s = 450, e = 458 },  -- 第11轮
    { s = 495, e = 503 },  -- 第12轮
    { s = 540, e = 548 },  -- 第13轮
    { s = 585, e = 593 },  -- 第14轮（10分钟上限）
}
local VANISH_HOLD_PRE = 15      -- 窗口下限前的嫁祸hold区长度（秒）
local VANISH_WINDOW_GRACE = 3   -- 窗口上限后的连招执行缓冲（秒）
local VANISH_MIN_GAP = 12       -- 相邻两次消失最小间隔（秒）：计划外/手动消失后，下一轮窗口下限须在其后至少此值，防贴脸重叠

-- 查找当前轮次窗口：从round起第一个上限(+缓冲)未过的窗口
-- 窗口错过/消失CD未就绪自动落到后续窗口（保护兜底）
-- windows参数：VP计划吸附后的窗口列表；缺省用常规 VANISH_WINDOWS
-- minStart参数：窗口下限不得早于此战斗时点（=上次消失+VANISH_MIN_GAP），跳过与上次消失贴脸的窗口
local function GetVanishWindowIdx(round, combatTime, windows, minStart)
    windows = windows or VANISH_WINDOWS
    for i = round, #windows do
        if windows[i].e + VANISH_WINDOW_GRACE >= combatTime
            and windows[i].s >= (minStart or 0) then
            return i
        end
    end
    return nil
end

-- 嫁祸hold判定：[窗口下限-15秒, 下限)内压制常规嫁祸（DI替换/起手全局嫁祸），攒住等饰品触发同步
-- 生效条件：窗口2起 + 消失本窗口够得到（CD窗口内转好，或伺机未用且就绪可重置）+ 有受监控饰品
-- 例外放行：饰品BUFF已生效且BUFF能带进窗口（10秒BUFF，下限-8秒起）→ 立即释放同步
local function CalcTricksHold(params)
    if not params.inCombat then return false end
    if not CS:Has45sTrinket() then return false end
    local planWins = params.planWindows
    -- 常规路径第2轮起才hold（首轮与起手嫁祸冲突）；VP计划窗口的嫁祸同样攒给饰品同步，首轮也参与
    if not planWins and _vs.vanishCastCount < 1 then return false end
    local combatTime = params.combatTime
    local windows = planWins or VANISH_WINDOWS
    local idx = GetVanishWindowIdx(_vs.vanishCastCount + 1, combatTime, windows,
        (_vs.lastVanishTime or 0) + VANISH_MIN_GAP)
    if not idx or (idx < 2 and not planWins) then return false end
    local w = windows[idx]
    if combatTime < w.s - VANISH_HOLD_PRE or combatTime >= w.s then return false end
    local reachable = params.VanishCD <= (w.e - combatTime)
        or (not _vs.flagPrepUsedAfterVanish and params.PreparationCD <= params.CastWindow)
    if not reachable then return false end
    if (params.TrinketDur or 0) > 0 and combatTime >= w.s - 8 then return false end
    return true
end

-- 暗影步hold判定：消失爆发窗口前10秒起压制「常规」暗影步（优先级4的-209暗影步刺骨宏 /
-- 优先级5的暗影步爆发连招），把暗影步留给「嫁祸+消失+暗影步锁喉/伏击」爆发，避免爆发前
-- 暗影步被常规刺骨/连招提前吃掉（用户痛点：马上要开嫁祸+消失+暗影步爆发，结果暗影步先交了）。
-- 窗口解析复用嫁祸hold同款（VP计划窗口优先，否则常规 VANISH_WINDOWS），与实际消失时机对齐。
-- 与嫁祸hold的三点区别：①提前量10秒（非15）；②不要求45秒饰品（每个消失爆发都要保暗影步）；
-- ③首轮(window1)也hold。消失实际打出后 vanishCastCount 递增 → idx 跳到下一窗口 → hold自然释放。
local VANISH_SS_HOLD_PRE = 10   -- 窗口下限前的暗影步hold区长度（秒）
local function CalcShadowStepHold(params)
    if not params.inCombat then return false end
    if not params.enableVanish then return false end   -- 关闭消失则无爆发可保，不hold
    local combatTime = params.combatTime
    local windows = params.planWindows or VANISH_WINDOWS
    local idx = GetVanishWindowIdx(_vs.vanishCastCount + 1, combatTime, windows,
        (_vs.lastVanishTime or 0) + VANISH_MIN_GAP)
    if not idx then return false end
    local w = windows[idx]
    -- hold区：[窗口下限-10秒, 窗口上限+缓冲]。消失打出后 vanishCastCount 递增，idx 自动跳到下一窗口释放
    if combatTime < w.s - VANISH_SS_HOLD_PRE or combatTime > w.e + VANISH_WINDOW_GRACE then return false end
    -- 够得到才hold：消失本窗口内能转好，或伺机未用且就绪可重置；否则hold了也白等，放行常规暗影步
    local reachable = params.VanishCD <= (w.e - combatTime)
        or (not _vs.flagPrepUsedAfterVanish and params.PreparationCD <= params.CastWindow)
    if not reachable then return false end
    return true
end

-- ============================================================
-- 暗影舞窗口保留（2026-11-04）
--   用户问题：前面的循环（刺骨+暗影步）会把暗影步抢走，等暗影舞开的时候
--   暗影步还在 CD，"舞 + 暗影步 + 锁喉"连招直接缺一环。
--   这里在舞就绪前 SHADOWDANCE_HOLD_PRE 秒内保留暗影步。
--   参数缺省安全：调用方不传 hasShadowDance 时返回 false（行为与改动前一致）。
-- ============================================================
local SHADOWDANCE_HOLD_PRE = 7    -- 舞就绪前多少秒开始保留暗影步

local function ShouldHoldForShadowDance(params)
    if not params or not params.hasShadowDance then return false end
    if (params.shadowDanceDur or 0) > 0 then return false end     -- 已经在舞里，不需要保留
    local cd = params.shadowDanceCD
    if not cd then return false end
    if cd > SHADOWDANCE_HOLD_PRE then return false end            -- 舞还远
    -- 暗影步得在舞开之前转好才有意义；转不好就放行（别白留）
    local ssCD = params.ShadowstepCD or 0
    if ssCD > (cd + 2) then return false end
    return true
end

-- 窗口决策诊断：状态变化时输出（消失推荐节流0.8秒），木桩/实战定位轮次与分支
-- lastWinKey：进窗状态按窗口+轮次去重；lastWaitLog：等待类日志节流2秒（签名去重会被交替调用击穿）
local _winDiag = { lastSig = "", lastVanishLog = 0, lastWaitLog = 0, lastWinKey = "" }
local function WinDiag(sig, fmt, ...)
    if not LiuyueChrono.DebugLog then return end
    if sig == _winDiag.lastSig then return end
    _winDiag.lastSig = sig
    LiuyueChrono:DebugLog("VANISH-WIN", fmt, ...)
end

-- ==================== XT-002拆解者心脏场景锁存（脱战重置见 combat reset 块）====================
-- 心脏 unit 出现→Seen 锁存；心脏死→Done 切常规；本体消失(≤75%)放嫁祸→TricksUsed。
-- xtHeartPhase 每帧由 XtDetectHeart() 更新，供模块级 VanishDIAligned/ShouldUseAmbush 读取
-- （心脏期特殊：先消失再死印、消失连招走伏击）——模块级函数取不到 GetNextSpell 内 local，故用文件级。
local xtHeartSeen, xtHeartDone, xtTricksUsed = false, false, false
local xtHeartPhase = false
local XT_HEART_NAME = "拆解者之心"

-- ==================== 死印对齐门控（消失硬门控）====================
-- 机制：敏锐大师(MoS)激活时使死亡印记(DI)最终伤害+20%；消失→潜行→触发MoS。
-- 用户要求（硬门控）：释放消失的条件必须有死亡印记存在——死印在身才消失，让DI引爆
-- 落在MoS窗口内吃到+20%。死印不在身则不放消失，等常规循环把死印补上再消失；窗口
-- 错过由GetVanishWindowIdx自动滑到后续窗口，不因超时/窗口上限强制放行（不再妥协）。
-- 返回 true=可消失 / false=死印不在身，暂不消失。DIDur为nil（旧调用未传）时不门控。
-- atDeadline参数保留以兼容调用点，但死印硬门控优先，不再据其强制放行。
local function VanishDIAligned(DIDur, atDeadline)
    if xtHeartPhase then return true end  -- XT-002心脏期：先消失再死印（心脏极短，绕过死印对齐门控）
    if DIDur == nil then return true end
    return DIDur > 0 or DIDur == -1       -- 死印存在（含-1时间未知）才放行消失
end

-- ============ 消失连招裁决：打伏击还是挂锁喉（09-13 三处路径统一口径）============
-- 用户实测坑：Boss 都快死了，消失之后还是推锁喉。
-- 真因不是门控丢了，而是门控写错了分支——TTD 判据原先只出现在「暗影步不可用」的降级
-- 分支里，而「暗影步可用」的主分支直接 `useAmbush and -212 or -206` 短路返回。
-- Boss 快死时暗影步通常是好的，必然走主分支 → 推 -206（预谋+暗影步+锁喉）。
-- 锁喉完整时长 18 秒，Boss 跑不完则剩余跳数总伤不如一发伏击，白丢一个 GCD 和一次潜行。
-- 雪上加霜：三处路径的 useAmbush 定义还各不相同——GetVanishBurstSpell 内引用的
-- BladeFlurryCD 从未解构、调用方也没传 → 恒为 nil → 连乱舞期都走锁喉宏。
-- 判据各不相同才会「修一处漏两处」，故统一收敛到本函数，三条路径共用。
-- 入参缺省安全：字段为 nil（旧调用未传）时该条判据自动跳过，不会 nil 比较报错。
-- 2026-10 用户定案 → 2026-10-24 细化：仅科隆加恩（encounter 749，左右手）+ 剑刃乱舞天赋 → 消失后一律锁喉、不用伏击。
-- 理由：科隆加恩固定正面、无后背，伏击的「背后」要求实战不成立；剑舞敏主手又常非匕首。
-- 锁喉（本服 1284409）不查朝向，恒可放。原口径误覆盖全奥杜尔(744-757)，现按用户定案收窄到只有科隆加恩(749)。
-- 例外 XT-002 心脏期：xtHeartPhase 提前 return false（现 enc==749 已天然排除 747，保留作兜底）。
local function UlduarBFGarroteOnly()
    if xtHeartPhase then return false end
    -- 2026-11-02 用户定案：不再要求「剑刃乱舞天赋」。
    -- 战敏（剑舞）与毒敏两种敏锐贼打科隆加恩都走锁喉——该 boss 固定正面、没有后背，
    -- 伏击（48691）要求背后，实战打不出来；锁喉（本服 1284409）不查朝向，恒可放。
    -- 范围仍只有 enc 749（科隆加恩），其它 boss / 其它场景逻辑不受影响。
    local enc = LiuyueChrono.currentEncounterID or 0
    return enc == 749
end

-- 消失连招后续技能可放性检查（2026-10 用户定案）：伏击/锁喉放不出来（CD中 / 超近战范围且无暗影步贴脸）
-- → 返回 false，调用方跳过本连招步、继续施放后续技能，避免每帧推放不出的技能卡死空转。
-- 超范围但暗影步可用不算放不出：-206/-212 宏内含暗影步先贴脸再上锁喉/伏击。
local function VanishFollowupCastable(useAmbush, ID, ShadowstepCD, CastWindow, noShadowStep)
    local spellID = useAmbush and ID.Ambush or ID.Garrote
    local name = LiuyueChrono.Util.SpellName(spellID)
    if not name then return false end
    -- [10-22 修复] GetSpellCD 是 CS(CombatState) 的方法（CombatState L62），裸调解析到全局 nil
    -- → 消失连招可放性检查每次触发即报 "attempt to call a nil value"。补 CS: 前缀。
    if (CS:GetSpellCD(spellID) or 0) > 0 then return false end
    if IsSpellInRange(name, "target") == 0 then
        local ssOK = ShadowstepCD and ShadowstepCD <= (CastWindow or 0)
            and not IsShadowStepBlocked() and not noShadowStep
        if not ssOK then return false end
    end
    return true
end

-- ============ 消失前斗篷门（2026-10-25 用户定案）============
-- 埃基尔松（ZA1，enc 1189）/菲米斯（SWP，enc 726）：Boss AoE 魔法伤害会把消失炸破潜行，
-- 消失连招整套白丢。各「进攻连招」消失出口交出消失前，若斗篷未在身且 CD 就绪，
-- 先推荐暗影斗篷（魔法免疫5秒覆盖消失+潜行连招），下一帧斗篷在身再交消失。
-- 不拦截场景躲技能消失（sceneForceVanish 出口，延迟躲=死）；布鲁塔卢斯/祖尔金
-- 时间轴消失不在名单 Boss 上，天然不受影响。
-- 斗篷在 CD（本场已提前消费）→ 不憋消失直接放行，宁冒破潜风险不错过整窗。
local CLOAK_GATE_ENC = { [1189] = true, [726] = true }
local function IsCloakGateBoss()
    local enc = LiuyueChrono.currentEncounterID or 0
    if CLOAK_GATE_ENC[enc] then return true end
    local tn = CS:UnitNameCached("target") or ""
    return tn == "埃基尔松" or tn == "菲米丝" or tn == "菲米斯"
end
local function CloakGateVanish(spellID, win)
    local SID = LiuyueChrono.APL.ID   -- 共享 ID 表（与 GetNextSpell 内 local ID = APL.ID 同源）
    if spellID ~= SID.Vanish or not IsCloakGateBoss() then return spellID end
    if (CS:GetBuff("player", SID.CloakOfShadows, "HELPFUL|PLAYER") or 0) > 0 then return spellID end
    if IsSpellKnown(SID.CloakOfShadows) and (CS:GetSpellCD(SID.CloakOfShadows) or 0) <= (win or 0) then
        return SID.CloakOfShadows
    end
    return spellID
end

local function ShouldUseAmbush(p)
    local wantAmbush = false
    -- ⓪ XT-002心脏期：强制伏击（消失连招走伏击不走锁喉）——心脏期极短，锁喉18秒跑不完；
    --    用户实测「拆解者之心」可背刺伏击。仍受下方⓪一票否决（主手非匕首→退回锁喉）。
    if xtHeartPhase then wantAmbush = true
    -- ① 乱舞期：AOE 靠刀扇攒星，不需要锁喉
    elseif p.BladeFlurryCD and p.BladeFlurryCD > (p.CastWindow or 0) then wantAmbush = true
    -- ② Boss 跑不完锁喉完整 18 秒 → 打伏击。取 20 秒是给 GCD 与能量恢复抖动留余量。
    --    旧口径里的 (HpPct<=35 and TTD<=20) 是本条真子集，已合并删除
    elseif p.TargetDeadTime and p.TargetDeadTime <= 20 then wantAmbush = true
    -- ③ 短战档（tier 0/0.5：整场战斗≤38秒）→ 锁喉注定跑不完
    elseif p.currentTier == 0 or p.currentTier == 0.5 then wantAmbush = true
    end
    -- ⓪ 一票否决（09-13 补，两条都是「伏击根本打不出来」的硬约束）：
    -- (a) 主手不是匕首。伏击要求「主手匕首 + 潜行 + 背后」，锁喉只要求后两项。
    --     剑刃乱舞敏锐贼走战斗系天赋，主手常用剑/拳套/锤。
    -- (b) 不背刺名单 Boss（塔迪乌斯正负极跑位 / 科隆加恩固定正面），站不到背后。
    --     本服锁喉是自定义技能 1284409（非暴雪原版编号，参见 WAHost 的 IsSpellKnown
    --     豁免表与「本服自定义技能 ID」注释），不检查朝向；
    --     伏击 48691 是标准 ID，仍然要求背后 → 名单 Boss 上只有锁喉打得出来。
    -- 历史坑：本条原写成「NoBackList → return true（打伏击）」，方向完全相反
    -- （原码：not IsMainHandDagger() or NoBackList[...] → ID.Garrote），且本文件 L125
    -- 只保留了名单数据、丢了原注释「站不到背后的：换成不看朝向的那一个」，才让反向
    -- 写法看上去自洽。两个方向里锁喉永远是限制更少、更安全的那个。
    -- 写成末尾否决而非函数开头：GetInventoryItemID+GetItemInfo 比上面几条纯数值比较贵，
    -- 让 wantAmbush 为假时整条短路跳过。本函数在模块级，取不到 GetNextSpell 内的 local APL。
    if wantAmbush and (not LiuyueChrono.APL:IsMainHandDagger()
        or (p.targetName and NoBackList[p.targetName])) then return false end
    -- ④ 奥杜尔+剑刃乱舞天赋（2026-10 用户定案）：消失后一律锁喉，不用伏击（理由见 UlduarBFGarroteOnly）。
    if wantAmbush and UlduarBFGarroteOnly() then return false end
    return wantAmbush
end

-- 锁喉在场感知级联（2026-10-22，治「消失后发呆」）：锁喉已新鲜在场时继续每帧推锁喉宏
-- 只会原地刷新DOT——不生星、不破潜、无进展，按压看起来就是发呆。奥杜尔剑舞锁喉-only
-- （UlduarBFGarroteOnly）关掉伏击路径后此问题暴露：预谋+锁喉=3星后连招无出口。
-- 级联：伏击（仅裁决允许时）→ 刺骨破潜回常规循环（有星就打，防发呆优先于攜满5星）
-- → AOE模式刀扇（不破潜攜星）→ 无星可花时维持锁喉宏等能量（宏内自动序列，短暂空窗可接受）。
-- 定义位置必须在 ShouldUseAmbush 之后（Lua5.1 local 函数前向引用会被编译成全局查找→运行时nil）。
local function StealthComboCascade(p)
    local ID = p.ID
    local energy = p.Energy or 0
    -- ① 伏击：仅裁决允许（奥杜尔锁喉-only / 非匕首 / 不背刺名单时被否，不会绕回伏击）
    -- [10-22 修复] 同上：GetSpellCD 须走 CS: 方法，裸调为全局 nil。
    if ShouldUseAmbush(p) and (CS:GetSpellCD(ID.Ambush) or 0) <= 0 then
        if IsSpellInRange(LiuyueChrono.Util.SpellName(ID.Ambush) or "", "target") == 1 then
            return ID.Ambush
        end
        if p.ShadowstepCD and p.ShadowstepCD <= (p.CastWindow or 0)
            and not IsShadowStepBlocked() and not p.sceneTocNoShadowStep then
            return -212  -- 暗影步伏击宏（预谋+暗影步+伏击）
        end
    end
    -- ② 刺骨破潜：有星即打，连招闭环回常规循环
    if (p.CP or 0) >= 1 and energy >= 35 then
        return ID.Eviscerate
    end
    -- ③ AOE模式刀扇攜星（不破潜）；单体不推，防误醒控场小怪
    if p.autoAOE and energy >= 35 then
        return ID.FanOfKnives
    end
    return nil
end

-- 窗口流程主函数：阶段A潜行连招接管 + 阶段B窗口决策（饰品先行→嫁祸跟随→分支判定→消失）
local function GetWindowVanishSpell(params)
    local ID = params.ID
    local combatTime = params.combatTime
    local VanishCD = params.VanishCD
    local CastWindow = params.CastWindow
    local StealthDur = params.StealthDur
    local ShadowstepCD = params.ShadowstepCD
    local DIDur = params.DIDur  -- 死印门控用（nil=不门控，兼容未传DIDur的旧调用）

    -- 阶段A：在潜行中（消失刚释放）连招接管
    if StealthDur > 0 and VanishCD > CastWindow then
        -- 09-13：裁决统一走 ShouldUseAmbush（Boss快死/乱舞期/短战档/不背刺名单→伏击）。
        -- 此前本路径完全没有任何 TTD 判据，Boss 快死也照样推锁喉宏。
        local useAmbush = ShouldUseAmbush(params)
        -- 2026-10：后续技能放不出（伏击/锁喉 CD中或超范围无暗影步）→ 跳过连招，继续后续技能（用户定案）
        if not VanishFollowupCastable(useAmbush, ID, ShadowstepCD, CastWindow, params.sceneTocNoShadowStep) then return nil end
        -- 【10-22】锁喉已新鲜在场 → 级联推进（伏击→刺骨破潜→刀扇），不再原地刷新锁喉（治消失后发呆）
        if not useAmbush and (params.GarroteDur or 0) > 2 then
            local casc = StealthComboCascade(params)
            if casc then return casc end
        end
        -- TOC1 P3无踉跄晕眩时禁暗影步，降级裸锁喉/伏击
        if ShadowstepCD and ShadowstepCD <= CastWindow and not IsShadowStepBlocked() and not params.sceneTocNoShadowStep then
            return useAmbush and -212 or -206  -- 伏击:暗影步伏击宏 / 锁喉:暗影步锁喉宏
        else
            return useAmbush and -213 or -207  -- 伏击:纯伏击宏 / 锁喉:纯锁喉宏
        end
    end

    -- 阶段B：窗口决策
    -- 09-13 补 sceneHoldBurst（近战真空窗口，菲米丝 63-170s 飞行）：调用点 L3648 的外层条件
    -- 是「独立于burstAllowed」的常规循环消失，此前不受任何场景压制标记约束。菲米丝起飞前
    -- 10 秒（53s 起 timeToDT<=10 置位）会把消失交出去，紧接着 107 秒飞行阶段把潜行与后续
    -- 连招整段吞掉，消失 CD 也大半废在空中。
    -- 放在阶段B 而非函数头/调用点：阶段A 是「消失已放出、潜行中接连招」，玩家可能恰好在
    -- 53s 前就潜行了，此时必须继续把连招打完，不能反过来卡在原地不推荐。
    if params.sceneHoldVanish or params.sceneVanishTL or params.sceneHoldBurst then return nil end
    -- 09-13 撤销：本函数是「定时窗口机制」的出口，**不查 VanishBlacklist**——这是分层设计，不是遗漏。
    -- 当天曾以「黑名单只在 GetVanishBurstSpell（TTL档位爆发）与临死倾泻两处生效，等于这 9 个 Boss 上
    -- 常规循环的消失从来没被拦过」为由在此补过一道检查，结果把萨菲隆（用户口中的「冰龙」）
    -- 第 1 轮 20-28 秒窗口的「嫁祸→消失→连招」整条拦死，用户实测立即报告回归。
    -- 分层依据：黑名单拦的是两条**激进路径**——临死倾泻（Boss 快死时倾倒全部资源）与 TTL 档位爆发，
    -- 这两处的消失是「额外多交一次」，在目标敏感 Boss（消失清仇恨会触发换目标/飞行/机制错乱）上净亏。
    -- 而窗口机制是盗贼按 45 秒饰品 ICD 对齐的**常规节奏**，一整场只有固定 14 轮，拦掉它等于改掉
    -- 循环骨架，代价远大于收益。TOC1 冰吼同样在黑名单里，它的突破走 sceneForceVanish 直达
    -- （见 beastPhases 场景块），不经本函数，所以撤销不影响 P3「重型撞击读条内消失躲冲撞」。
    -- params.sceneTocP3 与 params.targetName 保留传递：前者是 TOC1 定向突破的口径标记，
    -- 后者供 ShouldUseAmbush 查 NoBackList 用，都不是为这道已撤销的检查而传。
    if VanishCD > CastWindow then return nil end

    local round = _vs.vanishCastCount + 1
    local windows = params.planWindows or VANISH_WINDOWS
    local idx = GetVanishWindowIdx(round, combatTime, windows,
        (_vs.lastVanishTime or 0) + VANISH_MIN_GAP)
    if not idx then return nil end  -- 超过10分钟上限
    local w = windows[idx]
    -- 进窗状态：仅在窗口/轮次变化时输出一次
    local winKey = idx .. "r" .. round
    if winKey ~= _winDiag.lastWinKey then
        _winDiag.lastWinKey = winKey
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("VANISH-WIN", "轮次%d 窗口%d[%d-%d] t=%.0fs vanCD=%.1f trCD=%.1f trDur=%.1f",
                round, idx, w.s, w.e, combatTime, VanishCD, params.minTrinketCD or -1, params.TrinketDur or 0)
        end
    end
    if combatTime < w.s then return nil end  -- 窗口前（含hold区）：等待

    -- 能量闸门：进潜行后锁喉45能/伏击50能必须立刻打出
    -- 【能量预留 10-22】窗口已开(过L792)+消失就绪(过L775)、只差能量时分两种：
    --   · 死印已对齐 → 第二返回值 poolHold=true，请上层「憋能量」(推普攻不泄能)到45 立刻消失；
    --   · 死印没上身 → 不憋(仍 return nil)，让常规循环照常攒星→补死印。死印是消失硬门控
    --     (VanishDIAligned，用户定案「不再妥协」)，一味憋能量会饿死星数/死印，消失反而永远等不到对齐。
    --   旧设计两种情况都只 return nil 让位循环、循环把能量泄光 → 消失每帧被本闸门挡回、窗口整段空过
    --   (实测窗1-3 能量恒14~40 全空过，消失拖到窗4 t=138s 才因5星打终结技能量自然涨到63 才放出)。
    --   与既有 CalcSSHold(窗口前留暗影步)同思路，补齐「窗口留能量」。
    if (params.Energy or 0) < 45 then
        if VanishDIAligned(DIDur, combatTime > w.e) then
            -- 憋能量诊断（节流2s，与等饰品/等暗影步共用 lastWaitLog）：便于日志核对「窗口内消失就绪、
            -- 死印已对齐、正把能量憋到45」，区别于旧版被能量闸门静默挡回、窗口整段空过。
            if GetTime() - _winDiag.lastWaitLog > 2 then
                _winDiag.lastWaitLog = GetTime()
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-WIN", "窗口%d憋能量 e=%.0f di=%.1f t=%.0fs",
                        idx, params.Energy or 0, DIDur or 0, combatTime)
                end
            end
            return nil, true
        end
        return nil
    end
    -- 剩余时间不足以覆盖连招收益（≤15秒由临死兜底块先行接管，此处二防线）
    if (params.TargetDeadTime or 999) < 12 then return nil end

    local atDeadline = combatTime > w.e  -- 上限兜底：强开，不再等同步
    local ToTDur = params.ToTDur or 0
    local tricksUsable = params.tricksEnabled and params.hasValidFocus

    -- 首轮窗口：旧规则（嫁祸CD好先嫁祸；嫁祸已挂或不可用则消失；上限到达强开）
    -- VP计划窗口已吸附到饰品ICD循环，首轮也走同步分支，不走此豁免
    if idx == 1 and not params.planWindows then
        if tricksUsable and ToTDur <= 0 and params.TricksOfTradeCD <= CastWindow
            and LiuyueChrono.APL:IsInGroup() and not atDeadline then
            return -208
        end
        if atDeadline or not tricksUsable or ToTDur > 0 then
            if not VanishDIAligned(DIDur, atDeadline) then return nil end  -- 死印门控：未对齐短暂等待
            if GetTime() - _winDiag.lastVanishLog > 0.8 then
                _winDiag.lastVanishLog = GetTime()
                WinDiag("v1", "首轮→消失 t=%.0fs atDL=%s tricksUsable=%s", combatTime,
                    tostring(atDeadline), tostring(tricksUsable))
            end
            return CloakGateVanish(ID.Vanish, CastWindow)
        end
        return nil
    end

    -- 第2轮起：饰品同步流程（先等饰品触发，再放嫁祸，双BUFF齐 → 消失）
    local TrinketDur = params.TrinketDur or 0
    local hasTrinket = params.hasTrinket
    -- 【10-22】灰暗的纳鲁薄片对齐：概率触发+叠层型（战斗专注20秒，每攻击+108AP叠至10层），
    -- 与裁决/伟大「ICD到点即触发」不同。口径：叠层≥6（AP接近满层）或剩余≤9秒（后半段，
    -- 连招2-3个GCD恰好吃满层尾段）→ 放行消失；层低且时间充裕 → 等叠层成长，上限窗口-2秒
    -- （概率饰品不能像ICD型那样死等，到上限就在窗口内强开）；buff不在场 → 走原45s ICD等待逻辑。
    local naruRem = params.naruRem or 0
    local naruEquipped = params.naruEquipped
    local naruAligned = naruEquipped and naruRem > 0
        and ((params.naruStacks or 0) >= 6 or naruRem <= 9)
    if hasTrinket and TrinketDur <= 0 and not atDeadline and not naruAligned then
        -- 纳鲁在场但叠层未达标且时间充裕 → 等叠层（有界：窗口上限-2秒）
        if naruEquipped and naruRem > 9 and (params.naruStacks or 0) < 6 and combatTime < w.e - 2 then
            if GetTime() - _winDiag.lastWaitLog > 2 then
                _winDiag.lastWaitLog = GetTime()
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-WIN", "窗口%d等纳鲁叠层 rem=%.1f层=%d t=%.0fs 上限=%.0fs",
                        idx, naruRem, params.naruStacks or 0, combatTime, w.e - 2)
                end
            end
            return nil
        end
        -- 饰品未生效：ICD≤5秒 → 等弹性触发；CD还长说明本循环无饰品 → 兜底不等
        -- 等待上限：最多等到窗口上限-2秒（留嫁祸+消失GCD）；饰品迟迟不来就在窗口内开，避免白等延迟
        if (params.minTrinketCD or 999) <= 5 and combatTime < w.e - 2 then
            if GetTime() - _winDiag.lastWaitLog > 2 then
                _winDiag.lastWaitLog = GetTime()
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-WIN", "窗口%d等饰品触发 trCD=%.1f t=%.0fs 上限=%.0fs",
                        idx, params.minTrinketCD or -1, combatTime, w.e - 2)
                end
            end
            return nil
        end
    end

    -- 饰品已生效/无饰品/上限兜底：嫁祸同步点（BUFF缺失且CD就绪 → 立即放嫁祸）
    if tricksUsable and ToTDur <= 0 and params.TricksOfTradeCD <= CastWindow
        and LiuyueChrono.APL:IsInGroup() then
        return -208
    end

    -- 分支判定：
    -- 分支1：暗影步CD≤4秒且至少一个BUFF在身且剩余≥暗影步CD+3秒 → 等暗影步（随后消失→暗影步→锁喉）
    -- 分支2：无BUFF/不足 → 不再等待，直接消失基础连招（暗影步/锁喉由潜行分支-206/-215处理）
    if not atDeadline and ShadowstepCD and ShadowstepCD > CastWindow and ShadowstepCD <= 4
        and not IsShadowStepBlocked() then
        local totRem = (tricksUsable and ToTDur > 0) and ToTDur or 999
        local trRem = (hasTrinket and TrinketDur > 0) and TrinketDur or 999
        local minRem = math.min(totRem, trRem)
        -- 无任何BUFF时等暗影步无收益（没有BUFF窗口要覆盖），直接开
        if minRem < 999 and minRem >= ShadowstepCD + 3 then
            if GetTime() - _winDiag.lastWaitLog > 2 then
                _winDiag.lastWaitLog = GetTime()
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-WIN", "窗口%d等暗影步 ssCD=%.1f t=%.0fs", idx, ShadowstepCD, combatTime)
                end
            end
            return nil
        end
    end
    if not VanishDIAligned(DIDur, atDeadline) then return nil end  -- 死印门控：未对齐短暂等待
    if GetTime() - _winDiag.lastVanishLog > 0.8 then
        _winDiag.lastVanishLog = GetTime()
        WinDiag("v2", "窗口%d→消失 t=%.0fs atDL=%s hasTrinket=%s trDur=%.1f trCD=%.1f",
            idx, combatTime, tostring(atDeadline), tostring(hasTrinket), TrinketDur, params.minTrinketCD or -1)
    end
    return CloakGateVanish(ID.Vanish, CastWindow)
end

-- 挂全局表：主函数经 LiuyueChrono._vanishWin 访问，不占 GetNextSpell 的 upvalue 预算
-- windows：暴露常规窗口表，供 VP 计划做"时间点→ICD窗口"吸附
LiuyueChrono._vanishWin = {
    GetSpell = GetWindowVanishSpell,
    CalcHold = CalcTricksHold,
    CalcSSHold = CalcShadowStepHold,   -- 需求2：消失窗口前10秒hold常规暗影步，留给消失爆发
    DIAligned = VanishDIAligned,   -- 供VanishPlanner回退路径复用同一死印门控（计时器共享）
    windows = VANISH_WINDOWS,
    diag = _winDiag,
}

-- ==================== 7档TTL消失爆发分支 ====================
-- 返回spellID或nil（nil表示不处理，交给常规循环）
-- 锁标记管理：进入窗口→SET，连招完成/不在窗口/CD中→RELEASE
local function GetVanishBurstSpell(params)
    local ID = params.ID
    local combatTime = params.combatTime
    local tier = params.currentTier
    local VanishCD = params.VanishCD
    local StealthDur = params.StealthDur
    local ShadowstepCD = params.ShadowstepCD
    local PremeditationCD = params.PremeditationCD
    local TrinketDur = params.TrinketDur
    local ToTDur = params.ToTDur
    local TricksOfTradeCD = params.TricksOfTradeCD
    local tricksEnabled = params.tricksEnabled
    local hasValidFocus = params.hasValidFocus
    local CastWindow = params.CastWindow
    local Energy = params.Energy
    local CP = params.CP
    local HpPct = params.HpPct
    local TargetDeadTime = params.TargetDeadTime
    local has45sTrinket = params.has45sTrinket
    local autoAOE = params.autoAOE
    local targetName = params.targetName
    local MoSDur = params.MoSDur
    local DIDur = params.DIDur
    local BladeFlurryDur = params.BladeFlurryDur
    -- 09-13 补解构：下方 autoAOE 分支「第1次消失：BF进入CD即可」直接引用 BladeFlurryCD，
    -- 但本函数此前既未解构它、调用方也没传 → 恒为全局 nil → inWindow 恒 falsy →
    -- AOE 模式的第1次消失从来没进过窗（连带第2次也永远等不到，因其前置是第1次已用）。
    -- 与 ShouldUseAmbush 是同一个漏传变量的两处受害点，一并补齐才闭环。
    local BladeFlurryCD = params.BladeFlurryCD
    local PreparationCD = params.PreparationCD
    local TrinketCD = params.TrinketCD

    -- 黑名单：释放锁标记（TOC1 P3场景定向突破：重型撞击窗口消失后的连招不被冰吼黑名单拦截）
    if VanishBlacklist[targetName] and not params.sceneTocP3 then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
        return nil
    end

    -- ===== 阶段A：消失连招进行中（玩家在潜行状态，Vanish刚释放）=====
    -- 预谋已写在锁喉宏里，不再单独推荐
    if StealthDur > 0 and VanishCD > CastWindow then
        -- 09-13：统一走 ShouldUseAmbush。原写法引用的 BladeFlurryCD 在本函数从未解构
        -- （只解了 BladeFlurryDur）、调用方也没传 → 恒为 nil → useAmbush 恒 falsy →
        -- 连乱舞期都走锁喉宏；且 TTD 判据只写在下方能量分支，暗影步分支完全漏掉。
        local useAmbush = ShouldUseAmbush(params)
        -- 2026-10：后续技能放不出（伏击/锁喉 CD中或超范围无暗影步）→ 跳过连招，继续后续技能（用户定案）
        if not VanishFollowupCastable(useAmbush, ID, ShadowstepCD, CastWindow, params.sceneTocNoShadowStep) then return nil end
        -- 【10-22】锁喉已新鲜在场 → 级联推进（与窗口机制阶段A同款，治消失后发呆）
        if not useAmbush and (params.GarroteDur or 0) > 2 then
            local casc = StealthComboCascade(params)
            if casc then return casc end
        end
        -- 暗影步可用且非黑名单（TOC1 P3无踉跄晕眩时禁暗影步，降级裸锁喉/伏击）
        if ShadowstepCD <= CastWindow and not IsShadowStepBlocked() and not params.sceneTocNoShadowStep then
            return useAmbush and -212 or -206  -- 伏击:暗影步伏击宏 / 锁喉:暗影步锁喉宏
        end
        -- 能量足够时释放
        if Energy >= 45 then
            -- 释放锁标记（连招即将完成）
            _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
            -- 乱舞期/短TTL/黑名单/短战档判据已全部并入 useAmbush，此处不再重复列举
            if useAmbush then
                return ID.Ambush
            else
                return -207
            end
        end
        -- 能量不足，保持锁标记等待
        return nil
    end

    -- ===== 阶段B：不在连招中，判断是否该释放消失 =====
    -- 消失CD中：释放锁标记
    if VanishCD > CastWindow then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
        return nil
    end

    -- 场景约束（延迟BF：穆鲁/加亚莱）：首轮BF前保留消失给BF窗口
    if params.sceneHoldVanish then return nil end

    -- 场景约束（消失时间轴：布鲁塔卢斯/祖尔金）：场景接管消失时机，旧档位窗口让路
    if params.sceneVanishTL then return nil end

    -- 判断当前应该执行第几轮消失，以及是否在时间窗口内
    local inWindow = false
    local trinketRequired = true
    local shadowstepRequired = true

    -- AOE模式特殊处理：BF期间直接消失（MoS+10%伤害加成给刀扇）
    if autoAOE then
        if not _vs.flagFirstVanishUsed then
            -- 第1次消失：BF进入CD即可（CD中说明已开过）
            inWindow = BladeFlurryCD and BladeFlurryCD > CastWindow
            trinketRequired = false
            shadowstepRequired = false
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            -- 第2次消失：伺机待发后 + MoS结束（第一次消失的MoS已过）
            inWindow = MoSDur <= 0
            trinketRequired = false
            shadowstepRequired = false
        end

    elseif tier == 0 then
        -- ===== Tier 0: TTL≤25秒（极速）=====
        -- 第1次消失：敏锐大师结束 + 死印存在
        if not _vs.flagFirstVanishUsed then
            inWindow = MoSDur <= 0 and (DIDur > 0 or DIDur == -1)
            trinketRequired = false
            shadowstepRequired = false
        -- 第2次消失：伺机待发后 + 下一个敏锐大师结束
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            inWindow = MoSDur <= 0
            trinketRequired = false
            shadowstepRequired = false
        end

    elseif tier == 0.5 then
        -- ===== Tier 0.5: 25<TTL≤38秒（短战）=====
        -- 第1次消失：敏锐大师结束 + 死印存在
        if not _vs.flagFirstVanishUsed then
            inWindow = MoSDur <= 0 and (DIDur > 0 or DIDur == -1)
            trinketRequired = false
            shadowstepRequired = false
        -- 第2次消失：伺机待发后 + 嫁祸释放后 + 敏锐大师结束
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            local tricksDone = not tricksEnabled or not hasValidFocus or ToTDur > 0
            inWindow = MoSDur <= 0 and tricksDone
            trinketRequired = false
            shadowstepRequired = false
        end

    elseif tier == 1 then
        -- 38<TTL≤55s：两轮
        if not _vs.flagFirstVanishUsed then
            inWindow = combatTime >= 20
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            inWindow = true
        end
        trinketRequired = false

    elseif tier == 2 then
        -- 55s<TTL≤90s：两轮，嫁祸+死印对齐
        if not _vs.flagFirstVanishUsed then
            -- 第1次消失：战斗时间≥20秒 + 嫁祸buff存在 + 死印存在
            inWindow = combatTime >= 20 and ToTDur > 0 and (DIDur > 0 or DIDur == -1)
            trinketRequired = false
        elseif not _vs.flagPrepUsedAfterVanish then
            -- 伺机待发：暗影步进入CD立刻开
            -- 兆底1：暗影步一直没进入CD，饰品CD<3秒时开
            -- 兆底2：主动饰品/非45秒饰品，战斗第45秒准时开
            if LiuyueChrono:GetSpecConfig("enablePreparation")
                and PreparationCD and PreparationCD <= CastWindow
                and BladeFlurryDur <= 0 then   -- 需求1：剑刃乱舞激活期禁伺机待发（否则Preparation重置消失CD，一个BF内会打第二次消失+暗影步+伏击）
                if ShadowstepCD > CastWindow
                    or (TrinketCD and TrinketCD < 3)
                    or (not has45sTrinket and combatTime >= 45) then
                    _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
                    return ID.Preparation
                end
            end
            return nil
        elseif not _vs.flagSecondVanishUsed then
            -- 第2次消失：嫁祸buff存在 + 死印存在 + 暗影步就绪
            -- 兆底：暗影步CD>5秒不等暗影步
            inWindow = ToTDur > 0 and (DIDur > 0 or DIDur == -1)
                and (ShadowstepCD <= CastWindow or ShadowstepCD > 5)
            trinketRequired = false
        end

    elseif tier == 3 then
        -- 90s<TTL≤135s：两轮，嫁祸+死印+饰品对齐
        if not _vs.flagFirstVanishUsed then
            -- 第1次消失：战斗时间≥40秒 + 嫁祸buff存在 + 死印存在
            -- 饰品触发（CD>8秒忽略，CD<8秒等触发）
            -- 暗影步就绪（兆底：CD>5秒不等）
            inWindow = combatTime >= 40 and ToTDur > 0 and (DIDur > 0 or DIDur == -1)
                and (ShadowstepCD <= CastWindow or ShadowstepCD > 5)
            if TrinketCD and TrinketCD < 8 then
                trinketRequired = true  -- CD<8秒，等饰品触发
            else
                trinketRequired = false -- CD>8秒或无饰品，不等
            end
        elseif not _vs.flagPrepUsedAfterVanish then
            -- 伺机待发：连招完成后立刻开（不等combatTime，弹性应对战斗时长变化）
            if LiuyueChrono:GetSpecConfig("enablePreparation")
                and PreparationCD and PreparationCD <= CastWindow
                and BladeFlurryDur <= 0 then   -- 需求1：剑刃乱舞激活期禁伺机待发
                _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
                return ID.Preparation
            end
            return nil
        elseif not _vs.flagSecondVanishUsed then
            -- 第2次消失：嫁祸buff存在 + 死印存在
            -- 暗影步就绪（兆底：CD>5秒不等）
            inWindow = ToTDur > 0 and (DIDur > 0 or DIDur == -1)
                and (ShadowstepCD <= CastWindow or ShadowstepCD > 5)
            trinketRequired = false
        end

    elseif tier == 4 then
        -- 135s<TTL≤180s：三轮
        if not _vs.flagFirstVanishUsed then
            inWindow = combatTime >= 20
            trinketRequired = false  -- 首轮早窗不等饰品
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            inWindow = combatTime >= 125
            trinketRequired = has45sTrinket
        elseif _vs.flagSecondVanishUsed and not _vs.flagThirdVanishUsed then
            inWindow = true  -- Vanish CD ready即可
            trinketRequired = false
        end

    elseif tier == 5 then
        -- 180s<TTL≤230s：三轮
        if not _vs.flagFirstVanishUsed then
            inWindow = combatTime >= 40
        elseif _vs.flagPrepUsedAfterVanish and not _vs.flagSecondVanishUsed then
            inWindow = combatTime >= 175
        elseif _vs.flagSecondVanishUsed and not _vs.flagThirdVanishUsed then
            inWindow = combatTime >= 195
        end
        trinketRequired = has45sTrinket
    end

    -- 不在时间窗口：释放锁标记
    if not inWindow then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
        return nil
    end

    -- ===== 在窗口内：先处理嫁祸（AOE模式跳过，直接消失） =====
    if not autoAOE and tricksEnabled and hasValidFocus and ToTDur <= 0 and TricksOfTradeCD <= CastWindow then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = true, true, true, true
        return -208  -- 嫁祸宏
    end

    -- ===== 检查消失释放条件（含兜底） =====
    local trinketOK = not trinketRequired or TrinketDur > 0
    -- 嫁祸兜底：CD≥10秒或无合法焦点放弃等嫁祸，直接释放消失；CD<10秒则等一等
    local tricksOK = not tricksEnabled or not hasValidFocus or ToTDur > 0 or TricksOfTradeCD >= 10
    -- 暗影步兜底：CD≥10秒放弃等暗影步，直接释放消失；CD<10秒则等一等
    local shadowstepOK = not shadowstepRequired or ShadowstepCD <= CastWindow or IsShadowStepBlocked() or ShadowstepCD >= 10

    -- 嫁祸或暗影步即将就绪（<阈值）但当前不满足：释放锁，正常输出等一等
    if not tricksOK or not shadowstepOK then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
        return nil
    end

    -- 饰品条件未满足：保持锁标记等待
    if not trinketOK then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = true, true, true, true
        return nil
    end

    -- 条件满足：设置锁标记并释放消失
    _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = true, true, true, true

    -- 能量检查：消失后需能立即打出锁喉/伏击
    if Energy < 45 then
        _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
        return nil
    end

    -- 轮次标志由CD起跳计数在实际施放后自动派生，此处不再推荐即置位
    return CloakGateVanish(ID.Vanish, CastWindow)
end

-- ==================== 场景消失时间轴（布鲁塔卢斯725/祖尔金1194 vanishTimeline）====================
-- 接管消失时机：固定窗口期（每窗口WIN秒），替代TTL档位的20/45秒等窗口
-- 遵循现有消失释放规则：嫁祸就绪先嫁祸（CD<10秒等嫁祸）；饰品CD<8秒等触发；暗影步CD<10秒等一等
-- 兜底：窗口后半段（LATE秒后）不再等饰品/暗影步/嫁祸；当前轮窗口错过或两轮用尽后，消失CD好即放
local SCENE_VANISH_WIN = 15   -- 窗口期长度（秒）
local SCENE_VANISH_LATE = 8   -- 进窗N秒后兜底放行
local function GetSceneVanishTimelineSpell(params)
    local ID = params.ID
    local combatTime, VanishCD, CastWindow = params.combatTime, params.VanishCD, params.CastWindow
    local tl = params.vanishTimeline

    -- 消失CD中/已在潜行：不处理（潜行中连招由消失连招兜底接管）
    if VanishCD > CastWindow or params.StealthDur > 0 then return nil end
    -- 【10-21】躲技能压制：大爆炸/龙翼打击读条进行中且未到消失躲避窗口时，常规消失让路
    --   （真凶：奥尔加隆 round1@48s 晚点后 late 模式漂到~98s，大爆炸读条首帧就把消失交掉，
    --    preHit=0.5s 窗口 VanishCD 未转好→无敌帧躲不了命中；本函数此前是 sceneHoldVanish 唯一漏网点）
    if params.sceneHoldVanish then return nil end

    -- 确定当前轮次窗口：第1轮未放→tl[1]，第2轮未放→tl[2]，都用尽→兜底模式
    local t
    if not _vs.flagFirstVanishUsed then
        t = tl[1]
    elseif not _vs.flagSecondVanishUsed then
        t = tl[2]
    end
    local late = false
    if t then
        if combatTime < t then
            return nil  -- 未到窗口：等待（替代TTL档位的20/45秒窗口）
        end
        if combatTime > t + SCENE_VANISH_WIN then
            late = true  -- 窗口错过兜底：消失CD好即放
        elseif combatTime >= t + SCENE_VANISH_LATE then
            late = true  -- 窗口后半段兜底：不再等饰品/暗影步/嫁祸
        end
    else
        late = true  -- 两轮已用尽：CD好即放（自然CD轮转/伺机待发重置）
    end

    -- 嫁祸（现有释放规则）：就绪→先嫁祸；CD<10秒→等一等；兜底/无法释放→跳过
    if params.tricksEnabled and params.hasValidFocus and params.ToTDur <= 0 then
        if params.TricksOfTradeCD <= CastWindow then
            return -208  -- 嫁祸宏
        end
        if not late and params.TricksOfTradeCD < 10 then
            return nil  -- 等嫁祸
        end
    end

    -- 等饰品触发：CD在(0,8)秒内等触发；兜底不等
    if not late and params.TrinketCD and params.TrinketCD > 0 and params.TrinketCD < 8
        and params.TrinketDur <= 0 then
        return nil
    end

    -- 等暗影步：CD在(0,10)秒内等一等；兜底不等（消失后连招暗影步CD则裸锁喉）
    if not late and params.ShadowstepCD and params.ShadowstepCD > CastWindow
        and params.ShadowstepCD < 10 and not params.shadowStepBlocked then
        return nil
    end

    -- 能量检查：锁喉45能
    if params.Energy < 45 then return nil end

    -- 【11-11】最后一道闸：客户端明确判「不可用」（未学/在 CD/无法施放）时不推。
    --   本服部分法术 ID 被改过，GetSpellCD 可能恒返回 0 —— 若只信 CD，会每帧都推消失，
    --   按钮永久停在「消失」那一格，玩家的体感就是"按键不放技能"。
    if IsUsableSpell then
        local okU, usableU = pcall(IsUsableSpell, ID.Vanish)
        if okU and usableU == false then return nil end
    end
    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("SCENE-VTL", "→ return Vanish @%.1fs late=%s", combatTime, tostring(late))
    end
    return ID.Vanish
end

-- ==================== 场景：TOC1诺森德猛兽（649 beastPhases）检测辅助 ====================
-- 阶段识别：目标/焦点/boss帧/姓名板扫描，单调锁存（只进不退，P2→P3间隙不回退P1）
-- 重型撞击：轮询冰吼单位帧 UnitCastingInfo 读条名匹配（与自动打断脚踢同原理，实测可靠；事件方案未验证）
-- 踉跄晕眩66758：P3暗影步门控 + 爆发增伤窗口（15秒）门控
local TOC_SNARL_NAME = "重型撞击"
local TOC_STAGGER_ID = 66758
local tocBeastsPhase = 0  -- 锁存阶段：1=戈莫克 2=双虫 3=冰吼（脱战重置）

-- 按名称查找单位帧：target/focus/boss1-4/姓名板
local function TocFindUnit(name)
    if UnitExists("target") and CS:UnitNameCached("target") == name then return "target" end
    if UnitExists("focus") and CS:UnitNameCached("focus") == name then return "focus" end
    for i = 1, 5 do
        local u = "boss" .. i
        if UnitExists(u) and CS:UnitNameCached(u) == name then return u end
    end
    -- 注：此函数定义于文件级（局部APL在GetNextSpell内才声明），需用全路径访问
    local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
    if plates then
        for u in pairs(plates) do
            if UnitExists(u) and CS:UnitNameCached(u) == name then return u end
        end
    end
    return nil
end

-- ============================================================
local function AssemblyFindUnit(substr)
    for i = 1, 4 do
        local u = "boss" .. i
        if UnitExists(u) and not UnitIsDeadOrGhost(u) and UnitCanAttack("player", u) then
            local nm = CS:UnitNameCached(u)
            if nm and nm:find(substr, 1, true) then return u end
        end
    end
    return nil
end
-- 阶段检测（单调锁存）：冰吼只P3出现，双虫只P2出现
local function TocDetectPhase()
    if tocBeastsPhase < 3 and TocFindUnit("冰吼") then
        tocBeastsPhase = 3
    elseif tocBeastsPhase < 2 and (TocFindUnit("酸喉") or TocFindUnit("恐鳞")) then
        tocBeastsPhase = 2
    elseif tocBeastsPhase < 1 and TocFindUnit("穿刺者戈莫克") then
        tocBeastsPhase = 1
    end
    return tocBeastsPhase
end

-- XT-002心脏阶段锁存检测（仿TocDetectPhase单调锁存）：心脏unit「拆解者之心」出现→Seen；
--   Seen后心脏消失→Done（心脏被打爆，切常规）；xtHeartPhase=本帧心脏爆发期（心脏在身且未结束）。
--   TocFindUnit扫target/focus/boss1-4/姓名板，AssemblyFindUnit扫boss1-4可攻击存活——不依赖当前目标。
local function XtDetectHeart()
    local heartUnit = TocFindUnit(XT_HEART_NAME) or AssemblyFindUnit(XT_HEART_NAME)
    if heartUnit then xtHeartSeen = true end
    if xtHeartSeen and not heartUnit then xtHeartDone = true end
    xtHeartPhase = (xtHeartSeen and not xtHeartDone and heartUnit ~= nil)
    return xtHeartPhase
end

-- ============================================================
-- XT-002 拆解者心脏阶段专用流程（2026-11-02 用户定案）
--   ① 本体 ≤75%：留能量（只补切割 + 5星转嫁，其余不打，攒到 100%）
--   ② 心脏出现：嫁祸 → 转嫁 → 死亡印记 → 消失 → 暗影之舞 → 暗影步伏击/刺骨
--   ③ 心脏期不打割裂/锁喉，不做临死倾泻；临死倾泻只对本体生效
-- 返回：spellID（推荐）/ nil（不接管，走原循环）
-- ============================================================
local XT_POOL_HP = 75          -- 留能量起始血量%
local XT_HEART_SEQ = {}        -- 心脏期一次性动作记录（嫁祸/转嫁/死印/消失/暗舞）

local function XtResetHeartSeq()
    XT_HEART_SEQ.tricks, XT_HEART_SEQ.redirect = false, false
    XT_HEART_SEQ.imprint, XT_HEART_SEQ.vanish, XT_HEART_SEQ.dance = false, false, false
    XT_HEART_SEQ.heartAt = 0
end

-- 本体血量百分比（若当前目标是心脏，则取 boss1）
local function XtBossHpPct()
    local CSx = LiuyueChrono.CombatState
    local function nm(u)
        if CSx and CSx.UnitNameCached then return CSx:UnitNameCached(u) end
        return CS:UnitNameCached(u)
    end
    local u = "target"
    if not UnitExists(u) then u = "boss1" end
    if not UnitExists(u) then return nil end
    if nm(u) == XT_HEART_NAME then u = "boss1" end
    if not UnitExists(u) then return nil end
    local mx = UnitHealthMax(u)
    local cur = UnitHealth(u)
    if not mx or mx <= 0 then return nil end
    return cur / mx * 100
end

local function XtHeartRule()
    local APLr = LiuyueChrono.APL
    local IDr = APLr and APLr.ID
    if not IDr then return nil end
    local CSr = LiuyueChrono.CombatState
    local Utilr = LiuyueChrono.Util

    if not UnitAffectingCombat("player") then
        XtResetHeartSeq()
        return nil
    end

    -- 【11-03 严重修复】必须先确认「这一场是拆解者」！
    -- 原实现只判断「本体血量 <= 75%」，没有 boss 校验：于是打任何 BOSS（锋鳞、米米尔隆…）
    -- 血量过 75% 就进入「留能量阶段」，整场只在切割快断时推切割、其余全推平砍
    -- —— 用户实测「打一半变成推荐普通攻击」就是这个。
    -- 判据三层（任一命中即认定为拆解者场景）：
    --   ① encounterID == 747（奥杜尔 XT-002 拆解者）
    --   ② 见过「拆解者之心」单位（xtHeartSeen 锁存）
    --   ③ 目标/boss1 名字带「拆解者」或「XT-002」（enc ID 取不到时兜底）
    local encX = LiuyueChrono.currentEncounterID or 0
    local isXt = (encX == 747) or xtHeartSeen
    if not isXt then
        local function nmOf(u)
            if not UnitExists(u) then return nil end
            if CSr and CSr.UnitNameCached then return CSr:UnitNameCached(u) end
            return UnitName(u)
        end
        local checkUnits = { "target", "boss1" }
        for i = 1, #checkUnits do
            local n = nmOf(checkUnits[i])
            if type(n) == "string" and (n:find("拆解者", 1, true) or n:find("XT-002", 1, true)) then
                isXt = true
                break
            end
        end
    end
    if not isXt then return nil end

    local heartUp = XtDetectHeart()
    local energy = UnitPower and UnitPower("player") or 100
    local cp = (GetComboPoints and GetComboPoints("player", "target")) or 0
    local function cd(sid) return (CSr and CSr.GetSpellCD and CSr:GetSpellCD(sid)) or 0 end
    local function sndRemain()
        if not (CSr and CSr.GetBuff and Utilr and Utilr.Remain) then return 99 end
        return Utilr.Remain(CSr:GetBuff("player", IDr.SliceAndDice, "HELPFUL|PLAYER"), 99) or 0
    end

    -- 是否能放伏击：必须潜行或暗影之舞中（心脏期暗舞结束后就放不出来了）
    local stealthed = (IsStealthed and IsStealthed()) and true or false
    local danceOn = ((CSr and CSr.GetBuff and CSr:GetBuff("player", IDr.ShadowDance, "HELPFUL|PLAYER")) or 0) > 0
    local canAmbush = stealthed or danceOn

    -- ---------- 心脏期 ----------
    if heartUp then
        if not XT_HEART_SEQ.tricks and cd(IDr.TricksOfTrade) <= 0 then
            XT_HEART_SEQ.tricks = true
            return IDr.TricksOfTrade
        end
        -- 转嫁：身上有 1~5 星就转一下（0 星才跳过）——攒的星越多越好，不必凑满 5 星
        if not XT_HEART_SEQ.redirect and cp >= 1 and cd(IDr.Redirect) <= 0 then
            XT_HEART_SEQ.redirect = true
            return IDr.Redirect
        end
        -- 【11-19 用户定案】死亡印记是 5 星终结技：不够 5 星时绝不推荐（之前只查 CD，
        --   结果按钮显示死印但按了放不出来 —— 这就是"老是放不出来"的根因）
        if not XT_HEART_SEQ.imprint and cd(IDr.DeathImprint) <= 0 then
            if cp >= 5 then
                XT_HEART_SEQ.imprint = true
                XT_HEART_SEQ.imprintAt = (GetTime and GetTime() or 0)
                return IDr.DeathImprint
            end
            -- 不够 5 星：只攒星，不花星（刺骨/切割都先不打），保证"第一个伤害技能就是 5 星死印"
            if canAmbush and energy >= 60 then return IDr.Ambush end
            if energy >= 35 then return IDr.Hemorrhage end
            return IDr.StartAttack
        end
        if not XT_HEART_SEQ.vanish and cd(IDr.Vanish) <= 0 then
            XT_HEART_SEQ.vanish = true
            return IDr.Vanish
        end
        if not XT_HEART_SEQ.dance and cd(IDr.ShadowDance) <= 0 then
            XT_HEART_SEQ.dance = true
            return IDr.ShadowDance
        end
        -- 心脏期只打「伏击 / 刺骨」，不补割裂锁喉。
        -- 暗影步只当填充技能（无 GCD）：这里完全不推荐它，也绝不拿它卡伏击/刺骨。
        -- 【11-03 实机修复】切割必须优先维护：原写法要求 cp>=1 才补切割，
        --   而心脏期 5 星全给刺骨、伏击又只有潜行/暗舞中才放得出来（非潜行时按了不生效），
        --   于是 cp 长期为 0 → 切割断档后永远补不上。改为：切割快断/已断时先攒星再补。
        local snd = sndRemain()
        if snd <= 4 then
            if cp >= 1 then return IDr.SliceAndDice end
            -- 0 星：先用能放出来的攒星技能（潜行/暗舞 → 伏击，否则出血）
            if canAmbush and energy >= 60 then return IDr.Ambush end
            if energy >= 35 then return IDr.Hemorrhage end
            return IDr.StartAttack
        end
        if cp >= 5 then return IDr.Eviscerate end
        if energy >= 60 then
            if canAmbush then return IDr.Ambush end
            if energy >= 35 then return IDr.Hemorrhage end
        end
        return IDr.StartAttack
    end

    -- ---------- 留能量阶段（本体 ≤75%，心脏还没出）----------
    if not xtHeartSeen then
        local hp = XtBossHpPct()
        if hp and hp <= XT_POOL_HP then
            -- 留能量阶段同样要维护切割（断档的损失远大于攒能量收益）
            local sndP = sndRemain()
            if sndP <= 4 then
                if cp >= 1 then return IDr.SliceAndDice end
                if canAmbush and energy >= 60 then return IDr.Ambush end
                if energy >= 35 then return IDr.Hemorrhage end
                return IDr.StartAttack
            end
            if cp >= 5 and cd(IDr.Redirect) <= 0 then return IDr.Redirect end
            -- 其余一律不打，让能量自然回到 100
            return IDr.StartAttack
        end
    end
    return nil
end

-- 冰吼是否正在读条重型撞击（1秒读条，读条生命周期内执行消失，不等CAST_SUCCESS）
local function TocIsSnarling()
    local u = TocFindUnit("冰吼")
    if not u then return false end
    local castName = UnitCastingInfo(u)
    return castName == TOC_SNARL_NAME
end

-- ==================== 统一躲技能框架：通用读条检测 ====================
-- 奥尔加隆大爆炸 / 锋鳞龙翼打击 / 欧尔莉亚惊骇尖啸 共用：复用 TocFindUnit 按名找 boss 单位帧，
-- UnitCastingInfo 匹配读条名（不需 spellId，魔改服改名只调配置），返回「已进行秒数, 总时长」。
-- 与 TocIsSnarling 同原理（读条生命周期内检测，实测可靠），区别是返回进行时间供分段窗口判定。
-- 【11-03】按「读条名」扫描所有可能的施法单位（无目标躲技能的基础能力）
--   米米尔隆 P4：三个部件都是 boss 令牌，玩家目标可能在胸部 VX-001，
--   而「震荡冲击」是脚部（巨兽二型）在读 → 按名字找不到目标单位，必须按读条名扫。
--   顺序：当前目标 → 焦点 → boss1..5 → 姓名板；命中即返回该 unit。
local _scanT, _scanName, _scanUnit = 0, nil, nil
local function ScanCastUnits(castName)
    if not castName then return nil end
    -- 结果缓存 0.1s：躲避窗口精度是 1 秒，0.1s 滞后完全够用，
    -- 省掉每帧最多 7 个单位的 UnitCastingInfo（P2 缓存优化）
    local nowT = GetTime()
    if _scanT > 0 and (nowT - _scanT) < 0.1 then
        return (_scanName == castName) and _scanUnit or nil
    end
    _scanT, _scanName, _scanUnit = nowT, castName, nil
    local CSs = LiuyueChrono.CombatState
    local function hit(u)
        if not UnitExists(u) then return false end
        local n
        if CSs and CSs.GetCast then
            local c = CSs:GetCast(u)
            n = c and c.name
        end
        if not n then n = UnitCastingInfo(u) end
        return n == castName
    end
    local function found(u) _scanUnit = u; return u end
    if hit("target") then return found("target") end
    if hit("focus") then return found("focus") end
    for i = 1, 5 do
        local u = "boss" .. i
        if hit(u) then return found(u) end
    end
    local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
    if plates then
        for u in pairs(plates) do
            if hit(u) then return found(u) end
        end
    end
    return nil
end

local dodgeCastLoggedStart = nil   -- DODGE-CAST 首帧日志去重（按 startTime，一次读条只记一条）
local function GetBossCastElapsed(bossName, castName)
    if not bossName or not castName then return nil end
    local u = TocFindUnit(bossName)
    -- 【11-03 无目标躲避】按名字找不到施法单位时（P4 打胸、脚部读条），
    -- 改为按读条名扫描所有 boss 令牌/姓名板，命中后照常计算进行时间。
    if not u then u = ScanCastUnits(castName) end
    if not u then
        -- 第三层：CLEU 读条观察（借鉴维扎克斯离目标打断）——单位帧/姓名板都够不到时，
        -- 仍能凭 SPELL_CAST_START 时间戳算出进行秒数（米米尔隆 P4 打胸时躲脚部震荡冲击）
        local CW = LiuyueChrono.CastWatch
        if CW then
            local total = CW:Total(castName)
            local elapsedNow = CW:Elapsed(castName)
            if elapsedNow > 0 and total > 0 then
                return elapsedNow, total
            end
        end
        return nil
    end
    -- P2 缓存：优先用 tick 级读条快照（同一 unit 本 tick 只查一次）
    local CSc = LiuyueChrono.CombatState
    if CSc and CSc.GetCast then
        local snap = CSc:GetCast(u)
        if snap then
            if snap.name ~= castName then return nil end
            if not snap.noTime then return snap.elapsed, snap.total end
        end
    end
    local name, _, _, r4, r5, r6 = UnitCastingInfo(u)
    if name ~= castName then return nil end
    -- 签名自适应（2026-10-10 修复奥尔加隆大爆炸消失躲避从未触发的根因）：
    -- 本魔改客户端 UnitCastingInfo 实为零售布局 name(1)/text(2)/texture(3)/startTime(4)/endTime(5)/
    -- isTradeSkill(6)/castID(7)/notInterruptible(8)/spellId(9)。证据链：全职业自动打断读第8位
    -- notInterruptible 实战生效（原生布局第8位是 castID 恒真值，脚踢将永不触发，与事实矛盾）、
    -- 毁灭术 GCD 读第5位 endTime 生效、维扎克斯读条轮询读第4位 startTime 生效。
    -- 旧代码按 3.3.5 原生布局解构(startTime=5/endTime=6)：零售布局下第6位是 isTradeSkill(nil)，
    -- 防线 not endTime 恒成立 → 永远 return nil → 大爆炸/龙翼打击/惊骇尖啸三个躲避全部静默失效。
    -- 判定口径：相邻两位均为数字且差值在(0,60秒)内才认定为时间戳对——castID 小整数、
    -- texture 字符串天然区分，两种布局都免疫。
    local startTime, endTime
    if type(r4) == "number" and type(r5) == "number" and r5 > r4 and (r5 - r4) < 60000 then
        startTime, endTime = r4, r5   -- 零售布局（魔改客户端实测）
    elseif type(r5) == "number" and type(r6) == "number" and r6 > r5 and (r6 - r5) < 60000 then
        startTime, endTime = r5, r6   -- 3.3.5 原生布局（含 rank 列）
    end
    if not startTime then return nil end
    local elapsed = GetTime() - startTime / 1000
    local total = (endTime - startTime) / 1000
    if elapsed < 0 or elapsed > total then return nil end
    -- 每次读条首帧检测日志（startTime 去重零刷屏）：实战可查检测存活与布局判定
    if LiuyueChrono.DebugLog and dodgeCastLoggedStart ~= startTime then
        dodgeCastLoggedStart = startTime
        LiuyueChrono:DebugLog("DODGE-CAST", "检测读条 %s@%s elapsed=%.2f total=%.2f 布局=%s",
            tostring(castName), tostring(bossName), elapsed, total, tostring(type(r4) == "number" and "retail" or "335"))
    end
    return elapsed, total
end

-- 冰吼是否拥有踉跄晕眩(66758)易伤：暗影步与P3爆发的唯一放行条件
local function TocHasStagger()
    local u = TocFindUnit("冰吼")
    if not u then return false end
    local dur = CS:GetDebuff(u, TOC_STAGGER_ID, "HARMFUL")
    return (dur or 0) > 0 or dur == -1  -- 兼容处理：-1=存在但时长未知
end

-- 一次扫描返回三值（GetNextSpell只捕获1个upvalue，控制upvalue数量）
local function TocScanScene()
    local phase = TocDetectPhase()
    local snarl = (phase == 3) and TocIsSnarling() or false
    local stagger = (phase == 3) and TocHasStagger() or false
    return phase, snarl, stagger
end

-- [暂停] Boss场景时间轴动作派发（暂未接入旋转，后续精调场景时启用）
-- local function ResolveTimelineAction(action, p, ID)
--     local MoSDur = p.MoSDur
--     local VanishCD = p.VanishCD
--     local StealthDur = p.StealthDur
--     local ShadowstepCD = p.ShadowstepCD
--     local Energy = p.Energy
--     local PreparationCD = p.PreparationCD
--     local CastWindow = p.CastWindow
--
--     -- 敏锐大师结束后消失 + 刀扇（高阶祭司塞卡尔 @10秒）
--     if action == "vanish_after_masters_fan_of_knives" then
--         if StealthDur > 0 and VanishCD > CastWindow then
--             if ShadowstepCD <= CastWindow and not IsShadowStepBlocked() then
--                 return -212
--             end
--             if Energy >= 45 then return ID.Ambush end
--             return nil
--         end
--         if MoSDur <= 0 and VanishCD <= CastWindow then
--             if Energy < 45 then return nil end
--             return ID.Vanish
--         end
--         return nil
--     end
--
--     -- 伺机待发 + 第二次剑刃乱舞（高阶祭司塞卡尔 @40秒）
--     if action == "preparation_second_blade_flurry" then
--         if PreparationCD <= CastWindow then
--             return ID.Preparation
--         end
--         return nil
--     end
--
--     return nil
-- end

-- 起手序列树（潜行/直进两套独立，进战首帧按潜行状态快照定型；SD/BF仅最后一步不同）
-- 合并为单表避免 upvalue 超限（Lua 5.1 限制60个）
local openerSeq = {
    -- 潜行起手树：与原始起手表一致（含暗影步/锁喉进场）。
    -- 用户确认的"跳过潜行"仅指跳过"进潜行"这一步（玩家已手动潜行，stealth步骤自动跳过），
    -- 暗影步/锁喉等进场动作保留：0星=嫁祸→暗影步→锁喉→攒星→切割；
    -- 5星=切割→暗影步→锁喉→攒星→割裂；10星=切割→转嫁→死印→暗影步→锁喉→攒星→割裂。
    -- 与直进树的唯一区别：不推战前偷药（State A条件天然排除潜行状态）。
    stealth = {
        SD = {
            [0] = {"tricks", "stealth", "shadowstep", "garrote", "build5", "snd", "build1", "expose_armor", "shadow_dance"},
            [5] = {"tricks", "snd", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
            [50] = {"tricks", "redirect", "snd", "stealth", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
            [10] = {"tricks", "snd", "redirect", "death_imprint", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
        },
        BF = {
            [0] = {"tricks", "stealth", "shadowstep", "garrote", "build5", "snd", "build1", "expose_armor", "blade_flurry"},
            [5] = {"tricks", "snd", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
            [50] = {"tricks", "redirect", "snd", "stealth", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
            [10] = {"tricks", "snd", "redirect", "death_imprint", "shadowstep", "garrote", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
        },
    },
    -- 直进起手树：无潜行/暗影步/锁喉步骤（非潜行进战专用，彻底分离）
    direct = {
        SD = {
            [0] = {"tricks", "build5", "snd", "build1", "expose_armor", "shadow_dance"},
            [5] = {"tricks", "snd", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
            [50] = {"tricks", "redirect", "snd", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
            [10] = {"tricks", "snd", "redirect", "death_imprint", "build5", "rupture", "build1", "expose_armor", "shadow_dance"},
        },
        BF = {
            [0] = {"tricks", "build5", "snd", "build1", "expose_armor", "blade_flurry"},
            [5] = {"tricks", "snd", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
            [50] = {"tricks", "redirect", "snd", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
            [10] = {"tricks", "snd", "redirect", "death_imprint", "build5", "rupture", "build1", "expose_armor", "blade_flurry"},
        },
    },
}

-- 按当前天赋与起手树取序列；openerTree 未定型（战前待命期）默认潜行树（战前准备走潜行流程）
-- 战敏独立分支（暗影之舞+闪电反射）：改走 SubtletyCombat.lua 的专用表——无剑刃乱舞变体，
-- 一律以暗影之舞收尾并接舞内第一步。经 LiuyueChrono 全局表取数，不占新增 upvalue。
local function GetOpenerSequence(enableBF, tree, tier)
    if LiuyueChrono.subtletyVariant == "combat" and LiuyueChrono._subtletyCombat then
        return LiuyueChrono._subtletyCombat.GetOpenerSequence(tree, tier)
    end
    local fam = openerSeq[tree] or openerSeq.stealth
    local tal = (enableBF and fam.BF or fam.SD)
    return tal[tier]
end

-- 获取起手序列下一个技能
local function GetOpenerSpell(params, ID)
    local CP, SnDDur, RuptureDur, GarroteDur, ShadowDanceDur = params.CP, params.SnDDur, params.RuptureDur, params.GarroteDur, params.ShadowDanceDur
    local ShadowstepCD, PremeditationCD, ShadowDanceCD, TricksOfTradeCD = params.ShadowstepCD, params.PremeditationCD, params.ShadowDanceCD, params.TricksOfTradeCD
    local CastWindow, tricksReady, inBossFight, EADur, StealthDur = params.CastWindow, params.tricksReady, params.inBossFight, params.EADur, params.StealthDur
    local tricksBaseReady = params.tricksBaseReady
    local RedirectCount, DeathImprintCD = params.RedirectCount, params.DeathImprintCD
    local shadowDanceAllowed = params.shadowDanceAllowed
    local BladeFlurryDur = params.BladeFlurryDur or 0
    local BladeFlurryCD = params.BladeFlurryCD or 999
    local burstAllowed = params.burstAllowed or false
    local enableBladeFlurry = params.enableBladeFlurry or false
    local inCombat = params.inCombat or false
    -- 嫁祸可释放条件：CD就绪 + 在队伍中 + 无buff + 宏目标可用（焦点/目标的目标在范围内）
    -- hasValidFocus缺失时不推荐：宏静默失败不进CD，会导致起手卡死在tricks步骤
    local tricksCastable = tricksBaseReady
        and (params.ToTDur or 0) <= 0 and (params.inGroup or false)
        and (params.hasValidFocus == true)

    -- Fallback：仅在 openerTier 未被State A锁定时执行（玩家未经过State A直接进战）
    -- State A已通过 openerTier = openerPreCombatTier 锁定，正常起手不会走到这里
    if openerPhase == 0 and not openerTier then
        if not inCombat then
            -- 战前：CP可靠，完整四档检测（树默认潜行，进战首帧再按实际状态定型）
            if CP >= 1 and (RedirectCount or 0) >= 1 then
                openerTier = 10
            elseif CP >= 1 then
                openerTier = 5
            elseif (RedirectCount or 0) >= 1 then
                openerTier = 50
            else
                openerTier = 0
            end
            openerTree = "stealth"
        else
            -- 战中兑底：进战首帧按潜行状态快照选树，CP/转嫁存量定档（补上旧逻辑缺失的5档）
            openerTree = (StealthDur > 0) and "stealth" or "direct"
            openerTreeLocked = true
            if CP >= 1 and (RedirectCount or 0) >= 1 then
                openerTier = 10
            elseif CP >= 1 then
                openerTier = 5
            elseif (RedirectCount or 0) >= 1 then
                openerTier = 50
            else
                openerTier = 0
            end
        end
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER", "tier detected: %d tree=%s (CP=%d RedirectCount=%d inCombat=%s)",
                openerTier, tostring(openerTree), CP, RedirectCount or 0, tostring(inCombat))
        end
        -- 新起手序列开始：重置切割标志，防止上一场残留导致snd步骤被跳过
        openerSndDone = false
        openerSndRecommendTime = 0
        openerBuffDumped = false
        bfLastRecommendTime = 0  -- 重置BF内部CD追踪
        lastPotionRecommendTime = 0  -- 重置药水宏内部CD追踪
    end

    -- 按天赋+起手树选择独立起手序列（树未定型时默认潜行树）
    local sequence = GetOpenerSequence(enableBladeFlurry, openerTree, openerTier)
    if not sequence then return nil end

    local stepName = sequence[openerPhase + 1]
    if not stepName then return nil end

    if LiuyueChrono.DebugLog and openerPhase <= 8 then
        LiuyueChrono:DebugLog("OPENER", "tier=%d phase=%d step=%s CP=%d RC=%d tricksCastable=%s Stealth=%.1f",
            openerTier, openerPhase, stepName, CP, RedirectCount or 0, tostring(tricksCastable), StealthDur)
    end

    -- 全局嫁祸：起手序列中嫁祸就绪时随时释放（不占用序列步骤，场景Boss跳过）
    -- 嫁祸hold区内被压制（等饰品触发后在消失窗口同步）
    if tricksCastable and stepName ~= "tricks" and not params.sceneSkipOpenerTricks
        and not params.tricksHold then
        return -208  -- 嫁祸宏
    end

    -- 潜行：未潜行则进入潜行，已潜行则跳过；战斗中潜行不可用直接跳过该步，防止卡死
    if stepName == "stealth" then
        if StealthDur > 0 then
            openerPhase = openerPhase + 1
            return nil
        end
        if inCombat then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("OPENER", "in combat without stealth: skip stealth step")
            end
            openerPhase = openerPhase + 1
            return nil
        end
        return ID.Stealth
    end

    -- 嫁祸：就绪则释放，未就绪则跳过（场景Boss跳过起手嫁祸）
    if stepName == "tricks" then
        if tricksCastable and not params.sceneSkipOpenerTricks then
            return -208  -- 嫁祸宏
        end
        openerPhase = openerPhase + 1
        return nil
    end

    -- 切割：切割buff一旦生效即推进——身上已有切割就不该再推切割（无情打击/盗贼的尊严
    -- 反星忽略：反星留给后续终结技，不重切；08-27 回归修复：原 SnDDur>0 and CP<=0 条件，
    -- 反星后CP=1永远不满足→无限推切割）。
    -- Boss有星但切割未生效时必须切割消耗，绝不超时跳过（没按切割时宁可一直等在切割，
    -- 也不能跳过去把星丢给暗影步）；2秒超时仅保留给"星已消耗但buff检测延迟"的服务器延迟场景。
    -- openerSndDone 不在此处清除：保留到起手结束/脱战才清，
    -- 防止主循环切割兜底在buff检测延迟期间重复推切割
    if stepName == "snd" then
        if SnDDur > 0 then
            -- 切割已生效 → 正常推进（无情打击/盗贼的尊严反星忽略：反星留给后续终结技，不重切）
            openerPhase = openerPhase + 1
            return nil
        end
        if CP >= 1 then
            -- Boss身上有星：必须切割消耗，绝不超时跳过（没按切割/施放失败都不跳）
            if not openerSndDone then
                openerSndDone = true
                openerSndRecommendTime = GetTime()
            end
            return ID.SliceAndDice
        end
        if openerSndDone then
            -- 无星但切割buff未生效（服务器延迟）→ 最多等2秒后推进
            if GetTime() - openerSndRecommendTime > 2 then
                openerPhase = openerPhase + 1
                return nil
            end
            return nil  -- 继续等待buff生效
        end
        return nil
    end

    -- 转嫁：Boss身上有星必须先切割消耗，然后才能转嫁（不能覆盖Boss的星）
    -- 关键：必须等切割buff实际激活(SnDDur>0)后才能转嫁，防止服务器延迟导致转嫁浪费
    if stepName == "redirect" then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER_RED", "SnDDur=%.1f CP=%d RedirectCount=%d openerSndDone=%s",
                SnDDur, CP, RedirectCount, tostring(openerSndDone))
        end
        -- Boss无星(CP=0)时可以直接转嫁（不会覆盖Boss的星，5星变种场景）
        if CP <= 0 then
            if RedirectCount >= 1 then
                return ID.Redirect
            end
            -- 无存储星 → 跳过
            openerPhase = openerPhase + 1
            return nil
        end
        -- Boss有星：切割buff已激活 → 安全转嫁
        if SnDDur > 0 then
            openerSndDone = true
            -- 有转嫁存储星 → 释放转嫁
            if RedirectCount >= 1 then
                return ID.Redirect
            end
            -- 无存储星 → 跳过
            openerPhase = openerPhase + 1
            return nil
        end
        -- Boss有星且未推荐过切割 → 先切割消耗星
        if CP > 0 and not openerSndDone then
            openerSndDone = true
            return ID.SliceAndDice
        end
        -- 切割未实际激活 → 持续推荐切割直到buff注册（防止fallback推荐其他技能）
        if SnDDur <= 0 then
            return ID.SliceAndDice
        end
        -- Boss无星且切割已激活 → 安全转嫁
        if RedirectCount >= 1 then
            return ID.Redirect
        end
        -- 无存储星 → 跳过
        openerPhase = openerPhase + 1
        return nil
    end

    -- 死亡印记：已施放(CD开始)则推进，有星且CD就绪则持续推荐
    if stepName == "death_imprint" then
        if DeathImprintCD > CastWindow then
            openerPhase = openerPhase + 1
            return nil
        end
        if CP >= 1 then
            return ID.DeathImprint
        end
        return nil
    end

    -- 暗影步：姿态守卫（非潜行/非暗舞静默跳过，兼容直进树与潜行中途脱落），CD就绪且非黑名单才推荐，施放后自动推进
    if stepName == "shadowstep" then
        -- 姿态守卫：非潜行/非暗舞不推暗影步（直进树无此步，双保险）
        if StealthDur <= 0 and ShadowDanceDur <= 0 then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("OPENER", "shadowstep skip: not stealthed/dancing")
            end
            openerPhase = openerPhase + 1
            return nil
        end
        if ShadowstepCD <= CastWindow and not IsShadowStepBlocked() then
            return ID.Shadowstep
        end
        openerPhase = openerPhase + 1
        return nil
    end

    -- 锁喉：使用锁喉宏（-207），潜行/暗舞中且无绞喉DOT则持续推荐
    -- 09-13 加 TTD 门控：Boss 跑不完锁喉完整 18 秒则跳过本步骤（剩余跳数总伤不如一发
    -- 伏击，白丢一个 GCD）。典型场景是中途接手残血 Boss，起手序列照样从头跑一遍。
    -- params.TargetDeadTime 缺省（旧调用未传）时按 999 处理，保持原行为不变。
    if stepName == "garrote" then
        if (StealthDur > 0 or ShadowDanceDur > 0) and GarroteDur <= 0
            and (params.TargetDeadTime or 999) >= 18 then
            return -207
        end
        openerPhase = openerPhase + 1
        return nil
    end

    -- 攒星到5星：伏击（潜行/暗舞中）或出血（非潜行）
    if stepName == "build5" then
        if CP >= 5 then
            openerPhase = openerPhase + 1
            return nil
        end
        if StealthDur > 0 or ShadowDanceDur > 0 then
            -- 科隆加恩（enc 749）无后背：起手攒星也改用锁喉（与消失连招同口径）
            if UlduarBFGarroteOnly() then return ID.Garrote end
            return ID.Ambush
        end
        return ID.Hemorrhage
    end

    -- 割裂：已有割裂则跳过，5星则持续推荐，施放后(RuptureDur>0)自动推进
    if stepName == "rupture" then
        if RuptureDur > 0 or RuptureDur == -1 then
            openerPhase = openerPhase + 1
            return nil
        end
        if CP >= 5 then
            return ID.Rupture
        end
        return nil
    end

    -- 攒星：确保有星用于破甲（割裂/切割后可能0星，打出血获取星）
    if stepName == "build1" then
        if CP >= 1 then
            openerPhase = openerPhase + 1
            return nil
        end
        -- 无星：打出血攒星（潜行中同样用出血破潜行，与build5口径一致）
        return ID.Hemorrhage
    end

    -- 破甲：勾选开关且无破甲DEBUFF则强制释放（必须在暗影之舞前完成）
    if stepName == "expose_armor" then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER_EA", "useEA=%s EADur=%.1f CastWin=%.1f CP=%d", 
                tostring(LiuyueChrono:GetSpecConfig("useExposeArmor")), EADur, CastWindow, CP)
        end
        if LiuyueChrono:GetSpecConfig("useExposeArmor") and EADur <= CastWindow and CP >= 1 then
            return ID.ExposeArmor
        end
        -- EA已存在或开关关闭 → 跳过
        openerPhase = openerPhase + 1
        return nil
    end

    -- 暗影之舞：已施放则标记起手结束，CD就绪则持续推荐
    if stepName == "shadow_dance" then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER_SD", "SD_Dur=%.1f SD_CD=%.1f CastWin=%.1f enableSD=%s sdKnown=%s burstAllowed=%s shadowDanceAllowed=%s",
                ShadowDanceDur, ShadowDanceCD, CastWindow,
                tostring(LiuyueChrono:GetSpecConfig("enableShadowDance")), tostring(IsSpellKnown(ID.ShadowDance)),
                tostring(burstAllowed), tostring(shadowDanceAllowed))
        end
        -- 暗影之舞已激活 → 起手结束
        -- 战敏例外：舞激活不是终点，推进到 dance_entry（舞内第一步：暗影步+预谋锁喉）
        if ShadowDanceDur > 0 then
            if LiuyueChrono.subtletyVariant == "combat" and LiuyueChrono._subtletyCombat then
                openerPhase = openerPhase + 1
                return nil
            end
            openerPhase = 99
            openerDone = true
            return nil
        end
        -- 爆发权限+配置开启+CD就绪 → 推荐
        if shadowDanceAllowed and IsSpellKnown(ID.ShadowDance) and ShadowDanceCD <= CastWindow then
            local hasRenataki = CS:GetRenatakiSlot() ~= nil
            -- 药水已从爆发宏剥离，由 PotionManager 独立控制时机
            return hasRenataki and -210 or ID.ShadowDance
        end
        -- SD不可用 → 结束起手
        if not (shadowDanceAllowed and IsSpellKnown(ID.ShadowDance)) then
            openerPhase = 99
            openerDone = true
            return nil
        end
        return nil
    end

    -- 剑刃乱舞：CD就绪则推荐，已进入CD说明已开过则结束起手
    if stepName == "blade_flurry" then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER_BF", "BF_Dur=%.1f BF_CD=%.1f CastWin=%.1f enableBF=%s bfKnown=%s bfInternalCD=%.1f",
                BladeFlurryDur, BladeFlurryCD, CastWindow,
                tostring(enableBladeFlurry), tostring(IsSpellKnown(ID.BladeFlurry)),
                math.max(0, LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)))
        end
        -- 场景约束（延迟BF：穆鲁/加亚莱）：起手序列禁用剑刃乱舞，直接结束起手，BF延后到多目标窗口
        if params.sceneSkipOpenerBF then
            openerPhase = 99
            openerDone = true
            return nil
        end
        -- 内部CD追踪：覆盖服务器注册CD的延迟（~0.8秒）
        local bfInternalCDRemaining = LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)
        if bfInternalCDRemaining > 0 then
            -- BF刚推荐过，等待服务器注册CD → 起手结束
            openerPhase = 99
            openerDone = true
            return nil
        end
        -- BF已激活（buff检测）→ 不重复推荐，结束起手
        if BladeFlurryDur > 0 then
            openerPhase = 99
            openerDone = true
            return nil
        end
        -- GetSpellCD返回的CD（可能不准）
        if BladeFlurryCD > CastWindow then
            openerPhase = 99
            openerDone = true
            return nil
        end
        -- 配置开启+CD就绪 → 推荐剑刃乱舞宏，并记录推荐时间
        if enableBladeFlurry and IsSpellKnown(ID.BladeFlurry) and BladeFlurryCD <= CastWindow then
            bfLastRecommendTime = GetTime()
            -- 药水已从爆发宏剥离，由 PotionManager 独立控制时机
            -- 09-13 接回雷纳塔基饰品分流：原硬编码 -201（含饰品版）是 08-31 分流的第三处漏网
            -- （另两处为主循环优先级0.5 与双子潜行分支）。装雷纳塔基时该走无饰品版 -218，
            -- 饰品改在乱舞期间低能量单独开，否则饰品跟着起手 BF 一起开造成溢出。
            -- 本函数内取不到主循环的 bfMacroSeat（那是主循环 local），按同一口径就地算。
            return (CS:GetRenatakiSlot() ~= nil) and -218 or -201
        end
        -- BF不可用 → 结束起手
        openerPhase = 99
        openerDone = true
        return nil
    end

    -- ============================================================
    -- 舞内第一步（战敏专用）：暗影步 + 预谋锁喉
    -- ============================================================
    -- 代替毒敏/剑舞敏锐舞内的第一发伏击。用 -206 一键宏（预谋+暗影步+锁喉）：
    -- 预谋在进场已用掉时会静默跳过，宏天然容忍，不必拆成两次按键。
    -- 暗影步被 Boss 黑名单禁用或在 CD → 退化为纯预谋锁喉宏 -207
    -- （用户口径：不能用暗影步的 Boss 就不用暗影步，直接打预谋锁喉）。
    -- 三条退出：①锁喉已挂上 ②舞未激活（异常路径）③舞剩余不足阈值仍没挂上
    -- （多半是能量不够或脱离近战），放弃等待交回主循环，避免占着一整轮舞空转。
    if stepName == "dance_entry" then
        local SC = LiuyueChrono._subtletyCombat
        local minLeft = (SC and SC.DANCE_ENTRY_MIN_LEFT) or 3
        -- GarroteDur == -1 表示“存在但时间未知”，同样算已挂上（不能按 <=0 判空）
        if ShadowDanceDur <= 0 or GarroteDur > 0 or GarroteDur == -1
            or ShadowDanceDur <= minLeft then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("OPENER_DANCE_ENTRY",
                    "give up: SD_Dur=%.1f GarroteDur=%.1f minLeft=%.1f",
                    ShadowDanceDur, GarroteDur, minLeft)
            end
            openerPhase = 99
            openerDone = true
            return nil
        end
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("OPENER_DANCE_ENTRY",
                "recommend: SD_Dur=%.1f ssCD=%.1f blocked=%s",
                ShadowDanceDur, ShadowstepCD, tostring(IsShadowStepBlocked()))
        end
        if ShadowstepCD <= CastWindow and not IsShadowStepBlocked() then
            return -206   -- 预谋+暗影步+锁喉
        end
        return -207       -- 预谋+锁喉（暗影步不可用）
    end

    return nil
end

-- ============================================================
-- 盗贼三系共享动作席位表（敏锐/刺杀/战斗通用，第一个加载的盗贼循环定义，
-- 其余盗贼循环复用 LiuyueChrono.RogueSharedActions）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local ROGUE_SHARED_ACTIONS = {
    {48660,  "spell", "出血"},
    {48672,  "spell", "割裂"},
    {48668,  "spell", "刺骨"},
    {48691,  "macro", "#showtooltip 伏击\n/cast 预谋\n/cast 伏击"},
    {1784,   "spell", "潜行"},
    {6774,   "spell", "切割"},
    {57934,  "macro", "#showtooltip 嫁祸诀窍\n/cast [help] [target=focus, help] [target=targettarget, help] 嫁祸诀窍"},
    {-208,   "macro", "#showtooltip 嫁祸诀窍\n/cast [help] [target=focus, help] [target=targettarget, help] 嫁祸诀窍"},
    {1282538,"spell", "转嫁"},
    {1284398,"spell", "死亡印记"},
    {8647,   "spell", "破甲"},
    {51723,  "macro", "#showtooltips 刀扇\n/cast 预谋\n/cast 刀扇"},
    {-201,   "macro", "/cast 剑刃乱舞\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {-218,   "macro", "/cast 剑刃乱舞\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {14185,  "spell", "伺机待发"},
    {26889,  "spell", "消失"},
    {51713,  "macro", "#showtooltip 暗影之舞\n/cast 暗影之舞\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {-210,   "macro", "#showtooltip 暗影之舞\n/cast 暗影之舞\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {57993,  "spell", "毒伤"},
    {36554,  "spell", "暗影步"},
    {14183,  "spell", "预谋"},
    {1284409,"macro", "#showtooltip 锁喉\n/cast 预谋\n/cast 锁喉"},
    -- 跟公共平砍席位一致，只攻击当前存活的敌对目标。
    {6603,   "macro", "/startattack [nostealth,harm,nodead]"},
    -- 【11-16】平A破潜席位（三系共享）：6603 的宏带 [nostealth] 潜行中是死键；
    --   本条不带门控 —— 潜行中按下去照样开始挥砍并**顺手破潜**，零能量消耗。
    --   用途：消失后能量不够毁伤/锁喉时，别让按钮挂着放不出的技能（"消失后发呆"）。
    {-6603,  "macro", "/startattack"},
    {-112,   "macro", "/use 10\n/use 通用热力工程炸药\n/use [@player] 萨隆邪铁炸弹"},
    {-204,   "macro", "#showtooltips\n/cast 切割\n/cast 潜行"},
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
    {-221,   "macro", "/use 不灭药水"},
    {-222,   "macro", "/use 狂野魔精药水"},
    {-207,   "macro", "#showtooltips\n/cast 预谋\n/cast 锁喉"},
    {-206,   "macro", "#showtooltips\n/cast 预谋\n/cast 暗影步\n/cast 锁喉"},
    {-212,   "macro", "#showtooltips\n/cast 预谋\n/cast 暗影步\n/cast 伏击"},
    {-213,   "macro", "#showtooltips\n/cast 预谋\n/cast 伏击"},
    {-214,   "macro", "#showtooltips\n/cast 预谋\n/cast 伏击\n/cast 锁喉"},
    {-215,   "macro", "#showtooltips\n/cast 预谋\n/cast 暗影步\n/cast 伏击\n/cast 锁喉"},
    {-209,   "macro", "#showtooltips 刺骨\n/cast 暗影步\n/cast 刺骨"},
    {31665,  "spell", "敏锐大师"},
    {48666,  "spell", "毁伤"},
    {51662,  "spell", "血之饥渴"},
    {14177,  "spell", "冷血"},
    {48676,  "spell", "锁喉"},
    {1766,   "spell", "脚踢"},
    {-755,   "macro", "#showtooltip 脚踢\n/cast [@boss1] 脚踢"},
    -- 离目标打断扩展席位（boss2-5 + focus）：APL:GetOffTargetKickSeat 按命中令牌返回对应席位，零设置、不换目标
    {-756,   "macro", "#showtooltip 脚踢\n/cast [@boss2] 脚踢"},
    {-757,   "macro", "#showtooltip 脚踢\n/cast [@boss3] 脚踢"},
    {-758,   "macro", "#showtooltip 脚踢\n/cast [@boss4] 脚踢"},
    {-759,   "macro", "#showtooltip 脚踢\n/cast [@boss5] 脚踢"},
    {-760,   "macro", "#showtooltip 脚踢\n/cast [@focus] 脚踢"},
    {-762,   "macro", "#showtooltip 脚踢\n/target 维扎克斯将军\n/cast 脚踢\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
    {-300,   "macro", "/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {-216,   "macro", "/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {-217,   "macro", "#showtooltip 毒伤\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast 毒伤"},
    {-200,   "macro", "/use item:7676"},
    {13,     "macro", "/use 13"},
    {14,     "macro", "/use 14"},
    {26669,  "spell", "闪避"},
    {48659,  "spell", "佯攻"},
    -- 暗影斗篷席位（10-25 补）：消失前斗篷门 + 场景躲技能 feintCloak 出口共用；
    -- 此前表内无 31224 席位，L3873 场景斗篷出口返回的 spellID 查表落空恒失效（潜藏bug一并修复）
    {31224,  "spell", "暗影斗篷"},
}
LiuyueChrono.RogueSharedActions = ROGUE_SHARED_ACTIONS

-- ============================================================
-- 工程手套/炸弹卡CD共享逻辑（敏锐/战斗/刺杀三系复用）
-- 复用死席位 -112（原纯手套+炸弹宏，无任何触发点）作卡CD席位，不新增席位——
-- 战斗贼 = 共享60 + 独有3 = 63 已顶满 2^BITWIRE_BIT_LEN(6)-1 容量上限。
-- 改 -112 的 action[3] 三系同步生效（战斗 COMBAT_ACTIONS 是共享表项的浅拷贝引用）。
-- ============================================================
-- -112 辅助拆分后恒为纯手套宏 "/use 10"（炸弹已拆到公共 -113，由 AuxManager:CheckBombs 判定）。
-- 公共席位区 -112 首匹配覆盖本表项，此重建仅保持 ROGUE_SHARED_ACTIONS 表内一致；开关门控在推荐侧（Aux）。
-- 安全侧 ActionList 是注入快照，本函数只改非安全侧条目，需由调用方触发 ReinjectActions 重注入生效（战内锁死→脱战补建）。
local function RebuildRogueGloveBombMacro()
    -- 辅助拆分后 -112 恒为纯手套宏（炸弹已拆到公共 -113，由 AuxManager:CheckBombs 判定）。
    -- 公共席位区 -112 首匹配覆盖本表项，此重建仅保持表内一致；开关门控在推荐侧（Aux）。
    for _, action in ipairs(ROGUE_SHARED_ACTIONS) do
        if action[1] == -112 then action[3] = "/use 10" end
    end
end
LiuyueChrono.RebuildRogueGloveBombMacro = RebuildRogueGloveBombMacro
RebuildRogueGloveBombMacro()

-- 配置切换即时生效：重建 -112 宏文本 + 重注入安全侧动作条（战内安全属性锁死→pcall 兜底；
-- 脱战 PLAYER_REGEN_ENABLED / 切专精 RebuildForSpec 会再重建重注入一次）
local function ApplyRogueItemMacroChange()
    RebuildRogueGloveBombMacro()
    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.ReinjectActions then
        pcall(LiuyueChrono.RotationButton.ReinjectActions)
    end
end
LiuyueChrono.ApplyRogueItemMacroChange = ApplyRogueItemMacroChange

-- 脱战补齐钩子：战斗中切 useGloves/useBombs 时 ReinjectActions 被 InCombatLockdown 跳过（安全侧未更新、避免 ADDON_ACTION_BLOCKED），
-- 脱战后在此重建宏文本+重注入使切换最终生效（对齐 FrostDK PLAYER_REGEN_ENABLED 补齐；与战斗事件监听分开）
local rogueRegenFrame = CreateFrame("Frame")
rogueRegenFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
rogueRegenFrame:SetScript("OnEvent", function()
    if not LiuyueChrono:IsSpecListening("subtlety") then return end
    ApplyRogueItemMacroChange()
end)

-- 工程手套/炸弹卡CD共享判定（三系循环复用）：收编至 AuxManager，返回推荐席位（-112手套/-113炸弹）或 nil。
-- ★2026-10 重构：彻底去掉 CS:KnowsEngineering() 门控——本服专业检测 API 不可靠（GetNumTradeSkills
--   是制作窗口配方恒 false），工程号也被误判 false 挡死手套炸弹。改用 LiuyueToolbox 验证过的
--   「enable==1（有使用效果）+ 用过即认领（进过 CD = /use 真生效）+ 乐观探测窗口（试探首次）」：
--   手套走 CS:GetGlovesCD()（enable~=1 或没认领返 999，认领后 0=就绪）；炸弹走背包数量 + GetBagItemCD
--   用过认领。非工程代附手套/BOE 炸弹 /use 静默失败不进 CD → 不认领 → 探测窗口后 30s 冷却再试
--   （窗口 2s + 30s 冷却，不恒推荐，兼顾记忆 0a3178e2 防卡宏）。
-- ★2026-10 重大修正（用户报「刺杀起手手套炸弹没用+图标不对」）：删除原「2 秒闩锁」——它让 -112 每 2s
--   只被推荐 1 拍（100ms），安全侧通道随即被兜底席位 6603 重绑（实测日志铁证：REC=炸弹宏(-112) 但
--   CLICK bound=1 act=6603），玩家点击几乎永远错过 -112 → 手套炸弹整场不触发。off-GCD 物品本应「就绪即
--   持续推荐直到用掉进 CD」，靠 GetGlovesCD/背包 CD 自然收敛（用掉→进 CD→gReady/bReady=false 停推），
--   根本不需要闩锁。乐观探测同步改「2s 窗口」：未认领时连续推荐 2s 给玩家点击时机（原 1 拍窗口玩家
--   根本点不中→手套永远认领不上→/reload 后起手永不触发）。
-- OR 门控（任一就绪即推，规避冰法「一道门死全死」教训 d365f5b4）。
-- 认领/乐观探测状态已迁入 AuxManager（全职业通用）；本处不再保留盗贼私有探测变量。
-- 收编至 AuxManager（全职业通用判定）：返回推荐席位（-112手套 / -113炸弹）或 nil。
-- 调用点改为接收返回席位（不再硬编码 -112）；手套/炸弹各自独立门控/开关，可单独执行。
-- 潜行门控仅作用于炸弹（Aux:CheckBombs 内部），手套不破潜不受限；场景/读条门控同 Aux。
function LiuyueChrono.RogueGloveBombReady(now)
    local Aux = LiuyueChrono.AuxManager
    if not Aux then return nil end
    return Aux:CheckGloves() or Aux:CheckBombs()
end

-- GetNextSpell 的 upvalue 数逼近 Lua 5.1 单函数 60 上限：源码版恰好 60，
-- 混淆/string 编码会再引入 1 个 upvalue（解码函数）导致溢出，整文件编译失败。
-- 对策：把 GetNextSpell 引用的 chunk 级 local function 收进 FN 表，函数体内改用 FN.xxx 调用，
-- 这些函数就只占 FN 这 1 个 upvalue。今后新增被 GetNextSpell 调用的辅助函数，请一并挂进 FN。
local FN = {
    GetBossCastElapsed = GetBossCastElapsed,
    GetLastHitFinisher = GetLastHitFinisher,
    GetOpenerSequence = GetOpenerSequence,
    GetOpenerSpell = GetOpenerSpell,
    GetSceneVanishTimelineSpell = GetSceneVanishTimelineSpell,
    GetSimBossName = GetSimBossName,
    GetVanishBurstSpell = GetVanishBurstSpell,
    HasEnergyRuneBuff = HasEnergyRuneBuff,
    IsHaTActive = IsHaTActive,
    IsShadowStepBlocked = IsShadowStepBlocked,
    ShouldUseShadowStepEvisc = ShouldUseShadowStepEvisc,
    StealthComboCascade = StealthComboCascade,
    TocScanScene = TocScanScene,
    UlduarBFGarroteOnly = UlduarBFGarroteOnly,
    UpdateShadowDanceComplete = UpdateShadowDanceComplete,
    UpdateTTLTier = UpdateTTLTier,
    VanishDIAligned = VanishDIAligned,
    XtDetectHeart = XtDetectHeart
}
LiuyueChrono:RegisterRotation("subtlety", {
    meta = {
        class = "ROGUE", tab = 3, order = 1, label = "敏锐",
        keyTalents = {
            -- 暗影之舞(51点天赋)、预谋(21点天赋)、暗影步(31点天赋)
            { tab = 3, spellID = 51713, name = "暗影之舞" },
            { tab = 3, spellID = 14183, name = "预谋" },
            { tab = 3, spellID = 36554, name = "暗影步" },
        },
    },
    ActionEntries = ROGUE_SHARED_ACTIONS,
    name = "小六月（盗贼-敏锐）",

    GetDefaultConfig = function()
        return {
            -- 奥杜尔拆解者：心脏阶段专用流程（75% 留能量 → 嫁祸/转嫁/死印/消失/暗舞爆发）
            xtHeartOptimize = true,
            -- 智能嫁祸
            autoTricks = true,
            autoTricksNonBoss = false,
            -- 自动爆发
            autoBurst = true,
            autoBurstNonBoss = false,
            -- 启用起手输出逻辑（自动检测0/5/10星档位）
            enableOpener = true,
            -- 起手打破甲
            useExposeArmor = false,
            useExposeArmorNonBoss = false,
            -- 自动打断（脚踢）
            autoKick = false,
            -- 自动保命（闪避/佯攻）
            autoDefense = false,
            -- 半自动AOE
            smartAOE = true,
            -- 技能开关
            enableShadowDance = true,
            enableVanish = true,
            -- 【11-09】消失躲一切：开=有躲技能机制的首领保留一个消失专门躲；关=完全按时间轴打爆发
            vanishReserveAll = true,
            enablePreparation = true,
            enableBladeFlurry = true,
            enableThistleTea = true,
            -- 暗影步总开关：关闭后永不推荐暗影步（含起手/刺骨宏/消失连招），改走普通技能（2026-10-12 用户加）
            autoShadowStep = true,
            -- 工程手套/炸弹卡CD（有了就用，独立开关）：关闭后 -112 动态宏移除对应行、循环不再推荐
            useGloves = true,
            useBombs = true,
            -- 暗影步黑名单（简化版·单一名单）：默认预设 16 个 Boss（见文件头 ShadowStepBossList），用户可增删
            shadowStepList = SSDefaultList(),
        }
    end,

    GetOptions = function()
        return {
            xtHeartOptimize = {
                type = "toggle",
                name = "拆解者心脏专用流程",
                desc = "奥杜尔拆解者（XT-002）：本体 75% 起留能量，心脏出现后按 嫁祸→转嫁→死亡印记→消失→暗影之舞 打一套；心脏期只打暗影步伏击/刺骨，不补割裂锁喉，不做临死倾泻。",
                order = 0.5,
                get = function() return LiuyueChrono:GetSpecConfig("xtHeartOptimize") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("xtHeartOptimize", v and true or false) end,
            },
            subHeader = {
                type = "header",
                name = "【敏锐贼专精设置】",
                order = 1,
            },
            -- 智能嫁祸
            autoTricks = {
                type = "toggle",
                name = "智能嫁祸 (BOSS战)",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoTricks") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTricks", v) end,
            },
            autoTricksNonBoss = {
                type = "toggle",
                name = "智能嫁祸 (非BOSS战)",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoTricksNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTricksNonBoss", v) end,
            },
            -- 自动爆发（BOSS战，总开关）
            autoBurst = {
                type = "toggle",
                name = "自动爆发 (BOSS战)",
                desc = "BOSS战自动爆发，控制下方子开关",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "自动爆发 (非BOSS战)",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            -- 自动爆发子选项
            burstSubHeader = {
                type = "header",
                name = "【自动爆发子选项（需开启自动爆发）】",
                order = 6,
            },
            enableShadowDance = {
                type = "toggle",
                name = "暗影之舞",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("enableShadowDance") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableShadowDance", v) end,
            },
            enableVanish = {
                type = "toggle",
                name = "消失",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("enableVanish") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableVanish", v) end,
            },
            vanishReserveAll = {
                type = "toggle",
                name = "消失躲一切",
                desc = "开启后预留消失，在埃兰之影魔爆术、玛克扎尔王子暗影新星或格鲁尔碎裂读条最后 0.35 秒推荐。关闭后不为这三招保留消失。",
                order = 8.5,
                get = function() return LiuyueChrono:GetSpecConfig("vanishReserveAll") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("vanishReserveAll", v) end,
            },
            enablePreparation = {
                type = "toggle",
                name = "伺机待发",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("enablePreparation") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enablePreparation", v) end,
            },
            enableBladeFlurry = {
                type = "toggle",
                name = "剑刃乱舞",
                order = 10,
                -- 战敏天赋（暗影之舞+闪电反射）走独立分支，代码里硬编码一律不推剑刃乱舞，
                -- 此开关对战敏完全失效 → 直接隐藏，避免玩家看到开关却不起作用而误以为坏了。
                -- 毒敏/剑舞敏锐照常显示（AceConfigDialog 每次渲染重新求值，切天赋后面板刷新即生效）
                hidden = function() return LiuyueChrono.subtletyVariant == "combat" end,
                get = function() return LiuyueChrono:GetSpecConfig("enableBladeFlurry") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableBladeFlurry", v) end,
            },
            enableThistleTea = {
                type = "toggle",
                name = "菊花茶",
                desc = "勾选后能量不足时自动吃菊花茶，不勾则不吃",
                order = 10.1,
                get = function() return LiuyueChrono:GetSpecConfig("enableThistleTea") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableThistleTea", v) end,
            },
            -- 启用起手输出逻辑
            enableOpener = {
                type = "toggle",
                name = "启用起手输出逻辑",
                desc = "勾选后自动检测起手档位（0星/5星/10星）；不勾选则默认按0星起手\n档位判定：转嫁存储星+目标身上星\n10星=转嫁1~5星+目标1~5星 | 5星=转嫁0星+目标1~5星 | 0星=转嫁0星+目标0星",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("enableOpener") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableOpener", v) end,
            },
            -- 起手打破甲
            useExposeArmor = {
                type = "toggle",
                name = "起手打破甲 (BOSS战)",
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("useExposeArmor") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useExposeArmor", v) end,
            },
            useExposeArmorNonBoss = {
                type = "toggle",
                name = "起手打破甲 (非BOSS战)",
                order = 13,
                get = function() return LiuyueChrono:GetSpecConfig("useExposeArmorNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useExposeArmorNonBoss", v) end,
            },
            -- 自动打断
            autoKick = {
                type = "toggle",
                name = "自动打断",
                desc = "勾选后自动打断目标施法（脚踢），并始终预留25点能量给脚踢",
                order = 14,
                get = function() return LiuyueChrono:GetSpecConfig("autoKick") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoKick", v) end,
            },
            -- 自动保命
            autoDefense = {
                type = "toggle",
                name = "自动保命",
                desc = "勾选后：受到近战物理攻击时自动开闪避；自身血量低于25%时对目标打佯攻降仇恨",
                order = 14.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoDefense") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoDefense", v) end,
            },
            -- 半自动AOE
            smartAOE = {
                type = "toggle",
                name = "半自动AOE",
                order = 15,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            -- 暗影步总开关（2026-10-12 用户加）：关闭后 IsShadowStepBlocked 恒拦截，所有暗影步推荐点走普通替代
            autoShadowStep = {
                type = "toggle",
                name = "自动暗影步",
                desc = "关闭后永不推荐暗影步（含起手/刺骨宏/消失连招），改走普通技能（刺骨/伏击）",
                order = 15.9,
                get = function() return LiuyueChrono:GetSpecConfig("autoShadowStep") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoShadowStep", v) end,
            },
            -- 工程手套/炸弹卡CD（有了就用）：独立开关，切换后即时重建 -112 动态宏并重注入生效
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "勾选＝工程手套CD好即卡CD独立使用（不再等爆发窗）；取消＝不推荐手套（切换后即时重建宏生效）",
                order = 15.93,
                get = function() return LiuyueChrono:GetSpecConfig("useGloves") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useGloves", v) if LiuyueChrono.ApplyRogueItemMacroChange then LiuyueChrono.ApplyRogueItemMacroChange() end end,
            },
            useBombs = {
                type = "toggle",
                name = "炸弹",
                desc = "勾选＝工程炸弹（萨隆邪铁/通用热力）有了就卡CD独立使用；取消＝不投弹（需学工程；切换后即时重建宏生效）",
                order = 15.94,
                get = function() return LiuyueChrono:GetSpecConfig("useBombs") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useBombs", v) if LiuyueChrono.ApplyRogueItemMacroChange then LiuyueChrono.ApplyRogueItemMacroChange() end end,
            },

            -- ============================================================
            -- 【暗影步黑名单】（极简版·单一名单）
            -- 交互：下拉选中 →「删除」移除；「默认」恢复 16 个预设；输入框填名 →「新增」加入。
            -- 名字校验（去空格/限长/拒重名）；改动即时生效，无需 /reload。
            -- ============================================================
            ssBlHeader = {
                type = "header",
                name = "【暗影步黑名单】",
                order = 16,
            },
            ssRuleHint = {
                type = "description", order = 16.05,
                name = "名单外另有机制限制，包括夜之魇本体、埃兰烈焰花环期间和科隆加恩双臂。",
            },
            ssListSelect = {
                type = "select",
                name = "黑名单",
                desc = "选中一个 BOSS，再点「删除」移除",
                order = 16.1,
                width = "double",
                values = function()
                    local vals = {}
                    for _, n in ipairs(GetSSList()) do vals[n] = n end
                    if next(vals) == nil then vals[""] = "（名单为空）" end
                    return vals
                end,
                get = function()
                    if ssSelectedBoss ~= "" and not IsSSNameInUse(ssSelectedBoss) then ssSelectedBoss = "" end
                    return ssSelectedBoss
                end,
                set = function(_, key) ssSelectedBoss = key end,
            },
            ssRemoveBtn = {
                type = "execute",
                name = "删除",
                desc = "移除下拉选中的 BOSS",
                order = 16.2,
                width = "normal",
                func = function()
                    if ssSelectedBoss == "" then
                        LiuyueChrono:Print("|cFFFF4444请先在下拉菜单选中要删除的 BOSS。|r")
                        return
                    end
                    local ok, err = SSListRemove(ssSelectedBoss)
                    if ok then
                        LiuyueChrono:Print("|cFF44FF44已移除「" .. ssSelectedBoss .. "」。|r")
                        ssSelectedBoss = ""
                    else
                        LiuyueChrono:Print("|cFFFF4444删除失败：" .. tostring(err) .. "|r")
                    end
                    RefreshSSList()
                end,
            },
            ssRestoreBtn = {
                type = "execute",
                name = "默认",
                desc = "恢复为默认 16 个 BOSS",
                order = 16.5,
                width = "normal",
                func = function()
                    LiuyueChrono:SetSpecConfig("shadowStepList", SSDefaultList())
                    ssSelectedBoss = ""
                    LiuyueChrono:Print("|cFF44FF44已恢复默认（16 个预设 BOSS）。|r")
                    RefreshSSList()
                end,
            },
            ssNameInput = {
                type = "input",
                name = "新增 BOSS",
                desc = "输入名字后点「新增」，须与游戏内目标名一致",
                order = 16.3,
                width = "double",
                get = function() return ssCustomNameInput end,
                set = function(_, v) ssCustomNameInput = v or "" end,
            },
            ssAddBtn = {
                type = "execute",
                name = "新增",
                desc = "把输入框的 BOSS 名加入黑名单",
                order = 16.4,
                width = "normal",
                func = function()
                    local name, err = ValidateSSName(ssCustomNameInput)
                    if not name then
                        LiuyueChrono:Print("|cFFFF4444" .. tostring(err) .. "|r")
                        return
                    end
                    local ok, err2 = SSListAdd(name)
                    if ok then
                        ssCustomNameInput, ssSelectedBoss = "", name
                        LiuyueChrono:Print("|cFF44FF44已新增「" .. name .. "」。|r")
                    else
                        LiuyueChrono:Print("|cFFFF4444新增失败：" .. tostring(err2) .. "|r")
                    end
                    RefreshSSList(ok)
                end,
            },
        }
    end,

    GetNextSpell = function(dodgeReserve)
        local APL = LiuyueChrono.APL
        local ID = APL.ID

        -- XT-002 拆解者：心脏阶段专用流程（可在专精设置里关掉 xtHeartOptimize）
        if LiuyueChrono:GetSpecConfig("xtHeartOptimize") ~= false then
            local okX, xtRes = pcall(XtHeartRule)
            if okX and xtRes then return xtRes end
        end

        local CastWindow = APL:GetCastWindow()
        local NextSpellID = ID.StartAttack
        local inCombat = UnitAffectingCombat("player")

        -- 战斗时间追踪
        if inCombat and not combatStartTime then
            combatStartTime = GetTime()
            LiuyueChrono._combatStartTime = combatStartTime   -- 诊断器用
            LiuyueChrono._vanishWin.diag.lastSig = ""  -- 进战重置诊断签名：消失脱战再进战时同轮次日志可再次输出
            LiuyueChrono._vanishWin.diag.lastWinKey = ""
            _vs.prepCDAtCombatStart = CS:GetSpellCD(ID.Preparation) or 0  -- 伺机CD快照：区分本场使用与上场残留
            _vs.lastVanishCD = CS:GetSpellCD(ID.Vanish) or 0              -- 消失CD基线：排除进战前残留CD的误计（消失引起脱战再进战时重复执行也安全）
            _vs.lastVanishTime = 0                                        -- 窗口防重叠基线：进战重置
            -- 启动 FightEstimator（DPS预估战斗时长）
            if LiuyueChrono:GetConfig("enableDpsPrediction") and LiuyueChrono.FightEstimator then
                local feEncID = LiuyueChrono.currentEncounterID or 0
                local feBossName = CS:UnitNameCached("target") or ""
                LiuyueChrono.FightEstimator:StartFight(feEncID, feBossName)
            end
        end
        if not inCombat then
            combatStartTime = nil
            LiuyueChrono._combatStartTime = nil
            VP:Reset()
            -- 清理 FightEstimator
            if LiuyueChrono.FightEstimator then
                LiuyueChrono.FightEstimator:Reset()
            end
        end
        local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0
-- 【11-09】首领交战计时：锋鳞/托里姆/布胖这类「前置阶段很长」的首领，
--   进战时间 ≠ 打首领时间；场景时间轴改吃 BossClock 的口径（见 BossStrats.timelineAnchor）
local BC = LiuyueChrono.BossClock
if BC then BC:Update() end

        -- 潜行检测：优先用 IsStealthed()（不依赖法术 ID 匹配）
        local StealthDur = 0
        if IsStealthed and IsStealthed() then
            StealthDur = 999  -- 在潜行中，标记为正数（各调用点仅做 >0 判断）
        else
            StealthDur = CS:GetBuff("player", ID.Stealth, "HELPFUL|PLAYER")
        end
        local StealthCD = CS:GetSpellCD(ID.Stealth)
        local VanishCD = CS:GetSpellCD(ID.Vanish)

        -- 消失轮次由实际CD派生：CD向上起跳⇒真实施放一次（按漏推荐不计数，下帧自动重试）
        -- 伺机待发会把消失CD重置为0（向下跳），不会误计；天然兼容手动施放
        if VanishCD > _vs.lastVanishCD + 0.5 and inCombat then
            _vs.vanishCastCount = _vs.vanishCastCount + 1
            _vs.lastVanishTime = combatTime   -- 记录本次消失时点（含手动），供下一轮窗口防重叠
        end
        _vs.lastVanishCD = VanishCD
        _vs.flagFirstVanishUsed = _vs.vanishCastCount >= 1
        _vs.flagSecondVanishUsed = _vs.vanishCastCount >= 2
        _vs.flagThirdVanishUsed = _vs.vanishCastCount >= 3

        -- 脱战时重置起手序列状态
        -- 潜行只能在战前用（起手准备），消失只能在战中用（连招）
        -- VanishCD>0 说明刚用了消失（短暂脱战）→ 不重置opener，消失连招继续
        -- VanishCD<=0 说明是真正脱战或战前潜行 → 重置opener，从头起手
        if not inCombat then
            if VanishCD <= CastWindow and not openerOocResetDone then
                -- 一次性重置：仅在刚脱战时执行一次，避免脱战潜行期间
                -- 每帧清零 openerTier/openerPhase 与 GetOpenerSpell 检测形成无限循环
                -- （起手序列永远无法推进，卡死在 phase=0 step=tricks）
                openerDone = false
                _vs.openerDanceFired = false   -- 【10-22】真脱战(消失CD就绪)清「开场舞已放」记号：下场真开场能重走opener快捷通道
                openerPhase = 0
                openerTier = nil
                openerTree = nil
                openerTreeLocked = false
                openerSndDone = false
                openerDiagLogged = false
                openerOocResetDone = true
                -- openerSndRecommendTime/openerBuffDumped 不在此重置：
                -- 它们只在 GetOpenerSpell 内引用，不作为 GetNextSpell 的 upvalue
                -- openerSndDone=false 后它们的值不会被检查
            end
            openerPreCombatTier = nil
            if StealthDur <= 0 and VanishCD <= CastWindow then
                -- 脱战+非潜行（非消失短暂脱战）：起手不运行，清零进度保证下次潜行/进战从头起手
                -- （防止战前"潜行→取消→再潜行"循环残留旧进度，如直接从暗影步开始、跳过切割耗星）
                -- 仅清 phase/sndDone，不清 openerTier：避免与检测形成循环（且State A会重新锁档）
                openerPhase = 0
                openerSndDone = false
            end
            if StealthDur <= 0 then
                -- 非潜行脱战：重置消失爆发状态
                _vs.flagFirstVanishUsed = false
                _vs.flagPrepUsedAfterVanish = false
                _vs.flagSecondVanishUsed = false
                _vs.flagThirdVanishUsed = false
                _vs.vanishCastCount = 0
                _vs.lastVanishTime = 0
                _vs.shadowDanceComplete = false
                _vs.shadowDanceWasActive = false
                _vs.inFelmystFight = false   -- 菲米丝战斗锁：真正脱战(StealthDur<=0)才清，消失短暂脱战保持连招
                _vs.inRazorscaleFight = false   -- 锋鳞战斗锁：同菲米丝，真正脱战(StealthDur<=0)才清
                _vs.pendingDodgeEvasion = false   -- 脱战清空躲技能补闪避状态（防跨战斗残留误触发）
            end
            -- 潜行中脱战（消失导致）：保持消失状态标志，仅重置其他
            -- 这样消失连招完成后重新进战，伺机待发等逻辑仍能正常工作
            -- 重置技能锁
            _locks.tricks = false
            _locks.shadowStep = false
            _locks.vanish = false
            _locks.premeditation = false
            -- 重置暗影步爆发锁
            _vs.shadowStepUsedLock = false
            _vs.shadowStepWasReady = false
            _vs.lastCP = 0
            _vs.lastCPGainTime = -100
            -- 重置TTL评估
            lastTTLEval = -100
            currentTier = nil
            -- 重置饰品连招
            trinketComboStep = 0
            -- 重置暗影之舞就绪时间戳
            shadowDanceReadyTime = nil
            -- 【10-25 剑舞敏】重置剑刃乱舞就绪时间戳与储能诊断开关
            _vs.bladeFlurryReadyTime = nil
            _vs.bfPoolLogged = false
            sndFallbackTimer = nil
            sndWaitStart = nil
            -- 重置饰品缓存
            CS:ResetTrinketCache()
            -- 重置能量追踪
            _vs.energyRateSmooth = 0
            _vs.lastEnergySample = 0
            _vs.lastEnergySampleTime = 0
            -- 重置老虎Boss过渡状态
            tigerBossWasUntargetable = false
            tigerBossTransitionTime = 0
            -- 重置TOC1三阶段锁存
            tocBeastsPhase = 0
            _rt.lastTocDiagSig = ""   -- 09-13 同步重置诊断签名：脱战再进战时同一组状态可再次输出
            -- 重置XT-002心脏锁存（脱战再进战重新走 P1本体→P2心脏→P3常规）
            xtHeartSeen, xtHeartDone, xtTricksUsed, xtHeartPhase = false, false, false, false
        else
            -- 进战：清除脱战重置标志，下次脱战时可再重置一次
            openerOocResetDone = false
        end

        -- 场景Boss早期检测（影响脱战起手嫁祸决策）
        local sceneSkipOpenerTricks = false
        local sceneSkipOpenerBF = false
        -- 09-13 拆分：sceneSkipOpenerTricks 的语义是「跳过起手嫁祸」，但双子专属约束块与
        -- 双子潜行BF分支一直直接拿它当「当前是双子」用。两者眼下等价（只有双子会置它），
        -- 但一旦将来有别的 Boss 也要跳过起手嫁祸，就会自动继承双子的全部专属规则
        -- （4-7秒强开BF、Prep后BF需血量≤38%）——错误行为。故引入 sceneIsTwin 承载「是双子」，
        -- sceneSkipOpenerTricks 回归纯粹的技能级语义。
        local sceneIsTwin = false
        -- 战前禁药场景（策略表 noPrePot 字段，如科隆加恩749）：禁用战前偷药，药水改随战斗内剑刃乱舞同步喝
        local sceneNoPrePot = false
        if LiuyueChrono:GetConfig("bossStratsEnabled") then
            local _eBoss = FN.GetSimBossName()
            local _eID = LiuyueChrono.currentEncounterID or 0
            local _strat = LiuyueChrono.BossStrats:GetStrategy(_eBoss, _eID)
            if _strat and _strat.name == "瓦格里双子" then
                sceneIsTwin = true
                sceneSkipOpenerTricks = true
            end
            -- 延迟BF场景（穆鲁/加亚莱等，策略表delayedBF字段）：起手序列禁用剑刃乱舞（BF延后到多目标窗口）
            if _strat and _strat.delayedBF then
                sceneSkipOpenerBF = true
            end
            -- TOC1诺森德猛兽场景（beastPhases）：BF天赋P1禁BF，起手序列的blade_flurry步骤直接跳过
            -- 天赋识别按学会的技能：会剑刃乱舞且不会暗影之舞→BF套（SD套P1起手正常开舞）
            if _strat and _strat.beastPhases
                and IsSpellKnown(ID.BladeFlurry) and not IsSpellKnown(ID.ShadowDance) then
                sceneSkipOpenerBF = true
            end
            -- 战前禁药场景（noPrePot，科隆加恩749）：置位后下方战前偷药调用被跳过
            if _strat and _strat.noPrePot then
                sceneNoPrePot = true
            end
            -- XT-002拆解者心脏场景（xtScene）：更新心脏锁存 + 心脏出现前禁起手嫁祸
            --   （嫁祸留给本体消失≤75%时放，吃「攻击后触发10秒增伤」覆盖心脏爆发窗口）
            if _strat and _strat.xtScene then
                FN.XtDetectHeart()   -- 更新 xtHeartSeen/Done/xtHeartPhase（文件级锁存）
                if not xtHeartSeen and not xtTricksUsed then
                    sceneSkipOpenerTricks = true   -- 心脏未出且嫁祸未放：压制起手嫁祸
                end
            end
            -- 09-13 修复：原条件是 inCombat and inBossFight，但 inBossFight 在下方才 local 定义
            -- （APL:IsBossFight()），此处拿到的是全局 nil → 条件恒假 → 这条 SCENE 日志从上线起
            -- 就没输出过一次。而它恰恰是排查「Boss 场景规则有没有命中」的唯一手段：
            -- 双子(sceneSkipOpenerTricks)、延迟BF/TOC1(sceneSkipOpenerBF) 三套标记的置位结果全在这里。
            -- 改为按「策略命中结果变化」输出：同一 Boss 同一组标记只打一次，既不每帧刷屏，
            -- 脱战阶段也能看到识别结果——sceneSkipOpenerTricks 本就影响脱战起手嫁祸决策。
            if LiuyueChrono.DebugLog and _strat then
                local _sig = tostring(_eBoss) .. "|" .. _eID .. "|"
                    .. tostring(sceneSkipOpenerTricks) .. "|" .. tostring(sceneSkipOpenerBF)
                if _rt.lastSceneDiagSig ~= _sig then
                    _rt.lastSceneDiagSig = _sig
                    LiuyueChrono:DebugLog("SCENE", "boss=%s id=%d strat=%s skipTricks=%s skipOpenerBF=%s",
                        tostring(_eBoss), _eID, tostring(_strat.name),
                        tostring(sceneSkipOpenerTricks), tostring(sceneSkipOpenerBF))
                end
            end
        end

        if not inCombat and StealthDur <= 0 and StealthCD <= 0 then
            -- 转嫁释放：脱战时全局检查(L1316)被本块截断，需在此处补检
            -- 条件与全局检查一致：存储星 > 目标星 → 释放转嫁
            -- 注意：Boss有星时必须跳过，交给opener序列先SnD消耗Boss星再转嫁
            local _rcCP = GetComboPoints("player", "target")
            local _, _rcCount = CS:GetBuff("player", ID.RedirectCharge, "HELPFUL|PLAYER")
            _rcCount = _rcCount or 0
            local _skipPreRedirect = false
            if APL:IsBossFight() and LiuyueChrono:GetSpecConfig("enableOpener")
                and not openerDone and (_rcCP >= 1 or _rcCount >= 1) then
                _skipPreRedirect = true  -- opener会控制转嫁时机（10星先SnD再转嫁，0星潜行后转嫁）
            end
            if not _skipPreRedirect and _rcCount > _rcCP then
                return ID.Redirect
            end
            -- 嫁祸优先：条件满足时先嫁祸再潜行（内联检查，因tricksBaseReady尚未定义）
            local _tricksEnabled = (APL:IsBossFight() and LiuyueChrono:GetSpecConfig("autoTricks"))
                or (not APL:IsBossFight() and LiuyueChrono:GetSpecConfig("autoTricksNonBoss"))
            local _totCD = math.max(0, CS:GetSpellCD(ID.TricksOfTrade) - CastWindow)
            local _totDur = CS:GetBuff("player", ID.TricksOfTrade, "HELPFUL|PLAYER")
            -- 嫁祸宏目标可用（焦点/目标的目标在范围内）才推荐，否则宏静默失败会卡死在此
            if not openerDone and _tricksEnabled and _totCD <= 0 and _totDur <= 0 and APL:IsInGroup()
                and APL:HasTricksTarget()
                and not sceneSkipOpenerTricks then
                return -208  -- 嫁祸宏
            end
            -- 战前偷药：由 PotionManager 状态机控制
            -- 起手档位检测（复用 opener 逻辑）：偷药与是否潜行起手无关，只要选了起手药水就推荐
            if APL:IsBossFight() and not openerDone and LiuyueChrono:GetSpecConfig("enableOpener")
                and UnitExists("target") then
                local _cp = GetComboPoints("player", "target")
                local _, _rc = CS:GetBuff("player", ID.RedirectCharge, "HELPFUL|PLAYER")
                _rc = _rc or 0
                -- 0星起手（全空）→ 需潜行（偷药已不受此限制，PM 不再拦）
                local openerNeedsStealth = (_cp == 0)  -- 0星和5星变种都需要潜行
                -- 记录战前档位，供进战后tier检测使用（切割潜行宏消耗Boss星后战中CP不代表真实档位）
                if _cp >= 1 and _rc >= 1 then
                    openerPreCombatTier = 10
                elseif _cp >= 1 then
                    openerPreCombatTier = 5
                elseif _rc >= 1 then
                    openerPreCombatTier = 50  -- 5星变种：Boss无星但有转嫁存储星
                else
                    openerPreCombatTier = 0
                end
                -- 推荐即锁定：在State A设置openerTier，离开State A后自然冻结
                -- 避免切割潜行宏消耗CP后tier被抢夺（10星→5星变种等）
                openerTier = openerPreCombatTier
                -- 战前偷药由 PotionManager 独立推荐（席位按配置：速度-205/狂野魔法-219）
                -- PM 内部已门控：设置未开/已偷过/buff在身/预估战斗<30s 均返 nil（fail-safe）
                -- openerNeedsStealth 不再拦截偷药（用户确认：0星没潜行也要偷药）
                -- sceneNoPrePot（noPrePot Boss，如科隆加恩749）：跳过战前偷药，药水留到战斗内随剑刃乱舞喝
                if not sceneNoPrePot then
                    local prePotSeat = PM:CheckPreCombatPotion({
                        potionType = LiuyueChrono:GetConfig("preCombatPotion"),
                        inCombat = false,
                        EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                        openerNeedsStealth = openerNeedsStealth,
                    })
                    if prePotSeat then
                        return prePotSeat
                    end
                end
                if openerNeedsStealth then
                    -- 0星起手：切割+潜行
                    return -204
                else
                    -- 5星/10星起手：Boss有星→先切割消耗再潜行；Boss无星→直接潜行
                    local _sndDur = CS:GetBuff("player", ID.SliceAndDice, "HELPFUL|PLAYER")
                    if _cp >= 1 and _sndDur <= 0 then
                        return -204  -- 切割潜行宏
                    elseif _sndDur <= 0 then
                        return ID.SliceAndDice  -- Boss无星且切割未激活：单独补切割
                    end
                    -- 切割已激活（Boss有星但无情回星 / Boss无星）→ 直接潜行
                end
            end
            return ID.Stealth
        end

        if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
            -- 老虎Boss P1→P2过渡检测：Boss不可选中 → 记录状态
            if FN.GetSimBossName():find("塞卡尔") then
                tigerBossWasUntargetable = true
            end
            return ID.StartAttack
        end

        -- 老虎Boss P1→P2：Boss再次可选中 → 记录过渡时间
        if tigerBossWasUntargetable and FN.GetSimBossName():find("塞卡尔") then
            tigerBossWasUntargetable = false
            tigerBossTransitionTime = combatTime
        end

        local inMeleeRange = (IsSpellInRange(GetSpellInfo(ID.Hemorrhage), "target") == 1)
        -- 09-14 菲米丝战斗锁（方案A）：target经AliasIndex映射==726则锁定本场，脱战重置（见_vs.inFelmystFight）
        -- 全内联不新增函数级local：GetNextSpell局部槽位吃紧（见文件头upvalue预算注释），diInRange/targetIsFelmyst改在四态块内按块级作用域声明
        if LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.AliasIndex[CS:UnitNameCached("target") or ""] == 726 then _vs.inFelmystFight = true end
        -- 锋鳞战斗锁（同方案A）：target经AliasIndex映射==746则锁定本场，脱战重置（见_vs.inRazorscaleFight）
        if LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.AliasIndex[CS:UnitNameCached("target") or ""] == 746 then _vs.inRazorscaleFight = true end
        local GCD = CS:GetSpellCD(ID.GCD)
        local _, RedirectCount = CS:GetBuff("player", ID.RedirectCharge, "HELPFUL|PLAYER")
        RedirectCount = RedirectCount or 0

        local RawEnergy = math.min(UnitPowerMax("player", 3), UnitPower("player", 3) + math.ceil(GCD * 10))
        -- T9 2pc「+40 能量」proc：67210 实测不匹配（该 ID 曾被误当成德鲁伊「清晰预兆」→ 能量误加），已禁用；
    -- 穿 T9 后建议按 buff 名核对再启用，勿沿用硬编码 ID
        -- 待穿T9抓buff名后改名字直配恢复（同CombatState.trinket45Table写法）

        -- 能量回复速度追踪（每0.5秒采样一次，平滑计算）
        -- 阈值12.5（原7误判：正常回能~10/秒恒被误判为快速回能，开舞门槛85被常年降到70）；
        -- 取12.5：正常回能够不到，嗜血+30%≈13/秒可触发
        local now = GetTime()
        local curEnergy = UnitPower("player", 3)
        if now - _vs.lastEnergySampleTime >= 0.5 then
            local dt = now - _vs.lastEnergySampleTime
            if dt > 0 and dt < 5 then
                local rate = (curEnergy - _vs.lastEnergySample) / dt
                if rate >= 0 then  -- 只追踪正向回复（排除消耗技能后的负值）
                    _vs.energyRateSmooth = _vs.energyRateSmooth * 0.6 + rate * 0.4  -- 指数平滑
                end
            end
            _vs.lastEnergySample = curEnergy
            _vs.lastEnergySampleTime = now
        end
        local fastEnergyRegen = _vs.energyRateSmooth >= LiuyueChrono._rotConst.ENERGY_RATE_FAST_THRESHOLD

        local CP = GetComboPoints("player", "target")
        -- 计算有效目标死亡时间：手动时长优先 > 死亡预估 > 血量估算
        local manualTime = LiuyueChrono:GetConfig("manualBossTime")
        local manualTarget = LiuyueChrono:GetConfig("manualBossTarget")
        local predictTime = LiuyueChrono:GetDeathPredictTime()
        local TargetDeadTime
        if manualTime and manualTime > 0 and CS:UnitNameCached("target") == manualTarget then
            -- 手动设置的BOSS时长优先级最高（战斗前即可设置）
            TargetDeadTime = manualTime - combatTime
            if TargetDeadTime < 0 then TargetDeadTime = 0 end
        elseif predictTime > 0 then
            -- 次之使用死亡预估
            TargetDeadTime = predictTime
        else
            -- 最后使用血量估算
            TargetDeadTime = CS:GetTargetDeadTime()
        end
        if not TargetDeadTime or TargetDeadTime <= 0 then TargetDeadTime = 999 end
        -- 测试模式：强制死亡预估（木桩不会死，TTD恒999，兜底爆发块永远进不去）
        if _dbg.forceBossTTD then
            TargetDeadTime = _dbg.forceBossTTD
        end

        -- VanishPlanner 计划加载，优先级：手动输入 > DPS预估（开关开）> 不加载
        -- 都没有时走兜底消失方案（TTD波动太大，无预估数据时VP计划不可靠）
        -- 互斥：手动时长对当前目标生效时，DPS预估自动让位（逐目标互斥）
        -- 【10-22 木桩走兜底45s窗口】isDummy 定义上移到 VP 计划加载之前：木桩须跳过 predicted 计划。
        --   识别用名字子串（假人/木桩/Dummy，兼容各服译名）；实战目标名不含这些词，仅木桩生效。
        local _dummyName = CS:UnitNameCached("target") or ""
        local isDummy = _dummyName:find("假人") or _dummyName:find("木桩") or _dummyName:find("[Dd]ummy")
        if inCombat and combatStartTime and not VP:HasActivePlan()
            and combatTime < 5 then
            if manualTime and manualTime > 0 and CS:UnitNameCached("target") == manualTarget then
                VP:LoadPlan(manualTime, "manual")
            -- 【10-22】木桩(约1000万血)被 IsTargetBossUnit 当 Boss，死亡预估出“假的长时长”(≈460s，落 300~600 有效区)
            --   → 夹取 PLANS[300] → 消失窗口 20/45/135/270(天然跳过 90s 档)；木桩是开放式战斗，前窗一旦被死印/能量/
            --   饰品门控错过就滑到 270s → 整场不放消失(用户实测 van=0.0 却从没被推荐)。木桩跳过 predicted → useFallback
            --   → 落回常规 VANISH_WINDOWS(20/45/90/135…每 45s 对齐饰品 ICD，即用户要的“45秒/1分35秒”节奏)。
            --   手动 bosstime 仍保留(想按档位测木桩可用)；真 Boss 非 dummy，此分支不受影响。
            elseif not isDummy
                and LiuyueChrono:GetConfig("enableDpsPrediction") and LiuyueChrono.FightEstimator then
                -- 预估时长独立走 FE 查询，不写入 manualBossTime（避免污染手动输入字段）
                local predDur = LiuyueChrono.FightEstimator:GetPredictedFightDuration()
                if predDur and predDur > 0 then
                    VP:LoadPlan(predDur, "predicted")
                end
            end
        end

        local TargetExecuteTime = CS:GetTargetDeadTime(35)
        local HpPct = APL:GetHPPercent("target")
        -- 测试模式：强制斩杀阶段（打木桩用）
        if _dbg.forceExecute then
            HpPct = 25
        end
        -- 测试模式：强制Boss低血量（复现临死兜底爆发）
        if _dbg.forceBossHp then
            HpPct = _dbg.forceBossHp
        end
        local inBossFight = APL:IsBossFight()

        -- 训练假人/木桩：无法真正施放嫁祸（无友方焦点，或嫁祸宏对木桩静默失败不进CD）。木桩上默认
        -- “嫁祸已释放”参与判断——tricksEnabled 置否 + 暗影步爆发门(优先级5)放行，否则消失窗口/暗影步
        -- 爆发/舞前嫁祸等门控会死等一个永远放不出的嫁祸 → 木桩上不放消失与暗影步。子串兜底兼容各服
        -- 译名（假人/木桩/Dummy）；实战目标名不含这些词，仅限木桩生效。
        -- 【10-22】isDummy 定义已上移到 VP 计划加载之前（木桩跳过 predicted 计划要用），此处不再重复定义。

        -- Boss战中小怪过滤：ENCOUNTER_START后切目标打小怪时，禁止开爆发
        -- 典型场景：TOC1诺森德猛兽的"雪地狗头人奴隶"、TOC5阿努巴拉克的"虫群甲虫"
        local targetIsBossUnit = APL:IsTargetBossUnit()

        -- 旧存档仍可读，实际施放统一检查当前目标
        local autoBurstBoss = LiuyueChrono:GetSpecConfig("autoBurst")
        local autoBurstNonBoss = LiuyueChrono:GetSpecConfig("autoBurstNonBoss")
        -- Boss战爆发：必须目标是Boss级单位（worldboss/level==-1），防止小怪误触发暗影之舞/消失/剑刃乱舞
        -- 场景门控：策略表按目标名直压（SWP1外场卡雷苟斯压爆发只给内场萨索瓦尔，2026-09-08）
        -- XT-002心脏期(2026-10-13用户补)：心脏阶段打「拆解者之心」/周围小怪(非Boss级)，targetIsBossUnit=false
        --   会压 burstAllowed，剑刃乱舞(L3418/L4254块)、心脏期强制消失(L3005)、暗影之舞在心脏爆发窗全被挡。
        --   心脏期(xtHeartPhase，文件级已由早期XtDetectHeart更新)视为Boss级放行，让剑舞敏开乱舞AOE清小怪、
        --   消失/舞对齐心脏爆发（心脏前由下方L2451块压制舞，心脏后恢复；本体阶段targetIsBossUnit本就=true）。
        -- 【11-19 用户定案】心脏期"先 5 星死印、再开爆发"：死印还没打出去之前压住爆发，
        --   保证所有爆发技能都落在死亡印记的增伤窗口里；最多压 8 秒（心脏被提前打掉也能恢复）。
        local xtImprintWait = false
        if xtHeartPhase and XT_HEART_SEQ then
            local nowT = GetTime and GetTime() or 0
            local seenT = XT_HEART_SEQ.heartAt or 0
            if seenT == 0 then XT_HEART_SEQ.heartAt = nowT; seenT = nowT end
            if not XT_HEART_SEQ.imprint and (nowT - seenT) <= 8 then xtImprintWait = true end
        end
        local burstAllowed = (
            ((inBossFight and (targetIsBossUnit or xtHeartPhase) and autoBurstBoss)
                or (not inBossFight and autoBurstNonBoss))
            and LiuyueChrono.Util.SceneBurstOK()
            and not xtImprintWait
        )
        local shadowDanceAllowed = burstAllowed and LiuyueChrono:GetSpecConfig("enableShadowDance")
        -- 【10-25 剑舞敏】剑刃乱舞基础放行门（镜像 shadowDanceAllowed）：剑舞敏不会暗影之舞，剑刃乱舞是其爆发替身，
        --   开启时机与暗影之舞一模一样。此处只做「本体是否允许开」的基础判定（爆发权限+开关+非战敏）；
        --   场景硬门控（sceneBFOK/scenePrepBFGated/sceneForceBladeFlurry）仍在各推荐点单独查，与现有 BF 路径口径一致。
        --   有意不套用暗影之舞的 XT心脏/钢铁议会748符文窗专属门（那是给舞量身定的boss规则）：BF 的场景让位由既有 scene* 门负责。
        local bladeFlurryAllowed = burstAllowed
            and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
            and (LiuyueChrono.subtletyVariant ~= "combat")
        -- ==================== XT-002拆解者心脏场景标志 ====================
        -- 用encounterID判定（strategy在下方L2668才定义）；心脏锁存 xtHeartSeen/Done/Phase 已由
        -- 早期检测区 XtDetectHeart() 更新（本帧可读）；HpPct 已在上方 GetHPPercent 定义。
        local isXT002 = ((LiuyueChrono.currentEncounterID or 0) == 747)
            or ((CS:UnitNameCached("target") or ""):find("XT-002", 1, true) ~= nil)
        local xtPool = false        -- P1.5：本体血量≤80%起池化能量到85（供心脏爆发，复用舞留能量口径）
        local xtHoldTricks = false  -- P1/P1.5：心脏出现前禁嫁祸（本体消失≤75%才解禁放一次）
        if isXT002 and not xtHeartSeen and not xtHeartDone then
            -- 舞门控：心脏出现前不开暗影之舞（心脏unit锁存驱动，替代旧 combatTime<29 硬编码）
            shadowDanceAllowed = false
            -- 池化：本体血量≤80%起攒能到85（心脏未出，为心脏爆发预留；不溢出靠全局溢出保护）
            if HpPct > 0 and HpPct <= 80 then xtPool = true end
            -- 嫁祸：本体消失(≤75%)前禁；到75%且嫁祸未放→解禁放一次（吃攻击后10秒增伤覆盖心脏爆发）
            if not (HpPct > 0 and HpPct <= 75 and not xtTricksUsed) then
                xtHoldTricks = true
            end
        end
        -- 心脏爆发期(xtHeartPhase)与心脏已死(xtHeartDone)：xtHeartSeen=true，不进上方分支→舞走常规放行
        -- 钢铁议会 748：暗影之舞等 20-28 秒「能量符文」蓝圈增伤窗口再开（2026-10-09 用户定案）
        -- <20 秒不提前开；20-28 秒须吃到能量符文 buff；>28 秒兜底无条件放行（不憋死爆发）
        if shadowDanceAllowed then
            local tn = CS:UnitNameCached("target") or ""
            if (LiuyueChrono.currentEncounterID or 0) == 748
                or tn:find("断钢者", 1, true) or tn:find("符文大师", 1, true) or tn:find("布隆迪尔", 1, true) then
                if combatTime < 20 then
                    shadowDanceAllowed = false
                elseif combatTime <= 28 and not FN.HasEnergyRuneBuff() then
                    shadowDanceAllowed = false
                end
            end
        end

        -- TTL档位评估（每10秒重评，战斗开始即评估，不等待起手序列）
        if inBossFight then
            FN.UpdateTTLTier(combatTime, TargetDeadTime)
        end

        -- 自动检测AOE：5码内敌人数量（测试模式可覆盖）
        -- 计数走 Raw（不受单体输出键影响）：本计数同时服务场景机制判定
        -- （高阶祭司塞卡尔按目标数切阶段、delayedBF 的 minAOE 门控），那些是 Boss 时序
        -- 不是 AOE 循环决策，不能被单体键掐成 0；autoAOE 只在 smart 档读它，
        -- 此时按次模式天然不生效，故与改前口径完全一致。
        local AOECount = _dbg.forceAOE or APL:GetEnemyCountRaw(5)
        -- ============ 模式决议（09-29 三键并联，按键/智能部分的唯一入口）============
        -- AOE输出键 → 强制AOE；单体输出键 → 强制单体；智能档 → smartAOE 开关 且 ≥ 3 目标。
        -- 场景策略（strategy.banAOE 强制单体、塞卡尔按目标数切阶段）在下方 ~2477 / ~2494 处
        -- 直接覆写 autoAOE，天然压过按键，优先级「场景 > 按键 > 智能」与改前口径一致。
        local aoMode = LiuyueChrono:GetAOEMode()
        local autoAOE = false
        if aoMode == "aoe" then
            autoAOE = true
        elseif aoMode == "smart" then
            autoAOE = (LiuyueChrono:GetSpecConfig("smartAOE") and (AOECount >= 3)) or false
        end

        -- 2026-10 通用多Boss同场AOE：≥2个存活Boss帧（双子/左右手类，如瓦格里双子、艾瑞达双子）→ 视为AOE。
        -- 默认口径按5码≥3计数，双子同场只有2个Boss单位永远到不了3 → 刀扇从不触发（用户报）。
        -- 此处按Boss框架存活数补一条通用路径，不依赖策略名/字段，覆盖所有双子；尊重三键（单体键不AOE）。
        -- 放在策略块之前：banAOE/令牌类等具体策略仍会在下方按需覆写，优先级不变。
        if not autoAOE and aoMode ~= "single" then
            local aliveBoss = 0
            for i = 1, 5 do
                local u = "boss" .. i
                if UnitExists(u) and not UnitIsDead(u) and UnitCanAttack("player", u) then
                    aliveBoss = aliveBoss + 1
                end
            end
            if aliveBoss >= 2 then
                autoAOE = (aoMode == "aoe") or (LiuyueChrono:GetSpecConfig("smartAOE") == true) or false
            end
        end

        local ShadowstepCD = CS:GetSpellCD(ID.Shadowstep)
        local BladeFlurryCD = math.max(0, CS:GetSpellCD(ID.BladeFlurry) - GCD)
        local ShadowDanceCD = CS:GetSpellCD(ID.ShadowDance)
        local PremeditationCD = CS:GetSpellCD(ID.Premeditation)
        local TricksOfTradeCD = math.max(0, CS:GetSpellCD(ID.TricksOfTrade) - GCD)
        local DeathImprintCD = math.max(0, CS:GetSpellCD(ID.DeathImprint) - GCD)
        local PreparationCD = math.max(0, CS:GetSpellCD(ID.Preparation) - GCD)

        -- "伺机已释放"由实际CD派生：CD高于进战快照 ⇒ 本场真实施放过（一旦闩定整场有效）
        -- 修复按快漏推荐：旧方案推荐即置位，技能没出手标志已true → 整场锁死再也开不出
        -- 现方案未施放则CD不起跳、标志保持false，各路径下一帧自动重新推荐
        if inCombat and PreparationCD > _vs.prepCDAtCombatStart then
            _vs.flagPrepUsedAfterVanish = true
        end

        local KickCD = CS:GetSpellCD(ID.Kick)
        local EvasionCD = CS:GetSpellCD(ID.Evasion)
        local FeintCD = CS:GetSpellCD(ID.Feint)

        -- 自动打断能量预留：勾选自动打断且脚踢CD就绪时，所有能量消耗判断统一减25
        local KickReserve = 0
        if LiuyueChrono:GetSpecConfig("autoKick") and KickCD <= CastWindow then
            KickReserve = 25
        end

        local Energy = RawEnergy - KickReserve

        -- 能量回复互斥轮询（菊花茶×职业饰品，08-31）：每帧推进跳变侦测，
        -- 同爆发窗口内两者先后用必能量溢出 → 8秒互斥窗（侦测实现见CombatState）
        local teaRecent = CS:TeaUsedRecent(8)
        local renatakiRecent = CS:RenatakiUsedRecent(8)
        -- 茶锁定只在能量仍高时有效（08-31回调）：能量已降到≤30说明茶的+60已被消耗，
        -- 此时开饰品不会叠加溢出；否则8秒锁会盖住整个舞/乱舞窗口，饰品变得迟钝
        -- 乱舞宏席位分流（08-31防溢出）：装雷纳塔基时用无饰品版-218，饰品改在乱舞期间低能量单独开（见BF饰品推荐点）
        local bfMacroSeat = (CS:GetRenatakiSlot() ~= nil) and -218 or -201
        local teaLocked = teaRecent and Energy > 30

        -- 兼容处理：GetBuff返回-1表示“存在但时间未知”，保留-1
        local rawMoS = CS:GetBuff("player", ID.MasterOfSubtlety, "HELPFUL|PLAYER")
        local rawTot = CS:GetBuff("player", ID.TricksOfTrade, "HELPFUL|PLAYER")
        local rawSnd = CS:GetBuff("player", ID.SliceAndDice, "HELPFUL|PLAYER")
        local rawSD = CS:GetBuff("player", ID.ShadowDance, "HELPFUL|PLAYER")
        local rawBF = CS:GetBuff("player", ID.BladeFlurry, "HELPFUL|PLAYER")
        local MoSDur = rawMoS == -1 and -1 or math.max(0, rawMoS - GCD)
        local ToTDur = rawTot == -1 and -1 or math.max(0, rawTot - GCD)
        local SnDDur = rawSnd == -1 and -1 or math.max(0, rawSnd)
        local ShadowDanceDur = rawSD == -1 and -1 or math.max(0, rawSD - GCD)
        local BladeFlurryDur = rawBF == -1 and -1 or math.max(0, rawBF - GCD)
        -- 【降噪 10-22】BF_DUR_CALC 原每帧刷：木桩上剑刃乱舞恒不激活 → 全是 BladeFlurryDur=0 的
        --   重复行（单场 ~609 条），把 2000 条缓冲塞满、冲掉战斗前中段（消失窗口1-4 看不到）。
        --   改成仅在 BladeFlurryDur 变化时记录；上次值挂在 LiuyueChrono 字段（已是本函数上值，
        --   不新增上值，GetNextSpell 上值数保持不变）。
        if LiuyueChrono.DebugLog and LiuyueChrono._bfDurLogLast ~= BladeFlurryDur then
            LiuyueChrono._bfDurLogLast = BladeFlurryDur
            LiuyueChrono:DebugLog("BF_DUR_CALC", "ID.BladeFlurry=%s rawGetBuff=%s BladeFlurryDur=%s", tostring(ID.BladeFlurry), tostring(CS:GetBuff("player", ID.BladeFlurry, "HELPFUL|PLAYER")), tostring(BladeFlurryDur))
        end
        local TrinketDur = CS:GetTrinketBuffTime()

        -- 暗影之舞完成检测（ShadowDanceDur从>0变为0时标记完成）
        if inBossFight then
            FN.UpdateShadowDanceComplete(ShadowDanceDur)
        end

        -- 暗影之舞就绪时间戳追踪（用于 8s 强制释放兜底）
        if ShadowDanceDur > 0 then
            shadowDanceReadyTime = nil  -- SD正在使用，清除时间戳
            _vs.openerDanceFired = true  -- 【10-22】舞一激活就标记「本场开场舞已放」：供脱战重开的假opener窗改走储能门(inEnergySave)与快捷通道门
        elseif shadowDanceAllowed and IsSpellKnown(ID.ShadowDance)
            and ShadowDanceCD <= CastWindow then
            if not shadowDanceReadyTime then
                shadowDanceReadyTime = GetTime()  -- 首次就绪，记录时间戳
                _vs.dancePoolLogged = false       -- 【10-22】新就绪周期：允许「硬储能停手」诊断日志再输出一次
            end
        else
            shadowDanceReadyTime = nil  -- SD在CD中或不允许，清除时间戳
        end

        -- 【10-25 剑舞敏】剑刃乱舞就绪时间戳追踪（镜像上方暗影之舞，供硬储能8秒强开兜底）
        --   BF激活时清除；BF就绪(允许+已学+CD好)但未开出时记录首次就绪时间；不允许/CD中则清除。
        if BladeFlurryDur > 0 then
            _vs.bladeFlurryReadyTime = nil
        elseif bladeFlurryAllowed and IsSpellKnown(ID.BladeFlurry)
            and BladeFlurryCD <= CastWindow then
            if not _vs.bladeFlurryReadyTime then
                _vs.bladeFlurryReadyTime = GetTime()
                _vs.bfPoolLogged = false
            end
        else
            _vs.bladeFlurryReadyTime = nil
        end

        -- 兼容处理：GetDebuff返回-1表示“存在但时间未知”，必须保留-1不能变成0
        -- math.max(0, ...)会把-1变成0，导致循环误判为DOT已断
        local rawRupDur = CS:GetDebuff("target", ID.Rupture, "HARMFUL|PLAYER")
        local rawDIDur = CS:GetDebuff("target", ID.DeathImprint, "HARMFUL|PLAYER")
        local rawGarroteDur = CS:GetDebuff("target", ID.Garrote, "HARMFUL|PLAYER")
        local RuptureDur = rawRupDur == -1 and -1 or math.max(0, rawRupDur - GCD)
        local GarroteDur = rawGarroteDur == -1 and -1 or math.max(0, rawGarroteDur - GCD)
        local DIDur = rawDIDur == -1 and -1 or math.max(0, rawDIDur - GCD)
        local EADur = math.max(
            math.max(0, CS:GetDebuff("target", ID.ExposeArmor, "HARMFUL") - GCD),
            math.max(0, CS:GetDebuff("target", ID.SunderArmor, "HARMFUL") - GCD)
        )

        -- ============================================================
        -- 战敏独立分支开关（暗影之舞+闪电反射，由 TalentCheck 写入 subtletyVariant）
        -- ============================================================
        -- 经 LiuyueChrono 全局表取数：主循环 upvalue 已逼近 Lua5.1 的 60 上限，
        -- 下面两个是函数内 actvar，不占 upvalue 额度。
        -- 切割提前补阈值：毒敏/剑舞敏锐 1 秒（09-12 用户口径：仅满5星才允许提前补，断了有星就补）；战敏 4 秒。
        local isCombatSub = (LiuyueChrono.subtletyVariant == "combat")
        local isBladeSub = (LiuyueChrono.subtletyVariant == "blade")   -- 剑舞敏：不参与 09-11 死印优先补规则
        local sndRefreshThresh = 1
        if isCombatSub and LiuyueChrono._subtletyCombat then
            -- 切割提前补：buff 剩余 <= 4 秒就补，不再等断档
            sndRefreshThresh = LiuyueChrono._subtletyCombat.SND_EARLY_REFRESH or 4
        end
        -- 切割提前补所需最低星数（09-13 恢复 TTL 档位表的消费点）：
        -- 09-12 终版「提前补一律满5星」的理由是 3.3.5 刷新切割为替换而非叠加，低星提前补
        -- 亏覆盖率——但该理由只在 Boss 长期存活时成立。Boss 快死时补 5 星切割（持续30秒）
        -- 纯属浪费，那些星该流向刺骨/毒伤收尾。故分三档：
        --   ① 断档（SnDDur<=0）：有星就补，不等5星——有切割比没切割好
        --   ② Boss战 且 TTD<=27秒：按档位取够覆盖 Boss 剩余时间的最低星数
        --      ≤14s=1星(6秒) ≤18s=2星(12秒) ≤23s=3星(18秒) ≤27s=4星(24秒)
        --   ③ 其余（长战提前补）：一律满5星，保覆盖率（09-12 终版口径不变）
        -- 非Boss战：提前补仍满5星（与原 sndEarlyCP 行为一致，不改变既有表现）
        -- 命名注意：不可叫 sndMinCP——主循环下方保留有同名历史注释块，同名易混淆（09-12 踩坑）
        local sndEarlyCP = 5
        if SnDDur <= 0 then
            sndEarlyCP = 1
        elseif inBossFight and TargetDeadTime <= 27 then
            if TargetDeadTime <= 14 then
                sndEarlyCP = 1
            elseif TargetDeadTime <= 18 then
                sndEarlyCP = 2
            elseif TargetDeadTime <= 23 then
                sndEarlyCP = 3
            else
                sndEarlyCP = 4
            end
        end

        -- 嫁祸只给焦点队友施放（BOSS战/非BOSS战独立开关）
        local tricksNonBoss = LiuyueChrono:GetSpecConfig("autoTricksNonBoss")
        local tricksEnabled = (inBossFight and LiuyueChrono:GetSpecConfig("autoTricks"))
            or (not inBossFight and tricksNonBoss)
        -- XT-002心脏前禁嫁祸（xtHoldTricks 上方计算）：压制主循环/消失窗口/TTL 全部嫁祸路径
        if xtHoldTricks then tricksEnabled = false end
        -- 木桩：嫁祸放不出（无友方焦点/宏静默失败），默认“已释放”——置否后 tricksDone/tricksCantCast
        -- 恒真、tricksUsable/tricksComingSoon 恒假，消失窗口(-208)/舞前嫁祸/BF强制嫁祸等门控全部跳过，
        -- 不再死等嫁祸（isDummy 定义见函数体前部 inBossFight 下方）。
        if isDummy then tricksEnabled = false end
        -- 嫁祸已放锁存：本体消失窗口放出嫁祸后CD进入冷却→标记，避免心脏前重复放（脱战重置）
        if isXT002 and not xtHeartSeen and TricksOfTradeCD > CastWindow then xtTricksUsed = true end
        -- 嫁祸宏回退链：鼠标指向 → 当前目标(友方) → 目标的目标（宏条件无射程，超距会静默失败）
        -- 不再要求必须有焦点：只要在队伍中，宏自动选择有效队友
        -- 不再要求必须有焦点：只要在队伍中，宏自动选择有效队友
        -- 施放失败时宏静默跳过（不占GCD/CD），不影响后续技能
        -- 检查是否有队友在嫁祸范围内（队友太远则跳过）
        local hasValidFocus = APL:HasTricksTarget()
        -- 嫁祸基础条件：开关开启 + CD就绪
        local tricksBaseReady = tricksEnabled and TricksOfTradeCD <= CastWindow
        -- 嫁祸「放不出」判据（区别于「能放但还没放」）：关自动嫁祸 / 木桩(isDummy→tricksEnabled=false) /
        -- 无有效焦点(嫁祸目标死或超距) / 未组队。暗影步门控用——嫁祸与暗影步成组释放，嫁祸放不出时不再
        -- 死等，暗影步（-209暗影步刺骨 / 优先级5暗影步爆发）照常释放。函数体级定义（原在双子块 L3837，
        -- 现上移以覆盖优先级4/5）；tricksEnabled/hasValidFocus 此后无重赋值，值恒定，双子块直接复用。
        local tricksCantCast = not tricksEnabled or not hasValidFocus or not APL:IsInGroup()

        -- 诊断日志：起手阶段嫁祸条件（仅phase 0时记录一次）
        if not openerDone and openerPhase == 0 and not openerDiagLogged and LiuyueChrono.DebugLog then
            local focExists = UnitExists("focus")
            local focFriend = focExists and UnitIsFriend("player", "focus")
            local focAlive = focFriend and not UnitIsDead("focus")
            local focRange = focAlive and (IsSpellInRange(GetSpellInfo(APL.ID.TricksOfTrade), "focus") == 1)
            LiuyueChrono:DebugLog("DIAG", "tricks: en=%s cd=%.1f tot=%.1f grp=%s foc=%s(exist=%s friend=%s alive=%s range=%s) stl=%.1f rup=%.1f snd=%.1f boss=%s base=%s",
                tostring(tricksEnabled), TricksOfTradeCD, ToTDur, tostring(APL:IsInGroup()),
                tostring(hasValidFocus), tostring(focExists), tostring(focFriend), tostring(focAlive), tostring(focRange),
                StealthDur, RuptureDur, SnDDur, tostring(inBossFight), tostring(tricksBaseReady))
            openerDiagLogged = true
        end

        local minTrinketCD = CS:GetMinTrinketCD()
        local hasMonitoredTrinket = CS:Has45sTrinket()
        -- 灰暗的纳鲁薄片（叠层型概率触发，2026-10-22）：战斗专注剩余/叠层/距上次触发秒数（-1=从未触发，nil=未装备）
        local naruRem, naruStacks = CS:GetNaruSliverState()
        local naruAge = CS:GetNaruProcAge()

        local tricksReady = tricksBaseReady

        -- 嫁祸hold区：消失窗口前15秒压制常规嫁祸（DI替换/起手全局嫁祸），攒住等饰品触发同步
        -- 穿透条件：窗口2起 + 消失本窗口够得到 + 有受监控饰品；饰品BUFF能带进窗口时提前放行
        local tricksHold = not dodgeReserve and LiuyueChrono._vanishWin.CalcHold({
            combatTime = combatTime,
            inCombat = inCombat,
            VanishCD = VanishCD,
            CastWindow = CastWindow,
            PreparationCD = PreparationCD,
            TrinketDur = TrinketDur,
            planWindows = VP:HasActivePlan() and VP:GetPlanWindows() or nil,
        })

        -- 暗影步hold区：消失窗口前10秒压制常规暗影步（优先级4的-209暗影步刺骨宏 / 优先级5暗影步爆发），
        -- 把暗影步留给「嫁祸+消失+暗影步锁喉/伏击」。窗口解析同 tricksHold，消失打出后自动释放。
        local shadowStepHold = not dodgeReserve and LiuyueChrono._vanishWin.CalcSSHold({
            combatTime = combatTime,
            inCombat = inCombat,
            enableVanish = LiuyueChrono:GetSpecConfig("enableVanish"),
            VanishCD = VanishCD,
            CastWindow = CastWindow,
            PreparationCD = PreparationCD,
            planWindows = VP:HasActivePlan() and VP:GetPlanWindows() or nil,
        })

        -- 舞前5秒hold暗影步（2026-10-18 用户口径：暗影之舞前5秒+就绪待发期锁住暗影步，留给舞内暗影步锁喉-206）
        -- 根因：舞触发(L4512)只看 shadowDanceAllowed+舞CD+能量，从不查暗影步CD；舞内-206(L4733)硬性要求
        --   ShadowstepCD<=CastWindow。自动开舞前暗影步常被优先级4(-209暗影步刺骨)/优先级5(暗影步爆发)提前交掉
        --   →舞内-206永不触发（手动点舞能触发，因手动时暗影步恰好是亮的）。故舞将至时压制这两个暗影步消费点。
        -- 门控与舞内-206逐条对齐：TTD>=18+未被Boss黑名单禁用，舞就绪(ShadowDanceCD<=5
        --   含就绪待发)才hold；ShadowDanceDur<=0 排除舞中(舞中暗影步由-206直接接管，不经这两个消费点)。
        -- 【10-22 Q2】不再要求锁喉缺失(GarroteDur<=0)：舞内-206 已改为「TTD够长即暗影步锁喉」，锁喉在身
        --   也照刷(快照暗影之舞+暗影步增益，正收益)。hold 必须与 -206 同口径，否则木桩锁喉常驻→dance-hold
        --   永不触发→暗影步被优先级4(-209)/优先级5提前交掉→舞内-206 拿不到暗影步(用户实测Q2现象)。
        if not shadowStepHold and shadowDanceAllowed and IsSpellKnown(ID.ShadowDance)
            and ShadowDanceDur <= 0 and ShadowDanceCD <= 5
            and TargetDeadTime >= 18
            and not FN.IsShadowStepBlocked() then
            shadowStepHold = true
        end

        -- 转嫁（全局独立检查，不依赖起手序列）
        -- 规则：Boss身上有星必须先切割，不能覆盖；Boss无星时才允许转嫁
        -- Boss起手期间抑制：让起手序列在正确时机处理转嫁
        if RedirectCount > CP and CP == 0 and not (inBossFight and not openerDone) then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("REDIRECT", "global check: RC=%d CP=%d inCombat=%s phase=%d tier=%s",
                    RedirectCount, CP, tostring(inCombat), openerPhase, tostring(openerTier))
            end
            return ID.Redirect
        end

        -- ==================== Boss场景时间轴约束 ====================
        -- 混合模式：部分Boss返回直接法术ID，部分设置约束标记
        local sceneForceTricksAfterBF = false
        local scenePrepBFGated = false
        local sceneForceBladeFlurry = false
        local sceneHoldPreparation = false
        local sceneHoldBurst = false  -- 近战真空窗口（如菲米丝飞行）：压制爆发技能
        local sceneForceVanish = false      -- 延迟BF场景：剑刃乱舞期间强制消失（躲技能框架 vanish 动作复用此出口）
        local sceneForceFeint = false       -- 躲技能框架：佯攻（奥尔加隆大爆炸进行3-5秒减50%范围伤害）
        local sceneForceCloak = false       -- 躲技能框架：暗影斗篷（奥尔加隆大爆炸进行3-5秒，魔法免疫覆盖命中）
        local sceneForcePreparation = false -- 延迟BF场景：剑刃乱舞结束强制伺机待发
        local sceneHoldVanish = dodgeReserve or false       -- 延迟BF场景：首轮BF前保留消失
        -- 【11-02】米米尔隆 P1 保留第二个消失给「震荡冲击」躲避：本标记只压临死倾泻的消失/伺机重置，
        --   不影响躲技能框架的 sceneForceVanish（那条路查 p3NoVanish，不查本标记）。
        local mimironP1VanishReserved = false
        -- 【11-02】米米尔隆 P1 同时禁爆发药水：留到 P4 与剑刃乱舞一起喝
        local mimironP1HoldPotion = false
        -- 【11-01】米米尔隆P3(打头/小怪)禁消失：VP/TTL/双子等通用消失路径均查 sceneHoldVanish，置 true 即全压
        local p3NoVanish = LiuyueChrono.BossStrats:IsVanishSuppressed(CS:UnitNameCached("target"))
        if p3NoVanish then sceneHoldVanish = true end
        local sceneDodgeHold = dodgeReserve or false        -- 【10-21】躲读条进行中且未到消失躲避窗口：专属压制标记（连临死倾泻也让路，消失留给命中前无敌帧）
        local karaBFOK = not (inCombat and isBladeSub and BladeFlurryCD <= CastWindow)
            or LiuyueChrono.BossStrats:KarazhanBladeFlurryAllowed(
                LiuyueChrono.currentEncounterID, CS:UnitNameCached("target"), HpPct, TargetDeadTime)
        local sceneBFOK = karaBFOK
        local sceneDelayedBF = false        -- 延迟BF场景命中（消失连招兜底需绕过VP计划拦截）
        local sceneVanishTL = nil           -- 场景消失时间轴（布鲁塔卢斯/祖尔金）：固定窗口期接管消失时机
        local sceneVanishAfterOpener = false -- 科隆加恩749：消失时间轴受 openerDone 门控（保证起手锁喉→5星切割→BF1 先完成，再放消失1）
        local sceneDanceOK = true           -- TOC1场景：暗影之舞门控（P3仅踉跄晕眩窗口；非TOC Boss恒true）
        local sceneTocNoShadowStep = false  -- TOC1场景：P3无踉跄晕眩时禁暗影步（消失连招走裸锁喉/伏击）
        local sceneTocP3 = false            -- TOC1场景：P3命中（消失连招突破VanishBlacklist["冰吼"]）
        local sceneTocP2 = false            -- TOC1场景：P2双虫命中（临死倾泻也禁消失，严格执行P2禁消失）
        local sceneTocP1BF = false          -- TOC1场景：BF天赋P1命中（临死倾泻也禁消失/BF，留给P2双虫阶段）
        local sceneTocActive = false        -- TOC1场景命中（消失连招兜底需绕过VP计划拦截）
        local sceneTocOffBeast = false      -- TOC1场景：当前目标不是四本体之一（雪地狗头人等小怪）→ 临死倾泻也压爆发
        -- 【11-11】消失保留标记：在本块之外声明，块内赋值，块外的场景时间轴（L4276）才能读到
    local vanishHoldRule = false
    if LiuyueChrono:GetConfig("bossStratsEnabled") and inBossFight and inCombat and combatTime > 0 then
            local BS = LiuyueChrono.BossStrats
            local bossName = FN.GetSimBossName()
            local encounterID = LiuyueChrono.currentEncounterID or 0
            local strategy = BS:GetStrategy(bossName, encounterID)
            local karaFan = BS:KarazhanFanMode(encounterID)
            if karaFan ~= nil and aoMode == "smart" then
                autoAOE = karaFan and LiuyueChrono:GetSpecConfig("smartAOE")
            end
    -- 【11-11】场景诊断：把本场策略的关键字段暴露给 /lyc btn
    LiuyueChrono._dbgStrat = string.format("%s|TL=%s|dodge=%s|reserve=%s|anchor=%s",
        tostring(strategy and strategy.name),
        tostring(strategy and strategy.vanishTimeline ~= nil),
        tostring(strategy and strategy.dodgeCasts and #strategy.dodgeCasts or 0),
        tostring(strategy and strategy.vanishReserve or false),
        tostring(strategy and strategy.timelineAnchor or "-"))

-- 【11-09】vanishHoldRule 依赖 strategy：原先放在了 strategy 声明之前（strategy=nil → 规则不生效），现移到这里
        -- 【11-09 用户规则】消失调度两条硬约束（敏锐三系共用本循环：毒敏锐/剑舞敏锐/战敏锐）
        --   ① 第一个消失给的「敏锐大师」还在 → 不允许再放消失（MoS 期间消失等于白白烧掉一次）
        --   ② 锋鳞：第二个消失只留给「龙翼打击」击飞（dodgeCasts 强制出口），常规窗口/时间轴/VP 一律压住
        --   注：躲技能强制出口 sceneForceVanish 不吃本标记（延迟躲=死），因此这里只压「主动输出用」的消失。
        -- 【11-11】vanishHoldRule 必须在本块外声明（下面 L4276 的场景时间轴要用），此处只赋值
        -- 只约束「第二次及以后」：第一个消失本身的 MoS 是收益，不能因此拦掉
        if _vs.flagFirstVanishUsed and MoSDur > 0 then vanishHoldRule = true end
        -- 通用开关：BossStrats.vanishReserve = true（有「消失躲技能」的首领，第一个消失后剩余留给躲技能）
        -- 【11-09】「消失躲一切」开关：关掉后完全按爆发时间轴用消失（忽略首领保留配置）
        local reserveAll = LiuyueChrono:GetSpecConfig("vanishReserveAll") ~= false
        local reserveByCfg = (strategy and strategy.vanishReserve and reserveAll) or false
        -- 自动识别：首领配了「消失躲技能」窗口即算（即使没写 vanishReserve），实现“躲一切”
        if not reserveByCfg and reserveAll and strategy and strategy.dodgeCasts then
            for _, dc in ipairs(strategy.dodgeCasts) do
                for _, w in ipairs(dc.windows or {}) do
                    if w.act == "vanish" then reserveByCfg = true end
                end
            end
        end
        if reserveByCfg and _vs.flagFirstVanishUsed then vanishHoldRule = true end

            -- ★禁止AOE模式的Boss（strategy.banAOE，如 ZAM 山猫哈尔拉兹）：强制 autoAOE=false 走单体循环，杜绝刀扇。
            -- 山猫是本体+灵体2目标靠剑刃乱舞顺勈，正确打法是BF期间打死亡印记+攒星技能+刺骨，绝不刀扇。
            -- 战斗里还有个图腾，若其译名漏出 AOE_IGNORE_NAMES 会让 AOECount 虚高≥3 → autoAOE 误开 → 乱刀扇；
            -- 这里按 boss 兜死 autoAOE=false，与图腾名无关。BF 仍由 sceneBFOK 正常触发（不依赖 autoAOE）。
            if strategy and strategy.banAOE then
                autoAOE = false
            end

            -- ★按 Boss 框架令牌计数的Boss（strategy.aoeByBossTokens，如科隆加恩749）：
            -- 战斗含大量无效小怪（碎石等不记分），小怪计数AOECount会虚高/失真；
            -- 本体+左右臂是Boss框架单位（boss1-3令牌），用令牌存活数判三目标更准（2026-10-08 用户定案）
            -- 2026-10-15 尊重单体键：不再无视按键直接覆写，改走三档（单体键恒false / AOE键恒true / 智能档令牌数判>=3）
            if strategy and strategy.aoeByBossTokens then
                -- 令牌计数（boss1-5 存活）：科隆加恩本体+左右臂理想=3，但本服左右臂常不占令牌 → 偏低漏AOE
                local nToken = 0
                for i = 1, 5 do
                    local u = "boss" .. i
                    if UnitExists(u) and not UnitIsDead(u) then nToken = nToken + 1 end
                end
                -- 名字扫描兜底（2026-10-24 用户定案，A+B都做）：左右臂不占 boss1-5 帧时，按客户端名
                -- 「科隆加恩/左臂/右臂」宽源扫描在场数，与令牌数取大补出真实目标数（对齐公共层 CountNamedUnits）
                local nName = 0
                if strategy.aoeTokenNames and APL.CountNamedUnits then
                    nName = APL:CountNamedUnits(strategy.aoeTokenNames)
                end
                -- boss 分类兜底（2026-10-24）：复刻 MDT 的 IsBoss 口径按 boss 分类认部件——左右臂是
                -- 骷髅级/worldboss、碎石是 elite 天然排除，不靠名字也不做距离过滤，补出令牌/名字都漏的部件数
                local nClass = 0
                if APL.CountBossParts then nClass = APL:CountBossParts() end
                local n = math.max(nToken, nName, nClass)
                if aoMode == "single" then
                    autoAOE = false
                elseif aoMode == "aoe" then
                    autoAOE = true
                else
                    -- 2026-10 阈值≥3→≥2：科隆加恩本体+左右臂应=3令牌，但实测常只读到2令牌
                    -- （某臂/本体未占boss令牌）→ ≥3 永不满足漏刀扇（用户报左右手不打刀扇）。
                    -- ≥2 即「本体+至少一臂」或「双臂」，双目标顺劈已有收益；双臂全死 n=1 回单体。
                    autoAOE = (LiuyueChrono:GetSpecConfig("smartAOE") and n >= 2) or false
                end
                -- 诊断（B：节流1秒/次防刷屏，复用 mimironAoeLogT——科隆加恩/米米尔隆两场景互斥）：
                -- 令牌数 vs 名字扫描数 vs 取大，进游戏实测左右臂到底占不占令牌、名字扫到几个
                if LiuyueChrono.DebugLog then
                    local nowT = GetTime()
                    if (nowT - (mimironAoeLogT or 0)) >= 1.0 then
                        mimironAoeLogT = nowT
                        LiuyueChrono:DebugLog("SCENE-AOE", "%s 令牌=%d 名字=%d boss分类=%d 取大=%d AOECount=%d aoMode=%s autoAOE=%s @%.1fs",
                            tostring(strategy.name), nToken, nName, nClass, n, AOECount, aoMode, tostring(autoAOE), combatTime)
                    end
                end
            end

            -- ★Boss令牌补充计数的Boss（strategy.aoeCountMaxTokens，如米米尔隆754）：
            -- P4「完美重构」合体成 V-07-TR-0N(战神)，场上是3个各自可选中/可攻击的独立部件：
            --   脚=巨兽二型、胸=VX-001、头=空中指挥单位，三者各有独立血条；它们不一定占满 boss1-5 令牌、
            --   姓名板 activePlates 也常数不到 → 纯 max(姓名板,令牌) 仍可能<3 漏刀扇。
            -- 但P3废料小怪是真add该刀扇(走姓名板)。有效计数取 max(姓名板, boss令牌, 宽源枚举) 兼顾两阶段(2026-10-15修复)。
            -- 宽源(GetEnemyCountWide，对齐MultiDotTracker)：target/focus/boss1-5/pettarget/全团目标raidNtarget/nameplate1-40，GUID去重10码内。
            -- 同科隆加恩尊重按键三档（单体键恒false / AOE键恒true / 智能档有效计数判>=3）。
            -- 注：勿与科隆加恩(749)混淆——那个才是「本体+左右臂」纯令牌(aoeByBossTokens，含碎石无效小怪)。
            if strategy and strategy.aoeCountMaxTokens then
                local n = 0
                for i = 1, 5 do
                    local u = "boss" .. i
                    if UnitExists(u) and not UnitIsDead(u) then n = n + 1 end
                end
                -- 宽源计数（对齐 MultiDotTracker）：P4 三部件合体后常无姓名板、也不一定占满 boss1-5 令牌，
                -- 靠 target/focus/boss1-5/pettarget/全团目标 兜出来（10码内、GUID去重）。三口径取最大做有效计数。
                local wide, wideNames = 0, nil
                if APL.GetEnemyCountWide then wide, wideNames = APL:GetEnemyCountWide(10) end
                wide = wide or 0
                local effCount = math.max(AOECount, n, wide)
                if aoMode == "single" then
                    autoAOE = false
                elseif aoMode == "aoe" then
                    autoAOE = true
                else
                    -- 2026-10 阈值≥3→≥2（对齐公共层 GetSceneAOEOverride(minTokens=2)）：P4三部件
                    -- 令牌/姓名板漏计致 eff=2 时≥3永不满足漏刀扇（同科隆加恩一类问题）；≥2即双目标顺劈有收益。
                    autoAOE = (LiuyueChrono:GetSpecConfig("smartAOE") and effCount >= 2) or false
                end
                -- 诊断（节流1秒/次，防每帧刷屏冲掉环形缓冲）：我的三口径计数 vs MDT 追踪到的 A 框 boss 数
                if LiuyueChrono.DebugLog then
                    local nowT = GetTime()
                    if (nowT - (mimironAoeLogT or 0)) >= 1.0 then
                        mimironAoeLogT = nowT
                        local mdtN, mdtNames = 0, ""
                        if MultiDotTracker and MultiDotTracker.Scanner and MultiDotTracker.Scanner.GetAllTracked then
                            local ok, list = pcall(function() return MultiDotTracker.Scanner:GetAllTracked("A") end)
                            if ok and type(list) == "table" then
                                local nm = {}
                                for _, d in pairs(list) do
                                    if d and d.name then
                                        mdtN = mdtN + 1
                                        nm[#nm + 1] = tostring(d.name) .. (d.unit and ("(" .. tostring(d.unit) .. ")") or "")
                                    end
                                end
                                mdtNames = table.concat(nm, ",")
                            end
                        end
                        LiuyueChrono:DebugLog("SCENE-AOE", "%s tokens=%d plate=%d wide=%d[%s] eff=%d aoMode=%s autoAOE=%s | MDT_A=%d[%s] @%.1fs",
                            tostring(strategy.name), n, AOECount, wide, (wideNames and table.concat(wideNames, ",")) or "", effCount, aoMode, tostring(autoAOE), mdtN, mdtNames, combatTime)
                    end
                end
            end

            -- 近战真空窗口：窗口内或距下次起飞≤10秒 → 压制爆发（CD时长会被飞行阶段吞掉，留到下地再开）
            if strategy and strategy.meleeDowntime then
                local inDT, timeToDT = BS:GetMeleeDowntime(encounterID, combatTime)
                if inDT or (timeToDT and timeToDT <= 10) then
                    sceneHoldBurst = true
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("SCENE", "近战真空压制爆发 @%.1fs inDT=%s toDT=%s",
                            combatTime, tostring(inDT), tostring(timeToDT))
                    end
                end
            end

            -- 高阶祭司塞卡尔：按目标数切换AOE/单体阶段 + 早期BF
            if strategy and strategy.name == "高阶祭司塞卡尔" then
                if AOECount >= 3 then
                    autoAOE = true   -- ≥3目标：强制AOE模式（刀扇+剑刃乱舞）
                else
                    autoAOE = false  -- <3目标：强制单体模式
                end
                -- 老虎Boss早期BF：潜行安全技能（暗影步+锁喉）完成后即开，3-8秒窗口
                -- 必须等起手序列完成后才触发，避免BF覆盖后续起手步骤
                -- 09-13 补两项门控，与双子/delayedBF 两个置位块口径对齐（三处置位点此前
                -- 只有 delayedBF 一处查了 enableBladeFlurry 与 IsSpellKnown）。消费点已兜住不会卡死，
                -- 但置位侧口径一致才不会让 DebugLog 显示「已置位」而实际被消费点拦下。
                local bfInternalCDRemaining = LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)
                if combatTime >= 3 and combatTime <= 8
                    and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0
                    and bfInternalCDRemaining <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                    and IsSpellKnown(ID.BladeFlurry)
                    and StealthDur <= 0 and openerDone then
                    sceneForceBladeFlurry = true
                end
                -- Boss剩余≤25秒：保图伺机待发到P2单体阶段（P1长则不用保图，自然释放）
                if TargetDeadTime <= 25 and autoAOE then
                    sceneHoldPreparation = true
                end
                -- P1→P2过渡：Boss刚从不可选中恢复，保图2秒让战斗稳定
                if tigerBossTransitionTime > 0 and combatTime - tigerBossTransitionTime <= 2 then
                    sceneHoldPreparation = true
                end
            end

            -- 瓦格里双子专属约束（09-13：门控改用 sceneIsTwin，不再借用 sceneSkipOpenerTricks）
            if sceneIsTwin then
                -- 5秒准时开剑刃乱舞宏（起手可战前完成，openerDone已为true）
                -- 09-13 补齐三项门控，与下方 delayedBF 场景的置位块口径对齐：
                -- 此前双子置位既不查 enableBladeFlurry 开关、也不查 IsSpellKnown、还不查潜行，
                -- 而消费点又只排除了战敏 → 不会 BF 的天赋（毒敏）在双子被强推 BF 宏，
                -- 宏内 /cast 剑刃乱舞 静默失败，按钮卡死空转。
                -- StealthDur<=0：潜行中应先走消失连招，BF 由下方双子潜行分支单独处理，不在此抢。
                local bfInternalCDRemaining2 = LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)
                if combatTime >= 4 and combatTime <= 7
                    and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0
                    and bfInternalCDRemaining2 <= 0
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                    and IsSpellKnown(ID.BladeFlurry)
                    and openerDone then
                    sceneForceBladeFlurry = true
                end
                -- 剑刃乱舞刚开 → 强制立即嫁祸（CD中说明已开过，需检查焦点和队伍）
                if BladeFlurryCD > CastWindow and ToTDur <= 0 and TricksOfTradeCD <= CastWindow
                    and tricksEnabled and hasValidFocus then
                    sceneForceTricksAfterBF = true
                end
                -- 伺机待发后第二次剑刃乱舞：Boss血量≤38%才允许释放
                if PreparationCD > CastWindow then
                    scenePrepBFGated = true
                end
                -- ★首轮BF开出前保留消失（09-15，与山猫同款保护，根治"消失伏击跑在开剑刃乱舞之前"）：
                -- 双子此前不置 sceneHoldVanish，而 VP(GetCurrentAction)/TTL档位 两条通用消失路径都没有BF门控，
                -- 会在首轮BF开出前偷跑一次裸消失（无死亡印记/嫁祸增伤）；加了BF能量门槛(RawEnergy>=25)后，
                -- 4-7秒BF被能量挡住时更会从优先级0.5落到VP消失，漏得更频繁。这里在首轮BF开出前压住全部通用
                -- 消失路径（VP L514 / TTL L730 / 双子专属块 L2827 都查 sceneHoldVanish），BF一开出
                -- (BladeFlurryCD>CastWindow)即解除，交给双子专属消失块(L2822：BF期间+死亡印记+嫁祸+Energy>=45)接管，
                -- 确保消失只发生在剑刃乱舞中且带增伤，绝不在BF前裸放。
                -- 仅BF可用时才保留(否则不会BF的天赋/关开关会永久锁死消失)；combatTime<=20 与 flagFirstVanishUsed
                -- 双兜底：BF万一没按时开出也不永久压制，首轮消失用过之后不再介入第二轮时序。
                if BladeFlurryDur <= 0 and BladeFlurryCD <= CastWindow
                    and not _vs.flagFirstVanishUsed and combatTime <= 20
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry) then
                    sceneHoldVanish = true
                end
            end

            -- ==================== 通用早期BF窗口（策略表 earlyBF 字段，如妖术领主玛拉卡斯1193）====================
            -- 多目标战进战 min~max 秒、已识别多目标(autoAOE)即开BF，不等整条起手序列走完。
            -- 消费点(L3819「不受起手序列阻塞」)在起手 return 之前：BF 是 off-GCD，先开只占一次按键、不阻塞起手GCD步骤，
            -- 起手随后继续。与塞卡尔/双子早BF同口径，但那两者要求 openerDone（BF在起手后开）；earlyBF 不要求
            -- openerDone —— 妖术领主用户要求「第一时间开BF」，此时起手往往还没走完。
            -- 门控对齐塞卡尔块：BF可用+未在潜行+内部CD已过+开关+会技能；autoAOE 保证只在多目标时开（单体BF无收益）。
            if strategy and strategy.earlyBF and autoAOE then
                local eb = strategy.earlyBF
                local bfInternalCDRemainingE = LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)
                if combatTime >= (eb.min or 3) and combatTime <= (eb.max or 8)
                    and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0
                    and bfInternalCDRemainingE <= 0
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                    and IsSpellKnown(ID.BladeFlurry) then
                    sceneForceBladeFlurry = true
                end
            end

            -- 延迟BF专属约束（策略表delayedBF字段：穆鲁728 / 加亚莱1191 / 哈尔拉兹1192）：起手禁用BF由sceneSkipOpenerBF处理
            -- ① 首轮BF：≥time秒且≥minAOE目标；② BF期间必须消失（现有连招分支自动走暗影步伏击，暗影步CD中则裸伏击）
            -- ③ BF结束立即伺机待发→第二个BF；④ 首轮BF前保留消失/伺机待发
            -- ⑤ secondBFNeedsAOE（哈尔拉兹）：伺机待发后第二轮BF仍需≥minAOE目标
            if strategy and strategy.delayedBF then
                sceneDelayedBF = true
                local dBFTime = strategy.delayedBF.time or 25
                local dBFMinAOE = strategy.delayedBF.minAOE or 3
                -- 【11-03 修复·哈尔拉兹灵体不开 BF】原门控要求 AOECount >= minAOE(2)，
                --   但灵体阶段「本体暂不可攻击」，场上可攻击目标只剩灵体 → AOECount = 1
                --   → sceneBFOK 恒 false，BF 一直拖到兜底(50s/TTD<=30)才放，表现为灵体出来没第一时间开。
                --   判定本体不可攻击（或目标是灵体）时把门槛降到 1，其余场景不变。
                local bossUntargetable = false
                do
                    if UnitExists("boss1") and not UnitCanAttack("player", "boss1") then
                        bossUntargetable = true
                    end
                    local tn = CS:UnitNameCached("target") or ""
                    if tn:find("之灵", 1, true) or tn:find("灵体", 1, true)
                        or tn:find("Spirit", 1, true) then
                        bossUntargetable = true
                    end
                end
                local effMinAOE = (bossUntargetable and dBFMinAOE > 1) and 1 or dBFMinAOE
                local dBFSecondOK = PreparationCD > CastWindow
                    and (not strategy.delayedBF.secondBFNeedsAOE or AOECount >= effMinAOE)
                local dBFNotUsed = BladeFlurryDur <= 0 and BladeFlurryCD <= CastWindow
                -- 兜底（08-31收紧：原+60秒/≤20秒太晚，常见击杀时长内BF整场白留）：
                -- BF长时间未触发（time+40秒）或Boss将死（≤30秒）→ 单体也放行，宁晚开不空留
                local dBFFallback = combatTime >= dBFTime + 40 or TargetDeadTime <= 30
                -- BF窗口门控：首轮=≥time秒+≥minAOE目标；第二轮=伺机待发已用（哈尔拉兹仍需目标数）；兜底放行
                sceneBFOK = (combatTime >= dBFTime and AOECount >= effMinAOE) or dBFSecondOK or dBFFallback
                -- 伺机待发重置BF后：立刻开第二个剑刃乱舞（secondBFNeedsAOE时仍需目标数；兜底也放行）
                if (dBFSecondOK or dBFFallback) and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0 and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    sceneForceBladeFlurry = true
                end
                -- ★BF刚开→强制立即嫁祸（09-15新增，与双子同款）：消费点顺序 BF→嫁祸→消失→伺机，嫁祸排在消失前
                -- BladeFlurryCD>CastWindow 说明BF已开出；ToTDur<=0+嫁祸就绪+有有效焦点→强制嫁祸
                if BladeFlurryCD > CastWindow and ToTDur <= 0 and TricksOfTradeCD <= CastWindow
                    and tricksEnabled and hasValidFocus then
                    sceneForceTricksAfterBF = true
                end
                -- BF期间消失（09-15改：加死印软门控）：优先等死亡印记在身才消失(DI引爆吃敏锐大师+20%)；
                -- 若BF最后4秒(15秒窗口将尽)仍没打出死印，直接消失暗影步伏击，不空掉这轮消失。
                if BladeFlurryDur > 0 and VanishCD <= CastWindow and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish)
                    and burstAllowed and inMeleeRange
                    and (FN.VanishDIAligned(DIDur) or BladeFlurryDur <= 4) then
                    sceneForceVanish = true
                end
                -- BF结束后立即伺机待发（不在潜行，避免与消失连招冲突；每帧重试直到用成功）
                -- [10-22 吸纳风引 BurstJanalaiPreparationAllowed] 加亚莱(1191)专属：伺机待发(重置BF开第二个BF)
                -- 额外门控在本场累计28只幼崽(NPC23598,GUID去重)——对齐风引第二通道，让第二个BF贴合刷怪波次。
                -- 非加亚莱(穆鲁728/哈尔拉兹1192)不受影响（isJanalai=false恒放行）；dBFFallback(≥76s或Boss≤30s)做时间
                -- 兜底，计数失败/幼崽不足28也不会永久锁死伺机待发（风引原版无兜底，此处按其fail-safe哲学补上）。
                local isJanalai = (_vs.janalaiEncID == JANALAI_ENC_ID)
                    or ((LiuyueChrono.currentEncounterID or 0) == JANALAI_ENC_ID)
                local janalaiPrepOK = (not isJanalai)
                    or _vs.janalaiWhelpCount >= JANALAI_WHELP_GATE
                    or dBFFallback
                if BladeFlurryCD > CastWindow and BladeFlurryDur <= 0
                    and PreparationCD <= CastWindow and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enablePreparation")
                    and janalaiPrepOK then
                    sceneForcePreparation = true
                end
                -- ★保护期（09-15改：事件驱动，不再固定时间截断）：首轮BF真开出前一直保留消失/伺机。
                -- 旧逻辑 combatTime<time+25 是固定时间截断，但灵体按血量(75%)出现，慢团可能晚于截断点
                -- →消失抢跑浪费进120秒CD→BF窗口的消失连招空掉。改为 dBFNotUsed and not dBFFallback：
                -- BF开出(dBFNotUsed=false)或触发兜底(dBFFallback)时才释放消失/伺机。
                if dBFNotUsed and not dBFFallback then
                    sceneHoldVanish = true
                    sceneHoldPreparation = true
                end
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("SCENE-DBF", "boss=%s @%.1fs AOE=%d bfOK=%s BF_Dur=%.1f BF_CD=%.1f prepCD=%.1f vanCD=%.1f holdVan=%s",
                        tostring(strategy.name), combatTime, AOECount, tostring(sceneBFOK), BladeFlurryDur, BladeFlurryCD, PreparationCD, VanishCD, tostring(sceneHoldVanish))
                end
            end

            -- ==================== 欧尔莉亚专属场景（750 auriayaScene）：BF序列 + 消失2血量分支 + AOE时间门控 ====================
            -- 用户规则：起手偷药切割→消失1(时间轴6s≈起手敏锐大师结束)→BF1(add阶段)→BF1结束立刻伺机→立刻BF2；
            --   消失2决策点35s：血量>15%留着躲惊骇尖啸(dodgeCasts)，≤15%兜底爆发用掉；≥20s强制单体(忽略小怪数量)。
            -- 不用通用delayedBF：其"BF期间消失"会在BF2期间过早放消失2，与血量分支冲突；这里自管BF序列+消失2。
            if strategy and strategy.auriayaScene then
                local au = strategy.auriayaScene
                local auCutoff = au.aoeCutoff or 20
                -- ① AOE时间门控：≥cutoff秒强制单体（同banAOE口径覆盖autoAOE，忽略小怪数量专注boss）
                if combatTime >= auCutoff then
                    autoAOE = false
                end
                -- ② BF1：add阶段（<cutoff秒 + ≥bfMinAOE目标）开第一个剑刃乱舞。
                -- 2026-10 移除 openerDone 门控：用户反馈猫女5怪同场BF没第一时间开（旧门控等完整起手+消失1潜行块，BF拖到~8-10秒）。
                -- BF是off-GCD，且消费点(L3514)在起手return(L4035)之前：拉怪即开BF只占一次按键、不阻塞起手GCD步骤；
                -- 保留 StealthDur<=0：第一按走起手绞喉破潜行，第二按即开BF=战斗内第一时间。
                if BladeFlurryCD <= CastWindow and BladeFlurryDur <= 0
                    and combatTime < auCutoff and AOECount >= (au.bfMinAOE or 3)
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    sceneForceBladeFlurry = true
                end
                -- ③ BF1结束→立刻伺机待发（复用delayedBF同款条件：BF已开[CD中]+持续结束+伺机就绪+非潜行）
                if BladeFlurryCD > CastWindow and BladeFlurryDur <= 0
                    and PreparationCD <= CastWindow and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enablePreparation") and IsSpellKnown(ID.Preparation) then
                    sceneForcePreparation = true
                end
                -- ④ 伺机待发已用→立刻第二个剑刃乱舞（Prep重置BF CD；用户"直接开第二个"，不再门控目标数）
                if _vs.flagPrepUsedAfterVanish and BladeFlurryCD <= CastWindow and BladeFlurryDur <= 0
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    sceneForceBladeFlurry = true
                end
                -- ⑤ 消失2兜底：消失1已用、消失2未用，且「战斗即将结束」才允许爆发用掉
                --   【11-09 修正】原来只看 HP<=15%：惊骇尖啸是周期读条，低血量阶段仍会放，
                --   结果 vanish2 被当爆发烧掉 → 恐惧没技能躲（用户实测问题）。
                --   现在要求「剩余战斗 ≤6 秒」（也就是这波恐惧之后基本没有下一次），才允许烧。
                if _vs.flagFirstVanishUsed and not _vs.flagSecondVanishUsed
                and combatTime >= (au.vanish2Decide or 35) and HpPct <= (au.vanish2HpPct or 15)
                and (TargetDeadTime > 0 and TargetDeadTime <= 6)
                and VanishCD <= CastWindow and StealthDur <= 0 and inMeleeRange and burstAllowed
                and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish) then
                sceneForceVanish = true
                end
                if LiuyueChrono.DebugLog and (sceneForceBladeFlurry or sceneForcePreparation or sceneForceVanish) then
                    LiuyueChrono:DebugLog("SCENE-AU", "boss=%s @%.1fs AOE=%d aoMode=%s autoAOE=%s hp=%.0f%% BFdur=%.1f BFcd=%.1f prepCD=%.1f vanCD=%.1f v1=%s v2=%s force(bf=%s prep=%s van=%s)",
                        tostring(strategy.name), combatTime, AOECount, aoMode, tostring(autoAOE), HpPct, BladeFlurryDur, BladeFlurryCD,
                        PreparationCD, VanishCD, tostring(_vs.flagFirstVanishUsed), tostring(_vs.flagSecondVanishUsed),
                        tostring(sceneForceBladeFlurry), tostring(sceneForcePreparation), tostring(sceneForceVanish))
                end
            end

            -- ==================== 科隆加恩专属场景（749 kologarnScene）：消失1后早期伺机 + BF1结束直接BF2 ====================
            -- 用户规则：起手锁喉→5星切割→BF1全爆发一直刀扇；7秒消失1(后锁喉)→伺机待发→14秒消失2；
            --   BF1结束直接BF2；保持死亡印记+切割一直刀扇；断一臂转单体BF刮另一手(aoeByBossTokens n=2→autoAOE=false 天然满足)。
            -- 消失CD=120s，vanish2@14s 必须靠「消失1连招后早期伺机」重置消失CD才打得出来；
            --   早期伺机不等BF1结束(BladeFlurryDur<=0)、不等MoS掉——绕过绝对兑底(L3328)的双门控(否则被挡到~22s+，14秒消失2落空)。
            -- 消失1@7s 受 openerDone 门控(sceneVanishAfterOpener)：保证起手锁喉→5星切割→BF1先完成，vanish1在起手完成后首帧触发(落在7-22s窗口内)。
            if strategy and strategy.kologarnScene then
                sceneVanishAfterOpener = true
                -- ① 消失1连招后早期伺机待发（潜行打完即伺机，BF激活期也伺机；重置消失CD让14秒消失2打出 + 重置BF CD让BF2接上）
                if _vs.flagFirstVanishUsed and not _vs.flagPrepUsedAfterVanish
                    and StealthDur <= 0 and ShadowDanceDur <= 0
                    and PreparationCD <= CastWindow and SnDDur > 0
                    and LiuyueChrono:GetSpecConfig("enablePreparation") and IsSpellKnown(ID.Preparation) then
                    sceneForcePreparation = true
                end
                -- ② 伺机待发已用 + BF1结束 → 立刻第二个剑刃乱舞（Prep已重置BF CD；同auriayaScene④口径）
                if _vs.flagPrepUsedAfterVanish and BladeFlurryCD <= CastWindow and BladeFlurryDur <= 0
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    sceneForceBladeFlurry = true
                end
                if LiuyueChrono.DebugLog and (sceneForcePreparation or sceneForceBladeFlurry) then
                    LiuyueChrono:DebugLog("SCENE-KO", "boss=%s @%.1fs autoAOE=%s BFdur=%.1f BFcd=%.1f prepCD=%.1f vanCD=%.1f v1=%s v2=%s prep=%s force(prep=%s bf=%s)",
                        tostring(strategy.name), combatTime, tostring(autoAOE), BladeFlurryDur, BladeFlurryCD,
                        PreparationCD, VanishCD, tostring(_vs.flagFirstVanishUsed), tostring(_vs.flagSecondVanishUsed),
                        tostring(_vs.flagPrepUsedAfterVanish), tostring(sceneForcePreparation), tostring(sceneForceBladeFlurry))
                end
            end

            -- ==================== 米米尔隆专属场景（754 mimironScene）：P1 消失时间轴 + 起手早BF + BF1→BF2 ====================
            -- 用户规则（2026-10-10 定案）：P1 起手全爆发——起手暗影步(预谋)锁喉后直接开剑刃乱舞，
            --   7秒消失1、14秒消失2（消失2靠消失1连招后早期伺机重置CD），BF1结束直接第二剑刃乱舞；
            --   P2 全爆发（VX-001 只在「P3Wx2 激光弹幕」读条期间禁暗影步，其余可用）；P3 刀扇 A 小怪、保持飞机头死亡印记续割裂；
            --   P4 3个boss都在一直刀扇、2个改单体——P3/P4 的 AOE 切换由默认敌数 AOECount>=3 天然满足，无需字段覆盖。
            -- P1 门控 combatTime<=60：sceneVanishTL 在位期间压制常规消失窗口，贯穿全场会吃掉 P2/P4 爆发消失；
            --   时间轴两消失 60 秒内必消费完，超时释放回常规消失规则。
            if strategy and strategy.mimironScene and combatTime <= 60 then
                sceneVanishTL = MIMIRON_P1_VANISH_TL
                sceneVanishAfterOpener = true   -- 消失1@7s 受 openerDone 门控：保证起手锁喉→切割→BF1 先完成
                -- 【11-02 用户定案】P1 第二个消失不再交给爆发：消失1用掉后立刻锁死所有通用消失出口，
                --   把伺机重置出来的那次消失留给「震荡冲击」无敌帧躲避（躲技能框架 w.act=="vanish" 走
                --   sceneForceVanish，不受 sceneHoldVanish 约束）。P1 同时禁临死倾泻（见 deathbed 门控）。
                if _vs.flagFirstVanishUsed and reserveAll then   -- 【11-09】受「消失躲一切」开关控制
                    sceneHoldVanish = true
                    mimironP1VanishReserved = true
                end
                -- 注：米米尔隆不用通用 vanishReserve（会在无脚的 P2/P3 白压消失），改用下面的「脚部件在场」条件
                -- 【11-09 补充】米米尔隆：P2/P4 的脚部件(巨兽二型)同样会放「震荡冲击」，
                --   P1 60 秒门控之外此前不保留消失 → P4 的震荡可能没消失躲。
                --   改为：只要脚部件在场（P1/P4）且第一个消失已用掉，就把剩余消失留给震荡冲击。
                if reserveAll and strategy and strategy.mimironScene and _vs.flagFirstVanishUsed
                and TocFindUnit("巨兽二型") then
                sceneHoldVanish = true
                mimironP1VanishReserved = true
                end
                -- 药水不在这个 60 秒块里判断：见下面 mimironScene 的独立判定（要一直禁到 P4 合体）
                -- ① 起手早BF：暗影步(预谋)锁喉完成后即开（3-8秒窗口，同塞卡尔早期BF口径）
                local bfInternalCDRemaining = LiuyueChrono._rotConst.BF_INTERNAL_CD - (GetTime() - bfLastRecommendTime)
                if combatTime >= 3 and combatTime <= 8
                    and BladeFlurryCD <= CastWindow and BladeFlurryDur <= 0 and bfInternalCDRemaining <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and StealthDur <= 0 and openerDone then
                    sceneForceBladeFlurry = true
                end
                -- ② 消失1连招后早期伺机待发（重置消失CD让14秒消失2打出 + 重置BF CD让BF2接上，同科隆加恩①口径）
                if _vs.flagFirstVanishUsed and not _vs.flagPrepUsedAfterVanish
                    and StealthDur <= 0 and ShadowDanceDur <= 0
                    and PreparationCD <= CastWindow and SnDDur > 0
                    and LiuyueChrono:GetSpecConfig("enablePreparation") and IsSpellKnown(ID.Preparation) then
                    sceneForcePreparation = true
                end
                -- ③ 伺机待发已用 + BF1结束 → 立刻第二个剑刃乱舞（同科隆加恩②口径）
                if _vs.flagPrepUsedAfterVanish and BladeFlurryCD <= CastWindow and BladeFlurryDur <= 0
                    and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    sceneForceBladeFlurry = true
                end
            end

            -- 【11-02 用户定案】米米尔隆：爆发药水一直留到 P4（三个部件合体）才喝。
            --   P1/P2/P3 全程禁（不只 P1），避免 P2/P3 提前把药水喝掉导致 P4 没药。
            --   P4 判定 = 巨兽二型（脚）与空中指挥单元（头）同时在场的合体形态。
            if strategy and strategy.mimironScene then
                mimironP1HoldPotion = not (TocFindUnit("巨兽二型") and TocFindUnit("空中指挥单元"))
            end

            -- ==================== XT-002拆解者心脏场景（747 xtScene）====================
            -- P2心脏爆发期：心脏出现瞬间 sceneForceVanish 消失（走强制消失出口绕过死印门控=先消失再死印）；
            --   舞由 shadowDanceAllowed(xtHeartSeen放行)、消失连招伏击由 ShouldUseAmbush(xtHeartPhase)接管；
            --   flagFirstVanishUsed 防重复（心脏期只消失一次）。P1/P1.5本体阶段：sceneHoldVanish 压制所有常规消失。
            -- P3(xtHeartDone)：不置标志，切常规循环打本体。
            if strategy and strategy.xtScene then
                if xtHeartPhase then
                    if VanishCD <= CastWindow and StealthDur <= 0 and not _vs.flagFirstVanishUsed
                        and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish)
                        and burstAllowed and inMeleeRange then
                        sceneForceVanish = true
                    end
                elseif not xtHeartDone then
                    sceneHoldVanish = true   -- 本体阶段（心脏未出）：禁所有常规消失，消失只留给心脏爆发
                end
                if LiuyueChrono.DebugLog then
                    local _xtSig = tostring(xtHeartPhase) .. tostring(xtHeartSeen) .. tostring(xtHeartDone) .. tostring(xtTricksUsed)
                    if _rt.lastXtDiagSig ~= _xtSig then
                        _rt.lastXtDiagSig = _xtSig
                        LiuyueChrono:DebugLog("SCENE-XT", "boss=%s @%.1fs hp=%.0f%% phase=%s seen=%s done=%s tricks=%s vanCD=%.1f forceVan=%s holdVan=%s",
                            tostring(strategy.name), combatTime, HpPct, tostring(xtHeartPhase), tostring(xtHeartSeen),
                            tostring(xtHeartDone), tostring(xtTricksUsed), VanishCD, tostring(sceneForceVanish), tostring(sceneHoldVanish))
                    end
                end
            end

            -- 场景消失时间轴（布鲁塔卢斯725/祖尔金1194）：固定窗口期接管消失时机
            if strategy and strategy.vanishTimeline then
                sceneVanishTL = strategy.vanishTimeline
            end

            -- TOC1诺森德猛兽专属约束（策略表beastPhases字段，三阶段×双天赋，规则详见BossStrats[649]注释）
            -- 消失许可收口：仅tocVanishOK窗口放行，其余时机由sceneHoldVanish压制VP/兜底/旧档位全部消失路径
            -- P3临死倾泻由全局爆发兜底块处理（该块不受场景门控）
            if strategy and strategy.beastPhases then
                sceneTocActive = true
                -- 天赋识别：按实际学会的技能（会舞→SD套；会BF不会舞→BF套；都会按SD套）
                local tocIsSD = IsSpellKnown(ID.ShadowDance)
                local tocIsBF = IsSpellKnown(ID.BladeFlurry) and not tocIsSD
                local tocPhase, tocSnarl, tocStagger = FN.TocScanScene()
                local tocTargetName = CS:UnitNameCached("target") or ""
                local tocTargetIsWorm = tocTargetName == "酸喉" or tocTargetName == "恐鳞"

                -- ===== 消失许可窗口 =====
                -- SD P1：20秒后消失+兜底；BF P2：仅BF期间（伺机待发后禁第二个消失，_vs.flagPrepUsedAfterVanish由CD起跳派生）；
                -- P3：仅重型撞击读条生命周期内（突破VanishBlacklist["冰吼"]由sceneForceVanish直达+sceneTocP3连招突破）
                local tocVanishOK = false
                if tocPhase == 1 and tocIsSD and combatTime >= 20 then tocVanishOK = true end
                if tocPhase == 2 and tocIsBF and BladeFlurryDur > 0 and not _vs.flagPrepUsedAfterVanish then tocVanishOK = true end
                if tocPhase == 3 and tocSnarl then tocVanishOK = true end
                sceneHoldVanish = not tocVanishOK
                -- 窗口内消失就绪 → 强制推荐（每帧重试，读条1秒窗口尽量覆盖）
                if tocVanishOK and VanishCD <= CastWindow and StealthDur <= 0
                    and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish)
                    and burstAllowed and inMeleeRange then
                    sceneForceVanish = true
                end
                -- 09-13 置位失败探针：tocVanishOK 已判定窗口开启（P1 满 20 秒 / P2 BF 期间 / P3 重型
                -- 撞击读条内），但上面六个条件任一不满足就不会消失，玩家侧只看到「该消失的时候
                -- 没消失」。P3 的读条窗口只有 1 秒，事后翻日志根本对不上，必须当场把是哪一条卡住
                -- 打出来（最常见的是 VanishCD：P1/P2 已交过消失，P3 读条时 CD 还没转完）。
                -- 节流每秒最多 1 条（同 lastKickDiagTime 的做法），否则 1 秒读条内会刷 30-60 行。
                if tocVanishOK and not sceneForceVanish and LiuyueChrono.DebugLog then
                    local _nowToc = GetTime()
                    if _nowToc - (_rt.lastTocFailLog or 0) >= 1 then
                        _rt.lastTocFailLog = _nowToc
                        LiuyueChrono:DebugLog("SCENE-TOC",
                            "vanOK但未置位消失 vanCD=%.1f(win=%.1f) stealth=%.1f burst=%s melee=%s 开关=%s 已学=%s @%.1fs",
                            VanishCD, CastWindow, StealthDur, tostring(burstAllowed), tostring(inMeleeRange),
                            tostring(LiuyueChrono:GetSpecConfig("enableVanish")),
                            tostring(IsSpellKnown(ID.Vanish)), combatTime)
                    end
                end

                -- ===== 剑刃乱舞门控（BF天赋；SD天赋不会BF不受影响）=====
                if tocIsBF then
                    if tocPhase == 1 then
                        sceneBFOK = false  -- P1禁BF
                    elseif tocPhase == 2 then
                        -- 首轮：目标双虫+有切割；第二轮：伺机待发已开（BF结束后Prep→BF宏链）
                        sceneBFOK = (tocTargetIsWorm and SnDDur > 0) or PreparationCD > CastWindow
                    elseif tocPhase == 3 then
                        sceneBFOK = tocStagger  -- 仅踉跄晕眩15秒增伤窗口
                    end
                    -- BF天赋P2：BF结束+目标仍双虫+血量>15% → 立即伺机待发→第二个BF（每帧重试直到开出）
                    if tocPhase == 2 and tocTargetIsWorm and HpPct > 15
                        and BladeFlurryCD > CastWindow and BladeFlurryDur <= 0
                        and PreparationCD <= CastWindow and StealthDur <= 0
                        and LiuyueChrono:GetSpecConfig("enablePreparation") then
                        sceneForcePreparation = true
                    end
                end

                -- ===== 暗影之舞门控（SD天赋）：P3仅踉跄晕眩窗口开舞 =====
                if tocPhase == 3 then
                    sceneDanceOK = tocStagger
                end

                -- ===== 伺机待发保留：SD P1/双天赋P2禁用（P3交给绝对兜底“消失后≥20秒即开”重置消失，不保留）=====
                if (tocPhase == 1 and tocIsSD) or tocPhase == 2 then
                    sceneHoldPreparation = true
                end

                -- ===== 暗影步门控：P3仅冰吼有踉跄晕眩时允许暗影步（连招降级裸锁喉/伏击）=====
                sceneTocNoShadowStep = (tocPhase == 3) and not tocStagger
                sceneTocP3 = (tocPhase == 3)
                sceneTocP2 = (tocPhase == 2)
                sceneTocP1BF = (tocPhase == 1) and tocIsBF

                -- ===== 09-13 本体白名单双保险（落地 2026-08 诊断出但未实施的预案）=====
                -- 魔改服把副本小怪的 UnitLevel 也返回 -1，APL:IsTargetBossUnit 的裸 level==-1
                -- 判定会把「雪地狗头人奴隶」误认成 Boss → burstAllowed 全线放行 →
                -- 在小怪上交消失/暗影之舞（用户实测报告过）。[649] 又没有 burstNeedsBossTarget
                -- 或 burstHoldAddNames，Util.SceneBurstOK 的三层判定对 TOC1 全部落空。
                -- 此处按策略表 aliases（穿刺者戈莫克/酸喉/恐鳞/冰吼）做目标名白名单：
                -- 目标不是四本体之一即压制爆发，完全不依赖 level/classification 返回值。
                -- 治本方案（改 IsTargetBossUnit 去掉裸 level==-1）需先实测各 Boss 的
                -- classification，误判会导致 Boss 战不开爆发，风险更高，暂不动。
                -- 位置必须在上方全部 scene* 置位之后，否则会被它们覆盖。
                local tocOnBeast = false
                if strategy.aliases then
                    for _, beastName in ipairs(strategy.aliases) do
                        if tocTargetName == beastName then
                            tocOnBeast = true
                            break
                        end
                    end
                end
                sceneTocOffBeast = not tocOnBeast
                -- 09-13 收缩职责：原写法在此还额外置 sceneHoldVanish=true / sceneDanceOK=false /
                -- sceneBFOK=false，但这三个标记上方刚被 tocVanishOK、tocStagger、各阶段 BF 窗口
                -- 精细收口过，再叠一层「目标名必须精确命中 aliases」的压制是冗余的，且代价不对称：
                -- aliases 是精确串比较，四个名字里「穿刺者戈莫克」是唯一带前缀的，魔改服一旦有
                -- 出入就会连本体战斗一起压掉——sceneHoldVanish 会拦掉消失之后的第二轮消失
                -- （窗口机制/VP计划/档位爆发三条路径都查它），sceneDanceOK 与 sceneBFOK 会拦掉
                -- P3 踉跄晕眩那 15 秒增伤窗口里的舞和剑刃乱舞。白名单只保留它唯一无可替代的
                -- 职责：拦临死倾泻（该块不查这三个标记，单独查 sceneTocOffBeast）。

                -- 09-13 phase=0 定位探针：beastPhases 命中说明已在 TOC1 战斗内，却四个本体一个
                -- 都没扫到 → TocFindUnit 的精确串比较全部落空（魔改服名字变体）。此时 TOC1 的
                -- 阶段规则在静默失效：P1「20秒后消失」、P2「BF期间消失」、P3「重型撞击读条内
                -- 消失躲冲撞」三条全部依赖 tocPhase，phase 停在 0 就一条都不跑，玩家侧无任何报错。
                -- 把当前可见单位名打出来，一次实测即可定案实际名字（改 TOC_SNARL_NAME 同理）。
                if tocPhase == 0 and LiuyueChrono.DebugLog then
                    local _seen = {}
                    for i = 1, 4 do
                        local u = "boss" .. i
                        if UnitExists(u) then _seen[#_seen + 1] = u .. "=" .. (CS:UnitNameCached(u) or "?") end
                    end
                    if UnitExists("target") then _seen[#_seen + 1] = "target=" .. (CS:UnitNameCached("target") or "?") end
                    if UnitExists("focus") then _seen[#_seen + 1] = "focus=" .. (CS:UnitNameCached("focus") or "?") end
                    local _pn = 0
                    if APL.activePlates then for _ in pairs(APL.activePlates) do _pn = _pn + 1 end end
                    LiuyueChrono:DebugLog("SCENE-TOC", "phase=0 未扫到任何本体 units=[%s] plates=%d @%.1fs",
                        table.concat(_seen, " "), _pn, combatTime)
                end

                -- 09-13 日志节流：原本每帧输出，开 DebugLog 打 TOC1 时聊天框被这一条刷满，
                -- 反而看不到 phase/snarl/vanOK 的状态跳变（躲冲撞的读条窗口只有 1 秒）。
                -- 改为签名变化时输出，与 SCENE 日志同一套做法；签名不含 combatTime，
                -- 否则每帧都算变化。签名在脱战重置（见 tocBeastsPhase 重置处）。
                if LiuyueChrono.DebugLog then
                    local _sig = tocPhase .. "|" .. tostring(tocIsSD) .. "|" .. tostring(tocIsBF) .. "|"
                        .. tostring(tocSnarl) .. "|" .. tostring(tocStagger) .. "|" .. tostring(tocVanishOK) .. "|"
                        .. tostring(sceneBFOK) .. "|" .. tostring(sceneDanceOK) .. "|" .. tostring(sceneHoldPreparation) .. "|"
                        .. tostring(tocOnBeast) .. "|" .. tocTargetName
                    if _rt.lastTocDiagSig ~= _sig then
                        _rt.lastTocDiagSig = _sig
                        LiuyueChrono:DebugLog("SCENE-TOC", "phase=%d sd=%s bf=%s snarl=%s stagger=%s vanOK=%s bfOK=%s danceOK=%s holdPrep=%s onBeast=%s tgt=%s @%.1fs",
                            tocPhase, tostring(tocIsSD), tostring(tocIsBF), tostring(tocSnarl), tostring(tocStagger),
                            tostring(tocVanishOK), tostring(sceneBFOK), tostring(sceneDanceOK), tostring(sceneHoldPreparation),
                            tostring(tocOnBeast), tocTargetName, combatTime)
                    end
                end
            end

            -- ==================== 统一躲技能框架（strategy.dodgeCasts：读条检测+进行时间窗口+动作）====================
            -- 奥尔加隆大爆炸（佯攻+暗影斗篷+消失）/ 锋鳞龙翼打击（消失躲击飞）/ 欧尔莉亚惊骇尖啸（消失躲恐惧）
            -- 配置化：每个读条技能配 castName / bossName / windows（进行时间窗口 eMin~eMax → 动作 act）
            -- 动作：feintCloak=佯攻+暗影斗篷（斗篷优先，免疫覆盖命中）；vanish=消失（命中前无敌帧，复用 sceneForceVanish 出口）
            if strategy and strategy.gruulShatter then
                local now = GetTime()
                local slamLeft = CS:GetDebuff("player", 39187, "HARMFUL")
                if slamLeft > 0 then
                    -- Ground Slam aura expires at Petrification, about 2.65s before Shatter.
                    _vs.gruulShatterAt = now + slamLeft + 2.65
                    if slamLeft >= 1.5 and slamLeft <= 3.5
                        and IsSpellKnown(ID.CloakOfShadows)
                        and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow then
                        sceneForceCloak = true
                    end
                end
                -- The timer survives Cloak removing the Ground Slam aura.
                local shatterIn = (_vs.gruulShatterAt or 0) - now
                if not sceneForceCloak and shatterIn >= 2.8 and shatterIn <= 5
                    and IsSpellKnown(ID.Feint) and FeintCD <= CastWindow
                    and RawEnergy >= 20 and inMeleeRange then
                    sceneForceFeint = true
                end
            end

            if strategy and strategy.dodgeCasts then
                for _, dc in ipairs(strategy.dodgeCasts) do
                    local elapsed, total = FN.GetBossCastElapsed(dc.bossName or bossName, dc.castName)
                    if elapsed then
                        -- 读条预警语音（TTS）：检测到读条即播报名字（ClassVoice 内置节流，一次读条只报一次）
                        if LiuyueChrono.ClassVoice and LiuyueChrono.ClassVoice.SpeakCastWarning then
                            LiuyueChrono.ClassVoice:SpeakCastWarning(dc.warn or dc.castName)
                        end
                        -- 【10-21】读条进行中预扫消失窗口：未到躲避窗口(preHit/eMin~eMax)则压制常规消失，
                        --   把消失留给命中前无敌帧（否则场景时间轴 late 模式会在读条首帧偷跑，对齐刺杀 L656 同款防护；
                        --   与刺杀「整场压」不同：敏锐只压读条期间，48s消失1靠时间轴正常放；读条结束/命中后自动解除，
                        --   躲避失败时 110s 兜底照放）。单独预扫是因为下方分派循环遇 feintCloak 窗口 inWin 就 break，扫不到 vanish 窗口。
                        local hasVanishWin, vanishWinNow = false, false
                        for _, w in ipairs(dc.windows or {}) do
                            if w.act == "vanish" then
                                hasVanishWin = true
                                local inW
                                if w.preHit and total then
                                    inW = elapsed >= (total - w.preHit)
                                else
                                    inW = elapsed >= (w.eMin or 0) and elapsed <= (w.eMax or 999)
                                end
                                if inW then vanishWinNow = true end
                            end
                        end
                        if hasVanishWin and not vanishWinNow then
                            sceneHoldVanish = true
                            sceneDodgeHold = true
                        end
                        for _, w in ipairs(dc.windows or {}) do
                            -- preHit=命中前N秒（相对读条总时长 total，读条时长漂移也精准命中）；无 preHit 时退回绝对 eMin~eMax 窗口
                            local inWin
                            if w.preHit and total then
                                inWin = elapsed >= (total - w.preHit)
                            else
                                inWin = elapsed >= w.eMin and elapsed <= (w.eMax or 999)
                            end
                            if inWin then
                                if w.act == "feintCloak" then
                                    local cloakDur = CS:GetBuff("player", ID.CloakOfShadows, "HELPFUL|PLAYER") or 0
                                    if IsSpellKnown(ID.CloakOfShadows) and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow and cloakDur <= 0 then
                                        sceneForceCloak = true   -- 斗篷优先：魔法免疫5秒，覆盖大爆炸命中
                                    elseif FeintCD <= CastWindow and RawEnergy >= 20 and inMeleeRange then
                                        sceneForceFeint = true   -- 斗篷已开 → 补佯攻减50%范围伤害
                                    end
                                elseif w.act == "cloak" then
                                    -- 【11-01】纯斗篷(米米尔隆震荡冲击剩2秒)：不补佯攻
                                    local cloakDur = CS:GetBuff("player", ID.CloakOfShadows, "HELPFUL|PLAYER") or 0
                                    if IsSpellKnown(ID.CloakOfShadows) and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow and cloakDur <= 0 then
                                        sceneForceCloak = true
                                    end
                                elseif w.act == "vanish" then
                                    if VanishCD <= CastWindow and StealthDur <= 0 and inMeleeRange and not p3NoVanish
                                        and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish) then
                                        sceneForceVanish = true  -- 命中前无敌帧躲（复用现有消失出口）
                                    LiuyueChrono._dodgeVanishAt = GetTime()   -- 【11-09】标记本次消失是“躲技能”，供喊话模块判定
                                        -- 消失后补闪避武装（仅配了 evasionAfter 的窗口=大爆炸；闪避破潜行,故延迟到消失无敌帧躲完命中后再交）
                                        if w.evasionAfter then
                                            _vs.pendingDodgeEvasion = true
                                            _vs.dodgeEvasionArmTime = GetTime()
                                            _vs.dodgeEvasionDelay = w.evasionAfter
                                        end
                                    end
                                end
                                break
                            end
                        end
                    end
                end
                if LiuyueChrono.DebugLog and (sceneForceFeint or sceneForceCloak or sceneForceVanish) then
                    LiuyueChrono:DebugLog("SCENE-DODGE", "boss=%s 躲技能置位 feint=%s cloak=%s vanish=%s @%.1fs",
                        tostring(bossName), tostring(sceneForceFeint), tostring(sceneForceCloak), tostring(sceneForceVanish), combatTime)
                end
            end

            -- [暂停] 时间轴直接法术返回（暂未接入旋转，后续精调场景时启用）
            -- if strategy and strategy.burstTimeline then
            --     local tlAction = BS:CheckTimeLineAction(bossName, encounterID, combatTime)
            --     if tlAction then
            --         local tlSpell = ResolveTimelineAction(tlAction, {
            --             MoSDur = MoSDur, VanishCD = VanishCD, StealthDur = StealthDur,
            --             ShadowstepCD = ShadowstepCD, Energy = Energy,
            --             PreparationCD = PreparationCD, CastWindow = CastWindow,
            --         }, ID)
            --         if tlSpell then
            --             if LiuyueChrono.DebugLog then
            --                 LiuyueChrono:DebugLog("TIMELINE", "action=%s -> spell=%d @%.1fs", tlAction, tlSpell, combatTime)
            --             end
            --             return tlSpell
            --         end
            --     end
            -- end
        end

        -- 场景约束：5秒剑刃乱舞宏（优先级最高，不受起手序列阻塞）
        -- 战敏天赋树走独立分支：一律不推剑刃乱舞（此处统一拦截，覆盖三个 sceneForceBladeFlurry 置位点）
        -- 09-13 补齐门控：本处曾是所有 BF 推荐点里唯一既不查 enableBladeFlurry 开关、
        -- 也不查 IsSpellKnown 的一处（其余四处全都有）。delayedBF 场景在置位时已过滤这两项
        -- 所以侥幸没暴露，双子场景的置位块则从来没查 → 用户关掉剑刃乱舞开关仍被强推，
        -- 不会 BF 的天赋被推 BF 宏后宏内静默失败、按钮卡死。在消费点兜住全部置位来源，
        -- 比逐个置位点补更可靠（以后新增置位点自动继承门控）。
        -- scenePrepBFGated：双子规则「伺机待发后第二次BF需Boss血量≤38%」此前只门控了规则6
        -- 一处，其余 BF 路径全部绕过，等于该规则大部分时候不生效——一并接上。
        -- sceneBFOK：09-13 补齐。三个置位点里 delayedBF 自身已过窗口判定，老虎/双子又与
        -- delayedBF、TOC1 互斥，所以此前没暴露；补上是为了防御将来新增置位点绕过窗口门控。
        if sceneForceBladeFlurry and not isCombatSub
            and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
            and IsSpellKnown(ID.BladeFlurry)
            and sceneBFOK
            and (not scenePrepBFGated or HpPct <= 38)
            and RawEnergy >= 25 then  -- 09-15 BF能量门槛(成本25,用RawEnergy稳定口径避免KickReserve±25漂移)：能量不足不推荐,避免失败空转+3秒闩定;让能量涨够再开BF,开完再继续刀扇
            bfLastRecommendTime = GetTime()
            return bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品，饰品低能量单独开）
        end

        -- 场景约束：剑刃乱舞后立即嫁祸
        if sceneForceTricksAfterBF then
            return -208  -- 嫁祸宏
        end

        -- 躲技能框架：暗影斗篷（魔法免疫5秒，奥尔加隆大爆炸进行3-5秒，免疫覆盖命中）
        if sceneForceCloak then
            return ID.CloakOfShadows
        end

        -- 躲技能框架：佯攻（减50%范围伤害，奥尔加隆大爆炸进行3-5秒，斗篷已开后补）
        if sceneForceFeint then
            return ID.Feint
        end

        -- 场景约束：延迟BF场景剑刃乱舞期间必须消失（躲技能框架 vanish 动作复用此出口）
        if sceneForceVanish then
            return ID.Vanish
        end

        -- 躲技能链：大爆炸消失后补闪避（消失会破潜行，故等消失无敌帧躲完命中后约3秒再交；独立于「自动保命」开关，躲技能链必开）
        if _vs.pendingDodgeEvasion then
            local dt = GetTime() - _vs.dodgeEvasionArmTime
            if dt >= _vs.dodgeEvasionDelay then
                if EvasionCD <= CastWindow and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                    _vs.pendingDodgeEvasion = false
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("SCENE-DODGE", "大爆炸消失后%.1fs → 补闪避", dt)
                    end
                    return ID.Evasion
                elseif dt >= _vs.dodgeEvasionDelay + 3 then
                    _vs.pendingDodgeEvasion = false   -- 3秒宽限内闪避没就绪→放弃（安全阀）
                end
            end
        end

        -- 场景约束：延迟BF场景剑刃乱舞结束立即伺机待发
        if sceneForcePreparation and LiuyueChrono.Util.SceneBurstOK() then
            return ID.Preparation
        end

        -- 场景约束：消失时间轴接管（布鲁塔卢斯/祖尔金）：固定窗口期+现有释放规则（嫁祸/饰品等）
        -- sceneVanishAfterOpener（科隆加恩749）：消失1@7s 受 openerDone 门控，避免起手未完(BF1未开)就被消失1抢先打断
        if sceneVanishTL and burstAllowed and inMeleeRange
            and (not sceneVanishAfterOpener or openerDone)
            and LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish) then
            -- 【11-09】前置阶段长的首领（锋鳞/托里姆/布胖）用首领交战时间锚定时间轴
            -- 【11-09】统一走 BossStrats:SceneTime（timelineAnchor="boss" 的首领按首伤口径）
            -- 【11-11】这里已经出了 bossStrats 块：BS / strategy 都是块内局部变量，
            --   直接引用会取到全局 nil（实测报错 attempt to index global 'BS' → 整场退化成自动攻击）。
            local BSx = LiuyueChrono.BossStrats
            local stratX = (BSx and BSx.GetStrategy)
                and BSx:GetStrategy(FN.GetSimBossName(), LiuyueChrono.currentEncounterID or 0) or nil
            local sceneClock = (BSx and BSx.SceneTime) and BSx:SceneTime(stratX, combatTime) or combatTime
            local svSpell = FN.GetSceneVanishTimelineSpell({
                ID = ID,
                combatTime = sceneClock,
                VanishCD = VanishCD,
                CastWindow = CastWindow,
                StealthDur = StealthDur,
                Energy = Energy,
                ToTDur = ToTDur,
                TricksOfTradeCD = TricksOfTradeCD,
                tricksEnabled = tricksEnabled,
                hasValidFocus = hasValidFocus,
                TrinketCD = CS:GetMinTrinketCD(),
                TrinketDur = TrinketDur,
                ShadowstepCD = ShadowstepCD,
                shadowStepBlocked = FN.IsShadowStepBlocked(),
                vanishTimeline = sceneVanishTL,
                sceneHoldVanish = (sceneHoldVanish or vanishHoldRule),  -- 【11-09】保留规则也压这条场景时间轴路径
            })
            if svSpell then
                return svSpell
            end
        end

        -- 雷纳塔基饰品：剑刃乱舞期间 + 能量≤30时使用（CD中说明已开过）
        -- 互斥：茶能量仍在身时不开（能量≤30时茶已消耗，teaLocked自动放行）
        -- 【Q1修复 2026-10-30】补 StealthDur<=0 潜行守卫：本节点在消失连招统一兜底(下方 L4317)之前，
        --   消失后潜行连招期间(BF常已开→BladeFlurryCD>CastWindow，能量被连招打空→Energy<=30)会误触发
        --   饰品，占掉一帧推荐 → 连招被穿插。潜行期让位给连招，饰品等破潜后再交（饰品不破潜但会抢帧）。
        if BladeFlurryCD > CastWindow and Energy <= 30 and not teaLocked and StealthDur <= 0 then
            local renatakiSlot = CS:GetRenatakiSlot()
            if renatakiSlot and LiuyueChrono:IsTrinketEnabled() and CS:GetRenatakiCD() <= CastWindow then
                return renatakiSlot  -- 13或14（饰品槽位）
            end
        end

        -- ==================== 双子消失伏击专属逻辑 ====================
        -- 条件：剑刃乱舞期间 + 死亡印记 + 消失就绪
        -- 嫁祸兜底：无法释放嫁祸时（无焦点/未组队/开关关闭）忽略嫁祸要求
        -- 暗影步CD≥嫁祸剩余 → 直接消失  |  暗影步CD＜嫁祸剩余 → 等暗影步
        -- 嫁祸无法释放时：跳过暗影步判断，直接消失
        -- tricksCantCast 已上移到函数体前部（L3007 附近）统一定义，此处直接复用（值恒定，无重赋值）
        if LiuyueChrono.DebugLog and inCombat and sceneIsTwin then
            LiuyueChrono:DebugLog("VANISH-TWINS", "BF=%.1f DI=%.1f ToT=%.1f vanCD=%.1f ssCD=%.1f tricksCant=%s ssBlocked=%s",
                BladeFlurryDur, DIDur, ToTDur, VanishCD, ShadowstepCD, tostring(tricksCantCast), tostring(FN.IsShadowStepBlocked()))
        end
        -- 09-13 门控改用 sceneIsTwin：本块是「双子消失伏击专属逻辑」的第 4、5 处语义借用
        -- （上轮拆分 sceneIsTwin 时只改了双子专属约束块与双子潜行BF分支，漏了这里）。
        -- 同时补 not sceneHoldVanish：本块是主循环内的直接消失出口，此前不受任何场景压制
        -- 标记约束（双子眼下不置 sceneHoldVanish 所以没暴露，但一旦双子接入消失时间轴就会漏）。
        if sceneIsTwin and BladeFlurryCD > CastWindow and (DIDur > 0 or DIDur == -1)
            and (ToTDur > 0 or tricksCantCast)
            and VanishCD <= CastWindow and StealthDur <= 0
            and LiuyueChrono:GetSpecConfig("enableVanish")
            and burstAllowed and inCombat and inMeleeRange
            and not sceneHoldVanish
            and Energy >= 45 then
            local ssBlocked = FN.IsShadowStepBlocked()
            if tricksCantCast
                or (ShadowstepCD <= CastWindow and not ssBlocked)
                or ShadowstepCD >= ToTDur then
                -- 轮次标志由CD起跳计数在实际施放后自动派生
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-TWINS", "→ return Vanish")
                end
                return CloakGateVanish(ID.Vanish, CastWindow)
            end
            -- 暗影步CD < 嫁祸剩余时间：等暗影步转好
        end

        -- 战斗开始1-5秒：潜行中优先暗影步锁喉（仅在起手序列未激活时）
        -- 09-13 加 TTD>=18 门控：Boss 跑不完锁喉就别把暗影步耗在锁喉连招上
        if inBossFight and inCombat and combatTime >= 1 and combatTime <= 5 and StealthDur > 0
            and ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked()
            and GarroteDur <= 0 and TargetDeadTime >= 18
            and (openerDone or not LiuyueChrono:GetSpecConfig("enableOpener")) then
            return ID.Shadowstep
        end

        -- ==================== 菲米丝四态循环（09-14，距离驱动，弃用meleeDowntime时间窗）====================
        -- 方案A锁定：inFelmystFight由target匹配菲米丝置位（上方inMeleeRange区），真正脱战重置（_vs区）
        -- 态1 菲米丝+近战够 → 不进本块任何return，fall through 常规循环（消失/伺机/爆发/优先级链）
        -- 态2 菲米丝+DI够(近战不够) → 死亡印记续割裂（割裂>8硬门控，撑过DI 6秒引信无缝刷新）
        -- 态3a 菲米丝太远(DI也够不到) → 什么都不做，专心跑位
        -- 态3b 目标是菲米丝战斗的小怪(腐化蒸汽) → 无脑刀扇AOE
        -- 态3c 无目标 → 上方 not UnitExists(target) 已 return StartAttack 兜住
        if _vs.inFelmystFight then
            -- 块级local（块结束即释放，不占GetNextSpell函数级长期槽位）
            local targetIsFelmyst = LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.AliasIndex[CS:UnitNameCached("target") or ""] == 726
            if not targetIsFelmyst then
                -- 态3b：目标是菲米丝战斗的小怪 → 无脑刀扇（能量≥35放，否则等能量）
                if RawEnergy >= 35 then
                    return ID.FanOfKnives
                end
                return ID.StartAttack
            elseif not inMeleeRange then
                -- 菲米丝但近战够不到（飞行/爬升阶段）：DI射程25码判定（仅此时才算，省性能）
                local diInRange = (IsSpellInRange(GetSpellInfo(ID.DeathImprint), "target") == 1)
                if diInRange then
                    -- 态2：DI续割裂。CP≥5+DI转好+DI已爆炸+割裂>8 → 放DI无缝续；否则发呆跑位
                    if CP >= 5 and DeathImprintCD <= CastWindow and DIDur <= 0 and RuptureDur > 8 then
                        return ID.DeathImprint
                    end
                    return ID.StartAttack
                else
                    -- 态3a：菲米丝太远，近战和DI都够不到 → 什么都不做，专心跑位
                    return ID.StartAttack
                end
            end
            -- 态1：targetIsFelmyst 且 inMeleeRange → 落到这里不return，继续走下方常规循环
            -- 【11-01】P1地面显式伺机：消失1后伺机重置消失CD供 tl[2]=50s 消失2。用户实测伺机+消失2都不放：
            --   根因=伺机绝对兜底(L4290)在爆发块之后，P1 常被爆发/DPS 每帧返回遮挡或 BF/MoS 门控拦→伺机不放开；
            --   伺机不放开→消失CD未重置→50s 时 VanishCD 仍>0→时间轴函数首行 return nil→消失2 也不放(连锁)。
            --   故态1显式伺机(同锋鳞 MoS 结束立刻伺机模式)：消失1已用+伺机未用+就绪→立即伺机，仅潜行/影舞守卫。
            if _vs.flagFirstVanishUsed and not _vs.flagPrepUsedAfterVanish
                and LiuyueChrono:GetSpecConfig("enablePreparation")
                and PreparationCD <= CastWindow and StealthDur <= 0 and ShadowDanceDur <= 0 then
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("PREP", "菲米丝P1消失1后显式伺机 @%.1fs", combatTime)
                end
                return ID.Preparation
            end
        end

        -- ==================== 锋鳞四态循环（复用菲米丝射程驱动；P1飞空修炮台不可攻击→无态2 DI）====================
        -- 态1 锋鳞落地+近战够 → 消失1(场景时间轴~120s)爆发；MoS结束立刻伺机待发(用户要求"立刻"，绕过绝对兜底20秒门)，再fall through常规循环
        -- 态3a 锋鳞飞空(近战够不到，修炮台阶段不可攻击) → 专心跑位等落地（无DI续割裂，与菲米丝区别）
        -- 态3b 目标是锋鳞战小怪(黑暗符文哨兵/守卫/戒卫) → 无脑刀扇AOE
        if _vs.inRazorscaleFight then
            local targetIsRazorscale = LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.AliasIndex[CS:UnitNameCached("target") or ""] == 746
            if not targetIsRazorscale then
                -- 态3b：小怪 → 无脑刀扇（能量≥35放，否则等能量）
                if RawEnergy >= 35 then
                    return ID.FanOfKnives
                end
                return ID.StartAttack
            elseif not inMeleeRange then
                -- 态3a：锋鳞飞空(修炮台阶段近战够不到、不可攻击) → 专心跑位等落地
                return ID.StartAttack
            end
            -- 态1：锋鳞落地+近战够。消失2前置：MoS结束立刻伺机待发（重置消失CD，等龙翼打击dodgeCasts消失2躲击飞）
            if _vs.flagFirstVanishUsed and not _vs.flagPrepUsedAfterVanish
                and LiuyueChrono:GetSpecConfig("enablePreparation")
                and PreparationCD <= CastWindow and StealthDur <= 0 and ShadowDanceDur <= 0
                and MoSDur <= 0 and MoSDur ~= -1 and BladeFlurryDur <= 0 then
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("PREP", "锋鳞MoS结束立刻伺机 @%.1fs", combatTime)
                end
                return ID.Preparation
            end
            -- 否则fall through常规循环（消失1由场景时间轴接管，爆发/优先级链照常）
        end

        -- 爆发优先检查（基于战斗时间驱动，可在起手序列期间穿插触发）
        -- Boss战AOE也允许消失/伺机待发（小怪AOE时跳过）
        if burstAllowed and inCombat and inMeleeRange and not sceneHoldBurst and (not autoAOE or inBossFight) then

            -- DPS预估：短战斗（≤35秒）跳过伺机待发（VP路径和旧路径共享）
            -- 自我纠正：战斗已超35秒说明短战预估失效，立即解锁，防止整场屏蔽伺机待发
            local skipPrepForShortFight = false
            if LiuyueChrono:GetConfig("enableDpsPrediction") and LiuyueChrono.FightEstimator then
                local predDur = LiuyueChrono.FightEstimator:GetPredictedFightDuration()
                if predDur > 0 and predDur <= 35 and combatTime <= 35 then
                    skipPrepForShortFight = true
                end
            end

            -- === 优先级0.5：BF早期优先级（Prep后BF先于Vanish） ===
            -- opener运行期间禁止爆发块抢先触发BF，由opener的blade_flurry步骤统一处理
            -- 场景约束（延迟BF：穆鲁/加亚莱）：sceneBFOK门控，首轮BF需达到窗口条件
            -- 战敏独立分支：一律不推剑刃乱舞（即使天赋同时点了闪电反射和剑刃乱舞）
            -- 09-13 补 scenePrepBFGated（双子：Prep后第二次BF需血量≤38%）——本块注释写的
            -- 就是「Prep后BF先于Vanish」，正是该规则最该管的地方，此前却完全没接。
            if (openerDone or not LiuyueChrono:GetSpecConfig("enableOpener"))
                and (not isCombatSub)
                and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                and IsSpellKnown(ID.BladeFlurry)
                and BladeFlurryCD <= CastWindow
                and BladeFlurryDur <= 0
                and RawEnergy >= 25  -- 09-15 BF能量门槛(成本25,RawEnergy稳定口径)：等能量涨够再开,避免被刀扇打空后失败空转
                and sceneBFOK
                and (not scenePrepBFGated or HpPct <= 38)
                and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                bfLastRecommendTime = GetTime()
                -- 09-13 改用 bfMacroSeat：原硬编码 -201 绕过了雷纳塔基饰品分流（08-31 改造漏网），
                -- 装雷纳塔基时该用无饰品版 -218，否则饰品跟着 BF 一起开造成溢出
                return bfMacroSeat  -- 剑刃乱舞宏（含饰品+手套+炸弹；装雷纳塔基时无饰品）
            end

            -- === 优先级1：VanishPlanner（有计划用新的） ===
            if VP:HasActivePlan() and LiuyueChrono:GetSpecConfig("enableVanish") then
                -- TTD偏差检查
                VP:CheckTTDDrift(TargetDeadTime + combatTime, combatTime)

                -- 消失动作
                _rt.vp1.VanishCD = VanishCD; _rt.vp1.StealthDur = StealthDur
                _rt.vp1.ShadowstepCD = ShadowstepCD; _rt.vp1.Energy = Energy
                _rt.vp1.CastWindow = CastWindow; _rt.vp1.ToTDur = ToTDur
                _rt.vp1.TricksOfTradeCD = TricksOfTradeCD
                _rt.vp1.tricksEnabled = tricksEnabled
                _rt.vp1.hasValidFocus = hasValidFocus
                _rt.vp1.BladeFlurryDur = BladeFlurryDur
                -- 窗口机制委托所需字段（嫁祸/饰品同步/分支判定）
                _rt.vp1.BladeFlurryCD = BladeFlurryCD
                _rt.vp1.TargetDeadTime = TargetDeadTime
                _rt.vp1.DIDur = DIDur  -- 死印门控（消失对齐死印，吃敏锐大师+20%）
                _rt.vp1.TrinketDur = TrinketDur
                _rt.vp1.minTrinketCD = minTrinketCD
                _rt.vp1.hasTrinket = hasMonitoredTrinket
                _rt.vp1.sceneTocNoShadowStep = sceneTocNoShadowStep
                _rt.vp1.PreparationCD = PreparationCD; _rt.vp1.ID = ID
                _rt.vp1.flagFirstVanishUsed = _vs.flagFirstVanishUsed
                _rt.vp1.sceneHoldPreparation = sceneHoldPreparation
                _rt.vp1.sceneHoldVanish = (sceneHoldVanish or vanishHoldRule)
                _rt.vp1.sceneVanishTL = sceneVanishTL
                -- 【10-22】锁喉在场感知级联 + 纳鲁薄片对齐所需字段
                _rt.vp1.GarroteDur = GarroteDur
                _rt.vp1.CP = CP
                _rt.vp1.autoAOE = autoAOE
                _rt.vp1.naruEquipped = (naruAge ~= nil)
                _rt.vp1.naruRem = naruRem
                _rt.vp1.naruStacks = naruStacks
                local planAction = VP:GetCurrentAction(combatTime, _rt.vp1)
                if planAction then
                    -- 轮次标志由CD起跳计数在实际施放后自动派生，无需同步
                    return CloakGateVanish(planAction, CastWindow)
                end

                -- 伺机待发动作（DPS预估≤35秒时跳过，不值得）
                if not skipPrepForShortFight then
                _rt.vp2.PreparationCD = PreparationCD; _rt.vp2.CastWindow = CastWindow
                _rt.vp2.ShadowDanceDur = ShadowDanceDur; _rt.vp2.StealthDur = StealthDur
                _rt.vp2.SnDDur = SnDDur; _rt.vp2.flagFirstVanishUsed = _vs.flagFirstVanishUsed
                _rt.vp2.flagPrepUsedAfterVanish = _vs.flagPrepUsedAfterVanish
                _rt.vp2.sceneHoldPreparation = sceneHoldPreparation
                _rt.vp2.MoSDur = MoSDur                 -- 敏锐大师门控：连招进行中不伺机
                _rt.vp2.GarroteDur = GarroteDur         -- 锁喉DOT门控：连招刚打完不伺机
                local planPrep = VP:GetPrepAction(combatTime, _rt.vp2)
                if planPrep and BladeFlurryDur <= 0 then   -- 需求1：剑刃乱舞激活期禁伺机待发
                    return ID.Preparation
                end
                end -- skipPrepForShortFight
            end

            -- === 优先级2：降级到旧系统（仅 VP 无计划时才运行） ===
            local useFallback = not manualTime or manualTime <= 0 or CS:UnitNameCached("target") ~= manualTarget
            if not useFallback and not VP:HasActivePlan()
                and LiuyueChrono:GetSpecConfig("enableVanish") then
                -- TTL模式：档位系统驱动消失
                local has45s = CS:Has45sTrinket()
                if inBossFight then
                    local vanishSpell = FN.GetVanishBurstSpell({
                        ID = ID,
                        combatTime = combatTime,
                        currentTier = currentTier or 5,
                        VanishCD = VanishCD,
                        StealthDur = StealthDur,
                        ShadowstepCD = ShadowstepCD,
                        PremeditationCD = PremeditationCD,
                        PreparationCD = PreparationCD,
                        TrinketDur = TrinketDur,
                        TrinketCD = CS:GetMinTrinketCD(),
                        ToTDur = ToTDur,
                        TricksOfTradeCD = TricksOfTradeCD,
                        tricksEnabled = tricksEnabled,
                        hasValidFocus = hasValidFocus,
                        CastWindow = CastWindow,
                        Energy = Energy,
                        CP = CP,
                        HpPct = HpPct,
                        TargetDeadTime = TargetDeadTime,
                        has45sTrinket = has45s,
                        autoAOE = autoAOE,
                        targetName = UnitName("target"),
                        MoSDur = MoSDur,
                        DIDur = DIDur,
                        BladeFlurryDur = BladeFlurryDur,
                        GarroteDur = GarroteDur,   -- 【10-22】锁喉在场感知级联用
                        autoAOE = autoAOE,
                        BladeFlurryCD = BladeFlurryCD,   -- 09-13 补传：ShouldUseAmbush 判乱舞期要用，此前漏传致其恒为 nil
                        sceneHoldVanish = (sceneHoldVanish or vanishHoldRule),
                        sceneVanishTL = sceneVanishTL,
                        sceneTocP3 = sceneTocP3,
                        sceneTocNoShadowStep = sceneTocNoShadowStep,
                    })
                    if vanishSpell then
                        return vanishSpell
                    end
                end
            end
            -- 伺机待发（仅 VP 无计划时才走旧逻辑）
            -- 场景Boss（双子/老虎）：按场景专属逻辑开
            -- 其他Boss：固定38%血量开（简单粗暴，后续细化）
            local prepAllowed = false
            -- DPS预估≤35秒时跳过伺机待发（短战斗不值得）
            -- 开关门控：此旧逻辑路径漏查 enablePreparation（VP路径在 GetPrepAction 内已门控，此处补齐）
            if not skipPrepForShortFight and LiuyueChrono:GetSpecConfig("enablePreparation") then
            if not VP:HasActivePlan() and sceneSkipOpenerTricks then
                -- 双子：38%血量门控
                if HpPct <= 38 then
                    prepAllowed = _vs.flagFirstVanishUsed
                        and PreparationCD <= CastWindow
                        and ShadowDanceDur <= 0
                        and StealthDur <= 0
                        and SnDDur > 0
                        and MoSDur <= 0 and MoSDur ~= -1   -- 敏锐大师在身=消失连招进行中，不伺机
                end
            elseif not sceneHoldPreparation then
                -- 其他Boss（暗影之舞/剑刃乱舞/通用）：固定38%血量开
                if HpPct <= 38 then
                    prepAllowed = _vs.flagFirstVanishUsed
                        and PreparationCD <= CastWindow
                        and ShadowDanceDur <= 0
                        and StealthDur <= 0
                        and SnDDur > 0
                        and MoSDur <= 0 and MoSDur ~= -1   -- 敏锐大师在身=消失连招进行中，不伺机
                end
            end
            if prepAllowed and BladeFlurryDur <= 0 then   -- 需求1：剑刃乱舞激活期禁伺机待发
                return ID.Preparation
            end
            end -- skipPrepForShortFight
        end
        
        -- 伺机待发绝对兜底（简化规则）：消失释放20秒后即开
        -- 用消失CD反推时间：消失CD=120秒，剩余≤100 ⇔ 已释放≥20秒（比计时器稳，不怕/reload/状态重置，天然兼容手动施放）
        -- 若消失CD被调整，同步调整阈值 = 消失CD - 20
        -- 不依赖_vs.flagFirstVanishUsed/burstAllowed/血量门槛：VanishCD在转=消失已释放过
        -- _vs.flagPrepUsedAfterVanish由CD派生：按漏未施放时标志保持false，每帧重试直到真正开出
        if not _vs.flagPrepUsedAfterVanish
            and LiuyueChrono:GetSpecConfig("enablePreparation")
            and inCombat and not sceneHoldBurst
            and VanishCD > CastWindow and VanishCD <= 100
            and PreparationCD <= CastWindow
            and ShadowDanceDur <= 0 and StealthDur <= 0
            and MoSDur <= 0 and MoSDur ~= -1   -- 敏锐大师在身=消失连招进行中，不伺机
            and BladeFlurryDur <= 0            -- 需求1：剑刃乱舞激活期禁伺机待发
            and not sceneHoldPreparation then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("PREP", "绝对兜底 @%.0fs vanCD=%.1f", combatTime, VanishCD)
            end
            return ID.Preparation
        end

        -- 双子场景：Preparation后必须先开剑刃乱舞再消失（BF CD好了但buff没激活 → 先开BF）
        -- 战敏独立分支：一律不推剑刃乱舞
        -- 09-13 补 scenePrepBFGated：本块就是双子「Prep 后先 BF」的执行点，却没接双子自己的
        -- 「伺机待发后第二次BF需Boss血量≤38%」规则（该规则此前只在规则6一处生效）。
        -- Prep 未用时 scenePrepBFGated 为假，第一次 BF 不受血量限制，语义正好。
        -- 同时把硬编码 -201 换成 bfMacroSeat，接回雷纳塔基饰品分流。
        if sceneIsTwin and StealthDur > 0 and BladeFlurryDur <= 0 and not isCombatSub
            and BladeFlurryCD <= CastWindow and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and IsSpellKnown(ID.BladeFlurry)
            and (not scenePrepBFGated or HpPct <= 38)
            and RawEnergy >= 25  -- 09-15 BF能量门槛(成本25,RawEnergy稳定口径)：能量不足不开,避免潜行内BF失败空转污染共享的3秒闩定
            and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
            bfLastRecommendTime = GetTime()
            return bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品）
        end

        -- 消失连招统一兜底（Q1修复 2026-10-30）：潜行中 + 消失CD中 → 恒推荐伏击/锁喉连招宏，直接 return
        -- 【关键·去 VP:HasActivePlan() 门控】原实现 VP 有计划时让位给爆发块内 VP 阶段A(见上 L4139)，
        --   但阶段A所在爆发块受 inCombat/burstAllowed/sceneHoldBurst 门控——消失清仇恨「短暂脱战」
        --   (本文件 L2528 已认此场景) 或场景压制时整块跳过 → 阶段A永不运行 → 潜行连招漏到常规循环
        --   → 刺骨提前破潜 / 炸弹·茶·药穿插（用户反馈「消失打了个刺骨/扔了个炸弹」的根因）。
        --   本块位置在 炸弹(L4972)/药水/菊花茶(L5329) 之前且用 return 直接返回，雷纳塔基(L3990)已加
        --   StealthDur<=0 潜行守卫；放宽门控后本块即成为消失连招的唯一前置兜底：连贯、绝不穿插无关
        --   技能、宏体(-206/-207/-212/伏击/级联)自带能量等待，留够能量再破潜，慢帧也不空转破潜。
        --   连招判据(useAmbush=ShouldUseAmbush同口径 + StealthComboCascade)与 VP 阶段A、下方
        --   StealthComboFallback 完全同款，放宽后行为等价，安全。
        -- VanishCD > CastWindow 确保只有消失后的潜行才触发（战前潜行VanishCD=0不会误触发）
        -- 起手阶段消失后也由此兜底，避免落入起手序列返回StartAttack
        if LiuyueChrono.DebugLog and StealthDur > 0 then
            LiuyueChrono:DebugLog("VANISH-COMBO", "Stealth=%.1f vanCD=%.1f ssCD=%.1f energy=%d useAmbush=%s inMelee=%s hasPlan=%s",
                StealthDur, VanishCD, ShadowstepCD, Energy, tostring(BladeFlurryCD > CastWindow), tostring(inMeleeRange), tostring(VP:HasActivePlan()))
        end
        if StealthDur > 0 and VanishCD > CastWindow and inMeleeRange then
            -- 09-13：与消失窗口两条路径统一口径。原 TTD 门控只写在下方「暗影步不可用」的
            -- 降级分支里，暗影步可用的主分支直接短路 return 锁喉宏 → Boss 快死仍打锁喉。
            -- 主循环内这几个量都是 local，直接内联判据而不构造 params 表（省一次 GC 分配）。
            -- (HpPct<=35 and TTD<=20) 是 TTD<=20 的真子集，已合并删除。
            local useAmbush = (BladeFlurryCD > CastWindow or TargetDeadTime <= 20
                or currentTier == 0 or currentTier == 0.5)
                -- 09-13 两条一票否决，与 ShouldUseAmbush 同口径：主手非匕首（伏击要匕首）、
                -- 不背刺名单 Boss（本服锁喉 1284409 不查朝向，标准伏击 48691 查）。
                -- NoBackList 原写在 or 链里（方向反了），详见 ShouldUseAmbush 的历史坑注释。
                and APL:IsMainHandDagger()
                and not NoBackList[CS:UnitNameCached("target") or ""]
                -- 2026-10：奥杜尔+剑刃乱舞天赋 → 消失后一律锁喉（与 ShouldUseAmbush ④ 同口径，心脏期例外）
                and not FN.UlduarBFGarroteOnly()
            -- 【10-22】锁喉已新鲜在场 → 级联推进（伏击→刺骨破潜→刀扇），不再原地刷新锁喉（治消失后发呆）
            if not useAmbush and GarroteDur > 2 then
                local casc = FN.StealthComboCascade({
                    ID = ID, Energy = Energy, CP = CP, GarroteDur = GarroteDur,
                    ShadowstepCD = ShadowstepCD, CastWindow = CastWindow,
                    autoAOE = autoAOE, sceneTocNoShadowStep = sceneTocNoShadowStep,
                    BladeFlurryCD = BladeFlurryCD, TargetDeadTime = TargetDeadTime,
                    currentTier = currentTier, targetName = UnitName("target"),
                })
                if casc then
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("VANISH-COMBO", "→ 级联 %d (锁喉在场%.1fs CP=%d E=%d)", casc, GarroteDur, CP, Energy)
                    end
                    return casc
                end
            end
            -- TOC1 P3无踉跄晕眩时禁暗影步，降级裸锁喉/伏击
            if ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked() and not sceneTocNoShadowStep then
                local ret = useAmbush and -212 or -206
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("VANISH-COMBO", "→ return %d (shadowstep)", ret)
                end
                return ret  -- 暗影步伏击宏 / 暗影步锁喉宏
            end
            -- 暗影步CD中或黑名单：推荐锁喉宏/伏击（宏内自动序列会等能量恢复）
            _locks.tricks, _locks.shadowStep, _locks.vanish, _locks.premeditation = false, false, false, false
            -- 判据已全部并入 useAmbush，不再在 else 里重复列举一遍
            local ret = useAmbush and ID.Ambush or -207
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("VANISH-COMBO", "→ return %d (combo macro, energy=%d)", ret, Energy)
            end
            return ret
        end
        
        -- 【10-22】潜行连招兜底席位统一收口（参照 cankao 索菲亚顶层无条件伏击兜底 /
        -- Hekili simc stealth 列表「条件锁喉+无条件伏击兜底」）：消失后的潜行必须恒有可按技能。
        -- useAmbush 判据与上方「消失连招兜底」块完全同口径，两处漏点（5星驻留 / 主循环漏出
        -- StartAttack 死键）共用本闭包，避免判据第三处漂移（ShouldUseAmbush 收敛的同款治理）。
        local function StealthComboFallback()
            local useAmbush = (BladeFlurryCD > CastWindow or TargetDeadTime <= 20
                or currentTier == 0 or currentTier == 0.5)
                and APL:IsMainHandDagger()
                and not NoBackList[CS:UnitNameCached("target") or ""]
                and not FN.UlduarBFGarroteOnly()
            -- 【10-22】锁喉已新鲜在场 → 级联推进（与上方兜底块同款，治消失后发呆）
            if not useAmbush and GarroteDur > 2 then
                local casc = FN.StealthComboCascade({
                    ID = ID, Energy = Energy, CP = CP, GarroteDur = GarroteDur,
                    ShadowstepCD = ShadowstepCD, CastWindow = CastWindow,
                    autoAOE = autoAOE, sceneTocNoShadowStep = sceneTocNoShadowStep,
                    BladeFlurryCD = BladeFlurryCD, TargetDeadTime = TargetDeadTime,
                    currentTier = currentTier, targetName = UnitName("target"),
                })
                if casc then return casc end
            end
            if ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked() and not sceneTocNoShadowStep then
                return useAmbush and -212 or -206   -- 暗影步伏击宏 / 暗影步锁喉宏
            end
            return useAmbush and ID.Ambush or -207   -- 伏击宏(预谋+伏击) / 锁喉宏(预谋+锁喉)
        end

        -- 消失连招驻留：潜行中+消失CD中+5星 → 绝不落入主循环
        -- 防止5星刺骨/死印破潜行，导致暗影步锁喉/伏击连招永久作废
        -- 触发场景：VP阶段A等能量返回nil / 兜底因inMeleeRange短暂false漏出
        -- CP<5不驻留：主循环潜行分支只推荐暗影步/伏击，不破潜行
        -- 【10-22】原实现 return nil（按兵不动等连招）正是「消失后不接技能」主因之一：
        -- VP有计划时上方L3977兜底让位给阶段A，但阶段A在爆发块内被 inCombat/burstAllowed 门控——
        -- 消失清仇恨脱战/场景压制时爆发块整块跳过 → 阶段A永不运行 → 本帧nil空转到潜行结束。
        -- 改为直接推潜行连招宏（宏体只有预谋/暗影步/锁喉/伏击，无终结技，防破潜原意不变）
        if StealthDur > 0 and VanishCD > CastWindow and CP >= 5 then
            local ret = StealthComboFallback()
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("VANISH-COMBO", "HOLD→%d: 5星潜行改推连招兜底（防刺骨破潜，拒绝空转）", ret)
            end
            return ret
        end

        -- 切割buff检测到且Boss无星，清除起手切割标志（解除主循环切割兜底抑制）
        -- Boss还有星时保留标志：snd步骤正在重新推切割消耗星，防卡死超时依赖此标志不被每帧清除
        if SnDDur > 0 and CP <= 0 then
            openerSndDone = false
        end

        -- 兜底：潜行中被拉进战斗（队友提前开怪，非消失）→ 跳过起手序列
        -- VanishCD<=CastWindow 排除消失连招（消失是主动技能，不是被动拉进战斗）
        -- 例外：序列已到暗影步/锁喉步骤时不跳过——团队开怪瞬间战斗状态传播全团，
        -- 此时盗贼往往已暗影步贴脸等锁喉，旧条件无差别终止起手→暗影步后不再推
        -- 锁喉、落空到StartAttack发呆（这两步本就兼容战斗中释放）
        -- 战敏整体豁免：新序列每一步（嫁祸/预谋伏击/切割/出血/破甲/暗影之舞/舞内暗影步锁喉）
        -- 在战斗中都成立、潜行也没被破，被队友提前开怪没有任何理由丢弃整条起手
        if LiuyueChrono.subtletyVariant ~= "combat"
            and inBossFight and inCombat and StealthDur > 0 and VanishCD <= CastWindow then
            local _abSeq = FN.GetOpenerSequence(LiuyueChrono:GetSpecConfig("enableBladeFlurry"), openerTree, openerTier or 0)
            local _abStep = _abSeq and _abSeq[openerPhase + 1]
            -- 【10-24】已手动起手就不跳过：手动暗影步锁喉后 openerPhase 常卡在 tricks=0
            -- （tricks 步在嫁祸就绪时 return -208 不推进），_abStep 被误判成 tricks→整条起手
            -- 被跳过→无暗影之舞→无敏锐大师(MoS)。锁喉已挂(GarroteDur>0/-1)或暗影步已交(CD中)
            -- 即视为「玩家已手动起手」，此时绝不跳过，让序列继续推进到暗影之舞补出 MoS。
            local stealthOpenerStarted = (GarroteDur > 0 or GarroteDur == -1) or ShadowstepCD > CastWindow
            if _abStep ~= "shadowstep" and _abStep ~= "garrote" and not stealthOpenerStarted then
                if not openerDone and LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("OPENER", "Skip opener: pulled into combat while stealth (step=%s)", tostring(_abStep))
                end
                openerDone = true
            end
        end

        -- 起手序列检测（自动检测档位，12秒超时兆底）
        -- 仅在战斗中或潜行中（准备起手）运行，脱战且非潜行时交给常规循环
        local enableOpener = LiuyueChrono:GetSpecConfig("enableOpener")
        if inBossFight and not openerDone and (inCombat or StealthDur > 0) then
            -- 未勾选起手循环时，强制按0星起手执行
            if not enableOpener and not openerTier then
                openerTier = 0
            end
            -- 进战首帧按潜行状态快照定型起手树（防潜行中途掉落后反复翻转）
            if inCombat and not openerTreeLocked then
                openerTree = (StealthDur > 0) and "stealth" or "direct"
                openerTreeLocked = true
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("OPENER", "tree locked: %s (Stealth=%.1f)", tostring(openerTree), StealthDur)
                end
            end
            -- 战敏例外：起手链条更长（进场预谋伏击只给4星要补一发出血，且伏击比锁喉贵15能量），
            -- 暗影之舞常落在12秒之后。舞一旦激活就不再受12秒约束，改由 dance_entry 自己的
            -- 三条退出（锁喉挂上/舞未激活/舞剩余不足3秒）收尾，否则舞内第一步会被超时砍掉。
            local openerTimedOut = combatTime > 12
                and not (LiuyueChrono.subtletyVariant == "combat" and ShadowDanceDur > 0)
            if openerTimedOut then
                -- 超时强制终止起手
                openerDone = true
                openerTier = nil
                openerTreeLocked = false
            else
            _rt.opener.CP = CP; _rt.opener.SnDDur = SnDDur
            _rt.opener.RuptureDur = RuptureDur; _rt.opener.GarroteDur = GarroteDur
            _rt.opener.ShadowDanceDur = ShadowDanceDur
            _rt.opener.ShadowstepCD = ShadowstepCD
            _rt.opener.PremeditationCD = PremeditationCD
            _rt.opener.ShadowDanceCD = ShadowDanceCD
            _rt.opener.TricksOfTradeCD = TricksOfTradeCD
            _rt.opener.CastWindow = CastWindow
            _rt.opener.tricksReady = tricksReady
            _rt.opener.tricksBaseReady = tricksBaseReady
            _rt.opener.tricksHold = tricksHold
            _rt.opener.inBossFight = inBossFight
            _rt.opener.EADur = EADur; _rt.opener.StealthDur = StealthDur
            _rt.opener.RedirectCount = RedirectCount
            _rt.opener.DeathImprintCD = DeathImprintCD
            _rt.opener.shadowDanceAllowed = shadowDanceAllowed
            _rt.opener.inCombat = inCombat
            _rt.opener.sceneSkipOpenerTricks = sceneSkipOpenerTricks
            _rt.opener.sceneSkipOpenerBF = sceneSkipOpenerBF or not karaBFOK
            _rt.opener.ToTDur = ToTDur
            _rt.opener.hasValidFocus = hasValidFocus
            _rt.opener.inGroup = APL:IsInGroup()
            _rt.opener.BladeFlurryDur = BladeFlurryDur
            _rt.opener.BladeFlurryCD = BladeFlurryCD
            _rt.opener.burstAllowed = burstAllowed
            _rt.opener.Energy = Energy
            _rt.opener.enableBladeFlurry = LiuyueChrono:GetSpecConfig("enableBladeFlurry")
            _rt.opener.inMeleeRange = inMeleeRange  -- 暗影步贴脸守卫：已在近战范围内跳过
            _rt.opener.TargetDeadTime = TargetDeadTime  -- 09-13 补传：garrote 步骤的 TTD>=18 门控要用
            local openerSpell = FN.GetOpenerSpell(_rt.opener, ID)
            if openerSpell then
                -- 09-13 主手非匕首降级：起手序列在此直接 return，不走文件末尾的后处理，
                -- 所以 build5 步骤的裸伏击（潜行/暗舞中攒第 5 星）必须就地兜住。
                -- 剑刃乱舞敏锐贼走战斗系天赋，主手常用剑/拳套，而伏击要求主手匕首
                -- → 起手会卡在第 5 星那一步反复推一个打不出的技能。
                -- build5 不在潜行/暗舞时本就 return ID.Hemorrhage（出血不要求匕首），无需动。
                if openerSpell == ID.Ambush and (not APL:IsMainHandDagger()
                    or NoBackList[CS:UnitNameCached("target") or ""]) then
                    openerSpell = ID.Garrote
                end
                return openerSpell
            end
            -- 本帧刚把起手判定为结束（舞激活/舞内锁喉挂上/舞将到期放弃）→ 跳过下方等待托底，
            -- 直接落到主循环。否则托底会在舞中推一发自动攻击（席位6603），白丢一个GCD；
            -- 战敏舞内第一步结束时舞还剩大半，这一帧的损失比旧设计明显。
            if not openerDone then
            -- 起手步骤等待中（攒星/CD），保持输出
            if StealthDur > 0 or ShadowDanceDur > 0 then
                -- 潜行/暗舞中：仅build5步骤打伏击攒星，其他步骤不破潜行
                local curSequence = FN.GetOpenerSequence(LiuyueChrono:GetSpecConfig("enableBladeFlurry"), openerTree, openerTier)
                local curStepName = curSequence and curSequence[openerPhase + 1]
                if curStepName == "build5" then
                    return ID.Ambush
                end
                -- garrote步骤推进帧：直接补锁喉宏，杜绝推进间隙掉到StartAttack
                -- （潜行中按攻击没反应，体感就是"暗影步后发呆不锁喉"）
                -- 09-13 同步加 TTD>=18 门控，与 GetOpenerSpell 的 garrote 步骤保持同一口径
                if curStepName == "garrote" and GarroteDur <= 0 and TargetDeadTime >= 18 then
                    return -207
                end
                -- tricks/shadowstep等步骤：保持潜行等待（暗影步守卫命中后的推进间隙也由此托底）
                return ID.StartAttack
            end
            -- 非潜行状态下的build5步骤：锁喉已破潜行，伏击无法施放 → 用出血攒星
            local curSequence2 = FN.GetOpenerSequence(LiuyueChrono:GetSpecConfig("enableBladeFlurry"), openerTree, openerTier)
            local curStepName2 = curSequence2 and curSequence2[openerPhase + 1]
            if curStepName2 == "build5" then
                if Energy >= 40 then
                    return ID.Hemorrhage
                end
                return ID.StartAttack
            end
            -- 非潜行状态下的snd步骤：5星后应推荐切割（不受openerSndDone限制，防止标志残留导致卡StartAttack）
            if curStepName2 == "snd" and SnDDur <= 0 and CP >= 1 then
                return ID.SliceAndDice
            end
            -- 起手切割刚释放，等待buff检测：忽略HaT回星，只攒星不推切割
            if openerSndDone and SnDDur <= 0 then
                if CP < 5 and Energy >= 40 then
                    return ID.Hemorrhage
                end
                return ID.StartAttack  -- 满星/能量不足：等待buff检测
            end
            if CP < 5 and Energy >= 40 then
                return ID.Hemorrhage
            end
            -- 5星或其他情况：落入主循环处理终结技
            end
            end -- not openerDone：本帧刚结束起手时不走等待托底
        end

        -- 暗影步施放检测：CD从就绪→不就绪说明玩家施放了暗影步
        if _vs.shadowStepWasReady and ShadowstepCD > CastWindow then
            _vs.shadowStepUsedLock = true
        end
        _vs.shadowStepWasReady = (ShadowstepCD <= CastWindow)
        -- CP获取检测（用于HaT活性判定和出血锁超时）
        if CP > _vs.lastCP then
            _vs.lastCPGainTime = combatTime
        end
        _vs.lastCP = CP

        -- 出血锁超时：1.25秒未获得星，认为无队友暴击，解锁
        if _vs.shadowStepUsedLock and (combatTime - _vs.lastCPGainTime) > 1.25 then
            _vs.shadowStepUsedLock = false
        end
        -- 储能阶段：暗舞CD≤10秒或已就绪，原则性停手攒能到开舞门槛（85/70）
        -- 仅在允许自动爆发暗影之舞时触发；斩杀阶段不储能（战敏无斩杀特例，一律储能）；
        -- 起手期（战斗开始15秒内）不储能：起手舞能开就开，不留能量
        -- 【10-22】例外：开场舞已放(_vs.openerDanceFired)后，木桩脱战重开把combatTime清回头15秒的「假opener窗」仍要储能，
        --   否则会重现「舞CD好前不留能量、CD好了从无能量门快捷通道低开」——故 combatTime>15 放宽为「>15 或 开场舞已放」。
        local inEnergySave = shadowDanceAllowed and (isCombatSub or HpPct > 35)
            and ShadowDanceDur <= 0 and (combatTime > 15 or _vs.openerDanceFired)
            and (
                -- 暗舞CD中（≤10秒）：提前储能，转好瞬间能量已在高位
                (ShadowDanceCD > CastWindow and ShadowDanceCD <= 10
                    and TargetDeadTime >= ShadowDanceCD)
                -- 暗舞已就绪但未释放（能量不够/等嫁祸/等其他条件）：一律储能
                or (ShadowDanceCD <= CastWindow and IsSpellKnown(ID.ShadowDance))
            )
        for i = 1, 1 do
            -- 0. 自动保命（最高优先级，保命优先于打断）
            if LiuyueChrono:GetSpecConfig("autoDefense") and inCombat then
                local playerHp = APL:GetHPPercent("player")
                -- 祖尔金旋风斩 → 无条件开闪避（读条/引导/挂buff三口径侦测；旋风斩高伤窗口不等血量门槛）
                if CS:UnitNameCached("target") == "祖尔金" and CS:TargetHasNamedSpell("旋风斩")
                    and EvasionCD <= CastWindow
                    and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                    LiuyueChrono:DebugLog("DEF", "祖尔金旋风斩 → 推荐闪避")
                    NextSpellID = ID.Evasion
                    break
                end
                -- 2秒内被近战打了2次以上 + 自身血量<60% → 开闪避（闪避buff未激活时）
                -- 双门槛防止偶尔挨一下就交掉5分钟CD
                if (GetTime() - prevPhysicalHitTime) <= 2
                    and playerHp > 0 and playerHp < 60
                    and EvasionCD <= CastWindow
                    and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                    LiuyueChrono:DebugLog("DEF", "持续挨打+血量%.0f%% → 推荐闪避", playerHp)
                    NextSpellID = ID.Evasion
                    break
                end
                -- 自身血量<25% → 对目标打佯攻降仇恨（需近战距离+20能量）
                if playerHp > 0 and playerHp < 25
                    and FeintCD <= CastWindow
                    and RawEnergy >= 20 and inMeleeRange then
                    LiuyueChrono:DebugLog("DEF", "血量%.0f%% → 推荐佯攻", playerHp)
                    NextSpellID = ID.Feint
                    break
                end
            end

            -- 0. 自动打断（最高优先级）
            if LiuyueChrono:GetSpecConfig("autoKick") and inCombat then
                -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（维扎克斯灼热烈焰仍按轮次；不换当前目标）
                if RawEnergy >= 25 and KickCD <= CastWindow then
                    local otSeat = APL:GetOffTargetKickSeat(inBossFight)
                    if otSeat then
                        LiuyueChrono:DebugLog("KICK", "→ 推荐脚踢(离目标 seat=%s)", tostring(otSeat))
                        NextSpellID = otSeat
                        break
                    end
                end
                -- 3.3.5：UnitCastingInfo返回8个值（notInterruptible第8位）
                --        UnitChannelInfo返回7个值（notInterruptible第7位，无castID）
                local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
                if not casting then
                    casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
                end

                -- 增强诊断日志（每秒最多1条）：记录施法名、是否可打断、白名单匹配、能量、脚踢CD
                if casting and (GetTime() - _vs.lastKickDiagTime) >= 1 then
                    _vs.lastKickDiagTime = GetTime()
                    local inList = APL.KICK_WHITELIST[casting]
                    LiuyueChrono:DebugLog("KICK", "施法[%s] NI=%s 白名单=%s E=%d KickCD=%.1f W=%.1f boss=%s",
                        tostring(casting), tostring(notInterruptible), tostring(inList),
                        RawEnergy, KickCD, CastWindow, tostring(inBossFight))
                end

                -- 当前目标可打断 → 脚踢
                if casting and (not notInterruptible)
                    and RawEnergy >= 25 and KickCD <= CastWindow then
                    -- Boss战只打断白名单法术，非Boss战打断所有可打断施法（维扎克斯灼热烈焰按打断号轮流）
                    if APL:ShouldKick(casting, inBossFight) then
                        LiuyueChrono:DebugLog("KICK", "→ 推荐脚踢")
                        NextSpellID = ID.Kick
                        break
                    end
                end
            end

            -- （已移除 ruptureReserveLock：DI就绪即打，无需额外锁定机制）

            -- 全局能量溢出保护（最高优先级，覆盖所有储能/池化逻辑）
            -- 原则：只用出血泄能，5星终结技由正常优先级链处理
            -- 训练假人不泄能（能量永远不够用）；isDummy 已在函数体前部统一计算（含“木桩”译名）
            local maxEnergy = UnitPowerMax("player", 3)

            -- 门槛不含DIDur：DI debuff不在身（多数时间）时旧条件恒假→保护整段失效，
            -- 满能落空到StartAttack；diReady时的等星泄能由下方waitingForDI块单独兜
            if not isDummy and RawEnergy >= maxEnergy - 5
                and RuptureDur > 8 and SnDDur > 8
                and ShadowDanceDur <= 0 and CP < 5 then
                NextSpellID = autoAOE and ID.FanOfKnives or ID.Hemorrhage  -- AOE用刀扇泄能
                break
            end

            -- 斩杀阶段强制泄能：HpPct≤35% + 能量≥60 + CP<5 → 强制出血
            -- 解决斩杀阶段能量卡在60-90不泄能的问题
            -- 战敏无斩杀阶段特例：斩杀期与非斩杀期同规则，本块整段跳过
            if not isCombatSub and not isDummy and HpPct <= 35 and Energy >= 60
                and CP < 5 and ShadowDanceDur <= 0 then
                NextSpellID = ID.Hemorrhage
                break
            end

            -- 优先级链（AOE和单体通用）:
            -- 割裂断 > 切割TTL动态 > DI > 切割 > 割裂 > 刺骨
            -- 割裂始终5星维护（AOE也不断）——仅Boss战；小怪不维持割裂、5星直接刺骨（2026-10-21）
            -- DI≤8s不打用刺骨代替
            -- 切割按Boss剩余时间动态调整星数：≤14=1星 ≤18=2星 ≤23=3星 ≤27=4星 >27s=5星

            -- 切割TTL动态最低星数（09-13 已上移到外层 sndEarlyCP 统一计算）：
            -- 三个消费点（下方兜底刷新、优先级2切割、舞内切割储备模式）全部读外层 sndEarlyCP，
            -- 此处不再重复定义 local sndMinCP——一是避免与外层同名遮蔽（09-12 踩过的坑），
            -- 二是杜绝两份档位逻辑各自漂移。档位口径见外层定义处注释。
            -- （旧代码在此算了一遍 sndMinCP 却无人消费，成了死表，导致 Boss 快死仍要求满5星）

            -- 【11-04 常规期嫁祸档】之前常规期完全不推嫁祸（只在起手/爆发窗口），
            --   导致 20 秒 CD 的嫁祸整段空转，用户实测「嫁祸用的太少」。
            --   规则：就绪即放；印记不在时最多等 3 秒（攒 5 星打死亡印记）；临死不等。
            local _totDurNow = CS:GetBuff("player", ID.TricksOfTrade, "HELPFUL|PLAYER")
            if _totDurNow == nil then _totDurNow = 0 end
            local _totCDNow = CS:GetSpellCD(ID.TricksOfTrade) or 999
            local _danceDurNow = ShadowDanceDur or 0
            local _stealthNow = StealthDur or 0
            if LiuyueChrono:GetSpecConfig("autoTricksTrade") ~= false and _totDurNow <= 0
                and _totCDNow <= CastWindow and _danceDurNow <= 0 and _stealthNow <= 0
                and APL:HasTricksTarget() then
                local markUp = (DIDur ~= nil) and (DIDur > 0 or DIDur == -1) or false
                local toTDump = ((TargetDeadTime or 999) <= 15) or ((HpPct or 100) > 0 and (HpPct or 100) < 15)
                if markUp or toTDump then
                    LiuyueChrono._totWaitStart = nil
                    NextSpellID = -208
                    break
                else
                    if not LiuyueChrono._totWaitStart then LiuyueChrono._totWaitStart = GetTime() end
                    if (GetTime() - LiuyueChrono._totWaitStart) >= 3 then
                        LiuyueChrono._totWaitStart = nil
                        NextSpellID = -208
                        break
                    end
                end
            else
                LiuyueChrono._totWaitStart = nil
            end

            -- 【割裂保护死印块 10-22】割裂临断(<=10s)+5星+死印就绪 → 死印先行，穿透下方切割兜底与切割激活锁。
            --   用户定案(10-22)：保「割裂不断」优先于保「切割不断」——死印一cast割裂即刷新到满16s
            --   (实测 L1387 rup=9.5 →cast死印→ L1406 rup=16.3)；切割断档只少个buff、随后补即可。
            --   为何不能放行下方切割兜底：毒敏 sndRefreshThresh=1，切割<=1s且5星时兜底(L4577)抢先break补切割(5星清零)，
            --   死印要重新攒满5星(~4-5s)才放得出，割裂在此期间被拖低(实测 L3684 rup=8.2补切割后一路跌到4.7才补上死印)。
            --   阈值取10(非用户口述的8)：16-10=6s正好≈死印CD，割裂降到10s时死印恰好转好可续；且能兜住 rup=8.2 这类
            --   「略高于8」的帧(阈值8会漏网→割裂跌到4.7，虽未断但已危险)。如需更保守可回调到8。
            --   仅割裂在身(>0)才续：已断交下方「割裂断」块直接补割裂(死印无法重施加已掉的割裂)；剑舞敏不参与(同L4623)；舞中交舞内逻辑。
            if CP >= 5 and DeathImprintCD <= CastWindow and ShadowDanceDur <= 0
                and RuptureDur > 0 and RuptureDur <= 10 and TargetDeadTime >= 8
                and not isBladeSub then
                NextSpellID = ID.DeathImprint
                break
            end

            -- 切割兜底（断了立即补，优先级高于割裂）
            -- 星数要求走外层 sndEarlyCP：断档后有星就补（CP>=1）；提前补（未断档）长战须满5星，
            -- Boss战 TTD<=27秒 则按 TTL 档位取最低星数（09-13，避免快死时浪费星）
            local sndNeedsFallback = false
            if ShadowDanceDur <= 0 and TargetDeadTime >= 5 then
                if SnDDur <= sndRefreshThresh and CP >= sndEarlyCP then
                    sndNeedsFallback = true
                end
            end
            if sndNeedsFallback then
                NextSpellID = ID.SliceAndDice
                sndFallbackTimer = nil
                break
            end

            -- 割裂断了（5星立即补，BOSS存活≥8秒，优先级次于切割）
            -- XT-002心脏期(xtHeartPhase)不打割裂：心脏极短流血DOT跑不完，星留给伏击/死印爆发（用户2026-10-13补，原逻辑漏掉）
            -- 非Boss战（小怪）完全不打割裂（用户2026-10-21定案）：小怪死得快流血跑不完，星留给刺骨泄（优先级4小怪分支）
            if CP >= 5 and RuptureDur <= 0 and StealthDur <= 0
                and ShadowDanceDur <= 0 and TargetDeadTime >= 8 and not xtHeartPhase
                and inBossFight then
                NextSpellID = ID.Rupture
                break
            end
            -- 诊断：5星但没补割裂时记录原因（心脏期/小怪故意不补，排除免刷噪声）
            if CP >= 5 and RuptureDur <= 0 and not xtHeartPhase and inBossFight and LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("RUPTURE-DIAG",
                    "5星未补割裂! rawRup=%.1f rawDI=%.1f RuptureDur=%.1f StealthDur=%.1f ShadowDanceDur=%.1f TargetDeadTime=%.1f",
                    rawRupDur, rawDIDur, RuptureDur, StealthDur, ShadowDanceDur, TargetDeadTime)
            end

            -- 切割激活锁：切割剩余≤锁窗且5星，跳过后续终结技，防止被抢星
            -- 去掉GCD偏移后，SnDDur直接对应buff真实剩余时间
            -- 不到5星不锁：攒星优先，5星才锁住终结技防抢星
            -- 锁窗：毒敏/剑舞敏锐 2 秒（09-11 用户口径）；战敏取「提前补阈值4秒」与3秒的较大者=4秒，
            -- 否则切割剩3.5秒时锁不生效、5星被刺骨吃掉 → 切割断档
            local sndLockWindow = isCombatSub and (sndRefreshThresh > 3 and sndRefreshThresh or 3) or 2
            local sndActive = false
            if SnDDur > 0 and SnDDur <= sndLockWindow and CP >= 5
                and ShadowDanceDur <= 0 and TargetDeadTime >= 5 then
                sndActive = true
            end

            -- 【10-22 dance就绪硬储能】用户定案：储能要「从CD快好到CD好后」连贯不断档。
            --   实测(44950场木桩)dance就绪后能量被死印/切割/出血反复倾斜到25~56、永远憋不到90/85，8s兜底低开E=44。
            --   根因：终结技链(死印/刺骨)与攒星出血都排在本块下方、且不受储能门inEnergySave约束 → 储能窗形同虚设。
            --   本块在「dance已就绪(CD<=CastWindow)+储能窗内+DoT健康」时硬停手：穿透下方所有倾斜出口，能量爬到阈值
            --   即开舞(阈值口径与下方dance块逐字一致：斩杀60/嗜血70/常规90、就绪3s降级到85、嫁祸那拍-10补偿)。
            --   释放条件(交回下方常规链，防掉DoT/防卡死)：①切割<=4s或割裂<=6s临断→交兜底/保护块补(补完DoT健康本块再续)；
            --   ②就绪>=8s(SD_FORCE_TIMEOUT)→交下方dance块8s强制低开；③能量溢出/临死倾泻→本块天然不满足(阈值<溢出保护、TTD短则DoT门放行)。
            --   注：本块开舞走ID.ShadowDance，雷纳塔基宏转换由下方L5408后处理统一接管；嫁祸就绪那拍先cast-208(同dance块)。
            --   StealthDur<=0门：潜行期(消失连招)不硬储能，交回下方「暗影步→伏击」潜行逻辑，别抢消失爆发连招。
            local dancePoolHold = inEnergySave and ShadowDanceDur <= 0 and StealthDur <= 0
                and ShadowDanceCD <= CastWindow and IsSpellKnown(ID.ShadowDance)
                and SnDDur > 4 and (RuptureDur > 6 or RuptureDur == -1 or not inBossFight)
            if dancePoolHold then
                local dancePoolForced = shadowDanceReadyTime
                    and (GetTime() - shadowDanceReadyTime) >= LiuyueChrono._rotConst.SD_FORCE_TIMEOUT
                if not dancePoolForced then
                    local sdPoolThresh = (HpPct <= 35 and not isCombatSub) and 60
                        or (fastEnergyRegen and 70 or 90)
                    if sdPoolThresh == 90 and shadowDanceReadyTime
                        and (GetTime() - shadowDanceReadyTime) >= 3 then
                        sdPoolThresh = 85
                    end
                    local tricksWillFire = openerDone and tricksBaseReady and hasValidFocus
                        and ToTDur <= 0 and APL:IsInGroup() and not tricksHold
                    if tricksWillFire and sdPoolThresh >= 85 then
                        sdPoolThresh = sdPoolThresh - 10
                    end
                    if RawEnergy >= sdPoolThresh then
                        NextSpellID = tricksWillFire and -208 or ID.ShadowDance
                        if LiuyueChrono.DebugLog then
                            LiuyueChrono:DebugLog("SD", "硬储能开舞 E=%.0f thr=%d CP=%d", RawEnergy, sdPoolThresh, CP)
                        end
                        break
                    end
                    if LiuyueChrono.DebugLog and not _vs.dancePoolLogged then
                        _vs.dancePoolLogged = true
                        LiuyueChrono:DebugLog("SD", "硬储能停手 E=%.0f/%d thr=%d CP=%d snd=%.1f rup=%.1f",
                            RawEnergy, Energy, sdPoolThresh, CP, SnDDur, RuptureDur)
                    end
                    break
                end
            end

            -- 【10-25 剑舞敏 BF 硬储能穿透块】镜像上方 dancePoolHold（暗影之舞专用）：剑舞敏不会暗影之舞，
            --   剑刃乱舞是其爆发替身。BF就绪(允许+已学+CD好+buff掉)时硬停手攒能到「开舞同档」阈值再开乱舞，
            --   穿透下方终结技链(死印/刺骨)与攒星出血的能量倾斜——这是修复「剑刃乱舞单体基本不开」的核心：
            --   旧版 BF 只有规则6(排在所有终结技之后)的裸 RawEnergy>=25，单体大部分GCD停在5星刺骨、
            --   规则6根本轮不到，BF被饿死；本块把 BF 的开出口提到终结技之前，与暗影之舞完全对齐。
            --   阈值口径逐字镜像 dancePoolHold：斩杀60 / 嗜血(快速回能)70 / 常规90、就绪3秒降级到85。
            --   8秒强开兜底(SD_FORCE_TIMEOUT)：就绪≥8秒仍未开出 → 够施法成本(25)即开，不再死等阈值(防慢回能饥饿；
            --   BF与舞不同、施法本身耗25能量，故兜底仍需 RawEnergy>=25，不能像舞那样0能量强开)。
            --   释放条件(交回下方常规链)：①切割≤4s或割裂≤6s临断→交兜底/保护块补DoT；②潜行期(消失连招)不储能；
            --   ③临死(TargetDeadTime≤10)不储能→交临死倾泻/规则6立即开；④起手未完成→交起手 blade_flurry 步骤；
            --   ⑤AOE小怪(autoAOE且非Boss战)不储能→交刀扇；⑥能量溢出由上方全局溢出保护兜住。
            --   门控 isBladeSub：毒敏/战敏天然不触发(毒敏不会BF、战敏 isCombatSub)，与 dancePoolHold 靠 IsSpellKnown(SD) 互斥同理。
    -- 【11-17 用户口径】剑刃乱舞默认「卡 CD 开」：不是"需要对齐的场景"时，只要 CD 好了、
    --   能量够施法成本(25) 就直接开，不再死等 85/90 阈值（旧口径导致第二个 BF 一直不开）。
    --   "需要对齐的场景"= 延迟BF(穆鲁/加亚莱/哈尔拉兹) / 强制BF(老虎/双子起手窗) / 双子38%线；
    --   这些场景仍走下方存量的硬储能 + 场景窗口逻辑，口径不变。
    --   另外：非对齐场景**不再"硬储能停手"**——停手会让能量涨得慢、还白丢 GCD。
    local bfAlignScene = sceneDelayedBF or sceneForceBladeFlurry or scenePrepBFGated
    if isBladeSub and (not bfAlignScene) and bladeFlurryAllowed and IsSpellKnown(ID.BladeFlurry)
        and BladeFlurryDur <= 0 and StealthDur <= 0 and BladeFlurryCD <= CastWindow
        and sceneBFOK
        and (openerDone or not LiuyueChrono:GetSpecConfig("enableOpener"))
        and (not autoAOE or inBossFight)
        and RawEnergy >= 25
        and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
        bfLastRecommendTime = GetTime()
        NextSpellID = bfMacroSeat
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("BF", "卡CD开乱舞 E=%.0f CD=%.1f 场景对齐=%s",
                RawEnergy, BladeFlurryCD, tostring(bfAlignScene))
        end
        break
    end

            local bfPoolHold = isBladeSub and bfAlignScene and bladeFlurryAllowed and IsSpellKnown(ID.BladeFlurry)
                and BladeFlurryDur <= 0 and StealthDur <= 0
                and BladeFlurryCD <= CastWindow
                and sceneBFOK and (not scenePrepBFGated or HpPct <= 38)
                and (openerDone or not LiuyueChrono:GetSpecConfig("enableOpener"))
                and (not autoAOE or inBossFight)
                and TargetDeadTime > 10
                and SnDDur > 4 and (RuptureDur > 6 or RuptureDur == -1 or not inBossFight)
            if bfPoolHold then
                local bfPoolForced = _vs.bladeFlurryReadyTime
                    and (GetTime() - _vs.bladeFlurryReadyTime) >= LiuyueChrono._rotConst.SD_FORCE_TIMEOUT
                local bfPoolThresh = (HpPct <= 35) and 60 or (fastEnergyRegen and 70 or 90)
                if not bfPoolForced and bfPoolThresh == 90 and _vs.bladeFlurryReadyTime
                    and (GetTime() - _vs.bladeFlurryReadyTime) >= 3 then
                    bfPoolThresh = 85
                end
                local bfInternalOK = GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD
                -- 开出时机：8秒兜底→够25即开；否则→能量到阈值(90/85/70/60)才开
                if bfInternalOK and ((bfPoolForced and RawEnergy >= 25) or (not bfPoolForced and RawEnergy >= bfPoolThresh)) then
                    bfLastRecommendTime = GetTime()
                    NextSpellID = bfMacroSeat
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("BF", "硬储能开乱舞 E=%.0f thr=%d forced=%s CP=%d", RawEnergy, bfPoolThresh, tostring(bfPoolForced), CP)
                    end
                    break
                end
                -- 未达开出条件：硬停手攒能(不泄能)。内部CD未过则落回常规链，不空等。
                if bfInternalOK then
                    if LiuyueChrono.DebugLog and not _vs.bfPoolLogged then
                        _vs.bfPoolLogged = true
                        LiuyueChrono:DebugLog("BF", "硬储能停手 E=%.0f/%d thr=%d CP=%d snd=%.1f rup=%.1f",
                            RawEnergy, Energy, bfPoolThresh, CP, SnDDur, RuptureDur)
                    end
                    break
                end
            end

            -- 优先级1：死亡印记（最高优先级，必须5星，目标存活>=8秒才打）
            local diReady = DeathImprintCD <= CastWindow and DIDur <= 0
            local waitingForDI = false
            -- 先嫁祸后死印（08-31）：嫁祸≤2秒就绪且已开启且有合法焦点且无嫁祸buff在身 → 等嫁祸，不急着放死印；
            -- 死印就绪后会被L3703后处理替换为先嫁祸再死印（同帧顺序保证）。能量接近满时不等（等待期回能溢出亏本）
            local tricksComingSoon = tricksEnabled and hasValidFocus and ToTDur <= 0
                and TricksOfTradeCD > 0 and TricksOfTradeCD <= 2
                and RawEnergy < (UnitPowerMax("player", 3) or 100) - 15
            -- 09-11 用户规则（毒敏/战敏）：切割剩余>=3秒且死印不在CD → 5星优先补死印
            -- 放宽原优先级1的两道限制：不要求死印debuff已掉（在身也可提前续）、不要求割裂在身（死印先于补割裂）；
            -- 毒敏在切割保护窗(sndActive)内仍让行：保护窗的5星留给补切割防断档；剑舞敏不参与
            -- 09-12 战敏穿透：有切割在身(>0)、5星、死印不在CD → 死印无条件先行（穿透保护窗与3秒线），补完死印再补切割
            if not isBladeSub and CP >= 5 and DeathImprintCD <= CastWindow
                and ShadowDanceDur <= 0 and TargetDeadTime >= 8 and not tricksComingSoon
                and ((isCombatSub and SnDDur > 0) or (not sndActive and SnDDur >= 3)) then
                NextSpellID = ID.DeathImprint
                break
            end
            if not sndActive and diReady and (RuptureDur > 0 or RuptureDur == -1) and ShadowDanceDur <= 0 and TargetDeadTime >= 8
                and not tricksComingSoon then
                if CP >= 5 then
                    NextSpellID = ID.DeathImprint
                    break
                else
                    waitingForDI = true  -- 等待5星，期间只允许给星技能
                end
            end

            -- 等死印期间常规嫁祸（08-31）：嫁祸就绪就放，配合 tricksComingSoon 实现先嫁祸后死印；
            -- 嫁祸hold区（消失窗口同步）内仍压制，交给你后处理/消失连招处理
            if tricksComingSoon and TricksOfTradeCD <= CastWindow and not tricksHold then
                NextSpellID = -208
                break
            end

            -- 转嫁
            if SnDDur > CastWindow and RedirectCount > CP then
                NextSpellID = ID.Redirect
                break
            end

            -- 优先级2：切割（断档立即补，有星就补不等5星；提前补须满5星：毒敏/剑舞敏1秒、战敏4秒）
            if ShadowDanceDur <= 0 and TargetDeadTime >= 5 then
                if SnDDur <= sndRefreshThresh and CP >= sndEarlyCP then
                    NextSpellID = ID.SliceAndDice
                    sndFallbackTimer = nil
                    break
                end
            end

            -- 优先级3：割裂（5星补割裂，兜底已在最上方处理）
            -- 切割激活锁期间跳过，优先攒星补切割；XT-002心脏期(xtHeartPhase)不打割裂（同上，星留给伏击/死印爆发）
            -- 小怪不打割裂（2026-10-21）：同兜底块口径，inBossFight 门控
            if not sndActive and CP >= 5 and RuptureDur <= 0 and StealthDur <= 0
                and ShadowDanceDur <= 0 and not xtHeartPhase and inBossFight then
                NextSpellID = ID.Rupture
                break
            end

            -- 优先级4：刺骨（必须5星）
            -- 斩杀阶段：不检查DOT状态，直接泄能
            -- 非斩杀阶段：三DOT齐全（割裂+切割+死印）；小怪例外：不维割裂，5星直接泄刺骨防卡星
            -- 切割激活锁期间跳过，优先攒星补切割
            -- 战敏常规期要求三DOT齐全；但 boss 临死(TTD<8 或血≤20%)时死印常已掉、
            -- 优先级1补死印块又要求 TTD>=8 不再补 → 三DOT不齐会让 CP>=5 卡死什么都不放。
            -- 故战敏临死放行刺骨倾泻5星（09-19 用户反馈，同暗舞块 L3936 临死口径）。
            if not sndActive and CP >= 5 and ShadowDanceDur <= 0 then
                if HpPct <= 35 and not isCombatSub then
                                -- 临死倾泻（2026-11-04 用户要求）：Boss 将死时逐步放弃保留
            --   降级顺序：先放爆发保留（暗影舞/消失）→ 再放嫁祸同步 → 最后能用就用
            local ssDump = ((TargetDeadTime or 999) <= 15) or (HpPct > 0 and HpPct < 15)
            local ssReserved = false
            local SSP = LiuyueChrono.ShadowStepPlan
            if SSP and SSP.ReservedNow then
                -- 排程器统一判定（含：舞窗口/消失窗口/保留上限/临死倾泻）
                ssReserved = SSP:ReservedNow({
                    combatTime = combatTime, ssCD = ShadowstepCD,
                    DanceCD = ShadowDanceCD, DanceDur = ShadowDanceDur,
                    hasDance = (not isCombatSub), VanishCD = VanishCD,
                    vanishReachable = shadowStepHold,
                    ToTCD = TrickOfTheTradeCD, ToTDur = ToTDur,
                    ttd = TargetDeadTime, hpPct = HpPct,
                })
            else
                ssReserved = (shadowStepHold or ShouldHoldForShadowDance({
                    hasShadowDance = (not isCombatSub), shadowDanceCD = ShadowDanceCD,
                    shadowDanceDur = ShadowDanceDur, ShadowstepCD = ShadowstepCD })) and not ssDump
            end
if not ssReserved and FN.ShouldUseShadowStepEvisc(ToTDur, ShadowstepCD, CastWindow, TargetDeadTime, tricksCantCast, TrickOfTheTradeCD) then
                        NextSpellID = -209  -- 暗影步刺骨宏（不解锁出血锁）
                    else
                        -- Boss临死最后一击：毒伤可用则改毒伤
                        NextSpellID = FN.GetLastHitFinisher(ID, TargetDeadTime)
                        _vs.shadowStepUsedLock = false
                    end
                    break
                elseif ((RuptureDur > 0 or RuptureDur == -1) and (SnDDur > 0 or SnDDur == -1) and (DIDur > 0 or DIDur == -1))
                    or (not inBossFight)   -- 小怪不维持割裂（2026-10-21）：三DOT齐全条件在小怪恒假会卡死5星，直接放行刺骨
                    or (isCombatSub and (TargetDeadTime < 8 or HpPct <= 20)) then
                    if not ssReserved and FN.ShouldUseShadowStepEvisc(ToTDur, ShadowstepCD, CastWindow, TargetDeadTime, tricksCantCast, TrickOfTheTradeCD) then
                        NextSpellID = -209  -- 暗影步刺骨宏
                    else
                        -- Boss临死最后一击：毒伤可用则改毒伤
                        NextSpellID = FN.GetLastHitFinisher(ID, TargetDeadTime)
                        _vs.shadowStepUsedLock = false
                    end
                    break
                end
            end

            -- 优先级5：暗影步爆发连招（非等待期间，暗舞期间由后面处理，AOE时不用）
            local hatActive = FN.IsHaTActive() and (combatTime - _vs.lastCPGainTime) <= 1.25
            if (not waitingForDI) and ShadowDanceDur <= 0 and ShadowstepCD <= CastWindow
                and not FN.IsShadowStepBlocked() and not (openerDone and _locks.shadowStep)
                and not shadowStepHold   -- 需求2：消失爆发窗口前10秒hold暗影步，留给嫁祸+消失+暗影步锁喉/伏击
                and SnDDur >= 12
                and (ToTDur > 0 or TricksOfTradeCD >= 8 or tricksCantCast)   -- 嫁祸在身/放不出(木桩/焦点死/超距/未组队)→放行暗影步爆发，不死等嫁祸
                and ((hatActive and CP >= 3) or (not hatActive and CP >= 5))
                and (RuptureDur > 0 or RuptureDur == -1) then
                NextSpellID = ID.Shadowstep
                break
            end

            -- 破甲（非等待期间，低星补充）
            -- 切割激活锁期间跳过，优先攒星补切割
            -- 2026-10 收紧：Boss战内破甲仅对 Boss 本体(targetIsBossUnit)，删 TTD>=10 隐式兜底
            -- （旧兜底会让副本内耐活小怪也被破甲）；非Boss战走显式 useExposeArmorNonBoss 并保留 TTD 防浪费。
            local eaAllowed = (inBossFight and LiuyueChrono:GetSpecConfig("useExposeArmor") and targetIsBossUnit)
                or (not inBossFight and LiuyueChrono:GetSpecConfig("useExposeArmorNonBoss") and (CS:GetTargetDeadTime() or 99) >= 10)
            if (not sndActive) and (not waitingForDI) and eaAllowed and CP >= 1 and CP < 5
                and EADur <= CastWindow
                and StealthDur <= 0 and ShadowDanceDur <= 0 then
                NextSpellID = ID.ExposeArmor
                break
            end

            -- 等待期间能量溢出保护：AOE用刀扇，单体用出血
            if waitingForDI and CP < 5 then
                local maxE = UnitPowerMax("player", 3)
                if RawEnergy >= maxE - 10 then
                    NextSpellID = autoAOE and ID.FanOfKnives or ID.Hemorrhage
                    break
                end
            end

            -- 工程手套/炸弹卡CD（有了就用，off-GCD）：核心循环之后、填充攒星之前独立交，
            -- 不再等暗影之舞/剑刃乱舞窗（原爆发宏手套/炸弹行已移除，改走共享 -112 动态宏）；
            -- 判定见 LiuyueChrono.RogueGloveBombReady（手套 GetGlovesCD / 炸弹需学工程+背包有货，2秒闩锁防空转）。
            local auxGBSeat = inMeleeRange and LiuyueChrono.RogueGloveBombReady and LiuyueChrono.RogueGloveBombReady(now)
            if auxGBSeat then
                NextSpellID = auxGBSeat
                break
            end

            -- 战斗内第二瓶药水：由 PotionManager 状态机控制
            -- 贪心调度 + 35s熔断降级 + 15%血量紧急兜底 + 时间溢出兜底
            local combatPotion = nil
            if not mimironP1HoldPotion then
                combatPotion = PM:CheckCombatPotion({
                potionType = LiuyueChrono:GetConfig("combatPotion"),
                inBossFight = inBossFight,
                combatTime = combatTime,
                ShadowDanceCD = ShadowDanceCD,
                ShadowDanceDur = ShadowDanceDur,
                ShadowDanceAllowed = shadowDanceAllowed,
                TrinketCD = math.min(CS:GetActiveTrinketCD(), CS:GetPassiveProcCD()),  -- 药水对齐用全表口径（含海啸60s）；消失锚定仍用GetMinTrinketCD 45s档
                TrinketDur = TrinketDur,
                HpPct = HpPct,
                CastWindow = CastWindow,
                EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                EstExecuteTime = HpPct <= 35 and 0 or (TargetDeadTime * (HpPct - 35) / HpPct),
                -- 斩杀锚(是光服敏锐贼:<=35%刺骨+20%，死印/割裂不吃)：进斩杀留药配伺机待发+消失+影舞；
                -- 门控=伺机待发&影舞就绪(用户WA口径)；长战斗(>=2分半)留药等35%，短战斗跟第二轮影舞
                executePct = 35,
                executeGate = (PreparationCD <= CastWindow) and (ShadowDanceCD <= CastWindow or ShadowDanceDur > 0),
                -- 剑舞敏（会剑刃乱舞、不会暗影之舞）无暗舞可对齐，第二瓶药水改随剑刃乱舞同步喝（如科隆加恩749）
                BladeFlurryDur = BladeFlurryDur,
                BladeFlurryCD = BladeFlurryCD,
                -- P4 起放开，且让药水跟剑刃乱舞对齐（战敏）
                bfSync = (IsSpellKnown(ID.BladeFlurry) and not IsSpellKnown(ID.ShadowDance))
                    or (strategy and strategy.mimironScene and not mimironP1HoldPotion
                        and IsSpellKnown(ID.BladeFlurry)),
                })
            end
            if combatPotion then
                return combatPotion
            end

            -- 全局爆发兆底：Boss死亡时间≤15秒，所有CD好的爆发技能强制释放，什么都不留
            -- 优先级：嫁祸 > 消失 > 暗影之舞/剑刃乱舞 > 饰品 > 速度药水 > 菊花茶
            -- DPS预估融合值可调整阈值（预估更短时提前触发）
            -- 必须目标是Boss级单位：打小怪时TargetDeadTime很短，但不应在狗头人/虫群甲虫上浪费爆发CD
            local burstThreshold = 15
            if LiuyueChrono:GetConfig("enableDpsPrediction") and openerDone
                and LiuyueChrono.FightEstimator then
                local fusion = LiuyueChrono.FightEstimator:GetFusionEstimate()
                if fusion > 0 and fusion < burstThreshold then
                    burstThreshold = fusion
                end
            end
            if TargetDeadTime <= burstThreshold and inCombat and inMeleeRange and targetIsBossUnit and LiuyueChrono.Util.SceneBurstOK()
                and not sceneTocOffBeast then
                -- 1. 嫁祸（CD好且有合法焦点）
                if tricksEnabled and hasValidFocus and TricksOfTradeCD <= CastWindow and ToTDur <= 0 then
                    NextSpellID = -208
                    break
                end
                -- [10-22 吸纳虎子伺机TTD对齐] 1.5 伺机重置消失（临死倾泻专属）：
                -- 本块 TTD≤15 天然满足虎子门 (TTD<消失CD+15 或 TTD<舞CD+15)；只需消失在CD且伺机就绪，
                -- 先伺机把消失CD清零，下一GCD下方消失分支即可放出最后一轮消失→潜行→舞爆发。
                -- 收益护栏 TargetDeadTime>=6：保证「伺机GCD+消失GCD+数刀舞」能在Boss死前打完，否则白丢GCD。
                -- 复用消失的场景守卫（sceneDodgeHold/TOC双虫/黑名单）：不把消失重置进禁消失窗口。
                -- 伺机整场一次：若计划连招已用过，PreparationCD 仍在5分钟CD→本条自然不触发，无需查闩锁。
                if LiuyueChrono:GetSpecConfig("enableVanish") and LiuyueChrono:GetSpecConfig("enablePreparation")
                    and IsSpellKnown(ID.Vanish) and IsSpellKnown(ID.Preparation)
                    and VanishCD > CastWindow and PreparationCD <= CastWindow and StealthDur <= 0
                    and TargetDeadTime >= 6
                    and not mimironP1VanishReserved   -- 米米尔隆P1：不靠临死倾泻重置消失
                    and not sceneDodgeHold
                    and not (sceneTocActive and (sceneTocP2 or sceneTocP1BF))
                    and (not VanishBlacklist[CS:UnitNameCached("target") or ""] or sceneTocP3) then
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("BURST-DUMP", "临死倾泻→伺机重置消失 TTD=%.1f vanishCD=%.1f", TargetDeadTime, VanishCD)
                    end
                    NextSpellID = ID.Preparation
                    break
                end
                -- 2. 消失（CD好且不在潜行/消失中）
                -- TOC1双虫阶段例外：P2禁消失规则优先级高于临死倾泻（SD严格禁消失；BF天赋消失仅走BF期间sceneForceVanish）
                -- TOC1 BF套P1例外：P1禁消失优先级高于临死倾泻（消失/BF留给P2双虫阶段）
                -- 开关门控修正：旧口径误用 shadowDanceAllowed（暗影之舞开关），消失该由 enableVanish 门控；
                -- 临死倾泻本就设计为无视 burstAllowed 全部倾倒，故只查用户开关+已学+CD+非潜行
                -- 消失黑名单例外：临死倾泻同样遵守黑名单（仅TOC P3豁免冰吼，与消失连招同一口径）
                if LiuyueChrono:GetSpecConfig("enableVanish") and IsSpellKnown(ID.Vanish) and VanishCD <= CastWindow and StealthDur <= 0
                    and not mimironP1VanishReserved   -- 米米尔隆P1：第二个消失留给震荡冲击
                    and not sceneDodgeHold   -- 【10-21】躲读条期间临死倾泻也让路：消失留给大爆炸命中前无敌帧（保命>倒资源；仅躲读条专属标记，不影响其他场景倾泻语义）
                    and not (sceneTocActive and (sceneTocP2 or sceneTocP1BF))
                    and (not VanishBlacklist[CS:UnitNameCached("target") or ""] or sceneTocP3) then
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("BURST-DUMP", "临死倾泻→消失 TTD=%.1f t=%.0fs", TargetDeadTime, combatTime)
                    end
                    NextSpellID = CloakGateVanish(ID.Vanish, CastWindow)
                    break
                end
                -- 3. 暗影之舞（CD好且不在激活中）
                if shadowDanceAllowed and IsSpellKnown(ID.ShadowDance)
                    and ShadowDanceCD <= CastWindow and ShadowDanceDur <= 0 then
                    NextSpellID = ID.ShadowDance
                    break
                end
                -- 4. 剑刃乱舞（CD好即可，CD中说明已开过，内部CD保护；TOC1 BF套P1禁BF优先级高于临死倾泻）
                -- 战敏独立分支：临死倾泻也不推剑刃乱舞（天赋树里没有这个技能）
                -- 09-13 有意不接 scenePrepBFGated（双子「Prep后第二次BF需血量≤38%」）：
                -- 本块是临死倾泻，语义是「Boss 快死了不留技能」，而 TTD 短不等于血量低
                -- （高血量 Boss 被高 DPS 团队快速击杀时，TTD 已很短而血量仍 >38%），
                -- 接上血量门控会把最后一个 BF 憋在包里不放。其余四处常规 BF 路径已全部接上。
                -- 唯一保留的场景硬门控是 TOC1 P1 禁 BF——那是会打到不该打的目标，与倾泻冲突时听场景的。
                local bfKnown = IsSpellKnown(ID.BladeFlurry)
                if (not isCombatSub) and LiuyueChrono:GetSpecConfig("enableBladeFlurry") and bfKnown
                    and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0
                    and karaBFOK
                    and not (sceneTocActive and sceneTocP1BF)
                    and RawEnergy >= 25  -- 09-15 BF能量门槛：临死倾泻也需能量够才开BF,不够则落到下方-300种族饰品宏(物品不耗能量,倾泻不丢),避免BF失败空转
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD then
                    bfLastRecommendTime = GetTime()
                    NextSpellID = bfMacroSeat
                    break
                end
                -- 5. 饰品+种族（任一饰品CD好就用，用-300宏代替裸法术ID 13/14；手套/炸弹已移至 -112 卡CD席位独立触发）
                -- 修复：法术ID 13/14会被游戏解释为其他法术（ID 14=抽取法力）
                -- 防卡死：空槽位/被动饰品的CD恒为0，会被误判为"就绪"导致每帧推荐-300，
                -- 而宏内无可执行项（无主动饰品/无对应种族/无炸弹）时什么都放不出，
                -- GCD不消耗→推荐永不推进→整个暗舞窗口卡死。只认带使用效果的物品。
                local t13Ready, t14Ready = false, false
                local t13ID = GetInventoryItemID("player", 13)
                if t13ID and GetItemSpell(t13ID) then
                    local t13Start, t13Dur = GetInventoryItemCooldown("player", 13)
                    -- [10-22 吸纳风引 未知≠就绪] CD查询返回nil（物品仍在缓存）时视为未就绪，不再默认CD=0放行，
                    -- 避免对未缓存饰品空推 -300（虽有 RACE_MACRO_INTERNAL_CD 兜底，仍白占一拍推荐）。
                    if t13Start ~= nil then
                        local t13CD = (t13Start > 0) and (t13Start + (t13Dur or 0) - GetTime()) or 0
                        t13Ready = (t13CD <= CastWindow)
                    end
                end
                local t14ID = GetInventoryItemID("player", 14)
                if t14ID and GetItemSpell(t14ID) then
                    local t14Start, t14Dur = GetInventoryItemCooldown("player", 14)
                    if t14Start ~= nil then
                        local t14CD = (t14Start > 0) and (t14Start + (t14Dur or 0) - GetTime()) or 0
                        t14Ready = (t14CD <= CastWindow)
                    end
                end
                -- 内部CD保护：即使宏仍无可执行项，最多每1.5秒尝试一次，其余时间放行其他技能
                if (t13Ready or t14Ready) and GetTime() - lastRaceMacroTime >= LiuyueChrono._rotConst.RACE_MACRO_INTERNAL_CD then
                    -- BF就绪时返回剑刃乱舞宏 bfMacroSeat（纯BF+饰品+种族；手套/炸弹已移至 -112 卡CD席位独立触发）
                    -- 战敏独立分支：bfReady 恒为假 → 自动落到 -300 种族饰品宏（饰品照常释放）
                    -- 09-13 同样有意不接 scenePrepBFGated，理由见上方「4. 剑刃乱舞」处注释（临死倾泻不留技能）
                    local bfReady = (not isCombatSub)
                        and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                        and IsSpellKnown(ID.BladeFlurry)
                        and BladeFlurryCD <= CastWindow
                        and BladeFlurryDur <= 0
                        and karaBFOK
                        and not (sceneTocActive and sceneTocP1BF)
                        and RawEnergy >= 25  -- 09-15 BF能量门槛：能量不够则bfReady=false→落到-300种族饰品宏(饰品13/14+种族;手套/炸弹已移至-112),不空转BF
                        and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD
                    if bfReady then
                        bfLastRecommendTime = GetTime()
                        NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品；手套/炸弹已移至 -112）
                    else
                        NextSpellID = -300  -- 种族饰品宏：/use 13+14+种族（手套/炸弹已移至共享 -112 卡CD席位）
                    end
                    lastRaceMacroTime = GetTime()
                    break
                end
                -- 6. 速度药水（遵循「战斗中药水」设置，选了不使用则跳过）
                -- 防卡死：3.3.5无查物品CD的API，四重防护：
                --   a) PotionManager闩定判断本场已喝（buff检测+背包消耗检测双来源，
                --      数量比进战快照少即闩定，UnitAura字段错乱时靠背包计数兜底）
                --   b) 背包数量检查（没带药水直接跳过）
                --   c) 内部CD保护（宏空转时最多卡3秒就放行后续技能）
                --   d) DirectPotionGate熔断：推荐后背包无消耗（物品在CD）则停推60秒自愈
                -- 【11-14】受「自动药水」总开关控制（关掉后连临死直推也不再喝）
                local potCfg = LiuyueChrono:IsPotionEnabled() and LiuyueChrono:GetConfig("combatPotion") or nil
                -- 席位与物品ID均按配置查表（PM:GetPotionSeat/GetPotionItemID，支持速度/狂野魔法/不灭/狂野魔精）
                local potSeat = PM:GetPotionSeat(potCfg)
                local potID = PM:GetPotionItemID(potCfg)
                if potSeat
                    and not mimironP1HoldPotion   -- 米米尔隆P1：药水留到P4
                    and CS:ItemCountCached(potID) > 0
                    and not PM:IsCombatPotionUsed()
                    and GetTime() - lastPotionRecommendTime >= LiuyueChrono._rotConst.POTION_INTERNAL_CD
                    and PM:DirectPotionGate(potID) then
                    lastPotionRecommendTime = GetTime()
                    NextSpellID = potSeat
                    break
                end
                -- 7. 菊花茶（能量<80时喝，不浪费能量；CD闩定见 CombatState:GetTeaCD，包里有茶才推荐；
                --    TeaGateOK熔断兑底共享CD/reload丢闩场景，必须放条件链最后）
                local teaCD = CS:GetTeaCD()
                if LiuyueChrono:GetSpecConfig("enableThistleTea") and teaCD <= CastWindow
                    and RawEnergy < 80 and not renatakiRecent and CS:ItemCountCached(7676) > 0 and CS:TeaGateOK() then
                    NextSpellID = -200
                    break
                end
            end

            -- 规则6：爆发技能（Boss战AOE模式也允许开爆发，小怪AOE时跳过）
            if burstAllowed and inCombat and inMeleeRange and not sceneHoldBurst and (not autoAOE or inBossFight) then
                -- 剑刃乱舞（爆发技能，类似暗影之舞，不需要AOE检测）
                -- 场景约束：伺机待发后第二次剑刃乱舞需Boss血量≤38%；延迟BF场景需sceneBFOK窗口门控
                -- 战敏天赋树里没有剑刃乱舞：无论开关怎么设一律不推（用户口径：战敏与剑刃乱舞无关）
                local bladeFlurryReady = (not isCombatSub)
                    and LiuyueChrono:GetSpecConfig("enableBladeFlurry")
                    and IsSpellKnown(ID.BladeFlurry)
                    and BladeFlurryCD <= CastWindow
                    and BladeFlurryDur <= 0
                    and RawEnergy >= 25  -- 09-15 BF能量门槛(成本25,RawEnergy稳定口径)：AOE无脑刀扇会把能量打空,BF需等能量涨够再开,开完继续刀扇
                    and sceneBFOK
                    and GetTime() - bfLastRecommendTime > LiuyueChrono._rotConst.BF_INTERNAL_CD
                    and (not scenePrepBFGated or HpPct <= 38)
                if bladeFlurryReady then
                    bfLastRecommendTime = GetTime()
                    NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（药水由 PotionManager 独立控制；装雷纳塔基时无饰品）
                    break
                end

                -- 暗影之舞
                -- 兆底：Boss死亡时间≤10秒，CD好了直接开，无视所有条件
                -- 场景约束（TOC1冰吼P3）：sceneDanceOK门控，仅踉跄晕眩窗口开舞（临死倾泻由全局爆发兜底块处理）
                if shadowDanceAllowed and IsSpellKnown(ID.ShadowDance) and ShadowDanceCD <= CastWindow and ShadowDanceDur <= 0
                    and sceneDanceOK then
                    if TargetDeadTime <= 10 then
                        NextSpellID = ID.ShadowDance
                        break
                    end
                    -- 起手舞（战斗开始15秒内）：不留能量，能开就开（用户要求恢复旧行为）；
                    -- 能量门槛/星数条件/等嫁祸只约束战斗中段的舞
                    -- 破甲优先：勾选了破甲且尚未释放（EADur<=0）时不走快捷通道，
                    -- 让位给起手序列的shadow_dance步骤（排在expose_armor之后），防暗舞抢在破甲前
                    local eaOpenerPending = (inBossFight and LiuyueChrono:GetSpecConfig("useExposeArmor")
                        or (not inBossFight) and LiuyueChrono:GetSpecConfig("useExposeArmorNonBoss"))
                        and EADur <= 0
                    -- 【10-22】加 not _vs.openerDanceFired 门：本场开场舞一旦放过，木桩脱战重开把combatTime清回头15秒的
                    --   「假opener窗」不再走这条无能量门快捷通道（改走下方储能门憋到90/85）；真脱战重置块清记号恢复真开场。
                    if combatTime <= 15 and not _vs.openerDanceFired and not eaOpenerPending then
                        NextSpellID = ID.ShadowDance
                        break
                    end
                    -- 动态能量阈值：快速回能(嗜血等)→70，常规回能→90（斩杀期固定60）
                    -- 【10-22 用户定案 v2】恢复「就绪等待降级」并整体上调档位（用户口径：降级要保留、上限抬到90、
                    --   落点85、等待从4秒收紧到3秒）：常规舞先憋到90；dance就绪等满3秒仍没到90 → 降到85开出，
                    --   让8秒暗舞窗口一开尽量吃满能量、多塞一发伏击/刺骨。慢回能极端情况仍有下方8s强制兜底
                    --   (SD_FORCE_TIMEOUT)防饥饿；能量溢出由全局溢出保护(energyNearMax)兜住。
                    --   注：快速回能(嗜血/回能≥12.5)仍走70——回能快、少等即开吃满嗜血窗。
                    -- 战敏无斩杀阶段特例：斩杀期也用常规门槛（90/85），不降到60
                    -- sdForced：dance就绪≥SD_FORCE_TIMEOUT(8s)安全阀——下方先嫁祸分支与GCD补偿共用（提到阈值前算，去重复）
                    local sdForced = shadowDanceReadyTime
                        and (GetTime() - shadowDanceReadyTime) >= LiuyueChrono._rotConst.SD_FORCE_TIMEOUT
                    -- tricksWillFire：这一拍是否「先cast嫁祸(-208)再开舞」，与下方先嫁祸分支同口径（单一真相源，避免发散）
                    local tricksWillFire = openerDone and not sdForced and tricksBaseReady and hasValidFocus
                        and ToTDur <= 0 and APL:IsInGroup() and not tricksHold
                    local sdEnergyThresh = (HpPct <= 35 and not isCombatSub) and 60
                        or (fastEnergyRegen and 70 or 90)
                    -- 就绪等3秒降级：90→85（原4秒收紧到3秒、落点从70抬到85）
                    if sdEnergyThresh == 90 and shadowDanceReadyTime
                        and (GetTime() - shadowDanceReadyTime) >= 3 then
                        sdEnergyThresh = 85
                    end
                    -- 【10-22 嫁祸GCD回能补偿】要「先cast嫁祸」那一拍：嫁祸占1个GCD、期间回~10能量，嫁祸GCD结束时
                    --   能量正好补到目标档位再开舞，故cast嫁祸前的能量门下调一个GCD回能量(10)。仅常规舞(90/85档)补偿；
                    --   斩杀(60)/嗜血(70)档本就要尽早开、不补。（用户选项：阈值补偿嫁祸GCD回能）
                    if tricksWillFire and sdEnergyThresh >= 85 then
                        sdEnergyThresh = sdEnergyThresh - 10
                    end
                    local sdEnergyOK = RawEnergy >= sdEnergyThresh
                    -- 战敏无斩杀阶段特例：斩杀期不再无条件放行开舞，同样要满足星数/DOT条件
                    local sdCondOK = (HpPct <= 35 and not isCombatSub)
                        or (CP <= 3 and ((RuptureDur > 0 or RuptureDur == -1) or TargetDeadTime < 16))
                    if sdEnergyOK and sdCondOK then
                        -- 【10-22】纳鲁薄片软hold：舞别开在战斗专注触发前/叠层未满时。放行条件：
                        -- buff在场且（叠层≥6 或 距触发已≥6秒——舞6秒恰好吃满层尾段）；
                        -- 从未触发过 → 只等6秒（攻击几刀即触发，不死等）。
                        -- 不覆盖起手15秒快捷通道/TTD≤10倾泻/下方8秒强制兜底（SD_FORCE_TIMEOUT防饥饿）。
                        if naruAge ~= nil and not (naruRem > 0
                            and (naruStacks >= 6 or naruAge >= 6)) then
                            if not (naruAge == -1 and combatTime > 6) then
                                break
                            end
                        end
                        local tricksCD = TricksOfTradeCD
                        -- 暗舞前先嫁祸（用户要求：暗舞前嫁祸好了就先嫁祸）：嫁祸就绪且可释放则先嫁祸，
                        -- 下个GCD再开舞，让整段暗舞伤害都吃到嫁祸；条件与后处理DI→嫁祸替换保持一致
                        -- openerDone门控：起手序列不走此插入（用户要求“起手序列不用动”），仅战斗中段的舞先嫁祸
                        -- tricksWillFire 已在上方能量阈值处算好（含sdForced安全阀：dance就绪≥8s仍未开出则不再等嫁祸；
                        -- 且能量门已按「嫁祸GCD回能补偿」下调10）——此处直接复用，避免条件重复/发散
                        if tricksWillFire then
                            NextSpellID = -208  -- 嫁祸宏
                            break
                        end
                        if tricksEnabled and tricksCD > 0 and tricksCD <= 8 then
                            -- 嫁祸CD<=8秒：等嫁祸转好再开暗舞（落入常规循环等CD，不误开舞）
                            break
                        end
                        NextSpellID = ID.ShadowDance
                        break
                    end
                    -- 8秒强制释放兜底：CD好了8秒还放不出来，无视能量/星数/嫁祸条件直接开
                    -- 起手15秒窗口内破甲未释放时同样让位（防起手超时路径下暗舞抢在破甲前）
                    if shadowDanceReadyTime and (GetTime() - shadowDanceReadyTime) >= LiuyueChrono._rotConst.SD_FORCE_TIMEOUT
                        and not (combatTime <= 15 and eaOpenerPending) then
                        if LiuyueChrono.DebugLog then
                            LiuyueChrono:DebugLog("SD", "8s兜底强制释放 (E=%.0f CP=%d tricksCD=%.1f)",
                                Energy, CP, TricksOfTradeCD)
                        end
                        NextSpellID = ID.ShadowDance
                        break
                    end
                end

            end

            -- 兜底输出消失只对许可目标触发，机制躲避走独立分支
            -- 窗口锚定饰品ICD 45秒循环，替换旧兜底（25s首次/20s间隔）；VanishPlanner无计划时降级到此
            if LiuyueChrono:GetSpecConfig("enableVanish") and inCombat and inMeleeRange and LiuyueChrono.Util.SceneBurstOK() then
                local useFallback = not manualTime or manualTime <= 0 or CS:UnitNameCached("target") ~= manualTarget
                -- VP 有计划时让路（已在上面处理）；计划窗口耗尽（战斗超时）后常规窗口机制接管
                if useFallback and (not VP:HasActivePlan() or VP:PlanExhausted(combatTime)) then
                    local vanishSpell, poolHold = LiuyueChrono._vanishWin.GetSpell({
                        ID = ID,
                        combatTime = combatTime,
                        VanishCD = VanishCD,
                        StealthDur = StealthDur,
                        ToTDur = ToTDur,
                        CastWindow = CastWindow,
                        ShadowstepCD = ShadowstepCD,
                        BladeFlurryCD = BladeFlurryCD,
                        currentTier = currentTier,          -- 09-13 补传：ShouldUseAmbush 的短战档判据要用
                        targetName = UnitName("target"),    -- 09-13 补传：ShouldUseAmbush 的不背刺名单判据要用
                        tricksEnabled = tricksEnabled,
                        hasValidFocus = hasValidFocus,
                        TricksOfTradeCD = TricksOfTradeCD,
                        Energy = Energy,
                        TargetDeadTime = TargetDeadTime,
                        DIDur = DIDur,  -- 死印门控（消失对齐死印，吃敏锐大师+20%）
                        TrinketDur = TrinketDur,
                        minTrinketCD = minTrinketCD,
                        hasTrinket = hasMonitoredTrinket,
                        GarroteDur = GarroteDur,   -- 【10-22】锁喉在场感知级联用
                        CP = CP,
                        autoAOE = autoAOE,
                        naruEquipped = (naruAge ~= nil),   -- 【10-22】纳鲁薄片对齐三字段
                        naruRem = naruRem,
                        naruStacks = naruStacks,
                        sceneHoldVanish = (sceneHoldVanish or vanishHoldRule),
                        sceneVanishTL = sceneVanishTL,
                        sceneTocNoShadowStep = sceneTocNoShadowStep,
                        sceneTocP3 = sceneTocP3,   -- 09-13 补传：黑名单检查的 TOC1 P3 定向突破要用
                        sceneHoldBurst = sceneHoldBurst,   -- 09-13 补传：近战真空窗口压制消失（见阶段B）
                    })
                    if vanishSpell then
                        NextSpellID = vanishSpell
                        break
                    end
                    -- 【能量预留 10-22】窗口已开+消失就绪+死印已对齐、只差能量 → 憋能量：推普攻
                    --   (StartAttack/6603，不耗能)让能量回涨到闸门(45)以上，下帧消失即放出，杜绝常规
                    --   循环把能量泄光导致窗口空过。舞中(ShadowDanceDur>0)不憋——dance 内部循环价值更高，
                    --   别为消失浪费 dance 窗口（GetSpell 已在死印未对齐时不置 poolHold，两处口径一致）。
                    if poolHold and ShadowDanceDur <= 0 then
                        NextSpellID = ID.StartAttack
                        break
                    end
                end
            end

            -- 菊花茶（爆发阶段：暗影之舞中能量不足时吃，CD中不重复推荐；TeaGateOK兑底共享CD，放条件链最后）
            -- 互斥：刚开过职业饰品时不喝茶（瞬时双回能必溢出）
            if LiuyueChrono:GetSpecConfig("enableThistleTea")
                and CS:GetTeaCD() <= CastWindow
                and Energy < 40 and not renatakiRecent and CS:ItemCountCached(7676) > 0 and ShadowDanceDur > 0 and CS:TeaGateOK() then
                return -200
            end

            -- ===================== 暗影之舞内部完整输出逻辑 =====================
            -- 全局规则：5星必须打终结技，禁止5星打伏击；刺骨/死印必须5星释放
            -- 一、切割储备模式（触发：切割剩余<=4秒）
            -- 二、5星终结技（CP>=5必须打终结技，优先级：割裂>死印>刺骨）
            -- 三、饰品连招（CP<5时，饰品→伏击→5星终结技）
            -- 四、暗影步锁喉（切割剩余>4秒）
            -- 五、伏击攒星（CP<5）
            --
            -- 死印 vs 刺骨优先级：
            --   DI就绪 + 割裂存在 → 始终优先DI（割裂不能断，DI是续割裂核心手段）
            --   伏击和刺骨尽量打在死印激活窗口内（diActive时激进攒星）
            if ShadowDanceDur > 0 then
                local haTActive = FN.IsHaTActive() and (combatTime - _vs.lastCPGainTime) <= 1.25
                local diActive = DIDur > 0 or DIDur == -1
                local diCDReady = DeathImprintCD <= CastWindow and DIDur <= 0

                -- ===== 职业饰品：能量不足或死印激活时优先开启，恢复能量打伏击 =====
                -- 防溢出（08-31回调：原≤30+茶锁在舞内太迟钝）：
                -- 死印激活放宽到能量≤45（下个GCD伏击立泄42，净溢出≈0，舞内GCD不能白等）；无死印仍≤30；
                -- 茶锁只在能量仍高时拦（能量≤30说明茶已消耗）
                if ((diActive and Energy <= 45) or Energy <= 30) and not teaLocked then
                    local renatakiSlot = CS:GetRenatakiSlot()
                    if renatakiSlot and LiuyueChrono:IsTrinketEnabled() and CS:GetRenatakiCD() <= CastWindow then
                        NextSpellID = renatakiSlot
                        break
                    end
                end

                -- ===== 一、切割储备模式（最高优先级：断档有星就补、无星伏击攒星；提前补须满5星（09-12））=====
                -- 战敏死印穿透（09-12）：5星且死印确实可补（不在CD且debuff已掉，同 diCDReady 口径）时跳过储备模式，
                -- 交给下方5星终结技块先补死印，补完再补切割；死印debuff在身时不跳过（照常补切割，星留给切割不流向刺骨）
                if SnDDur <= 0 or (SnDDur <= sndRefreshThresh and CP >= sndEarlyCP
                    and not (isCombatSub and CP >= 5 and diCDReady)) then
                    trinketComboStep = 0

                    -- 切割断了：有星就补，无星伏击攒星
                    if CP < 1 then
                        NextSpellID = ID.Ambush
                        break
                    end
                    NextSpellID = ID.SliceAndDice
                    break
                end

                -- ===== 补嫁祸（暗舞中）=====
                -- 用户要求：暗舞中嫁祸好了就补嫁祸；暗舞快结束(≤3秒)则不管，嫁祸走常规逻辑
                -- 嫁祸耗GCD，仅在暗舞剩余充足(>3秒)时补，让后续暗舞伤害吃到嫁祸redirect
                -- ToTDur<=0 防与暗舞前已放的嫁祸重复；tricksHold 尊重消失窗口的嫁祸攒留
                if tricksBaseReady and hasValidFocus and ToTDur <= 0
                    and APL:IsInGroup() and not tricksHold and ShadowDanceDur > 3 then
                    NextSpellID = -208  -- 嫁祸宏
                    break
                end

                -- ===== 二、5星终结技（CP>=5必须打终结技，禁止伏击）=====
                -- 简化策略：
                --   割裂=0 → 直接割裂（DI无法重新施加）
                --   DI就绪 + 割裂存在 → DI（不管割裂剩多少秒，DI是续割裂核心手段）
                --   其他 → 刺骨
                --   BOSS死亡<8秒 → 跳过DI和割裂，纯刺骨
                if CP >= 5 then
                    trinketComboStep = 0

                    -- 割裂已断：必须直接割裂（仅Boss战；小怪不维持割裂，落下方刺骨泄能）
                    if RuptureDur <= 0 and TargetDeadTime >= 8 and inBossFight then
                        NextSpellID = ID.Rupture
                        break
                    end

                    -- DI就绪 + 割裂存在 + BOSS活≥8秒 → DI（不管割裂剩多少秒）
                    if diCDReady and (RuptureDur > 0 or RuptureDur == -1) and TargetDeadTime >= 8 then
                        NextSpellID = ID.DeathImprint
                        break
                    end

                    -- 刺骨泄能（实际消耗35能量，降低门槛避免低能量时卡技能）
                    -- Boss临死最后一击：毒伤可用则改毒伤
                    -- 战敏独立分支：刺骨只在死印在身(diActive)时才打——死印是刺骨的引爆增伤前置，
                    -- 无死印的刺骨纯浪费；此时交回上面的DI块（DI转好即打）或按兵不动等死印。
                    -- Boss临死(TTD<8，上面DI块不再触发)时放行刺骨，把最后的星倾泻掉，同临死收尾口径。
                    -- 毒敏/剑舞敏锐：not isCombatSub 恒真，行为与改动前逐字一致。
                    if Energy >= 35 and (not isCombatSub or diActive or TargetDeadTime < 8) then
                        NextSpellID = FN.GetLastHitFinisher(ID, TargetDeadTime)
                        break
                    end

                    -- 能量不足：雷纳塔基饰品（茶能量仍在身不开；防溢出：能量≤30才开）
                    local renatakiSlot = CS:GetRenatakiSlot()
                    if renatakiSlot and LiuyueChrono:IsTrinketEnabled() and not teaLocked and Energy <= 30 and CS:GetRenatakiCD() <= CastWindow then
                        NextSpellID = renatakiSlot
                        break
                    end

                    -- 无饰品：等能量
                    break
                end

                -- ===== 三、饰品连招（CP<5时，饰品→伏击→5星终结技）=====
                if CP < 5 and trinketComboStep == 1 then
                    trinketComboStep = 0
                    NextSpellID = ID.Ambush
                    break
                end

                -- ===== 四、暗影步锁喉（切割剩余>4秒，CP<5时）=====
                -- 暗影步可用 + 未被Boss策略禁用 + TTD够长 → 推荐-206宏（预谋+暗影步+锁喉连招）
                -- 【10-22 Q2】TTD判据（对齐消失路径 ShouldUseAmbush）：Boss存活≥18秒才挂锁喉(DOT跑得完)；
                --   不再要求锁喉缺失——锁喉已在上身也照刷，舞内刷锁喉可快照暗影之舞+暗影步增益，是正收益。
                --   Boss快死(TTD<18)锁喉跑不完 → 落到下方五、伏击攒星(与 ShouldUseAmbush TTD<=20→伏击同向)。
                if CP < 5 and TargetDeadTime >= 18
                    and ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked() then
                    NextSpellID = -206
                    break
                end
                -- 战敏例外：暗影步被Boss黑名单禁用或正在CD时，退化推 -207（预谋+锁喉），
                -- 不能什么都不推——否则战敏在后续每一轮舞里都挂不上锁喉（起手舞已由 dance_entry 覆盖）。
                -- 用户口径：不能用暗影步的Boss就不用暗影步，直接打预谋锁喉。
                -- GarroteDur == -1 表示“锁喉存在但剩余时间未知”，同样算已挂上，不能按 <=0 判空。
                if isCombatSub and CP < 5 and GarroteDur <= 0 and GarroteDur ~= -1
                    and TargetDeadTime >= 18 then
                    NextSpellID = -207
                    break
                end

                -- ===== 五、伏击攒星（CP < 5）=====
                if CP < 5 then
                    -- 死印激活中：激进攒星（CP=4也打伏击，最大化死印窗口）
                    if diActive then
                        NextSpellID = ID.Ambush
                        break
                    end

                    if haTActive then
                        -- 有队友：CP<=3打伏击，CP==4优先伏击（暗影之舞时间宝贵，不等涨星）
                        if CP <= 3 then
                            NextSpellID = ID.Ambush
                            break
                        end
                        -- CP==4：能量够伏击就直接打（浪费1星但比空等浪费暗舞时间好）
                        if Energy >= 60 then
                            NextSpellID = ID.Ambush
                            break
                        end
                        -- CP==4且能量不足：等涨星
                        break
                    else
                        -- 无队友：CP<=3打伏击
                        if CP <= 3 then
                            NextSpellID = ID.Ambush
                            break
                        end
                        -- CP==4：优先职业饰品（饰品→伏击→5星终结技；茶能量仍在身不开；防溢出：能量≤30才开，否则降级伏击）
                        local renatakiSlot = CS:GetRenatakiSlot()
                        if renatakiSlot and LiuyueChrono:IsTrinketEnabled() and not teaLocked and Energy <= 30 and CS:GetRenatakiCD() <= CastWindow then
                            trinketComboStep = 1
                            NextSpellID = renatakiSlot
                            break
                        end
                        -- 无职业饰品：被迫打伏击（浪费1星但必须攒到5星）
                        NextSpellID = ID.Ambush
                        break
                    end
                end
            end

            -- 潜行/消失状态：先暗影步，再锁喉宏/伏击
            if StealthDur > 0 and CP < 5 then
                -- 暗影步可用且非黑名单：先推荐暗影步
                -- 例外：锁喉DOT缺失时裸暗影步被后处理转-214后只打伏击，暗影步白耗，
                -- 不如直接伏击走-214，把暗影步留给后续的暗影步锁喉连招
                local garroteMissingHere = GarroteDur <= 0 and TargetDeadTime >= 18
                if ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked() and not garroteMissingHere then
                    NextSpellID = ID.Shadowstep
                    break
                end
                -- 暗影步不可用或刚释放：推荐伏击（后续可能转换为锁喉宏）
                NextSpellID = ID.Ambush
                break
            end

            -- AOE模式（≥3个敌人）：刀扇为主要攒星技能，终结技和爆发不变
            -- 实战规律：BF期间无脑刀扇，能量靠菊花茶恢复，HAT天赋被动给星
            if autoAOE and CP < 5 then
                -- 刀扇成本35能量，有足够能量就打
                if Energy >= 35 then
                    NextSpellID = ID.FanOfKnives
                    break
                end
                -- 能量不足但有菊花茶：剑刃乱舞期间喝茶恢复能量（CD闩定防重复推荐；TeaGateOK兑底共享CD，放条件链最后）
                if LiuyueChrono:GetSpecConfig("enableThistleTea")
                    and BladeFlurryCD and BladeFlurryCD > CastWindow
                    and CS:GetTeaCD() <= CastWindow
                    and Energy < 35 and not renatakiRecent and CS:ItemCountCached(7676) > 0
                    and ShadowDanceDur <= 0 and StealthDur <= 0 and CS:TeaGateOK() then
                    NextSpellID = -200  -- 菊花茶
                    break
                end
                break
            end

            -- 攒星（默认出血，把能量打空）
            if CP < 5 then
                -- 战敏无斩杀阶段特例：Boss临死收尾在所有血量段都生效
                -- （原来限 HpPct>35 是因为斩杀期已由优先级4的无条件刺骨接管）
                if (isCombatSub or HpPct > 35) and TargetDeadTime <= 2 and CP >= 3 then
                    -- Boss临死收尾：毒伤可用则毒伤，否则刺骨
                    NextSpellID = FN.GetLastHitFinisher(ID, TargetDeadTime)
                    break
                end
                -- 能量即将溢出：强制出血（即使储能/等暗舞/暗影步爆发锁阶段）
                -- 用RawEnergy判定：Energy已扣脚踢预留25，满能时也摸不到旧门槛→推荐攻击发呆
                -- 5星时由前面的终结技优先级处理；排在爆发锁前：满能不能为等星干等
                local energyNearMax = RawEnergy >= UnitPowerMax("player", 3) - 10
                if energyNearMax then
                    NextSpellID = ID.Hemorrhage
                    break
                end
                -- 暗影步爆发锁：出血被拦截，等盗贼尊严涨星或5星刺骨解锁
                -- 斩杀阶段不锁定，暴力攒星（防溢出已在上方兜住）；战敏无斩杀特例，一律锁定
                if (isCombatSub or HpPct > 35) and _vs.shadowStepUsedLock then
                    break
                end
                -- 储能阶段：暗舞CD≤10秒或就绪，原则性停手攒能到开舞门槛
                -- 旧版"≥70就出血"闸门低于开舞门槛85，能量永远在35~70震荡摸不到85，
                -- 导致暗舞全靠8s强制兜底低能量开出——故改为原则上不泄能
                -- 唯一泄能出口：终结技防断档（切割快断/死印就绪，放宽到≥50）；
                -- 防溢出（≥90强制出血）已在上方处理
                if inEnergySave then
                    local diReady = DeathImprintCD <= CastWindow and DIDur <= 0
                    local needCPForFinisher = (SnDDur <= 5 and CP < 3)
                        or (diReady and (RuptureDur > 0 or RuptureDur == -1) and CP < 5)
                    if needCPForFinisher and Energy >= 50 then
                        NextSpellID = ID.Hemorrhage
                    end
                    break
                end
                -- 暗舞已就绪但能量不足：等能量池到阈值再开暗舞（斩杀阶段不等待）
                -- 动态阈值：快速回能→70，常规回能→85（用RawEnergy判定：Energy扣脚踢预留，
                -- 预留随脚踢CD状态在0/25间跳变，旧口径导致同一门槛实际开舞能量随机漂动±25）
                -- 嫁祸延迟中不池化：让出血正常输出，避免空等
                -- 起手期（≤15秒）不池化：起手舞能开就开，出血照常打
                -- XT-002心脏前池化（血量≤80%起，xtPool 上方计算）：攒能到85供心脏爆发。
                --   不依赖 shadowDanceAllowed（心脏前禁舞，下方常规池化块要求舞允许故不触发）；保持割裂
                --   健康、CP≤3时停手攒能，到85或CP>3再动；不溢出靠全局溢出保护（最高优先级，在本块之前）。
                if xtPool and RawEnergy < 85 and CP <= 3 and (RuptureDur > 0 or RuptureDur == -1) then
                    break
                end
                local sdPoolThresh = fastEnergyRegen and 70 or 85
                local sdTricksDelay = tricksEnabled and TricksOfTradeCD > 0 and TricksOfTradeCD <= 5
                -- 战敏无斩杀阶段特例：斩杀期同样池化到85/70再开舞
                if (isCombatSub or HpPct > 35) and combatTime > 15 and shadowDanceAllowed and ShadowDanceCD <= CastWindow and ShadowDanceDur <= 0
                    and RawEnergy < sdPoolThresh and CP <= 3
                    and (RuptureDur > 0 or TargetDeadTime < 16)
                    and IsSpellKnown(ID.ShadowDance)
                    and not sdTricksDelay then
                    break
                end
                -- 斩杀阶段轻量储能：暗舞CD好了 + 能量<60时不主动出血，等回能到60开暗舞（RawEnergy同口径）
                -- 嫁祸延迟中不池化：否则角色空等，能量溢出
                -- 战敏无斩杀阶段特例：本块整段跳过，斩杀期走上方常规池化（85/70）
                if HpPct <= 35 and not isCombatSub and shadowDanceAllowed and ShadowDanceCD <= CastWindow and ShadowDanceDur <= 0
                    and RawEnergy < 60 and IsSpellKnown(ID.ShadowDance)
                    and not sdTricksDelay then
                    break
                end
                -- 战敏无斩杀阶段特例：嫁祸窗口留能在斩杀期同样生效
                -- 出血门用RawEnergy稳定口径（对齐BF门/energyNearMax）：Energy已扣脚踢预留25，
                -- autoKick开启且脚踢就绪时门槛被抬到RawEnergy65（用户实测“常规循环60多才出血”），
                -- 且随脚踢CD在40/65间反复漂移；常规出血是主攒星手段，不该为脚踢预留憋能发呆。
                -- 战敏平稳期为死印预留能量（吸纳风引/六魔包出血分层）：常规门槛60，死印在身(DIDur>0/-1)
                -- 降到55加速攒星→5星刺骨引爆死印；毒敏/剑舞敏维持原门槛40（把能量打空）。溢出保护已在上方兜住。
                local hemoFloor = isCombatSub and ((DIDur > 0 or DIDur == -1) and 55 or 60) or 40
                local reserveEnergy = (isCombatSub or HpPct > 35) and (combatTime >= 48 and combatTime <= 75) and (ToTDur >= 5 or (combatTime >= 65 and combatTime <= 75))
                if reserveEnergy then
                    if RawEnergy < 80 and RawEnergy >= hemoFloor then
                        NextSpellID = ID.Hemorrhage
                        break
                    end
                else
                    if RawEnergy >= hemoFloor then
                        NextSpellID = ID.Hemorrhage
                        break
                    end
                end
            end
        end

        -- 暗影之舞宏选择：药水由 PotionManager 独立控制，宏不绑药水
        -- 职业饰品→不带/use 13 /use 14 | 普通→纯暗影之舞+饰品+手套
        if NextSpellID == ID.ShadowDance then
            local hasRenataki = CS:GetRenatakiSlot() ~= nil
            NextSpellID = hasRenataki and -210 or ID.ShadowDance
        end
        
        -- 伏击→伏锁宏转换（暗舞+消失通用）
        -- 核心思路：用组合宏 /cast 伏击 /cast 锁喉 让WoW引擎自动处理 fallthrough
        --   能打伏击→伏击  |  正面/无法伏击→自动锁喉  |  零闪烁，无需Lua预判
        -- 四个宏只差「带不带暗影步」「带不带锁喉」：
        --   -215 预谋+暗影步+伏击+锁喉    -214 预谋+伏击+锁喉
        --   -212 预谋+暗影步+伏击         -213 预谋+伏击
        -- 09-13 修复：Boss 跑不完锁喉完整 18 秒时必须走纯伏击宏（-212/-213）。
        -- 旧 garroteMissing 把「锁喉已在身」与「TTD<18 不值得挂锁喉」合并成同一个 false，
        -- 结果 Boss 快死时照样落到 -214/-215；而这两个宏的 /cast 锁喉 正是上面那条
        -- 「正面伏击失败就 fallthrough 到锁喉」的兜底——于是玩家一站正面，
        -- 就白送一个跑不完的锁喉。用户实测「Boss 快死了消失还打锁喉」最后一环在此。
        -- 剑刃乱舞期间强制纯伏击，不做转换（AOE刀扇攒星，不需要锁喉）
        if NextSpellID == ID.Ambush and BladeFlurryCD <= CastWindow
            and (ShadowDanceDur > 0 or StealthDur > 0) then
            local stepOK = ShadowstepCD <= CastWindow and not FN.IsShadowStepBlocked()
            if TargetDeadTime < 18 then
                -- Boss 跑不完锁喉：不挂锁喉，暗影步也不必再留给 -206 锁喉连招
                NextSpellID = stepOK and -212 or -213
            elseif stepOK and GarroteDur > 0 then
                NextSpellID = -215  -- 锁喉已在身：暗影步可拿来配伏击，升级暗影步伏锁宏
            else
                NextSpellID = -214  -- 锁喉缺失：暗影步留给 -206 连招，走不带暗影步的伏锁宏
            end
        end

        -- 09-13 伏击不可用统一降级（伏击系 → 锁喉系）：
        -- 上面的转换块只在「非乱舞期 + 潜行/暗舞中」才吃 NextSpellID，其余情况裸 ID.Ambush
        -- 原样留下；而 -212/-213 是纯伏击宏（宏体只有 /cast 伏击，没有锁喉 fallthrough，
        -- 四个宏里只有 -214/-215 带）。伏击要求「主手匕首 + 潜行 + 背后」，本服锁喉
        -- （1284409，自定义）只要求潜行，所以以下两种玩家落到伏击系就是施放失败 →
        -- 每帧推荐同一个打不出的技能，循环卡死空转，而玩家侧看不到任何报错
        -- （与毒敏在双子被强推 BF 宏同类故障）：
        --   (a) 主手是剑/拳套/锤（剑刃乱舞敏锐贼走战斗系天赋，这类配装很常见）
        --   (b) 目标是塔迪乌斯/科隆加恩等站不到背后的 Boss
        -- 收口在后处理单点降级，不在主循环 8 处 NextSpellID = ID.Ambush 上逐个加判据
        -- （判据分散必漂移，正是 ShouldUseAmbush 收敛的由来）。
        -- -214/-215 不动：宏体已有 /cast 锁喉 兜底，WoW 引擎会自动 fallthrough。
        -- 先判席位再查武器/名单：推出血/刺骨/切割的绝大多数帧不该白付一次 GetItemInfo。
        -- 消失连招的三条路径（GetWindowVanishSpell / GetVanishBurstSpell / 主循环潜行块）
        -- 是直接 return、不经后处理的，已由 ShouldUseAmbush 的同两条否决就地兜住，两边不重叠。
        if NextSpellID == ID.Ambush or NextSpellID == -212 or NextSpellID == -213 then
            if not APL:IsMainHandDagger() or NoBackList[CS:UnitNameCached("target") or ""] then
                if NextSpellID == ID.Ambush then
                    NextSpellID = ID.Garrote
                elseif NextSpellID == -212 then
                    NextSpellID = -206   -- 暗影步伏击宏 → 暗影步锁喉宏
                else
                    NextSpellID = -207   -- 纯伏击宏 → 锁喉宏
                end
            end
        end

        -- 后处理：嫁祸替换DI（暗影步后处理设计）
        -- 主循环选定了DI → 嫁祸CD好且有合法焦点且可释放 → 替换为嫁祸，下个tick再放DI
        -- 必须验证：CD就绪 + 合法焦点存在 + 无buff + 组队
        -- 无合法焦点时（独狼打木桩/队友太远）不替换，直接打DI
        if NextSpellID == ID.DeathImprint and tricksBaseReady
            and hasValidFocus
            and ToTDur <= 0 and APL:IsInGroup()
            and not tricksHold then  -- 嫁祸hold区内压制（等饰品触发同步消失窗口）
            NextSpellID = -208  -- 嫁祸宏
        end

        -- 【10-22】潜行死键最终兜底（索菲亚顶层无条件兜底/simc stealth列表模式）：
        -- 消失后潜行中主循环各等能量break/AOE break 漏出时 NextSpellID 落在默认 StartAttack——
        -- 而 6603 宏=/startattack [nostealth]，潜行中按了没有任何动作，表现即「消失后不接技能」。
        -- 单点收口为潜行连招席位：只推潜行技能，绝不推刺骨/死印等破潜技能
        if StealthDur > 0 and VanishCD > CastWindow and NextSpellID == ID.StartAttack then
            NextSpellID = StealthComboFallback()
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("VANISH-COMBO", "最终兜底: 潜行中StartAttack死键→%d", NextSpellID)
            end
        end

        return NextSpellID
    end,
})

-- 测试模式接口（供 DebugLog slash 命令调用）
function LiuyueChrono.Rotations.subtlety:SetForceExecute(enabled)
    _dbg.forceExecute = enabled and true or false
end

function LiuyueChrono.Rotations.subtlety:GetForceExecute()
    return _dbg.forceExecute
end

-- 测试模式：强制模拟Boss场景
function LiuyueChrono.Rotations.subtlety:SetForceBoss(name)
    if name == nil or name == "" or name == "off" then
        _dbg.forceBoss = nil
    else
        _dbg.forceBoss = name
    end
end

function LiuyueChrono.Rotations.subtlety:GetForceBoss()
    return _dbg.forceBoss
end

-- 测试模式：强制AOE敌人数量
function LiuyueChrono.Rotations.subtlety:SetForceAOE(count)
    if count and count > 0 then
        _dbg.forceAOE = count
    else
        _dbg.forceAOE = nil
    end
end

function LiuyueChrono.Rotations.subtlety:GetForceAOE()
    return _dbg.forceAOE
end

-- 测试模式：强制Boss低血量（复现临死兜底爆发）
-- 开低血量时若未单独设过TTD，默认联动强制TTD=10秒（兜底块门槛<=15秒）
function LiuyueChrono.Rotations.subtlety:SetForceBossHp(pct)
    if pct and pct > 0 then
        _dbg.forceBossHp = pct
        if not _dbg.forceBossTTD then
            _dbg.forceBossTTD = 10
        end
    else
        _dbg.forceBossHp = nil
        _dbg.forceBossTTD = nil
    end
end

function LiuyueChrono.Rotations.subtlety:GetForceBossHp()
    return _dbg.forceBossHp
end

function LiuyueChrono.Rotations.subtlety:SetForceBossTTD(sec)
    if sec and sec > 0 then
        _dbg.forceBossTTD = sec
    else
        _dbg.forceBossTTD = nil
    end
end

function LiuyueChrono.Rotations.subtlety:GetForceBossTTD()
    return _dbg.forceBossTTD
end
