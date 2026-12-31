-- AzeUI/Theme.lua —— 主题：**复刻暴雪默认 UI 的口径**，不自己造审美
--
-- 依据（全部来自 3.3.5 客户端自带、插件可直接引用的素材/字体）：
--   · 面板底纹  Interface\DialogFrame\UI-DialogBox-Background
--   · 面板边框  Interface\DialogFrame\UI-DialogBox-Border
--   · 按钮贴图  Interface\Buttons\UI-Panel-Button-Up / -Down / -Highlight
--   · 常规字体  Fonts\ARKai_T.ttf（中文）/ Fonts\FRIZQT__.TTF（拉丁）
--   · 描边字    GameFontNormal / GameFontHighlight / GameFontDisable
--   · 金色      (1.00, 0.82, 0.00)  —— 暴雪标题/高亮的常用值
-- 我们只做两件事：把这些散落的常量收成一处；统一间距。

local ADDON, ns = ...

ns.Theme = {
  -- 字体（和暴雪一致：正文用 ARKai，标题用 FRIZQT + 14）
  font      = "Fonts\\ARKai_T.ttf",
  fontTitle = STANDARD_TEXT_FONT or "Fonts\\ARKai_T.ttf",
  size = { small = 11, normal = 13, title = 15 },

  -- 语义色（RGB 0~1，暴雪常用值）
  color = {
    gold    = { 1.00, 0.82, 0.00 },   -- 标题/高亮
    normal  = { 1.00, 1.00, 1.00 },   -- 正文
    dim     = { 0.60, 0.60, 0.60 },   -- 次要
    success = { 0.10, 1.00, 0.10 },   -- 暴雪绿
    danger  = { 1.00, 0.10, 0.10 },   -- 暴雪红
    bg      = { 0.00, 0.00, 0.00, 0.75 },
    border  = { 1.00, 1.00, 1.00, 0.15 },
  },

  -- 间距（4 的倍数，和暴雪的 UI 惯例一致）
  gap = { xs = 4, sm = 8, md = 12, lg = 16 },

  -- 贴图（全部是客户端自带，不需要我们打包素材）
  media = {
    panelBg     = "Interface\\DialogFrame\\UI-DialogBox-Background",
    panelBorder = "Interface\\DialogFrame\\UI-DialogBox-Border",
    btnUp       = "Interface\\Buttons\\UI-Panel-Button-Up",
    btnDown     = "Interface\\Buttons\\UI-Panel-Button-Down",
    btnHigh     = "Interface\\Buttons\\UI-Panel-Button-Highlight",
    check       = "Interface\\Buttons\\UI-CheckBox-Check",
  },

  -- 面板尺寸口径
  panel = { pad = 12, titleH = 26, closeSize = 22 },
}

-- 快捷取色（返回 r,g,b,a，直接塞进 SetTextColor）
function ns.Theme.rgba(name, alpha)
  local c = ns.Theme.color[name] or ns.Theme.color.normal
  return c[1], c[2], c[3], alpha or c[4] or 1
end
