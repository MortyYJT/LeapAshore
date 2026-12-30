import AppKit
import SwiftUI

extension Color {
    init(_ light: Int, _ dark: Int) {
        self.init(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: { appearance in
                    let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                    return NSColor(
                        srgbRed: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                        blue: Double(rgb & 255) / 255, alpha: 1)
                }))
    }
    static let ink = Color(0x1a1c1f, 0xdfdfdf)
    static let sub = Color(0x606164, 0xbcbcbc)
    static let dim = Color(0x6a6b6d, 0x999999)
    static let paper = Color(0xffffff, 0x121214)
    static let rail = Color(0xf5f5f6, 0x0c0c0e)
    static let float = Color(0xffffff, 0x1e1e21)
    static let edge = Color(0x1a1c1f, 0xffffff).opacity(0.082)
    static let border = Color(0x1a1c1f, 0xffffff).opacity(0.135)
    static let hover = Color.ink.opacity(0.06)
    static let current = Color.ink.opacity(0.09)
    static let alert = Color(0xba2623, 0xff6764)
    static let caution = Color(0x923b0f, 0xff8549)
    static let marker = Color(0xffe48c, 0x6e5400)
    static let markText = Color(0x4d3b00, 0xffe48c)
    static let attention = Color(0x0169cc, 0x0285ff)
    static func track(_ name: String) -> Color {
        switch name {
        case "green": return Color(0x008635, 0x04b84c)
        case "blue": return Color(0x004f99, 0x99ceff)
        case "magenta": return Color(0xe04c91, 0xff66ad)
        case "orange": return Color(0xe25507, 0xff8549)
        case "teal": return Color(0x0695c8, 0x42dec2)
        case "violet": return Color(0x7e14d0, 0xad7bf9)
        case "brown": return Color(0x7d3f09, 0xba8e00)
        case "olive": return Color(0x586c11, 0xd8f590)
        default: return Color(0xafafaf, 0x565656)
        }
    }
}

enum Motion {
    static let fast = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.14)
    static let page = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.18)
    static let slide = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)
    static let ink = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.60)
    static var arrival: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity)
    }
}
private struct Enter: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var visible = false
    let delay: Double
    func body(content: Content) -> some View {
        content.opacity(visible || reduce ? 1 : 0.28).offset(y: visible || reduce ? 0 : 5)
            .onAppear { withAnimation(reduce ? nil : Motion.page.delay(delay)) { visible = true } }
    }
}
extension View {
    func arrive(_ delay: Double = 0) -> some View { modifier(Enter(delay: delay)) }
    func box(_ radius: CGFloat = 8, color: Color = .edge) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(color).allowsHitTesting(false))
    }
    func type(_ size: CGFloat = 14, _ weight: Font.Weight = .regular, _ color: Color = .ink) -> some View {
        font(.system(size: size, weight: weight)).foregroundStyle(color)
    }
    func field(_ height: CGFloat = 32) -> some View {
        textFieldStyle(.plain).padding(.horizontal, 10).frame(minHeight: height).background(
            Color.paper, in: RoundedRectangle(cornerRadius: 6)
        ).box(6, color: .border)
    }
    func bodyText(_ size: CGFloat = 14, _ color: Color = .sub) -> some View {
        type(size, .regular, color).lineSpacing(size * 0.23).fixedSize(horizontal: false, vertical: true)
    }
}
struct Rule: View { var body: some View { Rectangle().fill(Color.edge).frame(height: 1) } }
struct Mark: View {
    var size: CGFloat = 28
    var weight: CGFloat = 2.4
    var body: some View {
        Canvas { ctx, rect in
            ctx.scaleBy(x: rect.width / 28, y: rect.height / 28)
            var path = Path()
            path.move(to: .init(x: 3.5, y: 22))
            path.addCurve(
                to: .init(x: 19.5, y: 12.8), control1: .init(x: 4, y: 10.5), control2: .init(x: 13, y: 5))
            path.move(to: .init(x: 11, y: 22.5))
            path.addLine(to: .init(x: 25, y: 22.5))
            path.addEllipse(in: .init(x: 17.4, y: 13.1, width: 6.2, height: 6.2))
            ctx.stroke(path, with: .color(.ink), style: StrokeStyle(lineWidth: weight, lineCap: .round))
        }.frame(width: size, height: size)
    }
}
struct Icon: View {
    let name: String
    let size: CGFloat
    init(_ name: String, _ size: CGFloat = 16) {
        self.name = name
        self.size = size
    }
    @MainActor private static var icons: [String: NSImage] = [:]
    private var icon: NSImage? {
        if let value = Self.icons[name] { return value }
        if let path = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "icons"),
            let img = NSImage(contentsOf: path)
        {
            Self.icons[name] = img
            return img
        }
        return nil
    }
    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: name).font(.system(size: size - 2, weight: .medium))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
