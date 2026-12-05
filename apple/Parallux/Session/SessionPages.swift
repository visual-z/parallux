import AppKit
import Libbox
import ParalluxKit
import SwiftUI

/// Shown on pages that read the running core while the tunnel is off.
struct NotConnectedView: View {
    let title: String
    let symbol: String
    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text("服务未启动"))
    }
}

/// The panel and the routing toolbar show the same core choices. No selection
/// binding: the menu may have zero choices or no current choice yet.
struct RouteModeMenu: View {
    @Environment(CoreSession.self) private var session
    var body: some View {
        if !session.routeModes.isEmpty {
            let selected = RouteMode.selection(session.routeMode, among: session.routeModes)
            Menu(selected.map(RouteMode.title) ?? "未选择") {
                ForEach(session.routeModes, id: \.self) { mode in
                    Button {
                        session.setRouteMode(mode)
                    } label: {
                        if mode == selected {
                            Label(RouteMode.title(mode), systemImage: "checkmark")
                        } else {
                            Text(RouteMode.title(mode))
                        }
                    }
                }
            }
            .help("路由模式")
        }
    }
}

extension DelayGrade {
    var color: Color {
        switch self {
        case .untested: .secondary
        case .fast: .green
        case .slow: .red
        }
    }
}

// MARK: 连接

struct ConnectionsView: View {
    @Environment(CoreSession.self) private var session
    @State private var search = ""
    @State private var selection: ConnectionRow.ID?
    @State private var showInspector = false
    @AppStorage("connections.state") private var state: ConnectionState = .active
    @AppStorage("connections.sort") private var sort: ConnectionSort = .date
    @AppStorage("connections.hideDNS") private var hideDNS = false

    private var rows: [ConnectionRow] {
        ConnectionQuery.apply(session.connections, state: state, sort: sort, hideDNS: hideDNS, text: search)
    }

    var body: some View {
        Group {
            if !session.isRunning {
                NotConnectedView(title: "未连接", symbol: "arrow.left.arrow.right")
            } else if rows.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView(state == .closed ? "暂无已关闭连接" : state == .active ? "暂无活动连接" : "暂无连接",
                                           systemImage: "arrow.left.arrow.right")
                }
            } else {
                // Columns as design v0.2 names them. Its 「线路」 column needs the
                // core to record links per connection (design-additions.md);
                // 「流量」 stands there until it does.
                Table(rows, selection: $selection) {
                    TableColumn("进程") { Text($0.process.isEmpty ? "—" : $0.process).lineLimit(1) }
                        .width(min: 60, ideal: 90)
                    TableColumn("目标") { row in
                        Text(row.destination).lineLimit(1).truncationMode(.middle).foregroundStyle(row.isClosed ? .secondary : .primary)
                    }
                    .width(min: 140, ideal: 240)
                    TableColumn("规则") { row in
                        DesignTag(text: row.rule.isEmpty ? "final" : row.rule)
                    }
                    .width(min: 80, ideal: 180)
                    TableColumn("出站") { row in
                        Text(row.chain.isEmpty ? row.outbound : row.chain.joined(separator: " › ")).lineLimit(1)
                    }
                    .width(min: 70, ideal: 140)
                    TableColumn("↓") { row in
                        Text(row.isClosed ? "—" : RateFormat.bitsPerSecond(row.downlink)).monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 60, ideal: 80)
                    TableColumn("流量") { row in
                        Text(RateFormat.bytes(row.downlinkTotal + row.uplinkTotal)).monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 56, ideal: 72)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .onChange(of: selection) { _, new in if new != nil { showInspector = true } }
            }
        }
        .navigationSubtitle(session.isRunning ? "\(session.connections.filter { !$0.isClosed }.count) 个活跃" : "")
        .searchable(text: $search, placement: .toolbar, prompt: "搜索")
        .inspector(isPresented: $showInspector) {
            ConnectionInspector(row: session.connections.first { $0.id == selection })
                .inspectorColumnWidth(min: 240, ideal: 280)
        }
        .toolbar {
            ToolbarItem {
                Menu("排序", systemImage: "line.3.horizontal.decrease") {
                    Picker("状态", selection: $state) { ForEach(ConnectionState.allCases) { Text($0.title).tag($0) } }
                    Picker("排序", selection: $sort) { ForEach(ConnectionSort.allCases) { Text($0.title).tag($0) } }
                    Toggle("隐藏 DNS", isOn: $hideDNS)
                }
                .help("排序")
            }
            ToolbarItem {
                Button("关闭所有连接", systemImage: "xmark.circle") { session.closeAllConnections() }
                    .disabled(session.connections.isEmpty)
                    .help("关闭所有连接")
            }
            ToolbarItem {
                Button("检查器", systemImage: "sidebar.trailing") { showInspector.toggle() }
            }
        }
        .visibleStream(.connections, session: session)
    }
}

