# 任务栏文字自适应（Taskbar Adaptive Text）

给任务栏加自动反色：**壁纸底部暗就用白字，亮就用黑字**；顺便把任务栏底色（透明 / 磨砂 / 亚克力 / 自定义颜色）也一起做了。

> ⚠️ 有 bug 请直接反馈给作者（竺笋 / GlacierCifer）。
> 从 v1.4.0 起它**不依赖** TranslucentTB、Windhawk 或任何第三方 mod：颜色和透明都由本工具自己的 DLL 完成。

## 一键安装（在线）

PowerShell 里执行这一行（装好本体 + 插件，全程不用点下一步）：

```powershell
irm https://raw.githubusercontent.com/GlacierCifer/taskbar-adaptive-text/main/bootstrap.ps1 | iex
```

国内 jsDelivr 慢的话，换成镜像：

```powershell
irm https://ghfast.top/https://raw.githubusercontent.com/GlacierCifer/taskbar-adaptive-text/main/bootstrap.ps1 | iex
```

也可以下载仓库 zip，解压后双击 `install.cmd`。

### 只有 cmd 窗口？也能装

```cmd
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/GlacierCifer/taskbar-adaptive-text/main/bootstrap.ps1 | iex"
```

真会失败的只有两种情况：组策略/安全软件禁止执行脚本，或者系统被精简掉了 PowerShell。

## 设计基准（照什么做的）

三件事各有一个明确的参照，改的时候别跑偏：

1. **任务栏底色样式 → 参照 TranslucentTB**：原版 / 完全透明 / 磨砂玻璃 / 亚克力 / 自定义颜色。
   其中"磨砂"是**真模糊**（自己抓壁纸→模糊→贴图），不是一层半透明白；"亚克力"是模糊 + 着色。
2. **重点色（强调色）→ 参照 Wallpaper Engine**：壁纸自带配色（`project.json` 里的 `schemecolor`）优先，没有就用画面主色；写 DWM/Accent 注册表并广播重绘。
3. **文字 / 图标颜色 → 按"被压住的像素谁多"决定**：统计任务栏右端（时钟+托盘）区域里深色和浅色像素的面积，深色多就用白字，浅色多就用黑字。

判断"做到了没有"以观感为准：任务栏几种底色要一眼能区分；重点色要跟着换壁纸变；文字要在任何壁纸上都看得清。
## 和 TranslucentTB 的关系（重叠 + 可能冲突）

**功能上是重叠的**：两者都能把任务栏做成透明 / 磨砂 / 亚克力。本工具额外带文字图标颜色自适应和重点色跟随壁纸，TB 没有。

**同时运行会冲突**，原因是底层机制相同：

- 两者都通过 **XAML 诊断（TAP）** 进入 explorer 的任务栏，而 **Windows 同一时间只允许一个 TAP 消费者**；
- 先启动的那个会占住，后来的拿不到，表现为：其中一方改底色没反应、或文字取色失效；
- 极端情况下两个注入互相打架，explorer 可能反复重启。

所以：

- **二选一**。装了本工具后，安装脚本会尝试**停掉 TB 并禁用它的开机启动**；
- 想继续用 TB 的话，把本工具的「任务栏底色」设为**原版**、并退出本工具（取色 DLL 不注入）；
- 如果之前同时装过两个：先退出 TB → 重启一次资源管理器 → 再启动本工具。
## 它解决什么问题

Windows 11 的任务栏文字颜色只有白、黑两档，绑定在「Windows 模式」（浅色 / 深色）上，**不随壁纸变化**。把任务栏做透明之后，遇到深色底壁纸就会出现「黑字压在黑底上」——完全看不清。

本工具按任务栏右侧那一条的真实亮度自动切换这两档，顺便把任务栏底色也接管了。

## 两个独立维度

**文字颜色**（时钟、日期、托盘图标）：

| 选项 | 说明 |
|---|---|
| 自适应（默认） | 量任务栏右侧的真实亮度，暗则白字、亮则黑字；换壁纸/换底色都会重测 |
| 白色 / 黑色 | 固定 |

**任务栏底色**：

| 选项 | 说明 |
|---|---|
| 原版 | 交还 Windows 默认底色（恢复原始画刷，不再干预） |
| 完全透明 | 壁纸直接透出来 |
| 磨砂玻璃 | 亚克力模糊 + 轻微染色（染色浓度 = 不透明度的 35%） |
| 亚克力 | 亚克力模糊 + 按不透明度染色 |
| 自定义颜色 | 纯色 + 不透明度 0–100% |

全部即时生效，不需要重启任何程序。换底色后会等 1.5 秒重新测亮度，避免文字颜色按旧底色判断。

**常驻只有一个进程**（托盘，约 70–90 MB）。

## 安装

1. 解压到任意目录
2. 双击 `install.cmd`

安装器会：复制脚本和 DLL 到 `%LOCALAPPDATA%\TaskbarAdaptiveText`、写一个 XAML 调试开关（**需要一次管理员确认**）、把托盘加进开机启动。

