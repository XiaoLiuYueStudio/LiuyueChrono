-- AzeUI/Anim/tween.lua —— 跨版本动画派发器（AzeUI 的动效核心）
--
-- 设计目标（用户 2026-12-02 定）：给**第三方插件作者**用的 UI 框架，
-- 作者只写一套 API，底层自动按客户端版本选择实现。
--
-- 版本差异（见 docs/plans/版本分类规范.md）：
--   wow335 (38002/30300)  没有 AnimationGroup（4.0 才有）⇒ 只能 OnUpdate + 手动插值
--   forever (16001)       有 AnimationGroup
--   retail (110000+)      有 AnimationGroup
--
-- **三版本统一走 OnUpdate**：AnimationGroup 在不同版本的 OnFinished 时机、Stop 后 alpha 归属
-- 有细微差异，混用会导致"同一段代码在两个服表现不同"。统一 OnUpdate ⇒ 行为可复现。
-- 性能代价用**单一派发器**抵消（整个 UI 只有一个 OnUpdate，空闲自动隐藏）。
--
-- 用法（作者视角，不关心版本）：
--   AzeUI.Anim.to(panel, 0.25, { alpha = 1 }):ease('quadOut')
--   AzeUI.Anim.to(panel, 0.3, { alpha = 0 }, { delay = 0.1, ease = 'backOut' })
--   AzeUI.Anim.fadeIn(panel, 0.2)
--   AzeUI.Anim.fadeOut(panel, 0.15, function() panel:Hide() end)
--   AzeUI.Anim.pulse(button, { times = 3, scale = 1.08 })
--   AzeUI.Anim.slideIn(panel, 'left', 0.3)
--   AzeUI.Anim.popIn(panel, 0.25)
--   AzeUI.Anim.shake(frame, 0.3)
--   AzeUI.Anim.stop(panel)
--
-- 可动画属性：
--   alpha  0..1            透明度
--   scale  number          整体缩放
--   offsetX / offsetY  px  **相对原锚点的偏移**（不改布局！见下面 anchor 保护）
--   r/g/b  0..1            文字色（FontString）或顶点色（Texture）
--
-- ⚠️ 用 offsetX/offsetY 而不是 x/y：早期版本直接用 x/y 会 ClearAllPoints + 重设 CENTER，
--    等于把调用方精心设的锚点（比如 TOPLEFT + 8,-8）全毁了。现在改成
--    「记住原锚点 → 每次 SetPoint 时叠加偏移」⇒ 动画结束回到原位，布局不受影响。

local ADDON, ns = ...
local AzeUI = ns.AzeUI or {}
ns.AzeUI = AzeUI
local Ease = AzeUI.Ease

local Anim = {}
AzeUI.Anim = Anim
Anim._running = {}

