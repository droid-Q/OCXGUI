# OcxDeck

原生 macOS 菜单栏应用，用于管理 [OpenCodex](https://github.com/lidge-jun/opencodex)：

- 每 8 秒通过 `ocx status --json` 检测代理和动态端口
- 一键用默认浏览器打开 Web GUI；代理未运行时由 `ocx gui` 自动启动
- 每次打开菜单查询 OpenCodex 当前/最新版本，有新版时可一键升级
- 使用用户级 LaunchAgent 开启或取消 OcxDeck 自动启动
- 一键安装 `ocx service install`（launchd 常驻）
- 一键安装 `ocx codex-shim install`（Codex 使用时按需启动）

要求 macOS 13 或更高版本，且终端中已经可以执行 `ocx`。

```bash
swift test
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open "build/OcxDeck.app"
```

也可以直接用 Xcode 打开 `Package.swift` 运行。应用不存储 OpenCodex 配置或凭据；它通过用户的登录 shell 调用官方 `ocx` CLI，因此没有启用 App Sandbox。
