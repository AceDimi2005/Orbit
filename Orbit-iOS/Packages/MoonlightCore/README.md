# MoonlightCore

Local Swift package that gives Orbit in-app game streaming from a Sunshine host.

| Part | What it is | License |
| --- | --- | --- |
| `Sources/CMoonlight/src`, `include/Limelight.h` | [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) at the revision in `VENDORED_REVISION.txt`: RTSP handshake, video/audio/control/input streams, FEC. `PlatformCrypto.c` is replaced by the Swift hooks below. | GPL-3.0 (`LICENSE.txt`) |
| `Sources/CMoonlight/enet` | Moonlight's fork of ENet (reliable UDP for the control stream) | MIT (`enet/LICENSE.txt`) |
| `Sources/CMoonlight/nanors` | nanors Reed-Solomon codec used for FEC | MIT (`nanors/LICENSE.txt`) |
| `Sources/MoonlightCore` | Orbit's Swift layer: `PlatformCrypto.swift` (AES-GCM/CBC hooks on CryptoKit/CommonCrypto), `VideoRenderer.swift` (VideoToolbox through `AVSampleBufferDisplayLayer`), `AudioRenderer.swift` (Opus → `AVAudioEngine`), `ControllerBridge.swift` (GameController in, and what games do to the controller out), `ControllerEffects.swift` (adaptive triggers, touchpad, motion, what the host is told about a controller), `ControllerHaptics.swift` (rumble and haptic waveforms through Core Haptics), `ControllerAudio.swift` (the host's haptic and speaker samples), `ControllerUSBAudio.swift` (those samples on a DualSense's own USB sound device, Mac only), `StreamSession.swift` (connection lifecycle, statistics, input), `StreamSurface.swift` (touch/mouse/keyboard views), `KeyBar.swift` (the PC key row's latching modifiers, shortcuts and layout) with `KeyBarView.swift` (that row above the iPhone/iPad software keyboard), `StreamSettings.swift` | Same as the app |
| `Copus` dependency | libopus packaged by [alta/swift-opus](https://github.com/alta/swift-opus) | BSD-3-Clause |

## Local changes to the vendored code

- 2026-10-22, macOS only (`LC_CONNECTED_UDP_SOCKETS` in `src/PlatformSockets.h`): the video,
  audio and control (ENet) sockets are `connect()`ed to their port on the host instead of being
  bound to a local address. The Mac App Sandbox refuses `bind()` and datagrams on unconnected UDP
  sockets unless the app has `com.apple.security.network.server`, which App Review rejects for an
  app that runs no server. Touched files: `src/PlatformSockets.{c,h}`, `src/VideoStream.c`,
  `src/AudioStream.c`, `src/ControlStream.c`, `src/RtspConnection.c`, and in ENet
  `enet_host_connect_socket()` (`host.c`, `enet.h`), `protocol.c` (no destination address on a
  connected socket) and `unix.c` (`ECONNREFUSED` from an ICMP port unreachable is transient).
  iOS and tvOS keep upstream behaviour.
- 2026-12-22, DualSense haptics and speaker samples: the extension Sunshine forks such as
  [Vibepollo](https://github.com/Nonary/Vibepollo) speak (control packets `0x5601` and `0x5602`, session
  feature flags `0x04`/`0x08`, controller capabilities `0x8000`/`0x4000`, and the input packet that names the
  owner of a controller's speaker data). `src/OrbitControllerAudio.c` is new and declared in
  `include/OrbitMoonlightBridge.h`; the hooks are one block in `src/ControlStream.c`, one flag in
  `src/SdpGenerator.c`, and `OrbitSendControllerSpeakerBinding()` in `src/InputStream.c` with its packet in
  `src/Input.h`. Hosts without the extension ignore all of it.

## Controllers

- The host is told about a controller when the connection is up, never before: moonlight-common-c refuses input
  until then, and the host would otherwise guess an Xbox controller from the first button press.
- Adaptive triggers, light, motion, touchpad and battery are upstream protocol. A PC only sends trigger effects
  when the host emulates a DualSense and the game talks to it directly (Steam Input off).
- Haptic samples go to channels 3 and 4 of a DualSense on a USB cable (Mac). Elsewhere, Apple's only way in is Core
  Haptics, so `MoonlightHapticEnvelope` turns them into strength and sharpness about 100 times a second.
- Speaker samples are mixed into the stream's sound. On the Mac they can go to the DualSense's own speaker over
  USB, which takes an HID report and therefore `com.apple.security.device.usb`. Apple's systems send no sound to a
  controller over Bluetooth.

Because moonlight-common-c is GPL-3.0, any Orbit binary that links this package must be
distributed under GPL-3.0-compatible terms (source available, same license for the combined
work). The rest of the repository stays MIT; the obligation attaches to the shipped app.

## Build and test

```bash
cd Orbit-iOS/Packages/MoonlightCore
swift build
swift test            # crypto hooks vs. CommonCrypto/CryptoKit references, bitrate curve, key maps, key row latching/shortcuts,
                      # stream sizes (16:9 / Fill Screen, H.264 4096 cap), Mac keep-awake assertion,
                      # DualSense triggers, sensors, haptic and speaker packets
xcodebuild -scheme MoonlightCore -destination 'generic/platform=tvOS Simulator' build
```

The library is a process-wide singleton: one `MoonlightStreamSession` streams at a time and its
C callbacks reach the active session through `MoonlightSessionCore.current`.
