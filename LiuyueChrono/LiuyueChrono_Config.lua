local _, LiuyueChrono = ...

-- 通用配置默认值（跨专精共享）
local DefaultConfig = {
    enabled = true,
    ui2Background = "crane",
    ui2Palette = "apricot",
    ui2ReduceMotion = false,
    -- 性能模式（2026-11-02）：auto=自适应 / low=低配（弱机） / high=高配（更快跟手）
    -- 只影响推荐刷新频率与敌人快照缓存，不改任何伤害判定
    perfPreset = "auto",
    -- 自动诊断只在主动打开详细提示后显示。距离采样单独按会话启用，不读取旧存档的 rangeTrace。
    verbose = false,
    -- 消失躲技能成功后喊话（玩家名 + 技能名 + 剩余秒数）
    vanishDodgeSay = true,
    -- 躲成功播报走 /e 表情频道（关掉则只在自己聊天框显示）
    vanishDodgeSayEmote = true,
    -- 帧统计：combat（默认，只在战斗中统计） / always / off
    frameStats = "combat",
    -- 自动驱散（2026-11-02）：治疗专精在小队里自动推荐驱散，默认关（治疗习惯差异大）
    autoDispel = false,
    -- 旧版 autoEnemyTarget 仅供迁移，未设置时由 TargetPolicy 按专精决定默认值。
    -- BOSS 策略
    bossStratsEnabled = true,
    disabledBosses = {},
    -- 按键（双键位：主/副，两个键触发同一输出按钮）
    keybind = "",
    keybind2 = "",
    -- 其它通用开关
    enableVoiceAlert = true,
    -- 宠物姿态条开关（2026-10-28 用户加，仅猎人/术士生效）：全局共享单个姿态面板，故走通用配置。
    -- true=显示姿态条并按 petStance 配置改写宠物指令（现状）；false=隐藏姿态条、强制 smart 智能态
    -- （宏原样 pass-through、宝宝随猎人正常攻击=宠物控制器加入前的原始默认行为），并停用姿态对抢侦测。
    showPetStanceBar = true,
    -- 动态施法队列窗口：按专精自动写 SpellQueueWindow（法系400/猎人250/近战180/猫150）
    autoSpellQueue = true,
    -- 省资源模式已移除（2026-08-31）：建池大卡已由延迟启动+时间切片根治；
    -- 旧存档残留的 lowResourceMode 字段不再被任何消费者读取，无害保留。
    -- 战斗时长（整合计时+死亡预估+手动时长）
    enableBossTimer = false,
    -- 手动Boss战斗时长设定（秒），nil=未设定走兗底模式
    manualBossTime = nil,
    manualBossTarget = nil,
    -- DPS预估战斗时长（线路4）
    enableDpsPrediction = false,  -- 默认关闭，不影响通用逻辑
    raidTemplate = "farm",        -- 团队类型模板：speedrun/farm/casual
    -- 职业/专精选择
    selectedClass = "ROGUE",
    selectedSpec = "subtlety",
    -- 注：监控面板/施法序列/物品监控/战斗计时条/小地图收纳管理的开关与位置配置
    -- 已随模块迁移至独立插件「小六月工具箱」（LiuyueToolboxDB），首次启动自动迁移
    -- 小地图入口图标默认显示且不可隐藏（无配置项），仅角度存 minimapIconAngle
    -- 药水配置（跨职业通用）
    -- 【11-14】手套"憋"上限（秒）：连续该憋这么久还没等到爆发，就强制卡 CD 放
    glovesHoldMax = 15,
    -- 【11-14】临死倾泻：Boss 血量 ≤ 这个百分比就直接用掉手套（多 Boss 战除外）
    glovesExecuteHp = 15,
    prepPotionMode = "target",  -- 旧配置保持选中合法首领时推荐
    prepPotionLead = 1.2,
    prepPotionNoTarget = false,
    potionRequireFlask = false,
    preCombatPotion = "none",   -- 战斗前药水：none/speed/wild_magic
    combatPotion = "none",      -- 战斗中药水：none/speed/wild_magic
    -- 【11-14】第二瓶（战斗内）药水的时机：auto/burst/execute/open/none
    potion2Mode = "auto",
    -- 【11-14】斩杀留药门槛（秒）：预估战斗 ≥ 此值才留药等斩杀；默认 90（原写死 150）
    potionExecHoldT = 90,
    -- 辅助执行拆分（AuxManager，跨职业通用）：每类独立开关，可单独拆分执行
    auxHealthstone = true,      -- 治疗石自动吃（血量阈值触发）
    auxHealthstonePct = 40,     -- 治疗石血量阈值（%）
    auxRacial = true,           -- 种族爆发独立执行
    auxRacialMode = "burst",    -- 种族时机：burst随爆发窗 / cd卡CD
    auxTrinket = true,          -- 兼容旧配置，关闭等价于饰品手动
    auxTrinketMode = "smart",
    auxRingMode = "smart",
    -- 优先治疗目标（2026-10-12 用户加）：3 槽自定义优先目标，仅治疗职业面板可维护。
    -- 数组元素 {guid=, name=}，GUID 主匹配防重名/错字；套盾/道标/回春/大地盾及团刷优先给这些目标。
    priorityHealTargets = {},
    -- 不治疗名单（2026-10-16 用户加）：面板里取消勾选/右键排除的
    -- 队友，数组元素 {guid=, name=}，运行时从治疗单位池剔除，不再作为任何治疗目标。默认空=全员可治疗。
    healExcludeTargets = {},
    -- 通用停疗光环（2026-10-16 用户加）：法术ID数组，
    -- 目标身上带任一即整目标停疗（如"无法被治疗/治疗有害"机制debuff）。默认空=不启用、零开销。
    stopHealAuraIds = {},
    -- 各专精独立配置（泛化：不再枚举具体专精，缺表按需建）
    specs = {},
}

