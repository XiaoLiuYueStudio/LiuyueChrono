-- AzeUI v0.3（2026-12-05）：对话气泡 / 表格
--
-- 口径：仍按暴雪默认 UI —— 不自创配色和字号，全部取 ns.Theme。
--   · 气泡：复刻聊天框的"半透明底 + 内边距 + 自动换行"，用于插件内的对话/提示流
--   · 表格：复刻成就/统计页的"表头 + 斑马纹 + 右对齐数字"
--
-- 3.3.5 约束（写错就是游戏里报错）：
--   · 没有 AnimationGroup（4.0+）⇒ 淡入淡出走 AzeUI.Anim
--   · 没有 C_Timer ⇒ 用 OnUpdate + 节流
--   · 不用 UnitAura / C_* 命名空间

local ADDON, ns = ...
local T = ns.Theme
local AzeUI = ns.AzeUI

-- ══════════════════════════════════════════════════════════
-- 对话气泡
-- ══════════════════════════════════════════════════════════
-- 用法：
--   local b = AzeUI:Bubble(panel, "你好，我是小六月", { point="TOPLEFT", x=12, y=-40 })
--   b:SetText("换了内容，高度会自动长")          -- 自动重排
--   b:SetWho("小六月")                            -- 可选：左上角署名
--
-- 设计要点：
--   · 宽度固定（调用方给 maxWidth），高度由字号行数决定 —— 和聊天框一致
--   · 背景用 DIALOG strata 的半透明黑，不抢面板底纹
--   · 文本区留 8px 内边距（T.gap.sm），暴雪聊天框也是这个量级
local BUBBLE_PAD = T.gap.sm
function AzeUI:Bubble(parent, text, anchor, maxWidth)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(maxWidth or 260, 10)          -- 高度先占位，SetText 后重算
  f:SetPoint(anchor and anchor.point or "TOPLEFT",
             anchor and (anchor.to or parent) or parent,
             anchor and anchor.relPoint or "TOPLEFT",
             anchor and anchor.x or BUBBLE_PAD,
             anchor and anchor.y or -BUBBLE_PAD)

  -- 背景（暴雪聊天框那种半透明黑）
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  bg:SetTexture(T.color.bg[1], T.color.bg[2], T.color.bg[3], T.color.bg[4])
  f.bg = bg

  -- 细边（避免黑底糊在深色面板上看不出边界）
  local edge = f:CreateTexture(nil, "BORDER")
  edge:SetPoint("TOPLEFT")
  edge:SetPoint("BOTTOMRIGHT")
  edge:SetTexture(T.color.border[1], T.color.border[2], T.color.border[3], T.color.border[4])
  edge:SetAlpha(T.color.border[4])
  f.edge = edge

  -- 署名（可选，小字金色）
  local who = f:CreateFontString(nil, "OVERLAY")
  who:SetFont(T.fontTitle, T.size.small, "OUTLINE")
  who:SetPoint("TOPLEFT", f, "TOPLEFT", BUBBLE_PAD, -BUBBLE_PAD)
  who:SetTextColor(T.rgba("gold"))
  who:Hide()
  f.who = who

  -- 正文（中文用 ARKai，自动换行）
  local body = f:CreateFontString(nil, "OVERLAY")
  body:SetFont(T.font, T.size.normal, "OUTLINE")
  body:SetPoint("TOPLEFT", f, "TOPLEFT", BUBBLE_PAD, -BUBBLE_PAD)
  body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -BUBBLE_PAD, -BUBBLE_PAD)
  body:SetJustifyH("LEFT")
  body:SetJustifyV("TOP")
  body:SetTextColor(T.rgba("normal"))
  f.body = body

  -- 重算高度：按文本实际行数撑开（宽度固定，所以只需要问 GetStringHeight）
  function f:Layout()
    local w = f:GetWidth() - BUBBLE_PAD * 2
    body:SetWidth(w)
    local h = body:GetStringHeight() or 0
    local top = BUBBLE_PAD
    if who:IsShown() then
      top = top + who:GetStringHeight() + 2
      body:SetPoint("TOPLEFT", f, "TOPLEFT", BUBBLE_PAD, -top)
      body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -BUBBLE_PAD, -top)
      body:SetWidth(w)
      h = h + who:GetStringHeight() + 2
    end
    f:SetHeight(h + BUBBLE_PAD * 2)
    return f
  end

  function f:SetText(s)
    body:SetText(s or "")
    return f:Layout()
  end

  function f:SetWho(name)
    if name and name ~= "" then
      who:SetText(name)
      who:Show()
    else
      who:Hide()
    end
    return f:Layout()
  end

  f:SetText(text)
  return f
