-- ============================================================
-- LiuyueChrono V2 平台层 · 内核
-- 目标：把"跨专精的公共判定"从 30+ 循环文件里收编成一层可配置、可诊断、
--       可单点开关的服务，循环只消费 API，不再各写一份。
--
-- 模块：Enemies(敌人收集/分级/AOE黑名单) · Burst(爆发组门控) · Perf(GC分帧)
--       Boss(危险法术计时，见 _V2_Boss) · Survive/Aux 后续接入
--
-- 约定：
--   * 全部导出挂在 LYS.V2.*，不改动既有 APL/Util/CombatState 的公开签名；
--   * 配置统一存 LiuyueChronoCommunityDB.v2（嵌套表，独立默认值合并，不动老 key）；
--   * 每个 API 都必须能在"V2 未初始化/配置缺失"时安全降级。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = {}
LiuyueChrono.V2 = V2

-- ============================================================
-- 默认配置（新增项只加在这里；老存档缺 key 自动补默认值）
-- ============================================================
local DEFAULTS = {
    enable = true,              -- V2 平台总开关（关=全部新判定停用，回到 1.0.91 行为）
    debug = false,              -- /lyc v2 debug：把判定过程打到达标日志

    -- 爆发组
    burst = {
        -- 保留旧存档字段，运行时统一按当前首领目标判断。
        trashMode = "boss_only",
        -- 危险窗口内禁爆发（依赖 V2.Boss 的危险法术计时；未加载时不生效）
        blockOnDanger = true,
        -- 开怪前 N 秒允许预铺/预吃药水（0=不启用）
        prepullWindow = 0,
    },

    -- 生存组
    survive = {
        enable = true,
        -- 自动吃治疗石的血量阈值（0=关闭）
        healthstonePct = 0,
        -- OT 保命：none / target / any
        otMode = "none",
        -- 停手条件（喝水/进食/假死/影遁/上马/被控）：true=自动停手
        stopOnRest = true,
    },

    -- BOSS 组
    boss = {
        -- 用户自建的危险法术名单（中文名），叠加在 BossStrats.dodgeCasts 派生之上
        dangerNames = {},
        -- 危险读条结束后继续压制爆发的秒数（避免读条结束瞬间正好开爆发撞上落地）
        holdSeconds = 1.5,
        -- 【11-02】从技能库分类扩展危险名单（覆盖 127 BOSS）：
        --   key       = 打断 / 移动 / 换坦 / 转火（默认，真正该让路的）
        --   all       = 全部类别（含大伤害/异常，压制更激进）
        --   interrupt = 只要打断类（最保守）
        dangerCategories = "key",
        -- 只登记危险度 >= 此值的技能（2=注意 3=致命）
        dangerMinLevel = 2,
    },

    -- 敌人收集
    enemies = {
        enable = true,
        includeBossParts = true,     -- 把 boss 框架部件（左右手等）并入计数
        includePartyTargets = true,  -- 把队友/团队目标并入计数
        cacheSeconds = 0.15,
        -- 额外 AOE 忽略名单（中文名），与 APL.AOE_IGNORE_NAMES 叠加
        aoeIgnoreExtra = {},
        -- 读条防打断（吸纳圣光之花 LR_DR）：沉默/恐惧/击退读条快落地时，放弃本次读条技能
        castGuard = { enable = true },
        -- 目标计数口径（吸纳圣光之花 WCL 规则）：
        --   all=全部单位；wcl=按 Warcraft Logs 口径排除召唤物/小怪；bossonly=只算首领
        countMode = "wcl",
        -- 多线防 ADD（圣光之花 LR_DXFADD）：开启时只对已进入战斗的单位上多线 DOT
        antiAdd = true,
    },

    -- 辅助组
    aux = {
        -- 以下三项默认关闭：判定引擎已就绪，等专精逐个接入后由用户按专精打开验证
        weightedHeal = false,     -- 治疗按"权重"选目标（缺省仍是传统最低血线）
        dotSort = false,          -- 多目标 DOT 按"价值"排序（缺省按遍历顺序）
        dispelPriority = false,   -- 驱散按四档优先级（缺省沿用各专精既有判断）
    },

    -- 性能
    perf = {
        enable = true,
        gcSmooth = true,             -- 分帧 GC
        -- 【11-03】GC 模式：idle（默认，只在脱战回收）/ combat（战斗中分帧）/ off
        -- 战斗中做 GC 会阻塞主线程，表现为「手动按技能卡卡的、按不出去」
        gcMode = "idle",
        gcStep = 35,                 -- 每次步进量（与 FOHL 口径一致：35）
        gcInterval = 0.05,           -- 步进间隔
        gcPressureStep = 80,         -- 内存压力大时的额外步进
        gcPressureBytes = 32,        -- 超过该增量(KB/采样)视为压力
    },
}

