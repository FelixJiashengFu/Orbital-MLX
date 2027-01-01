import Foundation
import SwiftUI

// Only built in the macOS test executable. No process launch, keychain or network.
final class Bridge {
  static var sent = [JSON]()
  var onEvent: ((Data) -> Void)?
  var onExit: (() -> Void)?
  func launch(_ folder: URL) throws { preconditionFailure("No engine in this test") }
  func waitForExit() {}
  func post(_ packet: JSON) { Self.sent.append(packet) }
}

@main
enum ControllerTests {
  @MainActor static func main() {
    let c = Controller(home: FileManager.default.temporaryDirectory, isTest: true)
    let metrics: JSON = [
      "device": ["name": "Fixture", "chip": "Apple", "ram": 1000, "clusters": []] as JSON,
      "chip": "Apple", "platform": "15", "cpu": 8, "ram": 1000, "used": 100, "swap": 0,
      "free": 100, "rss": 10, "cpuUsage": 0, "budget": 400, "activeBytes": 0, "loaded": "",
      "phase": "idle", "queue": 0, "running": "", "time": 0,
    ]
    var state: JSON = [
      "event": "state", "metrics": metrics, "keys": [], "stats": [], "bench": 0,
      "localURL": "", "networkURL": "", "fingerprint": "", "connected": false, "airURL": "",
      "bridgeURL": "", "airModels": [], "context": 4096, "recommended": 4096, "automatic": true,
      "ttl": 15, "rpm": 30, "folder": "/tmp", "net": [], "shareHardware": false,
      "active": [], "remaining": [:], "models": [],
    ]
    func receive(_ packet: JSON) {
      c.receive(try! JSONSerialization.data(withJSONObject: packet))
    }
    receive(state)
    precondition(c.fatal.isEmpty && !c.canChat && Bridge.sent.isEmpty)
    state["models"] = [500, 100].map { size -> JSON in
      [
        "id": "m\(size)", "path": "fixture", "arch": "test", "weight": size, "vision": true,
        "added": 1, "shared": false, "context": 4096,
      ]
    }
    receive(state)
    precondition(c.model == "m100" && c.canChat && !c.snap!.started)
    let previousEditor = c.draftBinding
    c.clearChat()
    previousEditor.wrappedValue = "discarded edit"
    precondition(c.draft.isEmpty)
    c.draft = "local only"
    c.attachment = Attachment(name: "local.txt", content: "local attachment", image: false)
    c.ask()
    let first = c.chatID
    precondition(c.generating && Bridge.sent.count == 1)
    precondition(Bridge.sent[0]["op"] as? String == "chat")
    receive(["event": "token", "id": first, "text": "partial"])
    receive(["event": "complete", "id": first, "finish": "cancelled"])
    precondition(c.transcript.last!.incomplete && !c.generating)
    c.draft = "next"
    c.retryChat()
    let second = c.chatID
    precondition(second != first && c.draft == "next" && c.transcript.count == 2)
    receive(["event": "token", "id": first, "text": "late"])
    precondition(c.transcript.last!.text.isEmpty)
    receive(["event": "failure", "id": second, "action": "chat", "message": "interrupted"])
    c.editLastQuestion()
    precondition(c.confirm != nil && c.draft == "next")
    c.confirm!.handler()
    c.confirm = nil
    precondition(c.draft == "local only" && c.attachment?.name == "local.txt")
    c.peerPin = String(repeating: "a", count: 64)
    c.peerURL = "https://example.invalid/v1"
    c.connect()
    state["connected"] = true
    state["airURL"] = c.peerURL
    state["airModels"] = [
      ["id": "r", "vision": false, "loaded": false, "context_window": 4096, "weight_bytes": 1] as JSON
    ]
    receive(state)
    receive(["event": "ok", "action": "connect", "id": Bridge.sent.last!["id"]!])
    let localEditor = c.draftBinding
    c.chatFrom(.air)
    localEditor.wrappedValue = "late local edit"
    precondition(c.canChat && c.draft.isEmpty && c.attachment == nil)
    c.draft = "remote"
    c.ask()
    let packet = Bridge.sent.last!
    precondition(packet["via"] as? String == "air")
    let messages = packet["messages"] as! [JSON]
    precondition(messages.count == 1 && messages[0]["content"] as? String == "remote")
    receive(["event": "token", "id": c.chatID, "text": "ok"])
    receive(["event": "complete", "id": c.chatID, "finish": "stop"])
    state["connected"] = false
    state["airModels"] = []
    receive(state)
    precondition(!c.canChat && c.transcript.count == 2)
    let remoteEditor = c.draftBinding
    c.chatFrom(.studio)
    remoteEditor.wrappedValue = "late remote edit"
    precondition(c.draft == "local only" && c.attachment?.name == "local.txt")
    c.peerPin = String(repeating: "b", count: 64)
    c.connect()
    precondition(c.confirm != nil)
    c.confirm!.handler()
    receive(["event": "failure", "action": "connect", "id": Bridge.sent.last!["id"]!, "message": "offline"])
    precondition(c.sessions.remote.transcript.count == 2)
    c.note = nil
    c.confirm = nil
    c.peerPin = String(repeating: "a", count: 64)
    c.chatFrom(.air)
    c.connect()
    precondition(c.confirm == nil)
    state["connected"] = true
    state["airModels"] = [
      ["id": "r", "vision": false, "loaded": false, "context_window": 4096, "weight_bytes": 1] as JSON
    ]
    receive(state)
    precondition(!c.canChat)
    receive(["event": "ok", "action": "connect", "id": Bridge.sent.last!["id"]!])
    precondition(c.canChat && c.transcript.count == 2)
    state["connected"] = false
    receive(state)
    c.peerPin = String(repeating: "b", count: 64)
    c.connect()
    c.confirm!.handler()
    state["connected"] = true
    receive(state)
    precondition(!c.canChat && c.transcript.count == 2)
    receive(["event": "ok", "action": "connect", "id": Bridge.sent.last!["id"]!])
    remoteEditor.wrappedValue = "previous host"
    precondition(c.canChat && !c.sessions.remote.hasContent)
    c.chatFrom(.studio)
    precondition(c.draft == "local only" && c.attachment?.name == "local.txt")
    c.ask()
    receive(["event": "fatal", "message": "test interruption"])
    precondition(!c.generating && c.transcript.last!.incomplete)
    print("PASS macOS controller event routing, retry, host switching and crash recovery")
  }
}
