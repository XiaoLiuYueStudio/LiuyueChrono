-- ============================================================
-- 专精方案注册中心（Phase 1 平台化：自注册收编）
-- 各循环文件通过 LiuyueChrono:RegisterRotation(specKey, def) 注册，
-- 并在 def.meta 声明职业/天赋树/关键天赋/施法队列窗口等元数据；
-- 本文件把原先散落在 TalentCheck/APL/Config/UI/Util/主文件 六处的
-- 硬编码表统一收编为注册表派生数据，新增专精只需写一个方案文件。
--
-- 加载时序：本文件在 APL 之后、全部 Rotation 文件之前加载（仅依赖主文件
-- Print，不依赖任何循环文件），各循环文件加载时即向本中心注册；
-- 注册表查询惰性重建，TalentCheck 等后续文件运行时读取即可。
-- 历史教训（v1.0.30-beta 首版）：本文件曾排在全部循环文件之后，
-- 导致第一个循环文件调用 RegisterRotation 时注册中心尚未加载、报错中断，
-- WoW 会中止该插件后续所有文件加载（天赋检测/界面/按钮全部失效）。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local Registry = {}
LiuyueChrono.Registry = Registry

local MELEE_SQW_DEFAULT = 180     -- 无 meta.sqw 声明时的近战兜底值（与原 Util 口径一致）
local MELEE_SQW_LABEL = "近战180"

-- ============================================================
-- 索引缓存（每次注册后置脏，查询时惰性重建）
-- ============================================================
local dirty = true
local cache = {}

-- 内置方案快照：PLAYER_LOGIN 时刻（导入方案注册之前）已注册者即内置；
-- 导入方案不得撞名内置、不得覆盖（Phase 3 导入导出安全约束）
local builtinPlans = {}

local function Warn(msg)
    if LiuyueChrono.Print then
        LiuyueChrono:Print("|cFFFF8800[方案注册] " .. msg .. "|r")
    else
        DEFAULT_CHAT_FRAME:AddMessage("|cFFFF8800[方案注册] " .. msg .. "|r")
    end
end