private struct ConnectionInspector: View {
    let row: ConnectionRow?
    @Environment(CoreSession.self) private var session
    @Environment(AppModel.self) private var app

    var body: some View {
        if let row {
            // Design v0.2: the destination as the title, a key-value list, then the actions.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.destination).font(.headline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        DesignKeyValues(rows: [
                            ("进程", row.process.isEmpty ? "—" : row.process),
                            ("规则", row.rule.isEmpty ? "final" : row.rule),
                            ("出站链", row.chain.isEmpty ? row.outbound : row.chain.joined(separator: " → ")),
                            ("协议", row.network.uppercased()),
                            ("持续", row.isClosed ? "已关闭" : ConnectionCopy.duration(context.date.timeIntervalSince(row.createdAt))),
                        ])
                    }
                    Text("流量").font(.headline).padding(.top, 18).padding(.bottom, 8)
                    DesignKeyValues(rows: [("下载", RateFormat.bytes(row.downlinkTotal)), ("上传", RateFormat.bytes(row.uplinkTotal))])
                    HStack(spacing: 8) {
                        Button("关闭连接") { session.closeConnection(row.id) }.designPill().disabled(row.isClosed)
                        Button("评估连接") {
                            app.pendingExplainTarget = ExplainView.host(row.destination)
                            NotificationCenter.default.post(name: .explainRoute, object: nil)
                        }
                        .designPill()
                    }
                    .padding(.top, 18)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        } else {
            ContentUnavailableView("无数据", systemImage: "sidebar.trailing")
        }
    }
}

// MARK: 日志

struct LogsView: View {
    @Environment(CoreSession.self) private var session
    @State private var search = ""
    @State private var level: LogLevel = .info

    var body: some View {
        @Bindable var session = session
        let entries = LogQuery.filter(session.logs.elements, level: level, text: search)
        Group {
            if !session.isRunning && session.logs.isEmpty {
                NotConnectedView(title: "未连接", symbol: "doc.plaintext")
            } else if entries.isEmpty {
                if search.isEmpty { ContentUnavailableView("无日志", systemImage: "doc.plaintext") } else { ContentUnavailableView.search(text: search) }
            } else {
                // Design v0.2: one monospaced box. Lazy, because the buffer
                // holds up to CoreSession.logCapacity lines.
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                LogLineView(level: entry.level, message: entry.message).id(entry.id)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(DesignMetrics.cardFill, in: RoundedRectangle(cornerRadius: DesignMetrics.cardRadius))
                        .padding(.horizontal, DesignMetrics.pageInset).padding(.vertical, 16)
                    }
                    .onChange(of: entries.last?.id) { _, last in
                        if let last, !session.logsPaused { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        }
        .navigationSubtitle(entries.isEmpty ? "" : "\(entries.count)")
        .searchable(text: $search, placement: .toolbar, prompt: "搜索")
        .toolbar {
            ToolbarItem {
                Picker("日志级别", selection: $level) {
                    ForEach(LogLevel.allCases.filter { $0 >= .error }) { Text($0.title).tag($0) }
                }
                .help("日志级别")
            }
            ToolbarItem {
                Toggle(isOn: $session.logsPaused) {
                    Label(session.logsPaused ? "恢复" : "暂停", systemImage: session.logsPaused ? "play" : "pause")
                }
                .help(session.logsPaused ? "恢复" : "暂停")
            }
            ToolbarItem {
                Button("导出", systemImage: "square.and.arrow.up") { export(entries) }
                    .disabled(entries.isEmpty)
                    .help("导出")
            }
            ToolbarItem {
                Button("清除日志", systemImage: "trash") { session.clearLogs() }.help("清除日志")
            }
        }
        .visibleStream(.logs, session: session)
    }
}

extension LogsView {
    /// Redacted with the core's own redact.Text (core/internal/redact), never a Swift copy.
    func export(_ entries: [LogEntry]) {
        let text = entries.map { "\($0.level.title) \($0.message)" }.joined(separator: "\n")
        let redacted = PxbridgeRedactText(text)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "parallux-\(Date().formatted(.iso8601.year().month().day()))-logs.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(redacted.utf8).write(to: url, options: .atomic)
    }
}
