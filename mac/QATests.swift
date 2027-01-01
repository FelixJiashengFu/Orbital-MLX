#if QA
  import AppKit
  import PDFKit
  extension AppDelegate {
    func testFlow() async {
      let env = ProcessInfo.processInfo.environment
      let root = URL(fileURLWithPath: env["ORBITAL_QA"]!)
      let ctl = controller!
      func delay(_ n: UInt64 = 340) async { try? await Task.sleep(nanoseconds: n * 1_000_000) }
      func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
      func wait(_ condition: () -> Bool) async {
        for _ in 0..<550 {
          if let failure = ctl.note {
            log("FAILED " + failure.message)
            NSApp.terminate(nil)
            return
          }
          if !ctl.fatal.isEmpty {
            log("FATAL " + ctl.fatal)
            NSApp.terminate(nil)
            return
          }
          if condition() { return }
          await delay(100)
        }
        log("FAILED Timeout")
        NSApp.terminate(nil)
      }
      func capture(_ page: Page, _ name: String) async {
        ctl.page = page
        await delay()
        let v = window.contentView!
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        guard let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
          log("FAILED bitmap")
          return
        }
        v.cacheDisplay(in: v.bounds, to: b)
        try? b.representation(using: .png, properties: [:])?.write(
          to: root.appendingPathComponent(name + ".png"))
        log("Snapshot " + name + " " + v.bounds.debugDescription)
      }
      window.orderBack(nil)
      await wait { ctl.snap != nil }
      if let pdf = env["ORBITAL_PDF"] {
        let doc = try! FileInput.load(URL(fileURLWithPath: pdf))
        precondition(doc.content.contains("[PDF 第 1 页]") && doc.content.contains("Studio"))
        log("PASS native PDFKit input")
      }
      let hw = ctl.snap!.metrics.device
      log(
        "HARDWARE " + hw.name + " / " + hw.chip + " / GPU " + String(hw.gpu ?? 0) + " / Metal "
          + String(Int(hw.metalLimit ?? 0)))
      precondition(!hw.name.isEmpty && hw.ram > 0)
      ctl.send("detect")
      await wait { ctl.busy.isEmpty }
      await capture(.home, "01-first")
      ctl.showDetails = true
      await delay(750)
      if let v = window.attachedSheet?.contentView {
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        if let bmp = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
          v.cacheDisplay(in: v.bounds, to: bmp)
          try? bmp.representation(using: .png, properties: [:])?.write(
            to: root.appendingPathComponent("device.png"))
          log("PASS hardware sheet")
        }
      }
      ctl.showDetails = false
      await delay(450)
      await capture(.models, "02-library")
      let target = env["ORBITAL_MODEL"]!
      ctl.send("register", ["path": target])
      await wait { ctl.snap?.models.count == 1 }
      let model = ctl.snap!.models[0].id
      ctl.chatFrom(.studio, select: model)
      precondition(ctl.canChat && !ctl.snap!.started && !ctl.snap!.exposed)
      ctl.draft = "请直接回答，一升等于多少毫升？"
      ctl.maxTokens = 64
      ctl.ask()
      await wait { !ctl.generating }
      precondition(ctl.transcript.last?.incomplete == false && !ctl.snap!.started)
      ctl.draft = "仅本机保留"
      await capture(.chat, "02-native-chat")
      log("PASS native chat without listeners")
      ctl.localPort = "24651"
      ctl.start()
      await wait { ctl.snap?.started == true }
      ctl.send("share", ["model": model, "enabled": true])
      ctl.send("hardwareSharing", ["enabled": true])
      ctl.send("newKey", ["label": "回环测试"])
      await wait { ctl.issued != nil }
      let ephemeral = ctl.issued!.key
      ctl.issued = nil
      await wait { ctl.snap?.shared.count == 1 }
      await capture(.access, "03-keys")
      await capture(.models, "11-installed")
      ctl.send("publish", ["ip": "127.0.0.1", "port": 24652])
      await wait { ctl.snap?.exposed == true }
      if env["ORBITAL_COMPACT"] != nil {
        window.setContentSize(NSSize(width: 1000, height: 675))
        await capture(.access, "12-active")
      }
      ctl.peerURL = ctl.snap!.networkURL
      ctl.peerPin = ctl.snap!.fingerprint
      ctl.peerKey = ephemeral
      ctl.connect()
      await wait { ctl.snap?.connected == true }
      precondition(ctl.snap!.peerDevice?.name == hw.name)
      ctl.send("bridge", ["port": 24653])
      await wait { ctl.snap?.bridgeURL.isEmpty == false }
      await capture(.remote, "04-paired")
      ctl.chatFrom(.air, select: model)
      precondition(ctl.draft.isEmpty && ctl.transcript.isEmpty && ctl.attachment == nil)
      ctl.chatFrom(.studio)
      precondition(ctl.draft == "仅本机保留" && ctl.transcript.count == 2)
      ctl.chatFrom(.air, select: model)
      ctl.toast = ""
      await capture(.chat, "05-chat")
      ctl.draft = "请用中文简短说明 0.025 mol/L 如何换算成 mmol/L，保留单位并写出计算过程。"
      if let image = env["ORBITAL_IMAGE"] {
        let pic = try! FileInput.load(URL(fileURLWithPath: image))
        ctl.attachment = pic
        ctl.draft = "What kind of computer is shown in this image? Answer briefly."
      }
      ctl.temperature = 0
      ctl.maxTokens = 128
      ctl.ask()
      await wait { !ctl.generating }
      precondition(ctl.transcript.last?.incomplete == false)
      log("PASS remote chat and separate drafts")
      await capture(.chat, "06-answer")
      if env["ORBITAL_MEASURE"] != nil {
        ctl.send("bench", ["model": model])
        await wait { ctl.snap?.benchmark != nil }
        log("PASS integrated benchmark " + String(ctl.snap!.benchmark!.tps))
      }
      ctl.toast = ""
      await capture(.home, "07-dashboard")
      await capture(.events, "08-usage")
      await capture(.settings, "09-settings")
      ctl.send("disconnect")
      await wait { ctl.snap?.connected == false }
      ctl.peerURL = ""
      ctl.peerPin = ""
      await capture(.remote, "10-remote")
      if env["ORBITAL_COMPACT"] == nil {
        window.setContentSize(NSSize(width: 1000, height: 675))
        await capture(.home, "14-compact")
      }
      if env["ORBITAL_COMPACT"] != nil { await capture(.models, "13-small-library") }
      ctl.send("revoke", ["kid": ctl.snap!.keys[0].id])
      await wait { ctl.snap?.exposed == false }
      ctl.stop()
      await wait { ctl.snap?.started == false }
      log("FINISHED")
      NSApp.terminate(nil)
    }
  }
#endif
