import Foundation

struct LocalModel: Decodable, Identifiable {
  var id: String, path: String, arch: String
  var weight: Double, vision: Bool, context: Int, added: Double, shared: Bool
}

struct Entry: Decodable, Identifiable {
  let id: String, spec: String, tag: String, purpose: String, revision: String, vision: Bool,
    size: Double
  var pretty: String {
    id.replacingOccurrences(of: "-4bit", with: "").replacingOccurrences(of: "-Instruct", with: "")
  }
}

enum CatalogFilter: String, CaseIterable {
  case all = "全部", ready = "可下载", vision = "图文", text = "纯文本", resume = "可续传"
}

struct ModelOption: Identifiable {
  enum State: Int {
    case resume, available, noSpace, tooLarge, installed
  }
  let entry: Entry
  let need: Double
  let space: Double?
  let state: State
  var id: String { entry.id }
  var canDownload: Bool { state == .available || state == .resume }

  func matches(_ filter: CatalogFilter, query: String) -> Bool {
    switch filter {
    case .all: break
    case .ready: if !canDownload { return false }
    case .vision: if !entry.vision { return false }
    case .text: if entry.vision { return false }
    case .resume: if state != .resume { return false }
    }
    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || [id, entry.tag, entry.purpose].contains {
      $0.localizedCaseInsensitiveContains(text)
    }
  }
}

/// A single budget decision for the dashboard, catalogue, conversation and benchmark.
struct ModelPlan {
  let usable: [LocalModel]
  let options: [ModelOption]

  init(
    models: [LocalModel], catalog: [Entry], remaining: [String: Double], budget: Double,
    space: Double?
  ) {
    usable = models.filter { $0.weight <= budget }
    let added = Set(models.map(\.id))
    options = catalog.map { entry in
      let need = min(entry.size, max(0, remaining[entry.id] ?? entry.size))
      let state: ModelOption.State
      if added.contains(entry.id) { state = .installed }
      else if entry.size > budget { state = .tooLarge }
      else if need > (space ?? -1) { state = .noSpace }
      else { state = need < entry.size ? .resume : .available }
      return ModelOption(entry: entry, need: need, space: space, state: state)
    }.sorted { a, b in
      if a.state != b.state { return a.state.rawValue < b.state.rawValue }
      if a.need != b.need { return a.need < b.need }
      return a.id < b.id
    }
  }

  func preferred(_ choices: String...) -> LocalModel? {
    for id in choices {
      if let match = usable.first(where: { $0.id == id }) { return match }
    }
    return usable.first
  }

  var starter: ModelOption? { options.first { $0.canDownload } }
}

enum SharingStep: Equatable {
  case addModel, share, key, start, publish, paired
  static func next(
    hasModel: Bool, shared: Bool, hasKey: Bool, started: Bool, exposed: Bool
  ) -> SharingStep {
    if !hasModel { return .addModel }
    if !shared { return .share }
    if !hasKey { return .key }
    if !started { return .start }
    return exposed ? .paired : .publish
  }
}
