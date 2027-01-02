-- ============================================================
-- LiuyueChrono V2 · 爆发组门控
--
-- 只对已确认的当前首领目标开放自动进攻爆发。是否正在首领战不能代替目标判断。
-- 独立于可选的战斗增强。旧配置保留在存档中，不再让小怪绕过检查。
-- 宏的普通版在建表时生成，战斗中按当前目标选择，避免逐帧解析。
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Burst = {}
V2.Burst = Burst

local POTION_IDS = { [40211]=true, [40212]=true, [40213]=true, [40214]=true, [40093]=true, [20007]=true }
local BOMB_IDS = { [42641]=true, [56488]=true, [42741]=true, [41119]=true }
local GLOVES_IDS = { [82174]=true, [82175]=true, [54758]=true }
local RACIAL_IDS = {
    [20572]=true, [33697]=true, [33702]=true, [26297]=true, [20594]=true,
    [20599]=true, [20549]=true, [50613]=true, [28730]=true, [25046]=true,
    [69179]=true, [80483]=true, [59752]=true, [7744]=true, [59542]=true,
    [58984]=true, [20580]=true, [20589]=true, [20577]=true,
}
local TRINKET_SLOTS = { [13] = true, [14] = true }

-- 受"爆发组门控"约束的配置键（循环读 GetSpecConfig 时收敛）：
-- 爆发总开关 / 非Boss爆发 / 工程手套 / 炸弹 / 饰品 / 药水 / 种族爆发
Burst.gatedKeys = {
    autoBurst = true,
    autoBurstNonBoss = true,
    enableAutoBurst = true,
    useGloves = true,
    useBombs = true,
    autoBomb = true,
    autoSaroniteBomb = true,
    useBomb = true, useRacialBurst = true, autoOpenerBurst = true,
    enableThistleTea = true, allowTrashCooldowns = true,
    enableBladeFlurry = true, enableShadowDance = true, enablePreparation = true,
    enableColdBlood = true, enableKillingSpree = true, enableAdrenalineRush = true,
    autoBerserk = true, autoCombustion = true, autoMirror = true,
    useTrinkets = true,
    autoTrinketGate = true,
    usePotions = true,
    autoPotionWithBurst = true,
    autoTrollBurst = true,
}

Burst.stats = { blocked = 0, allowed = 0, watched = 0 }
Burst.lastWatch = 0

-- ============================================================
-- 模式
-- ============================================================
function Burst:Mode() return "boss_only" end
function Burst:SetMode(mode) return mode == "boss_only" end

Burst._bossCtx = nil
Burst._bossCtxAt = 0
function Burst:IsBossContext()
    local t = GetTime()
    if self._bossCtx ~= nil and (t - self._bossCtxAt) < 0.25 then
        return self._bossCtx
    end
    local E = V2.Enemies
    -- 收集器不可用时保守放行，避免误伤爆发
    local v = true
    if E and E.HasBossContext then v = E:HasBossContext() end
    self._bossCtx, self._bossCtxAt = v, t
    return v
end

-- 危险窗口（Boss 危险读条 / 需要跑位）：由 V2.Boss 注册
-- 0.1s 缓存：该判定被 13 个键 × 每次评估反复询问，不去缓存会让 pcall/取表变成热点
Burst.dangerProbe = nil
Burst._danger = false
Burst._dangerAt = -1
function Burst:IsDangerWindow()
    local cfg = V2:Config()
    if not (cfg.burst and cfg.burst.blockOnDanger) then return false end
    if type(self.dangerProbe) ~= "function" then return false end
    local t = GetTime()
    if self._dangerAt >= 0 and (t - self._dangerAt) < 0.1 then
        return self._danger
    end
    local ok, res = pcall(self.dangerProbe)
    self._danger = (ok and res) and true or false
    self._dangerAt = t
    return self._danger
end

-- 目标是否允许开爆发
function Burst:IsVerifiedTarget(unit)
    return V2.Enemies and V2.Enemies:IsBossTarget(unit or "target", true) or false
end

-- 某些随从也出现在首领框体中。保留它们的群攻规则，禁止消耗爆发。
local encounterAdds = {
    [749]={["碎石"]=true, ["岩石元素"]=true},
    [750]={["群居护卫者"]=true},
    [754]={["突击机器人"]=true, ["废物机器人"]=true, ["废弃机器人"]=true, ["炸弹机器人"]=true},
    [756]={["尤格-萨隆的卫士"]=true, ["重压触须"]=true, ["不朽守护者"]=true},
}
function Burst:IsEncounterAdd(name, unit)
    local policy=LiuyueChrono.TargetPolicy
    local role=policy and policy.Actor and policy:Actor(unit or "target")
    if role then return not role.burst end
    local id = tonumber(LiuyueChrono.currentEncounterID) or 0
    if id >= 100000 then id = id - 100000 end
    local adds = encounterAdds[id] or (LiuyueChrono.P7BurstHolds and LiuyueChrono.P7BurstHolds[id])
    if adds and adds[name] then return true end
    local bs = LiuyueChrono.BossStrats
    return bs and bs.IsKarazhanAdd and bs:IsKarazhanAdd(id, name) or false
