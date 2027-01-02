local _, LiuyueChrono = ...

LiuyueChrono.APL = {}
local APL = LiuyueChrono.APL

-- 共享战斗状态
local CS = LiuyueChrono.CombatState

-- 专精循环注册表（由各专精模块经 Registry 注册入口填充）
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

-- 专精 → 所属职业映射已收编至各循环文件 meta.class，经 Registry 派生（见 LiuyueChrono_Registry.lua）；
-- 用于循环调度隔离，防止专精识别未就绪/失败时（selectedSpec 默认 subtlety）把盗贼循环与
-- 盗贼场景规则（Boss策略/消失计划/嫁祸等）泄漏到其它职业。
-- 注：本文件加载早于 Registry，只能在调度时（运行时）动态访问

-- ============================================================
-- 三系合并法术 ID 表
-- ============================================================
local ID = {
    -- 通用
    Ambush = 48691,
    Envenom = 57993,
    Eviscerate = 48668,
    FanOfKnives = 51723,
    Premeditation = 14183,
    Redirect = 1282538,
    Vanish = 26889,
    Shadowstep = 36554,
    Hemorrhage = 48660,
    Garrote = 1284409,        -- 新锁喉（敏锐用）
    GarroteOld = 48676,       -- 老锁喉（刺杀起手流血用）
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
    -- 【已确认 11-06】T9 两件套 proc，buff 名「节能」，ID 67210，IconID 136116，持续 15 秒：
    --   「使下一个技能所消耗的能量减少 40 点」——由割裂每跳几率触发。
    --   （与德鲁伊天赋「清晰预兆 16870」无关，只是暴雪复用了 Clearcasting 光环模板）
    T9Buff = 67210,
    -- 刺杀专用
    Mutilate = 48666,         -- 毁伤
    HungerForBlood = 51662,   -- 血之饥渴（法术）
    HungerForBloodBuff = 63848, -- 血之饥渴 buff
    ColdBlood = 14177,        -- 冷血
    DeadlyPoison = 57970,     -- 致命毒药 debuff
    Extinction = 58427,       -- 灭绝 buff ID（天赋技能ID=58426，玩家身上buff=58427；GetBuff检测用buff ID 58427）
    CoupDeGrace = 37171,      -- coup_de_grace buff：毁伤后毒伤免费(15s)，envenom_after_mutilate_cost=0 判据
    BloodSpatter = 51632,     -- 鲜血飞溅天赋 rank1（「!talent.blood_spatter」门控 + rupture_bleed_multiplier；rank不可读→IsKnown 二元检测）
    BloodSpatter2 = 51633,    -- 鲜血飞溅天赋 rank2
    Kick = 1766,              -- 脚踢
    KickBoss1 = -755,         -- 维扎克斯离目标打断席位（[@boss1] 脚踢，不换当前目标）
    Heroism = 32182,          -- 英勇（急速窗口：刺杀毒伤能量预留放宽检测）
    Bloodlust = 2825,         -- 嗜血（急速窗口：同上）
    Evasion = 26669,          -- 闪避（自动保命）
    Feint = 48659,            -- 佯攻（自动保命，降仇恨）
    CloakOfShadows = 31224,   -- 暗影斗篷（魔法免疫5秒；奥尔加隆大爆炸躲避连招用，时光服ID已确认31224）
    -- 战斗专用
    AdrenalineRush = 13750,   -- 冲动
    KillingSpree = 51690,     -- 杀戮盛筵
    SinisterStrike = 48667,   -- 邪恶攻击
    -- 通用物品/宏占位
    StartAttack = 6603,
    GCD = 61304,
}

APL.ID = ID



-- ============================================================
-- 脚踢打断白名单（Boss战仅打断这些法术）
-- ============================================================
APL.KICK_WHITELIST = {
    ["宁静"]       = true,   -- 德鲁伊
    ["妖术"]       = true,   -- 萨满
    ["变形术"]     = true,   -- 法师
    ["圣光术"]     = true,   -- 骑士
    ["治疗链"]     = true,   -- 萨满
    ["苦修"]       = true,   -- 牧师
    ["愈合祷言"]   = true,   -- 牧师
    ["圣光闪现"]   = true,   -- 骑士
    ["治疗波"]     = true,   -- 萨满
    ["治疗之触"]   = true,   -- 德鲁伊
    ["地狱烈焰"]   = true,   -- 术士
    ["痛苦无常"]   = true,   -- 术士
    ["灼热烈焰"]   = true,   -- 维扎克斯将军（奥杜尔755）：2秒读条漏断灭团；轮流打断门控见下方 VEZAX 模块
}

-- 从「BOSS 技能库」补充关键打断（数据源：LiuyueChrono_BossAbilities 的 interrupts 表，
-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
do
    local DB = LiuyueChrono.BossAbilities
    if DB and DB.interrupts and GetSpellInfo then
        for sid in pairs(DB.interrupts) do
            local nm = GetSpellInfo(sid)
            if nm and nm ~= "" then APL.KICK_WHITELIST[nm] = true end
        end
    end
end

-- ============================================================
-- 维扎克斯将军（奥杜尔755）「灼热烈焰」轮流打断
-- ============================================================
-- 机制：boss 反复读灼热烈焰(2秒可打断)，团队 2-3 近战轮流打断链(1→2→3→回到1…)，漏断基本灭团。
--   脚踢CD 10秒单人盖不住全部读条，故按轮次精准打断：轮到才打、不抢断、不漏断。
-- 计数：双通道，均与当前目标无关 → 切换目标照常计数(对齐 DBM GeneralVezax 纯 CLEU 计数、从不轮询目标)：
--   ①CLEU SPELL_CAST_START 按 spellId==62661 主判(第12位标准零售布局，同 DBM args.spellId)，名字位置无关扫描兜底；
--   ②boss1..5 + target 读条轮询(startTime 标识读条实例)兜底(原仅扫 target → 切目标即丢计数，已修)。
--   两通道按起始时刻邻近去重(同一次读条不重复计数)；任一通道存活计数即存活——名字/签名漂移不会整路失效。
--   (08-11 旧版主通道扫名字在本服未稳定命中，计数静默回退到目标轮询 → 表现为「基于当前目标」；改 ID 主判后修复)
--   与玩家自身状态无关——消失/假死等个人脱战动作不影响计数。进战(ENCOUNTER_START/PLAYER_REGEN_DISABLED)重置。
-- 轮次：当前轮次=(次数-1)%3+1(第1次读条→1打断…第4次→回到1打断)。
-- 配置：vezaxInterruptNum(全局，界面「维扎克斯打断选择器」直接选)：
--   nil/-1=全打(每次读条都打断，兼容单人) | 0=不打断 | 1/2/3=只在轮到该号时打断
APL.VEZAX_FLAME = "灼热烈焰"
APL.VEZAX_FLAME_ID = 62661   -- 灼热烈焰 spellId(标准 WotLK ID，与 DBM GeneralVezax 同源)；CLEU 第12位主判据
APL.VEZAX_BOSS = "维扎克斯将军"
APL.VEZAX_ANIMUS = "萨隆邪铁畸体"   -- H 模式融合体：全场严禁击破萨隆邪铁蒸汽(留作回蓝)，6 块蒸汽聚合召唤出畸体，先杀畸体再杀将军
APL.VEZAX_CYCLE = 3          -- 打断链循环长度(1/2/3 三人轮流)
APL.vezaxCastCount = 0       -- 本场战斗 boss 施放灼热烈焰的次数(双通道派生，进战重置)
APL.VEZAX_NAME_KICK_SEAT = -762   -- 无焦点打断兜底席位(维扎克斯不在 boss1-5 帧/焦点时按名字切目标打断)
APL.VEZAX_FLAME_CASTTIME = 2.0    -- 灼热烈焰读条命中窗口(秒)：IsVezaxFlameCasting 判定用
APL.vezaxFlameCastTime = 0        -- 最近一次检测到灼热烈焰读条的时刻(GetTime 口径，进战重置)
-- 打断优先走 boss1-5 帧 / 焦点（[@bossN]/[@focus] 原地打断，绝不切当前目标）；令牌+焦点都够不到维扎克斯时
--   兜底走 -762「无焦点打断」固定 boss 名静态宏(/target 维扎克斯将军 → /cast 打断技 → /targetlasttarget)。
--   boss 名固定→静态宏可脱战预烘焙进安全侧快照，战内正常触发(绕开战内宏文本锁死)。有焦点走焦点、无焦点走 -762。

-- 双通道计数去重：最近一次已计数读条的时刻(统一 GetTime 口径)——
--   CLEU 战斗日志 timestamp 是「秒」、轮询 UnitCastingInfo startTime 是「毫秒」(魔改客户端零售布局)，
--   两者时基相差上千倍。旧版直接拿各自事件时间戳比 0.5 秒邻近窗口 → 恒判为不同读条 →
--   同一次灼热烈焰被 CLEU 与轮询各计一次(双倍计数) → 轮次 (count-1)%3+1 错乱，实测表现为
--   「第 1 次按轮次打断正确、第 2 次漏断、手动补断后下一次又对上」的漂移(2026-10-11 用户反馈)。
--   改用 GetTime() 统一时基：两通道都在读条起始约 0.15 秒内触发，灼热烈焰两次读条间隔 ≥2 秒，
--   0.5 秒窗口既能把同一次读条的两通道合并、又不会误并相邻两次。
local vezaxLastCountTime = nil
-- 轮询通道：上次看到目标灼热烈焰读条的 startTime(同一次读条内逐帧不重复计数)
local vezaxLastPollStart = nil

local function VezaxCountCast()
    local now = GetTime()
    APL.vezaxFlameCastTime = now   -- 无焦点打断命中窗口：每次检测(去重前)都刷新，覆盖整个 2s 读条
    if vezaxLastCountTime and (now - vezaxLastCountTime) < 0.5 then return end
    vezaxLastCountTime = now
    APL.vezaxCastCount = APL.vezaxCastCount + 1
end

-- 当前灼热烈焰读条轮到几号打断(1/2/3循环)；尚无读条时返回1
function APL:GetVezaxRound()
    local c = APL.vezaxCastCount or 0
    if c <= 0 then return 1 end
    return ((c - 1) % APL.VEZAX_CYCLE) + 1
end

-- 是否应打断当前施法(封装白名单+维扎克斯轮流门控)，盗贼/死亡骑士/战士自动打断共用
-- casting=目标正在读的法术名；inBossFight=是否Boss战。返回 true=推荐打断技(脚踢/心灵冰冻/拳击) / false=不打断
function APL:ShouldKick(casting, inBossFight, castID)
    if not casting then return false end
    if not inBossFight then return true end                    -- 非Boss战：打断所有可打断施法
    local policy=LiuyueChrono.TargetPolicy
    if not castID and policy and policy.IsP7Heal and UnitCastingInfo then
        local name,_,_,_,_,_,_,locked,spell=UnitCastingInfo("target")
        if name==casting and locked==false and policy:IsP7Heal("target",spell) then return true end
    end
    -- 关键技能表（数据驱动，来自 BOSS 技能库的 11 条 interrupt）优先，其次才是手写白名单
    local INT = LiuyueChrono.Interrupt
    local isKey = INT and INT.IsKeyCast and select(1, INT:IsKeyCast(casting, castID))
    if not isKey and not APL.KICK_WHITELIST[casting] then return false end
    if casting == APL.VEZAX_FLAME then                         -- 维扎克斯灼热烈焰：按打断号轮流
        local num = LiuyueChrono:GetConfig("vezaxInterruptNum")
        if num == nil then num = -1 end                        -- 未设置默认全打
        if num == 0 then return false end                      -- 不打断
        if num == -1 then return true end                      -- 全打(不轮流)
        return APL:GetVezaxRound() == num                      -- 1/2/3：轮到才打
    end
    return true                                                -- 其他白名单法术正常打断
