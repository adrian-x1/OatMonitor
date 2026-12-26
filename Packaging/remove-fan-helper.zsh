#!/bin/zsh
# 移除风扇调速与电源模式切换共用的本地助手，不更改当前电源模式。
set -eu
label=local.nuomi.OatMonitor.FanService
job="/Library/LaunchDaemons/$label.plist"
worker="/Library/PrivilegedHelperTools/$label"
marker="/private/var/run/$label.active"
if [[ ! -e "$job" && ! -e "$worker" ]]; then
    print '未安装糯米风扇助手。'
    exit 0
fi
if [[ -e "$marker" ]] || /usr/bin/pgrep -x OatMonitor >/dev/null; then
    print '请先切到系统模式，确认交还成功并退出糯米监视器。'
    exit 1
fi
if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
    /usr/bin/sudo /bin/launchctl bootout "system/$label"
fi
if [[ -e "$marker" ]]; then
    print '风扇尚未交还，保留助手并恢复服务。'
    /usr/bin/sudo /bin/launchctl bootstrap system "$job"
    exit 1
fi
/usr/bin/sudo /bin/rm -f "$job" "$worker"
print '已移除糯米风扇助手。'
