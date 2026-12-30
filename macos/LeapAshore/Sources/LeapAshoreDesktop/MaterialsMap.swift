import SwiftUI

// M,L,H,V are the four SVG operations emitted by the shared layoutMap.
private func routePath(_ commands: String) -> Path {
    var path = Path()
    var x = 0.0
    var y = 0.0
    let s = Scanner(string: commands)
    while !s.isAtEnd {
        guard let command = s.scanCharacter(), let first = s.scanDouble() else { break }
        switch command {
        case "M", "L":
            guard let second = s.scanDouble() else { return path }
            x = first
            y = second
        case "H": x = first
        case "V": y = first
        default: return path
        }
        if command == "M" { path.move(to: .init(x: x, y: y)) } else { path.addLine(to: .init(x: x, y: y)) }
    }
    return path
}
private struct MaterialsDrawing: View {
    let geometry: V
    let picked: String
    @State private var ink = false
    @Environment(\.accessibilityReduceMotion) var reduce
    func opacity(_ line: V) -> Double {
        picked.isEmpty || !line.record.id.present || line.record.id.s == picked ? 1 : 0.28
    }
    func rect(_ v: V) -> CGRect { CGRect(x: v.x.f, y: v.y.f, width: v.width.f, height: v.height.f) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                for g in geometry.guides.list {
                    var path = Path()
                    path.move(to: .init(x: g.x1.f, y: g.y1.f))
                    path.addLine(to: .init(x: g.x2.f, y: g.y2.f))
                    ctx.stroke(path, with: .color(.edge), lineWidth: 1)
                }
            }
            let routes = geometry.dotted.list + geometry.paths.list
            ForEach(routes.indices, id: \.self) { i in
                let r = routes[i]
                routePath(r.d.s).trim(from: 0, to: ink || reduce ? 1 : 0)
                    .stroke(
                        Color.track(r.line.line.s),
                        style: StrokeStyle(
                            lineWidth: 5, lineCap: .round, lineJoin: .round,
                            dash: i < geometry.dotted.list.count ? [1, 8] : [])
                    )
                    .opacity(opacity(r.line))
                    .animation(reduce ? nil : Motion.ink.delay(0.035 * Double(min(i, 8))), value: ink)
            }
            Canvas { ctx, _ in
                for h in geometry.hubs.list {
                    let p = Path(roundedRect: rect(h), cornerRadius: 8)
                    ctx.fill(p, with: .color(h.ready.flag ? .ink : .paper))
                    ctx.stroke(p, with: .color(.ink), lineWidth: 1.8)
                }
                for mark in geometry.hubMarks.list {
                    let p = Path(roundedRect: rect(mark), cornerRadius: 3)
                    ctx.opacity = opacity(mark.requirement.line)
                    ctx.fill(p, with: .color(.marker))
                    ctx.stroke(p, with: .color(.ink), lineWidth: 0.8)
                }
                for station in geometry.stations.list {
                    let req = station.requirement
                    let color = Color.track(req.line.line.s)
                    let p = Path(
                        ellipseIn: CGRect(x: station.x.f - 6.5, y: station.y.f - 6.5, width: 13, height: 13))
                    ctx.opacity = opacity(req.line)
                    ctx.fill(p, with: .color(req.ready.flag ? color : req.differs.flag ? .marker : .paper))
                    ctx.stroke(p, with: .color(color), lineWidth: 3)
                }
            }.opacity(ink || reduce ? 1 : 0).animation(reduce ? nil : Motion.page.delay(0.16), value: ink)
            let labels = geometry.labels.list
            ForEach(labels.indices, id: \.self) { i in
                let l = labels[i]
                let upper = ["group", "column", "hub-name"].contains(l.kind.s)
                Group {
                    if l.kind.s == "end" {
                        Bullet(row: l.line)
                    } else {
                        Text(l["text"].s).type(
                            upper ? 13 : 12, upper ? .semibold : .regular, l.kind.s == "hub-name" ? .ink : .sub
                        )
                        .frame(height: 18).padding(.horizontal, l.differs.flag ? 3 : 0)
                        .background(
                            l.differs.flag
                                ? Color.marker
                                : geometry.vertical.flag && l.kind.s == "caption" ? Color.paper : .clear,
                            in: RoundedRectangle(cornerRadius: 3))
                    }
                }.fixedSize().opacity(opacity(l.line))
                    .frame(
                        width: 0, height: 0,
                        alignment: l.align.s == "centre"
                            ? .top
                            : l.align.s == "middle"
                                ? .leading : l.align.s == "right" ? .topTrailing : .topLeading
                    )
                    .offset(x: l.x.f, y: l.y.f)
            }
        }.frame(width: geometry.width.f, height: geometry.height.f)
            .onAppear { ink = true }
            .animation(reduce ? nil : Motion.slide, value: picked)
            .allowsHitTesting(false)
    }
}
struct MaterialsGraph: View {
    let m: Workspace
    @State private var layout: V = .null
    @State private var width = 1000
    var graph: V { layout.present ? layout : m.materials.geometry }
    func resize(_ w: Int) {
        guard w > 0 else { return }
        width = w
        layout =
            w == 1000
            ? .null
            : m.rules("board", m.recordsForMap, .array(m.signedIn ? [] : m.rows.list.map { $0.id }), V(w))
                .geometry
    }
    var body: some View {
        ScrollView(.horizontal) {
            MaterialsDrawing(geometry: graph, picked: m.picked)
                .frame(minWidth: CGFloat(width))
        }.frame(height: graph.height.f + 2)
            .onGeometryChange(for: Int.self) {
                Int($0.size.width)
            } action: {
                resize($0)
            }
            .onChange(of: m.revision) { resize(width) }
            .accessibilityElement(children: .ignore).accessibilityLabel(
                "材料线路图 · 通用材料 " + m.materials.shared.list.map(\.name.s).joined(separator: "、")
            )
    }
}
