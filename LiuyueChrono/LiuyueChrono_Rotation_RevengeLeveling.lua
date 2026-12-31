-- ============================================================
-- 复仇战练级带本专用（防护战士 · 复仇流派）内置输出方案
-- ------------------------------------------------------------
-- 定位：小六月输出助手（LiuyueChrono）内置方案，随内核一起加载，
--   不再作为独立插件安装。用内核的 RegisterRotation 注册方案：
--   姿态判定、目标数判定、安全按键、图标推荐都由内核完成，
--   本文件只负责每帧回答「下一个按哪个键」。
--
-- 为什么不做成导入方案（LYS1）：
--   导入方案跑在受限沙箱里，拿不到 GetShapeshiftForm / 目标数，
--   而复仇战必须切战斗姿态打横扫、按 2 目标以上切顺劈，
--   因此只能做「内置方案」形态（本文件就是这种形态）。
--
-- 专精识别（用户口径 2026-10-28 更新）：
--   「强化复仇」(12799) + 「盾牌掌握」(29599) + 「冷酷突击」(46860) 三个同时点出，
--   才认定为复仇战专精并自动启用本方案；缺一不算。
--   另外「震荡波」(46968) 是深防标志：点出即按深防处理（优先于复仇战判定），
--   自动回落到内核内置防护战循环，避免深防被误判成复仇战。
--   登录、进本、洗点、切双天赋、升级后自动识别，不再需要 /fc use。
--
-- 优先级（用户口径 2026-10-29 更新；不考虑怒气，血性狂暴保留原文的怒气/血量门控）
--   打断：目标可打断读条时最高优先（盾击 72，默认开，只断当前目标）
--   单体：打断 > 横扫（仅多目标）> 血性狂暴 > 盾牌格挡（CD 好就放）> 复仇 > 盾牌猛击
--           > 破甲攻击（不足 5 层时补满，满层最后 5 秒续一次）> 英勇打击
--   多目标：打断 > 横扫 > 血性狂暴 > 盾牌格挡 > 复仇
--           > 破甲攻击（只对当前目标）> 顺劈斩；多目标不打盾牌猛击、不补英勇打击
--   说明：破甲「保留补层」——层数不足时仍插在英勇/顺劈之前补满，补满后只在
--         最后 5 秒续一次；不满足补层条件时自然让位给后面的泄怒技能。
--   法术反射：开关（/fc reflect），垫底——复仇不可用时才放；单体还要盾牌猛击
--         也不可用，多目标没有盾牌猛击，复仇不可用就让给反射。
--   横扫：只在战斗中、多目标时卡 CD 用；先切战斗姿态，下一次按键横扫并切回防御
--         （姿态切换/横扫都不占 GCD）。不再读 DBM 开怪倒计时。
--   破甲攻击：复仇战没有毁灭打击，填充用破甲攻击（Sunder Armor 7386，
--             技能名是「破甲攻击」，施加的 debuff 才叫「破甲」）。
--             开关自动跟随天赋：识别为复仇战就开，普通防战就关；
--             /fc sunder 只做临时覆盖（自动 → 强开 → 强关 → 自动）。
--             开启时先看目标破甲层数：不足 5 层补到 5 层；
--             满 5 层不主动打，只在最后 5 秒续一次。
--   打断：盾击（Shield Bash）3.3.5 有多个 rank，用户口径的 72 只在技能书里
--         确实学会时才用；否则自动解析技能书里当前「盾击」rank，避免高等级
--         角色因为学了 29704 而 IsSpellKnown(72)=false、永远不打断。
--
-- 盾牌格挡的 CD 不是固定 60 秒：
--   基础 60 秒；天赋「盾牌掌握」(29599) −20 秒 → 40 秒；
--   十字军套装（T9 防护）四件套再 −10 秒 → 30 秒。
--   默认口径：点出「盾牌掌握」按 40 秒，没点按 60 秒；
--   检测到十字军四件套再减 10 秒（点出盾牌掌握时 = 30 秒）。
--   天赋是否点出按天赋树 rank 判定（和专精识别同源），不用 IsSpellKnown——
--   被动天赋在部分客户端/私服上查不到，会把 40 秒误报成 60 秒。
--   套装按装备的 ItemSet ID 判定（GetItemInfo 第 16 个返回值），
--   同一套 ID 满 4 件才算四件套生效；10/25 人、普通/英雄、联盟/部落都覆盖。
--   同时读客户端 GetSpellCooldown 的 duration（已算进天赋/套装减免），
--   实测到以后以实测为准，第一次实测后 /fc 会显示「冷却总长 30 秒（实测）」；
--   换天赋/换套装会让旧实测值失效，先按新的默认值显示。
--   盾牌格挡不占 GCD，现在单独占一个席位：CD 好时 GetNextSpell 返回它，
--   按一下只放格挡，图标也显示格挡。这样不再需要「把格挡垫进每个宏」，
--   也就不会出现「主技能没放出去、格挡却放出来了，图标还显示主技能」的错位。
-- ============================================================

-- 本文件是内核内置方案（不再是独立插件），直接从内核环境取 addon 表
local _, LiuyueChrono = ...
local LS = LiuyueChrono
if not LS or not LS.RegisterRotation then
    return
end

local PLAN_ID  = "protection_warrior_revenge"
local SPEC_KEY = "protection_warrior"   -- 内核里防护战的专精键
local CLASS    = "WARRIOR"

-- 技能 ID（3.3.5a 时光服口径）
local S = {
    AutoAttack      = 6603,
    DefensiveStance = 71,
    BattleStance    = 2457,
    Bloodrage       = 2687,
    ShieldBlock     = 2565,
    ShieldBash      = 72,      -- 盾击（用户口径；高等级角色可能学的是 29704，运行时解析）
    ShieldSlam      = 47488,
    Revenge         = 57823,
    HeroicStrike    = 47450,
    Cleave          = 47520,
    SweepingStrikes = 12328,
    SpellReflect    = 23920,
    SunderArmor     = 7386,    -- 破甲攻击（Sunder Armor；debuff 名才是「破甲」）
    GCD             = 61304,
}

local STANCE_BATTLE = 1
local STANCE_DEF    = 2
local SWEEP_PENDING = 3        -- 一次横扫尝试最多等多久（等玩家按「切姿态 -> 横扫」两下）
local SWEEP_SKIP    = 5        -- 尝试失败后先打多久正常循环，避免卡在姿态里

-- 盾牌格挡 CD 的默认口径（只在客户端还没实测到时用于显示/估算）
--   基础 60 秒；盾牌掌握（29599，−20 秒）→ 40 秒；
--   十字军套装（T9 防护）四件套再 −10 秒 → 30 秒。
--   天赋是否点出按天赋树 rank 判定（RefreshTalents 缓存），不用 IsSpellKnown：
--   被动天赋在部分客户端/私服上查不到，会把 40 秒误报成 60 秒。
local SHIELD_MASTERY     = 29599
local SB_CD_BASE         = 60
local SB_CD_MASTERY      = 20
local SB_CD_CRUSADER     = 10
local SB_CD_MIN          = 20   -- 小于 20 秒的 duration 只可能是公共冷却，不当 CD 总长

-- 十字军套装（T9 防护）的 ItemSet ID：869（联盟）/ 870（部落）。
-- T9 的 10/25 人、普通/英雄版本在客户端共用同一个 setID（843-880 段），
-- 所以直接按 setID 计件即可，混穿不同难度也会正常累计到 4 件。
-- 注意：AtlasLoot 里的 3000869 / 3250869 等是它的显示分组 ID，不是客户端 setID，
-- 不要拿来做判定，否则会把 245/258 档的套装漏掉。
local CRUSADER_4P_SETS = {
    [869] = true, [870] = true,
}
local CRUSADER_4P_COUNT = 4

-- ============================================================
-- 席位表（ActionEntries）
-- 每个席位 = 内核安全按钮的一格，**一个席位只放一个技能**：
--   [1] 技能 ID（内核按它匹配 GetNextSpell 的返回；必须是真实存在的法术 ID）
--       推荐按钮的图标：spell 席位直接用这个 ID 的图标；
--       macro 席位才会去解析宏文本里第一个 /cast 的技能名。
--   [2] "macro" / "spell"
--   [3] 宏文本 / 法术名
-- 为什么不再用「一个宏里链多个技能」：
--   宏是「一次按键多技能」，首技能没放出去时会自动落到下一行；
--   内核取图标只认第一个 /cast，于是出现「图标显示主技能、实际放的是兜底技能」。
--   所以除纯 /startattack 的兜底席位外，全部用 "spell"：
--   图标 = 唯一技能 = 按下去实际施放的技能。
-- 姿态/目标数/怒气/冷却都由 GetNextSpell 判断，席位本身不需要任何宏条件。
-- ============================================================
local A = {}

