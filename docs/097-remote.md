# Control TuneMender from a phone

The web remote is experimental. Use it on a trusted private Wi-Fi or Ethernet network. The Mac serves its own page over HTTPS. Both devices must be able to reach each other directly. No relay, cloud account or router port forwarding is required. Audio stays on the Mac.

## Before pairing

The listener requires a TLS server identity in the Mac's keychain. It needs a certificate valid for the selected private **IPv4 address** in its IP subject alternative name, a corresponding private key and a certificate chain trusted by the Mac and phone. A Developer ID signing certificate cannot serve this purpose. The app does not generate keys, install certificates, upload keys or change trust settings.

On a LAN without public DNS, reserve a stable address for the Mac on your router. Ask the administrator of your private certificate authority for a server certificate for that address. Import the dedicated server identity on the Mac using Keychain Access. The phones need to trust the issuer. Only use an issuer you control or trust. Never copy the Mac's private key to the phone. Follow the device administrator's guidance for validating the issuer. If the browser reports a certificate problem, stop and correct the certificate, trust chain or address. Do not bypass the warning.

## Pair a device

1. Open **Settings › Local network** on the Mac, select its private interface and turn on **Web remote**. Allow local network access in macOS when prompted. Keep the settings open.
2. Scan the QR code with the phone. Alternatively, open the exact HTTPS address shown and enter the eight digits. Each code works once and expires after two minutes. Choose **New pairing code** if needed.
3. Check that the six digits on the phone and Mac match. Approve only that device within 90 seconds. A new phone needs a new invitation. Each approved tab keeps a temporary session in the browser. Closing the tab may require pairing again.
4. Choose **Revoke** on the Mac to disconnect one device. Turning the remote off or quitting the app ends every session. After a network change, select the current interface and pair again.

An approved device can see display metadata, the current cover and the queue. It can search the active indexed library, change the playback order, adjust sound and start music. It cannot browse folders, upload files, read media bytes or edit tags. While the DJ booth is on air, playback commands are unavailable.

## Find a song

Choose **Library** to search the Mac's index or **Queue** to search queued entries. Combine words from the title, artist and album in any order. Accents and case are ignored. Results arrive in pages of 30. Tap **▶** to play now or **＋** to add to the queue. The arrows move a queued entry one position. If the queue changes on another device, select the entry again.

Type into the search field or use your keyboard's dictation. The keyboard follows your phone's dictation and privacy settings. The page offers a separate microphone button only when the browser reports an installed on-device recognizer for its language. Tapping the button asks the browser for local recognition. The page sends just the resulting text to the Mac. Edit it freely before choosing a result. Denying microphone access leaves text search available.

## Test coverage

Run `swift test --filter RemoteControlTests` for the index, pairing, revocation and HTTP parsing. Run `swift scripts/test-remote.swift` for the WebKit interface with simulated local recognition, overlapping searches and revocation. Test a real trusted LAN and two devices, including iOS Safari and Android, before releasing the remote.
