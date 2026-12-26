#!/bin/sh
# Makes the two keys that releases are signed with, in the folder you name. Run it once, and keep a copy of the folder
# somewhere safe. Anyone who has it can send an update to every installed copy.
#   sparkle-private-key  Signs updates. Installed copies check it against SUPublicEDKey in Info.plist.
#   certificate.p12      Signs the app, so that macOS keeps its permissions after an update.
set -eu
cd "$(dirname "$0")/.."

folder="${1:?Name a new folder for the keys, outside this repository}"
plist="${PLIST:-Support/Info.plist}"
if plutil -extract SUPublicEDKey raw "$plist" >/dev/null 2>&1; then
    echo "$plist already has a key. Installed copies only accept updates signed with that one." >&2
    exit 1
fi
umask 077
mkdir "$folder"
folder="$(cd "$folder" && pwd)"
case "$folder/" in "$PWD"/*) rmdir "$folder"; echo "Choose a folder outside this repository." >&2; exit 1 ;; esac

# In the form that Sparkle's own generate_keys exports, but without leaving a copy in the login keychain.
keys="$(swift - <<'SWIFT'
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
)"
printf '%s' "${keys% *}" > "$folder/sparkle-private-key"

# The openssl of macOS, because its keychain cannot read what newer ones make.
openssl=/usr/bin/openssl
"$openssl" rand -hex 24 | tr -d '\n' > "$folder/certificate-password"
cat > "$folder/request" <<'CONFIG'
[req]
distinguished_name = name
x509_extensions = usage
prompt = no
[name]
CN = Yakku
[usage]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONFIG
"$openssl" req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$folder/request" \
    -keyout "$folder/key.pem" -out "$folder/certificate.pem" 2>/dev/null
"$openssl" pkcs12 -export -name Yakku -inkey "$folder/key.pem" -in "$folder/certificate.pem" \
    -passout "file:$folder/certificate-password" -out "$folder/certificate.p12"
rm "$folder/request" "$folder/key.pem" "$folder/certificate.pem"

# Last, so that a run that failed can be repeated.
plutil -insert SUPublicEDKey -string "${keys#* }" "$plist"
cat <<DONE
Made the keys in $folder, and put the public one in $plist.
Give the private ones to GitHub Actions:
  gh secret set SPARKLE_PRIVATE_KEY < "$folder/sparkle-private-key"
  base64 -i "$folder/certificate.p12" | gh secret set SIGNING_CERTIFICATE
  gh secret set SIGNING_PASSWORD < "$folder/certificate-password"
DONE
