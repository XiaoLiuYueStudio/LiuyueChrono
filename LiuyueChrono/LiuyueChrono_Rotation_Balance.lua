-- ============================================================
-- 鸟德（平衡）输出循环
-- ==========================================
-- 先检查已学技能和开关。星落可补最后一层太阳能量，炮后优先兑现强化读条。
-- 平时按能量和阈值填充，焦点双 DOT 需手动开启，飓风仅用于指定 P7 场景的群体键。
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local APL = LiuyueChrono.APL

-- ==========================================
-- 技能 / Buff ID 表
-- ==========================================
local S = {
    Moonfire     = 48463,    -- 月火术
    InsectSwarm  = 48468,    -- 虫群
    Starfire     = 48465,    -- 星火术
    FaerieFire   = 770,      -- 精灵之火
    Starfall     = 53201,    -- 星辰坠落
    Wrath        = 48461,    -- 愤怒
    MoonkinForm  = 24858,    -- 枭兽形态
    Railgun      = 1309397,  -- 月神轨道炮
    Hurricane    = 48467,    -- 飓风
    ForceOfNature = 33831,   -- 自然之力
    Innervate    = 29166,    -- 激活
}

local B = {
    SolarEnergy  = 1309555,  -- 太阳能量
    LunarEnergy  = 1309554,  -- 月亮能量
    Eclipse      = 1309556,  -- 月蚀
    HeavenFire   = 1309559,  -- 苍穹之焰
    StarWrath    = 1309558,  -- 星辰之怒
    MoonChosen   = 1309557,  -- 月神选民
    NatureGrace  = 16886,    -- 自然之赐
    Sunheart     = 1287002,  -- 烈阳之心(太阳井2件: 月火跳叠层, 下一次愤怒+5%/层, 愤怒出手消耗)
}

local MAX_ENERGY = 3
local FOCUS_OFFSET = 100000
local ECLIPSE_DUR = 20        -- 月蚀/月神选民名义持续（秒）：buff 到期字段解析失败(-1哨兵)时的兜底时长

-- 判断是否处于枭兽形态：枭兽形态 buff 无时限，客户端字段错位时 GetBuff 返回
-- -1 哨兵（曾导致误判不在形态→反复推荐变形→再按取消形态，鸟/人来回切换）；
-- buff 查不到时兜底形态栏名称匹配
local function IsInMoonkinForm()
    local dur = CS:GetBuff("player", S.MoonkinForm, "HELPFUL|PLAYER")
    if dur > 0 or dur == -1 then return true end
    local form = GetShapeshiftForm()
    if form == 0 then return false end
    if GetShapeshiftFormInfo then
        local name = GetShapeshiftFormInfo(form)
        if name == "枭兽形态" or name == "Moonkin Form" then return true end
    end
    return false
end

-- 自身持续型 buff 剩余时间（月蚀/月神选民等自定义 buff）：魔改客户端 UnitBuff 到期
-- 字段偶发解析失败时 GetBuff 返回 -1 哨兵（buff 在身却读不出剩余时间）。旧写法
-- math.max(0, -1 - GCD) 会把 -1 压成 0，判成"月蚀不在身"→ 落回 P1 双满恒 return 6603
-- 卡成自动攻击（双子等满屏光环战斗高发字段错位，表现为"放几个技能后变武器图标不动"）。
-- 这里把 -1 视为在身，用名义时长兜底（与施法期预测口径一致）。
local function SelfBuffDur(id, nominal)
    local d = CS:GetBuff("player", id, "HELPFUL|PLAYER")
    if d == -1 then return nominal end
    return d
end

-- ============================================================
-- 优先愤怒·填充智能判断（08-30 定稿，09-24 烈阳之心修正）
-- 星火/愤怒秒伤由法伤、暴击、施法时间共同决定；平面拟合临界线：
-- 星火含急速读条 ≤ transT 时星火秒伤更高。急速药水/饰品/苍穹之焰/
-- 自然之赐对读条的影响自动进急速项；星火读条实读取当前值（基础3秒）。
-- 烈阳之心(太阳井2件)：每层+5%愤怒伤害(≤5层)，愤怒出手消耗 → 愤怒侧
-- 秒伤上浮，星火切换阈值等比例收紧为 transT/swBonus。
-- 返回 true=打星火, false=打愤怒
-- ============================================================
local function starfireTransT()
    local sp = GetSpellBonusDamage(7)
    local crit = GetSpellCritChance(7)
    return 1.78765 - 0.000004636 * (sp - 4000) - 0.00017097 * (crit - 70)
end

local function shouldUseStarfire(starfireCTNow, sunheartStacks)
    local swBonus = 1 + 0.05 * (sunheartStacks or 0)
    return starfireCTNow <= starfireTransT() / swBonus
end

