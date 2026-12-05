#!/usr/bin/env bash
# Launch the installed GUI once with a private Go traceback filter. Do not
# attach to the user's tunnel, restart an app, or tee unfiltered stderr to disk.
set -euo pipefail
cd "$(dirname "$0")/.."
exe=/Applications/Parallux.app/Contents/MacOS/Parallux
[[ -x "$exe" ]] || { echo '未找到 /Applications/Parallux.app' >&2; exit 2; }
check_stopped() {
  if /usr/bin/pgrep -u "$(id -u)" -x Parallux >/dev/null; then
    echo 'Parallux 正在运行，未启动诊断。方便时正常退出 App 后再试。' >&2
    exit 2
  else
    [[ $? == 1 ]] || { echo '无法确认 App 是否已退出' >&2; exit 2; }
  fi
}
check_stopped
mkdir -p .build/bin
go build -o .build/bin/crashframes ./tools/crashframes
check_stopped
echo '此运行只输出 Go 崩溃帧地址；保留同次的系统 .ips 以供符号化。' >&2
# Send only stderr into the pipe. The filter drains it even after its cap;
# pipefail preserves a nonzero application exit when the filter succeeds.
GOTRACEBACK=system "$exe" 2>&1 >/dev/null | .build/bin/crashframes
