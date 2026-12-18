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
# Python.xcframework/build/utils.sh):
#   Python.xcframework/lib/python3.13   pure-Python modules shared by every
#                                       slice (encodings, os, json, ...)
#   <slice>/lib-<arch>/python3.13       only _sysconfigdata and lib-dynload
# Without the shared half, Py_Initialize() cannot import `encodings`, prints
# "Fatal Python error" and exits the process, so the app closes at launch.
# <slice>/lib holds nothing but a libpython3.13.dylib symlink to the framework
# binary; it must not be copied into the app bundle.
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

# Fail the build here rather than on the device.
for landmark in os.py encodings/__init__.py lib-dynload; do
  if [ ! -e "$PYTHON_VERSION_DIR/$landmark" ]; then
    echo "error: $PYTHON_VERSION_DIR/$landmark is missing after installing the standard library"
    exit 1
  fi
done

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
echo "Embedded Python standard library installed from $PYTHON_SHARED_LIB and $PYTHON_ARCH_LIB"
echo "Python extension modules packaged as individual iOS frameworks."
