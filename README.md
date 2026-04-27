# ScreenGuardian

**macOS 被远程控制时的隐私护盾**

当你通过远程控制软件（当前重点支持 UU远程）操作 Mac 时，ScreenGuardian 自动把本地外接显示器切到无信号输入源并持续保持，防止旁边的人窥探，同时尽量保持远程端画面正常。

## 核心特性

- **UU 会话检测** — 结合 UU 常驻进程和 `UURemoteServer.log` 的实时 Session 心跳判断连接状态
- **输入源隐私屏** — 通过 DDC/CI `VCP 0x60` 将外接屏切到无信号输入源，并用 keep-alive 抑制显示器自动跳回
- **硬件暗屏回退** — 输入源策略不可用时回退到 DDC/CI 亮度/对比度暗屏
- **安全恢复** — 激活前保存输入源/亮度，关闭、退出或崩溃重启后尝试恢复
- **输入锁定默认关闭** — 避免拦截 UU 远程键鼠；如需本地防触碰可在设置中手动开启
- **PIN 保护** — 4-6 位数字 PIN 码，5 次错误后锁定 30 秒
- **设置窗口** — 简化为开机自启、输入锁定、显示器检测和黑屏测试
- **配置导入导出** — JSON 格式，方便多设备部署
- **事件日志** — SQLite 记录所有远程会话事件
- **守护进程** — launchd 管理，开机自启 + 崩溃秒级重启
- **快捷键** — `⌘⇧L` 解锁（需先输入 PIN）

## 支持的远程控制软件

| 软件 | 进程名 |
|------|--------|
| 网易UU远程 | `UURemoteSession` / `UURemote` / `UURemoteServer` / `UURemoteService` / `UURemoteDaemon` |
| ToDesk | `ToDesk` |
| 向日葵 | `SunloginClient` / `SunloginClient_Desktop` |
| AnyDesk | `AnyDesk` |
| TeamViewer | `TeamViewer` / `TeamViewer_Service` |
| macOS 屏幕共享 | `ScreensharingAgent` |
| 自定义 | 用户可在设置中添加 |

## 系统要求

- macOS 13.0 (Ventura) 及以上
- Apple Silicon & Intel 均支持
- 外接显示器 DDC/CI 支持需要显示器和连接方式配合

## 黑化策略说明

ScreenGuardian 按以下优先级尝试：

1. **DDC/CI 输入源切换**（推荐） — 通过 `VCP 0x60` 将外接显示器切到无信号输入源，默认目标 `0x06`，恢复 `0x05`。
2. **DDC/CI 亮度暗屏** — 通过 `VCP 0x10/0x12` 将亮度和对比度降到最低，适合作为输入源切换失败时的回退。
3. **IOKit 背光控制** — 通过 `IODisplaySetFloatParameter` 控制支持的内建屏/Apple 显示器。
4. **Gamma/LUT/黑窗覆盖** — 仅保留为实验/最后回退；UU 会采集黑窗，LUT 容易被 macOS 恢复。

> 在设置中可以独立开关输入源黑屏、DDC 暗屏、IOKit 和 Gamma/LUT 策略。

## 编译与运行

```bash
# 编译
make

# 运行
make run

# 安装到 /Applications
make install

# 打包 DMG（本地测试，不签名）
make dmg

# 生成未签名 DMG 并发布到 GitHub Release
scripts/package.sh --skip-sign --github-release

# 清理
make clean
```

## 首次启动

1. 建议先用 `scripts/verify_ddc_input.swift` 确认当前显示器输入源值和可用的无信号输入源。
2. 首次启动后 ScreenGuardian 静默运行在菜单栏。
3. 如需本地键鼠锁定，再在设置中开启输入锁定并授予辅助功能权限。

## 日常使用

- **自动激活**：UU Session 心跳出现 → 外接屏切到目标输入源并保持
- **自动恢复**：UU Session 心跳停止后约 30 秒 → 恢复原输入源
- **显示器检测**：设置页点击“检测显示器”，查看当前输入源和推荐黑屏方案
- **黑屏测试**：设置页输入测试时长，点击“测试黑屏并自动恢复”
- **菜单栏操作**：点击菜单栏图标可手动开启/关闭、暂停监控、打开设置
- **输入锁定**：默认关闭；开启后需用 `⌘⇧L` + PIN 解锁

## 未签名 DMG 安装

当前 Release 先发布未签名 DMG。首次打开时如果 macOS 阻止启动，请在 Finder 中右键 `ScreenGuardian.app`，选择“打开”。如果测试中显示器未恢复，可运行：

```bash
/tmp/verify_ddc_input set 0x05 1
```

## DDC/CI 验证工具

项目包含独立的外接显示器 DDC/CI 验证脚本：

```bash
# 编译输入源验证工具
swiftc scripts/verify_ddc_input.swift -o /tmp/verify_ddc_input

# 查看当前输入源
/tmp/verify_ddc_input list

# 切到目标输入源 0x06，10 秒后自动恢复
/tmp/verify_ddc_input test 0x06 10 1

# 持续保持目标输入源，验证显示器是否会自动跳回
/tmp/verify_ddc_input hold 0x06 20 1

# 手动恢复
/tmp/verify_ddc_input set 0x05 1
```

## 项目结构

```
Sources/
├── main.swift                # 入口
├── AppDelegate.swift         # 应用协调器
├── MenuBarController.swift   # 菜单栏 UI
├── ProcessMonitor.swift      # 远程进程 + UU Session 心跳检测
├── ScreenShield.swift        # 隐私屏策略调度和异常恢复
├── DDCDisplayController.swift # DDC/CI 输入源/亮度控制
├── InputGuard.swift          # CGEventTap 输入锁定（默认关闭）
├── AuthManager.swift         # PIN 认证 + Keychain
├── Settings.swift            # 偏好设置
├── SettingsWindowController.swift  # 设置窗口 + 配置导入导出
├── EventLog.swift            # SQLite 事件日志
├── LaunchAgentManager.swift  # launchd 守护管理
└── Constants.swift           # 常量 + IOKit 声明
scripts/
├── verify_ddc_input.swift    # DDC 输入源验证工具
├── verify_ddc_brightness.swift # DDC 亮度验证工具
├── verify_native_brightness.swift # DisplayServices 验证工具
├── diagnose_uu_session.sh    # UU 会话状态诊断脚本
├── verify.sh                 # 旧版交互兼容性验证脚本
└── package.sh                # DMG 打包脚本
```

## 技术栈

| 组件 | 选择 |
|------|------|
| 语言 | Swift (AppKit) |
| 会话检测 | libproc + UU Server 日志心跳 |
| 外接屏控制 | DDC/CI via IOAVServiceWriteI2C |
| 主隐私策略 | VCP 0x60 输入源切换 + keep-alive |
| 回退策略 | DDC 亮度暗屏 / IOKit / Gamma/LUT / 黑窗 |
| 输入锁定 | CGEventTap（默认关闭，需辅助功能权限） |
| PIN 存储 | macOS Keychain |
| 日志 | SQLite (C API) |
| 构建 | Makefile + swiftc |

## 许可证

MIT License
