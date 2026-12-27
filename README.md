<div align="center">
  <img src="docs/AppIcon.png" width="108" alt="Orbital MLX">
  <h1>Orbital MLX</h1>
  <p><strong>把模型留在 Mac Studio，带着 MacBook Air 出门。</strong></p>
  <p>Private Apple Silicon inference for two Macs. Run text and vision models on one Mac and chat from the other over a direct, authenticated connection.</p>
  <p>
    <a href="https://github.com/FelixJiashengFu/Orbital-MLX/releases/latest"><strong>下载 macOS 版</strong></a>
    &nbsp; · &nbsp; <a href="docs/快速上手.md">中文指南</a>
    &nbsp; · &nbsp; <a href="docs/Quickstart.md">English</a>
    &nbsp; · &nbsp; <a href="docs/接口与验证.md">API 与实测</a>
  </p>
</div>

![工作站实机界面，M5 Max 为配置预设，实际测试机为 M2](docs/工作站.png)

## 一份应用，两种用法

| 在运行模型的 Mac 上 | 在随身的 Mac 上 |
|---|---|
| 添加已有 MLX 权重，或按需下载指定版本 | 导入配对文件，核对指纹，输入专用密钥 |
| 选择允许调用的模型，管理设备密钥 | 读论文、看图、审阅代码，也能连接其他桌面软件 |
| 查看推理队列、首段延迟、解码速度与内存峰值 | 在本机将 Chat Completions 请求转发给 Studio |

## 从第一次提问到异地使用

1. 在两台 Apple Silicon Mac 上分别打开同一款应用。先在 Studio 的「模型库」添加一款模型，启动本机服务，确认能回答问题。
2. 打开这款模型的 **API** 开关，在「密钥与直连」给 Air 创建一把密钥，选定网卡并开启 HTTPS。配对文件与密钥分开传递。
3. 在 Air 的「连接 Studio」导入文件、核对指纹并连接。先在同一网络完成第一次对话。只有一台 Mac 时，选「仅本机测试」也能演练。
4. 若在外地使用，先确认有一条可到达 Studio 的网络路径。应用不会配置路由器、自动打洞或使用云端中继。请查看[异地连接与故障判断](docs/网络与直连.md)。

