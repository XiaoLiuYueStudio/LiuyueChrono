-- AzeUI/AzeUI.lua —— 极简插件 UI 库（**照暴雪默认 UI 的样子做**，不自创审美）
--
-- 目标：插件不再各写各的面板/按钮/提示；引用这里三行就能出"和暴雪一致"的界面。
-- 边界：只封装视觉与交互骨架，不含任何业务逻辑。
local ADDON, ns = ...
local T = ns.Theme
local AzeUI = {}
ns.AzeUI = AzeUI

-- ── 面板 ────────────────────────────────────────────────
-- 复刻 UI-DialogBox：底纹 + 四角边框 + 标题（金色，左上偏移 12,-10）+ 关闭按钮（右上角）
function AzeUI:Panel(name, width, height, parent)
  local f = CreateFrame("Frame", name, parent or UIParent)
  f:SetSize(width or 420, height or 300)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)

  local bg = f:CreateTexture(name and (name .. "Bg") or nil, "BACKGROUND")
  bg:SetPoint("TOPLEFT", -8, 8)
  bg:SetPoint("BOTTOMRIGHT", 8, -8)
  bg:SetTexture(T.media.panelBg)
  bg:SetAlpha(1)
  f.bg = bg

  for _, corner in ipairs({ "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }) do
    local t = f:CreateTexture(nil, "BORDER")
    t:SetTexture(T.media.panelBorder)
    t:SetSize(32, 32)
    t:SetPoint(corner, f.bg, corner, corner:find("RIGHT") and -16 or 16, corner:find("TOP") and -16 or 16)
    t:SetTexCoord(corner == "TOPLEFT" and 0 or 0.5, corner == "TOPLEFT" and 0.5 or 1,
                  corner:find("TOP") and 0 or 0.5, corner:find("TOP") and 0.5 or 1)
  end

  local title = f:CreateFontString(name and (name .. "Title") or nil, "OVERLAY")
  title:SetFont(T.fontTitle, T.size.title, "OUTLINE")
  title:SetPoint("TOPLEFT", f.bg, "TOPLEFT", T.panel.pad, -(T.panel.pad - 4))
  title:SetTextColor(T.rgba("gold"))
  f.title = title

  local close = CreateFrame("Button", name and (name .. "Close") or nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", f.bg, "TOPRIGHT", -4, -4)
  f.close = close

  -- ── 动画（2026-12-02）：出现弹入、关闭淡出 ──
  -- 用 AzeUI:ShowPanel / HidePanel 才会走动画；直接 f:Show() 保持原样（不干扰老代码）。
  -- 为什么用 HookScript 而不是包一层：老插件可能已经 Hook 过 OnShow，包一层会覆盖掉他们的逻辑。
  f.__animReady = false
  f:HookScript('OnShow', function(self)
    if not self.__animReady then return end          -- 首次创建时不播（避免一进游戏满屏弹入）
    if AzeUI.Anim and self.__anim ~= false then
      AzeUI.Anim.popIn(self, 0.22)
    end
  end)

  f.__animReady = true
  return f
end

-- ── 面板显示/隐藏（带动画）──────────────────────────────
-- 推荐第三方用这两个而不是直接 Show/Hide，视觉一致。
function AzeUI:ShowPanel(f)
  if not f then return end
  if AzeUI.Anim then
    AzeUI.Anim.popIn(f, 0.22)
  else
    f:Show()
  end
end

function AzeUI:HidePanel(f, onDone)
  if not f then return end
  if AzeUI.Anim and f:IsShown() then
    AzeUI.Anim.fadeOut(f, 0.15, onDone)
  else
    f:Hide()
    if onDone then onDone() end
  end
end

-- ── 按钮 ────────────────────────────────────────────────
-- kind: "primary"(默认金色字) / "normal" / "danger"(红字)
function AzeUI:Button(parent, text, kind, width, height)
  local b = CreateFrame("Button", nil, parent or UIParent, "UIPanelButtonTemplate")
  b:SetSize(width or 96, height or 22)
  b:SetText(text or "")
  b.kind = kind or "normal"
  local c = b.kind == "danger" and T.color.danger or (b.kind == "primary" and T.color.gold or T.color.normal)
  b:SetNormalFontObject(GameFontNormal)
  if b.GetFontString then
    local fs = b:GetFontString()
    if fs then fs:SetTextColor(c[1], c[2], c[3]) end
  end
  return b
end

-- ── 提示（Toast）────────────────────────────────────────
-- 复刻 UIErrorsFrame 的做法：一串往上淡出的文字，不挡操作。
local toasts = {}
function AzeUI:Toast(text, kind)
  local c = (kind and T.color[kind]) or T.color.normal
  local idx = #toasts + 1
  local fs = UIParent:CreateFontString(nil, "OVERLAY")
  fs:SetFont(T.font, T.size.normal, "OUTLINE")
  fs:SetPoint("TOP", UIParent, "TOP", 0, -120 - (idx - 1) * 18)
  fs:SetTextColor(c[1], c[2], c[3])
  fs:SetText(text or "")
  toasts[idx] = fs
  -- 3.3.5（38002/30300）没有 AnimationGroup（4.0 才有）⇒ 走 AzeUI.Anim（跨版本统一）
  AzeUI.Anim.fadeOut(fs, 3, function()
    for i = 1, #toasts do
      if toasts[i] == fs then table.remove(toasts, i) break end
    end
  end)
end

-- ── 列表（行 + 选中态）──────────────────────────────────
-- 只做"能滚、能选、能点"；内容由调用方填
function AzeUI:List(parent, width, rows, rowHeight)
  local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
  scroll:SetSize(width or 300, rows * (rowHeight or 20))
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(width or 300, rows * (rowHeight or 20))
  scroll:SetScrollChild(content)
  return scroll, content
end

-- ── 复刻校验（自检用）──────────────────────────────────
-- 返回这库用到的全部贴图路径，供预览器检查"素材是否存在"
function AzeUI:MediaList()
  local out = {}
  for k, v in pairs(T.media) do out[#out + 1] = { key = k, path = v } end
  return out
end
