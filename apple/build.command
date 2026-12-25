#!/bin/bash
# Double-click in Finder (or run in Terminal). Pulls latest, generates the Xcode project, builds macOS + iOS,
# and uploads to TestFlight when the build passes. The full log is pushed to the `build-logs` branch so it can be
# read remotely. Set ASC_* in ~/.schrodinger-asc.env to enable upload:
#   ASC_KEY_ID=...  ASC_ISSUER_ID=...  ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXX.p8  APPLE_TEAM_ID=...
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$(pwd)
# Pull first, then re-exec so this run uses the freshly pulled script (bash reads scripts incrementally).
if [ "${SCHRODINGER_PULLED:-}" != 1 ]; then
  # A run stopped while pushing its log leaves the log commit on main, and then the pull can't fast-forward.
  if git log -1 --pretty=%s | grep -q '^build log '; then git reset -q --soft HEAD~1 && git reset -q apple/build-log.txt; fi
  git pull --ff-only -q 2>/dev/null || true
  SCHRODINGER_PULLED=1 exec bash "$0" "$@"
fi
# Builds run on one Mac only (the Mac mini). On any other Mac this removes its build poller and exits.
# Override with SCHRODINGER_BUILD_HOST=<LocalHostName> in ~/.schrodinger-asc.env.
[ -f ~/.schrodinger-asc.env ] && grep -q '^SCHRODINGER_BUILD_HOST=' ~/.schrodinger-asc.env && \
  eval "$(grep '^SCHRODINGER_BUILD_HOST=' ~/.schrodinger-asc.env)"
BUILD_HOST="${SCHRODINGER_BUILD_HOST:-Ikaikas-Mac-mini}"
THIS_HOST="$(scutil --get LocalHostName 2>/dev/null) $(hostname -s)"
if ! echo " $THIS_HOST " | tr A-Z a-z | grep -q " $(echo "$BUILD_HOST" | tr A-Z a-z) "; then
  echo "This Mac ($THIS_HOST) is not the build Mac ($BUILD_HOST). Removing this Mac's build poller; no build."
  launchctl bootout "gui/$(id -u)/org.schrodinger.build" 2>/dev/null || true
  rm -f ~/Library/LaunchAgents/org.schrodinger.build.plist
  exit 0
fi
# Commits marked [skip ci] do not build or upload.
git log -1 --pretty=%B | grep -q '\[skip ci\]' && { echo "[skip ci] — nothing to do"; exit 0; }
LOG="$REPO/apple/build-log.txt"
mkdir -p "$REPO/apple/build"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
# --if-changed (used by the launchd poller): pull and exit unless main moved since the last build.
if [ "${1:-}" = "--if-changed" ]; then
  git fetch -q origin main 2>/dev/null
  NEW=$(git rev-parse origin/main); OLD=$(cat "$REPO/apple/build/.last-sha" 2>/dev/null || echo none)
  [ "$NEW" = "$OLD" ] && exit 0
