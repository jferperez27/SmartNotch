#!/bin/zsh
# Create a local, self-signed code-signing identity for SmartNotch builds.
#
# Why: ad-hoc signed builds ("codesign -s -") get a designated requirement tied to
# the binary's cdhash, which changes on every rebuild, so macOS forgets every
# privacy grant (Bluetooth, audio, automation, …) each time. Signing with a fixed
# certificate makes the requirement "identifier + this certificate", which stays
# the same across rebuilds, so grants survive. install.sh uses this identity
# automatically when it exists.
#
# The certificate lives only in your login keychain and is never trusted system-wide.
# Remove it any time with:  security delete-identity -c "SmartNotch Local Signing"
set -e
NAME="${1:-SmartNotch Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  print "Identity \"$NAME\" already exists; nothing to do."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -passout "pass:$PASS" -out "$TMP/id.p12" 2>/dev/null

# -T lets codesign use the private key without a keychain prompt.
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
print "Created \"$NAME\" in your login keychain."
print "Rebuild with: smartnotch build — then grant permissions one last time."
