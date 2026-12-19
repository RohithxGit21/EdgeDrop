<p align="center"><img src="docs/icon.png" width="128" alt="EdgeDrop icon"></p>

<h1 align="center">EdgeDrop</h1>

<p align="center">Fling photos, web pages and videos off the edge of your iPhone, and watch them land on your Mac's screen.</p>

---

Hold a photo on your iPhone and flick it off the right edge. It slides onto your Mac from the right edge of the screen, following your finger live, then plays one of six transfer effects driven by the real transfer progress.

## Features

- **Photos.** Flick a photo; it lands in `~/Downloads/EdgeDrop`.
- **Web pages.** Browse in the app, flick the page; it opens in your Mac's browser scrolled to the paragraph you were reading (via [text fragments](https://developer.mozilla.org/docs/Web/URI/Fragment/Text_fragments)).
- **Videos.** Flick a playing video; it continues on the Mac from the same second in a floating player.
- **Live drag sync.** The Mac shows exactly as much of the card as has left the phone, at your finger's height.
- **Six signature effects**, never the same twice in a row: warp, particles, liquid, paper fold, pixel build, portal.
- **No server, no internet, no account.** iPhone and Mac talk directly over Wi‑Fi / Bluetooth with Apple's MultipeerConnectivity, encrypted, and only after you pair them.

## Requirements

- Xcode 26 or later
- iPhone with iOS 17+
- Mac with macOS 14+
- A free Apple ID is enough to run it on your own devices

## Setup

1. Clone the repo and open `EdgeDrop.xcodeproj`.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and fill in:
   - `DEVELOPMENT_TEAM`: your Team ID (Xcode → Settings → Accounts, or the Signing & Capabilities tab)
   - `BUNDLE_ID_PREFIX`: something unique, like `com.yourname`
3. Run the **EdgeDropMac** scheme on **My Mac**. An icon appears in the menu bar.
4. Run the **EdgeDrop** scheme on your iPhone. Allow Local Network and Bluetooth when asked.

## Use

1. Put both devices on the **same Wi‑Fi network** (they don't need internet).
2. The iPhone shows your Mac's name in green when connected.
3. The first time, pair them (see below).
4. Hold a photo (or the corner card in the Web / Video tabs) and flick it off the right edge.

## How it works

| Piece | Where |
| --- | --- |
| Peer-to-peer link (MultipeerConnectivity) | `Shared/PeerLink.swift` |
| Pairing and per-connection proof | `Shared/Trust.swift` |
| Live drag messages and file naming | `Shared/Wire.swift` |
| The six effects, one `Animatable` SwiftUI view | `Shared/Effects.swift` |
| Drag-to-send for any content | `iOS/Thrower.swift` |
| Photos, Web, Video tabs | `iOS/ContentView.swift`, `iOS/WebTab.swift`, `iOS/VideoTab.swift` |
| Click-through overlay and receiving | `Mac/EdgeDropMacApp.swift`, `Mac/Receiver.swift` |

While you drag, the phone streams small position messages (unreliable mode, ~60/s). When you let go, the file goes as a MultipeerConnectivity resource, and its `Progress` drives the effect on both devices.

## Troubleshooting

- **Only works with the cable plugged in:** the iPhone and Mac are on different networks. Check Wi‑Fi on both. VPNs and routers with "client isolation" (common on guest networks) also block it.
- **"No Mac nearby":** open the Mac app first, and allow Local Network on both devices.

## Pairing and security

The first time, pair once: on the Mac choose **Pair iPhone…** from the menu bar icon, then on the iPhone tap **Pair with Mac** and type the 12-character code. After that:

- The Mac only accepts iPhones it has paired with, and the iPhone only connects to its paired Mac. Each connection is proven both ways with HMAC-SHA256 under a 256-bit key exchanged at pairing: the iPhone signs a fresh, timestamped invite, the Mac answers with its own proof plus a new challenge, and the iPhone must answer that challenge before the Mac trusts it (`Shared/Trust.swift`). The Mac chooses each iPhone's ID, so pairing can't overwrite another iPhone's key.
- Pairing keys are stored in the Keychain. Codes expire after 2 minutes, work for one pairing, and are cancelled after 5 wrong tries.
- Traffic is encrypted by MultipeerConnectivity (`encryptionPreference: .required`).
- The Mac saves only images (the file extension is taken from the decoded image, not from the sender) and videos, marks received files as downloaded (quarantine), and only opens `http`/`https` links.

The pairing code is 12 characters (about 59 bits), so it can't be brute-forced offline from a captured pairing invite. Known limit: this is not a full PAKE; pair on a network you trust.

## License

[MIT](LICENSE)