-- ── 驱动帧（全 UI 唯一的一个 OnUpdate）────────────────────
local driver = CreateFrame('Frame')
driver:Hide()
driver:SetScript('OnUpdate', function(self, elapsed)
  local list = Anim._running
  if not list or #list == 0 then self:Hide(); return end

  local i = 1
  while i <= #list do
    local a = list[i]
    a.elapsed = a.elapsed + elapsed
    if a.elapsed < a.delay then
      i = i + 1
    else
      local t = a.elapsed - a.delay
      local p = (a.duration > 0) and (t / a.duration) or 1
      if p > 1 then p = 1 end
      local k = Ease.apply(a.ease, p)
      local ok = pcall(a.step, a, k)
      if not ok then
        -- 动画中途对象被销毁（Frame 释放后仍被引用是常见事故）⇒ 静默移除，别刷屏
        list[i] = list[#list]; list[#list] = nil
      elseif p >= 1 then
        list[i] = list[#list]; list[#list] = nil
        if a.onDone then pcall(a.onDone) end
        -- 不 i++：当前位置装的是原表尾元素
      else
        i = i + 1
      end
    end
  end
end)

local function ensureDriver()
  if not driver:IsShown() then driver:Show() end
end

-- ── 锚点保护：记住原始锚点，偏移只作为叠加量 ─────────────
local function snapshotAnchor(obj)
  if not obj.GetPoint then return nil end
  local p, parent, relPoint, ox, oy = obj:GetPoint(1)
  if not p then return nil end
  return { point = p, parent = parent, relPoint = relPoint or p, x = ox or 0, y = oy or 0 }
end

local function applyOffset(obj, anchor, dx, dy)
  if not anchor or not obj.ClearAllPoints then return end
  obj:ClearAllPoints()
  obj:SetPoint(anchor.point, anchor.parent, anchor.relPoint, anchor.x + (dx or 0), anchor.y + (dy or 0))
end

-- ── 取值 ─────────────────────────────────────────────────
local function readProp(obj, key)
  if key == 'alpha' then
    return (obj.GetAlpha and obj:GetAlpha()) or 1
  elseif key == 'scale' then
    return (obj.GetScale and obj:GetScale()) or 1
  elseif key == 'offsetX' or key == 'offsetY' then
    return 0
  elseif key == 'r' or key == 'g' or key == 'b' then
    if obj.GetTextColor then
      local r, g, b = obj:GetTextColor()
      if key == 'r' then return r or 1 elseif key == 'g' then return g or 1 else return b or 1 end
    end
    return 1
  end
  return 0
end

local function makeWriter(obj, anchor)
  return function(a, k)
    local hasOffsetX = a.props.offsetX ~= nil
    local hasOffsetY = a.props.offsetY ~= nil

    for key, to in pairs(a.props) do
      local from = a.from[key] or 0
      local v = from + (to - from) * k
      a.cur[key] = v

      if key == 'alpha' then
        if obj.SetAlpha then obj:SetAlpha(v) end
      elseif key == 'scale' then
        if obj.SetScale then obj:SetScale(v) end
      elseif key == 'r' or key == 'g' or key == 'b' then
        local r = a.cur.r or readProp(obj, 'r')
        local g = a.cur.g or readProp(obj, 'g')
        local b = a.cur.b or readProp(obj, 'b')
        if obj.SetTextColor then obj:SetTextColor(r, g, b)
        elseif obj.SetVertexColor then obj:SetVertexColor(r, g, b) end
      end
    end

    if (hasOffsetX or hasOffsetY) and anchor then
      applyOffset(obj, anchor, a.cur.offsetX or 0, a.cur.offsetY or 0)
    end
  end
end

-- ── 核心：to ─────────────────────────────────────────────
--- 属性补间
--- @param obj     Frame / Texture / FontString
--- @param dur     秒
--- @param props   目标值表（alpha / scale / offsetX / offsetY / r / g / b）
--- @param opts    { ease, delay, onDone }
function Anim.to(obj, dur, props, opts)
  if not obj or type(props) ~= 'table' then return nil end
  opts = opts or {}

  -- 同一对象上已有动画先停（避免两个 tween 抢同一个 alpha）
  Anim.stop(obj)

  local anchor = snapshotAnchor(obj)
  local a = {
    obj = obj,
    duration = math.max(tonumber(dur) or 0.2, 0),
    delay = math.max(tonumber(opts.delay) or 0, 0),
    ease = opts.ease or 'quadOut',
    props = props,
    from = {},
    cur = {},
    anchor = anchor,
    onDone = opts.onDone,
    elapsed = 0,
  }

  for key in pairs(props) do
    a.from[key] = readProp(obj, key)
    a.cur[key] = a.from[key]
  end

  a.step = makeWriter(obj, anchor)

  -- duration 为 0 ⇒ 直接跳到终点（作者写 to(obj, 0, {...}) 应当立刻生效）
  if a.duration == 0 and a.delay == 0 then
    a.step(a, 1)
    if a.onDone then pcall(a.onDone) end
    return a
  end

  Anim._running[#Anim._running + 1] = a
  ensureDriver()

  -- 链式句柄
  function a.easeFn(self, name) a.ease = name; return self end
  function a.delayFn(self, sec) a.delay = math.max(tonumber(sec) or 0, 0); return self end
  function a.onDoneFn(self, fn) a.onDone = fn; return self end
  function a.stopFn(self) Anim.stop(obj) end
  a.ease = a.ease
  a.meta = {
    ease = function(name) a.ease = name; return a.meta end,
    delay = function(sec) a.delay = math.max(tonumber(sec) or 0, 0); return a.meta end,
    onDone = function(fn) a.onDone = fn; return a.meta end,
    stop = function() Anim.stop(obj) end,
  }
  obj.__azeAnim = a
  return a.meta
end

--- 停掉某对象上的动画
--- @param jumpToEnd 是否直接跳到终点（true 时保持终态，不会停在半透明）
function Anim.stop(obj, jumpToEnd)
  if not obj then return end
  local list = Anim._running
  local i = 1
  while i <= #list do
    if list[i].obj == obj then
      if jumpToEnd and list[i].step then pcall(list[i].step, list[i], 1) end
      list[i] = list[#list]; list[#list] = nil
    else
      i = i + 1
    end
  end
  obj.__azeAnim = nil
end

function Anim.isAnimating(obj)
  local list = Anim._running
  for i = 1, #list do if list[i].obj == obj then return true end end
  return false
end

-- ── 预设动效 ─────────────────────────────────────────────

function Anim.fadeIn(obj, dur, onDone)
  if not obj then return end
  if obj.Show then obj:Show() end
  if obj.SetAlpha then obj:SetAlpha(0) end
  return Anim.to(obj, dur or 0.2, { alpha = 1 }, { ease = 'quadOut', onDone = onDone })
end

function Anim.fadeOut(obj, dur, onDone)
  if not obj then return end
  return Anim.to(obj, dur or 0.15, { alpha = 0 }, {
    ease = 'quadIn',
    onDone = function()
      if obj.Hide then obj:Hide() end
      if onDone then onDone() end
    end,
  })
end

--- 脉冲（呼吸/吸引注意）
function Anim.pulse(obj, opt)
  if not obj then return end
  opt = opt or {}
  local times = opt.times or 3
  local peak = opt.scale or 1.08
  local dur = opt.duration or 0.35
  local i = 0
  local function once()
    i = i + 1
    Anim.to(obj, dur / 2, { scale = peak }, {
      ease = 'backOut',
      onDone = function()
        Anim.to(obj, dur / 2, { scale = 1 }, {
          ease = 'quadIn',
          onDone = function() if i < times then once() end end,
        })
      end,
    })
  end
  once()
end

--- 从某方向滑入（'left' | 'right' | 'top' | 'bottom'）
--- 实现：先瞬移到偏移位 → 补间 offset 归零 + 淡入
function Anim.slideIn(obj, dir, dur, distance)
  if not obj then return end
  distance = distance or 24
  local dx, dy = 0, 0
  if dir == 'left' then dx = -distance
  elseif dir == 'right' then dx = distance
  elseif dir == 'top' then dy = distance
  else dy = -distance end

  if obj.Show then obj:Show() end
  if obj.SetAlpha then obj:SetAlpha(0) end

  -- 先把对象瞬移到偏移位（duration 0），再从那里补间回 0
  local anchor = snapshotAnchor(obj)
  if anchor then applyOffset(obj, anchor, dx, dy) end

  return Anim.to(obj, dur or 0.3, { offsetX = 0, offsetY = 0, alpha = 1 }, { ease = 'backOut' })
end

--- 弹入（缩放 0.85 → 1 + 淡入），弹窗出现最常用
function Anim.popIn(obj, dur)
  if not obj then return end
  if obj.Show then obj:Show() end
  if obj.SetAlpha then obj:SetAlpha(0) end
  if obj.SetScale then obj:SetScale(0.85) end
  return Anim.to(obj, dur or 0.22, { alpha = 1, scale = 1 }, { ease = 'backOut' })
end

--- 抖动（错误提示/拒绝操作）
function Anim.shake(obj, dur, amplitude)
  if not obj then return end
  local amp = amplitude or 6
  local step = (dur or 0.3) / 4
  Anim.to(obj, step, { offsetX = amp }, { ease = 'quadOut', onDone = function()
    Anim.to(obj, step, { offsetX = -amp }, { ease = 'quadInOut', onDone = function()
      Anim.to(obj, step, { offsetX = amp * 0.5 }, { ease = 'quadInOut', onDone = function()
        Anim.to(obj, step, { offsetX = 0 }, { ease = 'quadIn' })
      end })
    end })
  end })
end

-- ── 诊断 ─────────────────────────────────────────────────
--- 版本能力快照，排查"动画没反应"时调它
function Anim.diagnostics()
  local n = 0
  for _ in pairs(Ease) do n = n + 1 end
  return {
    interface = (select(4, GetBuildInfo())),
    hasAnimationGroup = type(CreateAnimationGroup) == 'function',
    hasTimer = type(C_Timer) == 'table' and type(C_Timer.After) == 'function',
    driverShown = driver:IsShown(),
    running = #Anim._running,
    easeCount = n,
    strategy = 'OnUpdate（三版本统一，行为可复现）',
  }
end
