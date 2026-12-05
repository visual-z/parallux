---
type: fix
status: awaiting-author
weight: full
created: 2026-12-06
baseline: 422f05bfe755
---

# 路由菜单只选内核给的值，流向图在显示链接上完成缓动

## 来源

复核 0.1.3 的本机统一日志（11-26 发版至 12-05，按进程镜像 UUID 过滤）：46 条 `Picker` 空选择无对应标签、6 条 `onChange(of: Target)` 同帧多次更新。两者都是 SwiftUI fault，不是 52 次崩溃。另 4 条 Foundation fault 的接口是系统输入法 `IMKXPCServerProxy`，不是 Parallux 的隧道 XPC，不改它的白名单。

## 范围

- 面板和路由页的模式菜单、模式指令入口；概览和面板共用的 FlowDiagram / FlowLayer。
- 不改路由协议、模式名字、布局与动画曲线、显示帧率或节能预算；不把这些 fault 归因为 11-30 的 SIGABRT。

## 不变量

- INV-23：菜单只选当前列表中的非空原值；未知值不回退成第一项。

## 观测面

- 用空列表、单项、多项和自定义模式交叉检查选中值。用确定的单调时刻读显示链接的帧类型，不靠系统安排一次延时任务成功才算绿。
- 签名版复核看用户实际操作与同一进程新产生的 fault，不拿旧日志的静默当成验证。

## 环境假设

- 核对真实 fault 的栈：App 帧只到 `main`，未给出视图源码行。面板将 nil 绑定为 `""` 却没有该标签（禁用 Picker 也会构造它）；其他以空字符串为选项的选择器确有空标签。[Apple Picker](https://developer.apple.com/documentation/swiftui/picker) 要求选择与选项的标签对应。模式名称和当前值来自 sing-box StartedService，以内核原值下发。
- 对应 `Target` 类型的样本观察在 FlowDiagram；规则解释页同名变量是 String。FlowLayer 已有自己的 AppKit 显示链接，可以按帧决定何时停止，不需另让 SwiftUI 观察整份 Target 或按样本派生异步任务。沿用本项目已实测的 `NSView.displayLink`，见归档 `perf-flow-animation` 卡。

## 完成定义

- **D1** 面板没有可用模式时不构造无标签选择器；当前值不在列表时不标错项、不自动写内核；仍可选列表里的自定义模式，过期或空的菜单动作不下发。
  - 检：property `routeSelectionIsAnOfferedNonemptyModeOrNothing`
- **D2** 输出端不靠 SwiftUI 回写来结束缓动。同一帧内连续新样本只延续到最后一份样本的期限，相同样本的布局更新不续期；无流量到期停止，有流量继续画粒子。
  - 检：test `theDisplayLinkSettlesWithoutAnotherViewUpdate`
- **D3** 隐藏或减弱动态效果立即停止连续帧，恢复不补播隐藏时的动画；首次静止样本也不启动链接。
  - 检：test `disablingMotionDiscardsTheOldEase`
- **D4** 断开、连接、重载时开关面板；在概览与迷你图上检查闲置、流量切换、遮挡、减弱动态效果及对应的新 SwiftUI 日志。
  - 检：author
- **D5** gate 全绿，只新增测试，不降低既有断言。
  - 检：cmd `keel assert-guard --card docs/tasks/fix-live-view-updates.md`

## 设计

面板复用已有的模式菜单，一次读取选项，只在用户动作时才写。显示链接的协调器拥有帧状态：只装最新目标，按单调时钟判断是缓动、稳态流量或静止帧；静止时落到最终布局并取消显示链接。标签和无 GPU 的静态 Canvas 不需要时钟。

## 验证命令

```sh
keel verify-red docs/tasks/fix-live-view-updates.md
keel gate --record docs/tasks/fix-live-view-updates.md
```

## 证据

RED(swift): e9d6a3b routeSelectionIsAnOfferedNonemptyModeOrNothing  # D1
RED(swift): e9d6a3b theDisplayLinkSettlesWithoutAnotherViewUpdate  # D2
RED(swift): e9d6a3b disablingMotionDiscardsTheOldEase  # D3

基线：Go 633，Swift 220。冻结点保留面板的空字符串选择和只在输入变化时更新的缓动标记。

`verify-red`：冻结点三个选中的测试各失败一个，工作树各通过一个。在独立进程里链接本次未签名构建的 `Parallux.debug.dylib`，未启动 App 或 command client：实际 RouteModeMenu 从无选项到预览数据有宽度；Metal 纹理闲置、活跃、重新闲置时非透明像素分别为 132、11680、132，显示链接在末次缓动到期、隐藏、减弱动态时均停止。离屏验证不代替签名版交互验收。
GATE: e9d6a3b14cb3+dirty ok tree:04a962bd2e3b build=0 vet=0 test=0[633p/0f] fmt=0 swift-test=0[223p/0f] apple-build=0 server-build=0 boundaries=0 docs=0 cards=0 freeze=0 guard=0 (2026-12-06)

## 交接

- 做了什么：面板复用模式菜单；无效选择既不标记也不下发。缓动的起止由协调器在显示链接上判断，不再按样本创建 SwiftUI 任务。
- 卡在哪：D4 仍需签名版与真实流量；未重新启动、安装或替换用户 App。
- 下一步：在真实面板与概览做 D4，按进程镜像区分新旧版本的日志。
