#!/usr/bin/env bash
set -euo pipefail

SDK_BUILD_TOOLS="/Users/abharamb/Library/Android/sdk/build-tools/36.0.0"
PLATFORM_JAR="/Users/abharamb/Library/Android/sdk/platforms/android-37.0/android.jar"
JAVA_BIN="/opt/homebrew/opt/openjdk/bin"
export JAVA_HOME="/opt/homebrew/opt/openjdk"
export PATH="/opt/homebrew/opt/openjdk/bin:$PATH"

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${PROJECT_DIR}/.." && pwd)"
PUBLIC_ROOT="$(cd "${REPO_DIR}/.." && pwd)"
OUT_BASE="${PUBLIC_ROOT}/_local_builds/DroidAdbDoctor/android"

cd "$PROJECT_DIR"
mkdir -p "$OUT_BASE"

VERSION_BUMP_SCRIPT="$HOME/.gemini/config/plugins/user-workflow-standards/skills/zero-token-ops/scripts/bump_apk_version.py"
if [ "${APKOPS_VERSION_BUMPED:-0}" != "1" ] && [ "${SKIP_VERSION_BUMP:-0}" != "1" ]; then
    echo "=== 0. Bumping APK version ==="
    if [ -f "$VERSION_BUMP_SCRIPT" ]; then
        python3 "$VERSION_BUMP_SCRIPT" bump "$PROJECT_DIR"
    fi
    export APKOPS_VERSION_BUMPED=1
fi

rm -rf "$OUT_BASE/build" "$OUT_BASE/gen" "$OUT_BASE/bin" "$OUT_BASE/obj"
mkdir -p "$OUT_BASE/build" "$OUT_BASE/gen" "$OUT_BASE/bin" "$OUT_BASE/obj"

echo "=== 1. Compiling Android Resources (aapt2) ==="
"$SDK_BUILD_TOOLS/aapt2" compile --dir res -o "$OUT_BASE/build/compiled_res.zip"
"$SDK_BUILD_TOOLS/aapt2" link \
    -I "$PLATFORM_JAR" \
    --manifest AndroidManifest.xml \
    -o "$OUT_BASE/build/unaligned_res.apk" \
    --java "$OUT_BASE/gen/" \
    --auto-add-overlay \
    "$OUT_BASE/build/compiled_res.zip"

echo "=== 2. Compiling Java Sources (javac) ==="
find src "$OUT_BASE/gen" -name "*.java" > "$OUT_BASE/build/sources.txt"
"$JAVA_BIN/javac" -source 17 -target 17 -cp "$PLATFORM_JAR" -d "$OUT_BASE/obj" @"$OUT_BASE/build/sources.txt"

echo "=== 3. Converting Bytecode to DEX (d8) ==="
find "$OUT_BASE/obj" -name "*.class" > "$OUT_BASE/build/classes.txt"
"$SDK_BUILD_TOOLS/d8" --lib "$PLATFORM_JAR" --output "$OUT_BASE/bin/" $(cat "$OUT_BASE/build/classes.txt")

echo "=== 4. Packaging & Aligning APK ==="
cp "$OUT_BASE/build/unaligned_res.apk" "$OUT_BASE/build/app_with_dex.apk"
(cd "$OUT_BASE/bin" && "$JAVA_BIN/jar" -uf "$OUT_BASE/build/app_with_dex.apk" classes.dex)
"$SDK_BUILD_TOOLS/zipalign" -f -p 4 "$OUT_BASE/build/app_with_dex.apk" "$OUT_BASE/build/aligned.apk"

echo "=== 5. Signing APK (outside git source tree) ==="
if [ ! -f "$OUT_BASE/debug.keystore" ]; then
    "$JAVA_BIN/keytool" -genkey -v -keystore "$OUT_BASE/debug.keystore" -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US"
fi

"$SDK_BUILD_TOOLS/apksigner" sign --ks "$OUT_BASE/debug.keystore" --ks-pass pass:android --out "$OUT_BASE/DroidAdbDoctor.apk" "$OUT_BASE/build/aligned.apk"

VER_NAME="$(python3 -c "import re,pathlib; m=re.search(r'android:versionName\s*=\s*[\"\x27]([^\"\x27]+)', pathlib.Path('AndroidManifest.xml').read_text()); print(m.group(1) if m else '1.0.0')")"
VER_CODE="$(python3 -c "import re,pathlib; m=re.search(r'android:versionCode\s*=\s*[\"\x27](\d+)', pathlib.Path('AndroidManifest.xml').read_text()); print(m.group(1) if m else '1')")"
VERSIONED_APK="DroidAdbDoctor_v${VER_NAME}_Build${VER_CODE}.apk"
rm -f "$OUT_BASE"/DroidAdbDoctor_v*.apk
cp -f "$OUT_BASE/DroidAdbDoctor.apk" "$OUT_BASE/$VERSIONED_APK"

echo "=== Build Complete! Output: $OUT_BASE/$VERSIONED_APK (v${VER_NAME} Build ${VER_CODE}) ==="
ls -lh "$OUT_BASE/$VERSIONED_APK" "$OUT_BASE/DroidAdbDoctor.apk"
