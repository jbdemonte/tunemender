# Control TuneMender from a phone

The experimental web remote lets you control the Mac from a phone on the same home network. Audio stays on the Mac. Connect the phone to Wi-Fi and the Mac to the same network over Wi-Fi or Ethernet. There is no relay, account or router setup.

**Use only a trusted home network.** HTTP traffic is unencrypted. Pairing lets you decide which devices to approve. Anyone who can intercept traffic could read track details, searches, pairing codes and session data or take control of playback. Keep the remote off on shared and public networks. Never forward its port.

## Pair a device

1. Open **Settings › Local network** on the Mac, select its private interface and turn on **Web remote**. Allow local network access in macOS when prompted. Keep the settings open.
2. Scan the QR code with the phone. Alternatively, open the exact `http://` address shown, including the port, and enter the eight digits. Both methods share one invitation. It expires after two minutes, one successful request or five failed attempts. Choose **New pairing code** if needed.
3. Check that the six digits on the phone and Mac match. Approve only that device within 90 seconds. A new phone needs a new invitation. Each approved tab keeps a temporary session in the browser. Closing the tab may require pairing again.
4. Choose **Revoke** on the Mac to disconnect one device. Turning the remote off, losing the selected interface or quitting the app cancels pending requests and ends every session. After a network change, select the current interface and pair again.

An approved device can see display metadata, the current cover and the queue. It can search the active indexed library, change the playback order, adjust sound and start music. It cannot browse folders, upload files, read media bytes or edit tags. While the DJ booth is on air, playback commands are unavailable.

## Find a song

Choose **Library** to search the Mac's index or **Queue** to search queued entries. Combine words from the title, artist and album in any order. Accents and case are ignored. Results arrive in pages of 30. Tap **▶** to play now or **＋** to add to the queue. The arrows move a queued entry one position. If the queue changes on another device, select the entry again.

Type into the search field or use your keyboard's dictation. The keyboard follows your phone's dictation and privacy settings. The web page has no microphone button over HTTP. Edit the search text before choosing a result. Searching alone never starts playback.

## Test coverage

Run `swift test --filter RemoteControlTests` for the index, pairing, revocation and HTTP parsing. Run `swift scripts/test-remote.swift` for the WebKit interface with QR and manual pairing, simulated approval, reconnection, overlapping searches and revocation. Verify that HTTP hides the microphone. Check pairing on a trusted home network with iOS Safari and an Android browser before release.
