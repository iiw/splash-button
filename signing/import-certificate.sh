#!/bin/zsh
# Puts the Developer ID certificate into a keychain of its own, for the release build on GitHub Actions.
# Prints "identity=<hash>" for the next steps. Without any of the secrets it prints nothing,
# and the release is signed ad hoc. With only some of them it fails.
set -eu
secrets=(DEVELOPER_ID_CERTIFICATE DEVELOPER_ID_PASSWORD NOTARY_KEY NOTARY_KEY_ID NOTARY_ISSUER_ID)
missing=()
for name in $secrets; do [[ -n ${(P)name:-} ]] || missing+=$name; done
if (( $#missing == $#secrets )); then
    echo "::notice::No signing secrets: this release is signed ad hoc and not notarized." >&2
    exit 0
elif (( $#missing )); then
    echo "::error::Missing signing secrets: $missing" >&2
    exit 1
fi

umask 077
keychain=$RUNNER_TEMP/signing.keychain-db
certificate=$RUNNER_TEMP/certificate.p12
trap 'rm -f $certificate' EXIT
password=$(uuidgen)
base64 -D <<< $DEVELOPER_ID_CERTIFICATE > $certificate
security create-keychain -p $password $keychain
security set-keychain-settings -lut 3600 $keychain
security unlock-keychain -p $password $keychain
security import $certificate -k $keychain -P $DEVELOPER_ID_PASSWORD -T /usr/bin/codesign >&2
# Lets codesign use the key without a dialog.
security set-key-partition-list -S apple-tool:,apple: -s -k $password $keychain > /dev/null
security list-keychains -d user -s $keychain ${(Q)${(z)$(security list-keychains -d user)}}

identity=$(security find-identity -v -p codesigning $keychain | awk '/"Developer ID Application: /{ print $2; exit }')
if [[ -z $identity ]]; then
    echo "::error::DEVELOPER_ID_CERTIFICATE holds no valid Developer ID Application certificate with its private key." >&2
    exit 1
fi
echo "identity=$identity"
