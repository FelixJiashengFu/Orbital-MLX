import SwiftUI

struct ChatPage: View {
  @EnvironmentObject var c: Controller
  @FocusState private var editing: Bool
  let s: Snapshot
  private var hasWork: Bool {
    !c.transcript.isEmpty || !c.draft.isEmpty || c.attachment != nil || c.importing
      || (c.role == .studio && s.bench > 0)
  }
  private var visionModel: String? {
    if c.role == .air { return s.airModels.first { $0.vision }?.id }
    return s.models.first { $0.vision && $0.weight <= s.metrics.budget }?.id
  }
  private var waitingStatus: String {
    if c.role == .air { return "等待已配对主机返回正文…" }
    if let index = s.active.firstIndex(where: { $0.nativeChat == true }), !s.active[index].running {
      return index > 0 ? "排队中，前面还有 \(index) 个请求" : "等待本机推理引擎…"
    }
    switch c.metrics?.phase {
    case "loading": return "正在加载模型权重…"
    case "prefill": return "正在处理输入…"
    case "decoding": return "正在生成回答…"
    default: return "正在准备推理…"
    }
  }
  var body: some View {
    VStack(spacing: 13) {
      HStack(spacing: 12) {
        Picker("位置", selection: Binding(get: { c.role }, set: { c.chatFrom($0) })) {
          Text("本机").tag(Role.studio)
          Text("远程").tag(Role.air)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 128)
        if !c.models.isEmpty {
          Picker("模型", selection: $c.model) {
            if !c.models.contains(c.model) { Text("请选择模型").tag(c.model) }
            ForEach(c.models, id: \.self) { id in Text(id).tag(id) }
          }.labelsHidden().frame(maxWidth: 315)
        }
        if c.isVision { StatusPill("图文", .teal) }
        Spacer(minLength: 5)
        Picker("用途", selection: $c.persona) {
          Text("通用").tag(0)
          Text("论文精读").tag(1)
          Text("代码审阅").tag(2)
          Text("谱图核查").tag(3)
        }.labelsHidden().frame(width: 135)
      }.disabled(c.generating || c.importing || c.busy == "connect").paper(13)
      if let reason = c.chatBlockReason, !hasWork {
        Spacer()
        missing(reason)
        Spacer()
      } else {
        if let reason = c.chatBlockReason { missing(reason) }
        if !c.transcript.isEmpty {
          history
        } else if c.canChat {
          welcome
        } else {
          Spacer()
        }
        composer.disabled(c.busy == "connect")
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  func missing(_ reason: String) -> some View {
    HStack(spacing: 14) {
      Image(systemName: c.role == .studio ? "cpu" : "link").font(.system(size: 22))
        .foregroundStyle(Color.cobalt)
      VStack(alignment: .leading, spacing: 5) {
        Text(reason).fontWeight(.medium)
        if !c.transcript.isEmpty {
          Text("仍可查看或导出对话。恢复后需手动发送。").desc()
        } else if c.role == .air {
          Text("远程对话的文字和附件会传给已配对的主机。").desc()
        }
      }
      Spacer()
      if c.role == .air {
        Action("连接设置", "laptopcomputer", compact: true) { c.page = .remote }
      } else if s.bench > 0 {
        Action("查看测速", "gauge", compact: true) { c.page = .events }
      } else {
        Action("打开模型库", "square.stack.3d.up", compact: true) { c.page = .models }
      }
    }.paper(14)
  }
  var welcome: some View {
    VStack(spacing: 19) {
      Spacer(minLength: 0)
      if c.attachment == nil && c.composerIssue == nil {
        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
          width: 78, height: 78)
        VStack(spacing: 8) {
          Text(c.role == .air ? "由远程主机回答" : "从一个具体问题开始").font(
            .system(size: 23, weight: .semibold))
          Text("回答由所选 MLX 模型生成。这里不会自动联网搜索或执行代码。").desc()
        }
      }
      HStack(spacing: 12) {
        suggestion(
          "doc.text.magnifyingglass", "论文精读", "梳理结论与页码", 1, "请按原文整理研究问题、所用方法、关键数字及对应的页码。把缺失的条件单独列出。"
        )
        suggestion(
          "waveform.path.ecg", "谱图核查", "核对坐标与单位", 3, "请先转录图中能确定的轴、单位与信号标注，再说有哪些归属还需要原始数据支持。")
        suggestion(
          "chevron.left.forwardslash.chevron.right", "代码审阅", "找出最小验证用例", 2,
          "请检查以下代码中的单位换算，给出一个能复现问题的测试。\n")
      }.padding(.top, 5)
      Spacer(minLength: 0)
    }.padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  func suggestion(_ icon: String, _ name: String, _ text: String, _ index: Int, _ draft: String)
    -> some View
  {
    Button {
      c.persona = index
      c.draft = ChatContext.insert(draft, into: c.draft)
      editing = true
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        Image(systemName: icon).font(.system(size: 19, weight: .medium)).foregroundStyle(
          Color.cobalt
        ).frame(height: 25)
        Text(name).fontWeight(.semibold)
        Text(text).desc()
      }.paper(15)
    }.buttonStyle(.plain).help("在草稿开头插入提示，保留已有文字。")
  }
  func formatReply(_ msg: ChatItem) -> AttributedString {
    guard !msg.user, !msg.footer.isEmpty, !msg.text.contains("```"),
      var text = try? AttributedString(
        markdown: msg.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    else { return AttributedString(msg.text) }
    text.link = nil
    return text
  }
  var history: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 18) {
          ForEach(c.transcript) { item in
            HStack(alignment: .top, spacing: 10) {
              if item.user {
                Spacer(minLength: 60)
              } else {
                Image(systemName: "atom").font(.system(size: 18)).foregroundStyle(Color.cobalt)
                  .padding(.top, 13)
              }
              VStack(alignment: .leading, spacing: 7) {
                if let a = item.attachment {
                  Label(a.name, systemImage: a.image ? "photo" : "doc.text").font(.system(size: 12))
                    .foregroundStyle(Color.slate).fitOne()
                }
                if item.text.isEmpty && !item.user {
                  HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(waitingStatus).desc()
                  }
                } else {
                  Text(formatReply(item)).font(.system(size: 14)).lineSpacing(4).textSelection(
                    .enabled
                  ).fixedSize(horizontal: false, vertical: true)
                }
                if !item.footer.isEmpty { footer(item) }
              }.padding(.horizontal, 15).padding(.vertical, 13)
                .background(
                  item.user ? Color(hex: 0xE1EBFF) : .white, in: RoundedRectangle(cornerRadius: 15))
              if !item.user { Spacer(minLength: 26) }
            }
          }
          Color.clear.frame(height: 1).id("end")
        }.padding(.vertical, 8)
      }.onChange(of: c.transcript.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        .onChange(of: c.generating) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        .onAppear { proxy.scrollTo("end", anchor: .bottom) }
    }
  }
  func footer(_ item: ChatItem) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text(item.footer).font(.system(size: 11.5)).foregroundStyle(
          item.incomplete ? Color.peach : .slate
        ).fixedSize(horizontal: false, vertical: true)
        Tiny("doc.on.doc", "复制回答") { c.paste(item.text) }
      }
      if item.incomplete && item.id == c.transcript.last?.id {
        HStack {
          Action("取回编辑", "pencil", compact: true) {
            c.editLastQuestion()
            editing = true
          }
          Action("重试", "arrow.clockwise", primary: true, compact: true) { c.retryChat() }
            .disabled(!c.canChat)
            .help("用当前模型和参数重发这条提问及附件，替换未完成的回答。保留输入框中的草稿。")
          Text("此轮不会带入后续提问").desc()
        }.disabled(c.importing || c.generating || c.busy == "connect")
      }
    }
  }
  func guidance(_ issue: ChatIssue) -> some View {
    HStack(spacing: 9) {
      Image(systemName: "exclamationmark.circle").foregroundStyle(Color.peach)
      Text(issue.localizedDescription).desc()
      if issue == .vision {
        Spacer()
        if let id = visionModel {
          Action("切换图文模型", "photo", compact: true) { c.model = id }.help(id)
        } else if c.role == .studio {
          Action("打开模型库", compact: true) { c.page = .models }
        } else {
          Action("查看共享模型", compact: true) { c.page = .remote }
        }
      }
    }
  }
  var composer: some View {
    let issue = c.canChat && !c.generating ? c.composerIssue : nil
    return VStack(alignment: .leading, spacing: 10) {
      if let issue { guidance(issue) }
      if let a = c.attachment {
        HStack(spacing: 9) {
          Image(systemName: a.image ? "photo" : "doc.text").foregroundStyle(Color.cobalt)
          Text(a.name).fitOne()
          Text(a.image ? "图片已压缩" : "提取 \(a.content.count) 字").desc()
          Tiny("xmark.circle.fill", "移除附件") { c.attachment = nil }
        }
      }
      ZStack(alignment: .topLeading) {
        if c.draft.isEmpty {
          Text(c.role == .air ? "输入问题，发送给已配对的主机…" : "输入问题，或添加论文与图片…").foregroundStyle(
            Color.muted
          ).padding(.leading, 5).padding(.top, 1)
        }
        TextEditor(text: c.draftBinding).font(.system(size: 14)).scrollContentBackground(.hidden).frame(
          height: 65
        ).focused($editing).onAppear { editing = true }
      }
      HStack(spacing: 11) {
        Tiny("paperclip", "添加 PDF 文字、文本或图片", .cobalt) { c.addAttachment() }.disabled(
          c.importing || c.generating || c.attachment != nil)
        if c.importing { ProgressView().controlSize(.small) }
        Picker("输出上限", selection: $c.maxTokens) {
          ForEach([128, 256, 512, 1024, 2048, 4096], id: \.self) { n in
            Text(String(n) + " tokens").tag(n)
          }
        }.frame(width: 173).controlSize(.small)
        Picker("温度", selection: $c.temperature) {
          ForEach([0.0, 0.3, 0.7, 1.0], id: \.self) { n in Text(decimal(n)).tag(n) }
        }.frame(width: 103).controlSize(.small)
        Spacer(minLength: 1)
        Text(c.role == .air ? "发送到主机" : "本机处理").desc()
        if c.generating {
          Action("停止", "stop.fill", red: true, compact: true) { c.send("cancelChat") }
        } else {
          Action("发送  ⌘↩", "arrow.up", primary: true, compact: true) { c.ask() }.keyboardShortcut(
            .return, modifiers: .command
          ).disabled(
            c.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || c.importing
              || !c.canChat || issue != nil)
        }
      }
    }.paper(13)
  }
}
struct SettingsPage: View {
  @EnvironmentObject var c: Controller
  let s: Snapshot, h: Metrics
  @LocalState var context = 0
  @LocalState var ttl = 15
  @LocalState var rpm = 30
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 15) {
        Heading("模型与资源", "窗口包含输入和输出。自动模式按本机统一内存计算上限，单个模型的窗口可能更小。")
        HStack {
          Picker("上下文上限", selection: $context) {
            Text("自动 · \(s.recommended / 1024)K").tag(0)
            ForEach([4096, 8192, 16384, 32768, 65536], id: \.self) { n in Text("\(n/1024)K").tag(n)
            }
          }.frame(width: 188)
          Spacer()
          Picker("空闲卸载", selection: $ttl) {
            ForEach([0, 1, 5, 15, 30, 60], id: \.self) { n in Text(n == 0 ? "常驻" : "\(n) 分钟").tag(n)
            }
          }.frame(width: 177)
          Spacer()
          Stepper("每把密钥每分钟 \(rpm) 次", value: $rpm, in: 1...120)
        }
        HStack {
          Text(context == 0 ? "按本机内存自动调整" : "手动上限 · 可改为自动").desc()
          Spacer()
          Action("应用设置", "checkmark", primary: true) {
            c.send(
              "settings",
              [
                "context": context == 0 ? s.recommended : context, "automatic": context == 0,
                "ttl": ttl, "rpm": rpm,
              ]
            ) {
              c.notify("已保存，从下一次请求开始生效。")
            }
          }
        }
      }.paper()
      VStack(alignment: .leading, spacing: 14) {
        Heading("本机 API 服务", "本机对话和测速无需启动服务。供其他应用使用时监听 127.0.0.1，跨设备共享需另行开启 HTTPS。")
        HStack {
          Text("本机端口")
          TextField("18731", text: $c.localPort).field().frame(width: 98).disabled(s.started)
          Text(s.started ? "停止服务后可修改" : "启动成功后记住此端口").desc()
        }
        Toggle("下次打开应用时，自动启动本机 API 服务", isOn: $c.autoLocal).toggleStyle(.switch)
        Toggle("本机推理或 API 服务运行时保持电脑唤醒，允许显示器休眠", isOn: $c.keepAwake).toggleStyle(.switch)
        Text("关闭窗口后应用保留在菜单栏。按 ⌘Q 会同时结束本机推理与远程连接。").desc()
      }.paper()
      VStack(alignment: .leading, spacing: 11) {
        Heading("本地数据与版本")
        Text(h.chip + " · macOS " + h.platform + " · MLX 0.33.0 · MLX-LM 0.32.2 · MLX-VLM 0.8.6")
          .desc()
        Text("侧栏 CPU、GPU 为本机系统占用，缺失的读数不显示。支持 OpenAI 风格的模型列表和 Chat Completions。对话不写入历史数据库，主动导出除外。")
          .desc()
        HStack {
          Action("查看数据文件夹", "folder") { NSWorkspace.shared.open(c.home) }
          Action("组件清单", "list.bullet") {
            if let root = Bundle.main.resourceURL {
              NSWorkspace.shared.open(root.appendingPathComponent("runtime/Dependencies.txt"))
            }
          }
        }
      }.paper()
    }.onAppear {
      context = s.automatic ? 0 : s.context
      ttl = s.ttl
      rpm = s.rpm
    }
  }
}