end

-- 「离目标」打断检测（2026-10-14 泛化：从“仅维扎克斯 boss1 灼热烈焰”扩到“boss1..5 + focus 上任意白名单可打断法术”，
--   零设置、不换目标即可打断非当前目标的读条 boss；维扎克斯灼热烈焰仍走 ShouldKick 的 1/2/3 轮次门控）：
--   扫描顺序 boss1..boss5（遭遇主体、令牌最稳）→ focus（玩家若设了焦点）。命中条件：单位存在/存活/敌对、
--   非当前目标（是目标则走常规目标打断，避免重复）、正在读 KICK_WHITELIST 法术、notInterruptible 为假、ShouldKick 通过。
--   轮次计数由 CLEU 通道目标无关派生（不锁定维扎克斯也照常计数），故离目标时轮次判断仍准确。
--   notInterruptible 在魔改客户端零售布局为第8位（与各专精打断块同口径）。
local function IsOffTargetKickable(u, allowTarget)
    if not UnitExists(u) or UnitIsDead(u) then return false end
    if not UnitCanAttack("player", u) then return false end       -- 友方（如焦点设成治疗）：跳过
    if not allowTarget and UnitIsUnit(u, "target") then return false end  -- 已是当前目标：走常规目标打断（只打断模式 allowTarget=true 不跳过）
    local c, _, _, _, _, _, cid, ni, spell = UnitCastingInfo(u)
    if not c then
        local channel,_,_,_,_,_,locked,id=UnitChannelInfo(u)
        c,ni,spell,cid=channel,locked,id,nil
    end
    if not c then return false end
    if ni and ni ~= false then return false end                   -- 不可打断
    -- 仅匹配已知治疗者和真实法术编号，避免同名治疗、施法序号误触发。
    local policy=LiuyueChrono.TargetPolicy
    if ni==false and policy and policy.IsP7Heal and policy:IsP7Heal(u,spell) then return true end
    cid=spell or cid
    -- 关键技能表（数据驱动）或手写白名单，二者其一即可
    local INT = LiuyueChrono.Interrupt
    local isKey = INT and INT.IsKeyCast and select(1, INT:IsKeyCast(c, cid))
    if not isKey and not APL.KICK_WHITELIST[c] then return false end
    if not APL:ShouldKick(c, true, cid) then return false end      -- 轮次门控（维扎克斯灼热烈焰 1/2/3）
    return true
end

-- 返回命中的单位令牌（"boss1".."boss5"/"focus"）或 nil。
function APL:GetOffTargetKick(inBossFight)
    if not inBossFight then return nil end
    for i = 1, 5 do
        local u = "boss" .. i
        if IsOffTargetKickable(u) then return u end
    end
    if IsOffTargetKickable("focus") then return "focus" end
    return nil
end

-- 令牌 → 席位ID：boss1..5 = -755..-759，focus = -760（各专精动作表已注册对应 [@令牌] 宏席位）。
local OFFTARGET_KICK_SEATS = { boss1 = -755, boss2 = -756, boss3 = -757, boss4 = -758, boss5 = -759, focus = -760 }

-- 灼热烈焰是否在读条命中窗口内(读条起 VEZAX_FLAME_CASTTIME=2.0 秒)。CLEU 通道派生，目标/框架无关，
--   维扎克斯不在任何单位帧也能感知它读条。vezaxFlameCastTime<=0(未检测到/已进战重置)返回 false。
function APL:IsVezaxFlameCasting()
    local t = APL.vezaxFlameCastTime or 0
    if t <= 0 then return false end
    return (GetTime() - t) < APL.VEZAX_FLAME_CASTTIME
end

-- 无焦点打断兜底席位(-762)：维扎克斯不在 boss1-5 帧/焦点时，令牌+焦点都够不到 → 用固定 boss 名静态宏
--   (/target 维扎克斯将军 → /cast 打断技 → /targetlasttarget)打断。仅在灼热烈焰读条窗口内、且过
--   ShouldKick(1/2/3 轮次门控)时返回 -762，否则 nil。inBossFight=false 直接 nil(非 boss 战不走名字兜底)。
function APL:GetVezaxNameKickSeat(inBossFight)
    if not inBossFight then return nil end
    if not APL:IsVezaxFlameCasting() then return nil end
    if not APL:ShouldKick(APL.VEZAX_FLAME, true) then return nil end
    return APL.VEZAX_NAME_KICK_SEAT
end

-- 当前目标是否为萨隆邪铁畸体（维扎克斯 H 模式融合体；名字判据与 VEZAX_BOSS 同源，时光服名已确认）。
function APL:TargetIsVezaxAnimus()
    if not UnitExists("target") then return false end
    local n = UnitName("target")
    if not n then return false end
    return n == APL.VEZAX_ANIMUS or n:find("畸体") ~= nil
end

-- 返回应下发的席位ID（供各专精打断块直接 return）或 nil。
-- 优先 boss1-5 帧 / 焦点（原地 [@bossN]/[@focus] 打断，绝不切当前目标）；令牌+焦点都够不到维扎克斯时
--   兜底走 -762 名字切目标宏（有焦点走焦点、无焦点走 -762；2026-10-16 用户复测确认老方案不乱切、恢复）。
-- 维扎克斯灼热烈焰特例门控（10-19 用户定案）：离目标五目标打断 + -762 切目标兜底，均仅在「当前目标是萨隆邪铁畸体」
--   (H 模式杀畸体期)才放行。畸体刷新前玩家目标是维扎克斯本身，常规目标打断已覆盖灼热烈焰；此时若放行离目标/切目标
--   打断，boss 帧可能抓到萨隆邪铁蒸汽、或 -762 宏 /targetlasttarget 切回蒸汽 → 打错目标。其它白名单法术不受此门控(保留 10-14 泛化)。
function APL:GetOffTargetKickSeat(inBossFight)
    local token = APL:GetOffTargetKick(inBossFight)
    if token then
        local tc = UnitCastingInfo(token)
        if not tc then tc = UnitChannelInfo(token) end
        if tc == APL.VEZAX_FLAME and not APL:TargetIsVezaxAnimus() then
            return nil   -- 畸体未刷/未锁定：灼热烈焰交给常规目标打断，不走离目标五目标打断
        end
        return OFFTARGET_KICK_SEATS[token]
    end
    if not APL:TargetIsVezaxAnimus() then return nil end   -- 畸体刷新前不走 -762 切目标兜底(防 /targetlasttarget 切回蒸汽)
    return APL:GetVezaxNameKickSeat(inBossFight)
end

-- 兼容旧调用名（返回令牌、truthy）；新代码请用 GetOffTargetKickSeat。
function APL:GetVezaxOffTargetKick(inBossFight)
    return APL:GetOffTargetKick(inBossFight)
end

-- 只打断模式（B方案，2026-10-14）：供“只打断键”(Button6/pressMode4)专用。
--   与 GetOffTargetKick 的唯一区别：**不跳过当前目标**——停手期玩家可能正打畸体/空目标，
--   而维扎克斯恒为 boss1，读灼热烈焰时仍需 [@boss1] 席位一键断、不换目标。
--   仍过 KICK_WHITELIST + ShouldKick(1/2/3 轮次)门控，命中返回席位ID(-755..-760)，否则 nil。
function APL:GetInterruptOnlySeat()
    for i = 1, 5 do
        local u = "boss" .. i
        if IsOffTargetKickable(u, true) then return OFFTARGET_KICK_SEATS[u] end
    end
    -- 焦点：维扎克斯 H 模式停手期不在 boss 帧时由玩家设焦点，[@focus] 原地打断不切目标
    if IsOffTargetKickable("focus", true) then return OFFTARGET_KICK_SEATS.focus end
    -- 无焦点兜底：令牌+焦点都够不到维扎克斯时走 -762 名字切目标宏
    return APL:GetVezaxNameKickSeat(true)
end

do
    local vezaxFrame = CreateFrame("Frame")
    vezaxFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    vezaxFrame:RegisterEvent("ENCOUNTER_START")
    vezaxFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    vezaxFrame:SetScript("OnEvent", function(_, event)
        if event == "ENCOUNTER_START" or event == "PLAYER_REGEN_DISABLED" then
            APL.vezaxCastCount = 0   -- 进战重置计数
            APL.vezaxFlameCastTime = 0   -- 无焦点打断命中窗口一并重置
            vezaxLastCountTime = nil
            vezaxLastPollStart = nil
            return
        end
        if event ~= "COMBAT_LOG_EVENT_UNFILTERED" then return end
        if not CombatLogGetCurrentEventInfo then return end   -- 本客户端缺此API时该通道失效，轮询通道兜底
        -- 战斗外无灼热烈焰可言，直接短路（对齐专精 CLEU 门控，免非战斗场景/关闭态空转）
        if not UnitAffectingCombat("player") then return end
        -- 零分配快速路径（对齐 FireMage/Arms 等专精范式）：先廉价取事件类型，绝大多数 CLEU
        -- 不是 SPELL_CAST_START 立即返回、不建整表；原「先建表后过滤」在团本高频日志下每条都建表→GC 压力
        local _, subEvent = CombatLogGetCurrentEventInfo()
        if subEvent ~= "SPELL_CAST_START" then return end
        -- 命中读条起始才建整表取 spellId(第12位)/法术名（下方 info[12]/info[9..16] 判据完全不变）
        local info = { CombatLogGetCurrentEventInfo() }
        -- 主判据：spellId 恒在第 12 位(标准零售 CLEU 布局)——与本插件 UnholyDK(info[12]==瘟疫)、
        -- BloodDK(castId=info[12])、BeastMastery/Marksmanship(spellID 第12位)生产口径一致，也与 DBM
        -- GeneralVezax(args.spellId==62661) 同源。ID 判据免疫名字漂移/本地化差异；CLEU 与当前目标
        -- 无关 → 切目标照常计数。灼热烈焰为维扎克斯独有法术，无需来源校验。
        if info[12] == APL.VEZAX_FLAME_ID then VezaxCountCast(); return end
        -- 兜底：位置无关扫法术名(防本服把 62661 重编号；名字漂移时此路可能失效，故以 ID 为主判)
        for i = 9, 16 do
            if info[i] == APL.VEZAX_FLAME then
                VezaxCountCast()
                return
            end
        end
    end)
    -- 轮询通道兜底：CLEU 万一被本服吞掉时从读条派生计数(取名与 ShouldKick 同源 UnitCastingInfo)。
    -- 改扫 boss1..5 + target：boss 帧不随当前目标变化 → 兜底也目标无关(原仅扫 target → 切目标丢计数)。
    -- startTime(第4返回值)标识读条实例，3.3.5/正式服两种签名位置一致，同一次读条逐帧不重复计数。
    local pollAcc = 0
    local pollUnits = { "boss1", "boss2", "boss3", "boss4", "boss5", "target" }
    -- 维扎克斯遭遇ID(755，与 UI 层 VEZAX_ID 同源)：轮询兜底仅在该 boss 战激活，非维扎克斯战
    -- 不扫 6 单位（省每 0.15s 6 次 UnitCastingInfo）。CLEU 主通道不依赖 encounterID，故
    -- ENCOUNTER_START 漏发时主通道仍计数，轮询兜底失效可接受（双保险降单保险）。
    local VEZAX_ENC_ID = 755
    vezaxFrame:SetScript("OnUpdate", function(_, elapsed)
        pollAcc = pollAcc + (elapsed or 0)
        if pollAcc < 0.15 then return end
        pollAcc = 0
        if not UnitAffectingCombat("player") then vezaxLastPollStart = nil return end
        -- encounterID 门控：非维扎克斯战跳过轮询（对齐 UI RefreshVezaxSelector 的 755 判据）
        if (LiuyueChrono.currentEncounterID or 0) ~= VEZAX_ENC_ID then vezaxLastPollStart = nil return end
        local seenStart
        for i = 1, #pollUnits do
            local castName, _, _, startTime = UnitCastingInfo(pollUnits[i])
            if castName == APL.VEZAX_FLAME then seenStart = startTime break end
        end
        if seenStart then
            if vezaxLastPollStart ~= seenStart then
                vezaxLastPollStart = seenStart
                VezaxCountCast()
            end
        else
            vezaxLastPollStart = nil
        end
    end)