-- 深合并：把 defaults 里有、target 里没有的键补上（不覆盖已有值）
local function FillDefaults(target, defaults, depth)
    depth = depth or 1
    if type(target) ~= "table" then target = {} end
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            if depth < 3 then FillDefaults(target[k], v, depth + 1) end
        elseif target[k] == nil then
            target[k] = v
        end
    end
    return target
end
V2.FillDefaults = FillDefaults

-- 取 V2 配置表（首次调用时建表 + 合并默认值，之后走缓存）
-- 说明：_cfg 缓存的是 LiuyueChronoCommunityDB.v2 本体（引用），外部改字段即时可见；
--       只有整表被替换/重登时才需要 InvalidateConfig()。
function V2:Config()
    local cached = self._cfg
    if cached then return cached end
    local DB = LiuyueChronoCommunityDB
    if not DB then
        -- SavedVariables 未就绪（极早期加载）：临时默认表，不进缓存，登录后自然切换
        self._tempCfg = self._tempCfg or FillDefaults({}, DEFAULTS)
        return self._tempCfg
    end
    if not DB.v2 then
        DB.v2 = {}
    end
    FillDefaults(DB.v2, DEFAULTS)
    self._cfg = DB.v2
    return self._cfg
end

function V2:InvalidateConfig()
    self._cfg = nil
    self._tempCfg = nil
end

function V2:Enabled()
    local c = self:Config()
    return c.enable ~= false
end

-- ============================================================
-- 配置收敛表（overlay）：key → function(raw) → 生效值
-- 各模块在自己加载时注册，Config.GetSpecConfig 在评估期统一查表。
-- 规则永远是"只抑制不开启"：想放开必须由用户自己勾。
-- ============================================================
V2.overlays = {}

function V2:RegisterOverlay(key, fn)
    if key and type(fn) == "function" then
        self.overlays[key] = fn
    end
end

function V2:Overlay(key, raw)
    local fn = self.overlays[key]
    if not fn then return raw end
    -- 热路径（每次评估 × 十余个键）：不做 pcall，收敛函数本身必须是纯判定
    return fn(raw)
end

-- 便捷读：V2:Get("burst", "trashMode")
function V2:Get(group, key)
    local c = self:Config()
    local g = c[group]
    if type(g) ~= "table" then return nil end
    return g[key]
end

-- ============================================================
-- 调试输出：/lyc v2 debug 打开后写 /lyc log
-- ============================================================
local debugLines = {}
local lastDebugPrint = 0
function V2:Debug(fmt, ...)
    if not self:Config().debug then return end
    local ok, msg = pcall(string.format, fmt, ...)
    if not ok then msg = tostring(fmt) end
    debugLines[#debugLines + 1] = msg
    if #debugLines > 120 then table.remove(debugLines, 1) end
    -- 调试态下聊天窗限流输出（1 秒最多 1 条），避免刷屏；完整记录用 /lyc v2
    local t = GetTime()
    if t - lastDebugPrint >= 1 then
        lastDebugPrint = t
        if LiuyueChrono.Print then LiuyueChrono:Print("|cff808080[V2] " .. msg .. "|r") end
    end
end

function V2:GetDebugLines(n)
    local out, total = {}, #debugLines
    local from = math.max(1, total - (n or 20) + 1)
    for i = from, total do out[#out + 1] = debugLines[i] end
    return out
end

-- ============================================================
-- 运行时状态（每场战斗重置）
-- ============================================================
V2.state = {
    encounterID = 0,
    inEncounter = false,
    bossContext = nil,     -- 惰性布尔
    bossContextAt = 0,
}

local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("PLAYER_LOGIN")
evFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
evFrame:RegisterEvent("ENCOUNTER_START")
evFrame:RegisterEvent("ENCOUNTER_END")
evFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
evFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
evFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        V2:InvalidateConfig()
        V2:Config()
        V2.state.encounterID = 0
        V2.state.inEncounter = false
        V2.state.bossContext = nil
    elseif event == "ENCOUNTER_START" then
        V2.state.inEncounter = true
        V2.state.encounterID = tonumber(arg1) or 0
        V2.state.bossContext = nil
    elseif event == "ENCOUNTER_END" then
        V2.state.inEncounter = false
        V2.state.encounterID = 0
        V2.state.bossContext = nil
    elseif event == "PLAYER_REGEN_DISABLED" then
        V2.state.bossContext = nil
    elseif event == "PLAYER_REGEN_ENABLED" then
        V2.state.bossContext = nil
    end
    if V2.Enemies and V2.Enemies.OnEvent then V2.Enemies:OnEvent(event) end
    if V2.Burst and V2.Burst.OnEvent then V2.Burst:OnEvent(event) end
end)
