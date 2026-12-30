# Releasing

1. Raise both version numbers in `Resources/Info.plist` and merge that into `main`.
2. Push a tag with the same number: `git tag -s v5 -m "Splash Button 5" && git push origin v5`.

GitHub Actions tests the app, builds the disk image and publishes the release.

## Signed and notarized releases

Without further setup a release is signed ad hoc, and macOS blocks its first start until the user allows it in System Settings. With the five secrets below, the same workflow signs it with a Developer ID certificate and has Apple notarize it. macOS then only asks once whether to open the app. Releases published before stay as they are.

This needs a membership in the [Apple Developer Program](https://developer.apple.com/programs/). The name of the member is part of the signature, and anyone can read it there.

### 1. The certificate

1. In **Keychain Access**, choose **Certificate Assistant → Request a Certificate From a Certificate Authority…** from the app menu. Enter your email address, choose **Saved to disk**.
2. On [developer.apple.com](https://developer.apple.com/account/resources/certificates/add), create a certificate of the type **Developer ID Application** from that request. Choose the **G2 Sub-CA**. Download and open it.
3. In **Keychain Access**, under **My Certificates**, find **Developer ID Application: …**. It must have a private key below it. Right-click it, choose **Export**, and save it as a `.p12` file with a new password.

### 2. The key for notarization

In [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api), under **Users and Access → Integrations → App Store Connect API**, create a **Team Key** with the access **Developer**. Download the `.p8` file, which is possible only once, and note the **Key ID** and the **Issuer ID**.

### 3. The secrets

They belong to the environment `release`, not to the repository: the environment gives them to version tags only. Commands without a file ask for the value.

```sh
base64 -i certificate.p12 | gh secret set DEVELOPER_ID_CERTIFICATE --env release
gh secret set DEVELOPER_ID_PASSWORD --env release
gh secret set NOTARY_KEY --env release < AuthKey_XXXXXXXXXX.p8
gh secret set NOTARY_KEY_ID --env release
gh secret set NOTARY_ISSUER_ID --env release
```

A copy of the repository needs the environment first: **Settings → Environments → New environment**, name `release`, and under **Deployment branches and tags** the tag rule `v*`.

Keep the `.p12` and `.p8` files somewhere safe and never commit them. After the first notarized release, remove the paragraph on **Open Anyway** from the README.

### When it fails

- **Missing signing secrets:** the log names them. A release needs all five or none.
- **Apple did not notarize:** the log shows Apple's reasons. Nothing is published. Push the tag again after the fix: `git push origin :v5`, then tag anew.
- **The certificate has expired:** make a new one, and replace `DEVELOPER_ID_CERTIFICATE` and `DEVELOPER_ID_PASSWORD`.
