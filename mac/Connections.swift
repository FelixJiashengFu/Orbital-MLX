import SwiftUI

struct KeySheet: View {
  @EnvironmentObject var c: Controller
  var item: Issued
  @LocalState var copied = false
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 11) {
        Image(systemName: "key.horizontal.fill").font(.system(size: 23)).foregroundStyle(
          Color.cobalt)
        Heading("保存这把设备密钥", item.label)
      }
      Text(item.key).mono(13).padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.bg, in: RoundedRectangle(cornerRadius: 10))
      Strip("完整密钥仅显示这一次。请用可信方式单独交给客户端，勿放入聊天记录、网址或配对文件。遗失时可撤销重建。", "lock.shield", .peach)
      HStack {
        Spacer()
        Action("关闭") { c.issued = nil }
        Action(copied ? "已复制" : "复制密钥", copied ? "checkmark" : "doc.on.doc", primary: true) {
          c.paste(item.key, secret: true)
          copied = true
        }
      }
    }.padding(28).frame(width: 532).interactiveDismissDisabled().preferredColorScheme(.light)
  }
}

struct AccessPage: View {
  @EnvironmentObject var c: Controller
  let s: Snapshot
  @LocalState private var label = ""
  @FocusState private var editingLabel: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      preparation
      VStack(alignment: .leading, spacing: 13) {
        HStack {
          Heading("设备密钥", "每台客户端单独签发。服务端只存密钥摘要，管理操作仅限本机。")
          Spacer()
          StatusPill("\(s.shared.count) 个已共享模型", s.shared.isEmpty ? .peach : .teal)
        }
        HStack {
          TextField("输入设备标签，如书房电脑", text: $label).field().focused($editingLabel)
          Action("生成 API Key", "key.fill", primary: s.sharingStep == .key) {
            c.send("newKey", ["label": label]) { label = "" }
          }.disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !c.busy.isEmpty)
        }
        ForEach(s.keys) { k in
          Divider()
          HStack(spacing: 10) {
            Image(systemName: "laptopcomputer").foregroundStyle(Color.cobalt)
            Text(k.label).fontWeight(.medium).fitOne()
            Text("···" + k.hint).mono(11.5).foregroundStyle(Color.slate)
            Spacer()
            Text(k.last == 0 ? "本次启动后尚未使用" : "最近访问  " + moment(k.last)).desc()
            Action("撤销", red: true, compact: true) {
              c.confirm = Confirmation(
                title: "撤销 " + k.label + " 的密钥？", detail: "与这把密钥相关的请求将停止。撤销最后一把密钥时，HTTPS 直连也会关闭。",
                action: "撤销", destructive: true
              ) { c.send("revoke", ["kid": k.id]) }
            }
          }
        }
        if s.started { CopyRow("本机地址", s.localURL) }
      }.paper()
      VStack(alignment: .leading, spacing: 15) {
        SectionTitle("加密直连") {
          if s.exposed {
            Action("关闭直连", "stop.fill", red: true, compact: true) { c.send("unpublish") }
          }
        }
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text("向已配对设备显示硬件摘要").fontWeight(.medium)
            Text("仅共享机型、芯片、内存和核数。更改后，客户端需刷新。").desc()
          }
          Spacer()
          Toggle(
            "共享硬件摘要",
            isOn: Binding(
              get: { s.shareHardware }, set: { c.send("hardwareSharing", ["enabled": $0]) })
          ).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        if s.exposed {
          CopyRow("直连地址", s.networkURL)
          CopyRow("证书指纹", s.fingerprint)
          Text("配对文件仅含地址和指纹。请单独传递密钥。").desc()
          Strip("换网后地址可能改变。若从外地连接，请在客户端把地址改成实际可达的 HTTPS 地址，保留原指纹。", "globe")
        } else {
          HStack(spacing: 12) {
            Picker("监听网卡", selection: $c.serverIP) {
              if s.net.isEmpty { Text("无可用网卡").tag("") }
              ForEach(s.net) { n in Text(n.name + "   " + n.ip).tag(n.ip) }
            }.frame(maxWidth: .infinity)
            Text("端口").desc()
            TextField("18443", text: $c.serverPort).field().frame(width: 82)
            Action("开启 HTTPS", "lock.fill", primary: true) { publish() }.disabled(
              !s.started || s.shared.isEmpty || s.keys.isEmpty || c.serverIP.isEmpty
                || !c.busy.isEmpty)
          }
          Strip(
            "「仅本机测试」可在一台 Mac 上试配对。两台设备请选择实际网卡，先在同一局域网连接。异地连接需要可达的公网 IPv4 或 IPv6，或你自己的私网。本应用不自动修改路由器、防火墙或证书信任。",
            "network")
          HStack {
            Text("只会用到本机生成的证书。换证后每台客户端都要重新核对指纹。").desc()
            Spacer()
            Action("更换证书", compact: true) {
              c.confirm = Confirmation(
                title: "生成新的设备证书？", detail: "旧配对指纹将失效。操作完成后重新开启直连并在所有客户端更新指纹。", action: "更换",
                destructive: true
              ) { c.send("rotate") { c.notify("已更换证书，重新开启直连可导出新指纹。") } }
            }
          }
        }
      }.paper()
      Strip(
        "首次使用时，请在模型库中打开目标模型的 API 开关。密钥可调用所有已共享模型。移出列表、下载、管理密钥和修改监听地址只能在主机端完成。",
        "lock.shield", .teal)
    }
  }
  var preparation: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 18) {
        check("共享模型", !s.shared.isEmpty)
        check("设备密钥", !s.keys.isEmpty)
        check("本机服务", s.started)
        check("HTTPS", s.exposed)
        Spacer()
        Tiny("square.stack", "管理共享的模型") { c.page = .models }
      }
      Divider()
      HStack(spacing: 12) {
        switch s.sharingStep {
        case .addModel:
          Text("先在主机添加模型，再选择允许访问的模型。").desc()
          Spacer()
          Action("打开模型库", "square.stack", primary: true, compact: true) { c.page = .models }
        case .share:
          Text("为指定模型开启 API，所有有效设备密钥都能调用。").desc()
          Spacer()
          Menu("选择共享模型") {
            ForEach(s.models) { m in
              Button(m.id) {
                c.confirm = Confirmation(
                  title: "开启模型共享？", detail: "所有持有效设备密钥的客户端都能调用 " + m.id + "。",
                  action: "开启 API"
                ) { c.send("share", ["model": m.id, "enabled": true]) }
              }.disabled(m.weight > s.metrics.budget)
            }
          }.fixedSize()
        case .key:
          Text("为要接入的 Mac 签发一把专用密钥。密钥仅显示一次。").desc()
          Spacer()
          Action("填写设备标签", "key", compact: true) { editingLabel = true }
        case .start:
          Text("先启动本机接口，再选择允许直连的网卡。").desc()
          Spacer()
          Action("启动本机服务", "play.fill", primary: true, compact: true) { c.start() }
        case .publish:
          Label("在下方确认监听网卡和端口，开启 HTTPS 后即可导出配对文件。", systemImage: "arrow.down").desc()
        case .paired:
          Text("将配对文件和密钥分开传递给客户端，再核对指纹。").desc()
          Spacer()
          Action("导出配对文件", "square.and.arrow.up", primary: true, compact: true) { c.exportPair() }
        }
      }.disabled(!c.busy.isEmpty)
    }.paper()
  }
  func check(_ t: String, _ ok: Bool) -> some View {
    Label(t, systemImage: ok ? "checkmark.circle.fill" : "circle").font(
      .system(size: 12.5, weight: .medium)
    ).foregroundStyle(ok ? Color.teal : Color.slate)
  }
  func publish() {
    guard let port = Int(c.serverPort) else { return c.error("请输入有效端口。") }
    let ip = c.serverIP
    c.confirm = Confirmation(
      title: "在选定网卡开启直连？",
      detail: "地址 " + ip + "，端口 " + String(port) + "。网络可达且持有密钥的设备将能调用已共享的模型。只允许你信任的设备连接。",
      action: "开启 HTTPS"
    ) {
      c.send("publish", ["ip": ip, "port": port])
    }
  }
}
struct RemotePage: View {
  @EnvironmentObject var c: Controller
  var s: Snapshot
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !s.connected {
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 14) {
            Image(systemName: "laptopcomputer.and.arrow.down").font(
              .system(size: 24, weight: .medium)
            ).foregroundStyle(Color.cobalt)
            Heading("连接另一台 Mac", "在主机的「密钥与直连」中导出配对文件，或手动填写以下内容。")
          }
          Divider()
          input("HTTPS 地址") {
            TextField(text: $c.peerURL, prompt: Text(verbatim: "https://192.168.1.8:18443/v1")) {
              Text("HTTPS 地址")
            }.field()
          }
          input("证书指纹") {
            TextField("主机提供的 SHA-256 指纹", text: $c.peerPin).field().onChange(of: c.peerPin) {
              _, _ in c.peerKey = ""
            }
          }
          input("API Key") {
            SecureField("sk-orb-…", text: $c.peerKey).field()
            Action("读钥匙串", "key", compact: true) {
              do { c.peerKey = try VaultKey.read(c.peerPin) } catch {
                c.error(error.localizedDescription)
              }
            }.disabled(c.peerPin.count < 64)
          }
          input("") {
            Toggle("连接成功后存入本机钥匙串", isOn: $c.remember).toggleStyle(.checkbox)
            Spacer()
            Action("验证并连接", "link", primary: true) { c.connect() }.disabled(
              c.peerKey.isEmpty || c.peerURL.isEmpty || c.peerPin.isEmpty || !c.busy.isEmpty
                || c.generating || c.importing)
          }
        }.disabled(c.busy == "connect").paper(22)
        Strip("请从可信途径核对指纹。证书不匹配时连接会被拦截。家庭局域网地址通常不能直接从学校访问。", "lock.shield", .teal)
        VStack(alignment: .leading, spacing: 12) {
          Heading("从外地如何连接？")
          Text(
            "若家庭网络支持入站访问，可将自有网络的直连入口指向主机的 HTTPS 端口。也可在自己管理的私网中使用私网地址。只更换上方地址，证书指纹与密钥沿用同一台主机。"
          ).desc()
          Text("若运营商共享公网 IPv4，且两端没有可达的 IPv6，单靠本应用无法保证直连。先在同一网络搭通，再用手机热点做一次外网验证。").desc()
        }.paper()
      } else {
        VStack(alignment: .leading, spacing: 14) {
          SectionTitle("已配对的主机") {
            Action("刷新模型", "arrow.clockwise", compact: true) {
              c.send("refreshPeer") { c.notify("已重新验证连接，模型列表已更新。") }
            }.disabled(c.generating || !c.busy.isEmpty)
            Action("断开", "xmark", red: true, compact: true) {
              c.send("disconnect")
              c.peerKey = ""
            }.disabled((c.role == .air && c.generating) || !c.busy.isEmpty)
          }
          if let peer = s.peerDevice {
            HStack(spacing: 12) {
              Image(systemName: deviceSymbol(peer.name)).font(.system(size: 24)).foregroundStyle(
                Color.cobalt)
              Heading(peer.name, peer.summary)
              Spacer()
              StatusPill("远程设备", .teal, dot: true)
            }
          } else {
            Text("主机未共享硬件摘要，仍可使用已共享的模型。").desc()
          }
          CopyRow("服务地址", s.airURL)
          CopyRow("证书指纹", c.peerPin)
          if s.airModels.isEmpty { Text("没有可调用模型，请在主机模型库开启 API 共享。").desc() }
          ForEach(s.airModels) { model in
            HStack {
              Image(systemName: model.vision ? "photo" : "cube").foregroundStyle(Color.cobalt)
              Text(model.id).fontWeight(.semibold).fitOne()
              Tiny("doc.on.doc", "复制完整模型 ID") { c.paste(model.id) }
              StatusPill(model.vision ? "图文" : "文本", .cobalt)
              Spacer()
              Text(gb(model.weight_bytes) + "  ·  " + String(model.context_window) + " token")
                .desc()
              Action("对话", compact: true) { c.chatFrom(.air, select: model.id) }
            }
          }
        }.paper()
        VStack(alignment: .leading, spacing: 14) {
          SectionTitle("给其他应用使用") {
            if !s.bridgeURL.isEmpty {
              Action("关闭本机接口", red: true, compact: true) { c.send("closeBridge") }
            }
          }
          if s.bridgeURL.isEmpty {
            Text("如需在兼容 OpenAI Chat Completions 的桌面软件中调用模型，在本机开启一个只监听 127.0.0.1 的转发端口。").desc()
            HStack {
              Text("本机端口")
              TextField("18732", text: $c.peerPort).field().frame(width: 100)
              Spacer()
              Action("启用本机接口", "arrow.left.arrow.right", primary: true) {
                guard let n = Int(c.peerPort) else { return c.error("请填写端口。") }
                c.send("bridge", ["port": n])
              }
            }
          } else {
            CopyRow("Base URL", s.bridgeURL)
            Text("在应用里选择 OpenAI 兼容，填写上面的地址、从目标模型旁复制的完整 ID 与同一把设备 API Key。请保持本应用运行。").desc()
          }
        }.paper()
        Strip("连接信息为上一次验证的快照。新增共享后点「刷新模型」即可核对。地址变化请重新连接。退出本应用时，本机接口同时关闭。", "lock.shield", .teal)
      }
      if let savedPin = c.defaults.string(forKey: "peerPin") {
        HStack {
          Text("本机钥匙串只按证书指纹查找密钥，默认不保存。").desc()
          Spacer()
          Action("忘记设备", red: true, compact: true) {
            c.confirm = Confirmation(
              title: "忘记上次验证的设备？", detail: "清除已保存的地址、指纹、对应密钥和内存中的远程对话及草稿。主机上的密钥仍需单独撤销。", action: "忘记",
              destructive: true
            ) {
              do { try VaultKey.erase(savedPin) } catch {
                c.error(error.localizedDescription)
                return
              }
              c.forgetPeer()
            }
          }.disabled(c.generating || c.importing || !c.busy.isEmpty)
        }.padding(.horizontal, 4)
      }
    }
  }
  func input<C: View>(_ name: String, @ViewBuilder _ item: () -> C) -> some View {
    HStack(spacing: 10) {
      Text(name).font(.system(size: 13, weight: .medium)).frame(width: 96, alignment: .leading)
      item()
    }
  }
}
