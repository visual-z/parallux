# 不变量登记

不变量是比样例测试更强的规约：它对所有输入成立，而不只是对写下来的那几个输入成立。
优先级：**代码断言**（测试构建里常开，已有的每个测试都会顺带检查它）> **property 测试**（固定种子）> **模型检查**（穷举小状态空间）> 样例测试。

`check-docs` 会检查：编号形如 `INV-<n>` 且唯一；「位置」一栏里反引号中的路径存在，或者符号确实出现在某个源文件里。
检查方式写「计划」的行暂不检查位置。

| ID | 不变量（一句话，对所有输入成立） | 检查方式 | 位置 |
|---|---|---|---|
| INV-1 | 配置库的选中项要么为空，要么是库里某个配置的 id | 代码断言（`checkInvariants`，每次修改后）+ property | `anyOperationSequenceKeepsTheSelectionValid` |
| INV-2 | 日志与速率历史的环形缓冲长度不超过容量，并按到达顺序保留最新的条目 | 代码断言 + property | `aRingBufferKeepsTheNewestEntriesInOrder` |
| INV-3 | 流向图里每个节点高度等于流经它的流带宽度之和，左右两侧总高度相等 | 代码断言 + property | `aSankeyLayoutConservesWidth` |
| INV-4 | 选线顺序是全部线路的排列；有健康的非备用线路时，第一条一定是它 | 代码断言 + property | `TestLinkOrderIsAPermutationThatStartsHealthy` |
| INV-5 | 组合后的配置保留用户的每个出站 tag，且没有 detour、成员或 links 指向不存在的 tag；带中继线路时，出站之间的引用（detour、成员、links、bond）不成环 | property | `composingKeepsEveryTagAndNoDanglingDetour`、`composingWithRelaysKeepsEveryTagAndNeverLoops` |
| INV-6 | 路由覆盖只改写对应规则的出站，其余规则不变，且不产生指向不存在出站的规则 | property | `overridesOnlyTouchTheirRulesAndNeverDangle` |
| INV-7 | 带量程的流向图里，节点、中柱与流带都不超出绘图高度，同列相邻节点间距不小于最小间距，中柱上的流带首尾相接且总和等于中柱 | 代码断言 + property | `aFlowLayoutWithCapacityIsProportionalAndNeverOverflows` |
| INV-8 | 流向图的粒子数不超过上限，每个粒子都落在一股现存流带的范围内 | property | `flowParticlesStayBoundedAndInsideTheirBands` |
| INV-9 | 流向图交给 GPU 的每片流带网格面积等于厚度 × 宽度，顶点都在绘图范围内，顶点总数不超过上限 | property | `flowMeshCoversEachBandExactly` |
| INV-10 | 流向图与路线图里已经显示的节点只在闲置超过保留时长后才离开，离开之前相对顺序不变，节点数不超过上限 | property | `flowSlotsKeepTheirPlaceWhileTrafficComesAndGoes` |
| INV-11 | 菜单栏只在连接且代理开关开启时标记代理；运行中的异常保留有效聚合方式和代理标记，关闭聚合后的旧线路告警不污染仅代理状态 | 穷举开关、连接、有效方式和错误组合 | `theIconFollowsTheEffectiveModeAndDisplayedSwitches` |
| INV-12 | 三栏流向图每一栏的节点高度之和相等，每个节点等于流经它的流带之和，每股流带在三处一样厚 | property | `threeColumnFlowConservesWidthEverywhere` |
| INV-13 | 菜单栏开启代理只填入原图包围的空白，异常只减去原有墨色。两者都在错相标志内部表达 | 两种原生比例下比较各组轮廓内外的像素集合 | `turningOnTheProxyFillsOnlyAnEnclosedPartOfTheMark`、`aFaultOnlyRemovesInkFromTheHealthyMark` |
| INV-14 | 目标在局域网时，拨号顺序等于完整选线顺序去掉中继线路（其余线路相对顺序不变）；其他目标的拨号顺序就是完整选线顺序 | property | `TestLocalDialOrderDropsOnlyRelaysAndKeepsTheRest` |
| INV-15 | 概览卡片的分行覆盖每张卡片恰好一次且顺序不变；同一行里的卡片都不窄于最小宽度；只有第一行可以比其余行短 | property | `gridRowsCoverEveryCardOnceAndNeverSqueezeOne` |
| INV-16 | 保存的聚合方式是叠加时，一定选中了一台在列表里的聚合服务器；列表不空时选中的服务器一定在列表里，列表空时没有选中的服务器 | 代码断言（`checkInvariants`，每次修改后）+ property | `anyChoiceSequenceKeepsBondBehindAServer` |
| INV-17 | 代理组选择器的每一行都带着它所指的那个组，且来自同一次组快照；快照为空时全部条目落到节点，行与节点按原顺序拼起来恰好是全部条目 | property | `randomSnapshotsPartitionTheItemsIntoRowsAndNodes` |
| INV-18 | 到扩展的 Mach 服务全 App 只有一条连接：复用直到系统作废，轮询失败后按 250 ms 起、4 s 封顶的窗口退避 | property | `theLinkOpensOneConnectionHoweverManyPollsArrive`、`aFailingExtensionCoolsThePollsDownInsteadOfDialingEveryTick`、`thePollCooldownGrowsAndStopsAtItsCap` |
| INV-19 | 隧道 XPC 连接的配置（接口、处理器）只在 `NSXPCLinkTransport.init` 里、resume 之前设一次；之后任何调用、任何并发都只发消息，连接上的接口始终是 resume 时那一个 | 样例 + 并发压力（8 线程 × 500 次） | `aKeptConnectionKeepsTheInterfaceItWasResumedWithAcrossEveryCall`、`concurrentCallsOverOneKeptConnectionAllGetTheirReply` |
| INV-20 | 对扩展的每个请求恰好结束一次：回复、连接错误、超时、取消四者先到者生效，其余被丢弃；晚到的命令 socket 描述符被关闭；等待时不占协作线程池的线程（libbox 的同步拨号除外） | 样例 + 并发压力（4 × 核数个同时超时） | `aSilentExtensionTimesOutEveryCallTogetherInsteadOfInWaves`、`cancellingACallReturnsAtOnce`、`aCommandSocketHandedOverXPCCarriesBytes` |
| INV-21 | 线路通知对任意健康时间线：每条线路按「掉线、恢复、掉线…」交替；掉线宣布时另有健康线路；宣布的状态此前整个 `LinkAlerts.hold` 内都没变；单线路从不通知 | property（固定种子，300 条时间线）| `randomTimelinesOnlyAnnounceLastingChangesWithAFallback` |
| INV-22 | 每个按需流消费者恰在页面已挂载且窗口可见时持有一份订阅，重复回调不增减、卸载后晚到的可见性通知不重开 | property（两页独立、穷举状态对） | `connectionDemandBalancesAcrossVisibilityAndMountChanges` |
| INV-23 | 路由菜单的选中值是内核选项之一且非空，否则没有选中项（不代选） | property（选项子集 × 当前值） | `routeSelectionIsAnOfferedNonemptyModeOrNothing` |
| INV-24 | 覆盖层以「动作 + 规范化匹配条件 + 同条件中的第 n 条」为身份；配置重排、插入或出现重复条件后，覆盖仍只落到身份相同的那一条规则，规则消失则整条覆盖删除 | property + 样例 | `overridesFollowTheirRuleWhenTheSubscriptionReordersRules`、`duplicateIdenticalRulesKeepTheirOwnOverride` |
| INV-25 | 分组选择以配置 id、组 tag、成员 tag 为身份；成员或组不在新快照里就删除该条选择，绝不迁移到另一个 tag | property + 样例 | `groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups` |
| INV-26 | 运行计划应用期间的新意图不并发执行，结束后只执行最新一次 | property | `aBurstDuringApplicationIsCoalescedToOneLatestEffect` |
| INV-27 | 叠加段仅取优先级最高的两条物理线路，不含中继 | property | `aRelayNeverOccupiesAPhysicalLeg` |

## 写法提示

- **往返：** `decode(encode(x)) == x`；`apply_all(deltas) == snapshot`。
- **多实现对同一份规约：** 多条路径（快速路径、回退路径、增量路径）都去对照一个参考函数，而不是两两互相比较。
- **状态机：** 每个事件交错下，「一个请求只被结算一次」；用穷举或模型检查覆盖小规模的全部交错。
- **脱敏：** 任意输入下，落盘的字节里都找不到金丝雀秘密。
