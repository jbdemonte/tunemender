# UPnP and DLNA music servers

Open **Music servers** next to the library locations, or enable **Discover UPnP and DLNA music servers** in the network settings. Discovery starts only when enabled. Allow local network access in macOS if prompted. The NAS or media server must expose a UPnP MediaServer with the ContentDirectory service.

Choose a server and open an album or folder. **Load more** requests up to 50 further entries. Search sends a title query to the selected server when you press Return. Some servers only support browsing. Clear the query to return to the folder. **Refresh** repeats discovery and reloads the current page.

Use the play button or double-click to play a song, or use the plus button to append it. Server songs use the same volume, equalizer, media keys and visualizations as local music. A single native decoder supplies the audio engine and a short stereo history for the scenes. FFmpeg never connects to a server.

## Availability and privacy

- Discovery sends an IPv4 SSDP MediaServer search on the local link every 30 seconds. The browser expires servers according to their announcements, with a maximum lifetime of 30 minutes. Turning discovery off clears the directory and stops a server track.
- The queue and bookmarks retain the server's UDN, object ID and display metadata. TuneMender requests a fresh resource URL on playback, so an address change does not invalidate the queue. Restoring a session alone never opens the stream.
- An unavailable server leaves its tracks in the queue. Once the device is online, refresh the list and press Play again. Next skips to an available track. An interrupted read leaves the current selection ready for retry.
- Only HTTP and HTTPS URLs on the responding server's private or link-local numeric IPv4 address are accepted. Different ports on that host are allowed. Redirects, credentials in URLs and external XML entities are refused. Servers advertising only DNS hostnames or IPv6 addresses are unsupported.
- TuneMender acts as a music browser and player. It does not publish the Mac library, operate network renderers or turn a server entry into a local file for tag edits, drive transfers or path-based playlist exports.

## Limits and checks

Device descriptions are limited to 512 KiB. Browse responses and artwork are limited to 2 MiB each. Each request allows six seconds without data and 25 seconds overall. The reader validates Content-Range and retains two 512 KiB pages for random access, with an 8 GiB maximum resource size. Servers ignoring range requests can return a complete file of up to 64 MiB. Those files must finish buffering before playback. The system audio decoder supplies the duration when the catalog omits it. Supported codecs depend on Core Audio. Endless live streams and encrypted media are outside this reader's scope.

Run `swift test --filter ServerTests` to exercise simulated SSDP replies, expiry, IP changes, SOAP and DIDL parsing, repeated IDs, search escaping, invalid URLs, HTTP response limits, a stalled request, cancellation, byte ranges, a FLAC without range support, stereo analysis and session round trips.

For a real NAS check, enable discovery on the same local link, browse two pages, search for a title, inspect the artwork and play a track. Seek in both directions and switch to the next song. Disconnect the NAS, let its advertisement expire, then reconnect under a different address and retry the saved queue entry. Turn discovery off and confirm the server list clears while local playback remains available.