struct Pill: View {
    let text: String
    var demo = false
    var color: Color = .sub
    init(_ text: String = "演示", demo: Bool = false, color: Color = .sub) {
        self.text = text
        self.demo = demo || text == "演示"
        self.color = color
    }
    var body: some View {
        Text(text).type(12, .regular, color).lineLimit(1).fixedSize().padding(.horizontal, 7).frame(height: 20)
            .background(demo ? .clear : color.opacity(0.082), in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                if demo {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(
                        Color.border, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
    }
}
struct Bullet: View {
    let row: V
    var hollow: Bool = false
    var small = false
    var color: Color { .track(row.line.s) }
    var textColor: Color {
        Color(["teal", "magenta", "orange"].contains(row.line.s) ? 0x1a1c1f : 0xffffff, 0x0d0d0d)
    }
    var body: some View {
        Text(row.code.s).type(11, .semibold, hollow ? .ink : textColor).lineLimit(1).minimumScaleFactor(0.72)
            .frame(width: small ? 36 : 46, height: 20).background(hollow ? Color.paper : color, in: Capsule())
            .overlay(Capsule().strokeBorder(color, lineWidth: 1.75).allowsHitTesting(false))
    }
}
struct Tap: ButtonStyle {
    enum Kind { case row, primary, secondary, quiet, negative, ghost, destructive }
    var kind: Kind = .secondary
    var small = false
    var selected = false
    init(_ kind: Kind = .secondary, small: Bool = false, selected: Bool = false) {
        self.kind = kind
        self.small = small
        self.selected = selected
    }
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var over = false
    var color: Color {
        switch kind {
        case .primary: return .float
        case .destructive: return .white
        case .negative: return .alert
        case .quiet, .ghost: return over ? .ink : .sub
        default: return .ink
        }
    }
    var fill: Color {
        if kind == .primary { return Color.ink.opacity(over ? 0.9 : 1) }
        if kind == .destructive { return Color(0xba2623, 0xb92029) }
        if selected { return .current }
        return over && enabled && kind != .quiet ? .hover : .clear
    }
    func makeBody(configuration: Configuration) -> some View {
        let row = kind == .row
        let light = kind == .quiet || kind == .negative
        return configuration.label
            .font(.system(size: row ? 14 : 13, weight: row || light ? .regular : .medium))
            .lineLimit(row ? nil : 1)
            .foregroundStyle(color)
            .padding(.horizontal, row ? 0 : light ? 0 : kind == .ghost ? 6 : small ? 10 : 13)
            .frame(minHeight: row ? nil : small || light ? 28 : 32)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if kind == .secondary && !selected {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(over ? Color.dim : Color.border)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle()).opacity(enabled ? configuration.isPressed ? 0.74 : 1 : 0.5)
            .offset(y: configuration.isPressed && !reduce ? 1 : 0)
            .onHover { over = $0 }
            .animation(reduce ? nil : Motion.fast, value: over)
            .animation(reduce ? nil : Motion.fast, value: configuration.isPressed)
    }
}
struct IconButton: View {
    let icon: String, title: String, action: () -> Void
    init(_ icon: String, _ title: String, _ action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) { Icon(icon).frame(width: 20, height: 24) }.buttonStyle(Tap(.ghost)).help(title)
            .accessibilityLabel(title)
    }
}
struct WebLink: View {
    let label: String, url: String
    var body: some View {
        if let dest = url.linkURL {
            Link(destination: dest) {
                HStack(spacing: 4) {
                    Text(label).underline()
                    Icon("external", 13)
                }.type(12, .regular, .sub)
            }.buttonStyle(.plain).help(url)
        }
    }
}
struct Splash: View {
    let title: String
    var note: String = ""
    var sample = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(title).type(24, .semibold)
                if sample { Pill() }
            }
            if !note.isEmpty { Text(note).bodyText().frame(maxWidth: 644, alignment: .leading) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct Head: View {
    let title: String
    var body: some View { Text(title).type(16, .semibold) }
}
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 56)
                .frame(maxWidth: 1056, alignment: .leading).frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
struct Callout<Content: View>: View {
    let note: String
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 16) {
            Text(note).bodyText().frame(maxWidth: .infinity, alignment: .leading)
            content
        }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color.rail, in: RoundedRectangle(cornerRadius: 8))
    }
}
struct GuestLogin: View {
    let m: Workspace
    var body: some View {
        Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary)).qa("login")
    }
}
struct Gated: View {
    let m: Workspace
    var body: some View {
        HStack(spacing: 16) {
            Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary)).qa("gate-login")
            Button("隐私政策") { m.navigate(.privacy) }.buttonStyle(Tap(.quiet))
        }
    }
}
struct Rows: Layout {
    var gap: CGFloat = 8
    private func arrange(_ width: CGFloat, subviews: Subviews) -> ([CGPoint], CGSize) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var h: CGFloat = 0
        var w: CGFloat = 0
        var positions = [CGPoint]()
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += h + gap
                h = 0
            }
            positions.append(.init(x: x, y: y))
            x += size.width + gap
            w = max(w, x - gap)
            h = max(h, size.height)
        }
        return (positions, .init(width: min(w, width), height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews: subviews).1
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, arrange(bounds.width, subviews: subviews).0) {
            v.place(
                at: .init(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading,
                proposal: .unspecified)
        }
    }
}

/// Like the Web shell, avoid flashing placeholder bars when the data arrives in under 100 ms.
struct LoadingRows: View {
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                if i > 0 { Rule() }
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.hover).frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(Color.hover).frame(maxWidth: i % 2 == 0 ? 213 : 175).frame(height: 12)
                        Capsule().fill(Color.hover).frame(maxWidth: i % 2 == 0 ? 322 : 260).frame(height: 10)
                    }
                    Spacer()
                    Capsule().fill(Color.hover).frame(width: 65, height: 12)
                }.frame(height: 65).padding(.horizontal, 20)
            }
        }.box().opacity(shown ? 1 : 0).accessibilityElement(children: .ignore).accessibilityLabel(label)
            .task {
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { withAnimation(reduce ? nil : Motion.page) { shown = true } }
            }
    }
}