-- ============================================================
-- 鸟德专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local BALANCE_ACTIONS = {
    -- 主打读条技能宏挂 /petdefensive+/petattack：树人召唤瞬间指令落空后无后续指令，
    -- 默认主动模式会自打附近敌人；树人存活期间每次施放重复下令（无树人时空跑无害）
    {48463, "macro", "/startattack\n/cast 月火术\n/petdefensive\n/petattack"},
    {48468, "macro", "/startattack\n/cast 虫群\n/petdefensive\n/petattack"},
    {48465, "macro", "/startattack\n/cast 星火术\n/petdefensive\n/petattack"},
    {770, "macro", "/startattack\n/cast 精灵之火"},
    {48467, "macro", "/cast [@cursor,nochanneling] 飓风"},
    {53201, "macro", "/startattack\n/cast 星辰坠落"},
    {48461, "macro", "/startattack\n/cast 愤怒\n/petdefensive\n/petattack"},
    {24858, "macro", "/startattack\n/cast 枭兽形态"},
    {33831, "macro", "/startattack\n/cast [@Cursor] 自然之力\n/petdefensive\n/petattack"},
    {29166, "macro", "/startattack\n/cast [@player] 激活"},
    {1309397, "macro", "/startattack\n/cast [nochanneling] 月神轨道炮"},
    {-1309397, "macro", "/startattack\n/cast [nochanneling] 月神轨道炮"},
    {-101,   "item", 10},
    -- 焦点DOT席位（ID = 法术ID + FOCUS_OFFSET，必须与 GetNextSpell 焦点分支返回口径严格一致）：
    -- 缺席位时按钮层 getAPLActionIndex 查不到 → 兜底 START_ATTACK_INDEX，
    -- 表现为「设焦点后打两个技能就卡在自动攻击」（2026-09-09 双子实测根因）
    {48468 + FOCUS_OFFSET, "macro", "/cast [target=focus] 虫群"},
    {48463 + FOCUS_OFFSET, "macro", "/cast [target=focus] 月火术"},
}

-- 只在主动按群体键的指定场景推荐地面引导。姓名板仅能证明单位可见、在射程内，
-- 无法验证鼠标落点和聚怪半径，落点仍由玩家选择。常规团不从榜单推断强制转火。
local waves = {
    [651] = { boss="玛瑟里顿", min=3, ["地狱火导魔者"]=true },
    [653] = { boss="莫罗斯", min=3, ["吉拉·拜瑞巴克女伯爵"]=true, ["卡翠欧娜·沃宁迪女伯爵"]=true,
        ["克里斯宾·费伦斯伯爵"]=true, ["拉弗·德鲁格尔男爵"]=true,
        ["杜萝希·米尔斯迪普女伯爵"]=true, ["罗宾·达尼斯伯爵"]=true },
    [657] = { boss="特雷斯坦·邪蹄", min=4, ["恶魔小鬼"]=true, stop="恶魔之链" },
    [662] = { boss="夜之魇", min=3, ["无法安息的骷髅"]=true },
}
local waveID = {}
for id, group in pairs(waves) do
    waveID[group.boss] = id
    for name, add in pairs(group) do if add == true then waveID[name] = id end end
end

local control = {
    [118]=true, [12824]=true, [12825]=true, [12826]=true, [28271]=true, [28272]=true,
    [9484]=true, [9485]=true, [10955]=true, [3355]=true, [14308]=true, [14309]=true,
    [6770]=true, [2070]=true, [11297]=true, [51724]=true, [51514]=true, [20066]=true,
    [710]=true, [18647]=true, [2637]=true, [18657]=true, [18658]=true,
}
local function controlled(u)
    if not UnitDebuff then return false end
    for i=1,40 do
        local aura,_,_,_,_,_,_,_,_,id,oldID = UnitDebuff(u,i)
        if not aura then break end
        if control[id] or control[oldID] then return true end
    end
    return false
end

local scan = {seen={}, at=-1}
local function inspect(u)
    if scan.unsafe or not UnitExists(u) or UnitIsDead(u) or not UnitCanAttack("player",u) then return end
    local guid = UnitGUID(u)
    if not guid or scan.seen[guid] then return end
    scan.seen[guid] = true
    local name = UnitName(u)
    if name and name == scan.group.stop then scan.unsafe = true; return end
    if not scan.group[name] or IsSpellInRange("愤怒",u) ~= 1 then return end
    if not UnitAffectingCombat(u) or controlled(u) then scan.unsafe = true; return end
    if APL:IsAOEIgnoredUnit(u) then return end
    local policy = LiuyueChrono.TargetPolicy
    if policy and not policy:CountsForAoe(name) then return end
    if scan.en and scan.en.IsBlacklisted and scan.en:IsBlacklisted(u) then return end
    scan.count = scan.count+1
end

