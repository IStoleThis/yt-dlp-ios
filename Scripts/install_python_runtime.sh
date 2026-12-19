#!/bin/bash
set -euo pipefail

if [ ! -d "$PROJECT_DIR/Python.xcframework" ]; then
  echo "error: Python.xcframework is missing. Download the pinned BeeWare runtime before generating the Xcode project."
  exit 1
fi

APP_BUNDLE="$CODESIGNING_FOLDER_PATH"
if [ -z "$APP_BUNDLE" ] || [ ! -d "$APP_BUNDLE" ]; then
  echo "error: The app bundle does not exist at CODESIGNING_FOLDER_PATH=$APP_BUNDLE"
  exit 1
fi

PYTHON_XCFRAMEWORK="$PROJECT_DIR/Python.xcframework"

case "$EFFECTIVE_PLATFORM_NAME" in
  -iphonesimulator)
    PYTHON_SLICE="$PYTHON_XCFRAMEWORK/ios-arm64_x86_64-simulator"
    ;;
  *)
    PYTHON_SLICE="$PYTHON_XCFRAMEWORK/ios-arm64"
    ;;
esac

PYTHON_HOME="$APP_BUNDLE/python"
PYTHON_INSTALL_BASE="$PYTHON_HOME/lib"
PYTHON_VERSION="python3.13"
PYTHON_VERSION_DIR="$PYTHON_INSTALL_BASE/$PYTHON_VERSION"

# BeeWare's XCframework splits the standard library in two, and the app needs
# both halves merged into python/lib (this mirrors install_stdlib in
# Python.xcframework/build/utils.sh).
PYTHON_SHARED_LIB="$PYTHON_XCFRAMEWORK/lib"
if [ ! -f "$PYTHON_SHARED_LIB/$PYTHON_VERSION/encodings/__init__.py" ]; then
  echo "error: The shared Python standard library is missing from $PYTHON_SHARED_LIB/$PYTHON_VERSION"
  find "$PYTHON_XCFRAMEWORK" -maxdepth 3 -print
  exit 1
fi

PYTHON_ARCH_LIB=""
if [ -d "$PYTHON_SLICE/lib-${ARCHS:-}/$PYTHON_VERSION/lib-dynload" ]; then
  PYTHON_ARCH_LIB="$PYTHON_SLICE/lib-$ARCHS"
else
  for candidate in "$PYTHON_SLICE"/lib-*; do
    if [ -d "$candidate/$PYTHON_VERSION/lib-dynload" ]; then
      PYTHON_ARCH_LIB="$candidate"
      break
    fi
  done
fi

if [ -z "$PYTHON_ARCH_LIB" ]; then
  echo "error: Could not locate $PYTHON_VERSION/lib-dynload in $PYTHON_SLICE"
  find "$PYTHON_SLICE" -maxdepth 3 -print
  exit 1
fi

mkdir -p "$PYTHON_INSTALL_BASE"
rsync -au --delete --exclude 'libpython*.dylib' "$PYTHON_SHARED_LIB/" "$PYTHON_INSTALL_BASE/"
rsync -au --exclude 'libpython*.dylib' "$PYTHON_ARCH_LIB/" "$PYTHON_INSTALL_BASE/"

for landmark in os.py encodings/__init__.py lib-dynload; do
  if [ ! -e "$PYTHON_VERSION_DIR/$landmark" ]; then
    echo "error: $PYTHON_VERSION_DIR/$landmark is missing after installing the standard library"
    exit 1
  fi
done

PYTHON_DYNLIB_DIR="$PYTHON_VERSION_DIR/lib-dynload"

mkdir -p "$APP_BUNDLE/app"
rsync -au --delete "$PROJECT_DIR/app/" "$APP_BUNDLE/app/"

# Package the iOS-native JavaScript challenge provider and the exact EJS
# companion version required by the pinned upstream yt-dlp release.
SITE_PACKAGES="$APP_BUNDLE/app/site-packages"
mkdir -p "$SITE_PACKAGES"
TEMP_PACKAGES="$(mktemp -d "${TMPDIR:-/tmp}/yt-dlp-ios-packages.XXXXXX")"
trap 'rm -rf "$TEMP_PACKAGES"' EXIT

