import SwiftUI

extension API {
    /// Same paging contract as the Web catalogue. Preserve server order even with overlapping reads.
    func programList(_ query: [String: String], maxPages: Int? = nil) async throws -> (V, Bool) {
        var q = query
        q["limit"] = "100"
        q["offset"] = "0"
        let (first, total) = try await page("programs", q)
        guard first.isList else { throw Problem("没有收到项目列表。") }
        let needed = max(1, (total + 99) / 100)
        let pages = min(maxPages ?? needed, needed)
        var result = first.list
        for start in stride(from: 1, to: pages, by: 4) {
            try Task.checkCancellation()
            let set = try await withThrowingTaskGroup(of: (Int, [V]).self, returning: [(Int, [V])].self) {
                group in
                for index in start..<min(start + 4, pages) {
                    var next = q
                    next["offset"] = String(index * 100)
                    group.addTask { [next] in (index, try await self.get("programs", next).list) }
                }
                var rows = [(Int, [V])]()
                for try await pair in group { rows.append(pair) }
                return rows.sorted { $0.0 < $1.0 }
            }
            result.append(contentsOf: set.flatMap { $0.1 })
        }
        return (.array(result), needed > pages)
    }
}
struct SchoolLogo: View {
    let row: V
    var size: CGFloat = 28
    @MainActor private static var cache: [String: NSImage] = [:]
    var picture: NSImage? {
        let name = row.logo.s
        guard !name.isEmpty, (name as NSString).lastPathComponent == name else { return nil }
        if let hit = Self.cache[name] { return hit }
        if let url = Bundle.main.resourceURL?.appendingPathComponent("logos").appendingPathComponent(name),
            let img = NSImage(contentsOf: url)
        {
            Self.cache[name] = img
            return img
        }
        return nil
    }
    var body: some View {
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit()
            } else {
                Icon("schools", size * 0.73).foregroundStyle(Color.sub)
            }
        }.frame(width: size, height: size).background(Color.white, in: RoundedRectangle(cornerRadius: 6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
struct Pager: View {
    let total: Int, size: Int
    @Binding var page: Int
    var pages: Int { max(1, (total + size - 1) / size) }
    var body: some View {
        if pages > 1 {
            HStack(spacing: 12) {
                Text("第 \(page) / \(pages) 页，共 \(total) 条").type(13, .regular, .sub)
                Spacer()
                if page > 1 {
                    Button("上一页") { page -= 1 }.buttonStyle(Tap(.secondary, small: true)).qa("prev-page")
                }
                if page < pages {
                    Button("下一页") { page += 1 }.buttonStyle(Tap(.secondary, small: true)).qa("next-page")
                }
            }.padding(.horizontal, 22).frame(height: 58)
        }
    }
}
extension Array {
    func slice(_ page: Int, size: Int = 30) -> [Element] {
        Array(dropFirst(Swift.max(0, page - 1) * size).prefix(size))
    }
}
struct MenuField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 6) {
                Text(title).type(14).lineLimit(1)
                Spacer(minLength: 2)
                Icon("chevron.down", 11).foregroundStyle(Color.dim)
            }.padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 32)
                .box(6, color: .border).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel(title)
    }
}
struct SchoolsScreen: View {
    @Bindable var m: Workspace
    @State private var term = ""
    @State private var region = ""
    @State private var bands = Set<String>()
    @State private var results: [V] = []
    @State private var busy = false
    @State private var issue = ""
    @State private var retry = 0
    @State private var narrow = false
    var scope: V { m.rankQuery.with(["q": V(m.schoolQuery)]) }
    var applied: Bool { !m.schoolRegion.isEmpty || !m.schoolQuery.isEmpty || !m.rankBands.isEmpty }
    var body: some View {
        ScrollViewReader { proxy in
            Page {
                Splash(title: "学校库").id("start")
                VStack(spacing: 0) {
                    filters
                    if !results.isEmpty || m.catalogSearch.list.isEmpty {
                        Rule()
                        schoolTable.opacity(busy ? 0.55 : 1).animation(Motion.fast, value: busy)
                    }
                }.box().arrive()
                if !issue.isEmpty { Text(issue).bodyText(13, .caution) }
                if !m.schoolQuery.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Head(title: "匹配的项目")
                            Spacer()
                            if busy {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("\(m.catalogSearch.list.count) 个项目").type(13, .regular, .dim)
                            }
                        }.id("programs")
                        if m.searchLimited { Text("检索范围限前 1,000 个项目").bodyText(13, .caution) }
                        if busy && m.catalogSearch.list.isEmpty {
                            LoadingRows(label: "正在筛选项目")
                        } else {
                            ProgramTable(
                                m: m, items: m.catalogSearch.list, page: $m.programPage, size: 20,
                                showSchool: true
                            )
                            .opacity(busy ? 0.5 : 1).animation(Motion.page, value: busy).disabled(busy)
                        }
                    }.arrive()
                }
            }.onChange(of: m.schoolPage) { proxy.scrollTo("start", anchor: .top) }
                .onChange(of: m.programPage) { proxy.scrollTo("programs", anchor: .top) }
                .onGeometryChange(for: Bool.self) {
                    $0.size.width < 836
                } action: {
                    narrow = $0
                }
                .task(id: SearchStamp(scope: scope, revision: retry, schools: m.universities.list.count)) {
                    term = m.schoolQuery
                    region = m.schoolRegion
                    bands = m.rankBands
                    await filter()
                }
                .onChange(of: m.schools) { results = m.rules("filterSchools", m.schools, scope).list }
        }
    }
    private struct SearchStamp: Hashable { let scope: V, revision: Int, schools: Int }
    var controls: some View {
        HStack(spacing: 8) {
            MenuField(title: region.isEmpty ? "全部地区" : region) {
                Button("全部地区") { region = "" }
                ForEach(m.config.regions.list, id: \.s) { r in Button(r.s) { region = r.s } }
            }.frame(width: narrow ? 125 : 140)
            MenuField(
                title: bands.isEmpty
                    ? "QS 名次不限"
                    : bands.count == 1
                        ? m.config.bands.list.first { bands.contains($0[0].s) }?[1].s ?? "QS 名次"
                        : "已选 \(bands.count) 段"
            ) {
                Button("QS 名次不限") { bands = [] }
                Divider()
                ForEach(m.config.bands.list, id: \.self) { item in
                    Toggle(
                        item[1].s,
                        isOn: Binding(
                            get: { bands.contains(item[0].s) },
                            set: { on in
                                if on { bands.insert(item[0].s) } else { bands.remove(item[0].s) }
                            }))
                }
            }.frame(width: narrow ? 136 : 150)
            Button {
                apply()
            } label: {
                Text(busy ? "筛选中…" : "筛选").frame(minWidth: narrow ? 32 : 66)
            }.buttonStyle(Tap()).qa("filter-schools")
            if applied {
                Button("清空") {
                    term = ""
                    region = ""
                    bands = []
                    apply()
                }.buttonStyle(Tap(.quiet)).qa("clear-schools")
            }
            Spacer(minLength: 2)
            if busy { ProgressView().controlSize(.small) }
            Text("\(results.count) 所").type(13, .regular, .sub).fixedSize()
        }
    }
    var filters: some View {
        let input = TextField("校名或项目名", text: $term).field().onSubmit { apply() }.qa(
            "search-schools")
        return Group {
            if narrow {
                VStack(spacing: 8) {
                    input
                    controls
                }
            } else {
                HStack(spacing: 8) {
                    input.frame(maxWidth: 280)
                    controls
                }
            }
        }.padding(.horizontal, 24).padding(.vertical, 12)
    }
    var schoolTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("QS").frame(width: 38, alignment: .trailing).padding(.trailing, 24)
                Text("学校")
                Spacer()
                Text("地区 · 城市").frame(width: narrow ? 130 : 204, alignment: .leading)
                Text("已收录项目").frame(width: narrow ? 114 : 124, alignment: .trailing)
            }.type(12, .regular, .sub).padding(.horizontal, 22).frame(height: 36)
            if results.isEmpty {
                Rule()
                Text("无匹配学校").bodyText().padding(32)
            }
            ForEach(results.slice(m.schoolPage), id: \.slug) { row in
                Rule()
                Button {
                    m.navigate(.school(row.slug.s))
                } label: {
                    HStack(spacing: 0) {
                        Text(row.qs_rank.or("—")).type(13, .regular, .sub).frame(
                            width: 38, alignment: .trailing
                        ).padding(.trailing, 24)
                        SchoolLogo(row: row).padding(.trailing, 12)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.name_zh.or(row.name_en.s)).type(14, .semibold).lineLimit(2)
                            if !row.name_zh.s.isEmpty {
                                Text(row.name_en.s).type(13, .regular, .sub).lineLimit(2)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
                        Text(
                            [row.region_zh.or(row.country.s), row.city.s].filter { !$0.isEmpty }.joined(
                                separator: " · ")
                        ).type(14, .regular, .sub).frame(width: narrow ? 130 : 204, alignment: .leading)
                        HStack(spacing: 3) {
                            Text(row.count.s).type(13, .semibold)
                            if row.known.n > 0 { Text("· 有要求 " + row.known.s).type(12, .regular, .sub) }
                        }.frame(width: narrow ? 114 : 124, alignment: .trailing)
                    }.multilineTextAlignment(.leading).padding(.horizontal, 22).padding(.vertical, 10).frame(
                        minHeight: 66.5)
                }.buttonStyle(Tap(.row)).qa("school-" + row.slug.s)
            }
            if results.count > 30 {
                Rule()
                Pager(total: results.count, size: 30, page: $m.schoolPage)
            }
        }
    }
    func apply() {
        m.schoolQuery = String(term.trim.prefix(100))
        m.schoolRegion = region
        m.rankBands = bands
        m.schoolPage = 1
        m.programPage = 1
        retry += 1
    }
    func filter() async {
        let query = m.schoolQuery
        let snapshot = scope
        results = m.rules("filterSchools", m.schools, snapshot).list
        issue = ""
        busy = false
        m.searchLimited = false
        guard !query.isEmpty else {
            m.catalogSearch = []
            return
        }
        busy = true
        do {
            let (response, limit) =
                m.testing ? (m.programs, false) : try await m.api.programList(["q": query], maxPages: 10)
            try Task.checkCancellation()
            guard snapshot == scope else { return }
            m.catalogSearch = try m.rules.apply("hits", [response, V(query), m.rankQuery, m.universities])
            m.searchLimited = limit
        } catch {
            if Task.isCancelled { return }
            m.catalogSearch = []
            issue = "项目检索失败。" + error.localizedDescription
        }
        busy = false
    }
}
