# 贡献指南 (Contributing)

欢迎为 **糯米监视器（OatMonitor）** 提交 Issue、机型适配数据或 Pull Request。

## 开发环境要求

- **硬件**：Apple Silicon Mac（温度与风扇调速实测机型为 M5 Pro / `Mac17,9`）
- **系统与工具链**：配备 macOS 26 或更新 SDK 的 Xcode（最低运行目标 macOS 14，macOS 26+ 启用原生 Liquid Glass）
- **依赖**：纯原生 SwiftPM 项目，无第三方运行时依赖

## 常用本地命令

```sh
# 运行全部单元测试
swift test

# 在命令行打印当前硬件与进程采样快照（不启动界面）
swift run OatMonitor --sample

# 本地构建并临时签名应用包至 dist/糯米监视器.app
./build.sh
open "dist/糯米监视器.app"

# 检查登录项状态（需从打包后的 .app 运行）
"dist/糯米监视器.app/Contents/MacOS/OatMonitor" --login-item status
```

## 专项回归与基准测试

```sh
# 跨进程风扇助手故障恢复回归（仅在当前会话使用模拟设备，不触碰真实硬件）
python3 QA/FanRecovery/check.py

# 菜单栏能耗统计脚本单测
python3 -B -m unittest discover -s QA/Energy -v
```

## 贡献与安全约定

1. **保持零第三方依赖与离线原则**：不引入网络上报、遥测或重型外部运行时。
2. **守护常驻低能耗**：改动菜单栏刷新路径时，避免在后台常驻状态下触发 SwiftUI 全量重排或多余的进程/电源轮询。
3. **硬件写操作必须可安全回退**：任何涉及 `Sources/FanCore/` 或 `Sources/NuomiFanService/` 的修改，都必须保留机型与转速上下限校验、心跳超时交还和故障恢复逻辑，严禁放开强制停转。
4. **双主题视觉一致**：界面调整需同时检查奶油（浅色）与科技（深色）主题，以及「减少透明度」「增强对比度」下的可读性。
5. **新机型温度/风扇适配**：提交新 Apple Silicon 机型 SMC 键位时，请在 Issue 或 PR 中附带实测机型标识（`sysctl -n hw.model`）与验证方式。
