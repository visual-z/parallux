---
type: fix
status: doing
weight: full
created: 2026-12-05
baseline: 8b65758e0a76 (gate: test 625p/0f, swift-test 184p/0f)
---

# 刷新订阅后，路由页与运行中的内核都换成新配置，覆写与选中的节点按名称保留

## 来源

2026-12-05 作者：「每次刷新配置的时候，路由那边不会自动更新为新的订阅配置，还是会显示旧的」，并要求看竞品怎么替换配置、处理「选中的节点消失」「新配置里多了同名节点」。

取证：`ProfileService.update` 只把新内容写回 `ProfileStore`；`RoutingView` 的 `.task(id:)` 只以 `selectedID` 为键，路由页不会重新 `load`；`AppModel.runningContent` 仍是旧内容，连接中的内核不会被热重载。`perf-routing-relayout` 的环境假设「更新订阅都会重新调用 load」从未成立，这是 `feat-profiles` 起就有的缺陷。

竞品行为（2026-12-05 读官方文档与源码）：

- **Surge**（官方手册 `Manual Selection Group`）：「The selection is persisted per profile. If no selection has been made yet, or the previously selected policy is no longer a member of the group, the first member is used.」选择按配置保存；成员消失就回落到第一个。
- **mihomo**（GPL-3.0，`adapter/outboundgroup/selector.go`）：`profile.store-selected` 把 API 选择按组名存进 `cache.db`，重载时 `ForceSet` 恢复；`selectedProxy` 找不到该名字就回落到 `proxies[0]`；API 的 `Set` 对不存在的名字报错。选择以名字为身份，同名的新节点会被选中。
- **Clash Verge Rev**（GPL-3.0，`crates/clash-verge-profile/src/selected_nodes.rs`）：每个配置存 `{group, now}`；重载后拿新快照对账——组或成员暂时为空时保留等待；只有「上一次快照就确认这个成员不存在」才删除并回落到当前可用节点；非 select 组不强行指定；`unsettled_selections` 反复重试到内核真的切过去。`listener` 等提供的组在重载瞬间可能不完整，所以不能凭第一次空快照就判死。
- **sing-box 1.14.4**（本项目 fork，`protocol/group/selector.go`、`daemon/started_service.go`）：`StartOrReloadService` 关闭旧实例、建新实例，不是原地改写；选择只在配置了 `experimental.cache_file` 且 `store_selected` 时经 `LoadSelected` 恢复，并且仍要求 tag 还在组里，否则用 `default` / 第一个。组内重复 tag 在 `NewSelector` 直接被拒绝。

## 范围

- **独占：** `apple/ParalluxKit/Sources/ParalluxKit/Routing/`（规则身份、覆盖层对账）、新增 `apple/ParalluxKit/Sources/ParalluxKit/Session/` 下的分组选择对账（纯值）、`apple/Parallux/Routing/`、`apple/Parallux/Profiles/ProfileService.swift`、`apple/Parallux/AppModel.swift`、`apple/Parallux/Session/CoreSession.swift`；对应测试 `apple/ParalluxKit/Tests/ParalluxKitTests/RoutingTests.swift` 与新增测试文件。
- **不碰：** Go 内核与 `core/`；sing-box fork；配置 JSON 格式；`ProfileStore` 的 `index.json` 格式；`RouteMap` / `ExitChain` 的既有行为；路由页外观布局（只加一条失效提示）。

## 不变量

- **INV-18：** 覆盖层以「动作 + 规范化匹配条件 + 同条件中的第 n 条」为身份；配置重排、插入或出现重复条件后，覆盖仍只落到身份相同的那一条规则，规则消失则整条覆盖删除。检查：新测试与 property。
- **INV-19：** 分组选择以「配置 id + 组 tag + 成员 tag」为身份；成员或组消失时删除该条选择，绝不把选择迁移到另一个 tag 上。检查：test `groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups`。

登记到 `docs/INVARIANTS.md`。

## 观测面

- 纯 Swift 返回值：`RouteOverrides.apply` 改写后的 JSON、`RouteOverrides.reconcile` 的保留/清除/删除结果、`GroupSelections.plan` 的保留/激活/删除结果。
- App 内：`ProfileService.contentGeneration` 在内容变化后增加；路由页的 load 键包含它；`AppModel` 观察到它后比较 `runningContent` 并热重载。
- GREEN 可能被截断：只断言「覆写还在」而没断言改到哪一条；只测顺序未变；选择对账只测节点存在。挡住：逐条断言目标规则索引与其余规则不变、插入/重排/重复条件、节点/组消失、同名新节点、空快照。

## 环境假设

