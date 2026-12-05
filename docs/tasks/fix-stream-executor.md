---
type: fix
status: awaiting-author
weight: full
created: 2026-12-06
baseline: 57e7f58f682e
---

# 真实 App 的连接工作在后台串行队列上执行，不继承主 actor

## 来源

在独立进程加载本次未签名构建的 App 二进制，以临时回环 StartedService 启动 CoreSession，第一次订阅即退出 133。匹配镜像的触发栈是 `parallux.command-stream.lifecycle` → `CoreSession.Stream.init` 的闭包 → `_swift_task_checkIsolatedSwift` → `_dispatch_assert_queue_fail`。这是连接采样修复中引入、尚未发布的 **SIGTRAP**，与 0.1.3 的 **SIGABRT** 不同。Go 单测、Kit 单测与链接 App 都绿，并不证明这个 Swift → Dispatch → Go 边界真的跑通。

环境对拍见上述实测；Swift 官方[迁移指南的 Unmarked Sendable Closures](https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/incrementaladoption/#Unmarked-Sendable-Closures)：未标注的回调会从调用点推断隔离域。保留串行和取消顺序，不改编译器的运行时保护，不把同步连接搬回主线程。

## 范围

- Swift 连接执行域、构建后的回环验收、为远程客户端构造真实可用的 libbox 参数。扩为完整卡，D1–D3 未变：修正执行域后，原样 D1 仍收不到第一份样本。
- 不改 sing-box、gRPC、鉴权语义或用户数据。只在临时服务里发测试动作。

## 观测面

- 子进程退出码、服务端实际订阅次数、每次的行 ID 和精确累加器、服务端实际收到的模式指令数；构建/加载失败不当作测试红。

## 环境假设

- 真机直读锁定的 gomobile 生成物：`LibboxRemoteConnectionOptions.url` 的属性写入走 `setUrl:`，写完从 Go 读回长度仍为 0；桥接 Go 字段的是 `setURL:`。对照测普通字符串字段可正常往返。Go 构造函数据此报缺少 host，临时服务实际收到 0 次订阅。使用 pxbridge 以原始字符串构造同一 libbox 类型，不做运行时选择子调用，不手改生成物。

## 完成定义

- **D1** gate 从独立进程加载本次未签名 App 构建，只连接临时回环服务；订阅能启动、两名消费者独立释放、重新订阅和重新启动各拿到新一代的数据。每代 64 个增量不丢，动作只发送一个合法模式，不安装或运行用户的 App。
  - 检：test `TestTheBuiltAppCanOpenSampleAndCloseItsCommandStreams`
- **D2** 不改外部契约或降低断言；基线 Go 633、Swift 223，新加一条 App 运行时检查。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-stream-executor.md`
- **D3** 签名版连本地扩展后，面板、概览与连接表在断开、重连时正常。
  - 检：author

## 设计

生命周期队列仍负责串行 connect / disconnect。连接闭包显式 `@Sendable`，只捕获可跨线程传递的句柄，不继承创建处的 `MainActor`；界面结果仍交回主 actor。远程参数改由 `CommandTarget` 的两个入口共用同一个 Go 构造函数，不依赖会丢掉 URL 的属性赋值。

验收走编译后的 App 和框架，而非重写一份客户端：Swift 在独立进程中使用真实 `CoreSession`，另一端是只监听回环的临时服务。这样 Swift 运行时的隔离断言、gomobile 字段值与真实订阅行为都可被同一项检查观察。

## 验证命令

```sh
scripts/test-app-session.sh
keel verify-red docs/tasks/fix-stream-executor.md
keel gate --record docs/tasks/fix-stream-executor.md
```

## 证据

RED(session): 3e457ff -run ^TestTheBuiltAppCanOpenSampleAndCloseItsCommandStreams$  # D1

RED 用旧的生产实现，不替换被测 App 或复制 CoreSession 到测试里。先单独检查能加载二进制，随后 Go 测试观察 Swift 子进程退出码和另一端实际收到的订阅与动作。

运行时检查：冻结的子进程因 SIGTRAP 失败。单修执行域后，服务端收到 0 次订阅；将远程参数在 Go 中构造后，实际 App 的三代订阅均收到完整的 64 个增量，合法模式下发一次，无非法下发。未使用已安装的 App 或隧道。
GATE: 3e457ff525c6+dirty ok tree:470785d2a7a7 build=0 vet=0 test=0[633p/0f] fmt=0 swift-test=0[223p/0f] apple-build=0[1p/0f] server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)

## 交接

- 做了什么：以 `@Sendable` 明确后台连接块的执行域；远程 URL 和凭据在同一个 Go 结构中构造，所有调用方共用。apple-build 现在还验证实际 App 代码、Go 框架及临时服务能一起工作。
- 卡在哪：D3 需签名版连接本机扩展；仅在隔离进程中运行了构建的 App 模块。
- 下一步：作者在方便时用签名版连接、重载、断开并重连。
