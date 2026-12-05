---
type: fix
status: doing
weight: full
created: 2026-12-05
baseline: dff6206c1a89
---

# 连接流按可见窗口订阅，按界面采样，不按每批增量重读整表

## 来源

0.1.3 的 12-05 CPU 资源报告：180 秒内用掉 90 秒 CPU，系统未杀进程。与发行版 arm64 dSYM 的 UUID 对上；30 个样本中 28 个经过 `CoreSession.Handler.write`，热栈是主线程 `receive(connectionEvents:)` → `row` → gomobile 属性读取。每批新建、更新、关闭事件都合并、排序并复制全部历史，甚至转换随后丢弃的已关闭行。窗口被遮挡也不一定触发 SwiftUI `onDisappear`。

11-30 的另一份报告是同版主进程的 SIGABRT；符号化只到 `runtime.raise_trampoline` 和 `runtime.asmcgocall`，没有 Go panic 正文或原始调用栈。不能据此把这两份报告归为同一故障，也不是此前已修的 XPC 栈。

## 范围

- 连接订阅、Go/Swift 的界面快照、流的退订与重连、主窗口和弹出面板的可见性。日志页也使用同一个可见性判据。
- 不改 sing-box、gRPC、XPC、线路选择、远程控制协议、采样间隔或历史条数；不动运行中的 App。

## 观测面

- 数实际应用的事件批数、实际投影整表的次数和返回的行。空快照必须清空旧界面，无更新必须不投影；混合活跃与已关闭行，不能提前截断活跃行。
- 两个消费者各自经历挂载、卸载与遮挡，核对每次取得/释放，而不靠「主窗口失焦」猜测可见性。

## 环境假设

- 对拍锁定版本 `sing-box/daemon/started_service.go:SubscribeConnections` 与 `experimental/libbox/command_client.go:handleConnectionsStream`：一条流在一个 goroutine 上有序交付；除一秒的流量更新外，新建/关闭可立即推送。可合并的是**界面采样**，不是输入增量。
- 沿用 SFM / sing-box 的 `libbox.Connections.ApplyEvents`、过期与日期排序语义，不另写 reducer；gomobile 能绑定包间指针和 `[]byte`，不能绑定结构体切片。AppKit 的 `NSWindow.occlusionState` 已用于流向图。

## 完成定义

- **D1** 两次采样间的增量全数有序应用，至多一次整表投影；无新数据不重复发布，reset 后能发布有效的空数组。
  - 检：test `TestConnectionFeedSamplesBurstsWithoutDroppingDeltas`
- **D2** 一次跨桥传所有活跃行与按原顺序至多 500 条已关闭行；保留目的地、进程名、出口链、规则、毫秒日期、精确流量与速率。
  - 检：test `TestConnectionFeedKeepsActiveRowsPastTheClosedLimit`
  - 检：test `theConnectionSnapshotDecodesDatesAndExactCounters`
- **D3** 一页只有挂载且窗口可见时才占用订阅，多页独立、重复与晚到的可见性变化不多留一份订阅。旧流的数据与延迟重连不能作用于新流。
  - 检：property `connectionDemandBalancesAcrossVisibilityAndMountChanges`
  - 检：author 主窗口与面板同时开、遮挡或关闭、再打开；断开与重连后没有旧数据回灌。
- **D4** 本地与远程目标仍使用同一个订阅；连接表、概览和面板正常更新；繁忙流量下再次观察活动监视器与 CPU 报告。
  - 检：author
- **D5** gate 全绿，只新增测试，不放宽既有断言。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-connection-feed.md`

## 设计

每条订阅拥有一个 libbox store。接收端直接应用增量提供背压；采样端在后台按已有的一秒节拍取脏快照。过滤、行转换都留在 Go，一次传一份纯值到 Swift，不往主线程排队 Go 句柄。可见性与流身份分别负责何时订阅和谁可以更新 UI。不能用丢弃旧增量的缓冲，也不能仅仅把逐属性跨桥搬到另一条线程。

## 验证命令

```sh
keel verify-red docs/tasks/fix-connection-feed.md
keel gate --record docs/tasks/fix-connection-feed.md
```

## 证据

基线：Go 628、Swift 217；App 与扩展编译通过。

## 交接

- 已定位 CPU 热栈；保留 11-30 触发原因未定的判断。
