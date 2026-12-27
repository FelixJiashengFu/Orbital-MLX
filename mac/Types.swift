import AppKit
import CryptoKit
import PDFKit
import Security
import SwiftUI
import UniformTypeIdentifiers

typealias JSON = [String: Any]
func gb(_ n: Double, digits: Int = 1) -> String {
  String(format: "%.*f", digits, n / 1_000_000_000) + " GB"
}
func gib(_ n: Double) -> String {
  String(format: "%.1f", n / 1_073_741_824) + " GiB"
}
func decimal(_ n: Double, _ count: Int = 1) -> String { String(format: "%.*f", count, n) }
func moment(_ n: Double) -> String {
  guard n > 0 else { return "尚未使用" }
  let f = DateFormatter()
  f.dateFormat = "MM-dd  HH:mm"
  return f.string(from: Date(timeIntervalSince1970: n))
}
struct Metrics: Decodable {
  let device: LocalHardware
  let diskTotal: Double?, diskReserve: Double?
  let chip: String, platform: String
  let cpu: Int
  let ram: Double, used: Double, swap: Double, free: Double, rss: Double
  let cpuUsage: Double, budget: Double, activeBytes: Double
  let loaded: String, phase: String, queue: Int, running: String, time: Double
  var phaseName: String {
    ["idle": "等待模型", "loading": "载入权重", "prefill": "处理输入", "decoding": "生成中", "ready": "已就绪"][phase]
      ?? "准备中"
  }
}
struct LocalModel: Decodable, Identifiable {
  var id: String, path: String, arch: String
  var weight: Double, vision: Bool, context: Int, added: Double, shared: Bool
}
struct RemoteModel: Decodable, Identifiable {
  var id: String, vision: Bool, loaded: Bool, context_window: Int, weight_bytes: Double
}
struct KeyItem: Decodable, Identifiable {
  var id: String, label: String, hint: String, created: Double, last: Double
}
struct RequestStat: Decodable, Identifiable {
  var id: String, created: Double, model: String, source: String, status: String
  var tokens: Int, prompt: Int, first: Double, tps: Double, peak: Double, load: Double,
    seconds: Double, wait: Double
  var stateName: String {
    ["stop": "完成", "length": "达到上限", "cancelled": "已取消", "error": "失败"][status] ?? status
  }
}
struct Active: Decodable, Identifiable {
  let id: String, model: String, created: Double, running: Bool
}
struct Interface: Decodable, Identifiable {
  let ip: String, name: String
  var id: String { ip }
}
struct Download: Decodable {
  let id: String, done: Double, total: Double, file: String
  var ratio: Double { total > 0 ? min(1, done / total) : 0 }
}
struct Measurement: Decodable {
  let model: String, chip: String, created: Double, first: Double, tps: Double, tokens: Int,
    peak: Double, seconds: Double, warmup: Double
}
struct Snapshot: Decodable {
  let bench: Int, benchmark: Measurement?
  let metrics: Metrics, models: [LocalModel], keys: [KeyItem], stats: [RequestStat]
  let localURL: String, networkURL: String, fingerprint: String
  let connected: Bool, airURL: String, bridgeURL: String, airModels: [RemoteModel]
  let context: Int, rpm: Int, ttl: Int, folder: String, net: [Interface]
  let automatic: Bool, recommended: Int, shareHardware: Bool
  let peerDevice: PeerHardware?
  let remaining: [String: Double]
  let progress: Download?, active: [Active]
  var started: Bool { !localURL.isEmpty }
  var exposed: Bool { !networkURL.isEmpty }
  var shared: [LocalModel] { models.filter(\.shared) }
}
struct Entry: Decodable, Identifiable {
  let id: String, spec: String, tag: String, purpose: String, revision: String, vision: Bool,
    size: Double
  var pretty: String {
    id.replacingOccurrences(of: "-4bit", with: "").replacingOccurrences(of: "-Instruct", with: "")
  }
}
enum Page: String, CaseIterable {
  case home = "工作站"
  case models = "模型库"
  case access = "密钥与直连"
  case events = "用量记录"
  case remote = "连接主机"
  case chat = "对话"
  case settings = "设置"
  var icon: String {
    switch self {
    case .home: return "desktopcomputer"
    case .models: return "square.stack.3d.up"
    case .access: return "key.horizontal"
    case .events: return "waveform.path.ecg"
    case .remote: return "laptopcomputer"
    case .chat: return "bubble.left.and.bubble.right"
    case .settings: return "slider.horizontal.3"
    }
  }
}
enum Role: String {
  case studio = "本机"
  case air = "远程"
}
struct ChatItem: Identifiable {
  var id = UUID()
  var user: Bool, text: String
  var attachment: Attachment?
  var footer: String = ""
  var incomplete = false
}
struct Attachment {
  var name: String
  var content: String
  var image: Bool
}
struct Issued: Identifiable {
  var id = UUID()
  let label: String, key: String
}
struct PairData: Codable {
  var format = "orbital-pair-1"
  var url: String, fingerprint: String
}
struct Confirmation: Identifiable {
  let id = UUID()
  let title: String, detail: String, action: String
  var destructive = false
  var handler: () -> Void
}
struct AlertNote: Identifiable {
  let id = UUID()
  var message: String
}
struct AppFailure: LocalizedError {
  var message: String
  init(_ msg: String) { message = msg }
  var errorDescription: String? { message }
}
enum VaultKey {
  static let service = "local.orbital.mlx.peer"
  static func query(_ pin: String) -> JSON {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: pin.lowercased().filter { $0.isHexDigit },
      kSecAttrSynchronizable as String: false,
    ]
  }
  static func save(_ raw: String, pin: String) throws {
    var q = query(pin)
    let value = Data(raw.utf8)
    q[kSecValueData as String] = value
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    var rc = SecItemAdd(q as CFDictionary, nil)
    if rc == errSecDuplicateItem {
      rc = SecItemUpdate(query(pin) as CFDictionary, [kSecValueData: value] as CFDictionary)
    }
    guard rc == errSecSuccess else { throw AppFailure("已连接，但未能保存到钥匙串。下次请重新输入密钥。") }
  }
  static func read(_ pin: String) throws -> String {
    var q = query(pin)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data, let secret = String(data: data, encoding: .utf8)
    else {
      throw AppFailure("钥匙串里找不到这个指纹对应的密钥。")
    }
    return secret
  }
  static func erase(_ pin: String) throws {
    let rc = SecItemDelete(query(pin) as CFDictionary)
    guard rc == errSecSuccess || rc == errSecItemNotFound else {
      throw AppFailure("未能从钥匙串中移除，请在“钥匙串访问”里检查。")
    }
  }
}
enum FileInput {
  static func load(_ url: URL) throws -> Attachment {
    let suffix = url.pathExtension.lowercased()
    let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard n <= 50 * 1024 * 1024 else { throw AppFailure("附件大于 50 MB，请先拆分。") }
    let name = url.lastPathComponent
    if ["png", "jpg", "jpeg", "webp", "heic"].contains(suffix) {
      guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let img = CGImageSourceCreateThumbnailAtIndex(
          src, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1400,
          ] as CFDictionary),
        let data = NSBitmapImageRep(cgImage: img).representation(
          using: .jpeg, properties: [.compressionFactor: 0.9])
      else {
        throw AppFailure("无法解码图片。")
      }
      return Attachment(
        name: name, content: "data:image/jpeg;base64," + data.base64EncodedString(), image: true)
    }
    var t = ""
    if suffix == "pdf" {
      guard let doc = PDFDocument(url: url), !doc.isLocked else {
        throw AppFailure("不能读取加密或损坏的 PDF。")
      }
      guard doc.pageCount <= 100 else { throw AppFailure("请选择不超过 100 页的 PDF 片段。") }
      for i in 0..<doc.pageCount {
        if let s = doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
          !s.isEmpty
        {
          t += "[PDF 第 \(i+1) 页]\n" + s + "\n"
        }
        if t.utf8.count > 320000 { break }
      }
      if t.isEmpty { throw AppFailure("未提取到 PDF 文字。扫描页请截成图片，改用图文模型。") }
    } else {
      guard n <= 320000, let str = try? String(contentsOf: url, encoding: .utf8) else {
        throw AppFailure("请选择 UTF-8 文本或更短的片段。")
      }
      t = str
    }
    guard t.utf8.count <= 320000 else { throw AppFailure("附件文字太长，请提取相关页或段落。") }
    return Attachment(name: name, content: t, image: false)
  }
}
typealias LocalState<T> = SwiftUI.State<T>