-- 兜底：无目标 / 脱战 / 暂停时只按自动攻击（纯 /startattack，图标=攻击）
A.startattack = {
    S.AutoAttack, "macro",
    "/startattack",
}

-- 从这一版起，所有技能席位一律用 "spell" 类型：**一个席位只放一个技能**。
--   内核给按钮取图标时，spell 席位直接用 [1] 技能 ID 的图标；
--   按下去也只施放这一个技能。因此「图标 = 实际施放」是结构上保证的，
--   不再依赖「宏首行技能恰好放得出去」。
-- 以前用 macro 链（主技能 + 格挡 + 英勇）有两个回避不了的问题：
--   1) 首技能因怒气/CD 没放出去时，后面的格挡/英勇仍会触发，图标却只显示首技能；
--   2) 一次按键放出多个技能，图标只能显示其中一个，怎么排都会有人觉得不对。
-- 盾牌格挡/英勇打击/顺劈斩因此全部拆成独立席位，由 GetNextSpell 决定这一拍按哪个。
A.defensive = {
    S.DefensiveStance, "spell",
    "防御姿态",
}

-- 血性狂暴：怒气 <40 且血量 >=60% 时由 Lua 侧门控
A.bloodrage = {
    S.Bloodrage, "spell",
    "血性狂暴",
}

-- 横扫第一步：切战斗姿态（不占 GCD）
A.battle = {
    S.BattleStance, "spell",
    "战斗姿态",
}

-- 横扫第二步：横扫攻击。放完仍在战斗姿态，下一拍由姿态门推荐「防御姿态」切回。
A.sweep = {
    S.SweepingStrikes, "spell",
    "横扫攻击",
}

-- 法术反射：开关控制（/fc reflect），独立席位，垫底推荐。
A.reflect = {
    S.SpellReflect, "spell",
    "法术反射",
}

-- 打断：盾击（运行时解析实际 rank，写回 [1]）。
-- 按名字施放，客户端自动放当前学到的最高 rank；图标就是盾击。
A.interrupt = {
    S.ShieldBash, "spell",
    "盾击",
}

-- 盾牌格挡：不占 GCD，但独立成一格——CD 好就由 GetNextSpell 推荐，
-- 按一下只放格挡，图标也显示格挡；不会再出现「图标复仇、实际只放出格挡」。
A.shieldblock = {
    S.ShieldBlock, "spell",
    "盾牌格挡",
}

-- 破甲：独立席位，只有破甲开关开启（默认自动跟随天赋）、确实需要补层（不足 5 层，或满层且
-- debuff 剩余 <=5 秒）、且复仇不可用（单体时还要盾牌猛击也不可用）时才由 GetNextSpell
-- 选中（中等优先级）。
A.sunder = {
    S.SunderArmor, "spell",
    "破甲攻击",
}

-- 单体：复仇（占 GCD）。只有 RevengeUsable 通过时 GetNextSpell 才返回本席位。
A.single = {
    S.Revenge, "spell",
    "复仇",
}

-- 盾牌猛击：**仅单体**填充。复仇不可用（没触发/没怒气/CD）时由 GetNextSpell 推荐；
-- 多目标不再推荐盾牌猛击，把 GCD 让给破甲补层和顺劈斩。
A.shieldslam = {
    S.ShieldSlam, "spell",
    "盾牌猛击",
}

-- 英勇打击：单体泄怒兜底（不占 GCD）。复仇/盾牌猛击/破甲补层都放不了时才轮到它；
-- 多目标改用顺劈斩泄怒，不再推荐英勇。已经挂起一次英勇时 GetNextSpell
-- 不会重复推荐，避免一直占着这一拍。
A.heroicstrike = {
    S.HeroicStrike, "spell",
    "英勇打击",
}

-- 多目标：顺劈斩（不占 GCD）。排在复仇/破甲补层之后（多目标不打盾牌猛击），
-- 负责多目标泄怒；挂起后不再重复推荐，把下一拍让给破甲或下一轮，避免一直占着推荐位。
A.aoe = {
    S.Cleave, "spell",
    "顺劈斩",
}

local ACTIONS = {
    A.startattack,
    A.defensive,
    A.bloodrage,
    A.battle,
    A.sweep,
    A.reflect,
    A.interrupt,
    A.shieldblock,
    A.sunder,
    A.single,
    A.shieldslam,
    A.heroicstrike,
    A.aoe,
}

-- ============================================================
-- 配置：并入内核方案配置（LiuyueChronoCommunityDB.specs[PLAN_ID]），
-- 与「专精设置」页、快捷设置面板共用同一份存档，不再单独占 SavedVariables。
-- ============================================================
local DB

local function InitDB()
    local core = _G.LiuyueChronoCommunityDB
    if type(core) ~= "table" then return false end
    core.specs = core.specs or {}
    if type(core.specs[PLAN_ID]) ~= "table" then core.specs[PLAN_ID] = {} end
    DB = core.specs[PLAN_ID]
    if DB.enabled == nil then DB.enabled = true end
    if DB.autoBloodrage == nil then DB.autoBloodrage = true end
    if DB.autoSweeping == nil then DB.autoSweeping = true end
    if DB.autoReflect == nil then DB.autoReflect = true end
    -- autoSunder 是「当前是否打破甲」的派生值，由天赋识别 + sunderOverride 共同决定；
    -- sunderOverride = nil 表示自动（复仇战开 / 普通防战关），true/false 为临时强制。
    if DB.autoSunder == nil then DB.autoSunder = true end
    if DB.autoInterrupt == nil then DB.autoInterrupt = true end
    if DB.autoShieldBlock == nil then DB.autoShieldBlock = true end
    if DB.smartAOE == nil then DB.smartAOE = true end
    if DB.aoeThreshold == nil then DB.aoeThreshold = 2 end
    if DB.autoSelected == nil then DB.autoSelected = false end
    return true
end

-- ============================================================
-- 查询小工具（全部走内核缓存，避免每帧裸调 API）
-- ============================================================
local function Notify(msg)
    if LS.Print then
        LS:Print(tostring(msg))
    end
end

-- ============================================================
-- 天赋判定：什么算「复仇战」/「深防」
-- 用户口径（2026-10-28）：强化复仇 12799 + 盾牌掌握 29599 + 冷酷突击 46860
--   三个同时点出才算复仇战，缺一不算；此外点出震荡波 46968 即判「深防」，
--   深防优先于复仇战判定，自动回落到内核内置防护战循环。
-- 3.3.5 里天赋的每个 rank 是独立 spell，IsSpellKnown 只认具体 rank，
-- 所以优先遍历天赋树按名字找（rank > 0 即算点出，兼容只点 1 点）；
-- 名字匹配不到（私服改过名/取不到名字）再退回 IsSpellKnown 直接查 ID。
-- 结果缓存，只在登录/天赋变动/输入命令时刷新，循环热路径不遍历天赋树。
-- ============================================================
-- 盾牌掌握单独留一份引用：盾牌格挡的默认 CD（40 秒）也按它判定，
-- 和专精识别共用同一个天赋树查询结果，避免两处口径不一致。
local TALENT_SHIELD_MASTERY = { id = SHIELD_MASTERY, fallback = "盾牌掌握" }

local TALENT_REQUIRED = {
    { id = 12799, fallback = "强化复仇" },
    TALENT_SHIELD_MASTERY,
    { id = 46860, fallback = "冷酷突击" },
}
local TALENT_DEEP = { id = 46968, fallback = "震荡波" }

local talentOk = false
local isDeepProtection = false
local hasShieldMastery = false   -- 盾牌掌握（29599）是否点出：决定盾牌格挡默认 40/50/60 秒
local talentMissing = ""
local talentSummary = ""
local talentChecked = false

-- 盾牌格挡 CD 缓存（RefreshTalents 与装备检测都要用，所以提前声明）：
--   sbCdTotal / sbCdMeasured / sbCdNotified 记录最近一次实测；
--   sbEstimateChangedAt 记录「默认值依据」最后一次变化的时间，早于它的旧 CD 不再采信。
local sbCdTotal
local sbCdMeasured
local sbCdNotified
local sbEstimateChangedAt = 0
local hasCrusader4P = false
local crusaderPieces = 0

local function InvalidateShieldBlockCD()
    sbCdMeasured = false
    sbCdTotal = nil
    sbCdNotified = nil
    sbEstimateChangedAt = GetTime()
end

-- 破甲开关默认自动：识别为复仇战专精就开，普通防战就关；
-- sunderOverride 只用于 /fc sunder 的临时强制（nil=自动）。
local function SyncSunder()
    if not DB then return end
    if DB.sunderOverride == nil then
        DB.autoSunder = talentOk and true or false
    else
        DB.autoSunder = DB.sunderOverride and true or false
    end
end

