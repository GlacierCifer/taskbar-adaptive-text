# 任务栏文字自适应（Taskbar Adaptive Text）

给透明任务栏加自动反色：**壁纸底部暗就用白字，亮就用黑字。**

从 v1.4.0 起，**系统托盘的系统字形图标**（电池、音量、网络、输入法、隐藏图标箭头）也会跟着一起变色——由本仓库自研的 Windhawk mod 完成，不再依赖第三方 Taskbar Styler。

> ⚠️ 这是第三方插件功能。**有 bug 请反馈给 竺笋（GlacierCifer），不要去打扰 TranslucentTB 的作者。**
> 本工具不包含、也不修改 TranslucentTB 的代码，只读写它的设置文件。

## 一键安装（在线）

PowerShell 里执行这一行即可（装好本体 + 插件，全程不用点下一步）：

```powershell
irm https://cdn.jsdelivr.net/gh/GlacierCifer/taskbar-adaptive-text@v1.2.5/bootstrap.ps1 | iex
```

国内 jsDelivr 慢的话，换成镜像：

```powershell
irm https://ghfast.top/https://raw.githubusercontent.com/GlacierCifer/taskbar-adaptive-text/v1.2.5/bootstrap.ps1 | iex
```

也可以下载仓库 zip，解压后双击 `install.cmd`。

### 只有 cmd 窗口？也能装

Windows 10/11 自带 PowerShell（`C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`），在 cmd 里直接跑这一行即可：

```cmd
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://cdn.jsdelivr.net/gh/GlacierCifer/taskbar-adaptive-text@v1.2.5/bootstrap.ps1 | iex"
```

真会失败的只有两种情况：组策略/安全软件禁止执行脚本（这属于管理员策略，不建议绕过），或者系统被精简掉了 PowerShell（极少见，而且插件本身也依赖它，只能换机器）。

## 它解决什么问题

Windows 11 的任务栏文字颜色只有白、黑两档，绑定在「Windows 模式」（浅色 / 深色）上，**不随壁纸变化**。配合 TranslucentTB 把任务栏做透明之后，遇到深色底壁纸就会出现「黑字压在黑底上」——完全看不清。

本工具按壁纸底部那一条（任务栏压住的位置）的亮度，自动切换这两档；同时提供手动模式。

## 四种模式

| 模式 | 做了什么 | 代价 |
|---|---|---|
| 深色 | 白字 + 任务栏完全透明 | 即时 |
| 浅色 | 黑字 + 任务栏完全透明 | 即时 |
| 自适应 | 监听系统设置与壁纸文件的事件，变了立刻切（0.1 秒内） | 不额外占进程 |
| 自定义 | 底色任意色 + 透明度 0–100% + 文字白/黑 | 改底色时重启一次 TranslucentTB（2–4 秒） |

**常驻只有一个进程**（托盘，约 70–90 MB）。自适应不另开监听进程，靠托盘里的 WinForms 定时器完成。

## 安装

1. 解压到任意目录
2. 双击 `install.cmd`

安装器会自己处理依赖：

| 情况 | 行为 |
|---|---|
| 已装 TranslucentTB | 只装脚本 |
| 没装，有 winget | `winget install` 自动装 |
| 没装，winget 失败 | 从 GitHub 官方发布页下载 `bundle.msixbundle` 安装（走镜像，国内可下） |
| 上面都不行 | 打开 Microsoft Store 页面，让你手动点安装 |

装完在**托盘**出现「任务栏外观」图标（Windows 11 可能折叠进 `^`，拖到任务栏上固定即可）。

## 为什么没有桌面快捷方式

因为不想占桌面。入口只有托盘：**右键**出菜单，**双击**打开完整面板。

## 为什么不能加进 TranslucentTB 的菜单

TranslucentTB 是原生 Win32 程序，托盘菜单是代码里写死构建的，**没有插件接口**。想加进去只能 fork 它、改源码、重新编译——那意味着长期跟一个 21k 星项目的更新，分发时还要承担 GPL 义务。所以做成独立托盘图标，和 TB 的图标并排，互不依赖。

## 依赖