function LiuyueChrono:InitConfig()
    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}

    -- 旧开关同时管戒指和饰品。首次升级保留手动和卡 CD，以后各自独立。
    local db = LiuyueChronoCommunityDB
    if db.auxTrinket == false then db.auxTrinketMode = "manual" end
    if db.auxTrinketMode == "burst" then db.auxTrinketMode = "smart" end
    if db.auxRingMode == nil then db.auxRingMode = db.auxTrinketMode end

    -- 合并通用默认值
    for k, v in pairs(DefaultConfig) do
        if LiuyueChronoCommunityDB[k] == nil then
            LiuyueChronoCommunityDB[k] = v
        end
    end

    -- 确保结构存在（specs 泛化：不枚举专精，缺表按需建）
    LiuyueChronoCommunityDB.disabledBosses = LiuyueChronoCommunityDB.disabledBosses or {}
    LiuyueChronoCommunityDB.specs = LiuyueChronoCommunityDB.specs or {}
    -- 旧兽王快捷面板与专精页各用一个键。有一处明确关闭就保留关闭，迁移后只读专精键。
    for _, cfg in pairs(LiuyueChronoCommunityDB.specs) do
        if type(cfg) == "table" and cfg.autoPorcupine ~= nil then
            if cfg.autoHaozhu == nil or cfg.autoPorcupine == false then cfg.autoHaozhu = cfg.autoPorcupine end
            cfg.autoPorcupine = nil
        end
    end
    -- 多方案选择表：[专精] = 选中的方案 planId，缺省回落内置方案（planId==专精名）
    LiuyueChronoCommunityDB.selectedPlanBySpec = LiuyueChronoCommunityDB.selectedPlanBySpec or {}
    -- 导入方案存档表：[planId] = { code=LYS1串, enabled, importedAt }（Phase 3）
    LiuyueChronoCommunityDB.importedPlans = LiuyueChronoCommunityDB.importedPlans or {}
    -- 优先治疗目标（数组，元素 {guid,name}）：确保独立表存在（写侧统一走 SetConfig 整体替换，不 table.insert 避免污染默认引用）
    LiuyueChronoCommunityDB.priorityHealTargets = LiuyueChronoCommunityDB.priorityHealTargets or {}
    -- 不治疗名单（数组，元素 {guid,name}）与停疗光环ID（数组）：同样确保独立表存在
    LiuyueChronoCommunityDB.healExcludeTargets = LiuyueChronoCommunityDB.healExcludeTargets or {}
    LiuyueChronoCommunityDB.stopHealAuraIds = LiuyueChronoCommunityDB.stopHealAuraIds or {}

    -- selectedSpec 合法性校验已移交 Registry（PLAYER_LOGIN 时执行，
    -- 本文件加载早于循环文件，此处注册表尚未就绪）

    -- 兼容旧版配置：把顶层敏锐专用项迁移到 specs.subtlety
    LiuyueChronoCommunityDB.specs.subtlety = LiuyueChronoCommunityDB.specs.subtlety or {}
    local legacySubKeys = {
        "autoTricks", "autoTricksNonBoss",
        "autoBurst", "autoBurstNonBoss", "useExposeArmor", "smartAOE",
        "enableBossOpener",
    }
    for _, k in ipairs(legacySubKeys) do
        if LiuyueChronoCommunityDB[k] ~= nil and LiuyueChronoCommunityDB.specs.subtlety[k] == nil then
            LiuyueChronoCommunityDB.specs.subtlety[k] = LiuyueChronoCommunityDB[k]
        end
    end