local function TalentDisplayName(t)
    local name = GetSpellInfo and LiuyueChrono.Util.SpellName(t.id)
    if type(name) == "string" and name ~= "" then return name end
    return t.fallback or ("天赋 " .. t.id)
end

local function TalentRank(t)
    local name = TalentDisplayName(t)

    -- 1) 天赋树：按名字找，rank > 0 即点出（能兼容多 rank / 只点 1 点）。
    --    找到同名但 rank=0 时不急着判否，继续走 IsSpellKnown 兜底，
    --    避免天赋树数据没刷新时把「客户端认为已学」误判成没点。
    if type(GetNumTalentTabs) == "function"
        and type(GetNumTalents) == "function"
        and type(GetTalentInfo) == "function" then
        for tab = 1, (GetNumTalentTabs() or 0) do
            for i = 1, (GetNumTalents(tab) or 0) do
                local tName, _, _, _, rank = GetTalentInfo(tab, i)
                if tName == name and (rank or 0) > 0 then
                    return 1
                end
            end
        end
    end

    -- 2) 兜底：IsSpellKnown 直接查 ID
    if type(IsSpellKnown) == "function" then
        local ok, known = pcall(IsSpellKnown, t.id)
        if ok and known then return 1 end
    end
    return 0
end

local function RefreshTalents()
    local parts = {}
    local missing = {}
    local allRequired = true
    for _, t in ipairs(TALENT_REQUIRED) do
        local name = TalentDisplayName(t)
        if TalentRank(t) > 0 then
            parts[#parts + 1] = name .. "√"
        else
            parts[#parts + 1] = name .. "×"
            missing[#missing + 1] = name
            allRequired = false
        end
    end

    -- 盾牌掌握同时决定盾牌格挡的默认 CD：点出 = 40 秒，没点 = 60 秒。
    -- 这里和专精识别同一时刻刷新，登录/洗点/换天赋后自动跟着变。
    -- 天赋状态真的变了才作废旧实测值，避免每次 /fc 重算都清掉实测。
    local hadMastery = hasShieldMastery
    hasShieldMastery = TalentRank(TALENT_SHIELD_MASTERY) > 0
    if hadMastery ~= hasShieldMastery then
        InvalidateShieldBlockCD()
    end

    -- 震荡波 = 深防标志。点出后按深防处理，即使复仇三件套也点满了也不跑复仇循环
    -- （深防 build 与复仇战 build 的区分点就在这里；深防优先，避免误判）。
    local deepName = TalentDisplayName(TALENT_DEEP)
    isDeepProtection = TalentRank(TALENT_DEEP) > 0
    parts[#parts + 1] = deepName .. (isDeepProtection and "√（深防）" or "×")

    talentOk = allRequired and not isDeepProtection
    talentMissing = table.concat(missing, "、")
    talentSummary = table.concat(parts, "｜")
    talentChecked = true
    -- 每次重算天赋都同步破甲：复仇战开、普通防战/深防关；手动强制时以强制值为准。
    SyncSunder()
    return talentOk
end

local function TalentOK()
    if not talentChecked then return RefreshTalents() end
    return talentOk
end

local function AuraRemain(spellID)
    local CS = LS.CombatState
    if not CS then return 0 end
    local remaining = CS:GetBuff("player", spellID, "HELPFUL")
    if type(remaining) ~= "number" then return 0 end
    -- 存在但时间解析失败（-1 哨兵）时按「还挂着」处理，避免重复开横扫
    return LS.Util.Remain(remaining, 8) or 0
end

local function SpellReady(spellID, win, gcdRemain)
    if IsSpellKnown and not IsSpellKnown(spellID) then return false end
    local CS = LS.CombatState
    if not CS then return false end
    -- 和内核内置循环同口径：把公共冷却从技能冷却里扣掉，
    -- 否则「技能已就绪但正处在 GCD 里」会被误判成不可用
    local cd = LS.Util.CD(spellID, gcdRemain)
    if type(cd) ~= "number" then return false end
    return cd <= win
end

-- 盾牌格挡不占 GCD：不能用 SpellReady 扣 GCD，否则真实 CD 还剩一点时
-- 也会被扣成「可用」，推荐出去却按不出。这里只看它自己的真实冷却。
local function ShieldBlockReady(win)
    if IsSpellKnown and not IsSpellKnown(S.ShieldBlock) then return false end
    local CS = LS.CombatState
    if not CS then return false end
    local cd = CS:GetSpellCD(S.ShieldBlock)
    return type(cd) == "number" and cd <= win
end

-- 复仇是触发技：除了 CD，还要看客户端是否真的「可用」（格挡/躲闪/招架后）
local function RevengeUsable(win, gcdRemain)
    if not SpellReady(S.Revenge, win, gcdRemain) then return false end
    if type(IsUsableSpell) ~= "function" then return true end
    local ok, usable = pcall(IsUsableSpell, S.Revenge)
    if not ok then return true end
    return usable and true or false
end

-- ============================================================
-- 破甲：五层监控
-- 破甲 debuff 有几个常见 ID（破甲攻击本体、毁灭打击施加的、以及客户端
-- 直接挂在技能 ID 上的那份），逐个读层数取最大值——和内核复仇战同口径。
-- 满 5 层后不再主动补，只在 debuff 最后 5 秒续一次，避免断破甲。
-- ============================================================
local SUNDER_DEBUFFS     = { 25225, 58567, 7386 }
local SUNDER_MAX_STACKS  = 5    -- 破甲满层
local SUNDER_REFRESH_SEC = 5    -- 满层后最后几秒续一次
local SUNDER_FULL_TIME   = 30   -- 读不到剩余时间时按刚刷新处理（破甲满时长约 30 秒）

-- 返回：层数, 剩余秒数
--   层数取三个 debuff ID 里的最大值，剩余时间跟着「层数最高」的那一条走。
--   debuff 在但时间解析不出来时 GetDebuff 返回 -1，交给 SunderNeeded 按
--   满时长兜底，避免每帧都判成「快到期」而反复补破甲。
local function SunderState()
    local CS = LS.CombatState
    if not CS then return 0, 0 end
    local bestStacks, bestRemain = 0, 0
    for i = 1, #SUNDER_DEBUFFS do
        local remain, count = CS:GetDebuff("target", SUNDER_DEBUFFS[i])
        if type(count) == "number" and count > bestStacks then
            bestStacks = count
            bestRemain = (type(remain) == "number") and remain or -1
        end
    end
    return bestStacks, bestRemain
end

-- 是否需要补破甲：
--   不足 5 层 -> 补到 5 层；满 5 层 -> 只在最后 5 秒续（掉层后按「不足」处理）。
local function SunderNeeded(stacks, remain)
    if stacks < SUNDER_MAX_STACKS then return true end
    if remain == -1 then remain = SUNDER_FULL_TIME end
    return remain <= SUNDER_REFRESH_SEC
end

-- 怒气是否够：客户端 IsUsableSpell 返回布尔（本服不是 1/0），
-- 和 RevengeUsable 同口径，失败时放行交给按钮自己判断。
local function SpellUsable(spellID)
    if type(IsUsableSpell) ~= "function" then return true end
    local ok, usable = pcall(IsUsableSpell, spellID)
    if not ok then return true end
    return usable and true or false
end

-- 英勇打击/顺劈斩是「下一次近战攻击」技能：不占 GCD，按下后会挂起。
-- 已经挂起时 IsCurrentSpell 返回 true，此时不该再重复推荐它，
-- 否则推荐位会被它一直占着，前面的复仇/破甲等 GCD 技能永远轮不到。
local function IsPending(spellID)
    if type(IsCurrentSpell) ~= "function" then return false end
    local ok, current = pcall(IsCurrentSpell, spellID)
    return (ok and current) and true or false
end

local function SunderUsable(win, gcdRemain)
    return SpellReady(S.SunderArmor, win, gcdRemain)
        and SpellUsable(S.SunderArmor)
end

-- ============================================================
-- 打断：盾击
-- 3.3.5 的盾击有多个 rank（72 / 1671 / 1672 / 29704…），用户口径是 72。
-- 高等级角色技能书里学到的往往是 29704，IsSpellKnown(72) 会是 false；
-- 如果只认 72，打断永远不触发。所以按「高 rank → 低 rank」逐个探测，
-- 再用技能书里的「盾击」名字兜底（私服改 ID 也能找到实际 rank）。
-- 只在登录/升级/换天赋时重置缓存，循环热路径不扫技能书。
-- ============================================================
local shieldBashID = S.ShieldBash
local shieldBashResolved = false
local SHIELD_BASH_RANKS = { 29704, 1672, 1671, 72 }

-- 解析结果同时写回 A.interrupt[1]：内核按「推荐 ID == 席位[1]」找按钮，
-- 席位[1] 跟着实际 rank 走才能匹配上；席位[3] 仍是技能名「盾击」，
-- 客户端会按名字施放当前学到的最高 rank，图标也是盾击。
local function SetShieldBashID(id)
    shieldBashID = id
    if A and A.interrupt then A.interrupt[1] = id end
    return id
end

local function IsSpellLearned(spellID)
    if type(IsSpellKnown) ~= "function" then return false end
    local ok, known = pcall(IsSpellKnown, spellID)
    return (ok and known) and true or false
end

-- 在技能书里按名字找盾击。3.3.5 的 bookType 是 "spell"/"pet" 字符串，
-- 部分私服改成 1/2，所以两种都试；找不到返回 nil。
local function FindShieldBashInBook(bookType, targetName)
    if type(GetSpellBookItemName) ~= "function" then return nil end
    for i = 1, 300 do
        local ok, name = pcall(GetSpellBookItemName, i, bookType)
        if not ok or type(name) ~= "string" or name == "" then break end
        if name == "盾击" or (targetName and name == targetName) then
            local id = nil
            if type(GetSpellLink) == "function" then
                local okLink, link = pcall(GetSpellLink, i, bookType)
                if okLink and type(link) == "string" then
                    id = tonumber(link:match("spell:(%d+)"))
                end
            end
            if not id and type(GetSpellBookItemInfo) == "function" then
                local okInfo, a, b = pcall(GetSpellBookItemInfo, i, bookType)
                if okInfo then
                    -- 3.3.5 标准是 spellType, spellID；兼容私服返回顺序相反
                    if type(a) == "number" then id = a
                    elseif type(b) == "number" then id = b end
                end
            end
            if id then return id end
        end
    end
    return nil
end

local function ResolveShieldBashID()
    if shieldBashResolved then return shieldBashID end
    shieldBashResolved = true

    -- 1) 已知 rank 列表：从高到低，第一个「已学」的就是角色当前实际盾击
    for i = 1, #SHIELD_BASH_RANKS do
        if IsSpellLearned(SHIELD_BASH_RANKS[i]) then
            return SetShieldBashID(SHIELD_BASH_RANKS[i])
        end
    end

    -- 客户端里 72 显示的名字（私服改名时也能用这个名字去技能书里找）
    local targetName = nil
    if type(GetSpellInfo) == "function" then
        local ok, name = pcall(GetSpellInfo, S.ShieldBash)
        if ok and type(name) == "string" then targetName = name end
    end

    -- 2) 技能书按名字兜底：先按标准 "spell"，再兼容数字 1
    local id = FindShieldBashInBook("spell", targetName)
    if not id then id = FindShieldBashInBook(1, targetName) end
    if id then return SetShieldBashID(id) end

    -- 都没找到：保持 72；InterruptReady 会因 IsSpellKnown(72)=false 而不推荐，
    -- 避免推荐一个按不出去的技能把循环卡住。
    return SetShieldBashID(S.ShieldBash)
end

local function InterruptReady(win)
    if not shieldBashResolved then ResolveShieldBashID() end
    local CS = LS.CombatState
    if not CS then return false end
    -- 盾击不占 GCD，这里不扣 gcdRemain，只按真实冷却判断
    local cd = CS:GetSpellCD(shieldBashID)
    if type(cd) ~= "number" or cd > win then return false end
    if type(IsSpellKnown) == "function" then
        local ok, known = pcall(IsSpellKnown, shieldBashID)
        if not ok or not known then return false end
    end
    return true
end

local function TargetCastInterruptible()
    if type(UnitCastingInfo) == "function" then
        local name, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if name and not notInterruptible then return true end
    end
    if type(UnitChannelInfo) == "function" then
        local name, _, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        if name and not notInterruptible then return true end
    end
    return false
end

local function InMeleeRange(spellID)
    if type(IsSpellInRange) ~= "function" then return true end
    local name = nil
    if type(GetSpellInfo) == "function" then
        local ok, n = pcall(GetSpellInfo, spellID)
        if ok and type(n) == "string" then name = n end
    end
    if not name then return true end
    local ok, res = pcall(IsSpellInRange, name, "target")
    if not ok then return true end
    return res == 1
end

local function EnemyCount()
    local APL = LS.APL
    if not APL or not APL.GetEnemyCount then return 0 end
    local count = APL:GetEnemyCount(8)
    if type(count) ~= "number" then return 0 end
    return count
end

local function IsAOE()
    local mode = "smart"
    if LS.GetAOEMode then mode = LS:GetAOEMode() end
    if mode == "aoe" then return true end
    if mode == "single" then return false end
    if DB and DB.smartAOE == false then return false end
    return EnemyCount() >= (DB and DB.aoeThreshold or 2)
end

local function HasAttackableTarget()
    if not UnitExists("target") then return false end
    if UnitIsDeadOrGhost("target") then return false end
    return UnitCanAttack("player", "target") and true or false
end

-- ============================================================
-- 盾牌格挡 CD：天赋/套装默认值 + 客户端实测
-- 默认值：基础 60 秒；盾牌掌握 −20；十字军四件套 −10。
--   => 只点盾牌掌握 40 秒；盾牌掌握 + 四件套 30 秒。
-- 套装按装备的 ItemSet ID 判定（GetItemInfo 第 16 个返回值），
-- 同一个 setID 满 4 件才算四件套生效；不再只靠「等客户端实测」。
-- GetSpellCooldown 的 duration 已经算进天赋/套装减免，实测仍优先；
-- 换天赋 / 换套装会让旧实测值失效，先按新的默认值显示。
-- ============================================================
local equipmentScanPending = true   -- 还有物品信息没读到，需要小步重试
local equipmentRetryUntil  = 0      -- 重试截止时间（登录/换装后 20 秒）
local equipmentNextScan    = 0      -- 下一次允许重试的时间（2 秒间隔）
local equipmentMissing     = 0      -- 上一次扫描读不到信息的件数

local function EstimatedShieldBlockCD()
    -- 读 RefreshTalents / RefreshEquipment 缓存的值，不在这里遍历天赋树或装备。
    local cd = SB_CD_BASE
    if hasShieldMastery then cd = cd - SB_CD_MASTERY end
    if hasCrusader4P then cd = cd - SB_CD_CRUSADER end
    if cd < SB_CD_MIN then cd = SB_CD_MIN end
    return cd
end

-- 扫一遍已装备物品，按 setID 统计套装件数。
-- 返回：是否四件套生效, 最佳套装的件数, 读不到物品信息的件数
local function ScanCrusader4P()
    -- 老客户端/魔改客户端若没有这两个接口，直接按「读不到」处理，
    -- 让检测退化为只靠实测，不能因为扫装备把整个循环报错卡死。
    if type(GetInventoryItemLink) ~= "function" or type(GetItemInfo) ~= "function" then
        return false, 0, 1
    end

    local counts = {}
    local missing = 0
    for slot = 1, 19 do
        local link = GetInventoryItemLink("player", slot)
        if link then
            -- GetItemInfo 第 16 个返回值是 ItemSet ID；3.3.5 原版只有 11 个返回值，
            -- 取不到时为 nil，检测自动退化为「只靠实测」，不会报错。
            local name, _, _, _, _, _, _, _, _, _, _, _, _, _, _, setID = GetItemInfo(link)
            if not name then
                missing = missing + 1
            elseif type(setID) == "number" and CRUSADER_4P_SETS[setID] then
                counts[setID] = (counts[setID] or 0) + 1
            end
        end
    end

    local bestCount = 0
    for _, count in pairs(counts) do
        if count > bestCount then bestCount = count end
    end
    return bestCount >= CRUSADER_4P_COUNT, bestCount, missing
end

-- force=true：立即重扫（登录/换装/进本/输入 /fc）；
-- force=false：只在「还没读全」时按 2 秒间隔重试，避免循环热路径反复扫 19 格。
local function RefreshEquipment(force)
    local now = GetTime()
    if not force then
        if not equipmentScanPending or now < equipmentNextScan then
            return hasCrusader4P
        end
    end

    local active, count, missing = ScanCrusader4P()
    equipmentMissing = missing
    equipmentNextScan = now + 2
    -- 登录早期物品缓存可能还没好：缺数据就在 20 秒窗口内继续小步重试。
    equipmentScanPending = missing > 0 and now < equipmentRetryUntil
    crusaderPieces = count

    -- 缺数据时只能确认「有 4 件」，不能确认「没有 4 件」：
    -- 例如刚换上第 4 件、物品信息还没缓存，此时 count 可能只有 3，
    -- 直接判 false 会把四件套误删。保留上一次的 true，等数据读全再更新。
    if active or missing == 0 then
        if active ~= hasCrusader4P then
            hasCrusader4P = active
            -- 四件套状态变了，旧的实测总长立即作废，先按新默认值显示；
            -- 之后新打出的格挡 CD 再覆盖（换装前开始的旧 CD 不采信）。
            InvalidateShieldBlockCD()
        end
    end
    return hasCrusader4P
end

-- 登录/换装/进本后调用：允许接下来 20 秒内重试读取物品信息。
local function MarkEquipmentDirty()
    equipmentScanPending = true
    equipmentRetryUntil = GetTime() + 20
    equipmentNextScan = 0
    RefreshEquipment(true)
end

-- 返回：剩余秒数, CD 总长, 是否实测
local function ShieldBlockCD()
    local remain, total = 0, nil

    -- 只有真的在 CD 上时 duration 才是 CD 总长；就绪时 duration=0，沿用上次的值。
    -- duration >= 20 才认，避免把 1.5 秒公共冷却当成 CD 总长。
    -- start >= sbEstimateChangedAt：换天赋/换套装之前开始的旧 CD 不采信，
    -- 否则刚穿上四件套时会把旧的 40 秒重新记成「实测」。
    if type(GetSpellCooldown) == "function" then
        local ok, start, duration = pcall(GetSpellCooldown, S.ShieldBlock)
        if ok and type(start) == "number" and start > 0
            and type(duration) == "number" and duration >= SB_CD_MIN
            and start >= sbEstimateChangedAt then
            total = duration
            remain = start + duration - GetTime()
            if remain < 0 then remain = 0 end
        end
    end

    if total then
        -- 第一次实测一定要落库（哪怕它和默认预估同为 40 秒）；
        -- 之后只有差 5 秒以上（换套装 / 洗天赋）才重记并提示，
        -- 避免 39.98 / 40.0 这种小数抖动反复刷屏。
        local first = not sbCdMeasured
        local changed = sbCdTotal and math.abs(total - sbCdTotal) >= 5
        if first or changed then
            local rounded = math.floor(total + 0.5)
            sbCdTotal = total
            sbCdMeasured = true
            if sbCdNotified ~= rounded then
                sbCdNotified = rounded
                local extra = ""
                if rounded <= 31 then
                    extra = "（盾牌掌握 + 十字军套装）"
                elseif rounded <= 41 then
                    extra = "（盾牌掌握）"
                elseif rounded <= 51 then
                    extra = "（十字军套装）"
                end
                Notify(string.format("盾牌格挡 CD 实测 %d 秒%s", rounded, extra))
            end
        end
    else
        -- 还没实测到 CD 总长：默认值跟着天赋/套装走，并且每帧重算一次——
        -- 登录早期天赋/物品数据晚到、洗点/换装后，60/40/30 秒能立刻纠正。
        -- 实测过（sbCdMeasured）则沿用实测值，直到换天赋/换套装把它作废。
        if not sbCdMeasured then
            sbCdTotal = EstimatedShieldBlockCD()
        end
        local CS = LS.CombatState
        local cd = CS and CS:GetSpellCD(S.ShieldBlock) or 0
        if type(cd) == "number" and cd > 0 then remain = cd end
    end

    return remain, sbCdTotal, sbCdMeasured
end

-- ============================================================
-- 循环本体：内核每 0.1 秒问一次「下一个按哪个」
-- ============================================================
local sweepPendingUntil = 0
local sweepSkipUntil = 0

local function GetNextSpell()
    if not DB and not InitDB() then return S.AutoAttack end
    if not DB.enabled then return S.AutoAttack end
    -- 未识别到复仇战（三件套不全，或点出震荡波属深防）时不跑复仇战循环
    if not TalentOK() then return S.AutoAttack end
    if not LS.Util or not LS.CombatState then return S.AutoAttack end

    -- 每帧采一次盾牌格挡的真实 CD（60 / 40 / 30 秒），顺便识别换天赋、换套装。
    -- 装备扫描只在登录/换装后的重试窗口里跑，平时这里立即返回，不做 19 格遍历。
    RefreshEquipment()
    ShieldBlockCD()

    local win = LS.Util.CastWindow()
    local gcdRemain = LS.CombatState:GetSpellCD(S.GCD) or 0
    local stance = (GetShapeshiftForm and GetShapeshiftForm()) or 0
    local inCombat = UnitAffectingCombat("player") and true or false
    local hasTarget = HasAttackableTarget()

    -- 0) 打断：最高优先。目标正在读可打断法术、盾击就绪且在 5 码内，
    --    就先把这一拍让给盾击（/fc kick 可关）。盾击占 GCD，所以只推打断席位。
    if DB.autoInterrupt and inCombat and hasTarget
        and TargetCastInterruptible()
        and InterruptReady(win)
        and InMeleeRange(shieldBashID) then
        -- 返回解析后的实际 rank ID（A.interrupt[1] 已同步），
        -- 内核按 ID 找席位；席位是 spell 类型，按名字「盾击」施放最高 rank。
        return shieldBashID
    end

    -- 1) 横扫：只在战斗中、多目标时卡 CD 用（不再读 DBM 开怪倒计时）
    if DB.autoSweeping then
        if AuraRemain(S.SweepingStrikes) > 0 then
            -- 已经挂上横扫 buff：本轮尝试成功，清掉等待状态
            sweepPendingUntil = 0
        elseif SpellReady(S.SweepingStrikes, win, gcdRemain) then
            local now = GetTime()
            -- 一次尝试最多等 SWEEP_PENDING 秒（玩家要按两下：切姿态、横扫）；
            -- 超时还没出 buff 就认为失败，SWEEP_SKIP 秒内先打正常循环。
            if sweepPendingUntil > 0 and now >= sweepPendingUntil then
                sweepPendingUntil = 0
                sweepSkipUntil = now + SWEEP_SKIP
            end

            -- 已经开始尝试就继续打完这套姿态舞，避免目标数抖动把横扫打断
            local want = inCombat
                and (sweepPendingUntil > 0 or (hasTarget and IsAOE()))

            if want and now >= sweepSkipUntil then
                if sweepPendingUntil == 0 then
                    sweepPendingUntil = now + SWEEP_PENDING
                end
                if stance == STANCE_BATTLE then
                    return S.SweepingStrikes
                end
                return S.BattleStance
            end
        end
    end

    -- 2) 姿态门：不在防御姿态一律先切回来
    if stance ~= STANCE_DEF then
        return S.DefensiveStance
    end

    -- 3) 脱战 / 没目标：只按自动攻击
    if not inCombat or not hasTarget then
        return S.AutoAttack
    end

    -- 4) 血性狂暴：怒气 <40、血量 >=60% 才交
    if DB.autoBloodrage
        and (UnitPower("player", 1) or 0) < 40
        and LS.Util.HPPercent("player") >= 60
        and SpellReady(S.Bloodrage, win, gcdRemain) then
        return S.Bloodrage
    end

    -- 5) 盾牌格挡：独立席位，CD 好就推荐（不占 GCD）。
    -- 这一拍按下去只放格挡，图标也显示格挡；下一拍再回到复仇/盾猛等 GCD 技能。
    -- 不再把格挡塞进每个技能的宏里——那样主技能没放出去时格挡仍会触发，
    -- 图标却显示主技能，又变成「图标与实际施放不符」。
    if DB.autoShieldBlock and ShieldBlockReady(win) then
        return S.ShieldBlock
    end

    -- 6) 单体 / 多目标
    --   共同前段：复仇（占 GCD 的主技能，先放）
    --   单体再补盾牌猛击；多目标不打盾牌猛击，直接进破甲补层/顺劈斩
    local aoe = IsAOE()

    local revengeUp = RevengeUsable(win, gcdRemain)
    local slamReady = SpellReady(S.ShieldSlam, win, gcdRemain)
    local slamUp = slamReady and SpellUsable(S.ShieldSlam)

    -- 法术反射垫底：复仇不可用、且（单体时）盾牌猛击也不在就绪窗口，
    -- 才把这一次按键让给反射；多目标没有盾牌猛击，复仇不可用就让给反射。
    -- 它不占 GCD，不会挤掉后面的技能。
    if DB.autoReflect
        and SpellReady(S.SpellReflect, win, gcdRemain)
        and not revengeUp then
        if aoe or not slamReady then
            return S.SpellReflect
        end
    end

    -- 6.1 复仇 -> 盾牌猛击：按「这一拍真的能放出去的下一个 GCD 技能」返回。
    --     盾牌猛击只在单体推荐；多目标跳过它，把 GCD 让给破甲/顺劈。
    if revengeUp then return S.Revenge end
    if slamUp and not aoe then return S.ShieldSlam end

    -- 6.2 破甲：复仇不可用（单体时盾牌猛击也不可用）时补层；满 5 层只在最后 5 秒续一次。
    -- 「保留补层」：不足 5 层时插在顺劈/英勇（都不占 GCD）之前先补满，
    -- 否则破甲会一直被泄怒技能挤掉、等于删掉；补满后自然让位。
    if DB.autoSunder and SunderUsable(win, gcdRemain) then
        local stacks, remain = SunderState()
        if SunderNeeded(stacks, remain) then
            return S.SunderArmor
        end
    end

    -- 6.3 多目标：顺劈斩（不占 GCD）单独成席。
    -- 只有怒气够、且当前没有挂着顺劈时才推荐；挂起后下一拍让给破甲/下一轮，
    -- 避免顺劈一直占着推荐位、永远打不到其他技能。
    if aoe
        and SpellReady(S.Cleave, win, gcdRemain)
        and SpellUsable(S.Cleave)
        and not IsPending(S.Cleave) then
        return S.Cleave
    end

    -- 6.4 单体泄怒：英勇打击（不占 GCD）。多目标用顺劈斩泄怒，不再补英勇。
    -- 已经挂着一次英勇时不再重复推荐，避免它一直占着这一拍。
    if not aoe
        and SpellReady(S.HeroicStrike, win, gcdRemain)
        and SpellUsable(S.HeroicStrike)
        and not IsPending(S.HeroicStrike) then
        return S.HeroicStrike
    end

    -- 实在没技能可放（没怒气/全 CD）：只按自动攻击，不再硬推一个放不出去的技能。
    return S.AutoAttack
