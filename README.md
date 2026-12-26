# 糯米监视器

面向 Apple 芯片 Mac 的本地资源监视器，使用 SwiftUI、AppKit、Mach 和 IOKit。已在 M5 Pro 的 24 GB 机型上运行。无第三方运行时或网络服务。

## 使用

打开 [糯米监视器.app](dist/糯米监视器.app)，菜单栏显示内存占用率和一个温度。温度取 CPU、GPU 两个温区均值中的较高值，展开后仍能分别查看。内存压力升高时圆环内会出现感叹号。

- **单击**打开面板。点内存、CPU 或 GPU 卡片切换下方排行，点列表或轮盘图标切换显示方式。两张温度卡片显示最近一分钟的变化。菜单栏空间不足时，可在系统的「«」里找图标。
- 面板留在打开它的屏幕上。再点图标、按 Esc 或在任意屏幕上点面板外部都会收起面板。切换应用、空间、显示器配置和屏幕休眠时也会收起。
- **右键**打开快捷菜单，可切换「键盘清洁」「保持系统唤醒」、在「菜单栏显示」中选择内存、风扇转速和整机功耗、设置「登录时启动」或退出。面板右上角的「…」也能打开这个菜单。
- 面板顶部右侧工具栏自左向右依次为：风扇控制（F）、键盘清洁（K）、保持系统唤醒（A）、主题切换（T）和更多菜单（…）。
- 点太阳或月亮切换奶油与科技主题。macOS 26 及以上使用原生液态玻璃，早期系统使用半透明材质。启用「减少透明度」或「增强对比度」时使用实色底。

## 键盘清洁与保持系统唤醒

