import SwiftUI

/// Keep controls reachable even after scrolling to the last catalogue card.
struct TransferPanel: View {
  @EnvironmentObject var c: Controller
  let s: Snapshot, h: Metrics
  var body: some View {
    if let p = c.progress {
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          Text(p.id).fontWeight(.semibold).fitOne()
          Text(p.file).desc().fitOne().help(p.file)
          Spacer(minLength: 4)
          Text(gb(p.done, digits: 2) + " / " + gb(p.total, digits: 2)).mono()
          Action("暂停", "pause.fill", compact: true) { c.send("pause") }
            .disabled(p.file == "正在暂停")
        }
        ProgressView(value: p.ratio)
      }.paper(14)
    } else if let issue = c.transferIssue {
      HStack(spacing: 12) {
        Image(systemName: "exclamationmark.circle").foregroundStyle(Color.peach)
        VStack(alignment: .leading, spacing: 4) {
          Text(issue.model).fontWeight(.semibold).fitOne()
          Text(issue.message).desc()
        }
        Spacer()
        if let item = s.plan(h, catalog: c.catalog).options.first(where: { $0.id == issue.model }),
          item.canDownload {
          Action("重试", "arrow.clockwise", compact: true) { c.requestDownload(item) }
        }
        Tiny("xmark", "关闭提示") { c.transferIssue = nil }
      }.paper(14)
    } else if let m = s.models.first(where: { $0.id == c.recentModel }) {
      HStack(spacing: 10) {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.teal)
        Text("已添加 " + m.id).fontWeight(.semibold).fitOne()
        Spacer()
        if m.weight <= h.budget {
          Action("开始对话", "bubble.left", primary: true, compact: true) {
            c.chatFrom(.studio, select: m.id)
            c.recentModel = ""
          }.disabled(c.generating || c.importing || c.busy == "connect")
        } else {
          Text("超出本机权重预算").desc()
        }
        Tiny("xmark", "关闭提示") { c.recentModel = "" }
      }.paper(14)
    }
  }
}