fi
XC=$(ls -d /Applications/Xcode*.app 2>/dev/null | sort | tail -1)
export DEVELOPER_DIR="$XC/Contents/Developer"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
# App Store Connect credentials. Non-secret IDs have defaults; the .p8 is located automatically the first time
# (searched in ~/.appstoreconnect/private_keys, ~/Downloads, ~/Desktop, ~/Documents, ~) and moved into place.
: "${ASC_KEY_ID:=9CLX5GTX69}"
: "${ASC_ISSUER_ID:=69a6de74-1e28-47e3-e053-5b8c7c11a4d1}"
: "${APPLE_TEAM_ID:=3D52FT6PP7}"
[ -f ~/.schrodinger-asc.env ] && source ~/.schrodinger-asc.env
KEYDIR=~/.appstoreconnect/private_keys
if [ ! -f "${ASC_KEY_PATH:-$KEYDIR/AuthKey_$ASC_KEY_ID.p8}" ]; then
  FOUND=$(find "$KEYDIR" ~/Downloads ~/Desktop ~/Documents ~ -maxdepth 2 -name "AuthKey_$ASC_KEY_ID.p8" 2>/dev/null | head -1)
  [ -z "$FOUND" ] && FOUND=$(find ~/Downloads ~/Desktop ~/Documents ~ -maxdepth 2 -name 'AuthKey_*.p8' 2>/dev/null | xargs -I{} stat -f '%m {}' {} 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
  if [ -n "$FOUND" ]; then
    mkdir -p "$KEYDIR"; chmod 700 "$KEYDIR"
    ASC_KEY_ID=$(basename "$FOUND" .p8 | sed 's/^AuthKey_//')
    cp "$FOUND" "$KEYDIR/AuthKey_$ASC_KEY_ID.p8"; chmod 600 "$KEYDIR/AuthKey_$ASC_KEY_ID.p8"
    ASC_KEY_PATH="$KEYDIR/AuthKey_$ASC_KEY_ID.p8"
    printf 'ASC_KEY_ID=%s\nASC_ISSUER_ID=%s\nASC_KEY_PATH=%s\nAPPLE_TEAM_ID=%s\n' "$ASC_KEY_ID" "$ASC_ISSUER_ID" "$ASC_KEY_PATH" "$APPLE_TEAM_ID" > ~/.schrodinger-asc.env
    chmod 600 ~/.schrodinger-asc.env
  fi
fi
: "${ASC_KEY_PATH:=$KEYDIR/AuthKey_$ASC_KEY_ID.p8}"
[ -f "$ASC_KEY_PATH" ] || ASC_KEY_ID=""   # no key available → compile/test only
export ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH APPLE_TEAM_ID
# After a failed archive or export: the reason codesign gave (it is on the lines after "error:", which the short log
# drops), and whether the build keychain is unlocked. $1 = the step's full output, $2 = the text that marks a failure.
signing_details() {
  grep -q "$2" "$1" 2>/dev/null || return 0
  echo "why ($1):"
  grep -iE -A3 "errSec|codesign.*(failed|error)|command CodeSign failed|replacing existing signature|no identity found|unable to build chain|user interaction" "$1" | cut -c1-300 | awk '!seen[$0]++' | tail -30
  security show-keychain-info ~/Library/Keychains/schrodinger-build.keychain-db 2>&1 | cut -c1-200
}
{
  echo "=== $(date) ==="; echo "Xcode: $XC"; xcodebuild -version
  echo "ASC key: ${ASC_KEY_ID:-none} ($( [ -f "${ASC_KEY_PATH:-/nonexistent}" ] && echo present || echo missing))  team: $APPLE_TEAM_ID"
  echo "--- git pull"; git pull --ff-only 2>&1
  cd apple
  echo "--- xcodegen"; which xcodegen || brew install xcodegen 2>&1 | tail -3
  sed -i '' -E "s/DEVELOPMENT_TEAM: \"[A-Z0-9]*\"/DEVELOPMENT_TEAM: \"$APPLE_TEAM_ID\"/" project.yml
  xcodegen generate 2>&1 | tail -5
  echo "--- build macOS (compile check)"
  xcodebuild -project Schrodinger.xcodeproj -scheme Schrodinger_macOS -destination 'platform=macOS' -configuration Debug CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|warning: unre|BUILD (SUCCEEDED|FAILED)|\*\* " | sort -u
  MAC=${PIPESTATUS[0]}
  echo "--- build iOS (compile check)"
  xcodebuild -project Schrodinger.xcodeproj -scheme Schrodinger_iOS -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)|\*\* " | sort -u
  IOS=${PIPESTATUS[0]}
  echo "--- tests macOS"
  xcodebuild test -project Schrodinger.xcodeproj -scheme Schrodinger_macOS -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "error:|Test Case|Executed|\*\* " | tail -30
  if [ "$MAC" = 0 ] && [ "$IOS" = 0 ] && [ -n "${ASC_KEY_ID:-}" ]; then
    echo "--- signing prep (device registration + certificates via App Store Connect API)"
    pkill -f "xcodebuild -exportArchive" 2>/dev/null && echo "killed a stale export from an earlier run"
    python3 asc_prepare.py 2>&1 | tail -20
    PREP=${PIPESTATUS[0]}
    PLATFORMS="iOS macOS"; [ "$PREP" = 3 ] && { PLATFORMS=""; echo "--- signing keychain is locked: skipping archive and upload"; }
    # A Mac without the installer certificate (Apple allows few of them, and its key may be on another Mac) can still
    # upload iOS; the macOS upload is left to the Mac that has it.
    if [ -n "$PLATFORMS" ] && ! security find-identity -v ~/Library/Keychains/schrodinger-build.keychain-db 2>/dev/null | grep -q "3rd Party Mac Developer Installer"; then
      PLATFORMS="iOS"; echo "--- no Mac installer certificate on this Mac: uploading iOS only"
    fi
    source ~/.schrodinger-asc.env 2>/dev/null || true
    [ -n "${SCHRODINGER_KC_PASS:-}" ] && security unlock-keychain -p "$SCHRODINGER_KC_PASS" ~/Library/Keychains/schrodinger-build.keychain-db 2>/dev/null
    AUTH=(-allowProvisioningUpdates -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH")
    # Build number = the commit's time in UTC, so every machine building the same commit uses the same number,
    # and a platform App Store Connect already has for it is skipped instead of uploaded again (a duplicate).
    # Set SCHRODINGER_BUILD_NUMBER to force a fresh number for a rebuild of the same commit.
    BN=${SCHRODINGER_BUILD_NUMBER:-$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y%m%d%H%M)}
    source build/profiles.env 2>/dev/null || true
    for P in $PLATFORMS; do
      if [ "$P" = iOS ]; then ASCP=IOS; else ASCP=MAC_OS; fi
      if python3 asc_has_build.py "$BN" "$ASCP"; then
        echo "--- $P build $BN is already on App Store Connect (uploaded elsewhere); skipping"
        continue
      fi
      echo "--- archive $P"
      xcodebuild -project Schrodinger.xcodeproj -scheme Schrodinger_$P -configuration Release -destination "generic/platform=$P" -archivePath "build/$P.xcarchive" archive CURRENT_PROJECT_VERSION=$BN "${AUTH[@]}" 2>&1 | tee "build/archive-$P.txt" | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)|\*\* " | sort -u
      signing_details "build/archive-$P.txt" "ARCHIVE FAILED"
      # Export with manual signing: local Apple Distribution cert + the App Store profile asc_prepare.py installed.
      # iOS also carries the widget extension (org.schrodinger.app.widget), signed with its own profile.
      if [ "$P" = iOS ]; then PROF="$IOS_PROFILE"; INSTALLER=""; EXTRA="<key>org.schrodinger.app.widget</key><string>${WIDGET_PROFILE:-}</string>"; else PROF="$MAC_PROFILE"; INSTALLER="<key>installerSigningCertificate</key><string>3rd Party Mac Developer Installer</string>"; EXTRA=""; fi
      cat > "build/export-$P.plist" <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  $INSTALLER
  <key>provisioningProfiles</key><dict><key>org.schrodinger.app</key><string>$PROF</string>$EXTRA</dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOP
      echo "--- upload $P (profile: $PROF)"
      xcodebuild -exportArchive -archivePath "build/$P.xcarchive" -exportPath "build/$P-export" -exportOptionsPlist "build/export-$P.plist" \
        -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH" 2>&1 | tee "build/export-$P.txt" | grep -E "error|EXPORT (SUCCEEDED|FAILED)|[Uu]pload|\*\* " | sort -u
      signing_details "build/export-$P.txt" "EXPORT FAILED"
    done
    echo "--- TestFlight status (waits up to 10 min for Apple to process)"
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
      sleep 60
      if ASC_EXPECT_BUILD=$BN python3 asc_status.py --fix 2>&1 | tee build/asc_status.txt; then break; fi
    done
  else
    echo "--- skipping archive/upload (mac=$MAC ios=$IOS asc=${ASC_KEY_ID:+set})"
  fi
  python3 asc_crashes.py 2>&1 | head -200
  echo "=== done $(date) ==="
} 2>&1 | sed -l -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g' | tee "$LOG"   # the log is public: no addresses
cd "$REPO"
git rev-parse HEAD > "$REPO/apple/build/.last-sha"
git add -f apple/build-log.txt && git commit -q -m "build log $(date +%F_%T)" -- apple/build-log.txt && GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 push -q origin HEAD:build-logs --force 2>&1 | tail -1
git reset -q --soft HEAD~1 && git reset -q apple/build-log.txt   # keep main clean; log lives on build-logs
echo; echo "Log pushed to branch build-logs. You can close this window."; exit 0
