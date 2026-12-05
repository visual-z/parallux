---
type: fix
status: doing
weight: light
created: 2026-12-06
baseline: 57e7f58f682e
---

# 真实 App 的连接工作在后台串行队列上执行，不继承主 actor

## 问题

在独立进程加载本次未签名构建的 App 二进制，以临时回环 StartedService 启动 CoreSession，第一次订阅即退出 133。匹配镜像的触发栈是 `parallux.command-stream.lifecycle` → `CoreSession.Stream.init` 的闭包 → `_swift_task_checkIsolatedSwift` → `_dispatch_assert_queue_fail`。这是连接采样修复中引入、尚未发布的 **SIGTRAP**，与 0.1.3 的 **SIGABRT** 不同。Go 单测、Kit 单测与链接 App 都绿，并不证明这个 Swift → Dispatch → Go 边界真的跑通。

环境对拍见上述实测；Swift 官方[迁移指南的 Unmarked Sendable Closures](https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/incrementaladoption/#Unmarked-Sendable-Closures)：未标注的回调会从调用点推断隔离域。保留串行和取消顺序，不改编译器的运行时保护，不把同步连接搬回主线程。

## 完成定义

- **D1** gate 从独立进程加载本次未签名 App 构建，只连接临时回环服务；订阅能启动、两名消费者独立释放、重新订阅和重新启动各拿到新一代的数据。每代 64 个增量不丢，动作只发送一个合法模式，不安装或运行用户的 App。
  - 检：test `TestTheBuiltAppCanOpenSampleAndCloseItsCommandStreams`
- **D2** 不改外部契约或降低断言；基线 Go 633、Swift 223，新加一条 App 运行时检查。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-stream-executor.md`
- **D3** 签名版连本地扩展后，面板、概览与连接表在断开、重连时正常。
  - 检：author

## 证据

RED 用旧的生产实现，不替换被测 App 或复制 CoreSession 到测试里。先单独检查能加载二进制，随后 Go 测试观察 Swift 子进程退出码和另一端实际收到的订阅与动作。

## 交接

- 做了什么：以实际构建冻结端到端检查。
- 卡在哪：待修正执行域。
- 下一步：重跑同一条工作流和全 gate。
