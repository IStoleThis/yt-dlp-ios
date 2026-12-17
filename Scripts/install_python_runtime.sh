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
  find "$PROJECT_DIR/Python.xcframework" -maxdepth 4 -print
  exit 1
fi

PYTHON_HOME="$APP_BUNDLE/python"
PYTHON_INSTALL_BASE="$PYTHON_HOME/lib"
PYTHON_VERSION="python3.13"
PYTHON_VERSION_DIR="$PYTHON_INSTALL_BASE/$PYTHON_VERSION"
mkdir -p "$PYTHON_INSTALL_BASE" "$PYTHON_VERSION_DIR"

# BeeWare's iOS device slice stores the standard library under
# lib-arm64/python3.13; the simulator slice may use a different arch folder.
# CPython is configured with PYTHONHOME=$APP_BUNDLE/python, so normalize
# either layout into python/lib/python3.13.
PYTHON_STDLIB_SOURCE=""
for candidate in "$PYTHON_SLICE"/lib-*/python3.13; do
  if [ -d "$candidate" ]; then
    PYTHON_STDLIB_SOURCE="$candidate"
    break
  fi
done

if [ -z "$PYTHON_STDLIB_SOURCE" ]; then
  echo "error: Could not locate Python 3.13 standard library in $PYTHON_SLICE."
  echo "BeeWare slice contents:"
  find "$PYTHON_SLICE" -maxdepth 6 -print
  exit 1
fi

PYTHON_DYNLIB_SOURCE="$PYTHON_STDLIB_SOURCE/lib-dynload"
if [ ! -d "$PYTHON_DYNLIB_SOURCE" ]; then
  echo "error: Expected lib-dynload folder is missing: $PYTHON_DYNLIB_SOURCE"
  find "$PYTHON_STDLIB_SOURCE" -maxdepth 3 -print
  exit 1
fi

# Preserve the framework libraries supplied by BeeWare, but install the
# standard-library tree at the canonical PYTHONHOME location used by Swift.
rsync -au "$PYTHON_SLICE/lib/" "$PYTHON_INSTALL_BASE/"
mkdir -p "$PYTHON_VERSION_DIR"
rsync -au --delete "$PYTHON_STDLIB_SOURCE/" "$PYTHON_VERSION_DIR/"

PYTHON_DYNLIB_DIR="$PYTHON_VERSION_DIR/lib-dynload"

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

echo "Preparing Python $PYTHON_VERSION binary extension modules..."
while IFS= read -r full_ext; do
  install_python_extension "$full_ext"
done < <(find "$PYTHON_DYNLIB_DIR" -name '*.so' -print)

rm -f "$APP_BUNDLE/dylib-Info-template.plist"
echo "Embedded Python standard library installed from $PYTHON_STDLIB_SOURCE"
echo "Python extension modules packaged as individual iOS frameworks."