- **sing-box 重载会重建实例，选择会回到 `default`/第一个。** 对拍：读本仓库钉住的 fork `v0.0.0-20261118143423-78a56380d097` 的 `daemon/started_service.go:250`（`oldInstance.Close()` 后 `newInstance`）与 `protocol/group/selector.go:Start`（无 cache 时用 default / tags[0]）。结论成立。
- **命令客户端每次连上新实例会一次性发出完整分组。** 对拍：`apple/Parallux/Session/CoreSession.swift` 的 `writeGroups` 在单个回调里遍历完迭代器；`RoutingView` 一直这么读。结论成立。
- **新配置在写回前已用 `LibboxCheckConfig` 校验；组内重复 tag 会被内核拒绝。** 对拍：`ProfileService.validate` 与 fork `selector.go:NewSelector` 的 `duplicate tag` 检查。因此「同名节点」只可能是不同组里的同名成员，或同 tag 的新服务器；选择按 tag 恢复是安全的。
- 旧 `RouteOverrides` 的 UserDefaults 数据必须还能解码。新字段全部可选，缺失时按旧语义在首次对账时迁移。

## 完成定义（动工前冻结；实现中不得放宽）

- **D1** 订阅重排或插入规则后，覆盖仍改到条件相同的那一条；新索引写回覆盖层，其余规则不变。
  - 检：test `overridesFollowTheirRuleWhenTheSubscriptionReordersRules`
- **D2** 新配置里出现两条条件完全相同的规则时，原覆盖按「同条件中的第几条」落到同一条，不会落到另一条；重复条目被合并。
  - 检：test `duplicateIdenticalRulesKeepTheirOwnOverride`
- **D3** 规则消失时覆盖被删除；目标出站消失时只清掉「改走」，保留用户名称；两种情况都不改写任何规则。
  - 检：test `overridesAreDroppedOnlyWhenTheirRuleOrTargetIsGone`
- **D4** 逻辑规则、无匹配字段的规则不再共用空指纹；覆盖一条不会改到另一条。
  - 检：test `logicalRulesAndEmptyFingerprintsDoNotShareOverrides`
- **D5** 旧格式覆盖（只有 `ruleIndex` + `fingerprint`）在规则移位后仍能按唯一条件迁移到新身份，并写回 `identity`。
  - 检：test `legacyOverridesMigrateToTheNewRuleIdentity`
- **D6** 分组选择按组 tag + 成员 tag 恢复：成员还在就重新选中；成员或组消失就从记忆里删除且不选中任何节点；新配置里出现同名成员时选中它；自动组不被强行指定。
  - 检：test `groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups`
- **D7** 刷新订阅（手动或自动）后：路由页显示新规则；连接中的内核热重载为新配置；已选的节点在新分组出现后恢复；都不需要断开重连。
  - 检：author 在路由页点「更新」，同时观察规则数、覆写标记与分组里的选中节点
- **D8** 计数：测试数只因本卡新增的测试而增加（基线 test 625、swift-test 184）。
  - 检：cmd `keel gate`
