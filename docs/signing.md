# Android signing

CI APKs are signed with one stable release key so updates install over the
existing app. Before this, every CI runner generated a fresh debug key and
Android rejected updates with "package conflicts with an existing package".

The keystore lives only in GitHub Actions secrets on
`k1ng0mar/pantheon-mobile`:

- `ANDROID_KEYSTORE_BASE64`: PKCS12 keystore, base64
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`: `pantheon`
- `ANDROID_KEY_PASSWORD`

`build-apk.yml` decodes it to `android/app/keystore.p12` (gitignored) and
`android/app/build.gradle.kts` signs release builds with it when present.
Local release builds without the file fall back to the debug key, and those
APKs will not update over a CI-signed install.

Never commit the keystore or its password. If the key is lost, every
installed copy has to be uninstalled before a differently signed build can
install. Keep an offline backup of the keystore and password somewhere safe.

First install of a build signed with this key still requires uninstalling
the old debug-signed app once. After that, updates install in place.