end

-- ============================================================
-- 手动Boss时长：战斗锁存（2026-09-10）
-- 口径：手动时长必须战斗前填写，战斗中临时修改一律视为无效。
-- 机制：进战瞬间把 manualBossTime/manualBossTarget 快照进锁存槽；锁定期内
--       GetConfig 这两个 key 一律返回快照（DB 被改也不影响本场），SetConfig
--       同期拒绝写入。所有消费者（敏锐 TargetDeadTime/VP计划加载、四专精药水
--       EstTotalT、BossTimer 回显、/lyc vp status）无需改动即自动生效。
-- 脱战延迟释放：敏锐贼消失会短暂脱战（约2秒，同 PotionManager 口径），立即
--       释放会让续战重新锁存到战斗中被改动的脏值；5 秒与 BossTimer 脱战尾显窗
--       同步，尾显末刷时 UI 锁定态一并解除。
-- ============================================================
local MANUAL_LOCK_KEYS = { manualBossTime = true, manualBossTarget = true }
local MANUAL_LOCK_RELEASE_DELAY = 5
local manualLock = nil          -- {time=, target=} 进战快照；nil=未锁定（战前可改）
local manualLockReleaseAt = 0   -- 脱战后的待释放时刻；0=无待释放

local function SnapshotManualLock()
    return {
        time = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.manualBossTime or nil,
        target = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.manualBossTarget or nil,
    }
end

-- 锁存态维护（惰性调用，无常驻 OnUpdate）：
-- ①进战兜底补锁：断线重连/登录后已在战斗时 PLAYER_REGEN_DISABLED 不会触发
-- ②脱战满延迟释放
local function EnsureManualLock()
    if not manualLock then
        if InCombatLockdown() then
            manualLock = SnapshotManualLock()
            manualLockReleaseAt = 0
        end
    elseif manualLockReleaseAt > 0 and GetTime() >= manualLockReleaseAt then
        manualLock = nil
        manualLockReleaseAt = 0
    end
    return manualLock
end

-- 供 UI 层查询：手动时长是否处于战斗锁定期（锁定期内禁止输入）
function LiuyueChrono:IsManualTimeLocked()
    return EnsureManualLock() ~= nil
end

local manualLockFrame = CreateFrame("Frame")
manualLockFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
manualLockFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
manualLockFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        -- 进战锁存战前设定；消失续战时锁存尚未释放，保持原快照不重锁
        if not manualLock then
            manualLock = SnapshotManualLock()
        end
        manualLockReleaseAt = 0
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- 脱战不立即释放，置延迟时刻交由 EnsureManualLock 惰性解锁
        if manualLock then
            manualLockReleaseAt = GetTime() + MANUAL_LOCK_RELEASE_DELAY
        end
    end
end)

function LiuyueChrono:GetConfig(key)
    if not LiuyueChronoCommunityDB then
        return DefaultConfig[key]
    end
    if key then
        -- 手动Boss时长战斗锁存：锁定期内返回进战快照，屏蔽战斗内的任何改动
        if MANUAL_LOCK_KEYS[key] then
            local lock = EnsureManualLock()
            if lock then
                if key == "manualBossTime" then return lock.time end
                return lock.target
            end
        end
        return LiuyueChronoCommunityDB[key]
    end
    return LiuyueChronoCommunityDB
end

-- 返回 false 表示写入被战斗锁存拒绝（手动Boss时长仅战前可改）
function LiuyueChrono:SetConfig(key, value)
    if not LiuyueChronoCommunityDB then
        LiuyueChrono:InitConfig()
    end
    if MANUAL_LOCK_KEYS[key] and EnsureManualLock() then
        return false
    end
    if key == "auxTrinketMode" or key == "auxRingMode" then
        if value == "burst" then value = "smart" end
        if value ~= "smart" and value ~= "cd" then value = "manual" end
        if key == "auxTrinketMode" then LiuyueChronoCommunityDB.auxTrinket = value ~= "manual" end
    elseif key == "auxTrinket" then
        LiuyueChronoCommunityDB.auxTrinketMode = value and "smart" or "manual"
    end
    LiuyueChronoCommunityDB[key] = value
    return true
end

