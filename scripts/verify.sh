#!/bin/bash
# ScreenGuardian 远程软件兼容性验证脚本
# 用法: ./scripts/verify.sh
#
# 验证内容:
#   1. 黑窗方案 — CGShieldingWindowLevel 黑窗是否被远程软件捕获
#   2. IOKit 方案 — 背光关闭后远程端是否正常
#   3. 进程名确认 — 各远程软件的实际进程名

set -euo pipefail

RESULTS_DIR="verification_results"
RESULT_FILE="$RESULTS_DIR/result_$(date +%Y%m%d_%H%M%S).md"

mkdir -p "$RESULTS_DIR"

cat > "$RESULT_FILE" <<HEADER
# ScreenGuardian 兼容性验证报告
> 日期: $(date '+%Y-%m-%d %H:%M:%S')
> 系统: $(sw_vers -productName) $(sw_vers -productVersion)
> 芯片: $(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo "Apple Silicon")

---

## 进程名确认

HEADER

echo ""
echo "=========================================="
echo " ScreenGuardian 兼容性验证"
echo "=========================================="
echo ""

# ---- Step 1: 进程名确认 ----
echo "--- Step 1: 检测已安装的远程软件进程名 ---"
echo ""

KNOWN_PROCESSES="UUBooth UUClient ToDesk SunloginClient SunloginClient_Desktop AnyDesk TeamViewer TeamViewer_Service ScreensharingAgent"

echo "当前运行的远程软件相关进程:" >> "$RESULT_FILE"
echo '```' >> "$RESULT_FILE"
for proc in $KNOWN_PROCESSES; do
    if pgrep -x "$proc" > /dev/null 2>&1; then
        echo "  [运行中] $proc"
        echo "  [运行中] $proc" >> "$RESULT_FILE"
    fi
done

# 也搜索可能相关的进程
echo "" >> "$RESULT_FILE"
echo "所有可能相关的进程（含关键词匹配）:" >> "$RESULT_FILE"
ps -eo comm= | grep -iE 'uu|todesk|sunlogin|anydesk|teamviewer|screen|remote|vnc' >> "$RESULT_FILE" 2>/dev/null || echo "  无匹配" >> "$RESULT_FILE"
echo '```' >> "$RESULT_FILE"
echo ""

echo "请确认: 各远程软件已安装但处于【未连接】状态。"
read -p "按 Enter 继续..."

# ---- Step 2: 黑窗验证 ----
echo ""
echo "--- Step 2: 黑窗方案验证 ---"
echo ""
echo "即将创建全屏黑窗（CGShieldingWindowLevel）。"
echo "然后用远程软件连接，检查远程端是否看到黑屏。"
echo ""

# 创建最小 Swift 验证程序
VERIFY_SRC="/tmp/sg_verify_blackwindow.swift"
cat > "$VERIFY_SRC" <<'SWIFT'
import Cocoa
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)

print("创建全屏黑窗中...")
for screen in NSScreen.screens {
    let w = NSWindow(contentRect: screen.frame,
        styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
    w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
    w.backgroundColor = .black
    w.isOpaque = true
    w.ignoresMouseEvents = true
    w.hasShadow = false
    w.orderFrontRegardless()
}

print("黑窗已激活！请在远程端检查是否能正常看到屏幕内容。")
print("")
print("输入 y = 远程端正常（看不到黑窗）")
print("输入 n = 远程端也变黑了")
print("输入 q = 退出")
print("")

var result = ""
while true {
    let input = readLine()?.lowercased() ?? ""
    if input == "y" {
        result = "✅ 远程端正常"
        break
    } else if input == "n" {
        result = "❌ 远程端也变黑"
        break
    } else if input == "q" {
        result = "⏭ 已跳过"
        break
    }
    print("请输入 y/n/q")
}

print("结果: \(result)")
SWIFT

echo "编译验证程序..."
swiftc -O -framework Cocoa -o /tmp/sg_verify_blackwindow "$VERIFY_SRC" 2>/dev/null

echo ""
echo "=========================================="
echo " 请在另一台设备上准备好远程连接"
echo " 然后按 Enter 启动黑窗测试"
echo "=========================================="
read -p "按 Enter 启动黑窗..."

/tmp/sg_verify_blackwindow
BLACKWINDOW_RESULT=$?

echo "" >> "$RESULT_FILE"
echo "## 黑窗方案验证" >> "$RESULT_FILE"
echo "" >> "$RESULT_FILE"

if [ $BLACKWINDOW_RESULT -eq 0 ]; then
    echo "请输入黑窗测试结果 (y=远程端正常/n=远程端也黑/s=跳过): "
    read -p "> " bw_result
    case $bw_result in
        y) echo "- 结果: ✅ 远程端正常看到屏幕内容（黑窗方案可行）" >> "$RESULT_FILE" ;;
        n) echo "- 结果: ❌ 远程端也被黑窗覆盖（黑窗方案不可行）" >> "$RESULT_FILE" ;;
        *) echo "- 结果: ⏭ 跳过" >> "$RESULT_FILE" ;;
    esac
fi

# ---- Step 3: IOKit 背光验证 ----
echo ""
echo "--- Step 3: IOKit 背光方案验证 ---"
echo ""

VERIFY_IOKIT="/tmp/sg_verify_iokit.swift"
cat > "$VERIFY_IOKIT" <<'SWIFT'
import Cocoa
import IOKit

@_silgen_name("IODisplayGetFloatParameter")
func _IODisplayGetFloatParameter(_ service: UInt32, _ options: UInt32,
    _ paramName: UnsafePointer<CChar>, _ value: UnsafeMutablePointer<Float>) -> kern_return_t
