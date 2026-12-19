---
type: refactor
status: awaiting-author
weight: full
created: 2026-12-20
baseline: d4023ea81024 (gate: test 633p/0f, swift-test 229p/0f, apple-build 2p/0f)
---

# 运行计划、会话和线路只由所属实例更新

## 来源

作者要求统一配置、选线、会话、展示和数据面生命周期，验证后推送并发布。配置页绕过运行时，热重载先写后加载，同名线路的旧实例关闭会清除新统计。

## 范围

- **独占：** apple、core/aggregate、tools/appsession、对应文档与测试。
- **不碰：** 既有断言、协议、持久化格式、签名和资源门槛、multipath 内部实现。

## 观测面

实际构建的 App 连回环服务；同 tag 交错启动关闭直接检查 registry；纯状态测试覆盖重复计划、失败、切换及不完整快照。门禁检查退出码及数量。

## 环境假设

不依赖系统会让旧实例先关闭；用两个真实 aggregate 实例重叠。原始门禁已在本机跑通真实 App 会话与命令释放。签名环境另测。

## 完成定义（动工前冻结；实现中不得放宽）

- **D1** 同名出站替换后，旧实例关闭不影响新实例，TCP 和 UDP 共享失败处理且保留各自计数规则。
  - 检：test `TestClosingOldAggregatePreservesReplacement`
- **D2** 运行计划串行应用，失败不当作成功；统一配置选择、覆盖和拓扑，控制目标隔离，展示不读取密钥。不完整快照可补齐。
  - 检：cmd `keel gate`
- **D3** 保留原有测试及计数，只增加测试。发布前运行 replay 与签名检查。
  - 检：cmd `keel assert-guard --card docs/tasks/refactor-runtime-ownership.md`
- **D4** 实机在本机与远端切换、刷新订阅、插拔网口后核对菜单、概览、路由和线路。
  - 检：author 签名版实机交互确认

## 设计

以单一计划协调运行，不合并系统权限边界；保持 PLAN 20–27 与现有外部契约，版本升级沿用预发布渠道。

## 验证命令

```bash
keel verify-red docs/tasks/refactor-runtime-ownership.md
keel gate --record docs/tasks/refactor-runtime-ownership.md
```

## 证据

RED: 4177628 ./core/aggregate -run TestClosingOldAggregatePreservesReplacement  # D1

`closing the old instance removed the replacement` (exit 1)。
GATE: 4177628821c6+dirty ok tree:c10812da017e build=0 vet=0 test=0[634p/0f] fmt=0 swift-test=0[234p/0f] apple-build=0[2p/0f] server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-20)
GATE: 4177628821c6+dirty ok tree:45bd97d30b7d build=0 vet=0 test=0[634p/0f] fmt=0 swift-test=0[234p/0f] apple-build=0[2p/0f] server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-20)

## 修订

无。

## 交接

- 做了什么：统一配置编译、运行计划、会话目标、选线与统计所有权，增加回环与交错测试。
- 卡在哪：D4 签名版实机交互待确认。
- 下一步：按 docs/RUNTIME.md 在双网口与远程设备上确认。
