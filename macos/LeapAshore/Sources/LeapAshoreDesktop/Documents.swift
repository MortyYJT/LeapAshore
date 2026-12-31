import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

enum DocumentBytes {
    /// A library download can include a legacy version. For a handoff both proofs are mandatory.
    static func verify(_ data: Data, version: V, requireProof: Bool) throws {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard !data.isEmpty, version.versionNo.n > 0,
              (!requireProof || (version.byteSize.n > 0 && !version.sha256.s.isEmpty && !version.id.s.isEmpty)),
              (!version.byteSize.present || data.count == version.byteSize.n),
              (version.sha256.s.isEmpty || version.sha256.s.lowercased() == hash)
        else { throw Problem("无法核实文件版本、大小及内容，请重新选择材料。") }
    }
}

extension Workspace {
    func file(_ id: String) -> V { files.list.first { $0.id.s == id } ?? .null }
    func updateFile(_ update: () async throws -> V) async throws {
        try authorizeWrite()
        let stamp = sessionID
        saving = true
        defer { saving = false }
        let updated = try await update()
        try verifySession(stamp)
        guard updated.id.present, updated.currentVersion.present else { throw Problem("请先刷新，再核对文件版本。") }
        files = .array([updated] + files.list.filter { $0.id != updated.id })
        partial["documents"] = nil
        lastSync = Date()
    }
    func download(_ doc: V, _ version: V) async {
        let stamp = sessionID
        guard version.versionNo.n > 0, signedIn else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (version.filename.s as NSString).lastPathComponent
        panel.title = "保存第 \(version.versionNo.n) 版"
        guard await panel.begin() == .OK, let target = panel.url else { return }
        do {
            try verifySession(stamp)
            let data = try await api.download(doc.id.s, version: version.versionNo.n)
            try verifySession(stamp)
            try DocumentBytes.verify(data, version: version, requireProof: false)
            try data.write(to: target, options: .atomic)
            toast("文件已保存")
        } catch { report(error) }
    }
}
struct DocumentLibrary: View {
    let m: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Head(title: "已上传的材料")
                Pill(String(m.files.list.count))
                Spacer()
                Button("上传文件") { m.modal = .file(task: nil, version: nil) }.buttonStyle(
                    Tap(.secondary, small: true)
                ).qa("upload")
            }
            if let error = m.partial["documents"] { Text(error).bodyText(13, .alert) }
            if m.files.list.isEmpty {
                Button("查看路线图 →") { m.navigate(.roadmap) }.buttonStyle(Tap(.quiet))
            }
            ForEach(m.files.list, id: \.id) { doc in
                Rule()
                DocumentLine(m: m, doc: doc)
            }
        }
    }
}
private struct DocumentLine: View {
    let m: Workspace
    let doc: V
    @State private var kind = ""
    @State private var confirm = false
    var body: some View {
        let version = doc.currentVersion
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(doc.title.s).type(15, .semibold)
                    Text(
                        version.present
                            ? version.filename.s + " · " + m.rules("byteSizeLabel", version.byteSize).s : "没有文件"
                    ).type(12, .regular, .dim).lineLimit(2)
                }
                Spacer()
                if doc.kind.present {
                    Text(m.rules("kindLabel", doc.kind).s).type(13, .regular, .sub)
                } else {
                    Picker("选择分类", selection: $kind) {
                        Text("选择分类").tag("")
                        ForEach(m.config.kinds.list, id: \.value) { k in Text(k.label.s).tag(k.value.s) }
                    }.labelsHidden().frame(width: 130)
                    Button("归档") { run("archive", ["kind": V(kind)]) }.buttonStyle(Tap(.secondary, small: true))
                        .disabled(kind.isEmpty)
                }
                Pill(m.rules("statusLabel", doc.status).s)
                if version.present { Text("第 \(version.versionNo.n) 版").type(12, .regular, .sub) }
            }
            HStack(spacing: 18) {
                Button("下载") { Task { await m.download(doc, version) } }.buttonStyle(Tap(.quiet)).disabled(
                    !version.present)
                Button("上传新版本") { m.modal = .file(task: nil, version: doc.id.s) }.buttonStyle(Tap(.quiet))
                Button("送审") { confirm = true }.buttonStyle(Tap(.quiet)).disabled(
                    !["archived", "needs_revision"].contains(doc.status.s))
                Button("版本与审核意见") { m.modal = .document(doc.id.s) }.buttonStyle(Tap(.quiet)).qa(
                    "document-" + doc.id.s)
            }
            if confirm {
                Callout(note: "确认将「\(doc.title.s)」第 \(version.versionNo.n) 版送审？") {
                    Button("取消") { confirm = false }.buttonStyle(Tap(.quiet))
                    Button("确认送审") {
                        confirm = false
                        run("submit", nil)
                    }.buttonStyle(Tap(.primary, small: true))
                }
            }
        }.disabled(m.blocked)
    }
    func run(_ endpoint: String, _ fields: V?) {
        Task {
            do {
                try await m.updateFile {
                    try await m.api.send("documents/" + doc.id.s + "/" + endpoint, "POST", fields)
                }
                m.toast(endpoint == "archive" ? "已归档" : "已送审")
            } catch { m.report(error) }
        }
    }
}
struct FileUpload: View {
    let m: Workspace
    let task: String?, version: String?
    @State private var part: Part?
    @State private var title = ""
    @State private var related = ""
    @State private var error = ""
    @State private var reading = false
    var jobs: [V] {
        m.schedule.drawing.stretches.list.flatMap { $0.jobs.list }.filter {
            $0.row.id.present && $0.producesFile.flag
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: version == nil ? "上传文件" : "上传新版本")
            if let version {
                Text(m.file(version).title.s).type(15, .semibold)
            } else {
                LabeledField("材料名称") { TextField("", text: $title).field() }
                LabeledField("对应路线图步骤") {
                    Picker("步骤", selection: $related) {
                        Text("不关联").tag("")
                        ForEach(jobs, id: \.row.id) { job in Text(job.label.s).tag(job.row.id.s) }
                    }.labelsHidden().disabled(task != nil)
                }
            }
            HStack(spacing: 12) {
                Button("选择文件") { Task { await choose() } }.buttonStyle(Tap())
                if reading { ProgressView().controlSize(.small) }
                if let part {
                    Text(part.filename + " · " + m.rules("byteSizeLabel", V(part.bytes.count)).s).type(13)
                        .lineLimit(2)
                }
            }
            if !error.isEmpty { Text(error).bodyText(13, .alert) }
            HStack {
                Spacer()
                Button("取消") { m.modal = nil }.buttonStyle(Tap())
                Button("确认上传") { Task { await send() } }.buttonStyle(Tap(.primary)).disabled(part == nil)
            }
        }.disabled(m.blocked || reading).onAppear { related = task ?? "" }
    }
    func choose() async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .pdf] + [UTType(filenameExtension: "docx")].compactMap { $0 }
        guard await panel.begin() == .OK, let url = panel.url else { return }
        reading = true
        error = ""
        part = nil
        defer { reading = false }
        do { part = try await Part.read(url) } catch let e { error = e.localizedDescription }
    }
    func send() async {
        guard let part else { return }
        error = ""
        do {
            try await m.updateFile {
                try await m.api.upload(
                    part, title: title.trim, task: related.isEmpty ? nil : related, version: version)
            }
            m.modal = nil
            m.toast("文件已上传")
        } catch let e { error = e.localizedDescription }
    }
}
struct DocumentDetails: View {
    let m: Workspace
    let id: String
    @State private var detail: V = .null
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(m: m, title: m.file(id).title.or("材料") + " · 版本与审核意见")
            if !error.isEmpty {
                Text(error).bodyText(14, .alert)
            } else if !detail.present {
                ProgressView().controlSize(.small)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Head(title: "文件版本")
                        ForEach(detail.versions.list, id: \.id) { version in
                            HStack {
                                Pill("第 \(version.versionNo.n) 版")
                                Text(version.filename.s).type(14)
                                Spacer()
                                Text(m.rules("byteSizeLabel", version.byteSize).s).type(12, .regular, .dim)
                                Text(String(version.createdAt.s.prefix(10))).type(12, .regular, .dim)
                                Button("下载") { Task { await m.download(detail, version) } }.buttonStyle(
                                    Tap(.quiet))
                            }
                        }
                        Rule()
                        Head(title: "审核意见")
                        if detail.reviews.list.isEmpty { Text("还没有审核意见。").bodyText() }
                        ForEach(detail.reviews.list, id: \.id) { review in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Pill(m.rules("overallLabel", review.overall).s)
                                    if let v = detail.versions.list.first(where: { $0.id == review.versionId })
                                    {
                                        Text("第 \(v.versionNo.n) 版")
                                    }
                                    Spacer()
                                    Text(review.reviewedBy.s + " · " + String(review.createdAt.s.prefix(10)))
                                        .type(12, .regular, .dim)
                                }
                                if review.summary.present { Text(review.summary.s).bodyText(14, .ink) }
                                ForEach(review.findings.list, id: \.id) { finding in
                                    Rule()
                                    HStack {
                                        Pill(m.rules("severityLabel", finding.severity).s)
                                        Text(finding.criterion.title.s).type(14, .medium)
                                    }
                                    Text(finding.finding.s).bodyText(14, .ink)
                                    if finding.evidenceQuote.present {
                                        Text("“" + finding.evidenceQuote.s + "”").bodyText(13)
                                    }
                                    Text(finding.criterion.description.s).bodyText(13)
                                    WebLink(
                                        label: finding.criterion.source.title.or("审核依据"),
                                        url: finding.criterion.source.url.s)
                                }
                            }.textSelection(.enabled).padding(14).box()
                        }
                    }.padding(.trailing, 5)
                }
            }
        }.task {
            let stamp = m.sessionID
            do {
                let r = try await m.api.get("documents/" + id)
                try m.verifySession(stamp)
                guard r.id.s == id else { throw Problem("未找到材料，请刷新。") }
                detail = try m.rules.apply("toMaterial", [r])
            } catch let e { error = e.localizedDescription }
        }
    }
}
