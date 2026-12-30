#!/bin/zsh
# Has Apple check a signed disk image, and attaches the confirmation so that it opens without a connection too.
# Needs NOTARY_KEY (the text of the .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER_ID. Usage: notarize.sh <file.dmg>
set -eu
image=$1
umask 077
folder=$(mktemp -d)
trap 'rm -rf $folder' EXIT
print -r -- $NOTARY_KEY > $folder/key.p8
account=(--key $folder/key.p8 --key-id $NOTARY_KEY_ID --issuer $NOTARY_ISSUER_ID)

# The answer decides, not the exit code: a refused image is no error for notarytool.
xcrun notarytool submit $image $account --wait --timeout 30m --output-format json > $folder/answer.json || true
cat $folder/answer.json; echo
state=$(plutil -extract status raw -o - $folder/answer.json 2> /dev/null) || state="no answer"
if [[ $state != Accepted ]]; then
    echo "::error::Apple did not notarize $image: $state"
    if id=$(plutil -extract id raw -o - $folder/answer.json 2> /dev/null); then
        xcrun notarytool log $id $account || true
    fi
    exit 1
fi
xcrun stapler staple $image
xcrun stapler validate $image
spctl --assess --type open --context context:primary-signature --verbose $image