end

-- ══════════════════════════════════════════════════════════
-- 表格
-- ══════════════════════════════════════════════════════════
-- 用法：
--   local t = AzeUI:Table(panel, {
--     cols = { { "技能", 110, "left" }, { "DPS", 64, "right" }, { "占比", 56, "right" } },
--     width = 240,
--     rowHeight = 18,
--   })
--   t:SetRows({
--     { "白字攻击", 5400, "35.2%" },
--     { "速效毒药", 1854, "12.1%" },
--   })
--
-- 设计要点：
--   · 表头底色略亮 + 金色字；数据行斑马纹（偶数行浅一点）
--   · 数字列右对齐（暴雪统计表就是这么排的）
--   · 超过可见行数用 AzeUI:List 的滚动框架 —— 这里只画表体，滚动交给调用方

local ROW_BG_A = 0.00
local ROW_BG_B = 0.04     -- 斑马纹：偶数行加 4% 白

function AzeUI:Table(parent, opt)
  opt = opt or {}
  local cols = opt.cols or {}
  local rowH = opt.rowHeight or 18
  local headH = opt.headerHeight or 20

  -- 总宽 = 各列宽之和（没写 width 就用这个）
  local totalW = 0
  for _, c in ipairs(cols) do totalW = totalW + (c[2] or 80) end

  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(opt.width or totalW, headH)
  f:SetPoint(opt.point or "TOPLEFT",
             (opt.to or parent),
             opt.relPoint or "TOPLEFT",
             opt.x or T.panel.pad,
             opt.y or -T.panel.pad)
  f.cols = cols
  f.rowH = rowH
  f.headH = headH
  f.rows = {}

  -- 表头底色
  local headBg = f:CreateTexture(nil, "BACKGROUND")
  headBg:SetPoint("TOPLEFT")
  headBg:SetPoint("TOPRIGHT")
  headBg:SetHeight(headH)
  headBg:SetTexture(1, 1, 1, 0.08)

  -- 表头文字
  local x = 4
  for i, c in ipairs(cols) do
    local w = c[2] or 80
    local fs = f:CreateFontString(nil, "OVERLAY")
    fs:SetFont(T.fontTitle, T.size.small, "OUTLINE")
    fs:SetTextColor(T.rgba("gold"))
    fs:SetText(c[1] or "")
    fs:SetWidth(w - 8)
    fs:SetJustifyH(c[3] or "left")
    fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, -((headH - T.size.small) / 2))
    x = x + w
  end

  -- 清空所有数据行（重设时用）
  function f:ClearRows()
    for _, r in ipairs(self.rows) do r:Hide() end
    self.rows = {}
  end

  -- 设数据：rows = { { "列1","列2","列3" }, ... }
  function f:SetRows(rows)
    self:ClearRows()
    local n = #rows
    for i = 1, n do
      local data = rows[i]
      local row = CreateFrame("Frame", nil, self)
      row:SetPoint("TOPLEFT", self, "TOPLEFT", 0, -(headH + (i - 1) * rowH))
      row:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, -(headH + (i - 1) * rowH))
      row:SetHeight(rowH)

      -- 斑马纹
      local bg = row:CreateTexture(nil, "BACKGROUND")
      bg:SetAllPoints(row)
      bg:SetTexture(1, 1, 1, (i % 2 == 0) and ROW_BG_B or ROW_BG_A)

      local cx = 4
      for j, c in ipairs(self.cols) do
        local w = c[2] or 80
        local fs = row:CreateFontString(nil, "OVERLAY")
        fs:SetFont(T.font, T.size.small, "OUTLINE")
        fs:SetTextColor(T.rgba("normal"))
        fs:SetText(tostring(data[j] or ""))
        fs:SetWidth(w - 8)
        fs:SetJustifyH(c[3] or "left")
        fs:SetPoint("LEFT", row, "LEFT", cx, 0)
        cx = cx + w
      end
      self.rows[i] = row
    end
    self:SetHeight(headH + n * rowH)
    return self
  end

  return f
end

-- ══════════════════════════════════════════════════════════
-- 自检（写进 /dump AzeUI.Info()）
-- ══════════════════════════════════════════════════════════
AzeUI.__v03 = { Bubble = true, Table = true }
