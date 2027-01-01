<p align="center">
  <img src="docs/assets/orbital.svg" width="100%" alt="Orbital MLX · Apple silicon 上的本地推理与 Mac 间直连">
</p>

<h2 align="center">在一台 Mac 上运行模型，从另一台 Mac 继续工作</h2>

<p align="center">
  自动识别当前 Mac 的芯片、内存和可用资源。单机可以离线对话，两台设备可以通过 HTTPS 直接连接。
</p>

<p align="center">
  <a href="https://github.com/FelixJiashengFu/Orbital-MLX/releases/latest"><img src="docs/assets/download.svg" width="228" alt="下载 macOS 版"></a>
</p>

<p align="center">
  <a href="docs/快速上手.md"><strong>快速上手</strong></a>　·　
  <a href="docs/Quickstart.md">English</a>　·　
  <a href="docs/设备识别.md">设备识别</a>　·　
  <a href="docs/接口与验证.md">API 示例</a>　·　
  <a href="CHANGELOG.md">更新记录</a>
</p>

<p align="center"><a href="https://github.com/FelixJiashengFu/Orbital-MLX#start-of-content" title="打开仓库后，点击右上角的 Star"><img src=".github/star-zh.svg" width="182" height="36" alt="在 GitHub 点星 · Orbital-MLX"></a></p>

<p align="center"><sub>Apple Silicon　 ·　 macOS 15+　 ·　 SwiftUI　 ·　 MLX-LM / MLX-VLM　 ·　 简体中文界面</sub></p>

<img src="docs/screens/workstation.png" width="100%" alt="在 MacBook Air M2 上运行 Orbital，工作站显示本机硬件、MLX 占用、模型和访问状态">

<p align="center"><sub>实机界面 · MacBook Air / Apple M2 / 16 GB　　截图中的端口用于本机回环测试。</sub></p>

## 打开应用，它就知道自己在哪台 Mac 上

<table>
  <tr>
    <td width="44%" valign="middle">
      <img src="docs/screens/device.png" width="100%" alt="设备详情，包含 CPU 核心分组、GPU、系统卷和模型卷读数">
    </td>
    <td width="56%" valign="middle">
      <h3>本机到底能放多大的模型？</h3>
      <p><strong>先看硬件。</strong> 产品名、芯片、CPU 分组、GPU 核数和统一内存来自当前系统。更换电脑后无需手动选择机型。</p>
      <p><strong>再看预算。</strong> 结合物理内存与 Metal 建议工作集，估算可以交给权重的空间。上下文支持自动调整，也可以手动限制。</p>
      <p><strong>下载前看磁盘。</strong> 系统卷与模型卷分开统计。安装在外置盘时，目录会按该盘剩余空间检查下载条件。</p>
      <p><a href="docs/设备识别.md">读数从哪里来，预算怎么算 →</a></p>
    </td>
  </tr>
</table>

## 从第一条回答到第二台 Mac