- **D9** 不弱化既有测试。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-profile-refresh-routing.md`

## 设计

- **内容版本号。** `ProfileService` 增加单调递增的 `contentGeneration`，`update` / `save` 成功后加一。路由页的 `.task(id:)` 用「配置 id + generation」；不再依赖「更新订阅会重新 load」这个从未成立的假设。
- **运行中的内容也换。** `AppModel` 用现有的 `withObservationTracking` 模式观察 generation；若选中的配置内容与 `runningContent` 不同，先对账覆盖层，再 `tunnel.reload` 热重载（sing-box 原生能力），不重连。诊断页的探针配置不替换。
- **规则身份。** 覆盖层原来以「序号 + 条件文本」为身份：规则移位就丢，逻辑规则的条件文本是空串，两条逻辑规则会串。改为 `identity = action + 规范化后的匹配条件 JSON`（去 `outbound`，保留逻辑规则的 `type`/`mode`/子规则），外加同身份中的序号 `occurrence`。解析时新配置里同身份唯一就按身份落；多条同身份时优先原序号，其次 occurrence。旧格式在首次对账时按原序号或唯一条件迁移。
- **对账而不是只判 stale。** `RouteOverrides.reconcile` 返回保留（已规范化）、删除（规则没了）、清目标（出站没了、名称保留）三份；App 把它写回 `RouteOverrideStore`，路由页给一行失效提示。`apply` 与 `names` / `reroutedIndices` 用同一个解析器，避免三处各自判断。旧格式里指纹为空（逻辑规则、`ip_is_private`、MATCH）的覆盖无法安全判断是哪一条，直接删除而不是猜。
- **选择持久化。** 新增按配置保存的 `GroupSelections`（组 tag → 成员 tag）。用户选择时记录；App 观察 `CoreSession.groupsSerial`，每来一次**来自新内核的分组快照**就对账并重放选择（连接、热重载、网络重连，以及启动时已在运行的隧道都覆盖）。只有**非空**快照才进入对账——空快照（未启动、代理 off 的 `DirectProfile`、两个重载紧挨着）不更新记忆，也不激活，避免把临时状态当成节点消失；非空快照里组不存在或成员不在就删除，组存在但成员列表为空则保留、不激活。`groupsSerial` 在每个基础订阅上递增，旧连接迟到的分组带旧序号且被忽略；只有组和成员都在才选。
- **为什么不用 `experimental.cache_file` + `store_selected`。** 它把选择写进扩展沙箱里的缓存文件，按配置 id 而不是按我们的配置模型；路由页仍需要自己的对账与「改走」层；而且 reload 时检查配置会与新实例争同一缓存文件（sing-box #406）。在我们已有的 command client 上做对账更小、更可控。
- **否决：** 每次分组更新都重放选择（会与远程控制/自动组打架，只在自家 reload/connect 后做）；按节点显示名模糊匹配（同名不同 tag 会选错，竞品也都按名字/tag 精确匹配）；删除后保留悬空选择（每次重载都要再判一次，且用户看不到）。
- 竞品选择「按名字」是有意的：Surge 手册、mihomo `selectedProxy`、sing-box `LoadSelected` 都以组内名字/tag 存在为前提。选择以 **组 tag + 成员 tag** 为身份：新配置里同名同 tag 的服务器会被选中；只有显示名相同、tag 变了的是另一个节点，选择回落默认，不猜。
- **否决：按显示名模糊匹配。** 同名不同 tag 会选错；Surge/mihomo/sing-box 都按组内名字精确匹配。

## 验证命令

```bash
scripts/swift-test.sh /tmp/profile-refresh.xml 'overridesFollowTheirRuleWhenTheSubscriptionReordersRules|duplicateIdenticalRulesKeepTheirOwnOverride|overridesAreDroppedOnlyWhenTheirRuleOrTargetIsGone|logicalRulesAndEmptyFingerprintsDoNotShareOverrides|legacyOverridesMigrateToTheNewRuleIdentity|groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups'
keel verify-red docs/tasks/fix-profile-refresh-routing.md
keel gate --record docs/tasks/fix-profile-refresh-routing.md
```

## 证据

RED(swift): 9aa1b0d overridesFollowTheirRuleWhenTheSubscriptionReordersRules  # D1
RED(swift): 9aa1b0d duplicateIdenticalRulesKeepTheirOwnOverride  # D2
RED(swift): 9aa1b0d overridesAreDroppedOnlyWhenTheirRuleOrTargetIsGone  # D3
RED(swift): 9aa1b0d logicalRulesAndEmptyFingerprintsDoNotShareOverrides  # D4
RED(swift): 9aa1b0d legacyOverridesMigrateToTheNewRuleIdentity  # D5
RED(swift): 9aa1b0d groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups  # D6

- RED 时的失败原文（代表，全部六条见 `keel verify-red` 回执）：D1 `Expectation failed: result.applied == [4]`；D3 `Expectation failed: kept.clearedTargets.map(\.name) == ["视频"]`；D5 `Expectation failed: reconciled.dropped.isEmpty`；D6 `Expectation failed: plan.activations == [...]`。
- 竞品依据是官方手册与源码行为，不是拷贝：Surge 手册原文、mihomo `selector.go` 的 `ForceSet`/`selectedProxy`、Clash Verge Rev 的 `selected_nodes.rs` 对账规则、sing-box fork 的 `StartOrReloadService` 与 `selector.go`。
GATE: 5ab6cd07bfb1+dirty ok tree:d165ecdbae16 build=0 vet=0 test=0[625p/0f] fmt=0 swift-test=0[190p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-05)
GATE: 4057c0fcfd65+dirty ok tree:f82808ad2d1f build=0 vet=0 test=0[625p/0f] fmt=0 swift-test=0[190p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)
GATE: d903cdfa0a32+dirty ok tree:ca8cf0bf8628 build=0 vet=0 test=0[625p/0f] fmt=0 swift-test=0[190p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)
GATE: 62f83cb0c4e6+dirty ok tree:c5cfaa22e8ff build=0 vet=0 test=0[625p/0f] fmt=0 swift-test=0[190p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)

## 修订

（完成定义无改动。）

## 交接

- 做了什么：配置内容版本号与路由页重新载入；连接中的内核热重载；覆盖层按「动作 + 规范化条件 + 同条件序号」对账并迁移旧数据；分组选择按配置保存、在新内核的分组快照后恢复；失效覆写在路由页提示。
- 卡在哪：D7 作者手测（签名构建上刷新订阅，看规则数、覆写标记与选中节点）。
- 下一步：作者确认后把状态改为 done。
