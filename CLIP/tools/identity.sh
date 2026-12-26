#!/bin/sh
# Makes the certificate that CLIP is signed with on this Mac. Needed once.
#
# macOS remembers a permission, such as Accessibility, together with the signature of the
# application. Without a certificate that is the exact build, so every update
# asks again. With one it is the identifier and this certificate.
#
# The key stays on this Mac, in a keychain of its own whose password is in the
# login keychain. The certificate is not trusted for anything else.
set -e
keychain="$HOME/Library/Keychains/local.clip.signing.keychain-db"
if [ -e "$keychain" ]; then echo "Already there: $keychain"; exit 0; fi
umask 077
work="$(mktemp -d)"
made=
trap 'rm -rf "$work"; [ -n "$made" ] || security delete-keychain "$keychain" 2>/dev/null || true' EXIT
password="$(/usr/bin/openssl rand -hex 24)"
cat > "$work/request" <<'END'
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = CLIP local signing
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
END
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 7300 -config "$work/request" \
    -keyout "$work/key" -out "$work/certificate" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$work/certificate" -name "CLIP local signing" \
    -out "$work/both" -passout "pass:$password"
# First the password, so that the keychain can never be left without it.
security add-generic-password -U -a "$USER" -s local.clip.signing -l "CLIP local signing" -w "$password"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings "$keychain"
security import "$work/both" -f pkcs12 -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null 2>&1
made=yes
echo "Made: $keychain"
