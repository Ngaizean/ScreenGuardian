# ScreenGuardian PRD — 产品需求文档

> 版本: v1.0
> 日期: 2026-04-24
> 状态: 已实现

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

### 3.1 P0 — 核心功能

#### 3.1.1 远程进程检测

- 使用 `libproc`（`proc_listallpids` / `proc_name`）后台轮询检测，零 fork 开销
- 默认监控进程列表：

| 软件 | 进程名 |
|------|--------|
| 网易UU远程 | `UURemoteSession`, `UURemote`, `UURemoteServer`, `UURemoteService`, `UURemoteDaemon` |
| ToDesk | `ToDesk` |
| 向日葵 | `SunloginClient`, `SunloginClient_Desktop` |
| AnyDesk | `AnyDesk` |
| TeamViewer | `TeamViewer`, `TeamViewer_Service` |
| macOS 屏幕共享 | `ScreensharingAgent` |

- 用户可在设置中添加自定义进程名
- **去抖动**：进程出现后额外确认 1 次（2 秒）才触发，避免误报
- **UU 特化检测**：通过 `UURemoteServer.log` 的实时 `[Session:]` 心跳判断连接状态，心跳停止约 30 秒后自动恢复

#### 3.1.2 屏幕黑化

**方案**：DDC/CI 输入源切换（优先） + DDC 亮度暗屏/IOKit/Gamma/LUT/黑窗回退

- **DDC 输入源切换**：通过 `VCP 0x60` 将外接屏切到无信号输入源，默认目标 `0x06`、恢复 `0x05`
- **输入源 keep-alive**：激活期间周期性重写目标输入源，抑制显示器自动跳回有信号输入源
- **DDC 亮度暗屏**：输入源切换不可用时，通过 `VCP 0x10/0x12` 降低亮度和对比度
- **异常恢复**：输入源/亮度值持久化到磁盘，启动时自动检测并恢复上次未还原状态
- **信号处理**：SIGTERM/SIGINT 触发正常退出流程，确保输入源和亮度恢复

**多显示器支持**：
- 监听显示器热插拔事件自动适配
- 黑屏状态下插入/拔掉显示器时自动处理

#### 3.1.3 菜单栏控制

- 菜单栏图标状态：
  - 🔒 监控中
  - 🔴 已激活（显示检测到的远程软件名）
  - ⏸ 已暂停
- 菜单操作：手动开关黑屏、暂停监控（15 分钟 / 1 小时 / 无限期）、设置、退出

#### 3.1.4 本地通知

- 检测到远程会话启动/结束时发送 macOS 本地通知

### 3.2 P1 — 安全增强

#### 3.2.1 PIN 保护

- 关闭黑屏需输入 4-6 位数字 PIN
- 密码错误 5 次后锁定 30 秒
- 密码存储：macOS Keychain

#### 3.2.2 输入锁定

- `CGEventTap`（`cgSessionEventTap`）拦截本地键鼠输入
- 仅放行解锁快捷键 `Cmd+Shift+L`
- 权限不足时自动降级为仅黑屏，不拦截输入

#### 3.2.3 launchd 守护

- 注册为用户级 LaunchAgent，异常退出 1 秒内自动重启
- 设置中提供开机自启动开关

### 3.3 P2 — 已实现增强

#### 3.3.1 设置窗口

三个标签页：
- **通用**：输入源黑屏、DDC 暗屏、IOKit、Gamma/LUT、输入锁定、开机自启、遮罩文字
- **进程管理**：已监控进程列表、添加/移除自定义进程
- **安全**：PIN 状态查看、修改 PIN

#### 3.3.2 配置导入/导出

- JSON 格式导出当前配置（进程列表、偏好设置）
- 从 JSON 文件导入配置

#### 3.3.3 事件日志

- SQLite 存储所有事件（会话开始/结束、手动操作、PIN 尝试失败）

---

## 4. 技术架构

### 4.1 技术栈