end

-- ============================================================
-- 活跃姓名板追踪（兼容正式服姓名板系统）
-- 监听 NAME_PLATE_UNIT_ADDED/REMOVED 事件，维护当前可见单位集合
-- 各专精 AOE 计数函数遍历此表而非旧的 nameplate1..40
-- ============================================================
local activePlates = {}      -- unit string -> true
local npFrame = CreateFrame("Frame")
local npRegistered = false

local function TryRegisterNameplateEvents()
    if npRegistered then return end
    local ok1 = pcall(function() npFrame:RegisterEvent("NAME_PLATE_UNIT_ADDED") end)
    local ok2 = pcall(function() npFrame:RegisterEvent("NAME_PLATE_UNIT_REMOVED") end)
    if ok1 or ok2 then
        npRegistered = true
    end
end

TryRegisterNameplateEvents()

npFrame:SetScript("OnEvent", function(self, event, unit)
    if event == "NAME_PLATE_UNIT_ADDED" and unit then
        activePlates[unit] = true
    elseif event == "NAME_PLATE_UNIT_REMOVED" and unit then
        activePlates[unit] = nil
    end
end)

-- 兜底：每 2 秒用 C_NamePlate.GetNamePlates() 同步一次（防止事件漏发）
-- 定时驱动避免常驻每帧 OnUpdate（空闲零每帧开销）。
-- 客户端兼容（实测）：本魔改客户端可能无 C_Timer.NewTicker（仅 C_Timer.After），
-- 故用 After 自我续期等价实现 2s 周期，并加存在性防御，杜绝加载期 nil 调用崩溃。
local function SyncNameplates()
    -- 关闭态零后台（对齐项目「关闭态静默」口径）：插件未启用时 activePlates 无消费方，免每 2s 空转。
    -- 事件通道 npFrame OnEvent 仍独立维护 activePlates，重新启用后下一次 tick 全量补齐。
    if not LiuyueChrono:GetConfig("enabled") then return end
    TryRegisterNameplateEvents()
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local plates = C_NamePlate.GetNamePlates()
        if type(plates) == "table" then
            -- 清空旧数据，用当前可见的姓名板重建
            for u in pairs(activePlates) do activePlates[u] = nil end
            for _, plate in pairs(plates) do
                local owner = plate and (plate.unitFrame or plate.UnitFrame)
                local unit = owner and owner.unit
                if unit then activePlates[unit] = true end
            end
        end
    end
end
-- 优先 NewTicker（万一客户端存在）；本魔改客户端实测无 NewTicker，降级用 After 自我续期。
-- 全程存在性防御：即使 C_Timer 整体缺失也不会加载期 nil 调用崩溃。
if C_Timer and type(C_Timer.NewTicker) == "function" then
    C_Timer.NewTicker(2.0, SyncNameplates)
elseif C_Timer and type(C_Timer.After) == "function" then
    local function SyncNameplatesLoop()
        SyncNameplates()
        C_Timer.After(2.0, SyncNameplatesLoop)
    end
    C_Timer.After(2.0, SyncNameplatesLoop)
end

-- ============================================================
-- 共享辅助函数（供各专精模块调用）
-- ============================================================

-- ============================================================
-- AOE 过滤数据表（对齐 FOHL 圣光之花，用户拍板完全对齐不降维）
-- 四表架构：Count/Dot × PUG/WCL，当前 Count==Dot 同名但独立函数供未来分化
-- ============================================================

-- 遗留兼容：训练假人 + 闪电图腾变体（FOHL 名单外的本地补充）
APL.AOE_IGNORE_NAMES = {
    ["专家的训练假人"] = true,
    ["腐化闪电图腾"] = true,
    ["腐蚀闪电图腾"] = true,
    ["堕落闪电图腾"] = true,
}

-- 注：AOE/DOT 黑白名单只用 LiuyueChrono.Blacklists（圣光之花 1.03 明文数据），
-- 不再在本文件里重复维护 AOE_COUNT_PUG / AOE_COUNT_WCL / AOE_SPECIAL_BLACKLIST。

-- AOE 计数忽略的生物类型（各专精共用）：图腾/气体云/小动物类单位不参与 AOE 决策。
-- ❗安全红线：绝不排除「机械/元素」——米米尔隆、XT-002 等机械 Boss 属机械类。
APL.AOE_IGNORE_CREATURE_TYPES = {
    ["图腾"] = true, ["Totem"] = true,
    ["气体云"] = true, ["Gas Cloud"] = true,
    ["小动物"] = true, ["Critter"] = true,
}

-- 过滤模式（对齐 FOHL Lun_WCL_CurrentMode）：
--   "off"      = 不过滤（全部计入）
--   "wcl"      = PUG-60 静态表（默认，FOHL 实际运行口径）
--   "bossonly" = 仅计 Boss（非 Boss 单位全部排除）
-- 注：FOHL 的 "ncl" 模式依赖 NoWCL 外部插件，我们不引入，用 BossStrats per-boss 豁免替代
APL.aoeFilterMode = "wcl"

-- GUID 静态缓存（名字/类型在单位生命周期内恒定）
-- 内存护栏：超 800 条整体清空重填
local aoeIgnoreCache = {}
local aoeIgnoreCacheN = 0

function APL:SetAOEFilterMode(mode)
    APL.aoeFilterMode = mode or "wcl"
    aoeIgnoreCache = {}
    aoeIgnoreCacheN = 0
end

-- 弗蕾亚条件排除（自然协调 buff 存在时不计入 AOE，对齐 FOHL Lun_IsConditionalBlacklistUnit）
local function isFreyaConditional(u)
    if UnitName(u) ~= "弗蕾亚" then return false end
    for i = 1, 40 do
        local name = UnitBuff(u, i)
        if not name then break end
        if name == "自然协调" then return true end
    end
    return false
end

-- per-boss 豁免（BossStrats[encID].aoeCountExempt / aoeCountExclude）
-- 替代 FOHL 的 NoWCL 动态 per-boss NPC ID exempt/exclude，用名字键实现
local function getBossExemption(nm)
    if not nm then return nil end
    local BS = LiuyueChrono.BossStrats
    local encID = LiuyueChrono.currentEncounterID
    if not BS or not encID or encID <= 0 then return nil end
    local cfg = BS[encID]
    if not cfg then return nil end
    if cfg.aoeCountExempt and cfg.aoeCountExempt[nm] then return false end
    if cfg.aoeCountExclude and cfg.aoeCountExclude[nm] then return true end
    return nil
end

-- 单位是否应从 AOE 计数中排除（各专精共用谓词）
-- 优先级：弗蕾亚条件 > 模式off > per-boss豁免 > 名字黑名单 > 生物类型
function APL:IsAOEIgnoredUnit(u)
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.IgnoreActor and policy:IgnoreActor(u,"aoe") then return true end
    -- 弗蕾亚条件（不缓存，buff 可变）
    if isFreyaConditional(u) then return true end

    local mode = APL.aoeFilterMode or "wcl"
    if mode == "off" then return false end
    if mode=="bossonly" and policy and policy.BossIdentity then
        local answer=policy:BossIdentity(u)
        if answer~=nil then return not answer end
    end

    local nm = UnitName(u)

    -- per-boss 豁免（不缓存，遭遇可变）
    local exemption = getBossExemption(nm)
    if exemption ~= nil then return exemption end

    -- GUID 缓存（静态名字/类型判定）
    local guid = UnitGUID(u)
    if guid then
        local cached = aoeIgnoreCache[guid]
        if cached ~= nil then return cached end
    end

    local result = false
    if mode == "bossonly" then
        -- 仅计 Boss：非 Boss 单位全部排除
        local isBoss = false
        for i = 1, 5 do
            if UnitIsUnit(u, "boss" .. i) then isBoss = true; break end
        end
        if not isBoss then isBoss = (UnitClassification(u) == "worldboss") end
        result = not isBoss
    else
        -- wcl 模式：圣光之花名单（Blacklists.aoeIgnore，82 条）+ 本地补充 + 生物类型
        local BL = LiuyueChrono.Blacklists or {}
        local listed = (BL.aoeIgnore and nm and BL.aoeIgnore[nm]) or (nm and APL.AOE_IGNORE_NAMES[nm])
        if listed then
            result = true
        else
            local ct = UnitCreatureType(u)
            if ct and APL.AOE_IGNORE_CREATURE_TYPES[ct] then result = true end
        end
    end

    if guid then
        aoeIgnoreCache[guid] = result
        aoeIgnoreCacheN = aoeIgnoreCacheN + 1
        if aoeIgnoreCacheN > 800 then aoeIgnoreCache = {}; aoeIgnoreCacheN = 0 end
    end
    return result
end

-- DOT 过滤谓词：用圣光之花的 dotIgnore（60 条），与 AOE 计数名单分离
-- 对齐 FOHL Lun_IsUnitInDotBlacklist（Count/Dot 独立架构）
function APL:IsDotIgnoredUnit(u)
    local policy = LiuyueChrono.TargetPolicy
    if policy and policy.IgnoreActor and policy:IgnoreActor(u,"dot") then return true end
    if policy and policy.IsKologarnPart and not policy:IsKologarnPart(u) then return true end
    local nm = UnitName(u)
    if not nm then return false end
    local BL = LiuyueChrono.Blacklists or {}
    if BL.dotIgnore and BL.dotIgnore[nm] then return true end
    if APL.AOE_IGNORE_NAMES[nm] then return true end
    local ct = UnitCreatureType(u)
    if ct and APL.AOE_IGNORE_CREATURE_TYPES[ct] then return true end
    return false