-- 解析当前活跃方案：优先走 Registry（多方案选择表），
-- Registry 未就绪（加载早期）时回落 selectedSpec，与 Phase 1 行为一致
local function ActivePlan()
    local Registry = LiuyueChrono.Registry
    if Registry and Registry.ResolveActivePlan then
        return Registry.ResolveActivePlan()
    end
    return (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec) or "subtlety"
end

-- 读取当前活跃方案的配置项（懒合并默认值）
-- ★V2 叠加：这些键只在"循环评估期"（RotationButton 读推荐前）收敛，
--   UI 打开/存档读写不受影响（否则复选框会随目标在真假之间跳）。
--   收敛只做"抑制"：绝不反向开启用户关掉的开关。
--   具体键与规则由各模块在加载时注册到 V2.overlays（Burst/Move），这里不再硬编码。
local V2_OVERLAY_KEYS = {
    autoCharge = true, prePullCharge = true,
}

-- 旧版增强总开关只迁移一次，防止旧档全手动升级后重新开火元素。
local function migrateEnhTotems(spec,cfg)
    if spec~="enhancement" or cfg.autoTotems==nil then return end
    if cfg.autoTotems==false then
        if cfg.enhCallMode==nil then cfg.enhCallMode=3 end
        if cfg.enhMagmaMode==nil then cfg.enhMagmaMode=3 end
        cfg.useFireElemental=false
    end
    cfg.autoTotems=nil
end
local function RawSpecConfig(spec, key)
    LiuyueChronoCommunityDB.specs = LiuyueChronoCommunityDB.specs or {}
    local cfg = LiuyueChronoCommunityDB.specs[spec] or {}
    migrateEnhTotems(spec,cfg)
    if key == nil then
        return cfg
    end
    if cfg[key] ~= nil then
        return cfg[key]
    end
    -- 懒合并：从专精模块默认值取
    local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[spec]
    if rot and rot.GetDefaultConfig then
        local def = rot.GetDefaultConfig()
        if def and def[key] ~= nil then
            return def[key]
        end
    end
    return nil
end

-- 原始值（不叠加任何平台层收敛）：UI 显示、迁移、导出用
function LiuyueChrono:GetSpecConfigRaw(key)
    if not LiuyueChronoCommunityDB then return nil end
    return RawSpecConfig(ActivePlan(), key)
end

-- ============================================================
-- 【11-14】辅助技能统一开关判定（手套 / 炸弹 / 药水）
--   历史坑：部分专精自己直推手套席位(-112)/炸弹席位，绕过了 AuxManager 的开关检查，
--   于是"关掉开关还在用"。统一走下面三个函数，任何一处关掉都算关。
--   键名兼容：炸弹有 useBombs（新版）与 useBomb（增强萨历史键）两种，任一为 false 即关。
-- ============================================================
function LiuyueChrono:IsGlovesEnabled()
    return self:GetSpecConfig("useGloves") ~= false
end

function LiuyueChrono:IsBombsEnabled()
    if self:GetSpecConfig("useBombs") == false then return false end
    if self:GetSpecConfig("useBomb") == false then return false end
    return true
end

LiuyueChrono.EquipmentModeLabels = { smart = "智能", cd = "卡CD", manual = "手动", __order = {"smart", "cd", "manual"} }

function LiuyueChrono:EquipmentMode(key)
    if key == "auxTrinketMode" and self:GetConfig("auxTrinket") == false then return "manual" end
    local mode = self:GetConfig(key)
    if mode == nil or mode == "burst" then return "smart" end
    return (mode == "smart" or mode == "cd") and mode or "manual"
end

local function equipmentAllowed(self)
    local burst = self.V2 and self.V2.Burst
    if burst and not burst:AllowedOnTarget() then return false end
    return self:GetSpecConfigRaw("enableAutoBurst") ~= false and self:GetSpecConfigRaw("autoBurst") ~= false
end

function LiuyueChrono:IsTrinketEnabled()
    return self:EquipmentMode("auxTrinketMode") ~= "manual"
        and self:GetSpecConfigRaw("useTrinkets") ~= false and equipmentAllowed(self)
end

function LiuyueChrono:IsRingEnabled()
    return self:EquipmentMode("auxRingMode") ~= "manual" and equipmentAllowed(self)
end

function LiuyueChrono:IsPotionEnabled()
    return self:GetConfig("autoCombatPotion") ~= false
end

function LiuyueChrono:GetSpecConfig(key)
    local spec = ActivePlan()
    if not LiuyueChronoCommunityDB then
        return nil
    end
    local value = RawSpecConfig(spec, key)
    -- 只在循环评估期收敛（LiuyueChrono._v2Eval 由读数入口置位），UI/存档仍读原始值
    if key ~= nil and LiuyueChrono._v2Eval then
        local V2 = LiuyueChrono.V2
        local burst = V2 and V2.Burst
        if V2 and V2.Overlay and (V2_OVERLAY_KEYS[key] or (burst and burst.gatedKeys and burst.gatedKeys[key])) then
            return V2:Overlay(key, value)
        end
    end
    return value
