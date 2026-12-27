# Orbital MLX on Apple silicon

[Download for macOS](https://github.com/FelixJiashengFu/Orbital-MLX/releases/latest) · [中文指南](快速上手.md) · [API and test notes](接口与验证.md)

Run text or vision models on a Mac you control. Use the same app to work locally, connect to another Mac over HTTPS, or give a desktop client an OpenAI-compatible Chat Completions endpoint. The UI is in Simplified Chinese.

![The app identifying a real Apple M2 MacBook Air](screens/workstation.png)

## Start with one Mac

1. Download the arm64 DMG, verify its checksum and drag the app to Applications. Orbital targets Apple silicon on macOS 15 or later. The build is ad hoc signed and has not been notarized by Apple. See [Apple’s guidance](https://support.apple.com/en-us/102445).
2. Open 工作站 and choose 设备详情 to see what macOS reports. No machine selection is required. The app reads the device family, physical memory, CPU and available GPU details. It estimates a weight budget and a starting context window. Existing window settings are retained when upgrading.
3. Open 模型库 to add a trusted MLX model folder or download a pinned public checkpoint. The app ships with its own runtime. Model weights are separate. If the disk is nearly full, change 存储位置 first.
4. Choose 启动本机服务 and 本机对话. Leave external access off if you only need local chat. Closing the window keeps the app in the menu bar. Quitting stops the service.

## Connect a second Mac

**On the host** enable the API switch for an installed model. In 密钥与直连, create a separate key for the other Mac. Select the actual network interface, enable HTTPS, and export the pairing file. Transfer the secret separately. Keep the certificate private key on the host.

**On the client** open 连接主机, import the file, compare the full certificate fingerprint through a trusted channel and supply the device key. Click 验证并连接, then 对话. The client does not need to download the model.

The optional hardware summary is disabled by default. If the host enables it, a paired client can see the product family, chip, unified memory and core counts. Refresh the model list after changing the setting. Serial numbers, UUIDs, local file paths and network adapter details are excluded.

## Use a desktop client

After pairing, select 启用本机接口 on the client Mac. Keep Orbital running and choose the OpenAI Chat Completions option in your other app.

| Field | Default |
|---|---|
| Base URL | `http://127.0.0.1:18732/v1` |
| API key | The host-issued device key |
| Model | The full shared model ID, including its quantization suffix |

Orbital supports model discovery, non-streaming and SSE chat, and embedded images for selected Qwen models. The Responses API, tool calls and embeddings are outside this release. PDF text extraction runs on the client. Use images for scanned pages.

## Away from home

A direct connection requires a reachable address. Orbital does not provide a relay or configure routers. Prefer a private network you control. Never expose the loopback HTTP ports. If the external address changes, update the address and verify the original fingerprint. Test on a separate network before relying on it.

Each key can use all shared models. Management stays on the host Mac. Usage statistics exclude conversation bodies. The release was tested on an M2 Mac with 16 GB running macOS 27. Pairing was tested over encrypted loopback. Other hardware profiles use fixtures. Physical two-Mac and public-network access are unverified.
