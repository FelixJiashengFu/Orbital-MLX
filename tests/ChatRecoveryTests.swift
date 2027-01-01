import Foundation

@main
enum ChatRecoveryTests {
  static func main() throws {
    let image = Attachment(name: "spectrum.jpg", content: "data:image/jpeg;base64,YWJj", image: true)
    let doc = Attachment(name: "notes.txt", content: "source text", image: false)
    let completed = [
      ChatItem(user: true, text: "read", attachment: doc),
      ChatItem(user: false, text: "result"),
    ]
    let interrupted = [
      ChatItem(user: true, text: "check image", attachment: image),
      ChatItem(user: false, text: "partial", footer: "已停止", incomplete: true),
    ]
    let next = ChatItem(user: true, text: "new question")
    let context = ChatContext(completed + interrupted)

    var sessions = Conversations()
    sessions.current.transcript = completed
    sessions.current.draft = "local draft"
    sessions.current.attachment = doc
    sessions.didVerify("first")
    sessions.role = .air
    precondition(!sessions.current.hasContent)
    sessions.current.attachment = image
    sessions.current.draft = "peer draft"
    sessions.current.temperature = 1.0
    sessions.role = .studio
    precondition(sessions.current.draft == "local draft" && sessions.current.temperature == 0.3)
    precondition(sessions.current.attachment?.name == doc.name && sessions.current.transcript.count == 2)
    precondition(!sessions.needsConfirmation(for: "first"))
    precondition(sessions.needsConfirmation(for: "another"))
    sessions.didVerify("first")
    precondition(sessions.remote.draft == "peer draft" && sessions.remote.attachment?.image == true)
    sessions.didVerify("another")
    precondition(!sessions.remote.hasContent && sessions.current.draft == "local draft")
    precondition(sessions.verifiedPin == "another")

    // The interrupted question and image must not leak into an unrelated request.
    let messages = try context.messages(
      for: next, system: "instructions", vision: false, window: 4096, maxTokens: 512)
    precondition(messages.compactMap { $0["role"] as? String } == ["system", "user", "assistant", "user"])
    let source = messages[1]["content"] as! String
    precondition(source.contains("<document>\nsource text\n</document>") && source.hasSuffix("read"))
    precondition(messages[2]["content"] as? String == "result")
    precondition(messages[3]["content"] as? String == next.text)

    // Explicit retry resends the original question and image exactly once.
    let original = context.interruptedQuestion!
    precondition(original.id == interrupted[0].id && original.attachment?.name == image.name)
    let retry = try context.messages(
      for: original, system: "", vision: true, window: nil, maxTokens: 128)
    precondition(retry.count == 3)
    let content = retry[2]["content"] as! [[String: Any]]
    precondition((content[0]["image_url"] as? [String: String])?["url"] == image.content)
    precondition(content[1]["text"] as? String == original.text)
    precondition(ChatContext(interrupted + completed).interruptedQuestion == nil)
    precondition(ChatContext([]).interruptedQuestion == nil)
    precondition(ChatContext([next]).interruptedQuestion == nil)

    let withImage = [original, ChatItem(user: false, text: "done")]
    let two = ChatContext(withImage + interrupted + withImage)
    precondition(two.issue(attachment: image, vision: true, window: nil, maxTokens: 128) == .images)
    precondition(two.issue(attachment: nil, vision: false, window: nil, maxTokens: 128) == .vision)
    precondition(two.issue(attachment: nil, vision: true, window: nil, maxTokens: 128) == nil)
    precondition(context.issue(attachment: nil, vision: false, window: 4096, maxTokens: 4096) == .output)
    let turns = Array(repeating: completed, count: 49).flatMap { $0 }
    let full = try ChatContext(turns + interrupted).messages(
      for: next, system: "system", vision: false, window: nil, maxTokens: 128)
    precondition(full.count == 100)
    precondition(ChatContext(turns + completed).issue(
      attachment: nil, vision: false, window: nil, maxTokens: 128) == .turns)

    let tooLong = ChatItem(user: true, text: String(repeating: "🎓", count: 240_000))
    do {
      _ = try ChatContext([]).messages(
        for: tooLong, system: "x", vision: false, window: nil, maxTokens: 128)
      preconditionFailure("expected a text limit error before sending")
    } catch ChatIssue.text {}
    let draft = "existing\n  code"
    let inserted = ChatContext.insert("review\n", into: draft)
    precondition(inserted == "review\n" + draft)
    precondition(ChatContext.insert("review\n", into: inserted) == inserted)
    print("PASS chat recovery, attachment isolation, prompt limits and draft templates")
  }
}