> **源码分支更新**　添加模型后可以直接对话、测速，全程无需监听端口。已发布的 [v1.1.0 安装包](https://github.com/FelixJiashengFu/Orbital-MLX/releases/tag/v1.1.0) 仍需先启动本机服务。下方步骤适用于当前源码，实机截图和性能记录来自旧版。

| | 操作 | 成功标志 |
|---|---|---|
| **01　添加模型** | 在「工作站」添加已有 MLX 权重，或按预算下载试用模型。「模型库」可按图文、用途和续传状态筛选。 | 校验通过后，模型旁出现「对话」按钮。 |
| **02　本机对话** | 点「本机对话」或模型旁的「对话」，输入问题后按 ⌘↩。 | 收到流式回答，能在「用量记录」看到耗时。 |
| **03　按需共享** | 按「密钥与直连」提示选择模型、签发密钥、启动本机服务并开启 HTTPS。在另一台 Mac 导入配对文件，核对指纹并单独输入密钥。 | 能看到共享模型，并且在主机上找到对应请求记录。 |

本机和远程各保留一份内存中的对话、草稿、附件和参数。切换位置可以接着写。回答中断时可以「取回编辑」或直接「重试」，新草稿会保留。换到不同证书的主机时，应用会先提示，验证成功后才清空原远程内容。退出前请导出需要保存的对话。

仅使用一台 Mac 时，完成前两步即可。安装包自带 Python 和 MLX，权重另行准备。发行版使用本机临时签名，未经 Apple 公证。请核对下载页的 `SHA256SUMS.txt` 并阅读[安装说明](docs/快速上手.md)。

## 让常用的桌面应用也能调用模型

<img src="docs/assets/connection.svg" width="100%" alt="第三方桌面应用通过本机接口访问 Orbital 客户端，后者验证证书指纹并用 HTTPS 连接运行 MLX 的主机">

在配对成功的客户端点击「启用本机接口」。填入下列参数后，兼容软件可以使用另一台 Mac 上的模型。

| 客户端字段 | 默认值或填写方式 |
|---|---|
| API 类型 | OpenAI Compatible · Chat Completions |
| Base URL | `http://127.0.0.1:18732/v1` |
| API Key | 主机单独为这台设备签发的密钥 |
| Model | 从共享列表复制完整 ID，例如 `Qwen3-4B-4bit` |

支持模型发现、普通与流式聊天、部分 Qwen 模型的内嵌图片输入。暂不支持 Responses API、工具调用和向量接口。查看 [Python SDK 示例及错误码](docs/接口与验证.md)。

> [!IMPORTANT]
> **仓库公开，模型默认不共享。** 应用首次运行不监听端口。共享需要你在主机上打开相应开关。跨网络使用时，设备之间必须已有可达路径。Orbital 不提供云中继，也不自动修改路由器或防火墙。[检查异地直连条件 →](docs/网络与直连.md)

## 在同一台机器上比较效果与速度

<table>
  <tr>
    <td width="50%" valign="top"><a href="docs/screens/chat.png"><img src="docs/screens/chat.png" width="100%" alt="Qwen3 4B 通过远程模式完成浓度换算"></a><br><strong>先问一道能核实答案的问题</strong><br>这次用 0.025 mol/L 换算为 25 mmol/L。还可以添加 PDF 文字或图片，核对证据和单位。</td>
    <td width="50%" valign="top"><a href="docs/screens/usage.png"><img src="docs/screens/usage.png" width="100%" alt="用量页上的预热与三轮解码测速"></a><br><strong>再用相同的短题复测</strong><br>一次预热、三轮取中位数。首段延迟、解码速度和内存峰值分别显示，可导出请求统计。</td>
  </tr>
</table>

**本次实测**　MacBook Air M2 · 16 GB · Qwen3 4B 4-bit · 温度 0 · 每轮 96 个输出 token。

| 首段可见正文 | 解码中位数 | MLX 峰值 |
|:---:|:---:|:---:|
| **0.40 s** | **31.8 token/s** | **2.5 GB** |

以上是一次短题实测。远程调用以同一台 Mac 上的加密回环连接验证，其他机型的识别逻辑通过模拟数据检查。尚未实测独立双机、公网入站或 M5 Max 性能。[完整验证范围 →](docs/接口与验证.md)

<details>
<summary><strong>更多实机界面 · 模型目录与对话入口</strong></summary>

| 按硬件和磁盘余量查看模型 | 在对话中选择论文、谱图或代码任务 |
|:---:|:---:|
| ![模型库](docs/screens/catalog.png) | ![对话快捷入口](docs/screens/prompts.png) |

</details>

## 你的数据会去哪里？

- **仅在本机使用**　导入已有权重后可以离线推理，不需要推理服务账号。主动下载权重和查看模型卡时才需要访问相应外部站点。
- **连接另一台 Mac**　聊天内容和附件会传给选定的主机。硬件摘要默认不共享，启用后只提供机型、芯片、内存和核数。
- **保存在磁盘上的内容**　配置、密钥摘要、设备证书和最近 100 条请求统计。对话正文默认不写入聊天历史，用户可以手动导出 Markdown。

## 从源码运行

先运行 `bash scripts/check.sh` 检查引擎和客户端，无需权重。Linux 和 WSL 可运行 Python 测试，在装有 Swift 工具链时也会运行独立 Swift 测试。macOS 还会检查发行版与 QA 构建，并用模拟通信测试原生控制器。

在 Apple Silicon Mac 上准备好 Swift 命令行开发工具与 uv，然后在仓库根目录构建应用与安装镜像。

```sh
bash scripts/build.sh
bash scripts/package.sh
```

构建产物在仓库同级的 `build/` 目录。已安装 DMG 的用户无需执行这两步。

[构建与源码导览](docs/开发与构建.md)　·　[硬件识别测试](tests/test_machine.py)　·　[接口测试](tests/test_contract.py)　·　[问题反馈](https://github.com/FelixJiashengFu/Orbital-MLX/issues)

---

<p align="center"><sub>Built with <a href="https://github.com/ml-explore/mlx">MLX</a> · <a href="https://github.com/ml-explore/mlx-lm">MLX-LM</a> · <a href="https://github.com/Neywa-Labs/mlx-vlm">MLX-VLM</a></sub></p>