- **键盘清洁（K）**：通过系统会话级 `CGEventTap` 临时拦截常规按键、修饰键以及音量/亮度等 `NX_SYSDEFINED` 媒体功能键，保留鼠标与触控板操作以便点击「结束清洁」，也支持同时长按 `Esc + Shift` 3 秒应急解锁。锁定前会发送无害自检事件确认拦截真实生效，避免重新签名后辅助功能权限失效造成假锁；系统休眠、锁屏、显示器配置变化或退出应用时自动解锁。需要 macOS「辅助功能」权限。实现参考 [Hop](https://github.com/antonyshakirov/hop) 与 [macos-keyboardblocker](https://github.com/huseyinaslim/macos-keyboardblocker)。
- **保持系统唤醒（A）**：通过原生 IOKit `IOPMAssertionCreateWithName` 创建 `PreventUserIdleDisplaySleep` 电源断言，阻止屏幕熄屏与系统空闲休眠，不拉起外部子进程，退出应用时自动释放。实现参考 [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake)、[OnlySwitch](https://github.com/jacklandrin/OnlySwitch) 与 [Hop](https://github.com/antonyshakirov/hop)。

## 功耗与电源

总览的三张卡分别显示充电器实时输入、电池充放电和整机功耗。点击电池标题或按 **B** 查看能量流向，按 **Esc** 返回。详情页的指标仅供查看，底部可打开系统电源设置。

- **能量流向**按充电器输入和电池补电合计供电量绘制。扣除充入电池、内建屏幕和 USB 外设用电后，余量为「系统功耗」，包含其他硬件和转换损耗。「整机功耗」单独读取 PSTR。传感器更新时间不同，瞬时数值可能有差异。残差低于 −0.75 W 时最多沿用 6 秒内的同源数据，随后回退到充电和整机读数。额定功率只表示适配器规格。
- **立即充满电**在支持的 Apple 芯片 Mac 和 macOS 26.4 及以上通过系统 PowerUI 请求临时覆盖，免管理员授权。接电且手动上限生效或优化充电允许时，点击电池标题行的闪电图标或详情页的「立即充满电」。系统可能延迟开始充电。糯米会记住覆盖前的手动上限，以便取消时恢复。没有可恢复上限时仅显示进度。私有接口不可用时隐藏操作。
- **自动、低电量、高电量**由共用的本地助手调用 pmset，应用到所有电源来源并回读确认，退出应用后设置仍然保留。可在糯米或系统设置中切回自动。不支持高电量模式时仅显示低电量开关。模式请求不占用风扇会话。
- **菜单栏显示 → 整机功耗（W）**默认关闭。面板关闭时，默认没有电源轮询。开启后每 2 秒只读 PSTR，按整数瓦显示。总览可见时每 2 秒更新基础电源数据，详情打开时暂停进程排行扫描并增加屏幕、USB 和电池健康等数据。最大容量优先通过 IOPS 读取，缺失时回退到限时 1 秒的 system_profiler，成功缓存 10 分钟，失败后 1 分钟重试。

交互与分项显示参考 [Status Trio](https://github.com/lingyired/status-trio)。

## 双风扇控制

点菜单栏图标，选择面板顶部的风扇图标。当前调速功能仅适配本机同款 M5 Pro（Mac17,9，双风扇）。只看 RPM 无需管理员权限。请先让 iFan 等其他风扇工具回到系统控制，避免两个应用同时调速。

| 模式 | 行为 |
| --- | --- |
| 系统 | 默认由 macOS 调节。显示实际转速和占最高转速的百分比，空闲时可为零。 |
| 最大 | 两侧均使用各自硬件报告的最高转速，风噪和耗电会增加。 |
| 手动 | 左右两侧分别拖动滑块。RPM 是实际读数，百分比是目标值。范围受硬件最低、最高转速约束，不能强制停转。 |

从系统切换到手动时从 70% 开始，若当前实测比例更高则保留较高值。拖动时合并连续请求，每秒最多发四次。收起风扇页会停止面板读数刷新，已选控制模式继续生效。只打开风扇页不会扫描进程排行。点「系统」或退出糯米即可交还控制，下次启动仍为系统模式。

### 首次授权与恢复

首次选择「最大」「手动」或切换电源模式时，macOS 会要求管理员批准安装本地助手。安装记录绑定当前登录用户和应用签名。同一版本正常切换不需要重复授权。更换构建、撤销授权或删除助手后可能需重新批准。若助手无法连接，请检查「系统设置 → 通用 → 登录项与扩展」中后台项目的许可。

- 助手负责双风扇转速、心跳、交还控制与独立的电源模式切换。助手位于 `/Library/PrivilegedHelperTools/local.nuomi.OatMonitor.FanService`，启动配置位于 `/Library/LaunchDaemons/local.nuomi.OatMonitor.FanService.plist`。服务按需启动，无活动会话约 20 秒后退出。安装需要写入系统目录，其他用户无权通过这份助手控制风扇。
- 正常退出、进程失联、系统休眠或切换用户时交还系统。主程序每 2 秒发送心跳，助手独立检查，约 6–7 秒没有心跳即尝试交还。写入前有临时标记，助手本身异常退出时由 launchd 重新启动并尝试恢复。恢复失败时保留标记并重试。
- 调速期间助手每秒检查模式、转速和探头完整性。高温或系统热状态变化不会阻止选择「手动」「最大」，也不会让助手自动交还控制。手动模式下请留意温度，避免高负载时转速过低。探头数据不完整或任一侧持续 10 秒没有转动时，助手仍会尝试交还系统。固件拒绝写入或系统服务停用仍可能导致恢复失败。
- 调速逻辑参考 [Stats 的 SMC 实现](https://github.com/exelban/stats/blob/master/SMC/smc.swift) 和 [Stats 的辅助进程](https://github.com/exelban/stats/blob/master/SMC/Helper/main.swift)，并对照 [MacFan 的 M5 Pro 实机记录](https://github.com/alvinmr/macfan/pull/11) 核对大小写及交还操作。

### 移除风扇与电源助手

先切到「系统」，确认两侧已交还并退出糯米。在项目目录中运行以下命令即可移除专用助手和启动配置，保留糯米的登录项、主题和资源监测功能。脚本检测到未恢复的控制会话时会停止。

~~~sh
/bin/zsh Packaging/remove-fan-helper.zsh
~~~

## 登录时启动

勾选「登录时启动」后，当前用户登录 macOS 时只启动菜单栏监测，不弹出面板。如需系统批准，点「登录时启动（需批准）…」前往系统设置。退出应用只结束本次运行。取消勾选或在「系统设置 → 通用 → 登录项与扩展」关闭，可停止以后自动启动。

登录项由系统管理，直接关联当前应用包。若计划移动或删除应用，建议先取消勾选，移动后从新位置打开并重新启用。

## 看懂占用

- 先看压力等级。正常时即使占用率高，也可以让系统管理缓存。详见 [Apple 关于内存压力的说明](https://support.apple.com/zh-cn/guide/activity-monitor/actmntr1004/mac)。
- 点排行中的应用查看详情和建议。选「前往」可自行检查标签页、文档和任务。「退出…」经确认后只发送正常退出请求。应用可能拒绝退出或提示保存。不能强制清理系统内存。
- 最多显示五个大户。内存门槛取 512 MB 和总容量 2.5% 中的较大值。CPU 门槛取全机 0.5 个百分点和当前总负载 4% 中的较大值。GPU 展示占可见队列时间至少 4% 且每秒至少有 1 毫秒活动的应用。小项合为其他占用。
- 列表的条长相对该列最大单项。轮盘以该列总和为 100%，悬停可看原值。内存轮盘按可读足迹合计归一，CPU 轮盘按忙碌时间分摊。未占用的资源不进入轮盘。

## 采样与数据边界

- 温度每秒更新，内存和资源排行每 2 秒更新。仅菜单栏可见时跳过进程和 GPU 客户端扫描。展开面板后先建立基线，约 0.65 秒后补采一次以尽快显示速率。屏幕休眠时暂停，唤醒后恢复。
- 趋势只在内存中保留最近一分钟。休眠较久后，温度曲线重新开始。进程历史与采样数据不写入磁盘。
- CPU 和 GPU 温度来自 AppleSMC，只读取各自芯片内部代表性温区的均值，不能当作最高核心温度或外壳温度。菜单栏显示整数，面板保留一位小数。温区键位参考 [iSMC 传感器表](https://github.com/dkorunic/iSMC/blob/master/src/temp.txt)，目前适配 M5 Pro 和 M5 Max，实测机型为 M5 Pro。未适配或读数不可用时显示「—」。

- 内存压力直接读取内核等级。使用中的内存按不可清除的匿名页、固定页和压缩器实际占用估算，可用量含可回收的文件缓存。GB、MB 分别按 1024 的三次方和二次方字节计算。采样思路参考 [Stats](https://github.com/exelban/stats/blob/master/Modules/RAM/readers.swift) 和 [XNU 的计数器定义](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h)。
- 应用内存使用可读进程的物理足迹，按最外层 .app 合并辅助进程。压缩、共享、退出的进程和读取限制会带来差异。榜单总量与系统已用量不同，无法据此保证退出后可释放的字节数。
- CPU 以所有逻辑核心合计为 100%。原生计数器不可读时，仅针对受限 PID 调用 /bin/ps 读取累计 CPU 时间与启动时间。总量和进程采样时点略有不同。第一帧需要建立基线。
- GPU 驱动报告的在用系统内存与统一内存重叠，无法用减法得到 CPU 独占内存。整机利用率来自 IOAccelerator。应用排行按 AGX 客户端的队列时间增量计算，可能有等待或重叠，无法替代逐应用显存统计。借鉴 [metal-smi](https://github.com/adammikulis/metal-smi) 和 [gputaskman](https://github.com/shanselman/gputaskman) 的采样思路。驱动字段今后可能变化，不可用时显示缺失。

## 开发与校验

在已配有 macOS 26 或更新 SDK 的 Xcode 环境中执行以下命令。构建脚本会在项目 dist 里生成本地临时签名的应用，不写入“应用程序”目录。

~~~sh
swift test
swift run OatMonitor --sample
./build.sh
open "dist/糯米监视器.app"
"dist/糯米监视器.app/Contents/MacOS/OatMonitor" --login-item status
~~~

可选的跨进程回归测试使用 `python3 QA/FanRecovery/check.py`。它只在当前登录会话启动临时测试服务，使用模拟风扇和只读温度，验证客户端退出、强制终止、卡死、助手异常终止及签名不匹配的行为。测试结束后卸载临时服务。

菜单栏的窗口与关闭行为参考了 [Stats](https://github.com/exelban/stats/blob/master/Kit/module/popup.swift)、[Ice](https://github.com/jordanbaird/Ice/blob/main/Ice/MenuBar/Search/MenuBarSearchPanel.swift) 和 [AppKit 事件监视指南](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html)。登录项通过系统的 `SMAppService.mainApp` 管理，参考 [LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern)。

[小兔插画与生成提示词](Artwork/README.md) 随源码保留。奶油主题保留小兔插画，科技主题的统一内存卡片使用静态绘制的立体芯片。
