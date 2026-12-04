# 任务栏文字自适应（Taskbar Adaptive Text）

给透明任务栏加自动反色：**壁纸底部暗就用白字，亮就用黑字。**

从 v1.4.0 起，**系统托盘的系统字形图标**（电池、音量、网络、输入法、隐藏图标箭头）也会跟着一起变色——由本仓库自研的 DLL 完成（注入 explorer），不依赖 Windhawk、也不依赖任何第三方 mod。

> ⚠️ 这是 竺笋（GlacierCifer）的第三方插件，有 bug 请直接反馈给作者。
> 从 v1.4.0 起它不再依赖 TranslucentTB：透明、文字颜色、托盘图标颜色都由本工具自己完成。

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

Windows 11 的任务栏文字颜色只有白、黑两档，绑定在「Windows 模式」（浅色 / 深色）上，**不随壁纸变化**。把任务栏做透明之后，遇到深色底壁纸就会出现「黑字压在黑底上」——完全看不清。

本工具按壁纸底部那一条（任务栏压住的位置）的亮度，自动切换这两档；**顺便把任务栏透明也一起做了**（不再需要 TranslucentTB）。

## 四种模式

| 模式 | 做了什么 | 代价 |
|---|---|---|
| 深色 | 白字 + 任务栏完全透明 | 即时 |
| 浅色 | 黑字 + 任务栏完全透明 | 即时 |
| 自适应 | 监听系统设置与壁纸文件的事件，变了立刻切（0.1 秒内） | 不额外占进程 |
| 自定义 | 底色任意色 + 透明度 0–100% + 文字白/黑 | 即时生效，不用重启任何程序 |

**常驻只有一个进程**（托盘，约 70–90 MB）。自适应不另开监听进程，靠托盘里的 WinForms 定时器完成。

## 安装

1. 解压到任意目录
2. 双击 `install.cmd`

安装器会做这几件事：复制脚本和 DLL、写一个 XAML 调试开关（**需要一次管理员确认**）、把托盘加进开机启动。

> 如果你以前装过 TranslucentTB：本工具接管透明后会把它停掉并禁用它的开机启动（等价于任务管理器「启动」里禁用，可撤销）。跑本工具时不要同时开 TB，两者会抢任务栏的 XAML 诊断。

装完在**托盘**出现「任务栏外观」图标（Windows 11 可能折叠进 `^`，拖到任务栏上固定即可）。

## 为什么没有桌面快捷方式

因为不想占桌面。入口只有托盘：**右键**出菜单，**双击**打开完整面板。

## 依赖

- Windows 11（22H2 及更高版本实测；Windows 10 未验证）
- PowerShell 5.1（系统自带，不需要额外安装）

## 任务栏右端是怎么变色的（自研 DLL）

Windows 没有「改任务栏文字/图标颜色」的公开接口，唯一可行的路是在 explorer 进程里改 XAML 元素的 `Foreground`。本仓库自己写了一个 DLL，由插件注入到 explorer，**时钟/日期文字和系统托盘图标都由它上色**，不依赖 Windhawk，也不依赖任何第三方 mod。

| 项 | 说明 |
|---|---|
| 源码 | `native/TaskbarColors.cpp` |
| 编译产物 | `native/TaskbarColors.dll`（安装器复制到安装目录，登录时注入 explorer） |
| 注入器 | 插件内置（PowerShell + C#，`OpenProcess` + `CreateRemoteThread(LoadLibraryW)`），不需要另装工具 |
| 颜色来源 | `tray-color.txt`（`#RRGGBB`）+ `taskbar-bg.txt`（`#RRGGBBAA`，任务栏底色） |
| 安全设计 | 只在 explorer 启动 12 秒后才碰 XAML；树变化回调里不碰 XAML；写入放在任务栏 UI 线程的消息循环里；托盘进程会查事件日志，发现任务栏真的崩过就停用注入（防止崩溃循环） |
| 覆盖范围 | 任务栏底色（透明/自定义色）、时钟/日期、电池（含外框，充电绿色保留）、音量/网络/输入法、隐藏图标箭头 |

