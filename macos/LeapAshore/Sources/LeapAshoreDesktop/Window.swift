import AppKit
import SwiftUI

struct Studio: View {
    @Bindable var m: Workspace
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        GeometryReader { box in
            let showing = m.dock && m.route != .advisor
            let folded = m.folded || (showing && box.size.width < 1440)
            let split = showing && box.size.width >= 990
            let room = box.size.width - (folded ? 64 : 236)
            let dockWidth = box.size.width >= 1440 ? 392.0 : 380.0
            ZStack(alignment: .center) {
                HStack(spacing: 0) {
                    Rail(m: m, folded: folded).frame(width: folded ? 64 : 236).clipped()
                    if !showing || split {
                        VStack(spacing: 0) {
                            if !m.partial.isEmpty && m.signedIn {
                                Callout(
                                    note: "同步失败 · "
                                        + (m.partial.sorted(by: { $0.key < $1.key }).first?.value ?? "")
                                ) {
                                    Button("刷新") { Task { await m.refresh() } }.buttonStyle(
                                        Tap(.secondary, small: true))
                                }.padding(.horizontal, 22).padding(.top, 16)
                            }
                            if m.offline {
                                Callout(note: m.signedIn ? "离线 · 上次同步" : "离线 · 本地学校库") {
                                    Button("重试") { Task { await m.refresh() } }.buttonStyle(
                                        Tap(.secondary, small: true))
                                }.padding(.horizontal, 22).padding(.top, 14)
                            }
                            page.id(m.route).transition(reduce ? .identity : Motion.arrival)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .clipped()
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if showing {
                        dockView.frame(width: split ? dockWidth : room)
                            .overlay(alignment: .leading) { Rectangle().fill(Color.edge).frame(width: 1) }
                            .transition(reduce ? .identity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }.background(Color.paper)
                    .animation(reduce ? nil : Motion.slide, value: folded)
                    .animation(reduce ? nil : Motion.slide, value: showing)
                    .animation(reduce ? nil : Motion.page, value: m.route)
                    .disabled(m.modal != nil).accessibilityHidden(m.modal != nil)
                if let modal = m.modal {
                    Color.black.opacity(0.30).ignoresSafeArea().transition(.opacity)
                        .onTapGesture { if !m.saving && allowOutside(modal) { m.modal = nil } }
                    panel(modal).padding(24)
                        .frame(width: min(modalWidth(modal), box.size.width - 44))
                        .frame(maxHeight: modalLimit(modal, box.size.height - 54))
                        .background {
                            RoundedRectangle(cornerRadius: modal == .login ? 9 : 12).fill(Color.float)
                                .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
                                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                        }
                        .transition(reduce ? .identity : .opacity.combined(with: .scale(scale: 0.975)))
                        .id(modal)
                        .onExitCommand { if !m.saving { m.modal = nil } }
                        .zIndex(2)
                }
                if let notice = m.addition, m.modal == nil {
                    VStack {
                        Spacer()
                        AddedNotice(m: m, notice: notice).id(notice.id).padding(.bottom, 22)
                    }.transition(reduce ? .identity : .opacity.combined(with: .offset(y: 8))).zIndex(3)
                } else if let note = m.message {
                    VStack {
                        Spacer()
                        Text(note).type(13, .medium, .float).padding(.horizontal, 18).padding(.vertical, 11)
                            .background(Color.ink, in: RoundedRectangle(cornerRadius: 9))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 4).padding(.bottom, 24)
                    }.transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(3).allowsHitTesting(
                        false)
                }
            }.frame(width: box.size.width, height: box.size.height)
                .animation(reduce ? nil : Motion.fast, value: m.modal)
                .animation(reduce ? nil : Motion.slide, value: m.message)
                .animation(reduce ? nil : Motion.page, value: m.addition?.id)
                .task { if !m.testing { await m.start(width: box.size.width) } }
                .onChange(of: m.route) { _, target in
                    if showing && !split && target != .advisor { m.setDock(false) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active && m.loaded && !m.testing && m.modal == nil && !m.advisor.running {
                        if Date().timeIntervalSince(m.lastSync ?? .distantPast) > 120 {
                            Task { await m.refresh() }
                        } else if m.signedIn {
                            Task { try? await m.syncIdentity() }
                        }
                    }
                    if phase == .background && !m.testing { m.advisor.save(m) }
                }
        }
        .frame(minWidth: 930, minHeight: 625)
        .font(.system(size: 14)).foregroundStyle(Color.ink)
        .background(Color.paper)
        .environment(\.locale, Locale(identifier: "zh_Hans_CN")).tint(Color.ink)
        .preferredColorScheme(m.colorScheme)
        .transaction {
            if reduce {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
        .alert(
            "操作未完成",
            isPresented: Binding(get: { m.errorMessage != nil }, set: { if !$0 { m.errorMessage = nil } })
        ) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(m.errorMessage ?? "")
        }
    }
    private func allowOutside(_ modal: Modal) -> Bool {
        switch modal {
        case .profile, .editor, .file, .removal: return false
        default: return true
        }
    }
    private func modalLimit(_ modal: Modal, _ available: CGFloat) -> CGFloat? {
        switch modal {
        case .search, .login, .file, .removal, .statusChange: return nil
        case .settings: return min(548, available)
        case .adminGap, .review: return min(535, available)
        case .document, .editor, .profile: return min(772, available)
        }
    }
    func modalWidth(_ modal: Modal) -> CGFloat {
        switch modal {
        case .login: return 412
        case .removal, .statusChange: return 442
        case .search: return 564
        case .settings: return 788
        case .editor, .profile, .document: return 702
        case .review, .adminGap: return 610
        case .file: return 510
        }
    }
}
struct SheetHeader: View {
    let m: Workspace
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            Text(title).type(19, .semibold).lineLimit(2)
            Spacer()
            if m.saving { ProgressView().controlSize(.small) }
            IconButton("close", "关闭") { m.modal = nil }.disabled(m.saving).qa("modal-close")
        }
    }
}
struct InfoPage: View {
    let title: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).type(16, .semibold)
            Text(text).bodyText()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
    }
}