> 以前装过 TranslucentTB：本工具接管后会把它停掉并禁用它的开机启动（等价于任务管理器「启动」里禁用，卸载时恢复）。跑本工具时不要同时开 TB，两者会抢任务栏的 XAML 诊断。

装完在**托盘**出现「任务栏外观」图标（Windows 11 可能折叠进 `^`，拖到任务栏上固定即可）。

## 托盘菜单

```
文字颜色   ▸  自适应（跟随壁纸）/ 白色 / 黑色
任务栏底色 ▸  原版 / 完全透明 / 磨砂玻璃 / 亚克力 / 自定义颜色…
────────────────────────
重新取色（重启任务栏）
打开面板
────────────────────────
关于 / 卸载
退出
```

- 「重新取色」会确认后重启一次任务栏（约 5 秒闪烁，窗口不关），用于注入卡住时重置。
- 「打开面板」是完整设置界面，也可以从托盘图标双击打开。

## 代码结构

```
TaskbarCore.ps1        加载器：$Root、$Credit，dot-source lib\ 下的模块
TaskbarTray.ps1        托盘图标 + 菜单 + 自适应定时器 + 崩溃看门狗
TaskbarStyle.ps1       面板（文字颜色 / 任务栏底色）
TaskbarTextColor.ps1   一次性提权助手（安装/卸载 DLL、旧的兼容设置）
lib\Config.ps1         配置读写、旧格式迁移
lib\Sampling.ps1       壁纸来源、亮度采样、文字颜色判定
lib\Native.ps1         自研 DLL 注入、颜色文件、底色样式
lib\Compat.ps1         兼容层：旧时钟 mod、系统深浅色兜底、TB 启动项
native\TaskbarColors.cpp   注入 explorer 的 DLL 源码（TAP + XAML 改色/改底色）
native\build.ps1           用 Windhawk 自带 clang 重新编译 DLL
windhawk\                  同一套逻辑的 Windhawk mod 版本（可选兜底，不装）
```

## 原理（四句话）

1. **颜色/底色**：`native\TaskbarColors.dll` 被注入 explorer，通过 XAML 诊断拿到任务栏的视觉树，把背景矩形的 `Fill`、时钟/日期/托盘字形文字的 `Foreground` 设成两个颜色文件里的值。
2. **自适应**：抓「壁纸层窗口」（Progman 下的 WorkerW）截图，取任务栏右侧（时钟/托盘）背后的平均亮度，阈值 140 决定白/黑；抓不到画面就回退壁纸文件。
3. **注入**：托盘进程用 `OpenProcess` + `CreateRemoteThread(LoadLibraryW)` 把 DLL 注进 explorer；登录时一次、任务栏进程换了再注一次；DLL 在 explorer 启动 12 秒后才碰 XAML。
4. **安全兜底**：托盘每 5 秒确认 DLL 还在；发现任务栏真崩过（事件日志有 Explorer 的 Application Error）就停用注入，避免崩溃循环。

## 已知限制

- **文字与图标只有白/黑两档**：这是按壁纸明暗反色的目的，不是缺功能。
- **第三方应用的托盘图标改不了**：那些是位图（`Image`），Windows 只允许对系统自带的字形图标（电池/音量/网络/输入法/箭头）改 `Foreground`。
- **磨砂/亚克力是近似**：用的是 XAML 的 `AcrylicBrush`（系统模糊 + 染色），不是 TB 那种自绘高斯模糊；两者差别主要在染色浓度，视觉上接近但不等同。
- **卸载/升级 DLL 后需要重启一次 explorer 才彻底消失**：XAML 诊断会把 DLL 钉死在 explorer 进程里，Windows 不提供卸载。本工具会在卸载时把颜色/底色还原成系统默认，让注入组件空转。
- 注入 explorer 是杀软敏感行为（本机 Defender 未报）；explorer / Windows 大版本更新后可能需要重新编译（源码和编译脚本在 `native\`）。
- 主路径是抓任务栏截图，依赖任务栏存在且可见；任务栏自动隐藏或远程桌面时会回退到壁纸文件，精度略降。
- 壁纸底部明暗各半时平均亮度会折中，可能判错一档。
- 脚本未签名，首次运行可能被 SmartScreen / 安全软件提示。
- 托盘图标可能被 Windows 折叠进 `^`，需要手动拖出来固定。

## 安全与隐私

- **不联网**、无遥测、不采集信息。
- 改的东西只有：两个颜色文件（`tray-color.txt` / `taskbar-bg.txt`）、`HKLM\SOFTWARE\Microsoft\XAML\Debug\DisableCompositionDiag`（XAML 自带诊断开关，卸载时删除）、以及被停用的 TB 启动项（卸载时恢复）。
- 不修改任何其他程序的文件，也不碰系统服务/驱动。

## 署名与许可

- 本工具：MIT 许可，作者 **竺笋（GlacierCifer）**
