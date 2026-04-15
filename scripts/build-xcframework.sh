#!/bin/bash
set -e

SCHEME="CypienSDK"
VERSION="${1:-1.0.0}"
OUTPUT_DIR="./build"
FRAMEWORK_NAME="CypienSDK.framework"
XCFRAMEWORK_NAME="CypienSDK.xcframework"
ZIP_NAME="CypienSDK-$VERSION.xcframework.zip"

echo "📦 Building XCFramework v$VERSION..."
rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR/archives"
mkdir -p "$OUTPUT_DIR/derived-ios"
mkdir -p "$OUTPUT_DIR/derived-sim"

echo "🔨 Building iOS device (swiftmodule)..."
xcodebuild build \
  -scheme "$SCHEME" \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$OUTPUT_DIR/derived-ios" \
  -configuration Release \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  -quiet

echo "🔨 Building iOS Simulator (swiftmodule)..."
xcodebuild build \
  -scheme "$SCHEME" \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$OUTPUT_DIR/derived-sim" \
  -configuration Release \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  -quiet

echo "📦 Archiving iOS device..."
xcodebuild archive \
  -scheme "$SCHEME" \
  -destination "generic/platform=iOS" \
  -archivePath "$OUTPUT_DIR/archives/ios" \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  SKIP_INSTALL=NO \
  INSTALL_PATH="/Library/Frameworks" \
  -quiet

echo "📦 Archiving iOS Simulator..."
xcodebuild archive \
  -scheme "$SCHEME" \
  -destination "generic/platform=iOS Simulator" \
  -archivePath "$OUTPUT_DIR/archives/ios-simulator" \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  SKIP_INSTALL=NO \
  INSTALL_PATH="/Library/Frameworks" \
  -quiet

IOS_FW="$(find "$OUTPUT_DIR/archives/ios.xcarchive" -name "$FRAMEWORK_NAME" -type d | head -1)"
SIM_FW="$(find "$OUTPUT_DIR/archives/ios-simulator.xcarchive" -name "$FRAMEWORK_NAME" -type d | head -1)"

echo "   iOS framework: $IOS_FW"
echo "   Sim framework: $SIM_FW"

echo "📋 Copying swiftmodule files..."
IOS_MODULES="$OUTPUT_DIR/derived-ios/Build/Products/Release-iphoneos/CypienSDK.swiftmodule"
SIM_MODULES="$OUTPUT_DIR/derived-sim/Build/Products/Release-iphonesimulator/CypienSDK.swiftmodule"

mkdir -p "$IOS_FW/Modules/CypienSDK.swiftmodule"
printf 'framework module CypienSDK {\n  header "CypienSDK-Swift.h"\n  requires objc\n}\n' > "$IOS_FW/Modules/module.modulemap"

mkdir -p "$SIM_FW/Modules/CypienSDK.swiftmodule"
printf 'framework module CypienSDK {\n  header "CypienSDK-Swift.h"\n  requires objc\n}\n' > "$SIM_FW/Modules/module.modulemap"

if [ -d "$IOS_MODULES" ]; then
  cp "$IOS_MODULES"/*.swiftinterface "$IOS_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$IOS_MODULES"/*.swiftmodule    "$IOS_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$IOS_MODULES"/*.swiftdoc       "$IOS_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$IOS_MODULES"/*.abi.json       "$IOS_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
fi

if [ -d "$SIM_MODULES" ]; then
  cp "$SIM_MODULES"/*.swiftinterface "$SIM_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$SIM_MODULES"/*.swiftmodule    "$SIM_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$SIM_MODULES"/*.swiftdoc       "$SIM_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
  cp "$SIM_MODULES"/*.abi.json       "$SIM_FW/Modules/CypienSDK.swiftmodule/" 2>/dev/null || true
fi

echo "🔧 Creating XCFramework..."
xcodebuild -create-xcframework \
  -framework "$IOS_FW" \
  -framework "$SIM_FW" \
  -output "$OUTPUT_DIR/$XCFRAMEWORK_NAME"

echo "🗜️  Zipping..."
cd "$OUTPUT_DIR"
zip -r "$ZIP_NAME" "$XCFRAMEWORK_NAME" -q
cd ..

CHECKSUM=$(swift package compute-checksum "$OUTPUT_DIR/$ZIP_NAME")

echo ""
echo "✅ Done!"
echo "   File:     $OUTPUT_DIR/$ZIP_NAME"
echo "   Checksum: $CHECKSUM"
