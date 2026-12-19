#!/usr/bin/env bash
# Builds the Android APK and puts it online, so the app on the phone offers the update.
#
#   tools/build_apk.sh            build and publish
#   tools/build_apk.sh --local    build only
#
# Needs: Godot 4.8 (GODOT=path), its Android export templates (with android_source.zip),
# a Java JDK, an Android SDK (platform 36, build-tools 36.1.0, NDK 29) set in Godot's
# editor settings, and the signing key:
#   KEYSTORE=SECRETS-not-in-git/release.keystore   (alias arshooter)
#   KEYSTORE_PASS=...   or line 2 of SECRETS-not-in-git/android-secrets.txt
# Always sign with the SAME key, or phones refuse to install the update.
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
KEYSTORE="${KEYSTORE:-$PWD/SECRETS-not-in-git/release.keystore}"
if [ -z "${KEYSTORE_PASS:-}" ]; then
  KEYSTORE_PASS="$(sed -n 2p SECRETS-not-in-git/android-secrets.txt)"
fi
REPO_RAW="https://raw.githubusercontent.com/moohebibi17-bit/ar-shooter/builds"

# 1. next build number
BUILD=$(( $(grep -oE '[0-9]+' scripts/build_info.gd | tail -1) + 1 ))
sed -i -E "s/^const BUILD := [0-9]+/const BUILD := $BUILD/" scripts/build_info.gd
sed -i -E "s/^version\/code=.*/version\/code=$BUILD/; s/^version\/name=.*/version\/name=\"0.$BUILD\"/" export_presets.cfg
echo "Build $BUILD"

# 2. export the signed APK
mkdir -p build
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$KEYSTORE"
export GODOT_ANDROID_KEYSTORE_RELEASE_USER=arshooter
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="$KEYSTORE_PASS"
"$GODOT" --headless --path . --import >/dev/null 2>&1 || true
# The APK is built with Gradle (for the ARCore plugin); Godot puts its Android
# build template in android/ by itself the first time.
for try in 1 2 3; do   # Maven Central sometimes says "too many requests": try again
  "$GODOT" --headless --path . --export-release Android build/ArShooter.apk && break
  sleep 30
done
if command -v apksigner >/dev/null; then apksigner verify build/ArShooter.apk; fi
ls -lh build/ArShooter.apk

[ "${1:-}" = "--local" ] && exit 0

# 3. save the new build number in the code
git add scripts/build_info.gd export_presets.cfg
git commit -q -m "Build $BUILD" || true
git push -q origin HEAD

# 4. put the APK on the 'builds' branch (replaced each time, no history)
ORIGIN="$(git remote get-url origin)"
TMP="$(mktemp -d)"
cp build/ArShooter.apk "$TMP/"
printf '{"build": %d, "apk": "%s/ArShooter.apk"}\n' "$BUILD" "$REPO_RAW" > "$TMP/latest.json"
(
  cd "$TMP"
  git init -q -b builds
  git add ArShooter.apk latest.json
  git -c user.name="build" -c user.email="build@localhost" commit -q -m "Build $BUILD"
  git push -q --force "$ORIGIN" builds
)
rm -rf "$TMP"
echo "Published build $BUILD"