end

-- 治疗回蓝可对首领框施放，同样检查实际受术单位的首领身份、名单与场景。
function Burst:AllowedOnTarget(unit)
    unit = unit or "target"
    if V2:Enabled() and self:IsDangerWindow() then return false, "danger" end
    if not UnitExists(unit) or not UnitCanAttack("player", unit)
        or UnitIsDead(unit) then return false, "no_target" end
    local now, guid = GetTime(), UnitGUID(unit)
    local enc=LiuyueChrono.currentEncounterID
    if guid and self._targetAt == now and self._targetGUID == guid and self._targetEncounter==enc then
        return self._targetAllowed, self._targetReason
    end
    local name = UnitName(unit)
    local verified = self:IsVerifiedTarget(unit)
    local policy = LiuyueChrono.TargetPolicy
    local hold = LiuyueChrono.BossStrats and LiuyueChrono.BossStrats.BurstHoldAddNames
    local allowed, reason
    if self:IsEncounterAdd(name, unit) or (hold and hold[name]) then
        allowed, reason = false, "encounter_reserve"
    elseif policy and policy.ShouldBurst and not policy:ShouldBurst(name, verified) then
        allowed, reason = false, "target_list"
    elseif verified and LiuyueChrono.RaidMechanics
        and LiuyueChrono.RaidMechanics.Hold(LiuyueChrono.Registry.ResolveActivePlan(),name) then
        allowed, reason = false, "raid_window"
    elseif verified then
        allowed, reason = true, "boss_target"
    else
        allowed, reason = false, "trash_target"
    end
    self._targetAt, self._targetGUID = now, guid
    self._targetEncounter=enc
    self._targetAllowed, self._targetReason = allowed, reason
    return allowed, reason
end

function Burst:AllowOnTrash()
    return self:AllowedOnTarget()
end

function Burst:Effective(raw)
    if not self:AllowOnTrash() then return false end
    return raw
end

-- 兼容旧调用点（语义同 Effective）
function Burst:EffectiveAllowTrash(specValue)
    return self:Effective(specValue)
end

-- ============================================================
-- 分类（诊断用）
-- ============================================================
function Burst:CategoryOfActionID(id)
    if not id then return nil end
    if POTION_IDS[id] then return "potion" end
    if BOMB_IDS[id] then return "bomb" end
    if GLOVES_IDS[id] then return "gloves" end
    if RACIAL_IDS[id] then return "racial" end
    if TRINKET_SLOTS[id] then return "trinket" end
    return nil
end

local CAT_LABEL = { potion = "药水", bomb = "炸弹", gloves = "工程手套", racial = "种族技能", trinket = "饰品" }

-- Build safe versions of mixed action macros before they are installed on the button.
-- 仅在构建动作表时解析。ID 兼容导入动作，中文名兼容未学技能或法术缓存尚未就绪。
local burstSpellIDs = {
    12042,12472,11129,11958,55342,1719,12292,46924,64382,
    13877,13750,51690,51713,14177,14185,31884,3045,19574,23989,53434,34026,9063004,
    51271,49796,47568,49206,49028,1314847,42650,49016,16166,2894,1275836,51533,1320276,
    33831,53201,50334,47241,47193,1122,18540,34433,2825,32182,
}
local burstNames = {}
for name in ("奥术强化 冰冷血脉 燃烧 急速冷却 镜像 鲁莽 碎裂投掷 死亡之愿 利刃风暴 剑刃风暴 "
    .. "剑刃乱舞 冲动 杀戮盛筵 暗影之舞 冷血 伺机待发 复仇之怒 急速射击 狂野怒火 准备就绪 野性呼唤 杀戮命令 疯乱 "
    .. "铜墙铁壁 黑锋冰寒 符文武器增效 召唤石像鬼 符文刃舞 死从天降 亡者大军 邪恶狂乱 狂乱 元素掌握 火元素图腾 野性狼魂 火山 英勇 嗜血 "
    .. "自然之力 星辰坠落 恶魔变形 恶魔增效 地狱火 末日仪式 暗影魔 影遁 逃命专家 食尸 "
    .. "狮心 石像形态 血性狂怒 狂暴 狂野之血 奥术洪流 战争践踏 纳鲁之赐 自利 亡灵意志 超级加速器"):gmatch("%S+") do
    burstNames[name] = true
