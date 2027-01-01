# Orbital MLX v1.2.0 on Apple silicon

[Download v1.2.0 for macOS](https://github.com/FelixJiashengFu/Orbital-MLX/releases/tag/v1.2.0) · [中文指南](快速上手.md) · [API and test notes](接口与验证.md)

Run text or vision models on a Mac you control. Use the same app to work locally, connect to another Mac over HTTPS, or give a desktop client an OpenAI-compatible Chat Completions endpoint. The UI is in Simplified Chinese.

**In v1.2.0, you can chat and benchmark locally with the API service off.** Earlier versions require 启动本机服务 first. See the [v1.1.0 guide](https://github.com/FelixJiashengFu/Orbital-MLX/blob/v1.1.0/docs/Quickstart.md).

![Orbital MLX v1.1.0 identifying an Apple M2 MacBook Air](screens/workstation.png)

*This screenshot shows the v1.1.0 workstation. The steps below use the v1.2.0 controls.*

## Start with one Mac

1. Download the arm64 DMG and `SHA256SUMS.txt` into the same folder. Run `shasum -a 256 -c SHA256SUMS.txt` there. Once it reports `OK`, open the DMG and drag the app to Applications. Orbital targets Apple silicon on macOS 15 or later. The build is ad hoc signed and has not been notarized by Apple. See [Apple’s guidance](https://support.apple.com/en-us/102445).
2. Open 工作站 and choose 设备详情 to see what macOS reports. No machine selection is required. The app reads the device family, physical memory, CPU and available GPU details. It estimates a weight budget and a starting context window. Existing window settings are retained when upgrading.
3. Open 模型库 and add a trusted local model folder or download a pinned checkpoint. Weights are separate from the bundled runtime. Search by model ID, tag or task and filter for 可下载 (fits the current budget and disk), 图文 (vision) or 纯文本 (text only).
4. Click 对话 beside an installed model or 本机对话 in 工作站. Send with ⌘↩. For a benchmark, open 用量记录 and choose 开始测速. Both work with the API service off and require no keys or listening ports.

The downloader retries transient errors. After a pause or interruption, resume a suggested download in 工作站 or use 可续传 in 模型库. Keep the same 存储位置 so Orbital can check and reuse downloaded files. Changing the directory does not move existing files.

## Continue a conversation

- Local and remote chat each keep one conversation and draft in memory. Remote requests send the relevant history and attachments to the selected host. While the app stays open, reconnecting with the same verified fingerprint restores that conversation. If remote content exists, switching fingerprints requires confirmation. Only successful verification of a different host clears the previous remote conversation.
- If a reply fails or you stop it, choose 重试 to resend the original question and attachment with the current model and settings. Your new draft stays intact. 取回编辑 restores the question for editing and asks before replacing a draft. A new question skips interrupted turns entirely.
- After disconnecting, you can still read and export the active conversation via 导出对话. Markdown includes attachment names and omits file contents and unsent drafts. 忘记设备 also removes the remote conversation and saved connection details. Closing the window keeps Orbital in the menu bar. Quitting ends the session and clears both conversations.

## Connect a second Mac

**On the host** follow the steps in 密钥与直连. Enable the API switch for the model, create a separate key for the other Mac and click 启动本机服务. Select the actual network interface, enable HTTPS, and export the pairing file. Transfer the secret separately. Keep the certificate private key on the host.

**On the client** open 连接主机, import the file, compare the full certificate fingerprint through a trusted channel and supply the device key. Click 验证并连接, then 对话. The client does not need to download the model.

The optional hardware summary is disabled by default. If the host enables it, a paired client can see the product family, chip, unified memory and core counts. Refresh the model list after changing the setting. Serial numbers, UUIDs, local file paths and network adapter details are excluded.

## Use a desktop client

**On the Mac running the model**, enable the model’s API switch, create a key and click 启动本机服务. Point the desktop app at `http://127.0.0.1:18731/v1` by default. HTTPS sharing can stay off. Stopping the service closes the host API and HTTPS listeners. Local chat and benchmarks in Orbital keep running.

**On a paired Mac**, select 启用本机接口. Keep Orbital running and choose the OpenAI Chat Completions option in the desktop app.

| Field | Default |
|---|---|
| Base URL | `http://127.0.0.1:18732/v1` |
| API key | The host-issued device key |
| Model | Copy the full ID from the shared model’s row, including its quantization suffix |

Orbital supports model discovery, non-streaming and SSE chat, and embedded images for selected Qwen models. The Responses API, tool calls and embeddings are outside this release. PDF text extraction runs on the client. Use images for scanned pages.

## Away from home

A direct connection requires a reachable address. Orbital does not provide a relay or configure routers. Prefer a private network you control. Never expose the loopback HTTP ports. If the external address changes, update the address and verify the original fingerprint. Test on a separate network before relying on it.

Each key can use all shared models. Management stays on the host Mac. Usage statistics exclude conversation bodies. The original v1.1.0 release was tested on an M2 Mac with 16 GB running macOS 27. Pairing was tested over encrypted loopback. Other hardware profiles use fixtures. Physical two-Mac and public-network access remain unverified.
