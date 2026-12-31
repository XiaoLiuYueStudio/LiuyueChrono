-- AzeUI/LibStub.lua —— 把库注册到 LibStub，供第三方插件按标准方式引用
--
-- 为什么必须（2026-12-02）：现在只能靠 _G.AzeUI 拿，第三方插件的标准写法是
--   local AzeUI = LibStub("AzeUI-1.0")
-- 不注册的话别人要么写死全局（不专业），要么得自己 vardump 猜加载顺序。
--
-- 加载顺序：必须放 toc **最后一个** —— 要等 AzeUI.lua / Widgets_v02.lua 把 API 都挂完，
-- 否则注册出去的库是空壳（这个坑 WeakAuras 的 LibStub 封装也踩过）。
--
-- 兼容三版本：LibStub 是纯 Lua 库（Ace3 里那个），335 / 16001 / 正式服 都有；
-- 万一目标环境没装 LibStub，就退化成 _G.AzeUI（下面有兜底）。

local ADDON, ns = ...
local AzeUI = ns.AzeUI
if not AzeUI then return end

local MAJOR, MINOR = 'AzeUI-1.0', 3

-- ── 1. 注册到 LibStub（有就注册，没有就跳过）──
if type(LibStub) == 'table' and type(LibStub.NewLibrary) == 'function' then
  local ok, lib = pcall(function() return LibStub:NewLibrary(MAJOR, MINOR) end)
  if ok and lib then
    -- LibStub 会给一个新表并把旧版本的内容拷过来；我们把当前 API 全部挂上去。
    -- 注意：只拷**一层**（我们的 API 都是扁平函数，够用）；元表类的（如果有）要单独处理。
    for k, v in pairs(AzeUI) do
      if lib[k] == nil then lib[k] = v end
    end
    -- 子模块（Ease / Anim）也挂上
    lib.Ease = AzeUI.Ease
    lib.Anim = AzeUI.Anim
    -- 让本插件自己后续也能从 ns 拿到 LibStub 的那份（保持同一张表）
    ns.AzeUI = lib
    AzeUI = lib
    ns.__azeLibStub = MAJOR
  end
end

-- ── 2. 全局兜底（没 LibStub 或注册失败时，_G 上仍然能拿到）──
_G.AzeUI = AzeUI

-- ── 3. 版本/能力快照（第三方用来判断"我能用什么"）──
-- 用法：local v, can = AzeUI.version, AzeUI.can
AzeUI.version = '0.3.0'
AzeUI.libMajor = MAJOR

-- 客户端版本（38002 时光服 / 16001 无限服 / 110000+ 正式服）
local interface = select(4, GetBuildInfo())
interface = tonumber(interface) or 0

AzeUI.clientVersion = (function()
  if interface >= 110000 then return 'retail' end
  if interface >= 16000 and interface < 30000 then return 'forever' end
  return 'wow335'
end)()
AzeUI.interface = interface

-- 能力探测（比版本号更可靠 —— 私服会魔改，38002 也可能偷偷加了 C_Timer）
AzeUI.can = {
  animationGroup = type(CreateAnimationGroup) == 'function',
  timerAfter     = type(C_Timer) == 'table' and type(C_Timer.After) == 'function',
  backdrop       = (type(UIParent) == 'table' and type(UIParent.SetBackdrop) == 'function') or false,
  fontStringOutline = true,   -- 3.3.5 起都有
  glow           = type(LibStub) == 'table' and LibStub('LibCustomGlow-1.0', true) ~= nil,
}

-- ── 4. 自检（作者/支持人员一句话排障）──
-- /dump AzeUI.Info()
function AzeUI.Info()
  local n = 0
  for _ in pairs(AzeUI.Ease or {}) do n = n + 1 end
  return {
    lib = MAJOR,
    version = AzeUI.version,
    interface = interface,
    clientVersion = AzeUI.clientVersion,
    viaLibStub = (ns.__azeLibStub ~= nil),
    easeCount = n,
    hasAnim = type(AzeUI.Anim) == 'table',
    can = AzeUI.can,
  }
end