local function waveReady()
    local id, name = LiuyueChrono.currentEncounterID or 0, UnitName("target")
    if id >= 100000 then id = id-100000 end
    if id == 0 and APL:IsBossFight() then id = waveID[name] end
    local group = waves[id]
    if not group or waveID[name] ~= id or not UnitAffectingCombat("target")
        or LiuyueChrono:GetConfig("bossStratsEnabled") == false then return false end
    local off = LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[name] or off[group.boss]) then return false end
    -- 导魔者阶段结束、已经转回本体时，不再因远处残留的导魔者压住单体循环。
    if id == 651 and name == group.boss then return false end
    local now, guid = GetTime(), UnitGUID("target")
    if scan.group ~= group or scan.guid ~= guid or now-scan.at >= 0.15 then
        scan.group, scan.guid, scan.at, scan.count, scan.unsafe = group, guid, now, 0, false
        for key in pairs(scan.seen) do scan.seen[key] = nil end
        local en = LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        scan.en = en and en.IsActive and en:IsActive() and en or nil
        inspect("target")
        for u in pairs(APL.activePlates or {}) do inspect(u) end
        for i=1,5 do inspect("boss"..i) end
        inspect("focus")
        if scan.en and scan.en.Each then scan.en:Each(inspect) end
    end
    return not scan.unsafe and scan.count >= group.min
end

-- 手套也按本轮实际就绪时间短等，避免长战斗第二次直接抢在月蚀之前。
-- 智能橙戒在炮前单独检查。手套、饰品和卡 CD 模式保留各自限制。
local timing = {}
local function balanceEquipment(aux, align, railReady, wait, finishing, ringWindow, cover, win)
    local now, elapsed = GetTime(), LiuyueChrono._combatTime or 0
    if not timing.last or elapsed<timing.last or now-(timing.at or 0)>12 then
        timing.since,timing.attempt,timing.gear,timing.ring = nil,nil,nil,nil
    end
    timing.last,timing.at = elapsed,now
    local gloves = LiuyueChrono:IsGlovesEnabled() and CS:GetGlovesCD()==0
    if not gloves then timing.since,timing.attempt = nil,nil end
    local limit = math.min(10,tonumber(LiuyueChrono:GetConfig("glovesHoldMax")) or 10)
    if gloves and wait and not finishing then
        timing.since = timing.since or now
        if now-timing.since<limit then gloves=false end
    end
    if not railReady then timing.gear=nil end
    if timing.ring and (CS:GetBuff("player",1334288,"HELPFUL") or 0)>0 then
        -- 已生效的战歌结束本次尝试，剩余装备仍可在起读前使用。
        timing.ring,timing.gear=nil,nil
    end
    -- 同一轮装备总预算，避免手套、戒指、两个饰品逐件重试拖延开炮。
    if railReady and timing.gear and now-timing.gear>=0.55 and now-timing.gear<3 then return end
    if timing.attempt and now-timing.attempt>=0.35 and now-timing.attempt<4 then gloves=false end
    -- 智能模式不吃星落成功、炮后选民和通用 12 秒超时的误触发。
    -- 只在可按键时计算失败预算，上一发读条和公共冷却都不消耗预算。
    local split = ringWindow ~= nil and LiuyueChrono:EquipmentMode("auxRingMode") == "smart"
    if split and (ringWindow or (finishing and not railReady)) and cover <= win then
        local ring = aux:CheckEquipment("balance",true,nil,nil,nil,nil,"ring",cover)
        if ring then
            timing.ring = true
            if railReady and (not timing.gear or now-timing.gear>=3) then timing.gear=now+cover end
            return ring
        end
    end
    local seat
    if gloves and railReady then seat=aux:CheckGloves(true,true) end
    if not seat then
        local item=aux:CheckEquipment("balance",align,nil,nil,nil,nil,split and "trinket" or nil)
        if item then
            if railReady and (not timing.gear or now-timing.gear>=3) then timing.gear=now+cover end
            return item
        end
        if gloves and not railReady then
            seat=aux:CheckGloves(true,align or finishing or (timing.since and now-timing.since>=limit))
        end
    end
    if seat then
        if not timing.attempt or now-timing.attempt>=4 then timing.attempt=now+cover end
        if railReady and (not timing.gear or now-timing.gear>=3) then timing.gear=now+cover end
        return seat
    end
end

-- 技能卡、快捷面板和下拉菜单共用 Starfall。手动时记住最近的自动打法。
local function starfallMode()
    local cfg = LiuyueChrono:GetSpecConfigRaw()
    if not cfg then return "auto" end
    if cfg.Starfall == false then return "manual" end
    if cfg.p7LeadStarfall == true then return "early" end
    local mode = cfg.starfallMode
    if mode == "early" or mode == "late" then return mode end
    return "auto"
end

