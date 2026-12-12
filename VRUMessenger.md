# VRUMessenger

VRUMessenger is an iOS fork of Element X for using a personal Messenger account through a self-hosted Matrix homeserver and the mautrix/meta bridge.

## Build

On macOS with Xcode 27.2 and Homebrew, run `git lfs pull` and `swift run tools setup-project`. Open `ElementX.xcodeproj` and build the `ElementX` scheme. XcodeGen takes the app name, bundle ID and signing team from `app.yml`. For a signed build, provision the main bundle, notification service, share extension and app group under the configured team. The upstream Enterprise submodule is only needed for upstream Enterprise work.

## Build an IPA on GitHub

Run **Actions > Build Sideloadly IPA > Run workflow**. Download the **VRUMessenger-sideload** artifact, extract `VRUMessenger.ipa`, and open it in Sideloadly. The unsigned IPA does not include the notification service or share extension. Test Matrix password login for this build.

## Connect Messenger

Deploy a Matrix homeserver and [mautrix/meta](https://docs.mau.fi/bridges/go/setup.html?bridge=meta), then sign in to that homeserver on iOS and connect the Facebook account through the bridge's [authentication flow](https://docs.mau.fi/bridges/go/meta/authentication.html). For a first test use an Element X-compatible homeserver with password login. For OIDC, configure the fork's redirect and associated domain using [the upstream guide](docs/FORKING.md#authentication).

## Translate

Hold a message and tap **Translate** to preview its translation. For a draft in the plain text composer, open **Translate** from the chat toolbar. Enter the VRUGram access code and choose the target language. You can copy the result or apply it to the current draft before sending. The app sends only the text shown in the translation sheet when you tap **Translate** and saves the access code in Keychain after a successful request.

## First device test

Verify Matrix login, Messenger bridge login, a sent and received message, translation of an incoming message and draft replacement. Include an encrypted Messenger chat and a translation request with an invalid code. The upstream app icon is still used in this development build.
