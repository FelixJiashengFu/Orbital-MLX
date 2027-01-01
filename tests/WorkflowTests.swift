import Foundation

@main
enum WorkflowTests {
  static func main() {
    func local(_ id: String, _ weight: Double) -> LocalModel {
      LocalModel(
        id: id, path: id, arch: "fixture", weight: weight, vision: false, context: 4096,
        added: 0, shared: false)
    }
    func entry(_ id: String, _ size: Double, vision: Bool = false) -> Entry {
      Entry(
        id: id, spec: "", tag: "测试", purpose: vision ? "检查图片" : "生成摘要", revision: "1",
        vision: vision, size: size)
    }
    let catalog = [
      entry("Large", 101), entry("Vision", 80, vision: true), entry("Text", 25),
      entry("More", 60), entry("Installed", 20),
    ]
    let models = [local("Over", 101), local("Installed", 20), local("Other", 100)]
    func plan(_ space: Double?, _ remaining: [String: Double]) -> ModelPlan {
      ModelPlan(models: models, catalog: catalog, remaining: remaining, budget: 100, space: space)
    }
    let p = plan(25, ["Large": 1, "Vision": 20])
    precondition(p.usable.map(\.id) == ["Installed", "Other"])
    precondition(p.preferred("Over", "Other")?.id == "Other")
    precondition(p.preferred("gone")?.id == "Installed")
    precondition(p.starter?.id == "Vision")
    precondition(p.options.map(\.state) == [.resume, .available, .noSpace, .tooLarge, .installed])
    precondition(p.options.filter { $0.matches(.ready, query: " ") }.count == 2)
    precondition(p.options.filter { $0.matches(.resume, query: "vISiON") }.count == 1)
    precondition(p.options.filter { $0.matches(.vision, query: "图片") }.count == 1)
    precondition(p.options.filter { $0.matches(.text, query: "图片") }.isEmpty)
    precondition(plan(50, [:]).starter?.id == "Text")
    precondition(plan(nil, ["Text": 0]).starter == nil)
    precondition(plan(0, ["Text": 0]).starter?.state == .resume)
    precondition(plan(-1, ["Text": 0]).starter == nil)
    precondition(plan(24, [:]).starter == nil)
    let next = SharingStep.next
    precondition(next(false, false, false, false, false) == .addModel)
    precondition(next(true, false, true, true, true) == .share)
    precondition(next(true, true, false, false, false) == .key)
    precondition(next(true, true, true, false, false) == .start)
    precondition(next(true, true, true, true, false) == .publish)
    precondition(next(true, true, true, true, true) == .paired)
    print("PASS model selection, resume, catalogue filters, budget and sharing readiness")
  }
}
