# robbie-ios

Robbie for iOS — Swift and SwiftUI. See
[ADR 0017](https://github.com/The-Positronic-Brain/robbie/blob/main/adr/0017-mobile-and-watch-clients.md) for why this is native rather than shared
with the web and desktop clients, and why it owns the Apple Watch app too.

## What it does

The iPhone app, after the Android phone app:

- pairs with your Brain Server by scanning the QR code the web app shows, or by typing the
  address and code; the phone signs in with its own key, kept in the Keychain;
- records voice notes, also with the screen locked, and writes text notes; both are kept on the
  phone first and sent when there is a connection, to the organization you chose;
- shows what needs you, your notes and what is still waiting on the phone;
- plays a recording beside its transcript, lets you correct lines, name its voices and cite a line as a claim;
- missions: the list, a new one, one in full with its notes, questions and history, and the notes
  that may belong to them;
- the belief map, per organization or all together, with filters, search and a list view (the
  list is what opens under VoiceOver);
- review of what agents propose, what you have accepted, search and the inbox;
- deletes a note, saying first what goes with it (where the server allows it; backups on the
  server keep it until they expire), and sends a refused recording again;
- settings for notifications and your devices; local notifications from the server's inbox.

```
RobbieKit/   wire client, queues, pairing, screen state. No UIKit, so it is testable anywhere.
Robbie/      the app: SwiftUI screens, microphone, camera, notifications, background tasks.
             The watchOS app is not part of this project yet (ADR 0017).
```

## Building it

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). `Robbie.xcodeproj` is
generated from `project.yml` and is not committed.

```bash
brew install xcodegen
cd robbie-ios
xcodegen generate
open Robbie.xcodeproj
```

1. In **Signing & Capabilities** pick your team. A free Apple account is enough: the app uses no
   capability that needs a paid one.
2. If Xcode says the bundle identifier is taken, change `ROBBIE_BUNDLE_ID` at the top of
   `project.yml` and generate again.
3. Choose your iPhone and press Run. The first time, iOS asks for Developer Mode (Settings →
   Privacy & Security) and, with a free account, to trust the developer (Settings → General →
   VPN & Device Management). A free account's build stops opening after seven days.

Your server has to be reached over **https**. Plain http is accepted only by a Debug build, and
only for addresses on your own network.

Run `xcodegen generate` again after pulling a change to `project.yml` or adding a file.

### Demo mode

A Debug build started with `-robbie-demo` runs on invented data with no server and no network.
`-robbie-screen <name>` opens one screen: `pair`, `home`, `all-notes`, `note`, `written`,
`write`, `inbox`, `settings`, `review`, `known`, `search`, `graph`, `missions`, `new-mission`,
`mission`, `questions`, `suggestions`, `delete-note`, and with the keyboard up `correct-last`,
`correct-long`, `write-long`, `write-long-ax`, `new-mission-typing`, `answer`, `cite`,
`withdraw`, `pairing-code`, `name-voices`, `recording`, `rename`, `home-several`, `move-mission`,
`move-confirm`. Neither is compiled into a Release build.

### Tests

```bash
cd robbie-ios/RobbieKit && swift test
```

They run with no simulator and no Mac. `LiveServerTests` also runs against a real Brain Server
when `ROBBIE_LIVE_URL`, `ROBBIE_LIVE_TOKEN`, `ROBBIE_LIVE_ORG` and `ROBBIE_LIVE_SPACE` are set,
and skips otherwise.

## Info.plist keys are load-bearing

Generated from the `info:` block in `project.yml`:

| Key                                   | Without it                                                |
| ------------------------------------- | --------------------------------------------------------- |
| `NSMicrophoneUsageDescription`        | The app crashes the first time it asks for the microphone |
| `NSCameraUsageDescription`            | The app crashes when asked to scan the pairing code       |
| `NSLocalNetworkUsageDescription`      | A server on your own network cannot be asked for          |
| `UIBackgroundModes: audio`            | Recording stops when the screen locks                     |
| `UIBackgroundModes: processing`       | The queues drain only while the app is open               |
| `UIBackgroundModes: fetch`            | The inbox is asked only while the app is open             |
| `BGTaskSchedulerPermittedIdentifiers` | `BGTaskScheduler.register` raises at launch               |

## Where this differs from the Android client

- **Audio is AAC in an MP4 container, not Ogg/Opus**: iOS cannot write Ogg. Both are 16 kHz
  mono. To play an Android recording, its Opus packets are rewrapped into CAF on the phone.
  WebM recordings (from a browser) cannot be played here.
- **Background work is weaker.** iOS runs background tasks when it chooses to. Sending also
  happens whenever the app is in front or the network returns.
- **The queues are JSON manifests**, not SQLite.
- **No share sheet target** yet: Android takes text and links shared into it, and here that needs
  a second target.

## What has not been verified

The app target has no tests and was written on Linux, where there is no iOS SDK: only the CI
build (iOS Simulator, unsigned) compiles it. It has not been run on a device, so these are
untried there: recording with the screen locked and through interruptions, the camera scanner,
background sending, notifications, playback of Android recordings, VoiceOver and large text.

## Icons

The icons are from [Lucide](https://lucide.dev), ISC licence, Copyright (c) Lucide Contributors;
portions Copyright (c) 2013-2022 Cole Bemis (Feather, MIT). Licence text:
<https://github.com/lucide-icons/lucide/blob/main/LICENSE>.

## Core repository

This app lives apart from the Brain Server. Architecture decisions, the threat model and the API
are in <https://github.com/The-Positronic-Brain/robbie>. `contract/openapi.json` is a pinned copy
of the core's `docs/openapi.json`; refresh it deliberately when you adopt a newer core release.
