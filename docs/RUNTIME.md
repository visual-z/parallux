# 运行行为索引

这里只给出当前实现的入口，不另立规约。决策见 [PLAN](../PLAN.md)，可执行约束见 [不变量](INVARIANTS.md)。归档的完成定义按后来的决策解释。

| 行为 | 现行约束和来源 | 验证入口 |
|---|---|---|
| 连接 | 双开关按决策 21；同计划不重载；配置身份、探测目的、系统选项变化需重启。启动请求不等于已连接。 | RuntimeOwnershipTests，SessionProbe |
| 路由 | 决策 20；配置文档保留未知字段。依据 INV-24 和 INV-25 处理覆盖与选择；明确声明的成员暂缺时等待补齐。 | RoutingReconciliationTests，RuntimeOwnershipTests |
| 目标 | 当前会话绑定客户端工厂，切换目标时清空数据、使旧回调过期；远端的分组不写入本地配置。 | tools/appsession，实机切换与删除远端 |
| 线路 | 决策 23 取代早期直连绕开叠加；24 排除中继段；25 区分节点和直连的服务器绕行；27 限制无服务器时的选择。 | ModeChoiceTests，INV-14、16、27 |
| 统计 | 系统计数是网口总量；逻辑线路计数不能再加到其承载物理线路上。连接归类来自内核，缺少全部网口样本才分配总量用于显示，不作为真实逐连接归属。 | LinkViewTests，TestClosingOldAggregatePreservesReplacement |
| 绘制 | FlowSlots 负责稳定，FlowFrameSchedule 管理帧。FlowHold、FlowScale 只留兼容 API，不参与实时绘图。 | INV-7 至 INV-10、12、22 |
| 传输 | 保持决策 10、11、17、18；应用只生成 multipath 的配置，aggregate 通过出站接口调用，不依赖内部调度和恢复；Helper 与扩展仍为独立系统边界。 | core/aggregate、core/bond、server，签名门禁 |

## 签名版交错检查

从配置页、菜单与快捷指令切换相同配置；刷新过程中再切配置并拔插网口。检查断开超时不继续启动、失败后可重试同一内容。切远端并删除正在查看的设备；确认已恢复本机、没有把远端节点和速率写入本机。切到仅聚合再恢复代理，确认同名节点、空组和自动组。按 [手测表](MANUAL-TEST.md) 验证真实网口与服务器，自动回环验收不替代这些步骤。
