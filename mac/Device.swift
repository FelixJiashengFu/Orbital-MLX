import SwiftUI

struct Cluster: Decodable {
  let name: String, cores: Int
  var title: String {
    let cn = ["Performance": "性能核", "Efficiency": "能效核", "Super": "超级核"]
    return "\(cores) " + (cn[name] ?? name)
  }
}

struct LocalHardware: Decodable {
  let name: String, code: String?, chip: String
  let cpu: Int?, gpu: Int?, ram: Double, clusters: [Cluster], metalLimit: Double?,
    systemTotal: Double?
  func coreInfo(gpu fallback: Int?) -> String {
    let fields = [
      cpu.map { "\($0) 核 CPU" }, (gpu ?? fallback).map { "\($0) 核 GPU" },
      systemTotal.map { "系统卷 " + gb($0, digits: 0) },
    ].compactMap { $0 }
    return fields.isEmpty ? "部分硬件信息不可用" : fields.joined(separator: "   ·   ")
  }
}

struct PeerHardware: Decodable {
  let name: String, chip: String, cpu: Int?, gpu: Int?, ram: Double
  var summary: String {
    var fields = [chip, "\(Int(ram/1_073_741_824)) GB"]
    if let cpu { fields.append("\(cpu) 核 CPU") }
    if let gpu { fields.append("\(gpu) 核 GPU") }
    return fields.joined(separator: "  ·  ")
  }
}
func deviceSymbol(_ name: String) -> String {
  let n = name.lowercased()
  if n.hasPrefix("macbook") { return "laptopcomputer" }
  if n.hasPrefix("mac studio") { return "macstudio" }
  if n.hasPrefix("mac mini") { return "macmini" }
  if n.hasPrefix("mac pro") { return "macpro.gen3" }
  if n.hasPrefix("imac") { return "desktopcomputer" }
  return "cpu"
}