end
local function AddSpell(id)
    burstNames[tostring(id)] = true
    local name = GetSpellInfo and GetSpellInfo(id)
    if name then burstNames[name] = true end
end
for _, id in ipairs(burstSpellIDs) do AddSpell(id) end
for id in pairs(RACIAL_IDS) do AddSpell(id) end
for id in pairs(GLOVES_IDS) do AddSpell(id) end

local function IsBurstSpell(value)
    if value:find("种族特长", 1, true) or value:find("种族技能", 1, true) then return true end
    local name = value:match("^spell:(%d+)") or value:gsub("%s*%b()%s*$", ""):gsub("%s*（.-）%s*$", "")
    if name == "亡者复生" or name == "46584" then
        local key = LiuyueChrono._currentSpecKey or ""
        return key == "blood_dk_dps" or key:find("^frost_dk") ~= nil
    end
    if not burstNames[name] then return false end
    -- 国服同名技能。术士燃烧、战士嗜血都是常规输出。
    if name == "燃烧" and select(2, UnitClass("player")) == "WARLOCK" then return false end
    if name == "嗜血" and select(2, UnitClass("player")) == "WARRIOR" then return false end
    return true
end

local burstItemNames = {
    ["通用热力工程炸药"]=true, ["萨隆邪铁炸弹"]=true, ["菊花茶"]=true, ["Thistle Tea"]=true,
    ["Global Thermal Sapper Charge"]=true, ["Saronite Bomb"]=true,
}
local function EquipmentKind(value)
    local id = tonumber(value) or tonumber(value:match("^item:(%d+)"))
    if TRINKET_SLOTS[id] then return "trinket" end
    if id == 11 or id == 12 or id == 292883 or id == 1334288
        or value == "格罗玛什之戒" or value == "奏响战歌" then return "ring" end
    if id and id > 30 and GetInventoryItemID then
        for slot = 10, 14 do
            if GetInventoryItemID("player", slot) == id then
                return slot == 10 and "gloves" or (slot <= 12 and "ring" or "trinket")
            end
        end
    end
    local spellName, spellID
    if GetItemSpell then spellName, spellID = GetItemSpell(id or value) end
    if spellID == 1334288 or spellName == "奏响战歌" then return "ring" end
    local slot = GetItemInfoInstant and select(4, GetItemInfoInstant(id or value))
    if not slot and GetItemInfo then slot = select(9, GetItemInfo(id or value)) end
    if slot == "INVTYPE_TRINKET" then return "trinket" end
    if slot == "INVTYPE_FINGER" then return "ring" end
    if slot == "INVTYPE_HAND" then return "gloves" end
end

local function Remove(value, filter)
    local kind = EquipmentKind(value)
    if filter then return kind == filter or (filter == true and (kind == "ring" or kind == "trinket")) end
    if kind or IsBurstSpell(value) then return true end
    local id = tonumber(value) or tonumber(value:match("^item:(%d+)"))
    if id == 10 or id == 7676 or POTION_IDS[id] or BOMB_IDS[id] or burstItemNames[value] then return true end
    local name = id and GetItemInfo and GetItemInfo(id) or value
    return burstItemNames[name] or name:find("药水", 1, true) or name:find("Potion", 1, true)
        or name:find("炸药", 1, true) or (not name:find("活动炸弹", 1, true) and name:find("炸弹", 1, true))
end

