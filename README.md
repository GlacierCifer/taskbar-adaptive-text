# 任务栏文字自适应（Taskbar Adaptive Text）

给透明任务栏加自动反色：**壁纸底部暗就用白字，亮就用黑字。**

> ⚠️ 这是第三方插件功能。**有 bug 请反馈给 竺笋（GlacierCifer），不要去打扰 TranslucentTB 的作者。**
> 本工具不包含、也不修改 TranslucentTB 的代码，只读写它的设置文件。

## 它解决什么问题

Windows 11 的任务栏文字颜色只有白、黑两档，绑定在「Windows 模式」（浅色 / 深色）上，**不随壁纸变化**。配合 TranslucentTB 把任务栏做透明之后，遇到深色底壁纸就会出现「黑字压在黑底上」——完全看不清。

本工具按壁纸底部那一条（任务栏压住的位置）的亮度，自动切换这两档；同时提供手动模式。

## 四种模式

| 模式 | 做了什么 | 代价 |
|---|---|---|
| 深色 | 白字 + 任务栏完全透明 | 即时 |
| 浅色 | 黑字 + 任务栏完全透明 | 即时 |
| 自适应 | 后台监听壁纸变化，自动切白/黑 | 约 90 MB 内存，空闲约 0.3% 单核 CPU |
| 自定义 | 底色任意色 + 透明度 0–100% + 文字白/黑 | 改底色时重启一次 TranslucentTB（2–4 秒） |

## 依赖

- Windows 11（在 22H2 及更高版本实测；Windows 10 未验证）
- PowerShell 5.1（系统自带，不需要额外安装）
- [TranslucentTB](https://github.com/TranslucentTB/TranslucentTB)（可选，**只有「自定义底色」需要**；Microsoft Store 搜 TranslucentTB 安装）

## 安装

1. 解压到任意目录
2. 双击 `install.cmd`
3. 桌面出现「任务栏外观」快捷方式

安装做了这些事（都可以撤销）：
- 复制脚本到 `%LOCALAPPDATA%\TaskbarAdaptiveText`
- 桌面建一个快捷方式；启动文件夹里放一个「恢复上次模式」的入口
- 不装服务、不装驱动、不需要管理员权限

## 使用

双击「任务栏外观」，选模式 → 点「应用」。

- **深色 / 浅色**：文字色立刻切换，任务栏保持完全透明
- **自适应**：只有这个模式会启动后台监听；换别的模式会自动把它停掉
- **自定义**：底色 + 透明度 + 文字白/黑；改动底色会让 TranslucentTB 重启一次

## 卸载

双击 `uninstall.cmd`：停监听 → 删快捷方式 → 把 TranslucentTB 还原为完全透明 → 删除安装目录。

Windows 的深色/浅色模式会保持在卸载时的状态，可在 `设置 > 个性化 > 颜色` 里改回。

## 原理（三句话）

1. 改写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\SystemUsesLightTheme`（0 = 深色/白字，1 = 浅色/黑字），再向所有顶层窗口广播 `WM_SETTINGCHANGE` + `ImmersiveColorSet`，shell 立刻重绘任务栏，**不用重启资源管理器**。
2. 自适应：取当前壁纸底部 3% 的平均亮度，阈值 140 决定白/黑。如果装了 MotionWallpaper，优先读它当前壁纸的封面帧。
3. 自定义底色：改写 TranslucentTB 的 `settings.json` 里 `desktop_appearance` 的 `accent` / `color`（格式是 `#RRGGBBAA`，alpha 在**末尾**），然后重启 TB 让它重新读配置——TB 没有 IPC 也没有 CLI，只在启动时读配置。

## 已知限制

- **文字只有白/黑两档**：Windows 没有对外接口，除非注入 explorer 去改 XAML（不推荐，版本一更新就可能崩）。
- 视频壁纸用封面帧判断，所以播放过程中不会闪；换壁纸后最多 5 秒生效。
- 壁纸底部明暗各半时，平均亮度会折中，可能判错一档。
- 脚本未签名，首次运行可能被 SmartScreen / 安全软件提示。
- 自定义改色需要重启一次 TranslucentTB。

## 安全与隐私

- 不联网、无遥测、不采集任何信息。
- 只改两处：当前用户的 `SystemUsesLightTheme`，以及 TranslucentTB 自己的 `settings.json`。
- 不修改 TranslucentTB 的程序文件，也不碰系统服务/驱动。

## 署名与许可

- 本工具：MIT 许可，作者 **竺笋（GlacierCifer）**
- TranslucentTB：GPL-3.0，作者 Charles Milette（<https://github.com/TranslucentTB/TranslucentTB>）。本工具不包含、不修改其代码，只读写它的配置文件。
- 再强调一次：**本工具的 bug 找竺笋；TranslucentTB 本身的问题找它的作者。**
