# 艾泽工坊开发指南

## 从表单生成提示

在浏览器打开 `workshop/index.html` 即可离线开发。选择职业、生命值上限与遭遇编号，预览后下载 ZIP。解压到游戏插件目录，启用小六月、AzeUI 和扩展。若宿主限制下载，使用复制按钮保存两个文件，或在独立浏览器打开同一页面。工坊包的入口为 `manifest.json` 指定的 index.html，权限为空。

命令行参数依次为标识、职业、触发血量、提示文案、首领编号。标识须为小写字母开头的 3 至 32 位小写英文、数字或下划线。ALL 表示所有职业，编号 0 表示所有战斗。生成器不会覆盖已有目录。

```sh
node tools/new-addon.cjs arans_guard ALL 40 "注意生命值" 658
```

现成示例见 [牧师低血量提示](../examples/Chrono_priest_guard)。生成后可调整 Lua 和 TOC。使用仓库内的模板贡献代码时，保留许可证和署名。

## 游戏内 API v1

TOC 声明 `## Dependencies: LiuyueChrono`。先检查 `LiuyueChronoAPI.version == 1`。注册函数使用点号，所有注册共用标识空间，首字符为小写字母，其余限小写字母、数字及下划线，最多 64 字符。成功返回 true，失败返回 nil 和 invalid 或 duplicate。

| 方法 | 用法 |
|---|---|
| `Snapshot()` | 获取最近一次刷新产生的状态副本，首次刷新前为空表 |
| `RegisterHint(id, fn)` | 返回不超过 120 字节的单行纯文本或 nil，按注册顺序显示第一个有效提示 |
| `RegisterPanel(id, title, fn)` | 注册一个信息页，标题最多 54 字节。选中该页时返回最多 1800 字节的纯文本，建议控制在 10 行以内 |
| `Subscribe(id, fn)` | 状态值发生变化时收到一份副本，返回值忽略 |

状态字段有 class、plan、mode、health（0 到 100 的整数）、combat、encounter、enabled、action 和 label。action 是内部建议编号，可能为空或负数，不保证跨版本稳定。以 class、plan 和 encounter 作为规则依据。扩展无法通过修改副本更改核心状态。Lua 插件共用游戏环境，此接口不提供不可信代码沙箱，请先审查安装的扩展。

```lua
local api = LiuyueChronoAPI
if not api or api.version ~= 1 then return end
api.RegisterPanel("my_status", "战斗概览", function(s)
    return s.plan .. "    " .. s.health .. "%"
end)
```

刷新间隔约 160 毫秒。避免在回调里创建界面、扫描全团或执行耗时计算。回调发生异常后该扩展停用到重载，使用 `/lyc status` 排查。

## AzeUI

单独使用时声明 `## Dependencies: AzeUI`。框架提供 Panel、Button、Slider、CheckBox、List、Bubble、Table、Toast 和动画。通过 `AzeUI.Info()` 查看版本和可用能力。不分发游戏贴图，使用客户端内置资源。可在艾泽工坊的插件 UI 预览中检查布局，游戏事件和实际字体仍须进入客户端验证。

```lua
local ui = AzeUI
local panel = ui:Panel("MyChronoPanel", 340, 164)
panel.title:SetText("我的扩展")
local button = ui:Button(panel, "完成", "primary", 96, 26)
button:SetPoint("CENTER")
button:SetScript("OnClick", function() ui:HidePanel(panel) end)
```

## 工坊应用的 JavaScript SDK

引入 `workshop/sdk.js`，通过 `ChronoSDK.make({id, cls, hp, text, encounter})` 获得 name、toc 和 code。Node.js 可用 require。工坊编辑器使用此离线接口。

独立的工坊应用若需要平台天赋数据，可在自己的 manifest 声明 auth 权限，由宿主和用户决定是否授权。必须在宿主发出初始化消息之前建立桥接，并使用部署方确认的固定 HTTPS 父页面来源。未授权时不可查询。不要从消息内容推测来源，也不要使用通配符。以下为接入模板，trustedOrigin 由部署时配置。

```js
const bridge = ChronoSDK.connect(window, trustedOrigin, async ({authorized}) => {
  if (!authorized) return
  try {
    const result = await bridge.tree("PRIEST")
    console.log(result.data?.trees?.length)
  } catch (err) {
    console.warn(err.message)
  }
})
window.addEventListener("pagehide", () => bridge.close(), {once: true})
```

| 方法 | 宿主 api.get 白名单 |
|---|---|
| `classes()` | `/api/talents/classes?server=titan` |
| `tree(cls)` | `/api/talents/tree?server=titan&cls=PRIEST` 等已知职业 |

桥接仅接受指定父窗口与来源，8 秒超时，关闭后未完成请求会失败。此版本公开客户端协议与两条只读调用，不包含平台服务器、登录令牌、发布审核接口或游戏文件写权限。