end
-- ============================================================
-- 共享流血 debuff 表（对齐 FOHL Lun_SharedBleedSpellIds）
-- Mangle猫/熊 + 创伤/血之狂暴类：同类增伤 debuff 不叠加，只需一个在目标身上
-- 用途：猫德/敏锐贼判断是否需补流血增伤（他人已上则不重复）
-- ============================================================
APL.SharedBleedSpellIds = {
    [48566] = true, [33983] = true,  -- Mangle（猫）各等级
    [48564] = true, [33987] = true,  -- Mangle（熊）各等级
    [46854] = true, [46855] = true, [46856] = true, [46857] = true,  -- 创伤/血之狂暴类
}

-- 目标身上是否有任意共享流血增伤 debuff（不限来源）
function APL:HasSharedBleed(u)
    for i = 1, 40 do
        local name, _, _, _, _, _, _, _, _, spellId = UnitDebuff(u, i)
        if not name then break end
        if spellId and APL.SharedBleedSpellIds[spellId] then return true end
    end
    return false
end

-- dist 形参当前不参与判定（历史遗留，09-14 猫德 AOE 半径核对时查实）：实际口径统一是
-- CheckInteractDistance(u, 3)，即 3.3.5 的 8 码交互距离档。各专精传入的 5/8/10 一律
-- 按 8 码处理（猫德旧口径的 getAOECount(8) 正好同口径）。
-- 不要贸然让 dist 生效：3.3.5 没有「单位是否在任意 X 码内」的通用 API，
-- CheckInteractDistance 只有 8/9/28/30 几档固定索引，无法精确表达 5 或 10——
-- 传 10 的专精（占大多数）会被迫落到 28 码档，AOE 判定瞬间暴宽；
-- 传 5 的盗贼也只能拿到 8 码，改了等于没改。要真做分档得换 IsSpellInRange/
-- IsItemInRange 逐个技能探测，成本与误判风险都远高于收益。
function APL:GetEnemyCount(dist)
    -- 单体输出键（09-29 三键并联）：强制单体型按次生效，计数恒0，
    -- 集中压制所有计数口径的智能AOE门控（含各专精未逐处注入的次要档位）。
    -- 已重构到 GetAOEMode 形态的专精只在 smart 档读计数（此时本门控天然不生效）。
    -- ❗场景机制判定（Boss 灵体窗/小怪波到位/爆发压制窗口等）请改用
    -- GetEnemyCountRaw——那些是 Boss 时序不是 AOE 循环决策，不该被单体键掐掉。
    if LiuyueChrono:IsForceSingle() then return 0 end
    return APL:GetEnemyCountRaw(dist)
end

-- 原始计数（不受按次模式影响）：口径与 GetEnemyCount 完全一致，仅少了强制单体门。
-- 供两类调用方使用：①场景机制判定（冰DK 山猫灵体窗 AOECount≥2、加亚莱龙鹰小怪波、
-- SceneBurstHold 等）；②已用 GetAOEMode() 显式决议模式的专精（模式判定不再依赖计数被抽掉）。
-- 性能（2026-10-29 周期性卡帧排查）：
--   ① tick 级结果缓存——同一 GetTime 内重复调用直接复用结果。主循环 0.1s 评估档内
--      多个消费点（AOE 判定/场景机制/智能模式）常重复调用，旧实现每次都全量遍历
--      activePlates × 5 次原生 API；镜头移动时可见姓名板数放大，这里是遍历成本随
--      画面单位数线性增长的放大器。决策新鲜度口径不变（0.1s 评估档内世界状态本就同一帧）。
--   ② counted 去重表跨调用复用（wipe 清空），消除每 tick 建表的 GC 压力。
local enemyCountCache = {}      -- dist -> { t = GetTime(), n = count }
local enemyCountCounted = {}    -- GUID 去重表（复用，不再每次新建）
function APL:GetEnemyCountRaw(dist)
    -- V2 平台层（2026-10-28）：三源合一（姓名板 + boss 框架部件 + 队友目标），
    -- 按 GUID 去重、10 码口径、AOE 忽略名单（含条件黑名单）。
    -- 关键收益：科隆加恩左右臂这类"不占 boss 令牌、名字也不在 BOSS 名单"的部件
    -- 能被计入，30+ 专精的智能 AOE 门控无需逐个改动即生效。
    -- V2 关闭或异常时回落到旧口径（下方原实现），保证极端情况下行为不变。
    local V2 = LiuyueChrono.V2
    if V2 and V2.Enemies and V2.Enemies.IsActive and V2.Enemies:IsActive() then
        return V2.Enemies:Count(dist)
    end
    local now = GetTime()
    local dkey = dist or 0
    local cached = enemyCountCache[dkey]
    if cached and cached.t == now then return cached.n end
    if not cached then cached = {}; enemyCountCache[dkey] = cached end
    for k in pairs(enemyCountCounted) do enemyCountCounted[k] = nil end
    local count = 0
    for u in pairs(activePlates) do
        if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
            if CheckInteractDistance(u, 3) then
                if not APL:IsAOEIgnoredUnit(u) then
                    local guid = UnitGUID(u)
                    if guid and not enemyCountCounted[guid] then
                        enemyCountCounted[guid] = true
                        count = count + 1
                    end
                end
            end
        end
    end
    cached.t = now
    cached.n = count
    return count
end

-- 暴露给各专精模块直接遍历（避免每个模块重复实现）
APL.activePlates = activePlates

