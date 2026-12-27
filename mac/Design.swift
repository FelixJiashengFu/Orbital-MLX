import SwiftUI

extension Color {
  init(hex: Int) {
    self.init(
      .sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
      blue: Double(hex & 255) / 255, opacity: 1)
  }
  static let ink = Color(hex: 0x152238)
  static let slate = Color(hex: 0x536680)
  static let muted = Color(hex: 0x617791)
  static let line = Color(hex: 0xDAE2ED)
  static let cobalt = Color(hex: 0x275AE3)
  static let teal = Color(hex: 0x007B66)
  static let bg = Color(hex: 0xF5F7FB)
  static let sidebar = Color(hex: 0xEAF0F8)
  static let peach = Color(hex: 0xAD5124)
  static let danger = Color(hex: 0xBA334B)
}
extension View {
  func paper(_ pad: CGFloat = 18) -> some View {
    self.padding(pad).frame(maxWidth: .infinity, alignment: .leading).background(
      .white, in: RoundedRectangle(cornerRadius: 16, style: .continuous)
    ).overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(
        Color.line.opacity(0.82), lineWidth: 0.85)
    ).shadow(color: .ink.opacity(0.022), radius: 6, y: 3)
  }
  func micro() -> some View {
    self.font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundStyle(Color.muted)
  }
  func desc() -> some View {
    self.font(.system(size: 12.5)).foregroundStyle(Color.slate).lineSpacing(3).fixedSize(
      horizontal: false, vertical: true)
  }
  func field() -> some View {
    self.textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 11).frame(height: 36)
      .background(.white, in: RoundedRectangle(cornerRadius: 9)).overlay(
        RoundedRectangle(cornerRadius: 9).stroke(Color.line))
  }
  func mono(_ size: CGFloat = 12) -> some View {
    self.font(.system(size: size, design: .monospaced)).textSelection(.enabled)
  }
  func fitOne() -> some View { self.lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle) }
  func overlayLine() -> some View {
    self.overlay(alignment: .bottom) { Rectangle().frame(height: 0.8).foregroundStyle(Color.line) }
  }
}
struct CommandStyle: ButtonStyle {
  var primary = false
  var red = false
  var compact = false
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    let ink: Color = red ? .danger : .cobalt
    return configuration.label
      .font(.system(size: compact ? 12 : 13, weight: .medium))
      .foregroundStyle(primary ? Color.white : (red ? .danger : .ink))
      .padding(.horizontal, compact ? 10 : 14).frame(height: compact ? 30 : 36)
      .background(
        primary ? ink : Color.white,
        in: RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: compact ? 8 : 10).stroke(
          primary ? ink : Color.line, lineWidth: 0.9)
      )
      .shadow(color: (primary ? ink : Color.ink).opacity(primary ? 0.11 : 0.025), radius: 3, y: 2)
      .opacity(!enabled ? 0.43 : configuration.isPressed ? 0.65 : 1)
      .contentShape(Rectangle())
  }
}
struct Action: View {
  var title: String
  var icon: String
  var primary = false
  var red = false
  var compact = false
  let action: () -> Void
  init(
    _ title: String, _ icon: String = "", primary: Bool = false, red: Bool = false,
    compact: Bool = false, action: @escaping () -> Void
  ) {
    self.title = title
    self.icon = icon
    self.primary = primary
    self.red = red
    self.compact = compact
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        if !icon.isEmpty {
          Image(systemName: icon).font(.system(size: compact ? 11 : 12, weight: .semibold))
        }
        Text(title).lineLimit(1)
      }.fixedSize()
    }.buttonStyle(CommandStyle(primary: primary, red: red, compact: compact))
  }
}
struct Tiny: View {
  var icon: String
  var name: String
  var color: Color = .slate
  let action: () -> Void
  init(_ icon: String, _ name: String, _ color: Color = .slate, _ action: @escaping () -> Void) {
    self.icon = icon
    self.name = name
    self.color = color
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(color).frame(
        width: 29, height: 29
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).help(name).accessibilityLabel(name)
  }
}
struct StatusPill: View {
  var text: String
  var color: Color
  var dot: Bool
  init(_ text: String, _ color: Color = .teal, dot: Bool = false) {
    self.text = text
    self.color = color
    self.dot = dot
  }
  var body: some View {
    HStack(spacing: 5) {
      if dot { Circle().fill(color).frame(width: 6, height: 6) }
      Text(text).font(.system(size: 11.2, weight: .medium))
    }.foregroundStyle(color).padding(.horizontal, 9).frame(height: 23).background(
      color.opacity(0.095), in: Capsule()
    ).fixedSize()
  }
}
struct Heading: View {
  let name: String, sub: String
  init(_ name: String, _ sub: String = "") {
    self.name = name
    self.sub = sub
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
      if !sub.isEmpty { Text(sub).desc() }
    }
  }
}
struct Strip: View {
  let symbol: String, content: String
  var color: Color
  init(_ content: String, _ symbol: String = "info.circle", _ color: Color = .cobalt) {
    self.symbol = symbol
    self.content = content
    self.color = color
  }
  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Image(systemName: symbol).foregroundStyle(color).font(.system(size: 14, weight: .medium))
      Text(content).desc()
    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).background(
      color.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
  }
}
struct CopyRow: View {
  @EnvironmentObject var c: Controller
  let name: String, value: String
  init(_ name: String, _ value: String) {
    self.name = name
    self.value = value
  }
  var body: some View {
    HStack(spacing: 10) {
      Text(name).foregroundStyle(Color.slate).font(.system(size: 12, weight: .medium)).frame(
        width: 79, alignment: .leading)
      Text(value).mono(12.1).foregroundStyle(Color.ink).lineLimit(2).truncationMode(.middle)
      Spacer(minLength: 0)
      Tiny("doc.on.doc", "复制" + name, .cobalt) { c.paste(value) }
    }.padding(.horizontal, 11).padding(.vertical, 4).background(
      Color.bg, in: RoundedRectangle(cornerRadius: 9))
  }
}
struct SectionTitle<T: View>: View {
  let name: String
  let trailing: T
  init(_ name: String, @ViewBuilder _ trailing: () -> T) {
    self.name = name
    self.trailing = trailing()
  }
  var body: some View {
    HStack {
      Text(name).font(.system(size: 16, weight: .semibold))
      Spacer()
      trailing
    }
  }
}
struct StatTile: View {
  let label: String, value: String, caption: String, icon: String
  var color: Color = .cobalt
  var fill: Double?
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(color)
        Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.slate)
      }
      Text(value).font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
        .fitOne()
      Text(caption).font(.system(size: 11.5)).foregroundStyle(Color.muted).fitOne()
      GeometryReader { g in
        Capsule().fill(Color.line.opacity(0.55)).overlay(alignment: .leading) {
          Capsule().fill(color).frame(width: g.size.width * max(0, min(1, fill ?? 0)))
        }
      }.frame(height: 4).opacity(fill == nil ? 0 : 1)
    }.paper(15)
  }
}
struct Logotype: View {
  var body: some View {
    HStack(spacing: 10) {
      Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
        width: 43, height: 43)
      VStack(alignment: .leading, spacing: 0) {
        Text("Orbital").font(.system(size: 20, weight: .bold, design: .rounded))
        Text("MLX · PRIVATE").font(.system(size: 9, weight: .semibold, design: .monospaced))
          .tracking(0.95).foregroundStyle(Color.muted).fixedSize()
      }
    }
  }
}
struct MiniChart: View {
  var data: [Double]
  var color: Color = .teal
  var body: some View {
    Canvas { c, sz in
      guard data.count >= 2 else { return }
      let w = sz.width
      let h = sz.height
      var path = Path()
      let p = data.enumerated().map {
        CGPoint(
          x: w * CGFloat($0.offset) / CGFloat(data.count - 1),
          y: h * (1.0 - max(0, min(100, $0.element)) / 100.0))
      }
      path.addLines(p)
      c.stroke(
        path, with: .color(color),
        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
      path.addLine(to: CGPoint(x: w, y: h))
      path.addLine(to: CGPoint(x: 0, y: h))
      path.closeSubpath()
      c.fill(
        path,
        with: .linearGradient(
          Gradient(colors: [color.opacity(0.22), color.opacity(0.02)]), startPoint: .zero,
          endPoint: CGPoint(x: 0, y: h)))
    }
  }
}
/// A perspective drawing of the computer, built entirely from native shapes.
struct StudioArt: View {
  var body: some View {
    Canvas { g, size in
      g.scaleBy(x: size.width / 350, y: size.height / 206)
      for i in 0..<16 {
        var w = Path()
        let y = CGFloat(i) * 7
        w.move(to: CGPoint(x: -120, y: 140 + y))
        w.addCurve(
          to: CGPoint(x: 375, y: -24 + y), control1: CGPoint(x: 20, y: 20 + y),
          control2: CGPoint(x: 200, y: 202 + y))
        g.stroke(w, with: .color(Color(hex: 0x85B8FF).opacity(0.27)), lineWidth: 0.6)
      }
      let s = CGRect(x: 48, y: 137, width: 249, height: 34)
      g.fill(Path(ellipseIn: s), with: .color(.black.opacity(0.24)))
      g.fill(
        Path(roundedRect: CGRect(x: 69, y: 120, width: 208, height: 37), cornerRadius: 13),
        with: .linearGradient(
          Gradient(colors: [.black, Color(hex: 0x68717E), .black]),
          startPoint: CGPoint(x: 69, y: 120), endPoint: CGPoint(x: 277, y: 120)))
      for i in 0..<96 {
        g.fill(
          Path(CGRect(x: 74 + CGFloat(i) * 2.06, y: 142, width: 1, height: 13)),
          with: .color(.black.opacity(0.63)))
      }
      var front = Path()
      front.move(to: CGPoint(x: 44, y: 77))
      front.addLine(to: CGPoint(x: 302, y: 77))
      front.addLine(to: CGPoint(x: 302, y: 138))
      front.addQuadCurve(to: CGPoint(x: 289, y: 147), control: CGPoint(x: 301, y: 147))
      front.addLine(to: CGPoint(x: 57, y: 147))
      front.addQuadCurve(to: CGPoint(x: 44, y: 138), control: CGPoint(x: 44, y: 147))
      front.closeSubpath()
      let silver: [Gradient.Stop] = [
        (0, 0x8491A5), (0.022, 0xF9FBFF), (0.09, 0xD7DEE7), (0.60, 0xBAC6D6), (0.92, 0xD2DBE8),
        (0.976, 0xF6FAFF), (1, 0x8391A4),
      ].map { Gradient.Stop(color: Color(hex: $0.1), location: $0.0) }
      g.fill(
        front,
        with: .linearGradient(
          Gradient(stops: silver), startPoint: CGPoint(x: 44, y: 0), endPoint: CGPoint(x: 302, y: 0)
        ))
      var top = Path()
      top.move(to: CGPoint(x: 44, y: 78))
      top.addQuadCurve(to: CGPoint(x: 53, y: 68), control: CGPoint(x: 44, y: 73))
      top.addLine(to: CGPoint(x: 87, y: 46))
      top.addQuadCurve(to: CGPoint(x: 105, y: 42), control: CGPoint(x: 93, y: 42))
      top.addLine(to: CGPoint(x: 242, y: 42))
      top.addQuadCurve(to: CGPoint(x: 258, y: 46), control: CGPoint(x: 252, y: 42))
      top.addLine(to: CGPoint(x: 293, y: 68))
      top.addQuadCurve(to: CGPoint(x: 302, y: 78), control: CGPoint(x: 302, y: 73))
      top.addQuadCurve(to: CGPoint(x: 282, y: 82), control: CGPoint(x: 300, y: 82))
      top.addLine(to: CGPoint(x: 64, y: 82))
      top.addQuadCurve(to: CGPoint(x: 44, y: 78), control: CGPoint(x: 47, y: 82))
      g.fill(
        top,
        with: .linearGradient(
          Gradient(colors: [Color(hex: 0xBDCBE1), Color(hex: 0xEFF4FF)]),
          startPoint: CGPoint(x: 0, y: 42), endPoint: CGPoint(x: 0, y: 82)))
      g.stroke(top, with: .color(.white.opacity(0.8)), lineWidth: 0.55)
      for x in [81.0, 97.0] {
        g.fill(
          Path(roundedRect: CGRect(x: x, y: 121, width: 3.5, height: 10.5), cornerRadius: 1.8),
          with: .color(Color(hex: 0x192531)))
      }
      g.fill(
        Path(roundedRect: CGRect(x: 117, y: 125, width: 34, height: 3), cornerRadius: 1.5),
        with: .color(Color(hex: 0x253040)))
      g.fill(Path(ellipseIn: CGRect(x: 258, y: 124, width: 4, height: 4)), with: .color(.white))
      g.draw(
        Text("M5   MAX     ·     40  GPU     ·     64  GB").font(
          .system(size: 10, weight: .semibold, design: .monospaced)
        ).foregroundStyle(Color.white.opacity(0.84)), at: CGPoint(x: 174, y: 183))
    }
  }
}