struct ModelsPage: View {
  @EnvironmentObject var c: Controller
  var s: Snapshot, h: Metrics
  @LocalState private var query = ""
  @LocalState private var filter = CatalogFilter.all
  private var filtered: [ModelOption] {
    s.plan(h, catalog: c.catalog).options.filter { $0.matches(filter, query: query) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !s.models.isEmpty {
        SectionTitle("已添加 · \(s.models.count)") { Text("只有勾选「API」的模型对其他应用可见").desc() }
        VStack(spacing: 0) {
          ForEach(s.models) { m in
            installed(m)
            if m.id != s.models.last?.id { Divider() }
          }
        }.paper(15)
      }
      SectionTitle("模型目录") {
        Text(
          "权重预算 " + gib(h.budget) + "   ·   "
            + (h.diskReserve.map { "下载后保留 " + gb($0) } ?? "请检查下载目录")
        ).desc()
      }
      HStack(spacing: 9) {
        Image(systemName: "externaldrive").foregroundStyle(Color.slate)
        Text("下载至  " + URL(fileURLWithPath: s.folder).lastPathComponent).font(
          .system(size: 12.5, weight: .medium)
        ).lineLimit(1)
          .truncationMode(.middle).help(s.folder)
        Spacer()
        Text(h.diskTotal.map { gb(h.free) + " 可用  /  " + gb($0) } ?? "不可用").desc()
        Tiny("folder", "在访达中打开") {
          let p = URL(fileURLWithPath: s.folder)
          if FileManager.default.fileExists(atPath: p.path) {
            NSWorkspace.shared.open(p)
          } else {
            c.notify("首次下载时会创建这个目录。")
          }
        }
      }.padding(.horizontal, 12).frame(height: 40).background(
        Color.white, in: RoundedRectangle(cornerRadius: 10))
      HStack(spacing: 16) {
        Picker("筛选模型", selection: $filter) {
          ForEach(CatalogFilter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 426)
        Spacer(minLength: 0)
        TextField("搜索名称、用途或标签", text: $query).field().frame(maxWidth: 238)
      }
      let results = filtered
      if results.isEmpty {
        HStack {
          Text("没有符合条件的模型").desc()
          Spacer()
          Action("清除筛选", "xmark", compact: true) { query = ""; filter = .all }
        }.paper()
      } else {
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
          spacing: 14
        ) {
          ForEach(results) { CatalogCard(option: $0) }
        }
      }
      Strip(
        "模型从 Hugging Face 的公开仓库按固定版本下载，并校验完整性。也可使用可信的本地 MLX 文件夹。推理不访问下载服务。", "checkmark.shield",
        .teal)
    }
  }
  func installed(_ m: LocalModel) -> some View {
    let warm = h.loaded == m.id
    return HStack(spacing: 12) {
      Image(systemName: m.vision ? "photo.stack" : "cube").foregroundStyle(
        warm ? Color.teal : .cobalt
      ).font(.system(size: 19)).frame(width: 35, height: 35).background(
        (warm ? Color.teal : Color.cobalt).opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
      VStack(alignment: .leading, spacing: 5) {
        Text(m.id).font(.system(size: 13.5, weight: .semibold)).fitOne().help(m.path)
        Text(
          [gb(m.weight), m.vision ? "图文" : "文本",
           m.weight > h.budget ? "超出本机预算" : (warm ? h.phaseName : "按需载入")].joined(
            separator: "  ·  ")
        ).desc()
      }
      Spacer(minLength: 0)
      Tiny("doc.on.doc", "复制完整模型 ID") { c.paste(m.id) }
      Toggle(
        "API",
        isOn: Binding(
          get: { m.shared },
          set: { flag in
            if flag && s.exposed {
              c.confirm = Confirmation(
                title: "允许直连设备使用此模型？", detail: "所有持有效密钥的设备都可以请求 " + m.id + "。", action: "允许"
              ) { c.send("share", ["model": m.id, "enabled": true]) }
            } else {
              c.send("share", ["model": m.id, "enabled": flag])
            }
          })
      ).toggleStyle(.switch).controlSize(.small).fixedSize()
      Action(warm ? "卸载" : "加载", compact: true) {
        c.send(warm ? "unload" : "load", ["model": m.id])
      }.disabled(s.bench > 0 || !s.active.isEmpty || !c.busy.isEmpty || (!warm && m.weight > h.budget))
      Action("对话", primary: true, compact: true) {
        c.chatFrom(.studio, select: m.id)
      }.disabled(c.generating || c.importing || m.weight > h.budget)
      Tiny("folder", "在访达中查看") {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: m.path)])
      }
      Tiny("minus.circle", "从列表移出", .danger) {
        c.confirm = Confirmation(
          title: "从列表移出 " + m.id + "？", detail: "仅移除登记，磁盘上的模型文件全部保留。", action: "移出",
          destructive: true
        ) { c.send("remove", ["model": m.id]) }
      }.disabled(s.bench > 0 || !s.active.isEmpty)
    }.padding(.vertical, 9)
  }
}
struct CatalogCard: View {
  @EnvironmentObject var c: Controller
  let option: ModelOption
  var entry: Entry { option.entry }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        StatusPill(entry.tag, .cobalt)
        Text(entry.vision ? "图文" : "文本").desc()
        Spacer()
        Text(gb(entry.size, digits: 2)).font(.system(size: 13, weight: .medium, design: .rounded))
          .foregroundStyle(Color.slate)
      }
      Text(entry.pretty).font(.system(size: 16.5, weight: .semibold)).fitOne()
      Text(entry.purpose).desc()
      HStack {
        switch option.state {
        case .tooLarge:
          Text("超出当前设备预算").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.peach)
        case .noSpace:
          Text(
            option.space.map { "还需 " + gb(max(0.1, ceil((option.need - $0) / 1e8) * 1e8)) }
              ?? "下载盘未挂载"
          ).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.peach)
        case .resume:
          Text(option.need > 0 ? "剩余 " + gb(option.need, digits: 2) : "待校验").desc()
        default:
          Text("MLX  ·  4 bit").mono(11.5).foregroundStyle(Color.slate)
        }
        Spacer(minLength: 0)
        Tiny("arrow.up.right.square", "查看模型卡") {
          if let u = URL(string: "https://huggingface.co/mlx-community/" + entry.id) {
            NSWorkspace.shared.open(u)
          }
        }
        if option.state == .installed {
          StatusPill("已添加", .teal)
        } else if c.progress?.id == entry.id {
          StatusPill("进行中", .cobalt)
        } else {
          Action(option.state == .resume ? "续传" : "下载", "arrow.down", compact: true) {
            c.requestDownload(option)
          }.disabled(c.progress != nil || !option.canDownload)
        }
      }
    }.paper(16)
  }
}