> 目标为 macOS 15 及更新版本的 Apple Silicon。发行包自带解释器和推理组件，模型单独准备。使用本机临时签名，未公证。请在 [Releases](https://github.com/FelixJiashengFu/Orbital-MLX/releases) 核对 SHA-256。首次运行默认不监听端口。

## 在其他应用里填写 API

Air 配对成功后，点「启用本机接口」。适用于支持自定义 OpenAI Chat Completions 地址的原生客户端。以下是默认设置。

| 字段 | 内容 |
|---|---|
| Base URL | `http://127.0.0.1:18732/v1` |
| API Key | Studio 为这台 Air 单独签发的密钥 |
| Model | 从已共享模型列表复制完整 ID |

支持普通回答、流式输出、内嵌图片和用量统计。暂不提供 Responses API、工具调用或向量接口。见[可直接运行的 SDK 示例](docs/接口与验证.md)。

<table>
  <tr><td width="50%"><img src="docs/图文实测.png" alt="图文对话"></td><td width="50%"><img src="docs/本机测速.png" alt="本机测速"></td></tr>
  <tr><td align="center">图文对话与附件</td><td align="center">预热后取三轮中位数</td></tr>
</table>

实机验证使用 M2 16 GB 和独立的服务端、客户端进程。图中的远程调用经过同机加密回环连接。尚未在两台物理设备、M5 Max 或跨运营商网络上验证。模型输出可能有误，科研数值请对照原始材料。

## 本机运行机制

- 原生 SwiftUI 与 AppKit，包含工作站、模型库、设备密钥、用量记录、远程连接、对话、设置和菜单栏入口。
- 原生 MLX 通过 MLX-LM 加载本地文本模型，选定的 Qwen 图文系列由 MLX-VLM 加载。模型按需切换，默认 15 分钟空闲卸载。同一时刻使用一个推理线程。
- 控制路径只用父进程持有的标准输入输出管道。网络只提供模型发现与聊天。客户端不上传本地文件路径给远端，PDF 先在本机提取文字，图片压缩后作为内嵌数据发送。
- 首次安装不监听端口。Studio 端显式启动后本机接口为 127.0.0.1，外部 HTTPS 按网卡单独开启。Air 端验证设备指纹、密钥和模型列表后，可选为本机其他应用开放一个只转发指定请求的 127.0.0.1 端口。
- 默认无托管推理、账号服务或中继。首次下载权重或查看模型卡会连到 Hugging Face，用户也可只关联现有目录。运行时不执行模型仓库的 Python 文件。

## 源码组织

| 文件 | 作用 |
|---|---|
| mac/App.swift、Workspace.swift、Design.swift | 原生窗口、菜单栏、工作站和绘制组件 |
| mac/Controller.swift、Bridge.swift、Types.swift | 状态、进程通信、文件处理和钥匙串 |
| mac/Connections.swift、Library.swift、Chat.swift | 设备配对、模型管理、测速与对话 |
| engine/main.py | 本机命令、内存统计、测速、获取模型和聊天事件 |
| engine/library.py、catalog.json | 固定版本的模型清单、下载续传、完整性校验和本地登记 |
| engine/inference.py | 规范化请求、图像处理、按需加载和流式推理 |
| engine/api.py、private.py | 路由、队列、TLS、密钥、Air 接口与配置 |
| tests | 合约测试、真实双进程回环测试、SDK 兼容性与内置测速 |
| mac/QATests.swift | 只在使用 -DQA 的单独测试构建中运行的原生界面回归 |

## 从源码构建

使用已打包的应用无需安装开发工具。源码目标是 Apple Silicon、macOS 15 以上、带 Swift 与 macOS SDK 的命令行开发工具和 uv。已测试的编译器为 Swift 6.4.4，使用 Swift 5 语言模式和 macOS 27.3 SDK。构建需要联网下载固定的软件依赖和 MLX 二进制包。请把源码文件夹放在单独的父目录内，构建目录会在源码的同级创建。

```sh
bash scripts/build.sh
bash scripts/package.sh
```

脚本在同级 build 中创建 CPython 3.12 虚拟环境，按 requirements.lock 的精确版本安装运行子集，运行单元测试，打包可迁移解释器与配套的 Metal 库，将 Python 构建时的本机路径换成可迁移路径，编译图标与客户端，再做本机签名。默认拒绝覆盖已有应用。已安装运行环境后，仅修改 Swift 和 engine 源码时可运行 bash scripts/compile.sh 更新构建目录内的副本。

本项目使用 MLX-VLM 的图像推理接口，没有打包该项目独立的音视频服务器、训练、数据集与 Web UI 依赖，故使用 --no-deps 加固定清单。需要新增模型或训练模块时请单独解析依赖。scripts/catalog.py 仅供维护者在准备升级目录时联网生成候选清单，请审阅固定版本变化后再采用。应用不会自动升级模型。

### 主要组件和原始资料

[MLX](https://github.com/ml-explore/mlx) · [MLX-LM](https://github.com/ml-explore/mlx-lm) · [MLX-VLM](https://github.com/Neywa-Labs/mlx-vlm) · [aiohttp](https://docs.aiohttp.org/en/stable/client_advanced.html) · [cryptography](https://cryptography.io/en/latest/x509/tutorial/) · [Python](https://www.python.org/) · [PDFKit](https://developer.apple.com/documentation/pdfkit/pdfpage/string) · [Keychain Services](https://developer.apple.com/documentation/security/keychain-services)。

已打包组件的清单可从设置中打开。Python 许可保留在 runtime/lib/python3.12/LICENSE.txt，所用第三方包的元数据、声明和随附许可保留在 runtime/lib/python3.12/site-packages 各自目录中。模型不在软件包内，使用前请核对相应模型卡与许可。
