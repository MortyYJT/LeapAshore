import SwiftUI

struct AnswerBody: View {
    let m: Workspace
    let content: String
    let refs: [V]
    func render(_ parts: V) -> Text {
        var value = AttributedString()
        for part in parts.list {
            let n = part["n"]
            var run = AttributedString(part.type.s == "cite" ? " [\(n.s)] " : part["text"].s)
            switch part.type.s {
            case "strong": run.font = Font.system(size: 14, weight: .semibold)
            case "code":
                run.font = Font.system(size: 13, design: .monospaced)
                run.backgroundColor = Color.rail
            case "cite":
                run.font = Font.system(size: 12, weight: .medium)
                if let ref = refs.first(where: { $0["n"] == n }) { run.link = ref.url.s.linkURL }
                run.foregroundColor = Color.attention
            case "link":
                if let url = part.href.s.linkURL {
                    run.link = url
                    run.underlineStyle = .single
                }
            default: break
            }
            value.append(run)
        }
        return Text(value)
    }
    var body: some View {
        let parsed = m.rules("parseAnswer", V(content)).list
        VStack(alignment: .leading, spacing: 10) {
            if parsed.isEmpty { Text(content).bodyText(14, .ink) }
            ForEach(parsed.indices, id: \.self) { i in
                let block = parsed[i]
                if block.type.s == "heading" {
                    render(block.content).type(16, .semibold).fixedSize(horizontal: false, vertical: true)
                } else if block.type.s == "list" {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(block.items.list.indices, id: \.self) { j in
                            HStack(alignment: .firstTextBaseline) {
                                Text(block.ordered.flag ? block.numbers[j].or(String(j + 1)) + "." : "•").type(
                                    14, .medium, .sub)
                                render(block.items[j]).bodyText(14, .ink)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(block.lines.list.indices, id: \.self) { j in
                            render(block.lines[j]).bodyText(14, .ink)
                        }
                    }
                }
            }
        }.textSelection(.enabled)
    }
}
struct CitationCard: View {
    let m: Workspace
    let source: V
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                withAnimation(Motion.slide) { open.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("[\(source["n"].s)]").type(12, .medium, .dim)
                    Text(source.program.or(source.title.s)).type(13, .semibold).multilineTextAlignment(.leading)
                    Spacer()
                    if !source.status.s.isEmpty { Pill(source.status.s) }
                    Icon("chevron.down", 12).rotationEffect(.degrees(open ? 180 : 0))
                }.padding(.vertical, 3)
            }.buttonStyle(Tap(.row))
            if open {
                ForEach(source.fields.list, id: \.self) { field in
                    Text(field.label.s + "  " + field.value.s).bodyText(13, .ink)
                    if field.quote.present { Text(field.quote.s).bodyText(13).textSelection(.enabled) }
                    WebLink(label: "原文", url: field.url.s)
                }
                if source.field.present { Text(source.field.s).type(13, .medium) }
                ForEach(source.quotes.list, id: \.self) { quote in
                    Text(quote.s).bodyText(13).textSelection(.enabled)
                }
                if source.fetchedAt.present {
                    Text("读取于 " + source.fetchedAt.s.prefix(10)).type(12, .regular, .dim)
                }
                if source.programId.present {
                    Button("项目详情") { m.navigate(.program(source.programId.s)) }.buttonStyle(Tap(.quiet))
                }
            }
            WebLink(label: source.title.or("查看官方页面"), url: source.url.s)
        }.padding(12).box()
    }
}

struct ReviewPicker: View {
    let m: Workspace
    @State private var selected = ""
    @State private var ids: [String] = []
    @State private var available: [V] = []
    @State private var loading = true
    @State private var error = ""
    var chosen: V { m.item(selected) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: "复查申请材料")
            Picker("申请", selection: $selected) {
                Text("选择一份申请").tag("")
                ForEach(m.rows.list, id: \.id) { row in
                    Text(row.school.s + " · " + row.name.s + " · " + row.round.or("轮次未知")).tag(row.id.s)
                }
            }.labelsHidden().controlSize(.large).onChange(of: selected) { ids = [] }
            Text("文字 PDF · 1–3 份 · 每份 ≤ 2 MB").bodyText(12)
            if loading {
                ProgressView().controlSize(.small)
            } else if !error.isEmpty {
                Text(error).bodyText(13, .alert)
            } else if available.isEmpty {
                Text("暂无符合条件的文件。").bodyText()
                Button("查看材料库") {
                    m.modal = nil
                    m.navigate(.materials)
                }.buttonStyle(Tap())
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(available, id: \.id) { doc in
                            let version = doc.currentVersion
                            let index = ids.firstIndex(of: version.id.s)
                            let label = index.map { "文件 \($0+1) · " } ?? ""
                            Toggle(
                                label + doc.title.s + " · v" + version.versionNo.s,
                                isOn: Binding(
                                    get: { index != nil },
                                    set: { enabled in
                                        if enabled {
                                            ids.append(version.id.s)
                                        } else {
                                            ids.removeAll { $0 == version.id.s }
                                        }
                                    })
                            ).toggleStyle(.checkbox).disabled(
                                !chosen.id.present || (index == nil && ids.count >= 3))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 210)
            }
            if !ids.isEmpty { Text("发送给模型 · 当前申请及每份文件前 4,000 字").bodyText(13, .caution) }
            HStack {
                Spacer()
                Button("取消") { m.modal = nil }.buttonStyle(Tap())
                Button("发送并复查") {
                    let fields: V = [
                        "applicationId": chosen.id, "applicationVersion": chosen.version,
                        "versionIds": .array(ids.map { V($0) }),
                    ]
                    let question =
                        "帮我看看这个项目还缺什么（\(chosen.school.s) · \(chosen.name.s)，复查 \(ids.count) 份文件）"
                    m.modal = nil
                    m.advisor.send(m, message: question, review: fields)
                }.buttonStyle(Tap(.primary)).disabled(
                    ids.isEmpty || !chosen.version.present || m.advisor.running || m.blocked)
            }
        }.task {
            defer { loading = false }
            do {
                let stamp = m.sessionID
                let raw = m.testing ? m.files : try await m.api.get("documents")
                try m.verifySession(stamp)
                available = raw.list.filter {
                    $0.kind.s != "passport" && $0.currentVersion.mimeType.s == "application/pdf"
                        && $0.currentVersion.byteSize.n <= 2 * 1024 * 1024 && $0.currentVersion.id.present
                }
            } catch let e { error = e.localizedDescription }
        }
    }
}
