# 糯米监视器

面向 Apple 芯片 Mac 的本地资源监视器，使用 SwiftUI、AppKit、Mach 和 IOKit。已在 M5 Pro 的 24 GB 机型上运行。无第三方运行时或网络服务。

## 使用

打开 [糯米监视器.app](dist/糯米监视器.app)。点顶部的 **列表 / 轮盘** 切换视图，点右上角 **科技 / 奶油** 切换主题。偏好只保存在当前用户下。点暂停可以冻结榜单，图钉可置顶。

- 先看压力等级。正常时即使占用率高，也可以让系统管理缓存。详见 [Apple 关于内存压力的说明](https://support.apple.com/zh-cn/guide/activity-monitor/actmntr1004/mac)。
- 点主界面任一应用查看建议。选「前往」可自行检查标签页、文档和任务。「退出…」经确认后只发送正常退出请求。应用可能拒绝退出或提示保存。不能强制清理系统内存。
- 最多显示五个大户。内存门槛取 512 MB 和总容量 2.5% 中的较大值。CPU 门槛取全机 0.5 个百分点和当前总负载 4% 中的较大值。GPU 展示占可见队列时间至少 4% 且每秒至少有 1 毫秒活动的应用。小项合为其他占用。
- 列表的条长相对该列最大单项。轮盘以该列总和为 100%，悬停可看原值。内存轮盘按可读足迹合计归一，CPU 轮盘按忙碌时间分摊。未占用的资源不进入轮盘。

## 数据边界

- 内存压力直接读取内核等级。使用中的内存按不可清除的匿名页、固定页和压缩器实际占用估算，可用量含可回收的文件缓存。GB、MB 分别按 1024 的三次方和二次方字节计算。采样思路参考 [Stats](https://github.com/exelban/stats/blob/master/Modules/RAM/readers.swift) 和 [XNU 的计数器定义](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h)。
- 应用内存使用可读进程的物理足迹，按最外层 .app 合并辅助进程。压缩、共享、退出的进程和读取限制会带来差异。榜单总量与系统已用量不同，无法据此保证退出后可释放的字节数。
- CPU 以所有逻辑核心合计为 100%。原生计数器不可读时，仅针对受限 PID 调用 /bin/ps 读取累计 CPU 时间与启动时间。总量和进程采样时点略有不同。第一帧需要建立基线。
- GPU 驱动报告的在用系统内存与统一内存重叠，无法用减法得到 CPU 独占内存。整机利用率来自 IOAccelerator。应用排行按 AGX 客户端的队列时间增量计算，可能有等待或重叠，无法替代逐应用显存统计。借鉴 [metal-smi](https://github.com/adammikulis/metal-smi) 和 [gputaskman](https://github.com/shanselman/gputaskman) 的采样思路。驱动字段今后可能变化，不可用时显示缺失。
- 正常每 5 秒采样，低电量模式每 10 秒。隐藏或窗口完全被遮盖时根据系统可见性通知暂停。恢复时先重新建立基线。仅保留最近一分钟的趋势，不向磁盘写入进程历史或采样日志。关闭主窗口即退出。

## 开发与校验

在已配有 Xcode 的 Mac 上执行以下命令。构建脚本会在项目 dist 里生成本地临时签名的应用，不写入“应用程序”目录。

~~~sh
swift test
swift run OatMonitor --sample
./build.sh
open "dist/糯米监视器.app"
~~~

[小兔插画与生成提示词](Artwork/README.md) 随源码保留。科技主题的芯片、刻度和图表由代码静态绘制。