end

-- 写入当前活跃方案的配置项
function LiuyueChrono:SetSpecConfig(key, value)
    if not LiuyueChronoCommunityDB then
        LiuyueChrono:InitConfig()
    end
    local spec = ActivePlan()
    LiuyueChronoCommunityDB.specs = LiuyueChronoCommunityDB.specs or {}
    LiuyueChronoCommunityDB.specs[spec] = LiuyueChronoCommunityDB.specs[spec] or {}
    LiuyueChronoCommunityDB.specs[spec][key] = value
end

-- 合并某方案的所有默认值到存档（用于切换专精/方案后补齐缺失项；
-- 内置方案 planId==specKey，传专精名同样有效）
function LiuyueChrono:MergeSpecDefaults(spec)
    spec = spec or ActivePlan()
    if not LiuyueChronoCommunityDB then return end
    LiuyueChronoCommunityDB.specs = LiuyueChronoCommunityDB.specs or {}
    LiuyueChronoCommunityDB.specs[spec] = LiuyueChronoCommunityDB.specs[spec] or {}
    migrateEnhTotems(spec,LiuyueChronoCommunityDB.specs[spec])
    local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[spec]
    if rot and rot.GetDefaultConfig then
        local def = rot.GetDefaultConfig()
        if def then
            for k, v in pairs(def) do
                if LiuyueChronoCommunityDB.specs[spec][k] == nil then
                    LiuyueChronoCommunityDB.specs[spec][k] = v
                end
            end
        end
    end
end

function LiuyueChrono:ResetConfigs()
    LiuyueChronoCommunityDB = {}
    if type(LiuyueChronoCommunityCharDB) == "table" then LiuyueChronoCommunityCharDB.manualPlans = nil end
    self._manualPlan = nil
    self:InitConfig()
end

-- ============================================================
-- 方案切换单一入口（专精自动检测变更与手动选方案均走这里）
-- 时序：休眠旧活跃方案 → 写存档（专精+方案选择）→ 唤醒新方案 → 补默认配置/施法队列/刷新面板；
-- 钩子可选且须幂等，未实现的方案无感知；同方案重复调用不重复派发
-- ============================================================
function LiuyueChrono:SwitchPlan(newSpec, newPlanId, manual)
    if not LiuyueChronoCommunityDB then
        self:InitConfig()
    end
    newPlanId = newPlanId or ((LiuyueChronoCommunityDB.selectedPlanBySpec or {})[newSpec]) or newSpec
    local Registry = self.Registry
    if Registry and Registry.IsPlanAvailable and not Registry.IsPlanAvailable(newPlanId) then
        self:Print("方案切换失败：" .. tostring(newPlanId) .. " 未注册")
        return false
    end
    local oldPlan = ActivePlan()
    local rotations = self.Rotations
    if oldPlan ~= newPlanId then
        local oldRot = rotations and rotations[oldPlan]
        if oldRot and oldRot.OnDeactivate then
            pcall(oldRot.OnDeactivate)
        end
    end
    LiuyueChronoCommunityDB.selectedSpec = newSpec
    LiuyueChronoCommunityDB.selectedPlanBySpec = LiuyueChronoCommunityDB.selectedPlanBySpec or {}
    self._manualPlan = manual and newPlanId or nil
    if not manual then LiuyueChronoCommunityDB.selectedPlanBySpec[newSpec] = newPlanId end
    if oldPlan ~= newPlanId then
        local newRot = rotations and rotations[newPlanId]
        if newRot and newRot.OnActivate then
            pcall(newRot.OnActivate)
        end
    end
    self:MergeSpecDefaults(newPlanId)
    if self.Util and self.Util.ApplySpellQueueWindow then
        pcall(self.Util.ApplySpellQueueWindow, newPlanId)
    end
    -- 方案席位表不同，需通知按键按钮重建（战斗中挂起到脱战补建，与专精切换同语义）
    if oldPlan ~= newPlanId and self.RotationButton and self.RotationButton.OnSpecChanged then
        pcall(self.RotationButton.OnSpecChanged, self.RotationButton, newPlanId)
    end
    if self.RebuildSpecOptions then
        pcall(self.RebuildSpecOptions)
    end
    return true
end

LiuyueChrono:InitConfig()