end

-- ============================================================
-- 注册方案
-- ============================================================
-- 尽量在注册前就把盾击实际 rank 解析出来，让 A.interrupt[1] 从第一帧起
-- 就是内核能匹配的 ID；解析失败也不要紧，进世界/升级时会重置重试。
ResolveShieldBashID()

LS:RegisterRotation(PLAN_ID, {
    name = "小六月（战士-复仇）",
    meta = {
        class = CLASS,
        tab = 3,                 -- 防护系
        order = 4,               -- 排在内置「防战」之后，做成同专精的第二套方案
        planOrder = 4.5,         -- 输出方案下拉排序（防护战 3 → 旧复仇战 4 → 本方案 4.5）
        hidden = true,           -- 只作为「方案」出现，不冒充一个新的「专精」
        -- 变体方案标记：不抢占 tab3 的「专精自动识别」映射（内核 Registry 用），
        -- 快捷设置面板也靠它沿用防护战的行（否则面板在复仇战方案下会整块隐藏）
        baseSpec = SPEC_KEY,
        label = "复仇战练级带本专用",
        planLabel = "复仇战练级带本专用",
        sqw = 180,
        sqwLabel = "近战180",
    },
    ActionEntries = ACTIONS,
    PlanWarning = function()
        if not TalentOK() then return "缺少复仇战天赋，建议切回防战" end
        if DB and not DB.enabled then return "复仇战已暂停，可用 /fc on 恢复" end
    end,
    GetDefaultConfig = function()
        return {
            enabled = true,
            autoBloodrage = true,
            autoSweeping = true,
            autoReflect = true,
            autoSunder = true,
            autoInterrupt = true,
            autoShieldBlock = true,
            smartAOE = true,
            aoeThreshold = 2,
        }
    end,
    GetNextSpell = GetNextSpell,
})

