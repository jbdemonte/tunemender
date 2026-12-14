# 098 — Pair the V1 web remote over local HTTP

This amendment to section 5 of 097 supersedes its HTTPS and transport
confidentiality requirements for V1. Keep the existing pairing, player controls,
library search, privacy boundaries and the separate DLNA switch. The starting
revision is f6e71a0.

## What the listener sees

1. In Settings › Local network, select a private Wi-Fi or Ethernet interface.
   The remote starts off. Before enabling it, show a localized warning that
   HTTP is unencrypted. Anyone able to observe or modify traffic could read
   searches, track information and access codes or take control of playback.
   Use only a trusted home network. Explain the macOS local network prompt.
2. Turning it on immediately serves the bundled mobile page at
   `http://<private IPv4>:<port>/`. Display the address and a scannable QR
   code. There is no certificate setup, account, relay or router configuration.
3. Keep the single-use invitation in the QR URL fragment and remove it from
   browser history on opening. For manual pairing, open the plain address and
   enter the eight digits shown on the Mac. Both routes use the same invitation,
   valid for two minutes and up to five attempts. Compare the six digits on
   both screens and approve on the Mac within 90 seconds. Allow revocation per
   device. Turning the remote off, losing the selected interface or quitting
   invalidates pending and approved sessions and closes connections.
4. Preserve typing and keyboard dictation for library and queue search. Keep
   the page microphone hidden on ordinary HTTP LAN origins. Never request a
   fallback cloud recognizer. Search results require an explicit play or add.

## Implementation boundaries

- In RemoteListener.swift and WebRemote.swift remove the remote's Keychain
  identity lookup and TLS setup. Bind TCP to the selected private address
  and interface only. Retain the private peer restriction and connection,
  request size and time limits. No global App Transport Security exceptions.
- In RemoteControl.swift require the exact host and port and matching HTTP
  origin on API requests. Retain the existing routes, approval checks,
  revocation, per-tab sessions, queue revisions and on-air booth restrictions.
  Keep pairing values out of logs and query strings. Keep local paths private.
- Update NetworkSettings.swift, assets/remote.html as needed, the 27 language
  catalogues, English README, changelog, docs/097-remote.md and both player
  guides. Remove certificate prerequisites and explain what pairing protects
  and what remains exposed over HTTP. Leave all other network features alone.

## Acceptance

- Run `swift build --build-tests && swift test --skip-build`,
  `swift scripts/test-remote.swift`, `python3 -B scripts/l10n/build.py --check`
  and `git diff --check`. Test the HTTP origin, rejection of mismatched
  origins and hosts, pairing expiry, manual and QR pairing, revocation,
  reconnect and search. Exercise a non-secure browser context in WebKit.
- Verify the packaged page opens without a certificate in a temporary app
  profile. Check phone pairing on iOS Safari and Android when available.
  Record any device or network checks still outstanding.