JSI_VERSION="0.1.1"
JSI_ARCHIVE="$TEMP_PACKAGES/yt-dlp-apple-webkit-jsi.tar.gz"
curl --fail --location --retry 3 \
  "https://github.com/grqz/yt-dlp-apple-webkit-jsi/archive/refs/tags/v$JSI_VERSION.tar.gz" \
  --output "$JSI_ARCHIVE"
mkdir -p "$TEMP_PACKAGES/jsi-source"
tar -xzf "$JSI_ARCHIVE" --strip-components=1 -C "$TEMP_PACKAGES/jsi-source"
test -f "$TEMP_PACKAGES/jsi-source/yt_dlp_plugins/extractor/ytjsc.py"
cp -R "$TEMP_PACKAGES/jsi-source/yt_dlp_plugins" "$SITE_PACKAGES/yt_dlp_plugins"

EJS_VERSION="0.9.0"
EJS_WHEEL_SHA256="26645e3c6ef8cf9fe1ecd99fbbc56c4e2571ee00d0e405bf042b8ceeed55659b"
EJS_WHEEL="$TEMP_PACKAGES/yt_dlp_ejs-$EJS_VERSION-py3-none-any.whl"
curl --fail --location --retry 3 \
  "https://github.com/yt-dlp/ejs/releases/download/$EJS_VERSION/yt_dlp_ejs-$EJS_VERSION-py3-none-any.whl" \
  --output "$EJS_WHEEL"
echo "$EJS_WHEEL_SHA256  $EJS_WHEEL" | shasum -a 256 -c
python3 -m zipfile -e "$EJS_WHEEL" "$SITE_PACKAGES"
test -f "$SITE_PACKAGES/yt_dlp_ejs/yt/solver/__init__.py"

cat > "$APP_BUNDLE/dylib-Info-template.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>PYTHON_EXTENSION_EXECUTABLE</string>
    <key>CFBundleIdentifier</key>
    <string>PYTHON_EXTENSION_IDENTIFIER</string>
    <key>CFBundleName</key>
    <string>PythonExtension</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleVersion</key>
    <string>1</string>
</dict>
</plist>
PLIST

install_python_extension() {
  local full_ext="$1"
  local relative_ext="${full_ext#"$APP_BUNDLE"/}"
  local python_ext="${full_ext#"$PYTHON_DYNLIB_DIR"/}"
  local module_path="${python_ext%%.*}"
  local module_name="${module_path//\//.}"
  local bundle_id
  bundle_id="$(printf '%s.%s' "$PRODUCT_BUNDLE_IDENTIFIER" "$module_name" | tr '_' '-')"
  local framework_folder="Frameworks/$module_name.framework"
  local framework_path="$APP_BUNDLE/$framework_folder"

  mkdir -p "$framework_path"
  cp "$APP_BUNDLE/dylib-Info-template.plist" "$framework_path/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $module_name" "$framework_path/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$framework_path/Info.plist"

  mv "$full_ext" "$framework_path/$module_name"
  printf '%s\n' "$framework_folder/$module_name" > "${full_ext%.so}.fwork"
  printf '%s\n' "${relative_ext%.so}.fwork" > "$framework_path/$module_name.origin"
}

echo "Preparing Python $PYTHON_VERSION binary extension modules..."
while IFS= read -r full_ext; do
  install_python_extension "$full_ext"
done < <(find "$PYTHON_DYNLIB_DIR" -name '*.so' -print)

rm -f "$APP_BUNDLE/dylib-Info-template.plist"
echo "Embedded Python standard library installed from $PYTHON_SHARED_LIB and $PYTHON_ARCH_LIB"
echo "Packaged yt-dlp-apple-webkit-jsi $JSI_VERSION and yt-dlp-ejs $EJS_VERSION."
echo "Python extension modules packaged as individual iOS frameworks."