换颜色**不需要管理员权限**：托盘只改那个文本文件，DLL 每秒读一次（1 秒内生效）。

安装时会写一个系统级调试开关：`HKLM\SOFTWARE\Microsoft\XAML\Debug\DisableCompositionDiag=1`（卸载时删掉）。这是 XAML 自带的开关，用来关掉一个在多 UI 线程下会损坏堆的诊断组件；不写它有概率随机崩任务栏。

> 兼容：`windhawk/` 目录里保留了同一份逻辑的 Windhawk mod 版本，作为**可选兜底**（如果某台机器杀软拦注入，可以改走 Windhawk）。默认安装不再装它。

`windhawk/taskbar-xaml-probe.wh.cpp` 是开发用的探针（只打印任务栏元素类型，不改任何东西），普通用户不需要装。

## 原理（四句话）

1. **颜色/透明**：自研 DLL 注入 explorer，连上 XAML 诊断，把任务栏背景的 `Rectangle#BackgroundFill` / `#BackgroundStroke` 的 `Fill`、以及时钟/日期/托盘字形文字的 `Foreground` 设成两个颜色文件里的值。换色只写文件，1 秒内生效，不需要管理员。
2. **自适应**：抓「壁纸层窗口」（Progman 下的 WorkerW）截图，取任务栏右侧（时钟/托盘）背后那块的平均亮度，阈值 140 决定白/黑。抓不到画面时回退到文件源（Wallpaper Engine 预览图 / MotionWallpaper 封面帧 / 系统壁纸）。
3. **注入**：托盘进程用 `OpenProcess` + `CreateRemoteThread(LoadLibraryW)` 把 DLL 注进 explorer；登录时一次、检测到任务栏进程换了再注一次。DLL 只在 explorer 启动 12 秒后才碰 XAML。
4. **安全兜底**：托盘进程每 5 秒确认 DLL 还在；发现任务栏真崩过（事件日志有 Explorer 的 Application Error）就停用注入，避免崩溃循环。

## 已知限制

- **文字与图标只有白/黑两档**：这是按壁纸明暗反色的目的，不是缺功能。
- **第三方应用的托盘图标改不了**：那些是位图（`Image`），Windows 只允许对系统自带的字形图标（电池/音量/网络/输入法/箭头）改 `Foreground`。
- 自研取色 DLL 是注入 explorer 的，杀软可能误报（本机 Defender 未报）；explorer / Windows 大版本更新后可能需要重新编译（源码和编译脚本在 `native/`）。
- 视频壁纸用封面帧判断，播放中不会闪；换壁纸后即时生效（约 0.1 秒）。
- **默认不抢系统深浅色**：只在换壁纸时改 DLL 画的颜色；面板里勾了「纠回」才会和 PowerToys Light Switch 之类抢。
- **「在任务栏显示强调色」开着也没关系**：实测开/关时任务栏像素差异只有 1/255；文字和图标颜色由自研 DLL 直接设 `Foreground`，也不受它影响。
- 主路径是抓壁纸层截图，依赖任务栏存在且可见；任务栏自动隐藏或远程桌面时会回退到文件源（WE 的 preview 缩略图 / Motion 封面 / 系统壁纸），精度略降。
- 壁纸底部明暗各半时，平均亮度会折中，可能判错一档。
- 脚本未签名，首次运行可能被 SmartScreen / 安全软件提示。
- 托盘图标可能被 Windows 折叠进 `^`，需要手动拖出来固定。

## 安全与隐私

- **不联网**、无遥测、不采集信息。
- 改的东西只有：两个颜色文件（`tray-color.txt` / `taskbar-bg.txt`）、`HKLM\SOFTWARE\Microsoft\XAML\Debug\DisableCompositionDiag`（XAML 自带诊断开关，卸载时删除）、以及被停用的 TB 启动项（卸载时恢复）。
- 不修改任何其他程序的文件，也不碰系统服务/驱动。

## 署名与许可

- 本工具：MIT 许可，作者 **竺笋（GlacierCifer）**
