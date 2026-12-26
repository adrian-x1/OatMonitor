<div align="center">

<img src="docs/images/icon.png" width="120" alt="糯米监视器图标" />

<h1>OatMonitor · 糯米监视器</h1>

<p><strong>面向 Apple Silicon Mac 的原生轻量级资源与电源监视器。实时监测内存、温区与能量流向，支持双风扇调速、键盘清洁与保持唤醒。</strong></p>

<p>
  <a href="https://github.com/adrian-x1/OatMonitor/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/adrian-x1/OatMonitor/ci.yml?branch=main&logo=github&label=CI" alt="CI" /></a>
  <a href="https://github.com/adrian-x1/OatMonitor/releases/latest"><img src="https://img.shields.io/badge/release-v1.5-e5a93c" alt="Release v1.5" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-d9a441" alt="License MIT" /></a>
  <a href="#下载安装"><img src="https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Apple%20Silicon-6e7681" alt="Platform macOS 14+ Apple Silicon" /></a>
  <a href="#开发与校验"><img src="https://img.shields.io/badge/swift-5.10%2B-4c8bf5" alt="Swift 5.10+" /></a>
</p>

<p>
  <a href="#下载安装">下载安装</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#核心功能">核心功能</a> ·
  <a href="#双风扇控制">风扇控制</a> ·
  <a href="#致谢与开源参考">致谢</a> ·
  <a href="#开发与校验">参与开发</a>
</p>

<br />

<img src="docs/images/hero.png" width="880" alt="糯米监视器：奶油浅色模式与科技深色模式总览" />

<p><sub>左：奶油主题（浅色模式 · 列表视图）　｜　右：科技主题（深色模式 · 轮盘视图）</sub></p>

</div>

---

纯原生 SwiftUI、AppKit、Mach 与 IOKit 构建，**零第三方运行时依赖，完全离线运行**。已在 Apple M5 Pro（24 GB）实机验证；菜单栏常驻改用 Core Animation 图层与预渲染字形图集，实测后台 CPU 用时中位数仅 **`1.41 ms/s`**（详见 [菜单栏常驻能耗实测](docs/菜单栏常驻能耗实测.md)）。

## 下载安装

