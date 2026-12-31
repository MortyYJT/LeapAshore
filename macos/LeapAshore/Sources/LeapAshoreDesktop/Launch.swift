import AppKit
import SwiftUI

@main enum Start {
    @MainActor static func main() {
        #if LEAP_UI_TEST
        if CommandLine.arguments.contains("--verify-desktop") {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                do {
                    try await WindowCheck.run()
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Verification failed: \(error)\n".utf8))
                    exit(1)
                }
            }
            app.run()
            return
        }
        #endif
        DesktopApp.main()
    }
}
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
struct DesktopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model: Workspace?
    init() {
        if let url = Bundle.main.resourceURL { _model = State(initialValue: try? Workspace(resources: url)) }
    }
    var body: some Scene {
        Window("鱼跃彼岸", id: "workspace") {
            if let model {
                Studio(m: model)
                    .onReceive(
                        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
                    ) { _ in
                        model.skydive.reset()
                        model.advisor.save(model)
                    }
            } else {
                ContentUnavailableView(
                    "应用资源未能加载", systemImage: "exclamationmark.triangle", description: Text("请重新安装鱼跃彼岸客户端。")
                )
                .frame(width: 540, height: 320)
            }
        }.defaultSize(width: 1320, height: 856).windowResizability(.contentMinSize)
            .windowToolbarStyle(.unifiedCompact)
            .commands { if let model { WorkspaceCommands(m: model) } }
    }
}

struct WorkspaceCommands: Commands {
    let m: Workspace
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建申请") { m.gate { m.modal = .editor(nil) } }.keyboardShortcut("n").disabled(m.modal != nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") { m.modal = .settings("profile") }.keyboardShortcut(",").disabled(m.modal != nil)
        }
        CommandMenu("前往") {
            Group {
                Button("后退") { m.back() }.keyboardShortcut("[").disabled(m.history.isEmpty)
                Button("前进") { m.forward() }.keyboardShortcut("]").disabled(m.future.isEmpty)
                Button("搜索…") { m.modal = .search }.keyboardShortcut("k")
                Button("刷新") { Task { await m.refresh() } }.keyboardShortcut("r").disabled(m.blocked)
                Button("聚焦或切换顾问") { if m.route == .advisor { m.focusAdvisor += 1 } else { m.setDock(!m.dock) } }
                    .keyboardShortcut("j")
            }.disabled(m.modal != nil)
            Divider()
            ForEach(Array((Route.rail + [.profile, .tiers, .portfolio]).enumerated()), id: \.offset) { n, tab in
                Button(tab.label) { m.navigate(tab) }.keyboardShortcut(KeyEquivalent(Character(String(n + 1))))
                    .disabled(m.modal != nil)
            }
            Divider()
            if m.admin { Button("人工核验") { m.navigate(.admin) }.disabled(m.modal != nil) }
            Button("隐私政策") { m.navigate(.privacy) }.disabled(m.modal != nil)
        }
    }
}
