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

case "$EFFECTIVE_PLATFORM_NAME" in
  -iphonesimulator)
    PYTHON_SLICE="$PROJECT_DIR/Python.xcframework/ios-arm64_x86_64-simulator"
    ;;
  *)
    PYTHON_SLICE="$PROJECT_DIR/Python.xcframework/ios-arm64"
    ;;
esac

if [ ! -d "$PYTHON_SLICE/lib" ]; then
  echo "error: Expected Python library directory is missing: $PYTHON_SLICE/lib"
  find "$PROJECT_DIR/Python.xcframework" -maxdepth 3 -type d -print
  exit 1
fi

PYTHON_HOME="$APP_BUNDLE/python"
PYTHON_INSTALL_BASE="$PYTHON_HOME/lib"
mkdir -p "$PYTHON_INSTALL_BASE"
rsync -au --delete "$PYTHON_SLICE/lib/" "$PYTHON_INSTALL_BASE/"

mkdir -p "$APP_BUNDLE/app"
rsync -au --delete "$PROJECT_DIR/app/" "$APP_BUNDLE/app/"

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

# The Python version directory may be a symlink in the BeeWare
# distribution, so do not use find -type d to discover it.
PYTHON_VERSION="$(/bin/ls -1 "$PYTHON_INSTALL_BASE" | /usr/bin/head -n 1)"
if [ -z "$PYTHON_VERSION" ]; then
  echo "error: Could not locate the bundled Python standard library in $PYTHON_INSTALL_BASE."
  echo "Contents of Python lib directory:"
  /bin/ls -la "$PYTHON_INSTALL_BASE" || true
  exit 1
fi

PYTHON_VERSION_DIR="$PYTHON_INSTALL_BASE/$PYTHON_VERSION"
PYTHON_DYNLIB_DIR="$PYTHON_VERSION_DIR/lib-dynload"
if [ ! -d "$PYTHON_DYNLIB_DIR" ]; then
  echo "error: Python dynamic standard-library modules are missing: $PYTHON_DYNLIB_DIR"
  echo "Contents of Python version directory:"
  /bin/ls -la "$PYTHON_VERSION_DIR" || true
  exit 1
fi

echo "Preparing Python $PYTHON_VERSION binary extension modules..."
while IFS= read -r full_ext; do
  install_python_extension "$full_ext"
done < <(find "$PYTHON_DYNLIB_DIR" -name '*.so' -print)

rm -f "$APP_BUNDLE/dylib-Info-template.plist"
echo "Embedded Python standard library installed from $PYTHON_SLICE"
echo "Python extension modules packaged as individual iOS frameworks."