if LS.Registry and LS.Registry.NotifyChanged then
    LS.Registry.NotifyChanged()
end

-- ============================================================
-- 快捷设置联动（内核「快捷设置」面板的「破甲」「盾击」开关）
-- ------------------------------------------------------------
-- 面板行只在本方案激活时出现（protection_warrior 基础行 + when 过滤），
-- 读写走内核方案配置（LiuyueChronoCommunityDB.specs[PLAN_ID]），和 /fc sunder、
-- /fc kick 以及「专精设置」页共用同一份状态。
--   GetSunder() -> 当前是否打破甲（自动/强制开都算开）
--   SetSunder(on) -> 勾选=开（复仇战下回到自动，非复仇战强制开）；取消=强制关
--   GetInterrupt() -> 当前是否自动盾击
--   SetInterrupt(on) -> 勾选=开、取消=关，与 /fc kick 完全等价
-- 天赋重算不会覆盖手动的「关」，下次勾选即恢复自动。
-- ============================================================
local RevengeWarriorSunder = {}

function RevengeWarriorSunder.GetSunder()
    if not DB and not InitDB() then return true end
    return DB.autoSunder ~= false
end

function RevengeWarriorSunder.SetSunder(on)
    if not DB and not InitDB() then return end
    if not talentChecked then RefreshTalents() end
    if on then
        if talentOk then
            -- 复仇战专精：回到「自动」（自动值就是开），保留跟随天赋的能力
            DB.sunderOverride = nil
        else
            -- 不是复仇战/天赋还没识别出来：显式强制开，避免又被打回自动关
            DB.sunderOverride = true
        end
    else
        DB.sunderOverride = false
    end
    SyncSunder()
    if DB.autoSunder then
        Notify("破甲：开（快捷设置开关）")
    else
        Notify("破甲：关（快捷设置开关，不再主动打破甲）")
    end
