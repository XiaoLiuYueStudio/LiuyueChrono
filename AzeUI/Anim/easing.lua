-- AzeUI/Anim/easing.lua —— 缓动函数表（纯 Lua 数学，**不依赖任何客户端 API**）
--
-- 为什么单独一个文件：缓动是纯数学，335 / 16001 / 正式服 三版本**一模一样**，
-- 不需要任何版本判断。真正需要分支的只有"用什么驱动"（OnUpdate vs AnimationGroup），
-- 那在 tween.lua 里。
--
-- 公式全部来自 Robert Penner 的经典定义（和 CSS / jQuery / Unity 同源），
-- 这样网页预览器（tools/uipreview）可以直接照抄同名函数，两边动画曲线一致。
--
-- 用法：
--   local f = AzeUI.Ease.quadOut     -- 拿函数
--   f(0.5)                           -- 0.5 是 0..1 的进度，返回 0..1 的插值系数
--   AzeUI.Ease.apply('quadOut', 0.5) -- 或按名字取（tween 内部用这个）

local ADDON, ns = ...
local AzeUI = ns.AzeUI or {}
ns.AzeUI = AzeUI

local E = {}

-- ── 基础 ──
E.linear = function(t) return t end

-- ── 幂次 ──
E.quadIn   = function(t) return t * t end
E.quadOut  = function(t) return t * (2 - t) end
E.quadInOut = function(t)
  t = t * 2
  if t < 1 then return 0.5 * t * t end
  t = t - 1
  return -0.5 * (t * (t - 2) - 1)
end

E.cubicIn  = function(t) return t * t * t end
E.cubicOut = function(t) local u = t - 1; return u * u * u + 1 end
E.cubicInOut = function(t)
  t = t * 2
  if t < 1 then return 0.5 * t * t * t end
  t = t - 2
  return 0.5 * (t * t * t + 2)
end

E.quartIn  = function(t) return t * t * t * t end
E.quartOut = function(t) local u = t - 1; return 1 - u * u * u * u end

E.quintIn  = function(t) return t ^ 5 end
E.quintOut = function(t) return 1 + (t - 1) ^ 5 end

-- ── 三角 ──
E.sineIn   = function(t) return 1 - math.cos(t * math.pi / 2) end
E.sineOut  = function(t) return math.sin(t * math.pi / 2) end
E.sineInOut = function(t) return 0.5 * (1 - math.cos(math.pi * t)) end

-- ── 指数 ──
E.expoIn   = function(t) if t == 0 then return 0 end; return 2 ^ (10 * (t - 1)) end
E.expoOut  = function(t) if t == 1 then return 1 end; return 1 - 2 ^ (-10 * t) end
E.expoInOut = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  t = t * 2
  if t < 1 then return 0.5 * 2 ^ (10 * (t - 1)) end
  return 0.5 * (2 - 2 ^ (-10 * (t - 1)))
end

-- ── 圆形 ──
E.circIn   = function(t) return 1 - math.sqrt(1 - t * t) end
E.circOut  = function(t) return math.sqrt(1 - (t - 1) ^ 2) end
E.circInOut = function(t)
  t = t * 2
  if t < 1 then return -0.5 * (math.sqrt(1 - t * t) - 1) end
  t = t - 2
  return 0.5 * (math.sqrt(1 - t * t) + 1)
end

-- ── 回弹（back，带超调 —— 界面里最"有手感"的一类）──
E.backIn   = function(t) local s = 1.70158; return t * t * ((s + 1) * t - s) end
E.backOut  = function(t) local s = 1.70158; return 1 + (t - 1) ^ 2 * ((s + 1) * (t - 1) + s) end
E.backInOut = function(t)
  local s = 1.70158 * 1.525
  t = t * 2
  if t < 1 then return 0.5 * (t * t * ((s + 1) * t - s)) end
  t = t - 2
  return 0.5 * (t * t * ((s + 1) * t + s) + 2)
end

-- ── 弹性（elastic，弹簧感）──
E.elasticOut = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  local p = 0.3
  return 2 ^ (-10 * t) * math.sin((t - p / 4) * (2 * math.pi) / p) + 1
end

-- ── 弹跳（bounce，落地反弹）──
local function bounceOut(t)
  if t < 1 / 2.75 then return 7.5625 * t * t end
  if t < 2 / 2.75 then t = t - 1.5 / 2.75; return 7.5625 * t * t + 0.75 end
  if t < 2.5 / 2.75 then t = t - 2.25 / 2.75; return 7.5625 * t * t + 0.9375 end
  t = t - 2.625 / 2.75
  return 7.5625 * t * t + 0.984375
end
E.bounceOut = bounceOut
E.bounceIn  = function(t) return 1 - bounceOut(1 - t) end

-- ── 按名字取（tween 内部用；写错名字不报错，回落 linear）──
-- 这样插件作者写 `ease = 'quandout'` 这种笔误时，动画还能跑（只是曲线变了），不会卡死界面。
function E.apply(name, t)
  if t <= 0 then t = 0 elseif t >= 1 then t = 1 end
  local f = name and E[name]
  if type(f) ~= 'function' then f = E.linear end
  return f(t)
end

-- ── 常用别名（插件作者更常写短名）──
E.quadout = E.quadOut
E.quadin  = E.quadIn
E.cubicout = E.cubicOut
E.sineout = E.sineOut
E.expoout = E.expoOut
E.backout = E.backOut
E.elitout = E.elasticOut

AzeUI.Ease = E
