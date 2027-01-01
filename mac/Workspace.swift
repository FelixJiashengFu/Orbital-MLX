import SwiftUI

struct Workspace: View {
  @EnvironmentObject var c: Controller
  var body: some View {
    ZStack {
      if let s = c.snap, let h = c.metrics, c.fatal.isEmpty {
        HStack(spacing: 0) {
          Sidebar(s: s, h: h).frame(width: 207)
          Rectangle().fill(Color.line).frame(width: 1)
          VStack(spacing: 0) {
            header(s, h)
            if c.page == .models {
              TransferPanel(s: s, h: h).padding(.horizontal, 27).padding(.bottom, 10)
            }
            if c.page == .chat {
              ChatPage(s: s).id(c.sessions.current.id).padding(.horizontal, 27).padding(.bottom, 21)
            } else {
              ScrollView {
                Group {
                  switch c.page {
                  case .home: HomePage(s: s, h: h)
                  case .models: ModelsPage(s: s, h: h)
                  case .access: AccessPage(s: s)
                  case .remote: RemotePage(s: s)
                  case .events: UsagePage(s: s, h: h)
                  case .settings: SettingsPage(s: s, h: h)
                  case .chat: EmptyView()
                  }
                }.padding(.horizontal, 27).padding(.top, 3).padding(.bottom, 28).frame(
                  maxWidth: 1400)
              }.id(c.page)
            }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(Color.bg)
      } else {
        VStack(spacing: 22) {
          Logotype()
          if c.fatal.isEmpty {
            ProgressView().controlSize(.small)
            Text("正在启动本机控制台…").desc()
          } else {
            Text(c.fatal).desc()
            Action("重新启动", "arrow.clockwise", primary: true) { c.retry() }
            if !c.transcript.isEmpty {
              Action("导出当前对话", "square.and.arrow.up") { c.exportChat() }
            }
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.bg)
      }
      if !c.toast.isEmpty {
        VStack {
          Spacer()
          Text(c.toast).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).padding(
            .horizontal, 20
          ).padding(.vertical, 12).background(Color.ink.opacity(0.96), in: Capsule()).shadow(
            color: .black.opacity(0.12), radius: 9, y: 2)
        }.padding(.bottom, 25).allowsHitTesting(false)
      }
    }
    .font(.system(size: 13)).foregroundStyle(Color.ink).tint(Color.cobalt)
    .frame(minWidth: 1000, minHeight: 675)
    .preferredColorScheme(.light)
    .ignoresSafeArea(.container, edges: .top)
    .sheet(item: $c.issued) { item in KeySheet(item: item).environmentObject(c) }
    .alert(
      "Orbital MLX", isPresented: Binding(get: { c.note != nil }, set: { if !$0 { c.note = nil } })
    ) {
      Button("知道了") { c.note = nil }
    } message: {
      Text(c.note?.message ?? "")
    }
    .confirmationDialog(
      c.confirm?.title ?? "",
      isPresented: Binding(get: { c.confirm != nil }, set: { if !$0 { c.confirm = nil } }),
      titleVisibility: .visible, presenting: c.confirm
    ) { item in
      Button(item.action, role: item.destructive ? .destructive : nil) { item.handler() }
      Button("取消", role: .cancel) {}
    } message: { item in
      Text(item.detail)
    }
  }
  @ViewBuilder func header(_ s: Snapshot, _ h: Metrics) -> some View {
    HStack(spacing: 12) {
      Text(c.page.rawValue).font(.system(size: 23, weight: .bold))
      if c.page == .home {
        StatusPill(s.started ? "API 服务已开" : "API 服务已关", s.started ? .teal : .muted, dot: true)
      }
      Spacer()
      if !c.busy.isEmpty { ProgressView().controlSize(.small) }
      switch c.page {
      case .home:
        if s.connected && !s.airModels.isEmpty {
          Action("远程对话", "laptopcomputer") { c.chatFrom(.air) }
        } else {
          Action("连接另一台 Mac", "laptopcomputer") { c.page = .remote }
        }
        if c.sessions.local.hasContent || c.preferredLocal != nil {
          Action(c.sessions.local.hasContent ? "继续本机对话" : "本机对话", "bubble.left", primary: true) {
            c.chatFrom(.studio)
          }
        } else {
          Action("添加本地模型", "folder.badge.plus", primary: true) { c.chooseFolder("register") }
        }
      case .models:
        if FileManager.default.fileExists(
          atPath: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            ".mlx-hud/models"
          ).path)
        {
          Action("关联 MLX HUD", "link") { c.addExisting() }
        }
        Action("存储位置", "folder") { c.chooseFolder("folder") }.disabled(c.progress != nil)
        Action("添加本地模型", "plus", primary: true) { c.chooseFolder("register") }
      case .access:
        StatusPill(s.exposed ? "HTTPS 已开启" : "仅本机可用", s.exposed ? .teal : .muted, dot: true)
        Action("刷新网卡", "arrow.clockwise") { c.send("state") }
      case .events:
        Action("导出 CSV", "square.and.arrow.up") { exportStats(s.stats) }.disabled(s.stats.isEmpty)
        Action("清空记录", "trash", red: true) {
          c.confirm = Confirmation(
            title: "清空统计记录？", detail: "只清除本机留存的请求元数据。", action: "清空", destructive: true
          ) { c.send("clear") }
        }.disabled(s.stats.isEmpty)
      case .remote:
        StatusPill(s.connected ? "连接已验证" : "尚未连接", s.connected ? .teal : .muted, dot: true)
        if s.connected {
          Action("远程对话", "bubble.left", primary: true) { c.chatFrom(.air) }.disabled(
            s.airModels.isEmpty)
        } else {
          Action("导入配对文件", "doc.badge.plus") { c.importPair() }.disabled(!c.busy.isEmpty)
        }
      case .chat:
        Action("导出对话", "square.and.arrow.up") { c.exportChat() }.disabled(
          c.transcript.isEmpty || c.generating)
        Action("新对话", "square.and.pencil", primary: true) {
          if !c.transcript.isEmpty || !c.draft.isEmpty || c.attachment != nil {
            c.confirm = Confirmation(title: "新建对话？", detail: "当前对话只保存在内存中。新建前可先导出。", action: "新建对话")
            { c.clearChat() }
          } else {
            c.clearChat()
          }
        }.disabled(c.generating)
      case .settings:
        Text(
          "Orbital MLX  ·  "
            + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        ).desc()
      }
    }.padding(.horizontal, 28).padding(.top, 29).padding(.bottom, 19)
  }
  func exportStats(_ stats: [RequestStat]) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Orbital-Usage.csv"
    if panel.runModal() == .OK, let url = panel.url {
      let cols =
        "Unix time,Model,Status,Prompt tokens,Generated tokens,First content (s),Decode tok per s,Load (s),Queue (s),Session (s),Peak MLX bytes"
      let rows = stats.map {
        "\(Int($0.created)),\($0.model),\($0.status),\($0.prompt),\($0.tokens),\($0.first),\($0.tps),\($0.load),\($0.wait),\($0.seconds),\($0.peak)"
      }
      do {
        try ([cols] + rows).joined(separator: "\n").write(
          to: url, atomically: true, encoding: .utf8)
        c.notify("用量记录已导出。")
      } catch { c.error(error.localizedDescription) }
    }
  }
}
struct Sidebar: View {
  @EnvironmentObject var c: Controller
  var s: Snapshot, h: Metrics
  @LocalState private var hover: Page?
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Logotype().padding(.top, 48).padding(.leading, 6).padding(.bottom, 18)
      group("工作空间", [.home, .chat, .models, .events])
      group("连接与共享", [.access, .remote])
      Spacer(minLength: 15)
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 7) {
          Circle().fill(!s.active.isEmpty || s.started ? Color.teal : .muted).frame(width: 7, height: 7)
          Text(h.chip).font(.system(size: 13, weight: .semibold)).fitOne()
          Spacer()
        }
        Text("本机  ·  \(Int(h.ram/1_073_741_824)) GB" + (h.cpu > 0 ? "  ·  \(h.cpu) 核 CPU" : ""))
          .font(.system(size: 11))
          .foregroundStyle(Color.slate)
        ZStack {
          MiniChart(data: c.meter, color: .cobalt)
          if !c.gpu.isEmpty { MiniChart(data: c.gpu, color: .teal) }
        }.frame(height: 40)
        HStack {
          Text("CPU " + decimal(h.cpuUsage, 0) + "%").foregroundStyle(Color.cobalt)
          Spacer()
          if let g = c.gpu.last { Text("GPU " + decimal(g, 0) + "%").foregroundStyle(Color.teal) }
        }.font(.system(size: 11, weight: .semibold)).monospacedDigit().help("系统整体使用率，非单个进程数据。")
      }.padding(13).background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
      row(.settings).padding(.top, 10)
    }.padding(.horizontal, 13).padding(.bottom, 18).frame(
      maxWidth: .infinity, maxHeight: .infinity, alignment: .leading
    ).background(Color.sidebar)
  }
  @ViewBuilder func group(_ name: String, _ pages: [Page]) -> some View {
    Text(name).micro().padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 7)
    ForEach(pages, id: \.self) { page in row(page) }
  }
  func row(_ p: Page) -> some View {
    let sel = c.page == p
    return Button {
      c.page = p
      if p == .access { c.send("state") }
    } label: {
      HStack(spacing: 11) {
        Image(systemName: p == .home ? deviceSymbol(h.device.name) : p.icon).font(
          .system(size: 15, weight: .medium)
        ).frame(width: 20)
        Text(p.rawValue).font(.system(size: 13.5, weight: sel ? .semibold : .medium))
        Spacer(minLength: 0)
        if p == .models {
          if let progress = c.progress {
            Text("\(Int(progress.ratio * 100))%").monospacedDigit().foregroundStyle(Color.cobalt)
              .font(.system(size: 11)).help(progress.file)
          } else if c.transferIssue != nil {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Color.peach)
          } else {
            Text("\(s.models.count)").font(.system(size: 11, design: .rounded)).foregroundStyle(
              Color.slate)
          }
        }
        if (p == .remote && s.connected) || (p == .access && s.exposed) {
          Circle().fill(Color.teal).frame(width: 6, height: 6)
        }
      }.padding(.horizontal, 13).frame(height: 39).contentShape(Rectangle())
        .foregroundStyle(sel ? Color.cobalt : .slate)
        .background(
          sel ? .white : (hover == p ? Color.white.opacity(0.46) : .clear),
          in: RoundedRectangle(cornerRadius: 10)
        )
        .shadow(color: Color.ink.opacity(sel ? 0.045 : 0), radius: 3, y: 1)
    }.buttonStyle(.plain).onHover { on in hover = on ? p : nil }
  }
}
struct HomePage: View {
  @EnvironmentObject var c: Controller
  var s: Snapshot, h: Metrics
  var body: some View {
    VStack(spacing: 16) {
      hero.sheet(isPresented: $c.showDetails) {
        DeviceDetail(h: c.metrics ?? h, s: c.snap ?? s).environmentObject(c)
      }
      HStack(spacing: 12) {
        StatTile(
          label: "统一内存", value: gib(h.used), caption: "系统共 \(Int(h.ram/1_073_741_824)) GiB",
          icon: "memorychip", color: .cobalt, fill: h.used / h.ram)
        StatTile(
          label: "MLX 分配", value: gib(h.activeBytes), caption: "权重预算 " + gib(h.budget),
          icon: "cpu", color: .teal, fill: h.activeBytes / h.budget)
        StatTile(
          label: "模型盘可用", value: h.diskTotal == nil ? "未挂载" : gb(h.free, digits: 0),
          caption: h.diskTotal.map { "卷容量 " + gb($0, digits: 0) } ?? "请连接外置盘",
          icon: "internaldrive",
          color: h.free < (h.diskReserve ?? 1) ? .peach : .cobalt,
          fill: h.diskTotal.flatMap { $0 > 0 ? h.free / $0 : nil })
        StatTile(
          label: "推理队列", value: "\(s.active.count) / 4",
          caption: h.queue > 0 ? "\(h.queue) 个等待中" : "单任务推理 · 最多等候 3 个", icon: "rectangle.stack",
          color: .teal, fill: Double(s.active.count) / 4.0)
      }
      HStack(alignment: .top, spacing: 15) {
        VStack(alignment: .leading, spacing: 13) {
          SectionTitle("本机模型") { Tiny("chevron.right", "查看模型库") { c.page = .models } }
          localPanel
        }.frame(minHeight: 151, alignment: .topLeading).paper()
        VStack(alignment: .leading, spacing: 13) {
          SectionTitle("设备访问") {
            StatusPill(s.exposed ? "HTTPS 直连" : "直连已关", s.exposed ? .teal : .muted, dot: true)
          }
          Text(s.started ? s.localURL : "本机对话和测速无需启动服务").mono(12.6).fitOne()
          Text("\(s.keys.count) 把设备密钥   ·   \(s.shared.count) 个模型允许 API 调用").desc()
          HStack {
            Action("配置访问", "key.horizontal") { c.page = .access }
            if s.started {
              Action("停止服务", "stop.fill", red: true) { c.stop() }.disabled(!c.busy.isEmpty)
              Tiny("doc.on.doc", "复制本机地址") { c.paste(s.localURL) }
            } else {
              Action("启动本机服务", "play.fill") { c.start() }.disabled(!c.busy.isEmpty)
            }
          }
        }.frame(minHeight: 151, alignment: .topLeading).paper()
      }
      if c.progress == nil && c.preferredLocal != nil {
        if c.transferIssue != nil {
          HStack {
            Text("模型下载未完成，已保留可复用的文件。").desc()
            Spacer()
            Action("查看原因", "arrow.right", compact: true) { c.page = .models }
          }.paper(12)
        } else if let option = s.plan(h, catalog: c.catalog).starter, option.state == .resume {
          HStack {
            Image(systemName: "arrow.down.circle").foregroundStyle(Color.cobalt)
            Text(option.id).fontWeight(.medium).fitOne()
            Text("剩余 " + gb(option.need, digits: 2)).desc()
            Spacer()
            Action("继续下载", "arrow.down", compact: true) { c.requestDownload(option) }
          }.paper(12)
        }
      }
      if s.bench > 0 {
        MeasurePanel(s: s, h: h)
      } else if !s.active.isEmpty {
        LivePanel(s: s)
      } else {
        HStack(spacing: 11) {
          Image(systemName: "lock.shield").foregroundStyle(Color.teal).font(.system(size: 16))
          Text("不保存聊天正文。用量记录只保留最近 100 次请求的统计。").desc()
          Spacer()
          Tiny("arrow.right", "查看用量记录") { c.page = .events }
        }.padding(.horizontal, 5)
      }
    }
  }
  @ViewBuilder var localPanel: some View {
    let plan = s.plan(h, catalog: c.catalog)
    if let p = c.progress {
      Text(p.id).fontWeight(.semibold).fitOne()
      ProgressView(value: p.ratio)
      HStack {
        Text(p.file).desc().fitOne()
        Spacer()
        Action("暂停", "pause.fill", compact: true) { c.send("pause") }
          .disabled(p.file == "正在暂停")
      }
    } else if let item = c.preferredLocal {
      Picker("本机对话模型", selection: Binding(
        get: { item.id }, set: { c.selectLocal($0) })
      ) {
        ForEach(plan.usable) { m in Text(m.id).tag(m.id) }
      }.labelsHidden().disabled(c.generating || c.importing)
      let warm = h.loaded == item.id
      Text((item.vision ? "图文" : "文本") + "  ·  " + gb(item.weight) + "  ·  "
        + (warm ? h.phaseName : "发送时自动加载")).desc()
      HStack {
        Action(warm ? "卸载模型" : "加载模型", warm ? "arrow.down.circle" : "arrow.up.circle") {
          c.send(warm ? "unload" : "load", ["model": item.id])
        }.disabled(!c.busy.isEmpty || !s.active.isEmpty || s.bench > 0)
        Action("本机测速", "gauge") { c.page = .events }
      }
    } else if c.transferIssue != nil {
      Text("下载未完成").fontWeight(.semibold)
      Text("可在模型库查看原因或重试。").desc()
      Action("查看下载", "arrow.right") { c.page = .models }
    } else if let option = plan.starter {
      let resume = option.state == .resume
      Text(option.id).fontWeight(.semibold).fitOne()
      Text((resume ? "可继续下载，剩余 " : "用小模型试运行，下载量 ") + gb(option.need, digits: 2)).desc()
      HStack {
        Action(resume ? "继续下载" : "下载试用", "arrow.down", primary: true) {
          c.requestDownload(option)
        }
        Action("更多模型", "square.stack") { c.page = .models }
      }
    } else {
      Text("还没有可用模型").fontWeight(.semibold)
      Text(h.diskTotal == nil ? "请连接下载盘或更换存储位置。" : "请检查权重预算与磁盘余量。").desc()
      Action("打开模型库", "square.stack") { c.page = .models }
    }
  }
  var hero: some View {
    ZStack(alignment: .leading) {
      LinearGradient(
        colors: [Color(hex: 0x091B39), Color(hex: 0x103577), Color(hex: 0x1965DA)],
        startPoint: .bottomLeading, endPoint: .topTrailing)
      GeometryReader { g in
        let w = min(415, g.size.width * 0.475)
        DeviceArt(name: h.device.name).frame(width: w, height: 212).frame(
          maxWidth: .infinity, alignment: .trailing)
      }
      VStack(alignment: .leading, spacing: 11) {
        HStack(spacing: 7) {
          Image(systemName: deviceSymbol(h.device.name)).font(.system(size: 13, weight: .medium))
          Text("本机   /   macOS " + h.platform).font(.system(size: 11.5, weight: .medium)).tracking(
            0.55)
        }.foregroundStyle(Color(hex: 0xA8DAFF))
        Text(h.device.name).font(.system(size: 32, weight: .bold, design: .rounded))
          .foregroundStyle(.white).fitOne()
        HStack(spacing: 8) {
          Text(h.chip).fontWeight(.semibold)
          Text("·")
          Text("\(Int(h.ram/1_073_741_824)) GB 统一内存")
        }.font(.system(size: 15)).foregroundStyle(.white)
        Text(h.device.coreInfo(gpu: c.gpuCores)).font(.system(size: 12.6, weight: .medium))
          .foregroundStyle(Color(hex: 0xC6DBFF)).fitOne()
        Button {
          c.showDetails = true
        } label: {
          HStack(spacing: 6) {
            Text("设备详情")
            Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
          }
          .font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 13)
          .frame(height: 30).background(.white.opacity(0.14), in: Capsule())
        }.buttonStyle(.plain).padding(.top, 3)
      }.padding(.leading, 27).frame(maxWidth: 395, alignment: .leading)
    }.frame(height: 212).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}