end

-- 供内核 UI 动态取（UI 加载早于本插件，必须运行时用全局表查，不能提前缓存）
LS.RevengeWarriorSunder = RevengeWarriorSunder

-- 快捷设置「盾击」开关：直接读写 DB.autoInterrupt，和 /fc kick 同一份状态。
-- 勾选=目标读条可打断时自动盾击（5 码内、只断当前目标）；取消=不再自动打断。
-- 盾击实际 rank（72/1671/1672/29704）仍由循环内的 ResolveShieldBashID 解析，
-- 开关只决定「用不用」，不影响用哪个 ID。
local RevengeWarriorInterrupt = {}

function RevengeWarriorInterrupt.GetInterrupt()
    if not DB and not InitDB() then return true end
    return DB.autoInterrupt ~= false
end

function RevengeWarriorInterrupt.SetInterrupt(on)
    if not DB and not InitDB() then return end
    DB.autoInterrupt = on and true or false
    if DB.autoInterrupt then
        Notify("打断：开（快捷设置开关，目标读条可打断时自动盾击）")
    else
        Notify("打断：关（快捷设置开关，不再自动盾击）")
    end
end

LS.RevengeWarriorInterrupt = RevengeWarriorInterrupt

-- ============================================================
-- 提示 / 方案切换
-- （Notify 定义在上面「查询小工具」里，盾牌格挡实测提示也要用）
-- ============================================================
local function IsOurPlanActive()
    local Registry = LS.Registry
    if Registry and Registry.ResolveActivePlan then
        return Registry.ResolveActivePlan() == PLAN_ID
    end
    local db = _G.LiuyueChronoCommunityDB
    return db and db.selectedPlanBySpec and db.selectedPlanBySpec[SPEC_KEY] == PLAN_ID
end

-- 方案切换后内核会重建按键席位；登录时补一次，防止加载顺序导致席位没换代
-- （内核按键在 PLAYER_ENTERING_WORLD 才建好，所以这里只补一次，成功即不再重复）
local seatsEnsured = false

local function EnsureSeats()
    if seatsEnsured then return end
    local RB = LS.RotationButton
    if not RB or not RB.OnSpecChanged then return end
    if not IsOurPlanActive() then return end
    if InCombatLockdown() then return end
    if pcall(RB.OnSpecChanged, RB, PLAN_ID) then
        seatsEnsured = true
    end
end

-- 同专精多方案时，内核的「天赋树 -> 专精键」表是按 pairs 顺序写的，
-- 本方案和内置防战都挂在 tab 3 上，偶尔会把 tab 3 写成我们的 planId。
-- 那会让自动检测把 selectedSpec 记成方案名（快捷面板等按键名取配置会落空）。
-- 这里把 tab 3 钉回内置专精键，方案选择仍由 selectedPlanBySpec 负责。
local function PinBuiltinSpecMap()
    local Registry = LS.Registry
    if not Registry or not Registry.GetClassSpecMap then return end
    local map = Registry.GetClassSpecMap()
    local byTab = map and map[CLASS]
    if byTab and byTab[3] == PLAN_ID then
        byTab[3] = SPEC_KEY
    end
end

local autoNoticeDone = false
local pausedByTalent = false
-- 用户手动 /fc off 后，本次登录内不再自动抢回方案（重登/改天赋后重新自动识别）
local manualOff = false

