import SwiftUI

struct CatalogNotice: Identifiable {
    let id = UUID()
    let program: V
    var record: V = .null
    var created = false
    var confirmed = true
    var failure: String?
}
struct AddedNotice: View {
    let m: Workspace
    let notice: CatalogNotice
    @State private var holding = false
    @FocusState private var focused: Bool
    var title: String {
        if notice.failure != nil { return "没能加入我的申请" }
        if !notice.confirmed { return "正在加入我的申请…" }
        return notice.created ? "已加入我的申请" : "已经在我的申请里"
    }
    var body: some View {
        HStack(spacing: 15) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).type(14, .semibold, notice.failure == nil ? .ink : .alert)
                if let failure = notice.failure {
                    Text(failure).bodyText(13).lineLimit(3)
                } else {
                    Text(notice.record.name.s).type(13).lineLimit(2)
                    Text(m.rules("deadlineNote", notice.record).s).type(12, .regular, .sub)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if notice.failure != nil {
                Button("重试") { Task { await m.requestProgram(notice.program) } }.buttonStyle(
                    Tap(.secondary, small: true)
                ).disabled(m.blocked)
            } else {
                if notice.created {
                    Button("撤销") { Task { do { try await m.undoAddition(notice) } catch { m.report(error) } } }
                        .buttonStyle(Tap(.quiet)).disabled(m.blocked || !notice.confirmed).qa("add-undo")
                }
                Button("去看看") { m.openRecord(notice.record) }.buttonStyle(Tap(.secondary, small: true))
                    .disabled(!notice.confirmed).qa("add-visit")
            }
            IconButton("close", "关闭") { m.addition = nil }.qa("add-dismiss")
        }.padding(.horizontal, 18).padding(.vertical, 15).frame(width: 536)
            .background(Color.float, in: RoundedRectangle(cornerRadius: 11))
            .box(11).shadow(color: .black.opacity(0.12), radius: 18, y: 6)
            .onHover { holding = $0 }.focused($focused)
            .task(id: holding || focused) {
                guard notice.confirmed, notice.failure == nil, !holding, !focused else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled && m.addition?.id == notice.id { m.addition = nil }
            }
    }
}
