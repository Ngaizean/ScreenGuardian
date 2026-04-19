# ScreenGuardian PRD — 产品需求文档

> 版本: v0.1 (Draft)
> 日期: 2026-04-19
> 作者: Ngaizean + 臻臻

---

## 1. 背景与动机

### 1.1 问题描述

用户通过远程控制软件（如网易UU远程）操作 macOS 设备时，被控端物理屏幕会实时显示所有操作内容。当被控端设备处于公共/半公共空间（办公室、宿舍）时，旁人可以窥探用户的隐私操作。

### 1.2 现状

| 远程软件 | Windows 被控端 | macOS 被控端 |
|----------|---------------|-------------|
| 网易UU远程 | ✅ 防窥模式 + 关闭显示屏 | ❌ 不支持 |
| ToDesk | ✅ 隐私屏 | ❌ 不支持 |
| 向日葵 | ✅ 隐私屏 | ⚠️ 有限支持 |
| AnyDesk | ✅ 黑屏 | ❌ 不支持 |
| TeamViewer | ✅ 黑屏 | ❌ 不支持 |

**结论：macOS 被控端的隐私屏功能是普遍缺失的。**

### 1.3 开源生态

截至 2026-04-19，GitHub 上**不存在**针对此需求的现成开源方案。RustDesk 有社区讨论（#10909）但尚未实现。

---

## 2. 产品定位

**ScreenGuardian** 是一个轻量级 macOS 菜单栏工具，在被远程控制时自动保护物理屏幕隐私。

### 2.1 目标用户

- 远程办公/开发的 macOS 用户
- 需要在公共空间放置 Mac 的用户
- IT 运维人员（远程管理 macOS 设备）

### 2.2 非目标

- 不替代系统锁屏功能
- 不提供远程控制能力本身
- 不防物理接触攻击（拔电源、强制重启等）

---

## 3. 功能需求

### 3.1 P0 — 核心功能（MVP）

#### 3.1.1 远程进程检测

- 后台轮询（每 2 秒）检测预配置的远程控制进程列表
- 支持的默认进程：

| 软件 | 进程名 |
|------|--------|
| 网易UU远程 | `UUBooth`, `UUClient` |
| ToDesk | `ToDesk` |
| 向日葵 | `SunloginClient` |
| AnyDesk | `AnyDesk` |
| TeamViewer | `TeamViewer` |
| macOS 屏幕共享 | `ScreensharingAgent` |

- 用户可在设置中添加自定义进程名
- **去抖动**：进程出现后持续 2 次检测（4 秒）才触发，避免误报

#### 3.1.2 全屏黑窗覆盖

- 在**所有物理显示器**上创建全屏无边框黑色窗口
- 窗口级别：`CGShieldingWindowLevel()`（系统级隐私屏蔽层级）
- 窗口属性：
  - `NSWindow.StyleMask` = `.borderless`
  - 背景色 = 纯黑
  - `ignoresMouseEvents = false`（拦截所有鼠标事件）
  - `level = CGShieldingWindowLevel()`
- 可选：黑屏上显示自定义文字（如"屏幕已锁定"或自定义提示）

#### 3.1.3 菜单栏控制

- 菜单栏图标（默认：🔒）
- 状态指示：
  - 🔓 绿色 — 监控中，无远程会话
  - 🔴 红色 — 检测到远程会话，黑屏已激活
- 菜单项：
  - 状态文字（"监控中" / "已激活 - 检测到 UU远程"）
  - 手动开启/关闭黑屏
  - 暂停监控（15 分钟 / 1 小时 / 直到手动恢复）
  - 设置...
  - 关于 ScreenGuardian
  - 退出

#### 3.1.4 本地通知

- 检测到远程会话启动时，发送 macOS 本地通知："检测到远程控制会话，已自动启用屏幕保护"
- 远程会话结束时，发送通知："远程控制会话已结束，屏幕保护已关闭"

### 3.2 P1 — 安全增强

#### 3.2.1 密码保护

- 关闭黑屏需输入用户预设的本地密码（4-6 位 PIN）
- 密码错误 5 次后锁定 30 秒
- 密码存储：macOS Keychain（`com.screenguardian.pin`）
- 管理员密码验证可作为替代方案

#### 3.2.2 launchd 守护