local function MaybeAutoSelect()
    if LS.GetManualPlan and LS:GetManualPlan() then return end
    local db = _G.LiuyueChronoCommunityDB
    if not db then return end
    if not DB and not InitDB() then return end

    local _, playerClass = UnitClass("player")
    if playerClass ~= CLASS then return end

    PinBuiltinSpecMap()

    -- 万一内核自动检测先把 selectedSpec 记成了我们的 planId，
    -- 这里把它归位成内置专精键，方案选择改由 selectedPlanBySpec 表达。
    if db.selectedSpec == PLAN_ID then
        db.selectedSpec = SPEC_KEY
        db.selectedPlanBySpec = db.selectedPlanBySpec or {}
        db.selectedPlanBySpec[SPEC_KEY] = PLAN_ID
    end

    -- 先按天赋识别专精：不再等内核把 selectedSpec 更新成 protection_warrior。
    -- 只有三件套（12799+29599+46860）同时点出、且没有震荡波，才自动选中本方案。
    local wasChecked = talentChecked
    local revenge = RefreshTalents()
    if not revenge then
        DB.autoSelected = false
        -- 首次登录时天赋数据可能还没就绪，先不急着回退，等重试帧补判
        if not wasChecked then return end
        -- 之前自动启用过、现在天赋不再满足（洗掉三件套之一，或改成了深防）：
        -- 切回内置防护战，避免深防/普通防战误跑复仇战循环。
        if (db.selectedSpec or "") == SPEC_KEY and IsOurPlanActive()
            and not InCombatLockdown() then
            if LS:SwitchPlan(SPEC_KEY, SPEC_KEY) then
                local why
                if isDeepProtection then
                    why = "检测到震荡波（深防天赋）"
                else
                    why = "未识别到复仇战天赋（缺："
                        .. (talentMissing ~= "" and talentMissing or "—")
                        .. "，需 12799+29599+46860 同时点出）"
                end
                Notify(why .. "，已切回内置防护战。")
            end
        end
        return
    end

    -- 战斗中因为洗天赋被暂停的，天赋补回来后自动恢复
    if pausedByTalent then
        DB.enabled = true
        pausedByTalent = false
    end

    -- 用户手动 /fc off 后保持内置防战，等重登或改天赋再自动识别
    if manualOff then return end

    if IsOurPlanActive() then
        DB.autoSelected = true
        return
    end

    -- 用户在同专精下手动选了别的方案时尊重用户；旧版复仇战方案算自动托管，
    -- 会平滑迁移到本方案。
    local chosen = db.selectedPlanBySpec and db.selectedPlanBySpec[SPEC_KEY]
    if chosen and chosen ~= PLAN_ID and chosen ~= SPEC_KEY
        and chosen ~= "revenge_warrior" then
        return
    end
    -- 用户在输出方案下拉里手动选了「防护战」：退出自动托管，不再抢回
    if chosen == SPEC_KEY and db.autoRevengePlan == false then
        return
    end

    -- 战斗中不切方案（席位表重建要脱战），等事件/重试帧在脱战后补上。
    if InCombatLockdown() then return end

    -- 与内核 TalentCheck 的复仇战托管保持同一目标：切到本方案并置托管标记，
    -- 避免登录/洗点/换天赋后两边来回抢。
    if LS:SwitchPlan(SPEC_KEY, PLAN_ID) then
        db.autoRevengePlan = true
        DB.autoSelected = true
        seatsEnsured = false
        if not autoNoticeDone then
            autoNoticeDone = true
            Notify("已识别复仇战专精（12799+29599+46860），自动启用「复仇战练级带本专用」，破甲默认开启。")
            Notify("切回内置防战：/fc off；查看状态：/fc")
        end
    end
end

-- 登录/进本时内核的专精检测会延迟约 1 秒，天赋数据也可能晚到；
-- 用一个轻量重试帧在脱战后补几次自动识别，成功后 IsOurPlanActive 会直接返回。
local autoRetryElapsed, autoRetryLeft = 0, 0
local autoRetryFrame = CreateFrame("Frame")
-- 2026-10-29 性能（对齐总纲§六「隐藏即停/按需挂绑」）：OnUpdate 改为按需挂载。
-- 原实现加载即常驻 OnUpdate，未识别期每帧空转一次 autoRetryLeft<=0 比较——
-- 对非战士/已识别用户是纯每帧浪费。现仅在 ScheduleAutoDetect 时挂载，
-- 重试次数用尽即 SetScript(nil) 自卸，非识别期零每帧开销。
local function autoRetryOnUpdate(_, elapsed)
    if autoRetryLeft <= 0 then
        autoRetryFrame:SetScript("OnUpdate", nil)
        return
    end
    autoRetryElapsed = autoRetryElapsed + elapsed
    if autoRetryElapsed < 1.5 then return end
    autoRetryElapsed = 0
    autoRetryLeft = autoRetryLeft - 1
    MaybeAutoSelect()
    if autoRetryLeft <= 0 then
        autoRetryFrame:SetScript("OnUpdate", nil)
    end
end

local function ScheduleAutoDetect(times)
    autoRetryElapsed = 0
    autoRetryLeft = times or 6
    autoRetryFrame:SetScript("OnUpdate", autoRetryOnUpdate)
end

-- ============================================================
-- Slash：/fc
-- ============================================================
local function PrintStatus()
    if not DB and not InitDB() then return end
    RefreshTalents()
    local state
    if not DB.enabled then
        state = "|cFFFF5555已暂停|r"
    elseif isDeepProtection then
        state = "|cFF33FF99深防（震荡波已点出，走内置防护战）|r"
    elseif not talentOk then
        state = "|cFFFF5555未识别复仇战|r"
    elseif IsOurPlanActive() then
        state = "|cFF33FF99生效中（自动识别）|r"
    else
        state = "|cFFFFAA00已注册但未选中|r"
    end
    Notify("状态：" .. state
        .. "｜血性狂暴：" .. (DB.autoBloodrage and "开" or "关")
        .. "｜横扫：" .. (DB.autoSweeping and "开" or "关")
        .. "｜法术反射：" .. (DB.autoReflect and "开" or "关")
        .. "｜AOE阈值：" .. tostring(DB.aoeThreshold or 2))

    -- 打断：盾击（显示运行时解析到的实际 rank ID，方便确认不是 72 的空壳）
    ResolveShieldBashID()
    Notify("打断：" .. (DB.autoInterrupt and "开" or "关")
        .. "（盾击 ID " .. tostring(shieldBashID) .. "）")

    -- 破甲：开关 + 当前目标层数 / 剩余时间（五层监控）
    local hasTarget = UnitExists("target") and not UnitIsDeadOrGhost("target")
    local stacks, remain = 0, 0
    if hasTarget then stacks, remain = SunderState() end
    local sunderState
    if not hasTarget then
        sunderState = "无目标"
    elseif stacks >= SUNDER_MAX_STACKS then
        -- 时间读不到（-1）时按刚刷新展示，别让玩家以为马上要断
        local left = (remain == -1) and SUNDER_FULL_TIME or remain
        if left <= SUNDER_REFRESH_SEC then
            sunderState = string.format("已满，剩 %.1f 秒，进入续破甲窗口", left)
        else
            sunderState = string.format("已满，剩 %d 秒，最后 %d 秒续",
                math.floor(left + 0.5), SUNDER_REFRESH_SEC)
        end
    else
        sunderState = "未满，会补到 5 层"
    end
    local sunderMode
    if DB.sunderOverride == nil then
        sunderMode = talentOk and "自动·复仇战专精" or "自动·普通防战"
    elseif DB.sunderOverride then
        sunderMode = "手动强制开"
    else
        sunderMode = "手动强制关"
    end
    Notify("破甲：" .. (DB.autoSunder and "开" or "关")
        .. "（" .. sunderMode .. "）｜当前目标 " .. stacks .. "/5 层（" .. sunderState .. "）")

    -- 专精识别：12799+29599+46860 同时点出 = 复仇战；点出震荡波 46968 = 深防（优先）
    if talentOk then
        Notify("专精识别：|cFF33FF99复仇战（已自动识别）|r｜" .. talentSummary)
    elseif isDeepProtection then
        Notify("专精识别：|cFF33FF99深防（震荡波已点出）|r｜" .. talentSummary)
    else
        Notify("专精识别：|cFFFF5555未识别复仇战|r（缺："
            .. (talentMissing ~= "" and talentMissing or "—") .. "）｜" .. talentSummary)
    end

    -- 盾牌格挡 CD：默认 60 / 40 / 30 秒（天赋 + 十字军四件套），实测优先。
    -- /fc 时强制重扫装备，保证刚换上的四件套立刻反映到「预计」里。
    MarkEquipmentDirty()
    local sbRemain, sbTotal, sbMeasured = ShieldBlockCD()
    local sbSource
    if sbMeasured then
        sbSource = "实测"
    elseif hasCrusader4P and hasShieldMastery then
        sbSource = "预计·盾牌掌握+十字军四件套"
    elseif hasCrusader4P then
        sbSource = "预计·十字军四件套"
    elseif hasShieldMastery then
        sbSource = "预计·盾牌掌握"
    else
        sbSource = "预计·基础"
    end
    if sbRemain and sbRemain > 0 then
        Notify(string.format("盾牌格挡：CD %.1f 秒 / 冷却总长 %d 秒（%s）",
            sbRemain, math.floor((sbTotal or 0) + 0.5), sbSource))
    else
        Notify(string.format("盾牌格挡：就绪 / 冷却总长 %d 秒（%s）",
            math.floor((sbTotal or 0) + 0.5), sbSource))
    end

    -- 十字军套装检测结果：直接说清当前几件、四件套是否生效
    if equipmentMissing > 0 then
        Notify(string.format("十字军套装：读取中（已读到 %d 件，部分装备数据尚未就绪）", crusaderPieces))
    elseif hasCrusader4P then
        Notify(string.format("十字军套装：%d 件（四件套生效，盾牌格挡 −10 秒）", crusaderPieces))
    elseif crusaderPieces > 0 then
        Notify(string.format("十字军套装：%d 件（未满 4 件，四件套未生效）", crusaderPieces))
    else
        Notify("十字军套装：未装备（无四件套效果）")
    end
