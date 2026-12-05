import AppKit
import ParalluxKit
import SwiftUI

/// Shared with the flow renderer. An inactive app can still have a *visible*
/// window, and a mounted page can be completely covered or miniaturized.
struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onChange = { visible in if isVisible != visible { isVisible = visible } }
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var pending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(report), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            report()
        }

        override func viewDidHide() { super.viewDidHide(); report() }
        override func viewDidUnhide() { super.viewDidUnhide(); report() }

        @objc private func report() {
            // AppKit may call during a SwiftUI update. Read the *current* window
            // after it, not a notification from a window we have since left.
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pending = false
                onChange(!isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true)
            }
        }
    }
}

enum VisibleStreamKind { case connections, logs }

extension View {
    func visibleStream(_ kind: VisibleStreamKind, session: CoreSession) -> some View {
        modifier(VisibleStream(kind: kind, session: session))
    }
}

private struct VisibleStream: ViewModifier {
    let kind: VisibleStreamKind
    let session: CoreSession
    @State private var visible = false
    @State private var mounted = false
    @State private var demand = StreamDemand()

    func body(content: Content) -> some View {
        content
            .background(WindowVisibility(isVisible: $visible))
            .onAppear { mounted = true; reconcile() }
            .onDisappear { mounted = false; reconcile() }
            .onChange(of: visible) { reconcile() }
    }

    private func reconcile() {
        guard let retain = demand.update(mounted: mounted, visible: visible) else { return }
        switch kind {
        case .connections: if retain { session.retainConnections() } else { session.releaseConnections() }
        case .logs: if retain { session.retainLogs() } else { session.releaseLogs() }
        }
    }
}
