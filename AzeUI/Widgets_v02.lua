-- AzeUI v0.2（2026-11-22）：Slider / CheckBox / 列表行
local ADDON, ns = ...
local T = ns.Theme
local AzeUI = ns.AzeUI

-- ── 滑块（复刻 OptionsSliderTemplate：左值-右值，中间标签）──────
function AzeUI:Slider(parent, label, min, max, step, yOffset)
  local s = CreateFrame("Slider", nil, parent, "OptionsSliderTemplate")
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(min or 0, max or 100)
  s:SetValueStep(step or 1)
  s:SetWidth(200)
  if yOffset then s:SetPoint("TOPLEFT", parent, "TOPLEFT", T.panel.pad, -yOffset) end
  if s.Text then s.Text:SetText(label or "") end
  if s.Low then s.Low:SetText(tostring(min or 0)) end
  if s.High then s.High:SetText(tostring(max or 100)) end
  -- 暴雪做法：拖动时把当前值写到右侧小字
  local val = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  val:SetPoint("BOTTOM", s, "TOP", 0, 2)
  val:SetText(tostring(s:GetValue()))
  s.value = val
  s:SetScript("OnValueChanged", function(self, v) val:SetText(tostring(math.floor(v + 0.5))) end)
  return s
end

-- ── 复选框（复刻 UICheckButtonTemplate，勾选素材 UI-CheckBox-Check）──
function AzeUI:CheckBox(parent, label, checked, x, y)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  if x or y then cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x or 8, y or -8) end
  cb:SetChecked(checked and true or false)
  local text = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  text:SetText(label or "")
  cb.label = text
  return cb
end

-- ── 列表行（在 AzeUI:List 的 content 里加一行）──────────────────
-- 复刻"任务日志行"的做法：整行可点、悬停高亮、选中态用金色字。
function AzeUI:Row(content, text, index, height, onClick)
  local h = height or 20
  local row = CreateFrame("Button", nil, content)
  row:SetSize(content:GetWidth(), h)
  row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(index - 1) * h)

  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(row)
  hl:SetTexture(1, 1, 1, 0.06)          -- 暴雪列表悬停就是一层浅白

  local fs = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("LEFT", row, "LEFT", 4, 0)
  fs:SetText(text or "")
  row.label = fs
  row.SetSelected = function(self, on)
    local c = on and T.color.gold or T.color.normal
    fs:SetTextColor(c[1], c[2], c[3])
  end
  if onClick then row:SetScript("OnClick", function(self) onClick(self) end) end
  return row
end
