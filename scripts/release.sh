#!/usr/bin/env bash
# Build a signed release APK locally and publish it as a GitHub release.
#
#   scripts/release.sh 1.0.8                # Latest release
#   scripts/release.sh 1.0.8 --prerelease   # pre-release
#
# What it does:
#   1. Checks: clean working tree, branch in sync with origin, real (non-
#      placeholder) config files and signing key present, tag not taken.
#   2. Sets pubspec version to <version>+<current build number + 1>.
#   3. Builds and verifies a signed release APK (package, version, signature).
#   4. Commits the version bump, tags v<version>, pushes branch and tag.
#   5. Creates the GitHub release with generated notes and uploads the APK.
#
# The keystore and secrets never leave this machine. If any step before the
# push fails, the version bump is reverted and nothing is published.
#
# Requirements: flutter, git, gh (logged in), Android SDK build-tools.
set -euo pipefail

usage() { echo "usage: scripts/release.sh <x.y.z> [--prerelease]" >&2; exit 2; }
die() { echo "release: $*" >&2; exit 1; }

[ $# -ge 1 ] || usage
VERSION="$1"; shift
RELEASE_FLAG="--latest"
[ "${1:-}" = "--prerelease" ] && RELEASE_FLAG="--prerelease"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like 1.2.3"
TAG="v$VERSION"

cd "$(git rev-parse --show-toplevel)"

# --- 1. Preconditions -------------------------------------------------------
command -v gh >/dev/null || die "gh CLI not found"
gh auth status >/dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"

# Tracked changes would be built into the APK but not be in the tagged commit.
# Generated desktop plugin registrants only differ by line endings; ignore them.
if ! git diff --quiet HEAD -- . ':!linux/flutter' ':!macos/Flutter' ':!windows/flutter'; then
  die "uncommitted changes to tracked files; commit or stash them first"
fi
if [ -n "$(git ls-files --others --exclude-standard -- lib android pubspec.yaml)" ]; then
  die "untracked files under lib/ or android/; commit or remove them first"
fi

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" != "HEAD" ] || die "detached HEAD; check out a branch"
git fetch -q origin
if git rev-parse -q --verify "origin/$BRANCH" >/dev/null; then
  [ "$(git rev-parse HEAD)" = "$(git rev-parse "origin/$BRANCH")" ] \
    || die "$BRANCH is not in sync with origin/$BRANCH; pull or push first"
fi

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null \
   || git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1; then
  die "tag $TAG already exists"
fi

for f in android/key.properties android/app/google-services.json \
         lib/firebase_options.dart lib/config/breez_api_key.local.dart \
         lib/config/vtu_config.local.dart; do
  [ -f "$f" ] || die "missing $f (see SETUP.md)"
done
if grep -q "YOUR_" android/app/google-services.json lib/firebase_options.dart; then
  die "Firebase config still has placeholder values; use the real files"
fi
STORE_FILE="$(grep -E '^storeFile=' android/key.properties | cut -d= -f2- | tr -d '\r')"
( cd android/app && [ -f "$STORE_FILE" ] ) || [ -f "$STORE_FILE" ] \
  || die "keystore from android/key.properties not found"

# --- 2. Version bump --------------------------------------------------------
CURRENT="$(grep -E '^version:' pubspec.yaml | awk '{print $2}' | tr -d '\r')"
BUILD="${CURRENT#*+}"
[[ "$BUILD" =~ ^[0-9]+$ ]] || die "cannot read build number from version: $CURRENT"
NEW_BUILD=$((BUILD + 1))
NEW_VERSION="$VERSION+$NEW_BUILD"

PUBLISHED=0
revert() {
  if [ "$PUBLISHED" = 0 ]; then
    git checkout -q -- pubspec.yaml 2>/dev/null || true
    echo "release: aborted; version bump reverted, nothing published" >&2
  fi
}
trap revert EXIT

sed -i -E "s/^version: .*/version: $NEW_VERSION/" pubspec.yaml
echo "==> $CURRENT -> $NEW_VERSION ($TAG) from $BRANCH @ $(git rev-parse --short HEAD)"

# --- 3. Build and verify ----------------------------------------------------
flutter pub get >/dev/null
flutter build apk --release
APK="build/app/outputs/flutter-apk/app-release.apk"
[ -f "$APK" ] || die "build produced no APK"

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$LOCALAPPDATA/Android/sdk}}"
command -v cygpath >/dev/null && SDK="$(cygpath -u "$SDK")"  # Git Bash on Windows
BT="$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | while read -r d; do
        [ -e "$d/aapt2" ] || [ -e "$d/aapt2.exe" ] && echo "$d"; done | tail -1)"
[ -n "$BT" ] || die "Android build-tools with aapt2 not found under $SDK"
AAPT2="$BT/aapt2"; [ -e "$AAPT2.exe" ] && AAPT2="$AAPT2.exe"
APKSIGNER="$BT/apksigner"; [ -e "$APKSIGNER.bat" ] && APKSIGNER="$APKSIGNER.bat"

BADGING="$("$AAPT2" dump badging "$APK")"
echo "$BADGING" | grep -q "name='com.sabi.app'" || die "APK package is not com.sabi.app"
echo "$BADGING" | grep -q "versionCode='$NEW_BUILD'" || die "APK versionCode is not $NEW_BUILD"
echo "$BADGING" | grep -q "versionName='$VERSION'" || die "APK versionName is not $VERSION"
"$APKSIGNER" verify "$APK" || die "APK signature does not verify"
CERT="$("$APKSIGNER" verify --print-certs "$APK" | grep 'certificate SHA-256' | head -1 | awk '{print $NF}')"

OUT_DIR="../sabi_wallet-releases"
mkdir -p "$OUT_DIR"
OUT_APK="$OUT_DIR/sabi-wallet-$NEW_VERSION.apk"
cp "$APK" "$OUT_APK"
SHA="$(sha256sum "$OUT_APK" | awk '{print $1}')"
echo "==> Built $OUT_APK (sha256 $SHA)"

# --- 4. Commit, tag, push ---------------------------------------------------
git add pubspec.yaml
git commit -q -m "Release $TAG ($NEW_VERSION)"
git tag -a "$TAG" -m "Sabi Wallet $TAG ($NEW_VERSION)"
git push -q origin "$BRANCH"
git push -q origin "$TAG"
PUBLISHED=1

# --- 5. GitHub release ------------------------------------------------------
NOTES="$(mktemp)"
cat > "$NOTES" <<EOF
## Download

**sabi-wallet-$NEW_VERSION.apk**: Android, signed release build.

- Package: \`com.sabi.app\`, version $VERSION (build $NEW_BUILD)
- SHA-256: \`$SHA\`
- Signing certificate SHA-256: \`$CERT\`

EOF
gh release create "$TAG" "$OUT_APK#sabi-wallet-$NEW_VERSION.apk" \
  --title "Sabi Wallet $TAG" --notes-file "$NOTES" --generate-notes \
  --verify-tag "$RELEASE_FLAG"
rm -f "$NOTES"
echo "==> Published $(gh release view "$TAG" --json url -q .url)"