-- 先分离条件和 reset，避免把 [@focus,harm] 的逗号当成序列分隔符。
local function FilterBranch(part, sequence, filter)
    local prefix, args = "", part
    while true do
        local head, rest = args:match("^(%s*%b[]%s*)(.*)$")
        if not head and sequence then head, rest = args:match("^(%s*[Rr][Ee][Ss][Ee][Tt]=%S+%s+)(.*)$") end
        if not head then break end
        prefix, args = prefix .. head, rest
    end
    local kept, changed = {}, false
    for token in args:gmatch(sequence and "[^,]+" or ".+") do
        local name = token:match("^%s*!?%s*(.-)%s*$")
        if Remove(name, filter) then changed = true else kept[#kept+1] = token end
    end
    if not changed then return part end
    if #kept > 0 then return prefix .. table.concat(kept, ",") end
end

local sequences = {castsequence=true, castrandom=true, userandom=true, ["施放序列"]=true}
local singles = {cast=true, use=true, petautocaston=true, ["施放"]=true, ["使用"]=true}
function Burst:WithoutOffensiveBurst(action, trinketsOnly)
    -- 仅放行内置的解控和 OT 技能，用户自定义宏仍按进攻规则过滤。
    if LiuyueChrono.RaidMechanics and LiuyueChrono.RaidMechanics.IsDefense(action) then return nil end
    if LiuyueChrono.MageMechanics and LiuyueChrono.MageMechanics.IsDefense(action) then return nil end
    local kind, value = action[2], action[3]
    if kind == "spell" then
        if not trinketsOnly and (IsBurstSpell(tostring(value)) or IsBurstSpell(tostring(action[1]))) then return false end
        if value == 1334288 or value == "奏响战歌" then
            if trinketsOnly ~= "trinket" then return false end
        end
        return nil
    end
    if kind == "item" then
        if Remove(tostring(value), trinketsOnly) then return false end
        return nil
    end
    if kind ~= "macro" or type(value) ~= "string" then return nil end
    local lines, changed, hasAction = {}, false, false
    -- 增强萨及部分导入宏在这里仍使用安全按钮的换行占位符。
    value = value:gsub("@NL@", "\n"):gsub("\r\n?", "\n")
    for line in (value .. "\n"):gmatch("([^\n]*)\n") do
        local cmd, arguments = line:match("^%s*/([^%s%[]+)%s*(.*)$")
        cmd = cmd and cmd:lower()
        if singles[cmd] or sequences[cmd] then
            local kept = {}
            for part in arguments:gmatch("[^;]+") do
                local clean = FilterBranch(part, sequences[cmd], trinketsOnly)
                if clean ~= part then changed = true end
                if clean and clean:find("%S") then kept[#kept + 1] = clean end
            end
            if #kept > 0 then
                lines[#lines+1] = "/" .. cmd .. " " .. table.concat(kept, ";")
                hasAction = true
            end
        elseif cmd == "click" and not trinketsOnly and arguments ~= "StaticPopup1Button1" then
            -- 外部按钮的动作内容无法验证，普通目标不代点。
            changed = true
        else
            lines[#lines+1] = line
        end
    end
    if not changed then return nil end
    -- 只剩提示、自动攻击或宠物命令时，退回本专精填充，不让空宏占用输出。
    if not hasAction then return false end
    return table.concat(lines, "\n")
end

function Burst:WatchRecommendation(id)
    if not V2:Enabled() or id == nil then return end
    local cat = self:CategoryOfActionID(id)
    if not cat then return end
    self.stats.watched = self.stats.watched + 1
    if self:AllowedOnTarget() then return end
    local t = GetTime()
    if t - self.lastWatch < 5 then return end
    self.lastWatch = t
    V2:Debug("爆发挂件泄漏：%s(id=%s) 在小怪场景被推荐（mode=boss_only）", CAT_LABEL[cat] or cat, tostring(id))
end

function Burst:Invalidate()
    self._bossCtx = nil
    self._bossCtxAt = 0
    self._dangerAt = -1
    self._targetAt = nil
end

-- 注册到 V2 的配置收敛表：这些键在评估期统一过一遍小怪抑制
for key in pairs(Burst.gatedKeys) do
    V2:RegisterOverlay(key, function(raw)
        return Burst:Effective(raw)
    end)
end

function Burst:OnEvent(event)
    if event == "ENCOUNTER_START" or event == "ENCOUNTER_END"
        or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_TARGET_CHANGED" then
        self:Invalidate()
    end
end

-- ============================================================
-- 诊断
-- ============================================================
local TARGET_REASON = {
    danger="危险读条窗口", no_target="当前无有效敌对目标",
    encounter_reserve="为首领阶段保留爆发", target_list="当前目标在禁爆名单",
    boss_target="已确认首领目标或训练假人", trash_target="当前目标是普通小怪",
}
function Burst:Diagnose()
    local lines = {}
    lines[#lines + 1] = "自动爆发仅限当前首领目标及训练假人"
    lines[#lines + 1] = string.format("BOSS 场景：%s　危险窗口：%s",
        self:IsBossContext() and "是" or "否", self:IsDangerWindow() and "是" or "否")
    local allowed, reason = self:AllowedOnTarget()
    lines[#lines + 1] = string.format("当前是否放行：%s（%s）",
        allowed and "放行" or "拦截", TARGET_REASON[reason] or reason or "-")
    lines[#lines + 1] = string.format("统计：放行 %d / 拦截 %d / 挂件观测 %d",
        self.stats.allowed, self.stats.blocked, self.stats.watched)
    return lines
end