local function setStarfallMode(_, mode)
    if mode ~= "manual" then
        LiuyueChrono:SetSpecConfig("starfallMode", mode)
        LiuyueChrono:SetSpecConfig("p7LeadStarfall", nil)
    end
    LiuyueChrono:SetSpecConfig("Starfall", mode ~= "manual")
end

-- 智能模式只在这些首领本体利用月蚀已亮、炮还差一个公共冷却的空档。
local earlyBoss = { ["屠龙者格鲁尔"]=650,["格鲁尔"]=650,["埃兰之影"]=658,
    ["玛克扎尔王子"]=661,["夜之魇"]=662 }
local function practiceUnit(unit)
    local enemies = LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
    return enemies and enemies.IsTrainingDummy and enemies:IsTrainingDummy(unit)
end

local function riskyUnit(unit, practice)
    if not UnitExists(unit) or UnitIsDead(unit) or not UnitCanAttack("player",unit)
        or UnitIsUnit(unit,"target") or IsSpellInRange("愤怒",unit) ~= 1 then return false end
    if controlled(unit) then return true end
    if practice and practiceUnit(unit) then return false end
    return not UnitAffectingCombat(unit) or APL:IsAOEIgnoredUnit(unit)
end

local function leadScene()
    local name = UnitName("target")
    local id = earlyBoss[name]
    if not id or not GetInstanceInfo or select(8,GetInstanceInfo())~=(id==650 and 565 or 532)
        or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return false end
    local current = LiuyueChrono.currentEncounterID or 0
    if current~=0 and current~=id and current~=id+100000 then return false end
    local off=LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off[name] or off["balance:"..id] or off["balance:"..(id+100000)]) then return false end
    return id
end

-- 仅保留格鲁尔击飞、碎裂的读条保护。埃兰、夜之魇按玩家实际移动和 DOT 剩余时间走常规循环。
local function gruulDisruption()
    local cast=UnitCastingInfo("target")
    return cast=="大地冲击" or cast=="碎裂"
        or (CS:GetDebuff("player",33525,"HARMFUL") or 0)~=0
        or (CS:GetDebuff("player",33572,"HARMFUL") or 0)~=0
        or (CS:GetDebuff("player",33652,"HARMFUL") or 0)~=0
        or (CS:GetDebuff("player",39187,"HARMFUL") or 0)~=0
end

-- 前置可以早一到两个公共冷却补能或利用炮的冷却空档；智能模式只占原有空档。
local function canLeadStarfall(style, scene, completes, remaining, railCD, railCT, eclipse, win, gcd, delay)
    if railCD > (style == "early" and 2*gcd+win or gcd) then return false end
    local setup = math.max(railCD, gcd+delay)
    if remaining <= railCT+setup+win then return false end
    if completes then return true end
    if eclipse <= railCT+setup+win then return false end
    if style ~= "early" and (not scene or railCD <= win or railCD < gcd-win) then return false end
    -- 已进蚀时优先占用炮的冷却空档，保留旧版末炮次数保护。
    return setup <= railCD or (remaining-railCT-railCD)%60 > setup-railCD+win
end

local function safeStarfall(practice)
    local now = GetTime()
    if timing.fall and now-timing.fall >= 0.4 and now-timing.fall < 5 then return false end
    -- 玩家必须已进战。假人不一定显示进战，旁边的其他假人也不会引怪。
    if IsSpellInRange("愤怒","target") ~= 1 or controlled("target") then return false end
    if not practice and (not UnitAffectingCombat("target") or APL:IsAOEIgnoredUnit("target")) then return false end
    if riskyUnit("focus", practice) then return false end
    for unit in pairs(APL.activePlates or {}) do if riskyUnit(unit, practice) then return false end end
    return true
end

local function recommendStarfall(cover, win)
    -- 实际推荐星落后才开始计时。排队、手套和饰品占用的时间不算施放失败。
    local now = GetTime()
    if cover <= win and (not timing.fall or now-timing.fall >= 5) then timing.fall = now+cover end
    return S.Starfall
end

local function learned(id, name)
    local skills = LiuyueChrono.RotationSkills
    if skills and skills.Learned then return skills.Learned(name,id) end
    return not IsSpellKnown or IsSpellKnown(id)
end

local function allowed(id)
    local skills = LiuyueChrono.RotationSkills
    return not skills or skills.Allowed("balance",id)
end

local function energy(id, cover)
    local dur, stacks = CS:GetBuff("player", id, "HELPFUL|PLAYER")
    if dur == -1 then dur = ECLIPSE_DUR end
    if (dur or 0) <= cover then return 0,0 end
    return dur-cover, math.min(MAX_ENERGY, stacks or 0)
end

local function dotAllowed(unit)
    local policy = LiuyueChrono.TargetPolicy
    if not policy or policy:ShouldDot(UnitName(unit),unit) then return true end
    return unit == "target" and policy.CanDotCouncilTarget and policy:CanDotCouncilTarget()
end

