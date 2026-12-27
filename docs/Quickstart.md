# Orbital MLX for two Macs

The same app runs on a Mac Studio and a MacBook Air. The Studio loads MLX weights. The Air can chat directly or give local desktop apps an OpenAI-compatible endpoint. Neither an external inference account nor a hosted relay is required.

[Download the latest release](https://github.com/FelixJiashengFu/Orbital-MLX/releases/latest) · [中文指南](快速上手.md)

## Install

Use Apple Silicon and macOS 15 or later. The app is ad hoc signed and has no Apple notarization. Verify the download before you open it. See [Apple’s app security guidance](https://support.apple.com/en-us/102445). Open the DMG and drag the app to Applications. The runtime is bundled. Model weights are separate.

## Pair on the same network first

1. **Studio** — In 模型库, select a trusted MLX model folder or download a model. In 工作站, start the local service. Test a short message locally.
2. **Studio** — Enable the API switch only on models you want to share. In 密钥与直连, issue a key for the Air. Save it when it is shown. Select the connected network interface, start HTTPS, and export the pairing file.
3. **Air** — In 连接 Studio, import the file. Verify the full SHA-256 certificate fingerprint through a trusted channel. Supply the device key separately. Select 验证并连接 and send a test message. The client does not need to load any weights.
4. **Optional** — Enable 启用本机接口 on the Air. Use the default base URL `http://127.0.0.1:18732/v1`, the same device key and an exact model ID from the server. Keep Orbital open.

Each device key can use all shared models. Management is restricted to the Studio UI. Revoking a device key stops new requests. Closing the window leaves the app in the menu bar. Quitting stops the service. External HTTPS must be enabled explicitly after relaunch.

## Work away from home

Direct HTTPS needs a reachable address. The app does not traverse carrier NAT, provide a relay, configure your router or expose an internet port for you. Prefer a private network you control. Never expose the loopback HTTP ports. If the external address changes, update the address on the Air and verify the original fingerprint. Test from a second network before relying on the setup.

## API and limitations

The API implements `GET /v1/models`, model detail and `POST /v1/chat/completions`, including SSE streaming and inline images for selected Qwen vision models. Responses API, tool calls and embeddings are outside this release. Text-layer PDF extraction runs on the client. Use images for scanned pages. The app stores usage statistics, not conversation bodies.

The UI is in Chinese. Tests were run on an M2 Mac with 16 GB and macOS 27, including two isolated processes connected through encrypted loopback. Physical two-Mac deployments, other operating system versions, public internet access and M5 Max performance have not been tested.
