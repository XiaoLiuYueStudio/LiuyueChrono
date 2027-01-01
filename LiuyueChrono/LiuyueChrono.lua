local _, LiuyueChrono = ...
_G.LiuyueChrono = LiuyueChrono

LiuyueChrono.version = "1.2.2"
LiuyueChrono.author = "六月耶"

-- 职业检测：非支持职业跳过核心模块初始化
-- 注意：UnitClass 在插件加载时可能不可用，延迟到 PLAYER_LOGIN 检测
-- isRogue 仅用于盗贼专有逻辑；isSupported 用于核心模块（按键/面向/Boss计时）初始化门控
LiuyueChrono.isRogue = false
LiuyueChrono.isSupported = false
-- 支持的职业：已收编至各循环文件 meta.class，经 Registry 派生（见 LiuyueChrono_Registry.lua）；
-- PLAYER_LOGIN 时全部循环文件已加载注册完毕，时序安全
local classCheckFrame = CreateFrame("Frame")
classCheckFrame:RegisterEvent("PLAYER_LOGIN")
classCheckFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        local _, playerClass = UnitClass("player")
        LiuyueChrono.isRogue = (playerClass == "ROGUE")
        local supported = LiuyueChrono.Registry and LiuyueChrono.Registry.GetSupportedClasses()
        LiuyueChrono.isSupported = (supported and supported[playerClass]) or false
        self:UnregisterEvent("PLAYER_LOGIN")
    end
end)

-- 专精循环注册表（须在专精模块加载前初始化）
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

-- 注册入口兜底桩：正常路径由 LiuyueChrono_Registry.lua（后于本文件加载）
-- 定义完整实现并覆盖此桩；仅当注册中心文件意外缺失时生效，
-- 保证循环方案至少能进 Rotations 表被调度（丢失 meta 派生数据，但不丢循环本身）
LiuyueChrono.RegisterRotation = LiuyueChrono.RegisterRotation or function(self, specKey, def)
    self.Rotations = self.Rotations or {}
    self.Rotations[specKey] = def
end

-- Boss战遭遇ID追踪（用于场景Boss时间轴系统）
LiuyueChrono.currentEncounterID = 0
LiuyueChrono:RegisterEvent("ENCOUNTER_START", function(encounterID, encounterName, difficultyID, groupSize)
    LiuyueChrono.currentEncounterID = encounterID or 0
end)
LiuyueChrono:RegisterEvent("ENCOUNTER_END", function(encounterID, encounterName, difficultyID, groupSize, success)
    LiuyueChrono.currentEncounterID = 0
end)
function LiuyueChrono:IsVerbose()
    return (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.verbose == true) or false
end

function LiuyueChrono:PrintVerbose(msg)
    if self:IsVerbose() then self:Print(msg) end
end

function LiuyueChrono:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cFF00FF00[小六月·时光]|r " .. msg)
end
function LiuyueChrono:IsSpecListening(specKey)
    if not LiuyueChrono:GetConfig("enabled") then return false end
    local db = LiuyueChronoCommunityDB
    return ((db and db.selectedSpec) or "subtlety") == specKey
end

-- 插件加载查询统一入口：本客户端全局 IsAddOnLoaded 已被移除（2026-09-05 实测
-- WAHost/WAOptions 直调报 attempt to call a nil value），逐级回退 C_AddOns 通道；
-- 两通道皆无时按特征全局表兜底（WA 系），再没有才返 false。新增查询一律走这里
function LiuyueChrono.AddOnLoaded(name)
    if type(IsAddOnLoaded) == "function" then
        local ok, r = pcall(IsAddOnLoaded, name)
        if ok then return r and true or false end
    end
    if C_AddOns and type(C_AddOns.IsAddOnLoaded) == "function" then
        local ok, r = pcall(C_AddOns.IsAddOnLoaded, name)
        if ok then return r and true or false end
    end
    if name == "WeakAuras" then return type(WeakAuras) == "table" end
    if name == "WeakAurasOptions" then return type(WeakAurasOptions) == "table" end
    if name == "Hekili" then return type(Hekili) == "table" end
    return false
end

-- Debug/Trace 空桩（发布版不含调试模块，保留接口避免调用报错）
function LiuyueChrono:DebugLog() end
function LiuyueChrono:Trace() end
function LiuyueChrono:LogRecommendation() end
function LiuyueChrono:LogSnapshot() end
function LiuyueChrono:IsManualAOE()
    return self.pressMode == 2
end

function LiuyueChrono:IsForceSingle()
    return self.pressMode == 3
end

-- 模式决议唯一出口（09-29 三键并联，重构后的推荐入口）：返回 "aoe" / "single" / "smart"。
-- sceneOverride：专精把自己的场景强制结论（"aoe"/"single"）传进来，
-- 优先级「场景 > 按键 > 智能」只在这一处表达，各专精不再靠「包裹位置」维持优先级
--（包裹位置错一处就会让场景安全阀被按键顶穿，09-29 定为脆弱约定废弃）。
-- 已重构的专精只用本函数；IsManualAOE()/IsForceSingle() 仅供未重构的专精过渡期使用。
function LiuyueChrono:GetAOEMode(sceneOverride)
    if sceneOverride == "aoe" or sceneOverride == "single" then return sceneOverride end
    if self.pressMode == 2 then return "aoe" end
    if self.pressMode == 3 then return "single" end
    return "smart"
end

LiuyueChrono.BUILD_TAG = "1.2.2"