-- 宽源计数（对齐 MultiDotTracker 扫描口径）：姓名板之外的 boss 框架部件（米米尔隆 P4 三部件合体后
-- 常无姓名板、也不一定占满 boss1-5 令牌）靠 target/focus/boss1-5/pettarget/全团目标(raidNtarget) 兜出来。
-- GUID 去重 + 可攻击/存活/距离内过滤 + AOE_IGNORE_NAMES 排除，返回 dist 码内敌对单位数。
-- 距离口径对齐 MDT：CheckInteractDistance(u,3)(≈8码)命中即算，否则用 UnitPosition 世界坐标精确判 dist 码。
-- ★仅供 boss 框架部件型场景（strategy.aoeCountMaxTokens，如米米尔隆754）使用；科隆加恩那类"含无效碎石
-- 小怪"的场景仍走纯令牌(aoeByBossTokens)，勿用本函数（会把碎石/无效小怪算进来导致计数虚高误开AOE）。
-- 宽源扫描 per-frame 缓存（2026-10-30）：本函数每次调用都全量遍历 target/focus/boss1-5/
-- pettarget/raid1-40 target/nameplate1-40（25人团一趟~70次 UnitExists/UnitGUID），而
-- GetSceneEnemyCount + GetSceneAOEOverride + 各专精场景块每 tick 会重复调用 2~3 次。
-- 与 GetEnemyCountRaw 同款：GetTime() 每帧恒定 → wc.t==now 命中即复用本 tick 内结果，
-- 跨帧自动失效重扫（数据新鲜度与逐 tick 重扫完全一致）。零行为改动、零新增每帧开销。
local wideScanCache = {}   -- dist -> { t=GetTime(), n=count, names=names }
function APL:GetEnemyCountWide(dist)
    dist = dist or 10
    local now = GetTime()
    local wc = wideScanCache[dist]
    if wc and wc.t == now then return wc.n, wc.names end
    local count = 0
    local counted = {}
    local names = {}
    -- 距离口径：CheckInteractDistance(u,3)(≈8码)命中即算；8~10码带本服 UnitPosition 读不到敌方坐标
    -- (target 恒 nil)，改用 IsItemInRange(10码物品)精确补判(≤10码含10)——同 FrostMage:IsShortRange。
    -- 注：dist 形参保留兼容调用方，实际近档判据固定为10码物品射程(本服唯一可靠的8码以上档)。
    local MELEE_RANGE_ITEM = 9606  -- 树人缪塞克容器(LibRangeCheck HarmItems[10]，射程10码)
    local function inRange(u)
        if CheckInteractDistance(u, 3) then return true end
        if IsItemInRange and not (InCombatLockdown and InCombatLockdown())
        and (select(2, pcall(IsItemInRange, MELEE_RANGE_ITEM, u)) == true) then return true end
        return false
    end
    local function consider(u)
        if not u or not UnitExists(u) then return end
        -- 性能(B0/2026-10-28)：GUID 去重提前到 UnitExists 之后。团队里多名队友常盯同一 boss，
        -- 重复的存活单位由旧序 4 次 API(Exists→CanAttack→IsDead→GUID) 降到 2 次(Exists→GUID)。
        -- 行为等价：counted[] 仍只在通过全部过滤后标记，计数/名字集合与顺序不变，仅省去重复单位的后续 API。
        local key = UnitGUID(u) or u
        if counted[key] then return end
        if not UnitCanAttack("player", u) or UnitIsDead(u) then return end
        local nm = UnitName(u)
        if APL:IsAOEIgnoredUnit(u) then return end
        if not inRange(u) then return end
        counted[key] = true
        count = count + 1
        names[#names + 1] = nm or (u .. "?")
    end
    consider("target")
    consider("focus")
    for i = 1, 5 do consider("boss" .. i) end
    if UnitExists("pet") then consider("pettarget") end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members > 1 then
        local prefix = IsInRaid() and "raid" or "party"
        for i = 1, members - 1 do consider(prefix .. i .. "target") end
    end
    for u in pairs(activePlates) do consider(u) end
    -- 姓名板原始令牌兜底（activePlates 靠事件维护可能滞后；对齐 MDT 的 nameplate1..40 fallback）
    for i = 1, 40 do consider("nameplate" .. i) end
    if not wc then wc = {}; wideScanCache[dist] = wc end
    wc.t = now; wc.n = count; wc.names = names
    return count, names
end

-- 存活 Boss 框架令牌数（boss1-5：UnitExists+未死+可攻击）：多Boss同场的通用口径
-- （科隆加恩本体+左右臂=3、双子=2；钢铁议会休眠本体不可攻击不计入）。2026-10 抽公共 helper。
function APL:GetAliveBossTokens()
    local n = 0
    for i = 1, 5 do
        local u = "boss" .. i
        if UnitExists(u) and not UnitIsDead(u) and UnitCanAttack("player", u) then n = n + 1 end
    end
    return n
end

-- 按名字集合宽源扫描计数（2026-10-24）：GUID去重、存活可攻击、不做距离过滤（boss部件模型大，
-- 中心点常超近战码距，距离过滤会漏计）。用于 boss 部件不占 boss1-5 框架帧的场景——科隆加恩左右臂
-- 在本服常不占令牌，靠客户端名「科隆加恩/左臂/右臂」兜出真实在场数。扫描源对齐 GetEnemyCountWide：
-- target/focus/boss1-5/pettarget/全团目标(raidNtarget)/activePlates/nameplate1-40。
local namedScanCache = setmetatable({}, { __mode = "k" })   -- names表(弱键) -> { t=GetTime(), n=count }；弱键防策略表回收后残留
function APL:CountNamedUnits(names)
    if not names then return 0 end
    local now = GetTime()
    local nc = namedScanCache[names]
    if nc and nc.t == now then return nc.n end
    local nameSet = {}
    for _, nm in ipairs(names) do nameSet[nm] = true end
    local seen, n = {}, 0
    local function consider(u)
        if not u or not UnitExists(u) then return end
        -- 性能(B0/2026-10-28)：GUID 去重提前（同上）。重复的存活部件名单位由 6 次 API 降到 2 次。
        -- 行为等价：seen[] 仍只在通过 CanAttack/存活/名字命中后标记，计数 n 不变。
        local key = UnitGUID(u) or u
        if seen[key] then return end
        if not UnitCanAttack("player", u) or UnitIsDead(u) then return end
        local nm = UnitName(u)
        if not nm or not nameSet[nm] then return end
        local policy=LiuyueChrono.TargetPolicy
        if policy and policy.IgnoreActor and policy:IgnoreActor(u,"aoe") then return end
        seen[key] = true
        n = n + 1
    end
    consider("target")
    consider("focus")
    for i = 1, 5 do consider("boss" .. i) end
    if UnitExists("pet") then consider("pettarget") end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members > 1 then
        local prefix = IsInRaid() and "raid" or "party"
        for i = 1, members - 1 do consider(prefix .. i .. "target") end
    end
    for u in pairs(activePlates) do consider(u) end
    for i = 1, 40 do consider("nameplate" .. i) end
    if not nc then nc = {}; namedScanCache[names] = nc end
    nc.t = now; nc.n = n
    return n
end

-- boss 分类判定（复刻 MultiDotTracker Utils.IsBoss 口径，2026-10-24）：
-- 部件型 boss（科隆加恩左右臂）不占 boss1-5 令牌、名字也不可靠（连 MDT 的 boss 表都只登记本体名，
-- 不含左右臂），但它们都是骷髅级/worldboss 分类；碎石等无效小怪是 elite/普通分类 → 天然排除。
-- MDT 的 A 框正是靠这套分类只显示本体+左右臂=3、不含碎石，故此处照搬其判定维度。
local function IsBossClassUnit(u)
    if not u or not UnitExists(u) then return false end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.BossIdentity then
        local answer=policy:BossIdentity(u)
        if answer~=nil then return answer end
    end
    if UnitIsBossMob and UnitIsBossMob(u) then return true end
    for i = 1, 5 do
        if UnitIsUnit(u, "boss" .. i) then return true end
    end
    local c = UnitClassification(u)
    if c == "worldboss" or c == "rareelite" or c == "rare" then return true end
    -- 2026-10-28：删掉 UnitLevel==-1 判据——本服小怪 Level 也是 -1（与 IsTargetBossUnit 同一坑），
    -- 会把小怪算成 boss 部件，让科隆加恩这类按部件计数的场景虚高。改用血量地板 200 万兜底。
    if (UnitHealthMax(u) or 0) >= 2000000 then return true end
    return false
end

-- 按 boss 分类宽源计数（复刻 MDT 扫描口径，2026-10-24）：枚举 target/focus/boss1-5/pettarget/
-- 全团目标(raidNtarget)/C_NamePlate 姓名板(namePlateUnitToken)/nameplate1-40，GUID 去重、存活可攻击，
-- 只数 boss 分类单位、不做距离过滤（boss 部件模型大，中心点常超近战码距，8 码距离过滤会漏计——
-- 这正是左右臂被 GetEnemyCountRaw 漏掉的根因之一）。仅 boss 部件型场景（strategy.aoeByBossTokens，
-- 如科隆加恩749）调用；纯自研口径，不依赖 MultiDotTracker 是否安装。
local bossPartsCache = { t = 0, n = 0 }   -- 单槽：无参函数，per-frame(GetTime())缓存，同 tick 内重复调用命中
function APL:CountBossParts()
    local now = GetTime()
    if bossPartsCache.t == now then return bossPartsCache.n end
    local seen, n = {}, 0
    local function consider(u)
        if not u or not UnitExists(u) then return end
        -- 性能(B0/2026-10-28)：GUID 去重提前到 IsBossClassUnit 之前——后者含 UnitIsBossMob+
        -- 5×UnitIsUnit+UnitClassification+UnitLevel(最多 8 次原生调用)，是本家族最贵的一环。重复的
        -- boss 部件由 ~12 次 API 降到 2 次。行为等价：seen[] 仍只在通过 CanAttack/存活/boss分类后标记，n 不变。
        local key = UnitGUID(u) or u
        if seen[key] then return end
        if not UnitCanAttack("player", u) or UnitIsDead(u) then return end
        if not IsBossClassUnit(u) then return end
        seen[key] = true
        n = n + 1
    end
    consider("target")
    consider("focus")
    for i = 1, 5 do consider("boss" .. i) end
    if UnitExists("pet") then consider("pettarget") end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members > 1 then
        local prefix = IsInRaid() and "raid" or "party"
        for i = 1, members - 1 do consider(prefix .. i .. "target") end
    end
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in pairs(plates) do
                local owner = plate and (plate.unitFrame or plate.UnitFrame)
                consider(plate and (plate.namePlateUnitToken or (owner and owner.unit)))
            end
        end
    else
        for i = 1, 40 do consider("nameplate" .. i) end
    end
    for u in pairs(activePlates) do consider(u) end
    bossPartsCache.t = now; bossPartsCache.n = n
    return n
end

-- MDT 同款 Boss 部件诊断（2026-10-25，/lyc parts 调用）：枚举口径与 CountBossParts 完全一致，
-- 但逐条返回记录（名字+血量%+发现来源），供与 MultiDotTracker 的 A 框并排对照，确认
-- 「我们和 MDT 看到的是否同样几个部件」。只读诊断：不写任何战斗状态、不影响 GetNextSpell
-- 决策。返回按首次发现顺序的记录数组，每条 {name, pct, hp, hpMax, sources={来源标签=true}}。
function APL:DumpBossParts()
    local seen, order = {}, {}
    local function consider(u, srcLabel)
        if not u or not UnitExists(u) then return end
        if not UnitCanAttack("player", u) or UnitIsDead(u) then return end
        if not IsBossClassUnit(u) then return end
        local key = UnitGUID(u) or u
        local rec = seen[key]
        if not rec then
            local hp = UnitHealth(u) or 0
            local hpMax = UnitHealthMax(u) or 0
            rec = {
                name = UnitName(u) or "?",
                pct = (hpMax and hpMax > 0) and math.floor(hp / hpMax * 100 + 0.5) or -1,
                hp = hp, hpMax = hpMax,
                sources = {},
            }
            seen[key] = rec
            order[#order + 1] = rec
        end
        rec.sources[srcLabel] = true
    end
    consider("target", "当前目标")
    consider("focus", "焦点")
    for i = 1, 5 do consider("boss" .. i, "boss帧") end
    if UnitExists("pet") then consider("pettarget", "宠物目标") end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members > 1 then
        local prefix = IsInRaid() and "raid" or "party"
        for i = 1, members - 1 do consider(prefix .. i .. "target", "团队目标") end
    end
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in pairs(plates) do
                local owner = plate and (plate.unitFrame or plate.UnitFrame)
                consider(plate and (plate.namePlateUnitToken or (owner and owner.unit)), "姓名板")
            end
        end
    else
        for i = 1, 40 do consider("nameplate" .. i, "姓名板") end
    end
    for u in pairs(activePlates) do consider(u, "姓名板") end
    return order
end

-- 场景多部件Boss的有效目标数（供顺劈/刀扇子分支判定用，绕开姓名板失真）：
-- aoeByBossTokens(科隆加恩749本体+左右臂)/aoeCountMaxTokens(米米尔隆754 P4三部件) 的姓名板计数会失真
-- （碎石虚高 / 部件无姓名板漏计），用 boss1-5 令牌存活数兜出真实目标数；米米尔隆P4部件不一定占满令牌，
-- 再与宽源计数(GetEnemyCountWide)取大。
-- 2026-10 通用化：未打策略标但≥2存活令牌（双子/多Boss同场）也返回 max(令牌,宽源)；其余返nil（调用方回退自身计数口径）。
-- dist=宽源计数距离(默认10码)。
function APL:GetSceneEnemyCount(dist)
    local BS = LiuyueChrono.BossStrats
    local strategy = (BS and BS.GetStrategy) and BS:GetStrategy(UnitName("target") or "", LiuyueChrono.currentEncounterID or 0) or nil
    local tagged = strategy and (strategy.aoeByBossTokens or strategy.aoeCountMaxTokens)
    local n = APL:GetAliveBossTokens()
    if tagged then
        -- 科隆加恩纯令牌（剔碎石虚高）；米米尔隆与宽源取大（部件不一定占满令牌）
        if strategy.aoeCountMaxTokens and APL.GetEnemyCountWide then
            local wide = APL:GetEnemyCountWide(dist or 10)
            if wide and wide > n then n = wide end
        end
        -- 名字扫描兜底（2026-10-24）：科隆加恩左右臂常不占 boss1-5 帧 → 令牌数偏低漏AOE；
        -- 按客户端名宽源扫描在场数，与令牌数取大（仅 aoeTokenNames 策略生效）
        if strategy.aoeTokenNames and APL.CountNamedUnits then
            local byName = APL:CountNamedUnits(strategy.aoeTokenNames)
            if byName > n then n = byName end
        end
        -- boss 分类计数兜底（2026-10-24）：复刻 MDT IsBoss 口径按「boss 分类」认部件——左右臂是
        -- 骷髅级/worldboss、碎石是 elite 天然排除；不靠名字、不做距离过滤，补出名字/令牌都漏掉的真实部件数
        if strategy.aoeByBossTokens and APL.CountBossParts then
            local byClass = APL:CountBossParts()
            if byClass > n then n = byClass end
        end
        return n
    end
    if n >= 2 then
        if APL.GetEnemyCountWide then
            local wide = APL:GetEnemyCountWide(dist or 10)
            if wide and wide > n then n = wide end
        end
        return n
    end
    return nil
end

-- 场景强制AOE模式覆盖（返回 "aoe"/"single"/nil，nil=非此类Boss交回按键+智能）：
-- ① strategy.aoeByBossTokens（科隆加恩749：本体+左右臂=boss1-3令牌，碎石等无效小怪使姓名板失真）用令牌存活数判群体，
--    返回 "aoe"(令牌数>=minTokens)/"single"(<minTokens)——本体单独时强制单体。
-- ② strategy.aoeCountMaxTokens（米米尔隆754 P4：三部件巨兽二型/VX-001/空中指挥单位，常无姓名板也不一定占满令牌）
--    用 令牌+宽源 有效计数判群体，达标返回 "aoe"，未达标返回 nil（米米尔隆多阶段，不硬判单体，交回按键+智能）。
--    (2026-10-16 战士顺劈修复：狂暴战/惩戒骑/迁移后的武器战经此自动获得米米尔隆P4群体判定)
-- ③ 通用多Boss令牌（2026-10，不依赖策略字段）：≥minTokens 存活可攻击boss令牌（双子/多Boss同场）→ "aoe"；
--    不达标返 nil（交回按键+智能）；不像 aoeByBossTokens 那样硬判 "single"，避免误伤小怪拉拽/单Boss战（令牌=0/1）。
--    狂暴战/武器战/惩戒骑经此自动获得双子类群体判定。
-- 供各DPS循环 GetAOEMode(sceneOverride) 消费（优先级 场景>按键>智能）。GetStrategy 内部已含 bossStratsEnabled 门控。
function APL:GetSceneAOEOverride(minTokens)
    local BS = LiuyueChrono.BossStrats
    minTokens = minTokens or 3
    local strategy = (BS and BS.GetStrategy) and BS:GetStrategy(UnitName("target") or "", LiuyueChrono.currentEncounterID or 0) or nil
    if strategy and strategy.aoeByBossTokens then
        local n = APL:GetAliveBossTokens()
        -- 名字扫描兜底（2026-10-24）：科隆加恩左右臂常不占 boss1-5 帧 → 纯令牌数<minTokens 误判单体；
        -- 按客户端名宽源扫描在场数与令牌数取大（贼/战士/惩戒骑/猫德共用此口径）
        if strategy.aoeTokenNames and APL.CountNamedUnits then
            local byName = APL:CountNamedUnits(strategy.aoeTokenNames)
            if byName > n then n = byName end
        end
        -- boss 分类计数兜底（2026-10-24）：复刻 MDT IsBoss 口径按 boss 分类认部件（含左右臂、剔碎石、
        -- 不做距离过滤），与令牌/名字取大——修复「左右臂不占令牌 + 名字对不上 → 漏判单体」（贼/战/骑/猫德共用）
        if APL.CountBossParts then
            local byClass = APL:CountBossParts()
            if byClass > n then n = byClass end
        end
        return (n >= minTokens) and "aoe" or "single"
    end
    if strategy and strategy.aoeCountMaxTokens then
        local eff = APL:GetSceneEnemyCount(10) or 0
        return (eff >= minTokens) and "aoe" or nil
    end
    if APL:GetAliveBossTokens() >= minTokens then return "aoe" end
    return nil
end

function APL:GetHPPercent(unit)
    unit = unit or "target"
    if not UnitExists(unit) then return 0 end
    local m = UnitHealthMax(unit)
    if m == 0 then return 0 end
    return (UnitHealth(unit) / m) * 100
end

function APL:IsInGroup()
    if GetNumGroupMembers then
        return GetNumGroupMembers() > 0
    elseif GetNumPartyMembers then
        return GetNumPartyMembers() > 0 or (GetNumRaidMembers and GetNumRaidMembers() > 0)
    end
    return UnitExists("party1")
end

-- 检查嫁祸宏当前能否成功施放（校验口径与宏回退链逐段对齐）：
-- 游戏内宏：/cast [@mouseover,help,exists,nodead][@target,help,exists,nodead][@targettarget,help,nodead] 嫁祸诀窍
-- 宏条件无射程检查：某段一旦命中（友善+存活）就对着它施放，超距失败也不回退下一段 →
-- Lua侧必须把射程作为硬性门控，否则会推荐一个永远放不出的宏（静默失败不进CD，推荐卡死在嫁祸）
-- 各级规则：单位满足 help+exists+nodead（友方+存活，非自己）时，宏必施于该单位：
--   在范围内→可施放；不在范围→返回false（不能绕过它用后续分支）
function APL:HasTricksTarget(usesFocusMacro)
    if not self:IsInGroup() then return false end
    local spellName = GetSpellInfo(self.ID.TricksOfTrade)
    if not spellName then return false end
    local function recipientOK(u)
        return not UnitIsUnit(u, "player") and UnitIsFriend("player", u)
            and not UnitIsDead(u) and IsSpellInRange(spellName, u) == 1
    end
    -- 1. 鼠标指向：宏最高优先级（打小怪时鼠标常扫过走远队友，旧版漏检此处导致卡嫁祸）
    if not usesFocusMacro and UnitExists("mouseover") and UnitIsFriend("player", "mouseover") and not UnitIsDead("mouseover") then
        return recipientOK("mouseover")
    end
    -- 2. 当前目标（友方）：正常战斗目标是敌对小怪自然穿透到下一级；
    --    鼠标误点友方NPC/宠物时会被宏劫持，同样必须过射程门控
    if UnitExists("target") and UnitIsFriend("player", "target") and (usesFocusMacro or not UnitIsDead("target")) then
        return recipientOK("target")
    end
    -- The focus macro has [help] without [nodead]; an invalid friendly focus still consumes that branch.
    if usesFocusMacro and UnitExists("focus") and UnitIsFriend("player", "focus") then
        return recipientOK("focus")
    end
    -- 3. 目标的目标：宏最后回退（必须排除自己：Boss目标是自己时 targettarget=player，
    --    UnitIsFriend 对自己恒 true，而嫁祸不能自施）
    if UnitExists("targettarget") and recipientOK("targettarget") then return true end
    return false
end

function APL:IsMainHandDagger()
    local itemID = GetInventoryItemID("player", 16)
    if not itemID then return false end
    local _, _, _, _, _, itemType, itemSubType = GetItemInfo(itemID)
    return itemType == "武器" and itemSubType == "匕首"
end

-- 目标是否为 Boss（含训练假人）
function APL:IsBossFight()
    -- 优先：Boss 遭遇进行中（不依赖目标，覆盖切目标/目标死亡间隙）
    if LiuyueChrono.currentEncounterID and LiuyueChrono.currentEncounterID > 0 then
        return true
    end
    -- 兜底：无遭遇ID时按当前目标判定，与 IsTargetBossUnit 同源（boss框架GUID/世界Boss/血量地板/假人白名单）。
    -- 旧版此处 `if tLevel==-1 then return true`：时光服小怪 UnitLevel 也返回 -1，会把小怪误判成Boss战 →
    -- 触发爆发/药水，已删；统一委托 IsTargetBossUnit，杜绝两处判据漂移。
    return self:IsTargetBossUnit()
end

-- 当前目标是否为Boss级单位（boss框架GUID / worldboss·rareelite分类 / 名字白名单 / 血量≥200万地板）
-- 用于Boss战中小怪的爆发过滤：ENCOUNTER_START后切目标打小怪时，禁止开爆发
-- 典型场景：TOC1诺森德猛兽的"雪地狗头人奴隶"、TOC5阿努巴拉克的"虫群甲虫"（时光服小怪 level 也返 -1，故不再用 level==-1 判据）
function APL:IsTargetBossUnit()
    if not UnitExists("target") then return false end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.BossIdentity then
        local answer=policy:BossIdentity("target")
        if answer~=nil then return answer end
    end
    local tClassification = UnitClassification("target") or ""
    local tName = UnitName("target") or ""
    -- ①boss框架GUID为主判据：时光服 boss1-5 帧可信（本文件打断席位 GetOffTargetKick / 兽王猎 bossGUID 均依赖）。
    --   目标是任一 boss 帧单位 → 必为Boss本体，与团型/血量无关，最稳。
    local tGUID = UnitGUID("target")
    if tGUID then
        for i = 1, 5 do
            local u = "boss" .. i
            if UnitExists(u) and UnitGUID(u) == tGUID then return true end
        end
    end
    -- ②分类白名单：世界Boss / 稀有精英
    if tClassification == "worldboss" or tClassification == "rareelite" then return true end
    -- ③名字白名单：XT-002 心脏本体（心脏期爆发目标，2026-10-13）/ 各训练假人
    if tName == "拆解者之心" then return true end
    local enemies = LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
    if enemies and enemies.IsTrainingDummy then
        if enemies:IsTrainingDummy("target", tName) then return true end
    elseif tName:find("假人", 1, true) or tName:find("Training Dummy", 1, true) or tName == "Raids Dummy" then
        return true
    end
    -- ④血量地板兜底：删掉旧 `if tLevel==-1 then return true`（时光服小怪 UnitLevel 也返 -1，会把小怪误认成Boss）。
    --   地板 200万：高于特殊小怪上限(100万)、低于最低Boss(弗蕾亚335万)，落在真空带正中；无10人本、Boss普遍1000多万血，
    --   兜住不在 boss 帧上、分类又非 worldboss/rareelite 的非常规Boss，余量充足。
    if (UnitHealthMax("target") or 0) >= 2000000 then return true end
    return false
end

function APL:GetCastWindow()
    return (tonumber(GetCVar("SpellQueueWindow")) or 400) / 1000
end

-- 推荐日志追踪（只在推荐变化时记录）
local lastLoggedSpell = nil

-- ============================================================
-- 调度器：根据选中专精调用对应循环
-- ============================================================
-- 已在自身循环内接入战前吃药的专精：中央注入跳过它们，保留各自精调过的
-- 脱战推荐顺序（药水排在自身 buff/预读之间），避免中央注入把药水提到所有脱战动作之前。
LiuyueChrono._selfPrePotSpecs = {
    fire_mage = true, frost_mage = true, retribution = true,
    elemental = true, feral_cat = true, subtlety = true,
}
-- 【11-14】自己管"战斗中药水"的专精（循环内有 PM:CheckCombatPotion 或宏内带药水行）
--   其余专精由下方通用注入统一调度，避免"19 个专精根本不喝战斗药水"。
-- 【11-14】自己管炸弹的专精（用"炸弹+填充"合并席位，避免炸弹放不出来时发呆）
LiuyueChrono._selfBombSpecs = {
    frost_mage = true, fire_mage = true,
}

LiuyueChrono._selfPotionSpecs = {
    assassination = true, subtlety = true, demonology = true,
    elemental = true, feral_cat = true, fire_mage = true,
    frost_mage = true, retribution = true,
    frost_dk = true, frost_dk_blood = true, frost_dk_unholy = true, -- 冰 DK 由专精把铜墙窗口传给药水管理器
}
-- 各专精斩杀线（有则长战斗留药等斩杀）：按注释口径补全
local POTION_EXEC_PCT = {
    arms_warrior = 20, fury_warrior = 20,
    frost_dk = 20, unholy_dk = 20, blood_dk = 20,
    affliction = 25,
}

-- D 优化（2026-10-28）：玩家职业整场静态（UnitClass("player") 除非重登不会变，重登即重载插件、
-- 本 local 也随之重置）。首次取到后缓存，省掉每 tick 一次 UnitClass 原生调用 + select 解包。
-- 行为等价：取到 nil（早期加载职业信息未就绪）不缓存、照旧回落 DB.selectedClass，下一 tick 重试，
-- 与原「每 tick 都调 UnitClass，nil 则回落 DB」逐字一致（职业静态→每 tick 返回值恒同）。
local cachedPlayerClass

-- ============================================================
-- spellID → 席位（供倒数/OT 回退等"按技能找按钮"的场景用）
-- 扫描当前方案的 ActionEntries（macro 类型），按技能名匹配
-- 结果按 (plan,spellID) 缓存
-- ============================================================
local seatBySpellCache = {}
function APL:SeatForSpell(spellID)
    if not spellID then return nil end
    local plan = (LiuyueChrono.Registry and LiuyueChrono.Registry.ResolveActivePlan)
        and LiuyueChrono.Registry.ResolveActivePlan()
        or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
    if not plan then return nil end
    local key = tostring(plan) .. ":" .. tostring(spellID)
    local cached = seatBySpellCache[key]
    if cached ~= nil then return cached or nil end
    local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[plan]
    local entries = rot and rot.ActionEntries
    local name = GetSpellInfo(spellID)
    local found
    if entries and name then
        for _, e in ipairs(entries) do
            if type(e) == "table" and e[2] == "macro" and type(e[3]) == "string"
                and e[3]:find(name, 1, true) then
                found = e[1]
                break
            end
        end
    end
    seatBySpellCache[key] = found or false
    return found
end

function APL:GetNextSpell()
    local prep=LiuyueChrono.Preparation
    if prep and not UnitAffectingCombat("player") then return prep:Recommend(self,self.RotationNextSpell) end
    return self:RotationNextSpell()
end

function APL:RotationNextSpell()
    -- 总开关
    if not LiuyueChrono:GetConfig("enabled") then
        return ID.StartAttack
    end

    -- V2 生存组（2026-10-28）：停手条件优先于一切来源（含 WA 档案）。
    -- 喝水/进食/假死/影遁/上马时返回空宏席位，绝不退回 /startattack 平砍，
    -- 也绝不顺带把战前药水喝掉（旧行为：喝水按一下就开始平砍）。
    local V2 = LiuyueChrono.V2
    local H=LiuyueChrono.Hunter
    local nativeHunter=H and H.Resume and select(2,UnitClass("player"))=="HUNTER"
        and not (LiuyueChrono.WAHost and LiuyueChrono.WAHost:IsWA())
        and LiuyueChrono.RaidMechanics and LiuyueChrono.RaidMechanics.plans[LiuyueChrono.Registry.ResolveActivePlan()]=="HUNTER"
    if nativeHunter then
        local resume=H.Resume()
        if resume then return resume end
        if H.Feigning() then return -761 end
    end
    if V2 and V2.Survive and V2.Survive.ShouldIdle and V2.Survive:ShouldIdle() then
        return V2.Survive.IdleActionID
    end
    -- 法师机制先于公共 OT 停手和进攻物品。等待偷取期间保留普通输出。
    local mage=LiuyueChrono.MageMechanics
    if mage and mage.active then
        local ok,action=pcall(mage.Evaluate)
        if ok and action then return action end
        if not ok then
            mage.hold,mage.handlesOT=false,false
            if LiuyueChrono.ActionHistory then LiuyueChrono.ActionHistory:Error("mage",action) end
            LiuyueChrono._lastAplError,LiuyueChrono._lastAplErrorAt=tostring(action),GetTime()
        end
    end
    local mageHold=mage and mage.hold
    local raid=LiuyueChrono.RaidMechanics
    if raid then
        local action=raid.Evaluate()
        if action then return action end
    end
    -- V2 生存组：OT 停手（默认关闭；坦克专精请保持 none）
    if not (mage and mage.handlesOT) and V2 and V2.Survive and V2.Survive.ShouldIdleForOT and V2.Survive:ShouldIdleForOT() then
        if nativeHunter then return H.OTAction() end
        -- 仇恨停手也可能用消失。保留时继续停手，只有指定读条末段才放行。
        local bs, reg = LiuyueChrono.BossStrats, LiuyueChrono.Registry
        local active = reg and reg.ResolveActivePlan and reg.ResolveActivePlan()
        local rule = bs and bs.ReservedVanishRule and bs:ReservedVanishRule(active)
        if rule
            and not (LiuyueChrono.WAHost and LiuyueChrono.WAHost:IsWA()) then
            return bs:VanishDodgeAction(active, rule) or V2.Survive.IdleActionID
        end
        -- OT 技能回退链：先试降仇恨技能（假死/消失/灵魂碎裂/渐隐…），
        -- 都不可用才真正停手。源自圣光之花猎人「OT技能1/2」设计。
        local fell = false
        if V2.Survive.OtFallbackSpell then
            local okF, spell = pcall(V2.Survive.OtFallbackSpell, V2.Survive, function(sid)
                local CS = LiuyueChrono.CombatState
                return CS and CS.GetSpellCD and (CS:GetSpellCD(sid) <= 0)
            end)
            if okF and spell then
                local seat = nil
                pcall(function() seat = APL:SeatForSpell(spell) end)
                if seat then return seat end
                fell = true
            end
        end
        return V2.Survive.IdleActionID
    end

    if nativeHunter and LiuyueChrono.Registry.ResolveActivePlan()=="marksmanship" and UnitAffectingCombat("player") then
        local interrupt=H.Interrupt()
        if interrupt then return interrupt end
    end
    -- 多方案口径：调度当前活跃方案（每专精已选方案，缺省内置）；
    -- Registry 未就绪时回落 selectedSpec，与 Phase 1 行为一致
    local plan = (LiuyueChrono.Registry and LiuyueChrono.Registry.ResolveActivePlan)
        and LiuyueChrono.Registry.ResolveActivePlan()
        or ((LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec) or "subtlety")
    
    -- 职业-方案隔离门控：当前职业与方案所属职业不匹配时不调度对应循环，
    -- 避免盗贼场景规则在非盗贼职业上生效（识别未就绪时只平砍，等天赋检测完成）
    -- curClass 以 UnitClass 实测为准（DB 默认值为 ROGUE 不可信），DB 仅作兜底
    local specClass = LiuyueChrono.Registry and LiuyueChrono.Registry.GetPlanClass(plan)
    local curClass = cachedPlayerClass
    if not curClass then
        curClass = UnitClass and select(2, UnitClass("player"))
        if curClass then cachedPlayerClass = curClass end
    end
    if not curClass then
        curClass = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedClass
    end
    if not specClass or not curClass or curClass ~= specClass then
        return ID.StartAttack
    end
    
    local rot = LiuyueChrono.Rotations[plan]
    -- 先处理指定首领读条末段，防止公共装备、药水或打断抢占消失按键。
    local vanishRule = curClass == "ROGUE" and LiuyueChrono.BossStrats
        and LiuyueChrono.BossStrats.ReservedVanishRule and LiuyueChrono.BossStrats:ReservedVanishRule(plan)
    if vanishRule then
        local action = LiuyueChrono.BossStrats:VanishDodgeAction(plan, vanishRule)
        if action then return action end
    end
    local rotationSkills = LiuyueChrono.RotationSkills
    local casterDPS = rotationSkills and rotationSkills.IsCasterDPS and rotationSkills.IsCasterDPS(rot)

    -- 战前吃药（全职业统一注入 09-20）：脱战期由 PotionManager 统一调度，按全局
    -- preCombatPotion 配置选席位（速度-205/狂野魔法-219/不灭-221/狂野魔精-222，
    -- 席位已挂 RotationButton 公共席位区，所有专精通用）。PM 内部已门控：未选/已喝过/
    -- buff在身/背包无药/药在CD/预估战斗<30s 均返 nil（fail-safe，不影响常规推荐）。
    -- 自管理战前吃药的 6 个专精跳过（见 _selfPrePotSpecs）。本注入位于 rot.GetNextSpell
    -- 之前、且已过职业隔离门控，故仅对当前正确匹配的专精生效。
    if plan=="shadow" and rot and rot.ProtectedCast then
        local locked, action = rot.ProtectedCast()
        if locked then return action or -761 end
    end
    local PM = LiuyueChrono.PotionManager
    if PM and not UnitAffectingCombat("player")
        and (not (LiuyueChrono._selfPrePotSpecs and LiuyueChrono._selfPrePotSpecs[plan])
            or (PM.UntargetedPull and PM:UntargetedPull())) then
        local prePot = PM:CheckPreCombatPotion({
            potionType = LiuyueChrono:GetConfig("preCombatPotion"),
            inCombat = false,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
        })
        if prePot then return prePot end
    end

    -- V2 生存组（2026-10-28）：自动治疗石——血量 ≤ 阈值且背包有货、不在 CD，
    -- 优先于循环交出去（公共席位 -231）。阈值默认 0=关闭，不改变老行为。
    if V2 and V2.Survive and V2.Survive.GetUrgentAction then
        local urgent = V2.Survive:GetUrgentAction()
        if urgent then return urgent end
    end

    -- 【11-14 修根因】卡CD辅助（AuxManager）：手套/炸弹统一注入。
    --   原来这段被写在 `if V2 and V2.Survive ...` 里面 —— 一旦 V2 生存组不可用（模块缺失/
    --   被裁剪/该帧返回早退），**手套和炸弹就完全不注入**，表现为「学了工程手套也从不自动用」。
    --   现在提到外层：只要在战斗中就走统一判定（治疗石仍由上方 V2 生存组负责，不重复）。
    do
        local Aux = LiuyueChrono.AuxManager
        if not mageHold and Aux and plan ~= "arms_warrior" and plan ~= "fury_warrior" and plan ~= "retribution" and UnitAffectingCombat("player") then
            -- 冰法在专精内提供即时冰脉、群伤与深结保护信息，避免这里抢走 2+1。
            local base = rot and rot.meta and rot.meta.baseSpec or plan
            -- 冰 DK、狂暴战和惩戒骑要先处理打断、核心技能及爆发窗口，再由专精请求装备。
            -- 刺杀在专精内确认本人命中、天赋窗口和冷血衔接。炸弹仍走下方公共入口。
            -- 火法优先处理双飞行燃烧，在专精内再询问装备、手套和炸弹。
            -- 冰 DK 三种方案都先看实际铜墙、龙喷和续病，再分配手套、炸弹和其他装备。
            local ownItems = base == "elemental" or base == "frost_dk" or base == "balance" or base == "shadow" or base == "assassination" or base == "fire_mage" or base == "frost_mage"
            if not ownItems and Aux.CheckEquipment and not (rot and rot.meta and rot.meta.healer) then
                local itemSeat = Aux:CheckEquipment(plan)
                if itemSeat then return itemSeat end
            end
            -- 【11-14】自管炸弹的专精不让通用流程推 -113（它会走自己的合并席位）
            local bombSeat = nil
            local burst = V2 and V2.Burst
            if base ~= "elemental" and base ~= "frost_dk" and not (LiuyueChrono._selfBombSpecs and LiuyueChrono._selfBombSpecs[plan])
                and (not burst or burst:AllowedOnTarget()) then
                bombSeat = Aux:CheckBombs()
            end
            local auxSeat = (not ownItems and Aux:CheckGloves()) or bombSeat
            if auxSeat then return auxSeat end
        end
    end

    -- 【11-14】战斗中药水：未自管药水的专精统一走 PotionManager
    --   锚点 = CDPlan 的主爆发窗（与手套/炸弹同一套爆发定义），口径：
    --     · 短战斗（预估 <150s 或打不到斩杀）→ 跟第二轮爆发喝
    --     · 长战斗有斩杀 → 留到斩杀线喝（POTION_EXEC_PCT）
    --     · Boss ≤15% → 紧急喝（PM 内建）
    --     · 一场战斗只喝一瓶（PM 内建闩锁）；开关 autoCombatPotion / combatPotion 仍然有效
    if not mageHold and PM and UnitAffectingCombat("player")
        and not (LiuyueChrono._selfPotionSpecs and LiuyueChrono._selfPotionSpecs[plan]) then
        local planMod = LiuyueChrono.CDPlan
        local bCD, bDur, bAllowed = 999, 0, false
        if planMod and planMod.GetBurstWindowForPotion then
            local okB, cd1, dur1, allow1 = pcall(planMod.GetBurstWindowForPotion, planMod)
            if okB then bCD, bDur, bAllowed = cd1, dur1, allow1 end
        end
        local pot = PM:CheckCombatPotion({
            potionType = LiuyueChrono:GetConfig("combatPotion"),
            inBossFight = APL and APL.IsBossFight and APL:IsBossFight() or false,
            combatTime = LiuyueChrono._combatTime or 0,
            ShadowDanceCD = bCD,
            ShadowDanceDur = bDur,
            ShadowDanceAllowed = bAllowed,
            TrinketCD = 999,
            TrinketDur = 0,
            HpPct = APL and APL.GetHPPercent and APL:GetHPPercent("target") or 100,
            executePct = POTION_EXEC_PCT[plan],
            CastWindow = 0.4,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
        })
        if pot then return pot end
    end

    -- 自动驱散（2026-11-02，默认关）：治疗专精在循环之前先处理「该驱散的队友」。
    -- 只在开启 autoDispel、且当前是治疗专精、且找到值得驱散的目标时接管。
    do
        local cfg = LiuyueChrono:GetConfig("autoDispel")
        if cfg then
            local AD = LiuyueChrono.AutoDispel
            if AD and AD.Check then
                local okA, seat = pcall(AD.Check, AD, plan)
                if okA and seat then return seat end
            end
        end
    end

    -- 在治疗、停手、保命及驱散之后，先处理已确认的阵亡。不要复用 -761 判断死亡。
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.RecoveryAction and rot and rot.meta and not rot.meta.healer then
        local targetAction=policy:RecoveryAction(plan)
        if targetAction then return targetAction end
    end
    local spell = ID.StartAttack
    local reason = nil
    local recommendationDone = false
    if rot and rot.GetNextSpell then
        local ok, result
        if vanishRule then ok, result = pcall(rot.GetNextSpell, true)
        else ok, result = pcall(rot.GetNextSpell) end
        if ok then
            spell = (LiuyueChrono.RotationSkills and LiuyueChrono.RotationSkills.Resolve(rot, result)) or result or ID.StartAttack
            recommendationDone = true
            -- 【11-11】成功一次就清掉旧错误，避免 /lyc btn 显示早已修好的历史报错
            LiuyueChrono._lastAPLError = nil
            LiuyueChrono._lastAPLErrorAt = nil
        else
            spell = ID.StartAttack
            if LiuyueChrono.ActionHistory then LiuyueChrono.ActionHistory:Error(plan,result) end
            reason = "ERR"
            -- 打印错误详情（仅首次，避免刷屏）
            if result ~= LiuyueChrono._lastAPLError then
                LiuyueChrono._lastAPLError = result
                LiuyueChrono._lastAPLErrorAt = GetTime()
                LiuyueChrono:Print("|cFFFF0000APL错误(v" .. tostring(LiuyueChrono.version or "?") .. " / " .. plan .. "): " .. tostring(result) .. "|r")
            end
        end
    else
        -- 方案模块未找到
        if plan ~= LiuyueChrono._lastMissingSpec then
            LiuyueChrono._lastMissingSpec = plan
            LiuyueChrono:Print("|cFFFF8800未找到方案模块: " .. tostring(plan) .. "|r")
        end
    end

    -- 法系在空档用可施放的填充法术，读条、引导或无可用法术时使用惰性席位。
    if casterDPS and spell == ID.StartAttack and UnitExists("target")
        and UnitCanAttack("player", "target") and not UnitIsDead("target") then
        local fallback = rotationSkills.Fallback(rot, true)
        spell = fallback ~= ID.StartAttack and fallback or -761
    end

    -- [暂停] 通用 BOSS 策略：禁用某些技能（暂未实现，后续精调场景时启用）
    -- if LiuyueChrono:GetConfig("bossStratsEnabled") and LiuyueChrono.BossStrats
    --     and spell ~= ID.StartAttack then
    --     local BS = LiuyueChrono.BossStrats
    --     local bossName = UnitName("target") or ""
    --     if BS.IsSpellBanned and BS:IsSpellBanned(spell, bossName, 0) then
    --         spell = ID.StartAttack
    --         reason = "BANNED"
    --     end
    -- end

    -- 推荐日志（只在推荐变化时记录，避免每帧刷屏）
    if spell ~= lastLoggedSpell then
        if LiuyueChrono.LogRecommendation then
            LiuyueChrono:LogRecommendation(spell, reason)
        end
        lastLoggedSpell = spell
    end

    -- 读条防打断（吸纳圣光之花 LR_DR，2026-11-02）：推荐是读条技能、且目标正在读
    -- 沉默/恐惧/击退类法术、本次读不完时，改用平砍占位，避免读条被打断浪费 GCD。
    if recommendationDone and spell and spell ~= ID.StartAttack
        and V2 and V2.CastGuard and V2.CastGuard.ShouldHold then
        local okG, hold = pcall(V2.CastGuard.ShouldHold, V2.CastGuard, spell)
        if okG and hold then
            if LiuyueChrono:GetConfig("debug") and LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("CASTGUARD", "放弃读条 %s（目标正在读打断类法术）", tostring(spell))
            end
            spell = casterDPS and -761 or ID.StartAttack
            reason = "CASTGUARD"
        end
    end

    if nativeHunter then return H.Finish(plan,spell) end
    return spell
end

-- ============================================================
-- 【11-11】法术 ID 自校正（本服大量法术被改过 ID）
--   证据：同一张表里 Redirect = 1282538、Garrote = 1284409 都是服务器自定义 ID，
--   而 Vanish 仍写死暴雪原版 26889 —— 若服务器也改过它：
--     GetSpellInfo(26889) = nil  →  推荐图标空白、按钮属性指向不存在的技能（按了没反应）
--     GetSpellCD(26889)   = 0    →  循环以为永远就绪，每帧都推，一直空白
--   做法：只用「写死 ID 客户端不认识」这一条判据去修，认识的绝不覆盖（避免误伤）。
--   解析来源：技能书按名字扫（跳过宠物书），名字去掉「(等级 N)」后缀再取 GetSpellInfo 第 7 位。
-- ============================================================
local SPELL_NAMES = {
    Vanish         = { "消失", "Vanish" },
    Stealth        = { "潜行", "Stealth" },
    Evasion        = { "闪避", "Evasion" },
    CloakOfShadows = { "暗影斗篷", "Cloak of Shadows" },
    Shadowstep     = { "暗影步", "Shadowstep" },
    Preparation    = { "伺机待发", "Preparation" },
    Sprint         = { "疾跑", "Sprint" },
    Kick           = { "脚踢", "Kick" },
    BladeFlurry    = { "剑刃乱舞", "Blade Flurry" },
    ShadowDance    = { "暗影之舞", "Shadow Dance" },
    ColdBlood      = { "冷血", "Cold Blood" },
    Premeditation  = { "预谋", "Premeditation" },
    TricksOfTrade  = { "嫁祸诀窍", "Tricks of the Trade" },
    Hemorrhage     = { "出血", "Hemorrhage" },
    Ambush         = { "伏击", "Ambush" },
    Backstab       = { "背刺", "Backstab" },
    SinisterStrike = { "影袭", "Sinister Strike" },
    Eviscerate     = { "刺骨", "Eviscerate" },
    Envenom        = { "毒伤", "Envenom" },
    Garrote        = { "锁喉", "Garrote" },
    Rupture        = { "割裂", "Rupture" },
    SliceAndDice   = { "切割", "Slice and Dice" },
    FanOfKnives    = { "刀扇", "Fan of Knives" },
    ExposeArmor    = { "破甲", "Expose Armor" },
    Redirect       = { "转嫁", "Redirect" },
}

-- 扫技能书，返回 名字关键词 → 真实 spellID 的映射（只取第一次命中）
local function ScanSpellbookByName(keys)
    local found = {}
    if not (GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName and GetSpellInfo) then return found end
    local numTabs = GetNumSpellTabs() or 0
    for page = 1, math.min(numTabs, 20) do
        local okT, nameTab, _, tabOff, tabNum = pcall(GetSpellTabInfo, page)
        if okT and nameTab and tabNum and tabNum > 0 then
            for i = (tabOff or 0) + 1, (tabOff or 0) + tabNum do
                local okN, nm = pcall(GetSpellBookItemName, i, BOOKTYPE_SPELL or 1)
                if okN and nm then
                    -- 去掉「(等级 N)」后缀，否则 GetSpellInfo 查不到
                    local base = nm:gsub("%s*%(等级%s*%d+%)%s*$", "")
                    for key, list in pairs(keys) do
                        if not found[key] then
                            for k = 1, #list do
                                if base:find(list[k], 1, true) then
                                    local okI, id = pcall(function() return select(7, GetSpellInfo(base)) end)
                                    if okI and type(id) == "number" and id > 0 then found[key] = id end
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return found
end

-- 校正：只在「写死 ID 客户端不认识」时替换
function APL:SyncSpellIDs(silent)
    local fixed, broken = {}, {}
    local map = ScanSpellbookByName(SPELL_NAMES)
    for key, written in pairs(ID) do
        if type(written) == "number" and written > 0 and SPELL_NAMES[key] then
            local known = GetSpellInfo and GetSpellInfo(written)
            local resolved = map[key]
            if not known then
                broken[#broken + 1] = key .. "=" .. tostring(written)
                if resolved and resolved ~= written then
                    ID[key] = resolved
                    fixed[#fixed + 1] = key .. ":" .. tostring(written) .. "→" .. tostring(resolved)
                end
            end
        end
    end
    if not silent and LiuyueChrono.DebugLog and (#fixed > 0 or #broken > 0) then
        LiuyueChrono:DebugLog("SPELLID", "写死ID失效=%d 已修正=%d %s | 未修正=%s",
            #broken, #fixed, table.concat(fixed, " "), table.concat(broken, " "))
    end
    return fixed, broken
end

-- 登录/学新技能后自校正一次（法术书可能还没加载完，重试几次）
local syncFrame = CreateFrame("Frame")
local syncTries = 0
-- 【11-11】逐个 pcall：本服内核可能缺某些事件名，RegisterEvent 抛错会中断整个文件加载
--   （症状：GetNextSpell 永远为 nil → 按钮全程只推荐自动攻击）
for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB" }) do
    pcall(syncFrame.RegisterEvent, syncFrame, ev)
end
syncFrame:SetScript("OnEvent", function()
    if syncTries >= 6 then return end
    syncTries = syncTries + 1
    local ok, fixed, broken = pcall(APL.SyncSpellIDs, APL, true)
    if ok and fixed and #fixed > 0 and LiuyueChrono.PrintVerbose then
        LiuyueChrono:PrintVerbose("|cff66ccff[法术ID]|r 本服改了 ID，已自动校正：" .. table.concat(fixed, ", "))
    end
end)
