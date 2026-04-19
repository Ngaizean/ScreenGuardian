# ScreenGuardian 🖥️🔒

**macOS 被远程控制时的隐私护盾**

当你通过远程控制软件（UU远程、ToDesk、向日葵等）操作 Mac 时，ScreenGuardian 自动在物理屏幕上覆盖全屏黑窗，防止旁边的人窥探你的操作。

## 核心特性

- 🔍 **自动检测** — 检测远程控制进程启动，自动触发黑屏
- 🖤 **全屏覆盖** — 所有显示器覆盖高优先级黑窗，不可被窗口管理器移除
- 🔐 **密码保护** — 关闭黑屏需输入本地密码，防止旁人操作
- ♻️ **守护进程** — launchd 注册，被杀后秒级重启
- 🕵️ **隐蔽进程** — 可选伪装进程名，增加绕过难度
- ⌨️ **快捷键** — 本地用户可通过快捷键临时切换

## 支持的远程控制软件

| 软件 | 进程名 |
|------|--------|
| 网易UU远程 | `UUBooth` / `UUClient` |
| ToDesk | `ToDesk` |
| 向日葵 | `SunloginClient` |
| AnyDesk | `AnyDesk` |
| TeamViewer | `TeamViewer` |
| macOS 屏幕共享 | `ScreensharingAgent` |
| 自定义 | 用户可添加 |

## 系统要求

- macOS 13.0 (Ventura) 及以上
- Apple Silicon & Intel 均支持

## 许可证

MIT License

## 致谢

灵感来源于 RustDesk [#10909](https://github.com/rustdesk/rustdesk/discussions/10909) 和 [flockscreen](https://github.com/jaylinski/flockscreen)。
