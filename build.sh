#!/bin/zsh
# Development build: Takes.app in ./build, signed with your own certificate or ad hoc (see below). For a signed, notarized release use scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/Takes.app
scripts/assemble-app.sh .build/release/Takes "$APP"
# Signing decides what keeps working across rebuilds:
# - Keychain items (API keys, the ChatGPT sign-in) are tied to the signer. An ad-hoc build only matches its own
#   cdhash, so each rebuild loses them. A certificate with a team identifier keeps them across rebuilds, and a
#   Developer ID one shares them with the release.
# - Accessibility follows the designated requirement, which the ad-hoc branch pins to the bundle ID.
# So build.sh signs with your Developer ID or Apple Development certificate when the keychain has one. Choose with
# TAKES_SIGN_IDENTITY (a name from `security find-identity -v -p codesigning`), or "-" to sign ad hoc:
#   TAKES_SIGN_IDENTITY="Apple Development: Your Name (ABCDE12345)" ./build.sh
#   TAKES_SIGN_IDENTITY=- ./build.sh
# A build signed with a certificate carries a team identifier, so `--bench` refuses to run in it, as in a release;
# bench from an ad-hoc build.
IDENTITY=${TAKES_SIGN_IDENTITY-}
if [[ -z "$IDENTITY" ]]; then
  IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null || true)
  for kind in "Developer ID Application" "Apple Development"; do
    IDENTITY=$(print -r -- "$IDENTITIES" | grep -o "\"$kind: [^\"]*\"" | head -1 | tr -d '"' || true)
    if [[ -n "$IDENTITY" ]]; then break; fi
  done
fi
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
  codesign --force --sign "$IDENTITY" --identifier com.baramir.takes "$APP"
  echo "Signed with $IDENTITY"
else
  # Any ad-hoc binary with this identifier meets this requirement, so Accessibility isn't tied to a key you hold.
  codesign --force --sign - --identifier com.baramir.takes \
    -r='designated => identifier "com.baramir.takes"' "$APP"
  echo "Signed ad hoc: Accessibility stays, but keychain items (API keys, ChatGPT) won't open in the next build."
fi
echo "Built $APP"
