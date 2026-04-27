#!/bin/bash
# ScreenGuardian DMG 打包脚本
# 用法: ./scripts/package.sh [--skip-sign] [--github-release]
#
# 需要:
#   - DEVELOPER_ID 变量设置（或通过 --skip-sign 跳过签名）
#   - create-dmg 或使用 hdiutil fallback
#
# 环境变量:
#   DEVELOPER_ID  - Apple Developer ID（例如: "Ngaizean (XXXXXXXXXX)"）
#   NOTARY_USER   - Apple ID
#   NOTARY_PASS   - App-specific password
#   NOTARY_TEAM   - Team ID

set -euo pipefail

cd "$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel 2>/dev/null || echo "$(dirname "$0")/..")"

SKIP_SIGN=false
GITHUB_RELEASE=false
for arg in "$@"; do
    case "$arg" in
        --skip-sign) SKIP_SIGN=true ;;
        --github-release) GITHUB_RELEASE=true ;;
        *) echo "未知参数: $arg"; exit 2 ;;
    esac
done

VERSION=$(grep -A1 'CFBundleShortVersionString' Resources/Info.plist | tail -1 | sed 's/.*>\(.*\)<.*/\1/')
APP_NAME="ScreenGuardian"
BUNDLE="${APP_NAME}.app"
BUILD_DIR="build"
DMG_NAME="${APP_NAME}-${VERSION}"
DMG_DIR="release"
DMG_PATH="${DMG_DIR}/${DMG_NAME}.dmg"

echo "=== ScreenGuardian v${VERSION} 打包 ==="
echo ""

# Step 1: Build
echo "[1/5] 编译..."
make clean > /dev/null 2>&1
make 2>&1 | tail -1

if [[ ! -d "${BUILD_DIR}/${BUNDLE}" ]]; then
    echo "❌ 编译失败"
    exit 1
fi

# Step 2: Sign (optional)
if [[ "$SKIP_SIGN" == false ]]; then
    if [[ -z "${DEVELOPER_ID:-}" ]]; then
        echo "❌ 请设置 DEVELOPER_ID 环境变量:"
        echo "   export DEVELOPER_ID=\"你的名字 (XXXXXXXXXX)\""
        echo ""
        echo "   或使用 --skip-sign 跳过签名（仅用于本地测试）"
        exit 1
    fi

    echo "[2/5] 签名..."

    # Sign the binary
    codesign --force --options runtime \
        --entitlements Resources/entitlements.plist \
        --sign "Developer ID Application: ${DEVELOPER_ID}" \
        "${BUILD_DIR}/${BUNDLE}"

    echo "   签名完成"

    # Step 3: Notarize (optional)
    if [[ -n "${NOTARY_USER:-}" && -n "${NOTARY_PASS:-}" && -n "${NOTARY_TEAM:-}" ]]; then
        echo "[3/5] 公证..."

        # Create zip for notarization
        NOTARY_ZIP="${DMG_DIR}/notarize.zip"
        mkdir -p "${DMG_DIR}"
        ditto -c -k --keepParent "${BUILD_DIR}/${BUNDLE}" "${NOTARY_ZIP}"

        # Submit
        SUBMIT_OUTPUT=$(xcrun notarytool submit "${NOTARY_ZIP}" \
            --apple-id "${NOTARY_USER}" \
            --password "${NOTARY_PASS}" \
            --team-id "${NOTARY_TEAM}" \
            --wait 2>&1 || true)

        echo "$SUBMIT_OUTPUT"

        if echo "$SUBMIT_OUTPUT" | grep -q "status: Accepted"; then
            echo "   公证成功"
            # Staple
            xcrun stapler staple "${BUILD_DIR}/${BUNDLE}"
            echo "   Staple 完成"
        else
            echo "⚠️  公证失败，继续打包（未公证的 DMG）"
            echo "   查看详情: xcrun notarytool log <submission-id>"
        fi

        rm -f "${NOTARY_ZIP}"
    else
        echo "[3/5] 跳过公证（未设置 NOTARY_USER/NOTARY_PASS/NOTARY_TEAM）"
    fi
else
    echo "[2/5] 跳过签名（--skip-sign）"
    echo "[3/5] 跳过公证"
fi

# Step 4: Create DMG
echo "[4/5] 创建 DMG..."
mkdir -p "${DMG_DIR}"
rm -f "${DMG_PATH}"

# Use hdiutil to create DMG
DMG_STAGING="${DMG_DIR}/dmg_staging"
rm -rf "${DMG_STAGING}"
mkdir -p "${DMG_STAGING}"

cp -R "${BUILD_DIR}/${BUNDLE}" "${DMG_STAGING}/"
ln -s /Applications "${DMG_STAGING}/Applications"

# Create a simple README on the DMG
cat > "${DMG_STAGING}/安装说明.txt" <<README
ScreenGuardian v${VERSION}

安装方法:
  1. 将 ScreenGuardian.app 拖到 Applications 文件夹
  2. 首次打开时右键 → 打开（绕过 Gatekeeper）
  3. 授予辅助功能权限
  4. 设置 PIN 码

快捷键: ⌘⇧L 解锁屏幕
README

hdiutil create -volname "ScreenGuardian ${VERSION}" \
    -srcfolder "${DMG_STAGING}" \
    -ov -format UDZO \
    "${DMG_PATH}"

rm -rf "${DMG_STAGING}"

echo "   DMG 创建完成"

# Step 5: Sign DMG (if signing)
if [[ "$SKIP_SIGN" == false && -n "${DEVELOPER_ID:-}" ]]; then
    echo "[5/5] 签名 DMG..."
    codesign --sign "Developer ID Application: ${DEVELOPER_ID}" "${DMG_PATH}"
else
    echo "[5/5] 跳过 DMG 签名"
fi

# Summary
echo ""
echo "=========================================="
echo " 打包完成！"
echo ""
echo " DMG: ${DMG_PATH}"
echo " 大小: $(du -h "${DMG_PATH}" | cut -f1)"
echo " 版本: ${VERSION}"
echo ""
if [[ "$SKIP_SIGN" == true ]]; then
    echo " ⚠️  未签名（仅本地测试）"
else
    echo " ✅ 已签名"
    if [[ -n "${NOTARY_USER:-}" ]]; then
        echo " ✅ 已公证"
    else
        echo " ⚠️  未公证"
    fi
fi
echo "=========================================="

# Compute shasum for release notes
SHA_PATH="${DMG_PATH}.sha256"
shasum -a 256 "${DMG_PATH}" | tee "${SHA_PATH}"

if [[ "$GITHUB_RELEASE" == true ]]; then
    echo ""
    echo "[release] 创建 GitHub Release..."
    if ! command -v gh >/dev/null 2>&1; then
        echo "❌ 未找到 gh CLI"
        exit 1
    fi
    gh auth status >/dev/null

    TAG="v${VERSION}"
    if ! git rev-parse "$TAG" >/dev/null 2>&1; then
        git tag "$TAG"
    fi
    git push origin "$TAG"

    if gh release view "$TAG" >/dev/null 2>&1; then
        gh release upload "$TAG" "${DMG_PATH}" "${SHA_PATH}" --clobber
    else
        gh release create "$TAG" "${DMG_PATH}" "${SHA_PATH}" \
            --title "ScreenGuardian ${VERSION}" \
            --notes "未签名测试版 DMG。首次打开请右键选择打开；如显示器未恢复，可运行 /tmp/verify_ddc_input set 0x05 1。"
    fi
    echo "[release] 完成: ${TAG}"
fi