1. 前往 [GitHub Releases](https://github.com/adrian-x1/OatMonitor/releases/latest) 下载最新的 `OatMonitor-1.5.dmg`。
2. 双击镜像并将「**糯米监视器**」拖入 `Applications`（应用程序）文件夹即可。
3. 本应用采用本地临时签名（Ad-hoc），首次打开如遇 macOS 拦截提示，请前往「**系统设置 → 隐私与安全性**」点击「仍要打开」。

> [!NOTE]
> **系统与硬件支持**
> - **系统版本**：最低支持 macOS 14；macOS 26 及以上自动启用原生 Liquid Glass 液态玻璃材质，早期版本回退至半透明材质，开启「减少透明度」或「增强对比度」时自动切换实色底。
> - **温区与调速**：CPU / GPU 代表性温区键位目前适配 M5 Pro 与 M5 Max（实测机型 M5 Pro）；双风扇调速仅适配本机同款 M5 Pro（`Mac17,9`，双风扇），其他机型仍可正常使用资源、电源监测及实用工具。

也可从源码自行构建（需配备 macOS 26+ SDK 的 Xcode）：

```sh
git clone https://github.com/adrian-x1/OatMonitor.git
cd OatMonitor
./build.sh
open "dist/糯米监视器.app"
```

## 界面预览

### 功耗与能量流向（桑基图）

点击总览中的电池标题行或按 `B` 展开详情页，实时追踪充电器输入、内建屏幕、USB 外设与系统功耗流向，并快速切换电源模式或触发「立即充满电」。

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/power-light.png" width="340" alt="电源详情与能量流向（奶油浅色模式）" /><br />
      <sub>奶油主题（浅色模式）</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/power-dark.png" width="340" alt="电源详情与能量流向（科技深色模式）" /><br />
      <sub>科技主题（深色模式）</sub>
    </td>
  </tr>
</table>

### 双风扇控制

点击顶栏风扇图标或按 `F` 进入风扇面板，支持「系统 / 最大 / 手动」三档切换，以及左右风扇联动或独立调节与滑块滚轮微调。

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/fans-light.png" width="340" alt="双风扇控制（奶油浅色模式）" /><br />
      <sub>奶油主题（浅色模式）</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/fans-dark.png" width="340" alt="双风扇控制（科技深色模式）" /><br />
      <sub>科技主题（深色模式）</sub>
    </td>
  </tr>
</table>

## 核心功能

| 模块 | 能力亮点 |
| --- | --- |
| **菜单栏轻监测** | 常驻显示 CPU/GPU 较高代表温度，可选显示内存占用率、运转时的风扇转速和整机功耗（W）；内存压力升高时圆环内出现警示感叹号；多屏同步原生亮度调暗。 |
| **双主题原生美学** | **奶油（浅色）**保留手绘小兔插画，**科技（深色）**呈现立体霓虹芯片；macOS 26+ 支持原生 Liquid Glass，且自动遵守无障碍对比度设置。 |
| **资源占用与排行** | 实时展示统一内存压力与已用量、CPU/GPU 温度与一分钟趋势曲线；支持**列表**与**占比轮盘**双视图，点击排行应用可「前往」定位或经确认后正常「退出」。 |
| **功耗与能量流向** | 三卡实时功率概览 + 桑基能量流向图，展示适配器规格、充电接口、USB 外设供电与电池健康，支持免授权「立即充满电」与自动/低电量/高电量模式切换。 |
| **双风扇安全调速** | 只看转速无需管理员权限；支持系统、最大与双路独立手动滑块，内置心跳检测、异常重启恢复、休眠与退出自动交还系统控制。 |
| **桌面实用工具** | 内置**键盘清洁（K）**防误触锁键（含媒体键拦截与 `Esc + Shift` 长按 3 秒应急解锁）与**保持系统唤醒（A）**防熄屏断言。 |

## 交互与快捷键

- **单击菜单栏图标**：在当前屏幕打开或收起面板；点击面板外部、按 `Esc`、切换应用/空间、变更显示器或休眠时自动收起。菜单栏空间不足时可在系统「«」溢出区找到图标。
- **右键菜单栏图标 / 点击面板右上角 `…`**：快速开关「键盘清洁」「保持系统唤醒」、在「菜单栏显示」中自定义显示项、开关「高温提醒（≥ 80 °C）」、配置「登录时启动」或退出应用。
- **面板顶栏右侧工具栏**（自左向右）：风扇控制（`F`）· 键盘清洁（`K`）· 保持系统唤醒（`A`）· 主题切换（`T`）· 更多菜单（`…`）。

| 快捷键 | 功能 | 快捷键 | 功能 |
| :---: | --- | :---: | --- |
| `1` / `2` / `3` | 切换 内存 / CPU / GPU 占用排行 | `V` | 切换 列表 / 轮盘 视图 |
| `B` | 打开 / 返回 电源与能量流向详情 | `F` | 打开 / 返回 双风扇控制 |
| `K` | 开启 / 结束 键盘清洁模式 | `A` | 开启 / 关闭 保持系统唤醒 |
| `T` | 切换 奶油（浅色）/ 科技（深色）主题 | `Esc` | 逐层返回或收起面板 |
| `⌘W` | 收起面板 | `⌘Q` | 退出糯米监视器 |

### 登录时启动

勾选「登录时启动」后，登录 macOS 时仅静默常驻菜单栏而不弹出面板。如需系统批准，点击「登录时启动（需批准）…」前往「系统设置 → 通用 → 登录项与扩展」。登录项与当前 `.app` 路径绑定，若计划移动或删除应用，建议先取消勾选，移动后重新打开并启用。

## 功耗与电源

总览顶部三张卡片分别显示**充电器实时输入**、**电池充放电**和**整机功耗**；点击电池标题行或按 `B` 进入能量流向详情页。

- **能量流向口径**：按充电器输入与电池补电合计供电量绘制；扣除充入电池、内建屏幕与活跃 USB 外设用电后，余量计为「系统功耗」（包含其他硬件与转换损耗）。「整机功耗」单独读取 `PSTR`，因传感器采样时刻不同，瞬时数值可能存在微小差异；残差低于 `-0.75 W` 时最多沿用 6 秒内同源数据，随后回退至充电与整机读数。
- **立即充满电**：在支持的 Apple Silicon Mac 与 macOS 26.4 及以上系统，通过系统 PowerUI 请求临时覆盖充电上限，**无需管理员授权**。接电且手动上限生效或优化充电允许时显示闪电图标或「立即充满电」按钮，取消时自动恢复原先的手动上限；私有接口不可用时自动隐藏。
- **自动 / 低电量 / 高电量**：由共用本地助手调用 `pmset` 应用到全部电源来源并回读确认，退出应用后依然生效，可在糯米或系统设置中切回自动；不支持高电量模式的机型仅显示低电量开关。电源模式请求不占用风扇控制会话。
- **按需低功耗采样**：菜单栏「整机功耗（W）」默认关闭，收起面板后默认零电源轮询；开启后每 2 秒仅单键只读 `PSTR`。展开总览时每 2 秒读取基础电源数据，进入详情页后暂停进程排行扫描并补采屏幕、USB 与电池健康信息（最大容量优先读取 IOPS，缺失时回退限时 1 秒的 `system_profiler`，成功缓存 10 分钟，失败 1 分钟后重试）。

## 双风扇控制

> [!IMPORTANT]
> 当前风扇调速功能仅适配实机验证的 **M5 Pro（`Mac17,9`，双风扇）**。只查看 RPM 无需管理员权限；使用调速前请先让 iFan 等其他风扇工具交还系统控制，避免多工具同时写入 SMC。

| 模式 | 行为说明 |
| --- | --- |
| **系统** | 默认由 macOS 自动温控，展示实际转速与占最高转速的百分比，空闲时可停转（0 RPM）。 |
| **最大** | 左右风扇均按硬件报告的最高转速运行，风噪与功耗会明显增加。 |
| **手动** | 左右独立或联动拖动滑块（支持悬停滚轮/触控板微调：`1%` / 按住 `⇧` 为 `5%`）。RPM 为实测读数，百分比为目标值；范围受硬件最低与最高转速约束，禁止强制停转。 |

从「系统」切入「手动」时默认从 `70%` 起步（若当前实测比例更高则保持较高值）。拖动滑块会自动合并连续请求（每秒最多 4 次）；收起风扇页即停止面板刷新，已选控制模式继续保持；点击「系统」或退出应用立即交还系统控制，下次启动始终回到「系统」模式。

<details>
<summary><strong>首次授权、故障恢复机制与移除本地助手</strong></summary>

#### 首次授权与守护机制
首次选择「最大 / 手动」调速或切换电源模式时，macOS 会请求管理员批准安装受签名约束的按需本地助手（同一版本后续切换无需重复授权；重新构建、撤销授权或删除助手后需重新批准）。如助手无法连接，请检查「系统设置 → 通用 → 登录项与扩展」中的后台项目许可。

- **安装路径**：助手位于 `/Library/PrivilegedHelperTools/local.nuomi.OatMonitor.FanService`，启动配置位于 `/Library/LaunchDaemons/local.nuomi.OatMonitor.FanService.plist`。按需拉起，无活动会话约 20 秒自动退出，并校验登录用户与应用签名，禁止其他本地用户调用。
- **心跳与自动交还**：正常退出、进程失联、系统休眠或切换用户时自动交还系统控制。主程序每 2 秒发送心跳，助手独立监控，约 6–7 秒无心跳即主动交还；写入前建立临时标记，助手异常退出时由 `launchd` 拉起并尝试恢复，失败则保留标记持续重试。
- **硬件安全保护**：调速期间每秒校验模式、转速与温区探头完整性。高温或热状态变化不会阻止切入手动/最大（手动模式请注意温度，避免高负载低转速），但探头异常或任一侧持续 10 秒停转时助手仍会主动交还系统控制。

#### 移除风扇与电源助手
先在应用中切回「系统」模式、确认两侧已交还并退出糯米监视器，再在项目目录运行以下命令即可彻底移除专用助手与启动配置（保留登录项、主题与资源监测功能；若检测到未恢复的控制会话，脚本会自动中止）：

```sh
/bin/zsh Packaging/remove-fan-helper.zsh
```

</details>

## 键盘清洁与保持系统唤醒

- **键盘清洁（`K`）**：通过系统会话级 `CGEventTap` 临时拦截常规按键、修饰键以及音量/亮度等 `NX_SYSDEFINED` 媒体功能键，保留鼠标与触控板点击以便退出，并支持同时长按 `Esc + Shift` 3 秒应急解锁。锁定前会发送无害自检事件确认权限真实生效，避免重新签名导致假锁；系统休眠、锁屏、显示器配置变化或退出应用时自动解锁。需要授予 macOS「辅助功能」权限。
- **保持系统唤醒（`A`）**：通过原生 IOKit `IOPMAssertionCreateWithName` 创建 `PreventUserIdleDisplaySleep` 电源断言，阻止屏幕熄屏与系统空闲休眠，不拉起外部子进程，退出应用时自动释放。

## 数据口径与采样边界

<details>
<summary><strong>点击展开：内存压力解读、采样频率与传感器数据说明</strong></summary>

### 看懂资源占用
- **优先关注压力等级**：压力「正常」时即便内存占用率较高，也可放心交由 macOS 管理文件缓存（参见 [Apple 关于内存压力的说明](https://support.apple.com/zh-cn/guide/activity-monitor/actmntr1004/mac)）。
- **排行门槛与展示**：最多展示前 5 个主要占用应用，其余合并为「其他占用」——内存门槛取 `512 MB` 与总容量 `2.5%` 中的较大值；CPU 门槛取全机 `0.5%` 与当前总负载 `4%` 中的较大值；GPU 展示占可见队列时间 `≥ 4%` 且每秒活动 `≥ 1 ms` 的应用。
- **列表与轮盘**：列表进度条长度相对当前列最大单项归一；轮盘按当前列可读总和为 `100%`（悬停查看原值，未占用资源不进入轮盘）。
- **安全操作**：点击应用可「前往」自行处理标签页或文档；「退出…」经二次确认后仅发送正常退出请求，不强制清理系统内存。

### 采样频率与硬件边界
- **刷新策略**：温度每秒采样，内存与资源排行每 2 秒采样；仅菜单栏常驻时跳过进程和 GPU 客户端扫描；展开面板后建立基线并在约 `0.65 秒` 后补采首帧速率；屏幕休眠自动暂停，唤醒恢复。趋势曲线仅在内存中保留最近 1 分钟，不写入磁盘。
- **温度**：通过 AppleSMC 读取 CPU 与 GPU 各自芯片内部代表性温区的均值（菜单栏取整，面板保留一位小数），不可等同于最高单核温度或机身外壳温度。未适配机型或不可读时显示 `—`。
- **内存**：内存压力直接读取内核等级；使用中内存按不可清除匿名页、固定页与压缩器实际占用估算，可用量包含可回收文件缓存（按 `1024³ / 1024²` 换算 GB / MB）。应用内存按最外层 `.app` 合并子进程物理足迹，受压缩、共享与权限限制，榜单合计不等同于退出后必可释放的字节数。
- **CPU 与 GPU**：CPU 以全部逻辑核心合计为 `100%`，对受限系统 PID（如 `WindowServer`）安全回退至 `/bin/ps` 读取累计时间。GPU 利用率来自 `IOAccelerator`，在用系统内存与统一内存重叠，应用排行按 AGX 客户端队列时间增量计算，不可替代逐应用显存统计。

</details>

## 致谢与开源参考

糯米监视器的交互设计与系统底层实现深受以下优秀开源项目启发，在此特别致谢 **[Stats](https://github.com/exelban/stats)** 与 **[Status Trio](https://github.com/lingyired/status-trio)**，以及所有提供参考与实测数据的开源社区作者：

| 开源项目 | 启发与参考部分 |
| --- | --- |
| **[Stats](https://github.com/exelban/stats)** | AppleSMC 读写与风扇调速辅助进程（[`SMC/smc.swift`](https://github.com/exelban/stats/blob/master/SMC/smc.swift)、[`SMC/Helper/main.swift`](https://github.com/exelban/stats/blob/master/SMC/Helper/main.swift)）、内存压力与 RAM 采样（[`Modules/RAM/readers.swift`](https://github.com/exelban/stats/blob/master/Modules/RAM/readers.swift)）以及菜单栏弹窗交互（[`Kit/module/popup.swift`](https://github.com/exelban/stats/blob/master/Kit/module/popup.swift)） |
| **[Status Trio](https://github.com/lingyired/status-trio)** | 电源概览三卡布局、能量流向桑基图与分项遥测交互设计 |
| **[iSMC](https://github.com/dkorunic/iSMC)** | Apple Silicon AppleSMC 温区传感器键位表（[`src/temp.txt`](https://github.com/dkorunic/iSMC/blob/master/src/temp.txt)） |
| **[MacFan](https://github.com/alvinmr/macfan/pull/11)** | M5 Pro 实机风扇 SMC 键位大小写与交还控制核对 |
| **[Ice](https://github.com/jordanbaird/Ice)** | 菜单栏面板窗口与事件监听行为（[`MenuBarSearchPanel.swift`](https://github.com/jordanbaird/Ice/blob/main/Ice/MenuBar/Search/MenuBarSearchPanel.swift)） |
| **[LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern)** | 基于 `SMAppService.mainApp` 的现代登录项管理 |
| **[Hop](https://github.com/antonyshakirov/hop)** & **[macos-keyboardblocker](https://github.com/huseyinaslim/macos-keyboardblocker)** | 键盘清洁模式的 `CGEventTap` 事件拦截与应急解锁思路 |
| **[KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake)** & **[OnlySwitch](https://github.com/jacklandrin/OnlySwitch)** | 基于原生 IOKit `IOPMAssertionCreateWithName` 的防休眠实现 |
| **[metal-smi](https://github.com/adammikulis/metal-smi)** & **[gputaskman](https://github.com/shanselman/gputaskman)** | Apple Silicon GPU 队列时间与活跃度采样思路 |
| **[XNU](https://github.com/apple-oss-distributions/xnu)** | Mach 内核内存计数器定义（[`vm_statistics.h`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h)）与 Apple [AppKit 事件监视指南](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html) |

> 奶油主题中的[糯米小兔原始插画与生成提示词](Artwork/README.md)随仓库开源保留。

## 开发与校验

环境要求：配备 macOS 26 或更新 SDK 的 Xcode（Swift 5.10+），无外部包依赖。

```sh
# 1. 运行全部单元测试
swift test

# 2. 终端打印一次完整硬件与进程采样快照
swift run OatMonitor --sample

# 3. 本地构建并临时签名应用包（输出至 dist/糯米监视器.app，不写入 /Applications）
./build.sh
open "dist/糯米监视器.app"

# 4. 检查登录项注册状态
"dist/糯米监视器.app/Contents/MacOS/OatMonitor" --login-item status
```

专项回归与基准测试：

```sh
# 跨进程风扇崩溃恢复回归（使用临时模拟风扇，不触碰真实硬件，结束后自动卸载）
python3 QA/FanRecovery/check.py

# 菜单栏能耗统计脚本单测
python3 -B -m unittest discover -s QA/Energy -v
```

更多说明请参阅：[贡献指南](CONTRIBUTING.md) · [更新日志](CHANGELOG.md) · [安全说明](SECURITY.md) · [菜单栏常驻能耗实测](docs/菜单栏常驻能耗实测.md)。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