- 注册为用户级 LaunchAgent（`~/Library/LaunchAgents/com.screenguardian.plist`）
- 进程异常退出后 1 秒内自动重启
- 设置面板提供"开机自启动"开关

#### 3.2.3 输入锁定

- 黑屏激活时，可选择锁定本地键盘和鼠标输入
- 仅允许：
  - 解锁快捷键（默认 `Cmd+Shift+L`）
  - 电源键（不可拦截）
- 通过 `CGEventTap` 实现输入拦截

### 3.3 P2 — 高级功能

#### 3.3.1 隐蔽模式

- 可选：将进程名伪装为系统进程（如 `com.apple.mdworker.helper`）
- 从 Dock 中隐藏（`LSUIElement = true`，默认即如此）
- 可选：从 Force Quit 对话框中隐藏

#### 3.3.2 自定义外观

- 黑屏背景可选：纯黑 / 渐变 / 自定义图片 / 屏保动画
- 自定义提示文字（字体、颜色、位置）
- 可选显示时钟（让旁人以为只是屏保）

#### 3.3.3 日志与审计

- 记录所有远程会话事件到 SQLite 数据库：
  - 远程软件名称
  - 会话开始/结束时间
  - 是否成功触发黑屏
  - 是否有密码尝试失败
- 前端可查看最近 30 天日志

#### 3.3.4 多用户场景

- 支持配置白名单：某些用户登录时不激活黑屏
- 支持配置地理位置触发：仅在公司/宿舍 Wi-Fi 下激活

---

## 4. 技术架构

### 4.1 技术栈

| 组件 | 选择 | 理由 |
|------|------|------|
| 语言 | Swift 5.9+ | 原生性能，直接调用 macOS API |
| UI 框架 | AppKit | 菜单栏应用最佳选择 |
| 配置存储 | UserDefaults + Keychain | 轻量级 |
| 日志存储 | SQLite (GRDB.swift) | 结构化查询 |
| 进程检测 | `ps` / `sysctl` | 轻量可靠 |
| 守护 | launchd | macOS 原生 |
| 构建 | SPM | 简洁，无 CocoaPods 依赖 |

### 4.2 项目结构

```
ScreenGuardian/
├── ScreenGuardian.xcodeproj
├── ScreenGuardian/
│   ├── App/
│   │   ├── AppDelegate.swift          # 应用入口
│   │   └── MenuBarController.swift     # 菜单栏图标与菜单
│   ├── Core/
│   │   ├── ProcessMonitor.swift        # 远程进程检测
│   │   ├── ScreenShield.swift          # 全屏黑窗管理
│   │   ├── InputGuard.swift            # 输入拦截
│   │   └── AuthManager.swift           # 密码验证
│   ├── Config/
│   │   ├── KnownProcesses.plist        # 预置远程软件进程列表
│   │   └── Settings.swift              # 用户偏好管理
│   ├── Persistence/
│   │   └── EventLog.swift              # SQLite 日志
│   └── Utils/
│       └── Constants.swift
├── ScreenGuardianLauncher/
│   └── main.swift                      # 看门狗进程
├── Resources/
│   ├── Assets.xcassets
│   └── Info.plist
├── com.screenguardian.plist            # launchd 配置
└── PRD.md
```

### 4.3 核心流程

```
┌─────────────────────────────────────────────┐
│              ProcessMonitor                  │
│  每 2s 轮询 ps aux | 检测远程控制进程         │
└──────────────────┬──────────────────────────┘
                   │ 进程出现/消失
                   ▼
┌─────────────────────────────────────────────┐
│            ScreenShield                      │
│  ┌─────────────┐  ┌─────────────┐           │
│  │ Display 1   │  │ Display 2   │  ...      │
│  │ 黑色全屏窗口  │  │ 黑色全屏窗口  │           │
│  └─────────────┘  └─────────────┘           │
└──────────────────┬──────────────────────────┘
                   │ 窗口就绪
                   ▼
┌─────────────────────────────────────────────┐
│             InputGuard                       │
│  CGEventTap 拦截本地键盘鼠标输入               │
│  白名单：解锁快捷键                           │
└──────────────────┬──────────────────────────┘
                   │
                   ▼
┌─────────────────────────────────────────────┐
│          MenuBarController                   │
│  状态栏图标：🔴 已激活 / 🔓 监控中            │
│  用户可通过快捷键 + PIN 解锁                  │
└─────────────────────────────────────────────┘
```