- Windows 11（22H2 及更高版本实测；Windows 10 未验证）
- PowerShell 5.1（系统自带，不需要额外安装）
- [TranslucentTB](https://github.com/TranslucentTB/TranslucentTB)（GPL-3.0；安装器会自动装，也可以自己从商店装）
- [Windhawk](https://windhawk.net/)（用于给任务栏文字/图标上色；本仓库随包附带了两个 mod，不需要另外下载）

## 托盘图标是怎么变色的（自研 mod）

Windows 没有「改任务栏图标颜色」的公开接口，唯一可行的路是在 explorer 进程里改 XAML 元素的 `Foreground`。本仓库因此自己写了一个很小的 Windhawk mod：

| 项 | 说明 |
|---|---|
| 源码 | `windhawk/taskbar-tray-colors.wh.cpp` |
| 编译产物 | `windhawk/taskbar-tray-colors_1.0.0_*.dll`（安装器会装进 Windhawk） |
| 颜色来源 | `%LOCALAPPDATA%\TaskbarAdaptiveText\tray-color.txt`，内容是 `#RRGGBB` |
| 安全设计 | 只在 explorer 启动 12 秒后才注入；树变化回调里不碰 XAML；真正写入放在任务栏 UI 线程的消息循环里；托盘进程会查事件日志，发现任务栏真的崩过就自动停用这个 mod |

换颜色**不需要管理员权限**：托盘只改那个文本文件，mod 每秒读一次（1 秒内生效）。

`windhawk/taskbar-xaml-probe.wh.cpp` 是开发用的探针（只打印任务栏元素类型，不改任何东西），普通用户不需要装。

## 安装做了什么（都可撤销）

- 复制脚本到 `%LOCALAPPDATA%\TaskbarAdaptiveText`
- 安装自研取色 mod 到 Windhawk（`C:\ProgramData\Windhawk\Engine\Mods\64`，需要一次管理员提权）
- 启动文件夹里放一个托盘入口（`TaskbarStyleTray.lnk`）
- 开始菜单里放一个「任务栏外观」入口（退出后从这里重开）
- 桌面**不**建快捷方式
- 不装服务、不装驱动、不需要长期管理员权限

文件清单：

| 文件 | 作用 |
|---|---|
| `TaskbarCore.ps1` | 共享核心：切模式、改 TB 配置、算壁纸亮度、写取色 mod 的颜色文件 |
| `TaskbarTray.ps1` | 托盘图标 + 菜单 + 自适应定时器（常驻）+ 崩溃看门狗 |
| `TaskbarStyle.ps1` | 面板（自定义颜色/透明度） |
| `TaskbarTextColor.ps1` | 一次性提权助手：写 Windhawk 设置 / 安装取色 mod |
| `TaskbarTray.vbs` | 托盘的无窗口启动器（wscript） |
| `TaskbarPanel.vbs` | 面板的无窗口启动器（wscript） |
| `windhawk/taskbar-tray-colors.wh.cpp` | 自研取色 mod 源码 |
| `windhawk/taskbar-tray-colors_1.0.0_*.dll` | 自研取色 mod 编译产物（安装器装它） |
| `windhawk/build.ps1` | 用 Windhawk 自带编译器重新编译 mod 的脚本 |

## 使用

托盘右键：

```
深色（白字）
浅色（黑字）
自适应（跟随壁纸）
自定义…
──────────
打开面板
──────────
关于 / 卸载
退出
```

- **深色 / 浅色**：文字色立刻切换，任务栏保持完全透明
- **自适应**：监听系统「壁纸/深浅色」事件 + MotionWallpaper 的壁纸文件变化，事件到了才重新判断，**不轮询**
- **自定义**：打开面板，选底色（任意色 + 透明度）和文字白/黑

**当前生效的模式前面有勾选标记**，鼠标悬停托盘图标也会显示当前模式。

**它会守住「系统深浅色」**：如果你用系统设置、PowerToys Light Switch 之类的工具改了系统主题，托盘会在 0.1 秒内把它纠回来（任务栏文字始终跟随壁纸或你选定的模式）。所以如果同时用 Light Switch，请只勾「应用主题」，别让它动系统主题。

## 不小心退出了托盘？

从「退出」菜单退出时会先弹确认框。真退出了也不影响当前文字颜色，只是自适应不再跟随壁纸。重新打开有三种方式：

1. 开始菜单搜索「任务栏外观」，回车
2. 双击 `%LOCALAPPDATA%\TaskbarAdaptiveText\TaskbarTray.vbs`
3. 注销或重启，开机启动项会自动拉起

## 换成自己的图标（可选）

默认已内置作者的黑猫图标（`app.ico`，10 档尺寸）。想换成别的：把任意 `.ico` 命名为 `app.ico`，放进安装目录 `%LOCALAPPDATA%\TaskbarAdaptiveText\`（或放进压缩包根目录后重新安装），**托盘图标和开始菜单快捷方式都会用它**。

注意：`.ico` 里最好带 16×16 或 32×32 一张，托盘区域只显示到 16 px，太大的图会被缩放，边缘可能糊。

## 卸载

双击 `uninstall.cmd`：停托盘 → 删启动项 → 把 TranslucentTB 还原为完全透明 → 删除安装目录。

Windows 的深色/浅色模式会保持在卸载时的状态，可在 `设置 > 个性化 > 颜色` 里改回。

## 原理（四句话）

1. **时钟/日期文字**：改 Windhawk 时钟 mod 的设置（`HKLM\SOFTWARE\Windhawk\Engine\Mods\taskbar-clock-customization` 里的 `TimeStyle.TextColor` / `DateStyle.TextColor`），再 bump 父键 `SettingsChangeTime`，引擎约 2 秒内重载，**不重启 explorer、不碰系统深浅色**。这一步需要管理员（写 HKLM），由托盘拉起一次性提权助手完成。
2. **托盘图标**：自研 Windhawk mod 在 explorer 里注入 XAML 诊断，把 `SystemTray.AdaptiveTextBlock#Base > TextBlock#InnerTextBlock`、`TextBlock#BatteryTextBlock`、箭头 `FontIcon` 的 `Foreground` 设成 `tray-color.txt` 里的颜色。换颜色只写文件，不需要提权。
3. **自适应**：直接抓「壁纸层窗口」（Progman 下的 WorkerW）的截图，取**任务栏右侧（时钟/托盘）背后**那块区域的平均亮度，阈值 140 决定白/黑。量的是文字底下真实的底色，不受窗口遮挡，也不依赖具体壁纸软件。抓不到画面时（任务栏自动隐藏、远程桌面等）回退到文件源：Wallpaper Engine 的 preview 缩略图 / MotionWallpaper 的封面帧 / 系统壁纸文件。
4. **自定义底色**：改写 TranslucentTB 的 `settings.json` 里 `desktop_appearance` 的 `accent` / `color`（格式是 `#RRGGBBAA`，alpha 在**末尾**），然后重启 TB 让它重新读配置——TB 没有 IPC 也没有 CLI，只在启动时读配置。

> 兜底：如果机器上既没有 Windhawk 时钟 mod、也没有自研取色 mod，才会退回老办法（改 `SystemUsesLightTheme` + 广播 `WM_SETTINGCHANGE`），那种情况下开始菜单会跟着变。

## 已知限制

- **文字与图标只有白/黑两档**：这是按壁纸明暗反色的目的，不是缺功能。
- **第三方应用的托盘图标改不了**：那些是位图（`Image`），Windows 只允许对系统自带的字形图标（电池/音量/网络/输入法/箭头）改 `Foreground`。
- 自研取色 mod 依赖 Windhawk；Windhawk 或 explorer 大版本更新后可能需要重新编译 mod（源码在 `windhawk/`，编译脚本同目录）。
- 自动安装依赖网络；下载失败会退回到「打开商店页面」。
- 视频壁纸用封面帧判断，播放中不会闪；换壁纸后即时生效（约 0.1 秒）。
- **默认不抢系统深浅色**：只在换壁纸时改两个 mod 的颜色；面板里勾了「纠回」才会和 PowerToys Light Switch 之类抢。
- **「在任务栏显示强调色」开着也没关系**：2026-12-04 在本机（build 26300.9974 + TranslucentTB 2026.2）实测，强调色开/关时任务栏像素差异只有 1/255，透明不受影响；文字和图标颜色由两个 mod 直接设 `Foreground`，也不受强调色影响。上一版文档说「必须关闭」是旧版本 TB 的结论，已修正。
- 主路径是抓壁纸层截图，依赖任务栏存在且可见；任务栏自动隐藏或远程桌面时会回退到文件源（WE 的 preview 缩略图 / Motion 封面 / 系统壁纸），精度略降。
- 壁纸底部明暗各半时，平均亮度会折中，可能判错一档。
- 脚本未签名，首次运行可能被 SmartScreen / 安全软件提示。
- 托盘图标可能被 Windows 折叠进 `^`，需要手动拖出来固定。

## 安全与隐私

- 除安装时下载 TranslucentTB 外，**不联网**、无遥测、不采集信息。
- 改的东西只有：Windhawk 两个 mod 的颜色设置（HKLM，仅颜色）、自研 mod 的颜色文件、TranslucentTB 自己的 `settings.json`。
- 不修改 TranslucentTB 的程序文件，也不碰系统服务/驱动。

## 署名与许可

- 本工具：MIT 许可，作者 **竺笋（GlacierCifer）**
- TranslucentTB：GPL-3.0，作者 Charles Milette（<https://github.com/TranslucentTB/TranslucentTB>）。本工具不包含、不修改其代码，只读写它的配置文件。
- 再强调一次：**本工具的 bug 找竺笋；TranslucentTB 本身的问题找它的作者。**