struct DeviceDetail: View {
  @EnvironmentObject var c: Controller
  @Environment(\.dismiss) var dismiss
  var h: Metrics, s: Snapshot
  var d: LocalHardware { h.device }
  func fact(_ name: String, _ val: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(name).foregroundStyle(Color.slate).frame(width: 132, alignment: .leading)
      Text(val).fontWeight(.medium).textSelection(.enabled)
      Spacer()
    }.font(.system(size: 13))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(spacing: 15) {
        Image(systemName: deviceSymbol(d.name)).font(.system(size: 30, weight: .medium))
          .foregroundStyle(Color.cobalt).frame(width: 56, height: 56).background(
            Color.cobalt.opacity(0.075), in: RoundedRectangle(cornerRadius: 15))
        Heading(
          d.name, [d.code, "macOS " + h.platform].compactMap { $0 }.joined(separator: "  ·  "))
        Spacer()
        StatusPill("本机", .teal, dot: true)
      }
      Divider()
      fact("芯片", d.chip)
      fact(
        "中央处理器",
        [d.cpu.map { "\($0) 核" } ?? "未报告", d.clusters.map(\.title).joined(separator: " + ")].filter
        { !$0.isEmpty }.joined(separator: "  ·  "))
      fact("图形处理器", (d.gpu ?? c.gpuCores).map { "\($0) 核 GPU" } ?? "系统未报告核数")
      fact("统一内存", gib(d.ram))
      fact("系统卷容量", d.systemTotal.map { gb($0) } ?? "不可用")
      fact("模型存储卷", h.diskTotal.map { gb(h.free) + " 可用   /   " + gb($0) } ?? "未挂载或无读取权限")
      Divider()
      fact("Metal 建议工作集", d.metalLimit.map { gib($0) } ?? "系统未报告")
      fact("权重预算", gib(h.budget))
      fact(
        "上下文上限", "\(s.context/1024)K  ·  " + (s.automatic ? "自动" : "手动，自动建议 \(s.recommended/1024)K")
      )
      Strip("硬件由 macOS 报告。权重预算和窗口是应用估算，实际占用还取决于模型与输入。系统卷容量可能小于标称硬盘容量。", "info.circle")
      HStack {
        if c.busy == "detect" { ProgressView().controlSize(.small) }
        Action("重新识别", "arrow.clockwise") { c.send("detect") { c.notify("已重新读取设备信息。") } }.disabled(
          !c.busy.isEmpty)
        Spacer()
        Action("完成", "checkmark", primary: true) { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.foregroundStyle(Color.ink).padding(27).frame(width: 526).background(Color.white)
      .preferredColorScheme(.light)
  }
}

/// Show a hardware family only when the local system actually identified it.
struct DeviceArt: View {
  let name: String
  var body: some View {
    ZStack {
      Canvas { g, sz in
        g.scaleBy(x: sz.width / 370, y: sz.height / 212)
        for i in 0..<26 {
          var p = Path()
          let y = CGFloat(i) * 5
          p.move(to: CGPoint(x: -85, y: 35 + y))
          p.addCurve(
            to: CGPoint(x: 390, y: 2 + y * 0.67), control1: CGPoint(x: 63, y: 122 + y),
            control2: CGPoint(x: 258, y: 170 + y * 0.8))
          g.stroke(
            p, with: .color(Color(hex: 0x6ACBFF).opacity(0.11 + Double(i) * 0.008)), lineWidth: 0.8)
        }
      }.mask(
        LinearGradient(colors: [.clear, .black, .black], startPoint: .leading, endPoint: .trailing))
      switch deviceSymbol(name) {
      case "macstudio", "macmini":
        StudioArt(mini: deviceSymbol(name) == "macmini").frame(width: 310, height: 188)
      case "laptopcomputer", "desktopcomputer":
        display(laptop: deviceSymbol(name) == "laptopcomputer").frame(width: 322, height: 205)
      default:
        Image(systemName: deviceSymbol(name)).font(.system(size: 97, weight: .ultraLight))
          .foregroundStyle(.white.opacity(0.92))
      }
    }.accessibilityHidden(true)
  }
  func display(laptop: Bool) -> some View {
    Canvas { g, sz in
      g.scaleBy(x: sz.width / 330, y: sz.height / 210)
      let screen =
        laptop
        ? CGRect(x: 47, y: 24, width: 236, height: 150)
        : CGRect(x: 43, y: 20, width: 244, height: 140)
      let silver = Gradient(colors: [
        Color(hex: 0x7A899F), Color(hex: 0xFCFEFF), Color(hex: 0xBCCCDD), Color(hex: 0xEDF5FF),
        Color(hex: 0x75859D),
      ])
      let x0 = CGPoint(x: 11, y: 170)
      let x1 = CGPoint(x: 319, y: 170)
      let shade = GraphicsContext.Shading.linearGradient(silver, startPoint: x0, endPoint: x1)
      g.fill(
        Path(ellipseIn: CGRect(x: laptop ? 22 : 90, y: 173, width: laptop ? 286 : 150, height: 13)),
        with: .color(.black.opacity(0.16)))
      if !laptop {
        g.fill(
          Path(roundedRect: CGRect(x: 136, y: 149, width: 58, height: 32), cornerRadius: 3),
          with: shade)
        g.fill(
          Path(roundedRect: CGRect(x: 120, y: 179, width: 90, height: 4), cornerRadius: 2),
          with: shade)
        g.fill(
          Path(roundedRect: CGRect(x: 43, y: 21, width: 244, height: 144), cornerRadius: 9),
          with: shade)
      }
      let shell = Path(roundedRect: screen, cornerRadius: 10)
      g.fill(shell, with: .color(Color(hex: laptop ? 0x09111D : 0xE8F3FB)))
      g.stroke(shell, with: shade, lineWidth: 1.8)
      let glass = screen.insetBy(dx: 5, dy: 5)
      let face = Path(roundedRect: glass, cornerRadius: 6)
      g.fill(
        face,
        with: .linearGradient(
          Gradient(colors: [Color(hex: 0x101C54), Color(hex: 0x2D5CFA), Color(hex: 0x539DFF)]),
          startPoint: CGPoint(x: 96, y: 37), endPoint: CGPoint(x: 221, y: 160)))
      g.drawLayer { layer in
        layer.clip(to: face)
        for i in 0..<53 {
          let r = CGFloat(i)
          var w = Path()
          w.move(to: CGPoint(x: 36, y: 57 + r * 2))
          w.addCurve(
            to: CGPoint(x: 292, y: 28 + r * 1.6), control1: CGPoint(x: 94, y: 167 + r * 0.9),
            control2: CGPoint(x: 237, y: 8 + r * 3.4))
          layer.stroke(
            w, with: .color(Color(hex: 0x83F9FF).opacity(0.24 + Double(i) * 0.009)), lineWidth: 0.9)
        }
        layer.draw(
          Image(nsImage: NSApplication.shared.applicationIconImage),
          in: CGRect(x: 135, y: laptop ? 68 : 57, width: 60, height: 60))
      }
      if laptop {
        g.fill(
          Path(roundedRect: CGRect(x: 148, y: 26, width: 34, height: 8), cornerRadius: 2.8),
          with: .color(Color(hex: 0x09111D)))
        var foot = Path()
        foot.move(to: CGPoint(x: 12, y: 171))
        foot.addLine(to: CGPoint(x: 318, y: 171))
        foot.addQuadCurve(to: CGPoint(x: 305, y: 181), control: CGPoint(x: 318, y: 181))
        foot.addLine(to: CGPoint(x: 25, y: 181))
        foot.addQuadCurve(to: CGPoint(x: 12, y: 171), control: CGPoint(x: 12, y: 181))
        g.fill(foot, with: shade)
        g.fill(
          Path(roundedRect: CGRect(x: 140, y: 171, width: 50, height: 4.5), cornerRadius: 2.25),
          with: .color(Color(hex: 0x7C92AF)))
      }
    }
  }
}
