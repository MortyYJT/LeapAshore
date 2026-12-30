import SwiftUI

struct Journey: View {
    let m: Workspace
    var map: V { m.schedule.drawing }
    var phases: [V] { map.stretches.list }
    var lanes: [V] { map.lanes.list }
    var top: CGFloat { (map.today.present ? 28 : 0) + (phases.first?.label.s == "above" ? 12 : 0) }
    var bottom: CGFloat { top + CGFloat(phases.count) * 40 }
    var laneY: CGFloat { bottom + 34 }
    var height: CGFloat { lanes.isEmpty ? bottom + 20 : laneY + 28 * CGFloat(lanes.count) + 28 }
    var intake: String { intakeLabel(m.enrollment.s) }
    var today: String { "今天 " + m.today.suffix(5).replacingOccurrences(of: "-", with: "/") }
    @State private var width: CGFloat = 1000
    @State private var hover: String = ""
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            if w < 680 { tall(w) } else { wide(w) }
        }.frame(height: width < 680 ? max(m.schedule.tall.height.f, 150) : height)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .onAppear { withAnimation(reduced ? nil : Motion.ink.delay(0.04)) { drawn = true } }
    }
    func select(_ id: String) {
        withAnimation(reduced ? nil : Motion.page) { m.selectedPhase = id }
    }
    func wide(_ w: CGFloat) -> some View {
        let span = max(20, w - 13)
        let current = 3 + map.today.f * span
        return ZStack(alignment: .topLeading) {
            if map.today.present {
                ForEach(map.ticks.list, id: \.date.s) { tick in
                    let x = 3 + tick.position.f * span
                    Rectangle().fill(Color.edge).frame(width: 1, height: height - 20).offset(x: x, y: 20)
                    Text(tick.label.s).type(12, .regular, .dim).offset(x: x + 5, y: 5)
                }
                Text(today).type(12, .semibold).background(Color.paper).offset(
                    x: current + (map.todayLabel.s == "before" ? -72 : 7), y: 5)
                Rectangle().fill(Color.ink).frame(width: 2, height: max(0, height - (lanes.isEmpty ? 30 : 48)))
                    .offset(x: current - 1, y: 20)
            }
            Canvas { ctx, _ in
                for (i, part) in phases.enumerated() where i > 0 {
                    let x = 3 + span * (part.lead.present ? part.lead.f : part.start.f)
                    let y = top + Double(i) * 40
                    var link = Path()
                    link.move(to: .init(x: x - 6, y: y - 20))
                    link.addLine(to: .init(x: x, y: y - 14))
                    link.addLine(to: .init(x: x, y: y + 14))
                    link.addLine(to: .init(x: x + 6, y: y + 20))
                    ctx.stroke(
                        link, with: .color(.ink),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
            }.allowsHitTesting(false)
            ForEach(Array(phases.enumerated()), id: \.element.phase.id.s) { i, period in
                step(period, i: i, width: w).offset(y: top + CGFloat(i) * 40)
            }
            if !intake.isEmpty && map.dated.flag {
                Text(intake).type(12, .regular, .sub).frame(maxWidth: .infinity, alignment: .trailing).offset(
                    y: bottom - 6)
            }
            if !lanes.isEmpty {
                let zoneWidth = max(0, (map.soonEnd.f - map.today.f) * span)
                Rectangle().fill(Color.alert.opacity(0.064)).frame(
                    width: zoneWidth, height: CGFloat(lanes.count) * 28 + 8
                )
                .offset(x: current, y: laneY - 4)
                Capsule().fill(Color.ink).frame(width: 12, height: CGFloat(lanes.count) * 28 + 8).offset(
                    x: current - 6, y: laneY - 4
                ).zIndex(1).allowsHitTesting(false)
                ForEach(Array(lanes.enumerated()), id: \.element.row.record.id.s) { i, lane in
                    laneRow(lane, start: current, end: 3 + span * lane.end.f, w: w)
                        .offset(y: laneY + 28 * CGFloat(i))
                }
                Text("两周内").type(12, .regular, .alert).offset(x: min(current, w - 40), y: height - 21)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    func step(_ period: V, i: Int, width w: CGFloat) -> some View {
        let start = 3 + (w - 13) * period.start.f
        let end = 3 + (w - 13) * period.end.f
        let joint = period.lead.present ? 3 + (w - 13) * period.lead.f : start
        let from = start + (i == 0 || period.lead.present ? 0 : 6)
        let to = max(from + 1, end - (i == phases.count - 1 ? 0 : 6))
        let count = Double(max(1, period.stations.list.count - period.onDrop.n))
        let size = min(12, max(6, (to - from) / count - 2))
        let labelBefore = period.label.s == "before"
        let dx = period.label.s == "after" ? end + 12 : start + (labelBefore ? -12 : 10)
        let dy: Double = period.label.s == "above" ? -22 : period.label.s == "below" ? 20 : 0
        return Button {
            select(period.phase.id.s)
        } label: {
            ZStack(alignment: .topLeading) {
                Canvas { c, _ in
                    var track = Path()
                    if period.lead.present {
                        var lead = Path()
                        lead.move(to: .init(x: joint + 6, y: 20))
                        lead.addLine(to: .init(x: start, y: 20))
                        c.stroke(lead, with: .color(.border), lineWidth: 2)
                    }
                    track.move(to: .init(x: from, y: 20))
                    track.addLine(to: .init(x: to, y: 20))
                    c.stroke(
                        track, with: .color(.ink),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }.frame(width: w, height: 40)
                ForEach(Array(period.stations.list.enumerated()), id: \.element.id.s) { j, station in
                    let drop = j < period.onDrop.n
                    let x: Double =
                        drop ? start : from + (Double(j - period.onDrop.n) + 0.5) / count * (to - from)
                    let y: Double = drop ? -14 + 28 * (Double(j) + 0.5) / max(1, period.onDrop.f) : 20
                    Station(filled: station.done.flag, diameter: drop ? 8 : size)
                        .position(x: x, y: y).help(station.label.s)
                }
                if i == phases.count - 1 {
                    Station(filled: period.phase.complete.flag, diameter: 16).position(x: end, y: 20)
                }
                phaseName(period)
                    .frame(
                        width: max(1, labelBefore ? dx : w - dx), height: 40,
                        alignment: labelBefore ? .trailing : .leading
                    )
                    .offset(x: labelBefore ? 0 : dx, y: dy)
            }.frame(width: w, height: 40).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(period.caption.s).qa("period-" + period.phase.id.s)
            .onHover { on in hover = on ? period.phase.id.s : "" }
    }
    func phaseName(_ period: V) -> some View {
        let active = period.phase.id == m.currentPeriod.phase.id || hover == period.phase.id.s
        return HStack(spacing: 8) {
            Text(period.phase.title.s).type(13, .semibold)
            Text(period.phase.done.s + "/" + period.phase.total.s).font(.custom("DIN Alternate", size: 13))
                .foregroundStyle(Color.sub)
            if period.phase.tight.flag {
                Pill("时间很紧", color: .caution)
            } else if !period.short.s.isEmpty {
                Text(period.short.s).type(12, .medium, .dim)
            }
        }.lineLimit(1).minimumScaleFactor(0.78).padding(.horizontal, 6).frame(height: 22)
            .background(active ? Color.hover : Color.clear, in: RoundedRectangle(cornerRadius: 4)).background(
                Color.paper
            )
            .animation(reduced ? nil : Motion.fast, value: active)
    }
    func laneRow(_ lane: V, start: CGFloat, end: CGFloat, w: CGFloat) -> some View {
        let row = lane.row
        let color: Color = row.sent.flag ? .track("retired") : .track(row.line.s)
        let missing = lane.kind.s == "unknown"
        let cursor = drawn || reduced ? end : start
        let before = lane.label.s == "before" || end + 135 > w
        let x = before ? max(0, min(start, end) - 146) : end + 14
        return Button {
            m.showRecord(row.record)
        } label: {
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: .init(x: start, y: 14))
                    p.addLine(to: .init(x: end, y: 14))
                }
                .trim(from: 0, to: drawn || reduced ? 1 : 0)
                .stroke(
                    color, style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: missing ? [0.1, 11.6] : []))
                if lane.kind.s != "beyond" {
                    Circle().fill(row.sent.flag ? color : Color.paper)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle().strokeBorder(
                                color,
                                style: StrokeStyle(lineWidth: missing ? 1.8 : 3.2, dash: missing ? [4, 4] : []))
                        )
                        .position(x: cursor, y: 14)
                }
                HStack(spacing: 7) {
                    Bullet(row: row)
                    Text(lane.when.s).type(12, .medium, row.soon.flag ? .alert : .sub)
                    if row.sent.flag { Text("已提交").type(12, .regular, .dim) }
                }.fixedSize().background(Color.paper)
                    .frame(width: 140, height: 28, alignment: before ? .trailing : .leading).offset(x: x)
                    .opacity(drawn || reduced ? 1 : 0).animation(
                        reduced ? nil : Motion.page.delay(0.19), value: drawn)
            }.frame(width: w, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(!m.picked.isEmpty && m.picked != row.record.id.s ? 0.28 : 1).help(
            row.record.school.s)
    }
    func tall(_ width: CGFloat) -> some View {
        let t = m.schedule.tall
        let x = min(width - 185, t.journeyX.f)
        return ZStack(alignment: .topLeading) {
            if t.todayY.present {
                Text(today).type(11, .medium).offset(y: t.todayY.f - 8)
                Rectangle().fill(Color.ink).frame(width: max(18, x - 62), height: 3).offset(
                    x: 62, y: t.todayY.f - 1.5)
            }
            ForEach(t.lanes.list, id: \.lane.row.record.id.s) { lane in
                let color = Color.track(lane.lane.row.line.s)
                let sx = min(x - 8, lane.x.f)
                Rectangle().fill(color).frame(
                    width: 4, height: drawn || reduced ? max(1, lane.y1.f - lane.y0.f) : 0
                ).offset(x: sx - 2, y: lane.y0.f)
                Station(filled: lane.lane.row.record.materialsReady.flag, color: color).position(
                    x: sx, y: drawn || reduced ? lane.y1.f : lane.y0.f)
                HStack(spacing: 4) {
                    Bullet(row: lane.lane.row, small: true)
                    Text(lane.lane.row.record.deadline.s.dropFirst(5)).type(11)
                }
                .background(Color.paper).offset(y: lane.labelY.f - 10)
            }
            ForEach(t.stretches.list, id: \.stretch.phase.id.s) { span in
                let id = span.stretch.phase.id.s
                let period = phases.first { $0.phase.id.s == id } ?? .null
                Rectangle().fill(Color.ink).frame(width: 5, height: max(1, span.y1.f - span.y0.f)).offset(
                    x: x - 2.5, y: span.y0.f)
                ForEach(span.stations.list, id: \.station.id.s) { s in
                    Station(filled: s.station.done.flag, diameter: 10).position(x: x, y: s.y.f)
                }
                Button {
                    select(id)
                } label: {
                    phaseName(period).frame(width: width - x - 16, alignment: .leading)
                }
                .buttonStyle(.plain).offset(x: x + 11, y: (span.y0.f + span.y1.f) / 2 - 11)
            }
            Text(intake).type(12, .medium, .dim).offset(x: x + 12, y: t.endY.f)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
