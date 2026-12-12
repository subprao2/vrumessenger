# VRUMessenger for iPhone

This experiment uses an iOS SwiftUI interface and the Hermes core from gklka/Hermes
at commit 3dde0d2. The original core license is in Hermes-LICENSE.

Use the Direct Messenger iOS Actions artifact to install alongside the Matrix build.
Tap Sign in with Facebook and finish the official Facebook login page. The app hands
the resulting first-party session to the Messenger core on-device. Meta may reject the
embedded login or require another verification step on some accounts.

Translation uses the existing VRUGram endpoint only when requested. The first device
test should cover login, inbox sync, viewing and sending a text message, and translation.
