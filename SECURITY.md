# 安全说明 (Security Policy)

## 安全模型与权限边界

糯米监视器（OatMonitor）是完全本地运行的 macOS 原生应用，不连接任何外部网络服务，也不采集或上传用户隐私数据。应用在按需使用特定功能时会请求以下系统权限：

1. **特权本地助手（风扇调速与电源模式切换）**
   - 仅在首次选择「最大 / 手动」风扇模式或切换电源模式时经管理员授权安装。
   - 助手安装位置：`/Library/PrivilegedHelperTools/local.nuomi.OatMonitor.FanService`
   - 启动配置位置：`/Library/LaunchDaemons/local.nuomi.OatMonitor.FanService.plist`
   - 助手按需启动，无活动会话约 20 秒后退出，并校验调用方的本地用户与二进制签名，禁止其他本地用户调用。
   - 如需彻底移除助手，请先将风扇切回「系统」模式并退出应用，再在项目目录运行：
     ```sh
     /bin/zsh Packaging/remove-fan-helper.zsh
     ```

2. **辅助功能权限（键盘清洁模式）**
   - 仅在用户主动开启「键盘清洁」时通过会话级 `CGEventTap` 临时拦截按键与媒体键，保留鼠标/触控板点击，并支持 `Esc + Shift` 长按 3 秒应急解锁以及休眠/锁屏/退出自动解锁。
   - 不记录、存储或传输任何击键内容。

## 漏洞报告

如果你发现了与特权助手权限校验、IPC 通信、SMC 安全边界或本地提权相关的安全问题，**请勿直接公开提交 Issue**。请通过 GitHub Security Advisories（仓库的 **Security → Advisories → Report a vulnerability**）私密提交，或联系维护者并提供复现步骤与影响范围。
