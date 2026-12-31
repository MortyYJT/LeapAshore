import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The agent cannot request a document or a path. Only a user drag exports the selected bytes.
struct CheckedMaterial {
    let filename: String
    let number: Int
    let checksum: String
    private let kind: UTType
    private let bytes: Data

    init(version: V, data: Data) throws {
        let name = version.filename.s
        guard !name.isEmpty, name == (name as NSString).lastPathComponent, !name.hasPrefix("."),
              !name.contains("\\"), !name.contains(":"), name.utf8.count <= 255,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              let type = UTType(filenameExtension: (name as NSString).pathExtension),
              ["pdf", "png", "jpg", "jpeg", "docx"].contains((name as NSString).pathExtension.lowercased()),
              type.preferredMIMEType == version.mimeType.s
        else { throw Problem("文件名或文件类型无法核实，未准备材料。") }
        try DocumentBytes.verify(data, version: version, requireProof: true)
        filename = name
        number = version.versionNo.n
        checksum = version.sha256.s.lowercased()
        bytes = data
        kind = type
    }

    func provider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = filename
        provider.registerFileRepresentation(forTypeIdentifier: kind.identifier, fileOptions: [], visibility: .all) { finish in
            let files = FileManager.default
            let dir = files.temporaryDirectory.appendingPathComponent("leap-material-" + UUID().uuidString)
            do {
                try files.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                // With no open-in-place option the receiving side gets its own copy before this handler returns.
                defer { try? files.removeItem(at: dir) }
                let file = dir.appendingPathComponent(filename, isDirectory: false)
                try bytes.write(to: file, options: .withoutOverwriting)
                try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                finish(file, false, nil)
            } catch {
                finish(nil, false, Problem("材料没有交付。请核实目标窗口。"))
            }
            return nil
        }
        return provider
    }
}

struct SkydiveHandoff: View {
    let m: Workspace
    @State private var selecting = false
    @State private var file: CheckedMaterial?
    private var state: SkydiveState { m.skydive }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("请本人确认目标、栏位和保存或上传的后果。完成后可只读核对页面反馈。").bodyText(13)
            if m.signedIn && !state.panelObserveOnly && !m.files.list.isEmpty {
                if let file {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.filename + " · 第 \(file.number) 版").type(13, .medium).lineLimit(2)
                            Text("已核对大小及 SHA-256 · " + file.checksum.prefix(12)).type(11, .regular, .sub)
                        }
                        Spacer()
                        Image(systemName: "hand.draw").accessibilityLabel("拖出指定版本")
                    }.padding(10).box(8, color: .border).contentShape(Rectangle())
                    .onDrag {
                        guard state.phase == .manual, state.inOriginalThread(m), !state.panelObserveOnly,
                              m.signedIn, state.target != nil else { return NSItemProvider() }
                        return file.provider()
                    }
                    Text("由你拖入指定窗口。网页可能立即上传，请先核对文件及接收方。").bodyText(12, .caution)
                    Button("移除这份材料") { self.file = nil }.buttonStyle(Tap(.quiet))
                } else {
                    Button("从材料库选择指定版本") { selecting = true }.buttonStyle(Tap(.secondary, small: true))
                }
            }
            Button("只读核对我刚才的操作") {
                state.submit(m, reviewHandoff: true)
            }.buttonStyle(Tap(.secondary, small: true)).disabled(!state.canSubmit(m))
            if !state.question.isEmpty {
                Text("请先在下方补充你刚才的操作和需要核对的结果。").bodyText(12, .sub)
            }
        }
        .sheet(isPresented: $selecting) {
            MaterialVersionPicker(m: m) { selected in
                guard state.phase == .manual, state.inOriginalThread(m), !state.panelObserveOnly else { return }
                file = selected
                selecting = false
            }
        }
        .onDisappear { file = nil }
    }
}

private struct MaterialVersionPicker: View {
    let m: Workspace
    let use: (CheckedMaterial) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var document = ""
    @State private var versions = [V]()
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("指定一份材料").type(16, .semibold)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(Tap(.quiet))
            }
            Text("仅取所选版本供你拖出。不会把原件交给模型，也不会自动上传。").bodyText(13, .sub)
            if !error.isEmpty { Text(error).bodyText(13, .alert) }
            if busy { ProgressView().controlSize(.small) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(m.files.list, id: \.id) { doc in
                        Button(doc.title.or("材料")) {
                            if document != doc.id.s {
                                versions = []
                                document = doc.id.s
                            }
                        }.buttonStyle(Tap(.secondary, small: true))
                        if document == doc.id.s {
                            ForEach(versions, id: \.id) { v in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("第 \(v.versionNo.n) 版 · \(v.filename.s)").type(13, .medium)
                                        Text(String(v.createdAt.s.prefix(10)) + " · " + m.rules("byteSizeLabel", v.byteSize).s)
                                            .type(12, .regular, .sub)
                                    }
                                    Spacer()
                                    Button("核对并选用") { choose(v) }.buttonStyle(Tap(.secondary, small: true))
                                }.padding(.leading, 12)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(busy)
        }.padding(18).frame(width: 430, height: 365)
        .task(id: document) {
            let id = document, session = m.sessionID
            guard !id.isEmpty else { return }
            busy = true
            error = ""
            defer { if document == id { busy = false } }
            do {
                let result = try await m.api.get("documents/" + id)
                try m.verifySession(session)
                guard !Task.isCancelled, document == id, result.id.s == id else { return }
                versions = result.versions.list
                if versions.isEmpty { error = "这份材料暂时没有可用版本。" }
            } catch {
                if !Task.isCancelled && session == m.sessionID { self.error = "暂时无法读取版本，请重新打开。" }
            }
        }
        .onDisappear { document = "" }
    }

    private func choose(_ version: V) {
        let session = m.sessionID, id = document, job = m.skydive.job?.id
        guard !busy, !id.isEmpty, versions.contains(version), m.signedIn, m.skydive.phase == .manual,
              version.versionNo.n > 0, m.skydive.inOriginalThread(m) else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let bytes = try await m.api.download(id, version: version.versionNo.n)
                try m.verifySession(session)
                guard document == id, m.skydive.job?.id == job, m.skydive.phase == .manual,
                      m.skydive.inOriginalThread(m) else { return }
                use(try CheckedMaterial(version: version, data: bytes))
            } catch {
                if document == id && session == m.sessionID { self.error = error.localizedDescription }
            }
        }
    }
}
