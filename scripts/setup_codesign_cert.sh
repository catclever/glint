#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${GLINT_CODESIGN_IDENTITY:-Glint Local Dev Signing}"
LOGIN_KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
SYSTEM_OPENSSL="/usr/bin/openssl"

if [[ ! -x "${SYSTEM_OPENSSL}" ]]; then
    echo "Error: macOS system OpenSSL not found at ${SYSTEM_OPENSSL}" >&2
    exit 1
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${CERT_NAME}\""; then
    echo "==> Code signing identity '${CERT_NAME}' is already installed and valid."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

cat > "${TMP_DIR}/cert.cnf" <<EOF
[ req ]
default_bits = 2048
prompt = no
default_md = sha256
distinguished_name = dn
x509_extensions = codesign_ext

[ dn ]
CN = ${CERT_NAME}

[ codesign_ext ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> Generating local self-signed Code Signing certificate '${CERT_NAME}'..."
"${SYSTEM_OPENSSL}" req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "${TMP_DIR}/cert.cnf" \
    -keyout "${TMP_DIR}/key.pem" \
    -out "${TMP_DIR}/cert.pem"

P12_PASS="glint-local-codesign-$(date +%s)"
"${SYSTEM_OPENSSL}" pkcs12 -export \
    -inkey "${TMP_DIR}/key.pem" \
    -in "${TMP_DIR}/cert.pem" \
    -out "${TMP_DIR}/cert.p12" \
    -passout "pass:${P12_PASS}"

echo "==> Importing identity into ${LOGIN_KEYCHAIN}..."
security import "${TMP_DIR}/cert.p12" \
    -f pkcs12 \
    -k "${LOGIN_KEYCHAIN}" \
    -P "${P12_PASS}" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

echo "==> Marking '${CERT_NAME}' as trusted for Code Signing (may prompt macOS authentication)..."
security add-trusted-cert -r trustRoot -p codeSign -k "${LOGIN_KEYCHAIN}" "${TMP_DIR}/cert.pem"

echo "==> Verifying valid code signing identities:"
security find-identity -v -p codesigning | grep -F "\"${CERT_NAME}\"" || {
    echo "Warning: '${CERT_NAME}' imported, but not yet listed as valid in find-identity." >&2
    exit 1
}
echo "==> Done: '${CERT_NAME}' is ready for Glint builds."