| 组件 | 选择 | 理由 |
|------|------|------|
| 语言 | Swift | 原生性能，直接调用 macOS API |
| UI 框架 | AppKit | 菜单栏应用最佳选择 |
| 进程检测 | libproc | 零 fork 开销，纯系统调用 |
| 配置存储 | UserDefaults + Keychain | 轻量级 |
| 日志存储 | SQLite (C API) | 零外部依赖 |
| 构建 | Makefile + swiftc | 简洁，无 IDE 依赖 |

### 4.2 项目结构

```
ScreenGuardian/
├── Makefile
├── PRD.md
├── README.md
├── Resources/
│   ├── entitlements.plist
│   └── Info.plist
└── Sources/
    ├── main.swift                # 入口
    ├── AppDelegate.swift         # 应用协调器
    ├── MenuBarController.swift   # 菜单栏 UI
    ├── ProcessMonitor.swift      # 远程进程 + UU Session 心跳检测
    ├── ScreenShield.swift        # 隐私屏策略调度和异常恢复
    ├── DDCDisplayController.swift # DDC/CI 输入源/亮度控制
    ├── InputGuard.swift          # CGEventTap 输入锁定
    ├── AuthManager.swift         # PIN 认证 + Keychain
    ├── Settings.swift            # 偏好设置
    ├── SettingsWindowController.swift  # 设置窗口 + 配置导入导出
    ├── EventLog.swift            # SQLite 事件日志
    ├── LaunchAgentManager.swift  # launchd 管理
    └── Constants.swift           # 常量 + IOKit 声明
```

### 4.3 核心流程

```
App 启动 → 恢复上次未还原的亮度（crash recovery）
  → 创建组件 → 请求辅助功能权限 → 首次启动引导设置 PIN
  → ProcessMonitor.start()

ProcessMonitor（每 2s）：
  → proc_listallpids + proc_name 扫描远程软件进程
  → UU 额外读取 UURemoteServer.log 的 Session 心跳
  → 匹配监控列表 + 去抖确认
  → 检测到远程会话 → delegate.remoteSessionDidStart()
  → UU 心跳停止约 30 秒或其他远程进程消失 → delegate.remoteSessionDidEnd()

远程会话开始：
  → ScreenShield.activate() → DDC 输入源切到目标值并持久化恢复信息
  → DDCDisplayController 启动 keep-alive 定时重写目标输入源
  → 如启用输入锁定则 InputGuard.start()
  → MenuBar 更新状态 + 发送通知 + 记录日志

用户解锁或会话结束：
  → deactivateShield() → 停止 keep-alive + 恢复输入源/亮度 + 停止输入拦截 + 清理恢复文件
```

---

## 5. 安全模型

### 5.1 威胁分析

| 威胁 | 等级 | 防护措施 |
|------|------|---------|
| 旁人偷看屏幕 | 高 | DDC 输入源切换 + keep-alive / DDC 暗屏回退 |
| 旁人操作键盘鼠标 | 中 | 可选 CGEventTap 输入锁定 + PIN |
| 旁人通过终端杀进程 | 中 | launchd 守护 + 秒级重启 |
| 应用异常退出导致输入源未恢复 | 中 | 输入源/亮度持久化 + 启动时自动恢复 |
| 旁人强制重启/关机 | 无 | 超出软件防护范围 |

---

## 6. 后续规划

### 6.1 待验证项

- [x] UU 远程端对 DDC 输入源切换方案的兼容性测试
- [x] 当前外接显示器 DDC/CI `VCP 0x60` 输入源切换验证
- [ ] 非 UU 远程软件的会话级触发/恢复检测

### 6.2 未来功能

- [ ] Developer ID 签名 + Apple 公证
- [ ] Homebrew Cask 分发
- [ ] 自定义外观（渐变/图片/屏保）
- [ ] 多用户白名单 / 地理位置触发

---

*本文档已与实际代码实现同步更新。*
