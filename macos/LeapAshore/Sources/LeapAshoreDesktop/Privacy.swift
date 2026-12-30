import SwiftUI

struct PrivacyScreen: View {
    let m: Workspace
    let policy = V.resource("Privacy.json")
    @State private var state = "目前状态无法读取，按已开启理解"
    var body: some View {
        Page {
            Splash(title: "隐私政策")
            ForEach(policy.list, id: \.title) { section in
                VStack(alignment: .leading, spacing: 14) {
                    Head(title: section.title.s)
                    ForEach(section.rows.list, id: \.self) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if row.bullet.flag { Text("•").type(14) }
                            Text(row.content.s.replacingOccurrences(of: "@tracing@", with: state)).bodyText(
                                14, .ink
                            ).textSelection(.enabled)
                        }
                    }
                    if section.title.s == "收集哪些信息" {
                        Text("Mac 客户端另在本机保留当前账号的顾问对话记录，退出账号时清除。登录状态和外观设置由各设备分别保存。").bodyText(13)
                    }
                    if section.title.s == "怎么删除" {
                        Button("前往我的账号") { m.navigate(.profile) }.buttonStyle(Tap(.quiet))
                    }
                    if section.title.s == "自己的模型密钥" {
                        Button("模型密钥设置") { m.modal = .settings("model") }.buttonStyle(Tap(.quiet))
                    }
                    if section.credit.flag { copyright }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20).box()
            }
            WebLink(label: "在浏览器查看网站隐私政策", url: API.site + "/privacy")
        }.task {
            if !m.testing, let r = try? await m.api.get("advisor/status"), case .bool(let enabled) = r.tracing {
                state = enabled ? "目前已开启" : "目前未开启"
            }
        }
    }
    var copyright: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("录取要求摘自各校官网，请在申请前核对。排名采用 QS World University Rankings 2027。澳洲课程数据来自澳大利亚教育部。校徽归各校所有，仅作识别。")
                .bodyText(14, .ink)
            HStack {
                WebLink(label: "CRICOS", url: "https://data.gov.au/data/dataset/cricos")
                WebLink(label: "CC BY 2.5 AU", url: "https://creativecommons.org/licenses/by/2.5/au/")
            }
            ForEach(
                m.schools.list.filter {
                    $0.logo.present && $0.logo_source.present && $0.logo_license.s.hasPrefix("CC BY")
                }, id: \.slug
            ) { school in
                let words = school.logo_license.s.split(separator: " ")
                if words.count == 3 {
                    HStack {
                        WebLink(label: school.name_zh.or(school.name_en.s), url: school.logo_source.s)
                        WebLink(
                            label: school.logo_license.s,
                            url: "https://creativecommons.org/licenses/\(words[1].lowercased())/\(words[2])/")
                    }
                }
            }
        }
    }
}