struct LivePanel: View {
  @EnvironmentObject var c: Controller
  let s: Snapshot
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Heading("当前请求")
      ForEach(s.active) { r in
        HStack {
          StatusPill(r.running ? "运行中" : "排队中", r.running ? .teal : .muted, dot: true)
          Text(r.model).fitOne()
          Spacer()
          Text(moment(r.created)).desc()
          Action("停止", red: true, compact: true) { c.send("cancel", ["request": r.id]) }
        }
      }
    }.paper()
  }
}
struct UsagePage: View {
  @EnvironmentObject var c: Controller
  let s: Snapshot, h: Metrics
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      MeasurePanel(s: s, h: h)
      if !s.active.isEmpty && s.bench == 0 { LivePanel(s: s) }
      HStack(spacing: 12) {
        StatTile(
          label: "近期请求", value: "\(s.stats.count)", caption: "保留最近 100 条", icon: "list.bullet")
        StatTile(
          label: "生成总量", value: "\(s.stats.reduce(0){$0+$1.tokens})", caption: "输出 token",
          icon: "text.alignleft", color: .teal)
        StatTile(label: "MLX 内存", value: gb(h.activeBytes), caption: "当前分配", icon: "memorychip")
        StatTile(
          label: "系统交换", value: gib(h.swap), caption: "当前设备", icon: "arrow.left.arrow.right",
          color: .teal)
      }
      VStack(alignment: .leading, spacing: 12) {
        Heading("请求明细", "只记录耗时、模型、设备标签和计数。首段包含加载与输入处理时间，排队单列。")
        if s.stats.isEmpty {
          VStack(spacing: 13) {
            Image(systemName: "chart.xyaxis.line").font(.system(size: 34)).foregroundStyle(
              Color.muted)
            Text("还没有推理记录").fontWeight(.medium)
            Text("向本机发送第一条消息后，可在此查看速度与内存峰值。").desc()
          }.padding(.vertical, 42).frame(maxWidth: .infinity)
        } else {
          HStack {
            Text("时间  /  设备").frame(width: 99, alignment: .leading)
            Text("模型").frame(maxWidth: .infinity, alignment: .leading)
            Text("入 / 出").frame(width: 88, alignment: .trailing)
            Text("首段").frame(width: 55, alignment: .trailing)
            Text("tok/s").frame(width: 58, alignment: .trailing)
            Text("状态").frame(width: 73)
          }.micro().padding(.trailing, 2)
          ForEach(s.stats) { r in
            Divider()
            DisclosureGroup {
              HStack {
                Text("加载 " + decimal(r.load, 2) + " s")
                Spacer()
                Text("排队 " + decimal(r.wait, 2) + " s")
                Spacer()
                Text("执行 " + decimal(r.seconds, 2) + " s")
                Spacer()
                Text("MLX 峰值 " + gb(r.peak))
              }.desc().padding(10)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text(moment(r.created)).font(.system(size: 11, design: .monospaced))
                  Text(r.source).font(.system(size: 11)).foregroundStyle(Color.muted).fitOne()
                }.frame(width: 99, alignment: .leading)
                Text(r.model).font(.system(size: 12.5, weight: .medium)).fitOne().frame(
                  maxWidth: .infinity, alignment: .leading)
                Text("\(r.prompt) / \(r.tokens)").frame(width: 88, alignment: .trailing)
                Text(r.first > 0 ? decimal(r.first, 2) + "s" : "—").frame(
                  width: 55, alignment: .trailing)
                Text(r.tps > 0 ? decimal(r.tps, 1) : "—").frame(width: 58, alignment: .trailing)
                StatusPill(r.stateName, r.status == "stop" ? .teal : .peach).frame(width: 73)
              }.font(.system(size: 12)).monospacedDigit()
            }
          }
        }
      }.paper()
      Strip("不同长度的生成速率不能直接比较。展开一行可查看模型加载、排队、执行时间及 MLX 内存峰值。")
    }
  }
}

struct MeasurePanel: View {
  @EnvironmentObject var c: Controller
  var s: Snapshot, h: Metrics
  @LocalState var pick = ""
  var candidates: [LocalModel] { s.plan(h).usable }
  var choice: String {
    s.plan(h).preferred(pick, c.sessions.local.model, h.loaded)?.id ?? ""
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        Image(systemName: "gauge.with.dots.needle.50percent").font(.system(size: 19))
          .foregroundStyle(Color.cobalt)
        Text("本机测速").font(.system(size: 16, weight: .semibold))
        Spacer()
        if s.bench > 0 {
          ProgressView().controlSize(.small)
          Text(s.bench == 1 ? "预热模型…" : "第 \(s.bench-1) / 3 轮").desc()
          Action("停止测速", red: true, compact: true) { c.send("cancelBench") }
        } else if candidates.isEmpty {
          if !s.models.isEmpty { Text("已添加模型均超出本机预算").desc() }
          Action("选择模型", compact: true) { c.page = .models }
        } else {
          Picker("测速模型", selection: Binding(get: { choice }, set: { pick = $0 })) {
            ForEach(candidates) { m in Text(m.id).tag(m.id) }
          }.labelsHidden().frame(width: 242)
          Action("开始测速", "play.fill", primary: true, compact: true) {
            c.send("bench", ["model": choice])
          }.disabled(!s.active.isEmpty || choice.isEmpty || !c.busy.isEmpty)
        }
      }
      Text("固定中文题，温度 0，每轮最多输出 96 tokens。预热 1 轮后取 3 轮中位数。测速期间暂停接受新推理请求。").desc()
      if let b = s.benchmark {
        Divider()
        HStack(alignment: .center) {
          VStack(alignment: .leading, spacing: 4) {
            Text(b.model).fontWeight(.semibold).fitOne()
            Text(b.chip + " · " + moment(b.created)).font(.system(size: 11)).foregroundStyle(
              Color.slate)
          }
          Spacer(minLength: 8)
          info("首段", decimal(b.first, 2) + " s")
          info("解码", decimal(b.tps) + " tok/s")
          info("生成量", String(b.tokens) + " token")
          info("峰值", gb(b.peak))
        }
      }
    }.paper()
  }
  func info(_ k: String, _ v: String) -> some View {
    VStack(alignment: .trailing, spacing: 4) {
      Text(k).font(.system(size: 11)).foregroundStyle(Color.slate)
      Text(v).font(.system(size: 13.5, weight: .semibold, design: .rounded)).monospacedDigit()
    }.padding(.leading, 16)
  }
}
