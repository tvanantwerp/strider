#!/bin/bash
# One-time setup so the release workflow can publish updates that Strider will install.
#
# Usage: scripts/set-up-release-keys.sh
#
# It makes two things, keeps a copy of each in your login keychain and in Bitwarden, and stores them as
# GitHub secrets for the release workflow. Neither is printed.
#
# 1. The update key. Strider only installs an update signed with it. Its public half goes into App/Info.plist,
#    which this script edits for you: commit that change.
# 2. The release certificate, made here rather than bought from Apple. Signing every release with it lets macOS
#    see each version as the same app, so the Bluetooth permission carries over after an update.
#
# Run it once. Running it again keeps the same update key, but refuses to make a second certificate.
#
# Needs the GitHub CLI, signed in with permission to set this repository's secrets, and the Bitwarden CLI (bw),
# logged in. Set SKIP_BITWARDEN=1 to skip the Bitwarden copy. Without one, losing this Mac means losing the update
# key, and then copies of Strider can't be updated any more.
set -euo pipefail
cd "$(dirname "$0")/.."

repo="tvanantwerp/strider"
certificate_name="Strider Release Signing"
key_account="strider"
login_keychain="$HOME/Library/Keychains/login.keychain-db"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if security find-certificate -c "$certificate_name" "$login_keychain" >/dev/null 2>&1; then
  echo "\"$certificate_name\" is already in your login keychain, so this has been run before." >&2
  echo "To start over, delete it in Keychain Access first. Releases signed with a new certificate make macOS ask about Bluetooth once more." >&2
  exit 1
fi

# Bitwarden is checked first, so a problem there stops the script before it has made anything.
bitwarden_session=""
if [[ "${SKIP_BITWARDEN:-}" != 1 ]]; then
  if ! command -v bw >/dev/null; then
    echo "The Bitwarden CLI isn't installed. Install it (brew install bitwarden-cli), or set SKIP_BITWARDEN=1." >&2
    exit 1
  fi
  if ! bw login --check >/dev/null 2>&1; then
    echo "The Bitwarden CLI isn't logged in. Run: bw login" >&2
    exit 1
  fi
  echo "Unlocking Bitwarden..."
  bitwarden_session="$(bw unlock --raw)"
fi

sparkle_bin="build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
if [[ ! -x "$sparkle_bin/generate_keys" ]]; then
  echo "Getting Sparkle's tools..."
  xcodegen generate >/dev/null
  xcodebuild -resolvePackageDependencies -project Strider.xcodeproj -scheme Strider -derivedDataPath build/DerivedData >/dev/null
fi

echo "Making the update key, or finding the one already in your keychain. macOS may ask to let generate_keys use the keychain."
"$sparkle_bin/generate_keys" --account "$key_account" >/dev/null
public_key="$("$sparkle_bin/generate_keys" --account "$key_account" -p)"
"$sparkle_bin/generate_keys" --account "$key_account" -x "$work/update-key" >/dev/null

echo "Making the release certificate..."
# macOS's own openssl writes the older .p12 format that the security tool can read.
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 7300 -nodes \
  -subj "/CN=$certificate_name" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -keyout "$work/certificate-key.pem" -out "$work/certificate.pem" 2>/dev/null
certificate_password="$(/usr/bin/openssl rand -base64 24)"
CERTIFICATE_PASSWORD="$certificate_password" /usr/bin/openssl pkcs12 -export -name "$certificate_name" \
  -inkey "$work/certificate-key.pem" -in "$work/certificate.pem" \
  -passout env:CERTIFICATE_PASSWORD -out "$work/certificate.p12"

if [[ -n "$bitwarden_session" ]]; then
  echo "Saving a copy in Bitwarden..."
  # Secrets travel through the environment and a pipe rather than as command arguments, which other programs can see.
  UPDATE_KEY="$(cat "$work/update-key")" \
  CERTIFICATE_PASSWORD="$certificate_password" \
  CERTIFICATE_P12="$(base64 -i "$work/certificate.p12")" \
  /usr/bin/python3 -c '
import json, os
notes = """Keys for publishing Strider releases. The GitHub secrets hold the same values.

Update key: Strider only installs updates signed with it. To put it back in a keychain, save it to a file and run
  generate_keys --account strider -f <file>
using the generate_keys tool from Sparkle.

Release certificate: every release is signed with it, so macOS keeps the Bluetooth permission across updates.
To get the file back, save the text below to a file and run
  base64 --decode -i <file> -o "Strider Release Signing.p12"
then open it and enter the certificate password.

Certificate file (.p12, as base64):
""" + os.environ["CERTIFICATE_P12"]
hidden = 1
print(json.dumps({
    "type": 2,
    "secureNote": {"type": 0},
    "name": "Strider release keys",
    "notes": notes,
    "fields": [
        {"name": "Update key (Sparkle private key)", "value": os.environ["UPDATE_KEY"], "type": hidden},
        {"name": "Release certificate password", "value": os.environ["CERTIFICATE_PASSWORD"], "type": hidden},
    ],
}))
' | bw encode | BW_SESSION="$bitwarden_session" bw create item >/dev/null
fi

echo "Storing both as GitHub secrets..."
gh secret set SPARKLE_PRIVATE_KEY --repo "$repo" < "$work/update-key"
base64 -i "$work/certificate.p12" | gh secret set SIGNING_CERTIFICATE --repo "$repo"
printf '%s' "$certificate_password" | gh secret set SIGNING_CERTIFICATE_PASSWORD --repo "$repo"

echo "Keeping a copy of the certificate in your login keychain..."
# The security tool only takes the password as an argument. It's random, used once, and only opens a file deleted at exit.
security import "$work/certificate.p12" -k "$login_keychain" -P "$certificate_password" -T /usr/bin/codesign >/dev/null

if grep -q UPDATE_PUBLIC_KEY_GOES_HERE App/Info.plist; then
  sed -i '' "s|UPDATE_PUBLIC_KEY_GOES_HERE|$public_key|" App/Info.plist
  echo "Put the update key's public half in App/Info.plist. Commit that change."
elif ! grep -q "<string>$public_key</string>" App/Info.plist; then
  echo "App/Info.plist has a different update key from the one in your keychain. Fix that before the next release." >&2
  exit 1
fi

echo "Done."
