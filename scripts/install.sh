#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> 1/5 Regenerating Xcode project via XcodeGen..."
xcodegen generate

echo "==> 2/5 Building Release TransKey.app..."
BUILD_DIR="$ROOT_DIR/build"
xcodebuild \
  -project TransKey.xcodeproj \
  -scheme TransKey \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  build

APP_SRC="$BUILD_DIR/DerivedData/Build/Products/Release/TransKey.app"
APP_DST="$HOME/Library/Input Methods/TransKey.app"

if [[ ! -d "$APP_SRC" ]]; then
  echo "Error: Built TransKey.app not found at $APP_SRC" >&2
  exit 1
fi

echo "==> 3/5 Installing to $APP_DST..."
mkdir -p "$HOME/Library/Input Methods"
pkill -x TransKey 2>/dev/null || true
sleep 0.4
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

echo "==> 4/5 Ad-hoc codesigning bundle..."
codesign --force --deep --sign - "$APP_DST"

echo "==> 5/5 Registering Input Method with macOS LaunchServices..."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DST"

echo ""
echo "✅ TransKey 译键已安装成功！"
echo "📍 路径: $APP_DST"
echo ""
echo "下一步（仅首次需要）："
echo "  1. 打开「系统设置」→「键盘」→「文字输入」→ 点击「编辑...」"
echo "  2. 点击左下角「+」，在「中文（简体）」下添加「TransKey 译键」（译英文 / 译日文）"
echo "  3. 如未立即出现在列表，请注销重新登录 macOS 或运行: open \"$APP_DST\" --args --settings"
