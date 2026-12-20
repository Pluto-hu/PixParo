# Release and update configuration

SampleStride uses Sparkle's EdDSA update signatures. Keep the private key in the macOS Keychain and back it up securely; never commit it, paste it into logs, or share it in chat. Losing or changing the key can prevent existing installations from updating.

Before building an update-enabled release, configure these repository settings:

- Actions secret `SPARKLE_PRIVATE_KEY`: the exported Sparkle private key.
- Actions variable `SPARKLE_PUBLIC_ED_KEY`: the corresponding public key.

The release workflow fails if either setting is missing or the keys do not match. It embeds the public key and `https://github.com/Pluto-hu/SampleStride/releases/latest/download/appcast.xml` in the app, signs the ZIP and uploads `appcast.xml` with the release. The previous feed is retained when generating the next one. Do not publish a newer GitHub Release without the appcast: the `latest` URL follows the most recent release.

To release a new version, increase both `marketingVersion` and `buildNumber` in `Sources/SampleStride/AppVersion.swift` and the corresponding entries in `Sources/SampleStride/Info.plist`, push the changes, then push the matching `vX.Y.Z` tag. `CFBundleVersion` must increase with each release. The workflow checks versions, builds and verifies the application, then publishes the release and its signed feed.

A release without Developer ID signing and notarization remains subject to macOS Gatekeeper warnings. Test updating between two actual builds before relying on the update channel. Existing 0.0.1 installations lack the feed and public key, so users must manually install 0.0.2 or a later update-enabled release first.
