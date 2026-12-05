---
type: fix
status: awaiting-author
weight: full
created: 2026-12-05
baseline: aec4046
---

# 扩展的归档在设置里可读，主进程的 Go 栈可在现有安装上取证

## 来源

复核 0.1.3 的 SIGABRT 时发现两条独立的取证缺口。主进程的系统报告只解到 Go 的 raise trampoline，GUI 启动时标准错误没有保存在 App 报告里。另一个进程（网络扩展）的 libbox 会归档 Go 日志，但辅助服务只列普通文件；在真正的归档布局上会显示为空。这不证明扩展当日也崩过。

## 范围

- `CrashReportCatalog`、它的回归测试；供维护者按需使用的主进程取证命令和手测说明。
- 不改 root 服务授权、XPC 接口、归档格式、列表与读取上限。不给 App 加常驻进程、遥测或上传，不主动退出正在运行的 App。

## 观测面

- 用包含 `go.log`、配置快照与不完整报告的临时目录核对名字、修改时间、大小、截断和内容；不读取本机 root 私有目录。
- 诊断过滤器的输出只来自解析过的整数；用混入自由文本的多 goroutine 输入和超长行检查无泄漏与边界。无有效栈时不能宣称已定位。

## 环境假设

- 对拍锁定的 `sing-box/experimental/libbox/log.go:archiveCrashReport` 与 `report.go:nextAvailableReportPath`：`crash_reports/<时间戳或带后缀的名称>/go.log`，同级可能有配置快照。旧平铺 `.log` 仍支持。
- 对拍本机 Go：锁定 OS 线程的临时程序发生未捕获 panic 时，`GOTRACEBACK=system` 给出 `[running, locked to thread]` 及带 `pc=` 的物理帧，即使库调用过 `SetTraceback("all")`。Go 运行时在 c-archive 模式下会将致命错误转成 abort。

## 完成定义

- **D1** 设置列表包含有普通 `go.log` 的归档和旧平铺日志，以实际日志的时间和大小展示，叶子截断与旧报告相同；缺少日志的归档、符号链接和配置快照不能当日志打开。
  - 检：test `anArchivedGoLogListsAndReadsLikeALegacyReport`
- **D2** 主进程诊断默认不开，现有进程不退出也不另开一份；主动诊断时只输出首个运行中 goroutine 的物理 PC，不输出 panic 文本、路径、配置或参数；保留 App 退出状态。
  - 检：test `TestTraceKeepsOnlyPCsFromTheFirstRunningGoroutine`
  - 检：test `TestTraceIsBoundedAndIgnoresOrdinaryStderr`
  - 检：cmd `bash -n scripts/trace-app-crash.sh`
- **D3** 签名版有真实扩展归档时，设置 › 内核 › 辅助服务可打开；主进程再出现 Go abort 时，使用同次运行的 PC 和匹配 UUID 的 dSYM 判定触发点。
  - 检：author
- **D4** gate 全绿，不弱化旧测试。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-go-crash-evidence.md`

## 设计

保留单个不含路径分隔符的报告名，helper 仅在该目录内打开固定叶子 `go.log`。主进程诊断遵循 Go 官方 [crashmonitor](https://go.googlesource.com/telemetry/+/master/internal/crashmonitor/monitor.go) 的隐私原则，只取程序计数器；地址用本次 `.ips` 的加载基址符号化。不保存原始 stderr，不把这次没有证据的 abort 猜成某个竞态。

## 验证命令

```sh
keel verify-red docs/tasks/fix-go-crash-evidence.md
keel gate --record docs/tasks/fix-go-crash-evidence.md
```

## 证据

RED(swift): b2be141 anArchivedGoLogListsAndReadsLikeALegacyReport  # D1
RED: b2be141 -run ^TestTrace ./tools/crashframes  # D2

基线：Go 631、Swift 219。隔离子进程实测：正常退出得到 0 个地址，未捕获 panic（退出 2）得到 4 个地址，均为十六进制 PC，无其他输出。已在运行的 App 使诊断启动前置检查返回 2，不走启动路径。`shellcheck scripts/trace-app-crash.sh` 与 `bash -n scripts/trace-app-crash.sh` 均退出 0。
GATE: b2be14143342+dirty ok tree:c8da0108e3e8 build=0 vet=0 test=0[633p/0f] fmt=0 swift-test=0[220p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-05)

## 交接

- 做了什么：支持真实归档与旧平铺日志；不跟随链接、不打开配置快照，列表和读取都有上限。现有安装可选用只输出物理 PC 的诊断脚本。
- 卡在哪：11-30 的主进程 abort 没有原始 Go 栈，不认定触发点；这次未进入 root 私有归档或重启用户 App。
- 下一步：按 D3 做签名版验收；需排查复发时，见 `docs/MANUAL-TEST.md` 的取证步骤。