@_silgen_name("IODisplaySetFloatParameter")
func _IODisplaySetFloatParameter(_ service: UInt32, _ options: UInt32,
    _ paramName: UnsafePointer<CChar>, _ value: Float) -> kern_return_t

var saved: [(UInt32, Float)] = []
var iterator: io_iterator_t = 0
guard IOServiceGetMatchingServices(kIOMainPortDefault,
    IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else {
    print("❌ 无法枚举显示器连接")
    exit(1)
}

var service = IOIteratorNext(iterator)
while service != 0 {
    var brightness: Float = 1.0
    if _IODisplayGetFloatParameter(service, 0, "brightness", &brightness) == kIOReturnSuccess {
        saved.append((service, brightness))
        print("  显示器服务 \(service): 当前亮度 = \(brightness)")
        let rc = _IODisplaySetFloatParameter(service, 0, "brightness", 0)
        print("  设置亮度为 0: \(rc == kIOReturnSuccess ? "成功" : "失败 (rc=\(rc))")")
    } else {
        print("  显示器服务 \(service): 无法读取亮度（可能是外接显示器）")
    }
    IOObjectRelease(service)
    service = IOIteratorNext(iterator)
}
IOObjectRelease(iterator)

if saved.isEmpty {
    print("❌ 没有找到支持 IOKit 亮度控制的显示器")
    print("")
    print("输入 q 退出")
    _ = readLine()
    exit(0)
}

print("")
print("✅ 亮度已设为 0！")
print("请检查:")
print("  1. 物理屏幕是否变黑")
print("  2. 远程端是否仍能看到正常画面")
print("")
print("输入 y = 物理屏幕黑 + 远程端正常（完美）")
print("输入 n = 远程端也黑了或亮度未变化")
print("输入 p = 物理屏幕没变黑（不支持）")
print("输入 q = 退出")
print("")

var result = ""
while true {
    let input = readLine()?.lowercased() ?? ""
    if input == "y" { result = "✅ 完美：物理黑屏 + 远程正常"; break }
    else if input == "n" { result = "❌ 远程端也受影响"; break }
    else if input == "p" { result = "⚠️ 物理屏幕未变黑（不支持）"; break }
    else if input == "q" { result = "⏭ 已跳过"; break }
    print("请输入 y/n/p/q")
}

// Restore brightness
print("正在恢复亮度...")
for (svc, val) in saved {
    _ = _IODisplaySetFloatParameter(svc, 0, "brightness", val)
}
print("亮度已恢复")
print("结果: \(result)")
SWIFT

echo "编译 IOKit 验证程序..."
swiftc -O -framework Cocoa -framework IOKit -o /tmp/sg_verify_iokit "$VERIFY_IOKIT" 2>/dev/null

echo ""
echo "请确保远程连接仍然活跃。"
read -p "按 Enter 启动 IOKit 背光测试..."

/tmp/sg_verify_iokit

echo "" >> "$RESULT_FILE"
echo "## IOKit 背光方案验证" >> "$RESULT_FILE"
echo "" >> "$RESULT_FILE"
echo "请输入 IOKit 测试结果 (y=完美/n=远程也黑/p=不支持/s=跳过): "
read -p "> " iokit_result
case $iokit_result in
    y) echo "- 结果: ✅ 物理黑屏 + 远程端正常（IOKit 方案可行）" >> "$RESULT_FILE" ;;
    n) echo "- 结果: ❌ 远程端也受影响" >> "$RESULT_FILE" ;;
    p) echo "- 结果: ⚠️ 物理屏幕未变黑（显示器不支持 IOKit）" >> "$RESULT_FILE" ;;
    *) echo "- 结果: ⏭ 跳过" >> "$RESULT_FILE" ;;
esac

# ---- Step 4: 进程名确认 ----
echo ""
echo "--- Step 4: 确认远程软件进程名 ---"
echo ""
echo "请确保远程软件正在运行中（已连接状态）。"
read -p "按 Enter 检测当前运行的进程..."

echo "" >> "$RESULT_FILE"
echo "## 远程软件进程名（运行时）" >> "$RESULT_FILE"
echo "" >> "$RESULT_FILE"
echo '```' >> "$RESULT_FILE"
ps -eo pid,comm= | grep -iE 'uu|todesk|sunlogin|anydesk|teamviewer|screen|remote|vnc' >> "$RESULT_FILE" 2>/dev/null || echo "  无匹配" >> "$RESULT_FILE"
echo '```' >> "$RESULT_FILE"

ps -eo pid,comm= | grep -iE 'uu|todesk|sunlogin|anydesk|teamviewer|screen|remote|vnc' || echo "  无匹配"

# ---- Done ----
echo "" >> "$RESULT_FILE"
echo "---" >> "$RESULT_FILE"
echo "" >> "$RESULT_FILE"
echo "## 结论" >> "$RESULT_FILE"
echo "" >> "$RESULT_FILE"
echo "根据以上验证结果，更新 Constants.swift 中的进程列表和 Settings 中 IOKit 默认值。" >> "$RESULT_FILE"

echo ""
echo "=========================================="
echo " 验证完成！"
echo " 报告已保存到: $RESULT_FILE"
echo "=========================================="
echo ""
echo "请根据报告结果:"
echo "  1. 更新 Sources/Constants.swift 中的进程名"
echo "  2. 确定 IOKit 方案是否可行"
echo "  3. 将报告提交到 verification_results/"
echo ""

# Cleanup
rm -f /tmp/sg_verify_blackwindow /tmp/sg_verify_iokit /tmp/sg_verify_blackwindow.swift /tmp/sg_verify_iokit.swift