local function Rebuild()
    local classSpecMap = {}   -- class -> { [tab] = specKey }
    local keyTalents = {}     -- class -> { {tab, spellID, name, 标记...}, ... }
    local specClass = {}      -- planId -> class（内置方案 planId==specKey）
    local sqw = {}            -- planId -> 施法队列窗口推荐值
    local sqwLabel = {}       -- planId -> 推荐值分类标签
    local available = {}      -- planId -> true
    local supported = {}      -- class -> true
    local plansBySpec = {}    -- class -> tab -> { {planId, name, order}, ... }（多方案下拉用）

    for specKey, rot in pairs(LiuyueChrono.Rotations) do
        local meta = (type(rot) == "table") and rot.meta
        if meta and meta.class then
            specClass[specKey] = meta.class
            supported[meta.class] = true
            available[specKey] = true
            if meta.tab then
                classSpecMap[meta.class] = classSpecMap[meta.class] or {}
                -- 同一棵天赋树可挂多套方案（防护战 / 复仇战 / 导入方案）：
                -- tab→specKey 只给「基础内置方案」占位；变体方案（meta.baseSpec，如复仇战）
                -- 与导入方案（rot.imported）都不抢占，避免天赋自动识别在多个方案间反复跳。
                local prevSpec = classSpecMap[meta.class][meta.tab]
                local prevRot = prevSpec and LiuyueChrono.Rotations[prevSpec]
                local prevVariant = prevRot and (prevRot.imported == true
                    or (type(prevRot.meta) == "table" and prevRot.meta.baseSpec ~= nil))
                local incomingVariant = (rot.imported == true) or (meta.baseSpec ~= nil)
                if not prevSpec or (not incomingVariant and prevVariant) then
                    classSpecMap[meta.class][meta.tab] = specKey
                end
                plansBySpec[meta.class] = plansBySpec[meta.class] or {}
                plansBySpec[meta.class][meta.tab] = plansBySpec[meta.class][meta.tab] or {}
                plansBySpec[meta.class][meta.tab][#plansBySpec[meta.class][meta.tab] + 1] = {
                    planId = specKey,
                    name = meta.planLabel or meta.label or specKey,
                    order = meta.planOrder or meta.order or 999,
                    imported = rot.imported == true,   -- UI 显示"导入"角标用（Phase 3）
                }
            end
            if type(meta.keyTalents) == "table" then
                keyTalents[meta.class] = keyTalents[meta.class] or {}
                for _, t in ipairs(meta.keyTalents) do
                    keyTalents[meta.class][#keyTalents[meta.class] + 1] = t
                end
            end
            if meta.sqw then sqw[specKey] = meta.sqw end
            if meta.sqwLabel then sqwLabel[specKey] = meta.sqwLabel end
        end
    end

    -- 同一专精的多方案按 order 排序（方案下拉列表展示顺序）
    for _, tabs in pairs(plansBySpec) do
        for _, list in pairs(tabs) do
            table.sort(list, function(a, b) return a.order < b.order end)
        end
    end

    cache.classSpecMap = classSpecMap
    cache.keyTalents = keyTalents
    cache.specClass = specClass
    cache.sqw = sqw
    cache.sqwLabel = sqwLabel
    cache.available = available
    cache.supported = supported
    cache.plansBySpec = plansBySpec
    cache.classSpecsList = {}   -- class -> 下拉列表，按需生成并缓存
    dirty = false
end

local function EnsureBuilt()
    if dirty then Rebuild() end
end

-- ============================================================
-- 注册入口：循环文件与导入方案的唯一入口
-- ============================================================
function LiuyueChrono:RegisterRotation(specKey, def)
    if type(specKey) ~= "string" or specKey == "" then
        Warn("注册失败：specKey 非法")
        return
    end
    if type(def) ~= "table" then
        Warn("注册失败：" .. specKey .. " 定义不是表")
        return
    end
    if type(def.GetNextSpell) ~= "function" then
        Warn("注册失败：" .. specKey .. " 缺少 GetNextSpell")
        return
    end
    if type(def.ActionEntries) ~= "table" then
        Warn("注册失败：" .. specKey .. " 缺少 ActionEntries 席位表")
        return
    end
    if type(def.meta) ~= "table" or type(def.meta.class) ~= "string" then
        Warn("警告：" .. specKey .. " 缺少 meta.class，天赋识别/职业隔离将对其失效")
    end
    if self.Rotations[specKey] and self.Rotations[specKey] ~= def then
        Warn("警告：" .. specKey .. " 被重复注册，后者覆盖前者")
    end
    -- 导入方案不得覆盖内置方案（撞名在 PlanLoader 已拦，此处为底线防御）
    if def.imported and builtinPlans[specKey] then
        Warn("拒绝导入方案覆盖内置方案：" .. specKey)
        return
    end
    self.Rotations[specKey] = def
    dirty = true
end

-- ============================================================
-- 查询 API（供六个内核消费点调用）
-- ============================================================

-- 职业 → 天赋树 → 专精映射（TalentCheck 用）
function Registry.GetClassSpecMap()
    EnsureBuilt()
    return cache.classSpecMap
end

-- 职业 → 关键天赋清单（TalentCheck 用，条目含 bearMark 等标记）
function Registry.GetKeyTalents()
    EnsureBuilt()
    return cache.keyTalents
end

-- 方案 → 所属职业（APL 职业隔离门控用）
function Registry.GetPlanClass(planId)
    EnsureBuilt()
    return cache.specClass[planId]
end

-- 兼容别名：旧消费点仍以 specKey 查询（内置方案 planId==specKey，值不变）
function Registry.GetSpecClass(spec)
    return Registry.GetPlanClass(spec)
end

-- 某专精（职业+天赋树）已注册的全部方案，按 order 排序（方案下拉用）
function Registry.GetPlansForSpec(class, tab)
    EnsureBuilt()
    local tabs = cache.plansBySpec[class]
    return (tabs and tabs[tab]) or {}
end

-- 方案是否已注册（SwitchPlan 校验 / 存档清理用）
function Registry.IsPlanAvailable(planId)
    EnsureBuilt()
    return cache.available[planId] == true
end

-- 是否内置方案（PLAYER_LOGIN 快照；导入方案撞名校验用，Phase 3）
function Registry.IsBuiltinPlan(planId)
    return builtinPlans[planId] == true
end

-- 外部（PlanLoader）增删方案后标记索引脏位，下次查询惰性重建（Phase 3）
function Registry.NotifyChanged()
    dirty = true
end

-- 方案的归属取自注册表。熊德没有独立天赋树，冰 DK 等变种显式声明 baseSpec。
function Registry.PlanBase(id, class)
    if type(id) ~= "string" or not class then return end
    EnsureBuilt()
    if cache.specClass[id] ~= class then return end
    local rot = LiuyueChrono.Rotations[id]
    local meta = rot and rot.meta
    if not meta then return end
    local base = meta.baseSpec
    if rot.imported then
        local entry = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.importedPlans and LiuyueChronoCommunityDB.importedPlans[id]
        if not entry or entry.enabled == false then return end
        base = base or (cache.classSpecMap[class] or {})[meta.tab]
    end
    if not base then return id end
    local parent = LiuyueChrono.Rotations[base]
    if cache.specClass[base] == class and parent and not parent.imported
        and not parent.meta.baseSpec and parent.meta.tab == meta.tab then return base end
end

function Registry.ClassPlans(class)
    local list = {}
    for id, rot in pairs(LiuyueChrono.Rotations) do
        local base = Registry.PlanBase(id, class)
        if base then
            local m = rot.meta
            list[#list+1] = { id = id, name = m.planLabel or m.label or id,
                tab = tonumber(m.tab) or tonumber(m.order) or 99, rank = (rot.imported and 2 or (base ~= id and 1 or 0)),
                order = tonumber(m.planOrder) or tonumber(m.order) or 999 }
        end
    end
    table.sort(list, function(a, b)
        if a.tab ~= b.tab then return a.tab < b.tab end
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
    return list
end

-- 活跃方案优先使用本次已生效的手选，自动模式保留旧版同专精偏好。
-- Registry 未就绪/存档缺失时同样回落，保证与 Phase 1 行为一致
function Registry.ResolveActivePlan()
    EnsureBuilt()
    local db = LiuyueChronoCommunityDB
    local spec = (db and db.selectedSpec) or "subtlety"
    -- 手选只覆盖本次运行，保留自动模式原有的同专精方案偏好。
    local manual = LiuyueChrono._manualPlan
    if manual and cache.available[manual] then return manual end
    local bySpec = db and db.selectedPlanBySpec
    local plan = bySpec and bySpec[spec]
    if plan and cache.available[plan] then
        return plan
    end
    return spec
end

-- 职业集合（主文件 isSupported 检测用）
function Registry.GetSupportedClasses()
    EnsureBuilt()
    return cache.supported
end

-- 专精是否已注册（Config selectedSpec 校验用，等价于同名方案的注册状态）
function Registry.IsSpecAvailable(spec)
    EnsureBuilt()
    return cache.available[spec] == true
end

-- 某职业的可选专精下拉列表（按 meta.order 排序，过滤 hidden；UI 用）
function Registry.GetClassSpecs(class)
    EnsureBuilt()
    local list = cache.classSpecsList[class]
    if list then return list end
    list = {}
    for specKey, rot in pairs(LiuyueChrono.Rotations) do
        local meta = (type(rot) == "table") and rot.meta
        if meta and meta.class == class and not meta.hidden then
            list[#list + 1] = {
                key = specKey,
                name = meta.label or specKey,
                order = meta.order or 999,
            }
        end
    end
    table.sort(list, function(a, b) return a.order < b.order end)
    for _, item in ipairs(list) do item.order = nil end
    cache.classSpecsList[class] = list
    return list
end

-- 专精施法队列窗口推荐值（Util 用，无声明时近战180）
function Registry.GetSQW(spec)
    EnsureBuilt()
    return cache.sqw[spec] or MELEE_SQW_DEFAULT
end

-- 专精施法队列窗口分类标签（Util 用）
function Registry.GetSQWLabel(spec)
    EnsureBuilt()
    return cache.sqwLabel[spec] or MELEE_SQW_LABEL
end

-- 方案是否治疗专精（RotationButton 的 state driver 用它区分输出/治疗：
-- 治疗目标恒为友方，按钮可见性与进战桥接不能沿用"必须有敌对目标"条件）
function Registry.IsHealerPlan(planId)
    local rot = LiuyueChrono.Rotations[planId]
    local meta = (type(rot) == "table") and rot.meta
    return (type(meta) == "table") and (meta.healer == true)
end

-- ============================================================
-- 存档 selectedSpec 合法性校验（原在 Config.InitConfig，因 Config 加载
-- 早于循环文件而移到这里；PLAYER_LOGIN 时 SV 必然就绪）
-- ============================================================
local validateFrame = CreateFrame("Frame")
validateFrame:RegisterEvent("PLAYER_LOGIN")
validateFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    EnsureBuilt()
    -- 内置方案快照（此时循环文件已全部注册，导入方案尚未加载；Phase 3）
    for specKey in pairs(LiuyueChrono.Rotations) do
        builtinPlans[specKey] = true
    end
    -- Phase 3：导入方案存档初始化 + 批量注册（失败逐个报错不连坐）；
    -- 必须在下方 selectedPlanBySpec 有效性校验之前，否则存档选中的导入方案会被误清
    if LiuyueChronoCommunityDB then
        LiuyueChronoCommunityDB.importedPlans = LiuyueChronoCommunityDB.importedPlans or {}
    end
    if LiuyueChrono.PlanLoader and LiuyueChrono.PlanLoader.RegisterImportedPlans then
        pcall(LiuyueChrono.PlanLoader.RegisterImportedPlans)
        dirty = true
        EnsureBuilt()
    end
    local spec = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec
    if spec and not cache.available[spec] then
        LiuyueChronoCommunityDB.selectedSpec = "subtlety"
        Warn("存档专精 " .. tostring(spec) .. " 不可用，已切回敏锐")
    end
    -- 多方案选择表：初始化 + 逐条清理已失效的 planId（回落内置，由 ResolveActivePlan 惰性生效）
    if LiuyueChronoCommunityDB then
        LiuyueChronoCommunityDB.selectedPlanBySpec = LiuyueChronoCommunityDB.selectedPlanBySpec or {}
        for s, p in pairs(LiuyueChronoCommunityDB.selectedPlanBySpec) do
            if not cache.available[p] then
                LiuyueChronoCommunityDB.selectedPlanBySpec[s] = nil
                Warn("存档方案 " .. tostring(p) .. "（专精 " .. tostring(s) .. "）未注册，已回落内置方案")
            end
        end
    end
    -- 顺带补齐当前活跃方案默认配置（时机晚于所有方案注册，比 Config 文件期更可靠）
    if LiuyueChrono.MergeSpecDefaults then
        pcall(LiuyueChrono.MergeSpecDefaults, LiuyueChrono, Registry.ResolveActivePlan())
    end
end)