local function dotLeft(unit, id, cover)
    local dur = CS:GetDebuff(unit, id, "HARMFUL|PLAYER") or 0
    if dur == -1 then return 999 end
    return math.max(0, dur - math.max(0, cover-0.1))
end

local function focusDot(cover)
    if not UnitExists("focus") or UnitIsDead("focus") or UnitIsUnit("focus","target")
        or not UnitCanAttack("player","focus") or not UnitAffectingCombat("focus")
        or not dotAllowed("focus") or APL:IsAOEIgnoredUnit("focus") then return end
    local action
    if allowed(S.InsectSwarm) and dotLeft("focus", S.InsectSwarm, cover) <= 0
        and IsSpellInRange("虫群","focus") == 1 then action = S.InsectSwarm
    elseif allowed(S.Moonfire) and dotLeft("focus", S.Moonfire, cover) <= 0
        and IsSpellInRange("月火术","focus") == 1 then action = S.Moonfire end
    if action and not controlled("focus") then return action + FOCUS_OFFSET end
end


LiuyueChrono:RegisterRotation("balance", {
    meta = {
        class = "DRUID", tab = 1, order = 1, label = "鸟德",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 星辰坠落(51点天赋)
            { tab = 1, spellID = 53201, name = "星辰坠落" },
            -- 月神轨道炮(自定义天赋，2026-08-14 用户确认)
            { tab = 1, spellID = 1309397, name = "月神轨道炮" },
        },
    },
    ActionEntries = BALANCE_ACTIONS,
    name = "小六月（德鲁伊-平衡）",

    GetDefaultConfig = function()
        return {
            ForceOfNature = true,
            Starfall = true,
            starfallMode = "auto",
            Innervate = false,
            Prepull = false,
            innervateThreshold = 50,
            preferWrathMode = true,
            focusDot = false,
            autoRailgun = true,      -- 月神轨道炮（鸟德核心爆发，关闭则不推炮）
            autoFaerieFire = true,   -- 精灵之火（冲层期补目标破甲 debuff）
        }
    end,

    GetOptions = function()
        return {
            balHeader = {
                type = "header",
                name = "【鸟德（平衡）专精设置】",
                order = 1,
            },
            ForceOfNature = {
                type = "toggle",
                name = "自动自然之力",
                desc = "Boss战自动施放自然之力（召唤树人）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("ForceOfNature") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("ForceOfNature", v) end,
            },
            Starfall = {
                type = "toggle",
                name = "自动星辰坠落",
                desc = "关闭后改为手动释放。重新启用时恢复上次选择的星落打法。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("Starfall") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("Starfall", v) end,
            },
            starfallMode = {
                type = "select", name = "星辰坠落（施放时机）", order = 3.1,
                values = { auto = "智能判断（推荐）", early = "星落前置", late = "星落后置", manual = "手动释放" },
                desc = "智能根据能量、炮的冷却和怪群判断。前置优先用星落补满太阳能量，已进月蚀时也优先放在炮前。后置优先在炮后释放。手动会同步关闭技能卡。附近有未进战或受控敌人时建议手动。",
                get = starfallMode, set = setStarfallMode,
            },
            Innervate = {
                type = "toggle",
                name = "自动激活",
                desc = "蓝量低于阈值时自动施放激活（阈值见下方滑条）",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("Innervate") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("Innervate", v) end,
            },
            innervateThreshold = {
                type = "range",
                name = "激活蓝量阈值",
                desc = "蓝量低于该百分比时推荐激活（默认50）",
                min = 10, max = 90, step = 5,
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("innervateThreshold") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("innervateThreshold", v) end,
            },
            Prepull = {
                type = "toggle",
                name = "预读星火",
                desc = "脱战时自动预读星火术",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("Prepull") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("Prepull", v) end,
            },
            preferWrathMode = {
                type = "toggle",
                name = "优先愤怒（智能填充）",
                desc = "按法伤/暴击/急速公式实时判断填充：星火含急速读条低于临界值才切星火，否则打愤怒；烈阳之心(太阳井2件)层数自动进愤怒侧评估；关闭退回启发式（自然之赐在身或愤怒读条<0.9秒→星火）",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("preferWrathMode") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("preferWrathMode", v) end,
            },
            focusDot = {
                type = "toggle",
                name = "焦点目标保持DOT",
                desc = "为已接战且在射程内的敌对焦点维护虫群和月火。强制单体、选民和即将开炮时暂停，不会自动切换目标。",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("focusDot") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("focusDot", v) end,
            },
            balNote = {
                type = "description",
                name = "|cFF888888说明：轨道炮鸟德采用双能量系统（太阳/月亮），需叠满3/3触发月蚀后开炮。焦点双 DOT 默认关闭。群体键可对莫罗斯宾客、夜之魇骷髅、邪蹄小鬼和玛瑟里顿导魔者推荐飓风，请自行将鼠标移至安全的聚怪位置。|r",
                order = 11,
                fontSize = "medium",
            },
        }
    end,

    GetActionList = function()
        return {
            {S.Moonfire,    "macro", "/cast 月火术\n/petdefensive\n/petattack", GetSpellTexture("月火术")},
            {S.InsectSwarm, "macro", "/cast 虫群\n/petdefensive\n/petattack", GetSpellTexture("虫群")},
            {S.Starfire,    "macro", "/cast 星火术\n/petdefensive\n/petattack", GetSpellTexture("星火术")},
            {S.FaerieFire,  "spell", "精灵之火"},
            {S.Starfall,    "spell", "星辰坠落"},
            {S.Wrath,       "macro", "/cast 愤怒\n/petdefensive\n/petattack", GetSpellTexture("愤怒")},
            {S.Hurricane,   "macro", "/cast [@cursor,nochanneling] 飓风", GetSpellTexture("飓风")},
            {S.MoonkinForm, "spell", "枭兽形态"},
            {S.ForceOfNature, "macro", "/cast [@Cursor] 自然之力\n/petdefensive\n/petattack", GetSpellTexture("自然之力")},
            {S.Innervate, "macro", "/cast [@player] 激活", GetSpellTexture("激活")},
            {S.Railgun, "macro", "/cast [nochanneling] 月神轨道炮", GetSpellTexture("月神轨道炮")},
            {(0 - S.Railgun), "macro", "/cast [nochanneling] 月神轨道炮", GetSpellTexture("月神轨道炮")},
            {-101, "item", 10},
            {S.InsectSwarm + FOCUS_OFFSET, "macro", "/cast [target=focus] 虫群",   GetSpellTexture("虫群")},
            {S.Moonfire    + FOCUS_OFFSET, "macro", "/cast [target=focus] 月火术", GetSpellTexture("月火术")},
            {6603, "macro", "/startattack [nostealth,harm,nodead]"},
        }
    end,

    GetNextSpell = function()
        -- 空宏保引导，也避免非法目标或走位空档落到自动攻击。
        if UnitChannelInfo("player") or not UnitExists("target") or not UnitCanAttack("player","target")
            or UnitIsDead("target") then return -761 end
        if not IsInMoonkinForm() and learned(S.MoonkinForm,"枭兽形态") then return S.MoonkinForm end

        local moving = GetUnitSpeed("player") > 0
        local casting = UnitCastingInfo("player")
        local firing = casting == "月神轨道炮"
        local combat = UnitAffectingCombat("player")
        local inCombat = combat or casting == "星火术" or casting == "愤怒" or firing
        local canStar, canWrath = allowed(S.Starfire), allowed(S.Wrath)
        if not inCombat and not moving and canStar and LiuyueChrono:GetSpecConfig("Prepull") then
            local pp = LiuyueChrono.Prepull
            if not (pp and pp:Active()) or pp:Within(6) then return S.Starfire end
        end

        local mode, boss = LiuyueChrono:GetAOEMode(), APL:IsTargetBossUnit()
        local win = Util.CastWindow(0)
        local cover = Util.GCDCover(CS:GetSpellCD(61304))
        local remaining = math.max(0, Util.TargetDeadTime()-cover)
        local wrathCT = (select(4, GetSpellInfo(S.Wrath)) or 1500)/1000
        local starCT = (select(4, GetSpellInfo(S.Starfire)) or 3000)/1000
        local railCT = (select(4, GetSpellInfo(S.Railgun)) or 5000)/1000
        local hasRail = learned(S.Railgun,"月神轨道炮")
        local autoRail = hasRail and LiuyueChrono:GetSpecConfig("autoRailgun") ~= false
        local railCD = autoRail and Util.CD(S.Railgun,cover) or 999
        local chosen = math.max(0, SelfBuffDur(B.MoonChosen, ECLIPSE_DUR)-cover)
        local eclipse = math.max(0, SelfBuffDur(B.Eclipse, ECLIPSE_DUR)-cover)
        local solarDur, solar = energy(B.SolarEnergy, cover)
        local lunarDur, lunar = energy(B.LunarEnergy, cover)
        local _, h = CS:GetBuff("player",B.HeavenFire,"HELPFUL|PLAYER")
        local _, w = CS:GetBuff("player",B.StarWrath,"HELPFUL|PLAYER")
        h, w = h or 0, w or 0

        -- 仅预测正在读的这一发。额外层数等光环确认，选民期间不虚构下一轮月蚀。
        if firing then
            chosen, eclipse, railCD, h, w = ECLIPSE_DUR, 0, 60, 5, 5
        elseif casting == "星火术" or casting == "愤怒" then
            local full = solar >= MAX_ENERGY and lunar >= MAX_ENERGY
            if casting == "星火术" then
                h = math.max(0,h-1)
                solarDur, solar = ECLIPSE_DUR, math.min(MAX_ENERGY,solar+1)
            else
                w = math.max(0,w-1)
                lunarDur, lunar = ECLIPSE_DUR, math.min(MAX_ENERGY,lunar+1)
            end
            if chosen == 0 and eclipse == 0 and not full and solar >= MAX_ENERGY and lunar >= MAX_ENERGY then
                eclipse = ECLIPSE_DUR
            end
        end

        local scene = combat and boss and not firing and leadScene()
        local unsafe = scene == 650 and gruulDisruption()
        local railReady = inCombat and autoRail and not unsafe and not moving and chosen <= 0 and railCD <= win
            and math.min(eclipse,remaining) > railCT+railCD
        local burst = boss and not unsafe and LiuyueChrono:GetSpecConfig("autoBurst")~=false
            and LiuyueChrono:GetSpecConfig("enableAutoBurst")~=false
        local gcd = math.max(1,1.5/(1+((UnitSpellHaste and UnitSpellHaste("player")) or 0)/100))
        local fall, bridge = false, false
        local style = starfallMode()
        local fallCD = Util.CD(S.Starfall,cover)
        if combat and burst and (fallCD <= win or (style == "early" and fallCD <= gcd))
            and LiuyueChrono:GetSpecConfig("Starfall") then
            -- 每轮都按当前读条结束后的层数决定。已在读炮时只排炮后技能。
            local completes = eclipse == 0 and solar == MAX_ENERGY-1 and lunar == MAX_ENERGY
                and math.min(solarDur,lunarDur) > win
            local lead = style ~= "late" and autoRail and not moving and chosen == 0
                and (completes or eclipse > 0)
                and canLeadStarfall(style,scene,completes,remaining,railCD,railCT,eclipse,win,gcd,
                    fallCD > win and math.max(gcd,wrathCT) or 0)
            -- 后置在收尾时也给最后一发星火和炮留时间，读不完才改用瞬发。
            local finishing = remaining <= 10 and (not railReady or remaining <= railCT+railCD+win)
            if finishing and style == "late" and autoRail and not moving and chosen == 0 then
                local setup = eclipse > 0 and 0 or (completes and canStar and starCT)
                if setup and math.max(railCD,setup)+railCT+win < remaining
                    and (eclipse == 0 or eclipse > railCD+railCT) then finishing = false end
            end
            local practice = practiceUnit("target")
            -- 练习时如果关了自动炮，智能和前置可独立施放星落。后置仍等手动炮。
            local useNow = lead or chosen > 0 or not hasRail or finishing
                or (practice and not autoRail and style ~= "late")
                or (not railReady and style ~= "late" and (mode == "aoe"
                    or (style == "auto" and mode == "smart" and waveReady())))
            if useNow and allowed(S.Starfall) and Util.SceneBurstOK() and safeStarfall(practice) then
                if fallCD <= win then
                    if lead then return recommendStarfall(cover,win) end
                    fall = true
                elseif lead and canWrath and not completes and not firing then
                    -- 只差一拍时填一次短读条，不停手空等。可用 DOT 在下面优先填这拍。
                    local now = GetTime()
                    bridge = not timing.bridge or now-timing.bridge < 0.4 or now-timing.bridge >= 5
                    if bridge and cover <= win and (not timing.bridge or now-timing.bridge >= 5) then
                        timing.bridge = now+cover
                    end
                end
            end
        end
        local aux = LiuyueChrono.AuxManager
        -- 装备最多会重试 0.55 秒。最后一炮余量不足时优先出手。
        local lastCast = railReady and math.min(remaining,eclipse) <= railCT+railCD+win+0.55
        if combat and burst and aux and not firing and not lastCast then
            local align = railReady or fall or chosen>0
            local wait = autoRail and not align and remaining>12 and railCD<=10
            local ringWindow
            if autoRail then
                -- 轨道炮前一至两拍。星落已补满能量或正在读最后一发时也能命中。
                ringWindow = not moving and chosen<=0 and railCD<=2*gcd+win
                    and math.min(eclipse,remaining)>railCT+math.max(railCD,gcd)+win
            end
            local item = balanceEquipment(aux,align,railReady,wait,remaining<=12,ringWindow,cover,win)
            if item then return item end
        end

        if fall then return recommendStarfall(cover,win) end
        if railReady and not bridge then return boss and S.Railgun or -S.Railgun end
        if inCombat and burst and chosen == 0 and eclipse == 0 and remaining > 3
            and LiuyueChrono:GetSpecConfig("ForceOfNature") and allowed(S.ForceOfNature)
            and Util.CD(S.ForceOfNature,cover) <= win and Util.SceneBurstOK() then
            return S.ForceOfNature
        end
        if combat and mode == "aoe" and not moving and not firing and not unsafe and remaining > 3
            and allowed(S.Hurricane) and Util.CD(S.Hurricane,cover) <= win
            and (not IsUsableSpell or IsUsableSpell("飓风")) and waveReady() then
            return S.Hurricane
        end
        if not unsafe and chosen == 0 and eclipse == 0 then
            if LiuyueChrono:GetSpecConfig("autoFaerieFire") ~= false and remaining >= 5
                and (boss or remaining > 20) and learned(S.FaerieFire,"精灵之火")
                and CS:GetDebuff("target",S.FaerieFire,"HARMFUL") == 0 then return S.FaerieFire end
            if LiuyueChrono:GetSpecConfig("Innervate") and learned(S.Innervate,"激活")
                and Util.CD(S.Innervate,cover) <= win
                and Util.ManaPercent() < (LiuyueChrono:GetSpecConfig("innervateThreshold") or 50) then
                return S.Innervate
            end
        end

        local chosenTime = math.min(chosen,remaining)
        local canDot = remaining >= 5 and dotAllowed("target")
        local canSwarm, canMoon = allowed(S.InsectSwarm), allowed(S.Moonfire)
        local empoweredStar = not unsafe and not moving and h>0 and canStar and chosenTime>starCT
        local empoweredWrath = not unsafe and not moving and w>0 and canWrath and chosenTime>wrathCT
        if canDot then
            -- 按剩余强化层数预留读条时间。保护选民开头两发强化星火，中间有余量就续双 DOT。
            local reserved = (empoweredStar and h*math.max(gcd,starCT) or 0)
                + (empoweredWrath and w*math.max(gcd,wrathCT) or 0)
            if reserved == 0 or (not firing and h<=3 and chosen<=ECLIPSE_DUR-2.5 and chosenTime>reserved+gcd+win) then
                local threshold = math.min(0.45,win+0.1)
                -- 月蚀已亮、炮还没好，提前处理会在炮内或炮后第一拍掉的 DOT。
                if eclipse>0 and railCD>win and railCD<=3 and eclipse>railCD+railCT+win
                    and remaining>railCD+railCT+5 then
                    threshold = math.min(railCD+railCT+gcd,railCT+2*gcd+win)
                end
                local swarm = canSwarm and dotLeft("target",S.InsectSwarm,cover) or 999
                local moon = canMoon and dotLeft("target",S.Moonfire,cover) or 999
                if moon<=threshold and moon<swarm then return S.Moonfire end
                if swarm<=threshold then return S.InsectSwarm end
            end
        end
        if bridge then return S.Wrath end
        if empoweredStar then return S.Starfire end
        if empoweredWrath then return S.Wrath end
        if combat and not unsafe and remaining >= 5 and mode ~= "single" and chosen == 0 and h==0 and w==0
            and not (eclipse > 0 and railCD <= 3)
            and LiuyueChrono:GetSpecConfig("focusDot") then
            local focus = focusDot(cover)
            if focus then return focus end
        end
        if unsafe and canMoon and dotAllowed("target") then return S.Moonfire end
        if moving or unsafe then
            if remaining < 5 and canMoon and dotAllowed("target") then return S.Moonfire end
            return -761
        end
        if remaining <= starCT then
            if canWrath and remaining > wrathCT then return S.Wrath end
            if canMoon and dotAllowed("target") then return S.Moonfire end
        end
        if not canStar then return canWrath and S.Wrath or -761 end
        if not canWrath then return S.Starfire end

        local grace = math.max(0, SelfBuffDur(B.NatureGrace,3)-cover)
        if autoRail and chosen == 0 then
            if solarDur <= starCT+0.5 then return S.Starfire end
            if lunarDur <= wrathCT+0.5 then return S.Wrath end
            -- 手选前置时，保留最后一层太阳给星落，先补缺的月亮。
            if style=="early" and burst and solar==MAX_ENERGY-1 and lunar==MAX_ENERGY-1
                and railCD<=3*gcd and fallCD<=math.max(gcd,wrathCT)+win
                and allowed(S.Starfall) and Util.SceneBurstOK() and safeStarfall(practiceUnit("target")) then
                return S.Wrath
            end
            if solar < MAX_ENERGY and (grace > math.min(starCT,2*wrathCT)
                or (grace > 0 and grace < wrathCT) or (lunar > 0 and solar < 2)) then return S.Starfire end
            if lunar < MAX_ENERGY then return S.Wrath end
            if solar < MAX_ENERGY then return S.Starfire end
        end
        if LiuyueChrono:GetSpecConfig("preferWrathMode") ~= false then
            local _, sunheart = CS:GetBuff("player",B.Sunheart,"HELPFUL|PLAYER")
            if shouldUseStarfire(starCT,casting == "愤怒" and 0 or sunheart) then return S.Starfire end
        elseif grace > 0 or wrathCT < 0.9 then
            return S.Starfire
        end
        return S.Wrath
    end,
})
