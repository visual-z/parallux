---
type: fix
status: awaiting-author
weight: full
created: 2026-12-06
baseline: 5ccfb79b7da7
---

# 一次性命令结束时释放自己的连接，不等整个 App 退出

## 来源

回环验证远程订阅时发现，读弃用提示、单次控制命令与诊断工具都另开客户端，调用点没有关闭它。此路径以前被空 URL 挡住；打通远程订阅后，必须检查每个动作完成后的真实套接字，而不是仅看返回值。本项不是 11-30 的崩溃归因。

## 范围

- App 一次性命令以及 STUN、网络质量、逐线路测速。连接一律归发起该操作的调用方；不改基础订阅、端点页长期持有的客户端、命令协议、计时及结果单位。
- 只连接临时回环夹具，不访问真实测速或 STUN 服务，不改依赖。

## 观测面

- 对端数 gRPC 连接的开始与结束。探针拿到各项结果后在最后一个检查 RPC 等候服务端计数；进程退出、服务端被关闭导致的连接消失不能算通过。

## 环境假设

- 锁定的 libbox 源码：`NewStandaloneCommandClient` 设 `standalone: true`，`NewStandaloneRemoteCommandClient` 没有设置；单次及异步方法的自动关闭依赖这个字段，远程不能假设自动关闭。正常/失败的读取以及流式工具终态均需对拍实际 App。

## 完成定义

- **D1** 真实 App 模块在回环服务上读到弃用提示、收到失败的单次操作、拿到 STUN 结果、处理网络质量错误、按原单位收到测速结果。五次动作结束而进程仍运行时，服务端除检查调用外没有打开的传输连接。
  - 检：test `TestCommandTransportsCloseBeforeTheBuiltAppExits`
- **D2** 使用原测试门禁与断言，基线 Go 633、Swift 223、App 1，仅增加一项 App 验收。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-command-lifetime.md`
- **D3** 签名版在真实目标上控制和运行诊断，显示结果、错误并能再次操作。
  - 检：author

## 设计

遵循 [grpc-go 的客户端示例](https://grpc.io/docs/languages/go/basics/#client)：打开连接的一方负责关闭，不依赖 GC。一次性动作的作用域包括异步操作的终态，不能在 `start…` 返回流句柄时就断开。长期订阅仍有独立的所有者。

## 验证命令

```sh
scripts/test-app-session.sh -run '^TestCommandTransportsCloseBeforeTheBuiltAppExits$'
keel verify-red docs/tasks/fix-command-lifetime.md
keel gate --record docs/tasks/fix-command-lifetime.md
```

## 证据

RED(session): 2069cf4 -run ^TestCommandTransportsCloseBeforeTheBuiltAppExits$  # D1

冻结版本在五个动作后由服务端返回 `5 completed command transports still open`。RED 使用同一测试运行冻结的生产代码，按传输连接而非 RPC 个数判断。

改后在同一检查 RPC 处五个操作均已到达终态，只剩检查调用本身的一条连接，即已完成操作残留 0 条。检查先于 App 子进程退出，未连接真实诊断目标。
GATE: 2069cf4b2713+dirty ok tree:dffb73aa16e9 build=0 vet=0 test=0[633p/0f] fmt=0 swift-test=0[223p/0f] apple-build=0[2p/0f] server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)

## 交接

- 做了什么：一次性同步调用退出作用域即断连；普通与逐线路测速共用同一测量实现，流在第一次终态回调或启动错误时归还连接。
- 卡在哪：没有改动本机已安装的 App 或隧道，D3 仍需签名版与真实目标。
- 下一步：按 D3 复验控制命令与诊断工具，核对结果与再次操作。