### 4.4 进程检测方案

```swift
// 方案 A：shell out 到 ps（简单可靠）
func detectRemoteProcesses() -> Set<String> {
    let output = shell("ps", "aux")
    return knownProcesses.filter { output.contains($0) }
}

// 方案 B：libproc（纯 Swift，无 shell 开销）
func detectRemoteProcesses() -> Set<String> {
    let pids = proc_listallpids(...)
    for pid in pids {
        let name = proc_name(pid, ...)
        // 匹配已知进程
    }
}
```

MVP 使用方案 A，后续可切换到方案 B。

---

## 5. 安全模型

### 5.1 威胁分析

| 威胁 | 等级 | 防护措施 |
|------|------|---------|
| 旁人偷看屏幕 | 高 | 全屏黑窗（P0） |
| 旁人操作键盘鼠标 | 中 | 输入锁定 + PIN（P1） |
| 旁人通过终端杀进程 | 中低 | launchd 守护 + 隐蔽进程名（P1/P2） |
| 旁人强制重启/关机 | 无 | 超出软件防护范围 |
| 远程控制者杀掉 ScreenGuardian | 无 | 远程控制者看不到屏幕，不知道存在此工具 |

### 5.2 安全边界

**ScreenGuardian 防的是"偷看"和"顺手操作"，不防"有预谋的物理攻击"。**

如果旁人有足够的时间和意愿（能接触键盘且知道你在用远程控制），理论上可以绕过。但对于"路过偷看"和"随手操作"的场景，ScreenGuardian 提供了足够的防护。

---

## 6. 用户体验

### 6.1 首次启动引导

1. 请求辅助功能权限（输入拦截需要）
2. 请求屏幕录制权限（窗口管理需要）
3. 设置本地 PIN 码
4. 选择要监控的远程软件（默认全选）
5. 选择是否开机自启动

### 6.2 日常使用

- **零操作**：正常使用时 ScreenGuardian 静默运行，菜单栏仅显示一个小图标
- **自动激活**：远程会话开始时，屏幕瞬间变黑
- **解锁**：按 `Cmd+Shift+L` → 输入 PIN → 黑屏关闭（此时远程会话仍在进行，旁人又能看到屏幕了）
- **远程结束**：远程会话结束时，黑屏自动消失

### 6.3 设置面板

- 通用：开机自启 / 自动检查更新 / 日志级别
- 进程管理：已监控软件列表 / 添加自定义进程
- 安全：修改 PIN / 输入锁定开关 / 隐蔽模式
- 外观：黑屏样式 / 提示文字 / 时钟显示
- 关于：版本信息 / 日志导出 / 重置

---

## 7. 发布计划

### 7.1 版本规划

| 版本 | 时间 | 内容 |
|------|------|------|
| v0.1 (Alpha) | 第 1 周 | 进程检测 + 黑窗覆盖 + 菜单栏 |
| v0.5 (Beta) | 第 2-3 周 | + PIN 保护 + launchd 守护 + 输入锁定 |
| v1.0 (Release) | 第 4 周 | + 自定义外观 + 日志 + DMG 分发 |

### 7.2 分发方式

- GitHub Releases（DMG + 源码）
- Homebrew Cask（可选）
- Mac App Store（需要沙盒适配，P2 考虑）

---

## 8. 开源策略

### 8.1 许可证

MIT License — 允许商业使用和修改

### 8.2 社区

- GitHub Issues 管理需求和 Bug
- README 中英文双语
- 贡献指南（CONTRIBUTING.md）

### 8.3 命名备选

- **ScreenGuardian** ✅（当前选择）
- PrivacyShield
- RemoteGuard
- BlankScreen

---

## 9. 待确认事项

- [ ] 确认 UU 远程 macOS 被控端的具体进程名（需实测）
- [ ] 确认 `CGShieldingWindowLevel()` 在 macOS 14/15 上的行为
- [ ] 确认远程控制者看到的画面是否也会变黑（不应该，因为远程软件走的是系统级屏幕捕获）
- [ ] 确认是否需要为看门狗进程单独签名（影响分发）
- [ ] 确认项目命名

---

*本文档待审阅后进入开发阶段。*