end

local function HandleSlash(msg)
    if not DB and not InitDB() then return end
    msg = (msg or ""):lower()
    msg = msg:gsub("^%s+", ""):gsub("%s+$", "")

    if msg == "" or msg == "status" then
        PrintStatus()
    elseif msg == "help" then
        Notify("/fc 状态｜登录/进本自动识别复仇战并启用，无需 /fc use｜/fc off 切回内置防战")
        Notify("/fc br 血性狂暴｜/fc sweep 横扫｜/fc reflect 法术反射｜/fc aoe 2~5 修改AOE阈值")
        Notify("/fc sunder 破甲临时覆盖（默认自动跟随天赋）")
        Notify("/fc kick 打断开关（盾击）")
    elseif msg == "use" then
        if not RefreshTalents() then
            local why
            if isDeepProtection then
                why = "已点出震荡波（深防天赋），不启用复仇战循环"
            else
                why = "复仇战天赋不完整（缺："
                    .. (talentMissing ~= "" and talentMissing or "强化复仇/盾牌掌握/冷酷突击")
                    .. "，需 12799+29599+46860 同时点出）"
            end
            Notify("无法启用：" .. why .. "。")
        elseif ((LS:GetManualPlan() and LS:SetManualPlan(PLAN_ID)) or LS:SwitchPlan(SPEC_KEY, PLAN_ID)) then
            DB.autoSelected = true
            manualOff = false
            -- 手动启用也恢复托管：三件套不完整或改成深防后由内核自动回落防护战
            if _G.LiuyueChronoCommunityDB then _G.LiuyueChronoCommunityDB.autoRevengePlan = true end
            seatsEnsured = false
            Notify("已切换到「复仇战练级带本专用」。")
        else
            Notify("切换失败：方案未注册，请检查小六月输出助手版本。")
        end
    elseif msg == "off" then
        manualOff = true
        -- 同时关掉内核的自动托管，避免它下一次检测又把方案切回复仇战
        if _G.LiuyueChronoCommunityDB then _G.LiuyueChronoCommunityDB.autoRevengePlan = false end
        if ((LS:GetManualPlan() and LS:SetManualPlan(SPEC_KEY)) or LS:SwitchPlan(SPEC_KEY, SPEC_KEY)) then
            Notify("已切回内置「防战」方案，本次登录不再自动抢回；重登或改天赋后恢复自动识别。")
        else
            Notify("切换失败：内置方案不可用。")
        end
    elseif msg == "resume" or msg == "on" then
        DB.enabled = true
        Notify("循环已恢复。")
    elseif msg == "pause" or msg == "stop" or msg == "disable" then
        DB.enabled = false
        Notify("循环已暂停，只会 /startattack。")
    elseif msg == "br" then
        DB.autoBloodrage = not DB.autoBloodrage
        Notify("血性狂暴自动释放：" .. (DB.autoBloodrage and "开" or "关"))
    elseif msg == "sweep" then
        DB.autoSweeping = not DB.autoSweeping
        Notify("横扫攻击自动释放：" .. (DB.autoSweeping and "开" or "关"))
    elseif msg == "reflect" or msg == "spellreflect" then
        DB.autoReflect = not DB.autoReflect
        Notify("法术反射自动释放：" .. (DB.autoReflect and "开" or "关")
            .. (DB.autoReflect and "（垫底，复仇不可用时才放；单体还要求盾牌猛击不可用）" or ""))
    elseif msg == "sunder" or msg == "破甲" then
        -- 默认自动跟随天赋，命令只做临时覆盖：自动 → 强制开 → 强制关 → 自动
        if DB.sunderOverride == nil then
            DB.sunderOverride = true
            Notify("破甲：手动强制开（再输入一次切强制关，第三次回到自动）")
        elseif DB.sunderOverride then
            DB.sunderOverride = false
            Notify("破甲：手动强制关（再输入一次回到自动）")
        else
            DB.sunderOverride = nil
            Notify("破甲：回到自动（识别为复仇战专精就开，普通防战就关）")
        end
        SyncSunder()
    elseif msg == "kick" or msg == "interrupt" or msg == "bash" then
        DB.autoInterrupt = not DB.autoInterrupt
        if DB.autoInterrupt then
            Notify("打断开关：开（目标读条可打断时自动盾击，5 码内）")
        else
            Notify("打断开关：关（不再自动盾击）")
        end
    else
        local n = tonumber(msg:match("^aoe%s+(%d+)$"))
        if n then
            if n < 2 then n = 2 elseif n > 5 then n = 5 end
            DB.aoeThreshold = n
            Notify("AOE 阈值已设为 " .. n .. " 个目标。")
        else
            Notify("未知命令，输入 /fc help 查看用法。")
        end
    end
end

SLASH_REVENGEPROT1 = "/fc"
SLASH_REVENGEPROT2 = "/fuchou"
SLASH_REVENGEPROT3 = "/复仇战"
SlashCmdList["REVENGEPROT"] = HandleSlash

-- ============================================================
-- 事件
-- ============================================================
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("CHARACTER_POINTS_CHANGED")
frame:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:SetScript("OnEvent", function(self, event, arg1)
    -- 2026-10-29 性能（对齐总纲§二“非当前专精不运行”）：非战士直接短路。
    -- 本方案是防护战变体，只对战士有意义；非战士（如盗贼）此前仍会 InitDB +
    -- ScheduleAutoDetect(8) 挂约 12 秒重试 OnUpdate。加职业门后非战士零成本。
    local _, playerClass = UnitClass("player")
    if playerClass ~= CLASS then return end
    if not DB then InitDB() end
    if not DB then return end

    if event == "PLAYER_LOGIN" then
        -- 登录后技能书已就绪，重新解析盾击实际 rank；保证随后切换方案、
        -- 内核重建按钮席位时 A.interrupt[1] 已经是实际 ID（如 29704）
        shieldBashResolved = false
        ResolveShieldBashID()
        -- 装备的 ItemSet ID 可能晚于登录才缓存好，先扫一次并允许 20 秒内重试
        MarkEquipmentDirty()
    end

    -- 换装：重扫十字军四件套；四件套状态变化会让旧的格挡 CD 实测失效
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        MarkEquipmentDirty()
        return
    end

    -- 天赋/双天赋/升级变化：重算判定；不达标时正在用的方案要让出来
    if event == "CHARACTER_POINTS_CHANGED"
        or event == "ACTIVE_TALENT_GROUP_CHANGED"
        or event == "PLAYER_LEVEL_UP" then
        -- 升级/换天赋后技能书可能多了盾击的新 rank，重新解析一次
        shieldBashResolved = false
        -- 改天赋视为重新选择流派，清掉 /fc off 的临时锁定，重新自动识别
        manualOff = false
        local ok = RefreshTalents()
        if not ok and IsOurPlanActive() and not (LS.GetManualPlan and LS:GetManualPlan()) then
            local why
            if isDeepProtection then
                why = "检测到震荡波（深防天赋）"
            else
                why = "未识别到复仇战天赋（缺："
                    .. (talentMissing ~= "" and talentMissing or "—")
                    .. "，需 12799+29599+46860 同时点出）"
            end
            if not InCombatLockdown() and LS:SwitchPlan(SPEC_KEY, SPEC_KEY) then
                Notify(why .. "，已切回内置防护战。")
            else
                DB.enabled = false
                pausedByTalent = true
                Notify(why .. "，循环已暂停。")
            end
        end
        -- 达标时立刻重走一次自动识别（内核延迟检测后再补切一次）
        MaybeAutoSelect()
        if ok then ScheduleAutoDetect(3) end
        return
    end

    MaybeAutoSelect()
    if event == "PLAYER_ENTERING_WORLD" then
        -- 登录/进出副本时技能书一定就绪，重新解析一次盾击实际 rank
        shieldBashResolved = false
        EnsureSeats()
        -- 进本/重载界面后重新扫一次装备，四件套状态不依赖上一次会话
        MarkEquipmentDirty()
        -- 内核的专精检测会延迟约 1 秒，这里补几次自动识别，避免抢不到方案
        ScheduleAutoDetect(8)
    end
end)
