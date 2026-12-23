# SimNap

<p align="center">
  <strong>Real silent pushes and per-Simulator network control for the iOS Simulator.</strong><br>
  Works with Apple's own Simulator and Xcode, with one line of code for each.
</p>

<p align="center">
  <img alt="Swift 5.9+" src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white">
  <img alt="iOS 14+" src="https://img.shields.io/badge/iOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="macOS 12+" src="https://img.shields.io/badge/macOS-12%2B-000000?logo=apple&logoColor=white">
  <a href="LICENSE.md"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-2563EB.svg"></a>
</p>

- **Silent pushes that arrive.** Your server sends a push as it always does, and
  your app delegate gets it in the Simulator, as on a device.
- **A network you can switch off.** Take one Simulator offline. The requests of
  your app really fail, and the other Simulators and your Mac stay online.

Both help in everyday development, and both work from a script when you automate
tests.

## Silent pushes

```text
your server ──> FCM ──> APNs ──> iOS Simulator ──> SimNap ──> your app delegate
```

Apple's Simulator receives a silent push and then drops it: iOS delivers them only
on a device. SimNap takes the push at that point and hands it to your app.

- **Your real push:** no change on the server, and no payload to write by hand.
- **Nothing to install:** the Swift package is enough.
- **Know what happened:** the CLI reports whether the app got each push and finished
  handling it, so an automated test can check the push itself, not only the screen.
- **After the Mac sleeps:** a Simulator can stay disconnected from Apple for hours.
  The menu bar app reconnects it by itself.

[Set up silent pushes](#silent-push-bridge)

## Network control

- **One Simulator at a time:** each one has its own state, also when several run.
- **Real failures:** requests fail with `timedOut` or `notConnectedToInternet`.
- **Cold launch:** an app that starts while its Simulator is offline is offline
  from its first request.
- **Reachability that agrees:** the app can observe the same state that its
  requests get.

[Set up network control](#integrating-into-an-app) · [What it controls](#what-it-actually-controls)

## The package and the Mac tool

The Swift package goes into your app. The Mac tool, a menu bar app and the `simnap`
CLI, is optional for pushes and is what switches the network.

| | Package only | With the Mac tool |
| --- | :---: | :---: |
| Silent pushes reach the app | ✅ | ✅ |
| A report of each push, for tests | | ✅ |
| Connection to APNs: status and reconnect | | ✅ |
| Silent pushes in an app without the package | | ✅ |
| Reachability of the real network | ✅ | ✅ |
| Take a Simulator offline and online | | ✅ |

On a physical device SimNap does nothing.

**Limits to know first:** a silent push reaches the app in the foreground, or when
the app returns to it within 5 minutes. SimNap reads pushes from the log of the
Simulator's push service, and Apple can change that log in a new iOS version.
Network control covers `URLSession`, not raw sockets or
`Network.framework`. [More about pushes](#limits)

## Requirements

- iOS 14 or later for the integrated app.
- macOS 12 or later and Xcode with an iOS Simulator runtime for the host tools.
- Swift 5.9 or later.
- `jq` only when running the full verification suite.

## What it actually controls

SimNap gates traffic at the URL Loading System, per Simulator UDID:

- **Guaranteed:** every `URLSession` — including `URLSession.shared` and
  Alamofire `Session`s — constructed after `SimulatorNetwork.start()`, plus
  any session built from a `configuration(from:)` result. New HTTP/HTTPS
  requests started while offline fail with the selected simulated error.
- **Alongside your own interception:** SimNap chains through the
  `protocolClasses` getter rather than replacing it, so an app that injects
  its own `URLProtocol` the same way keeps working. While online SimNap
  declines every request and yours handles its own; while offline SimNap
  claims first, which is what simulated offline means.
- **Already in flight:** requests admitted while online remain owned by their
  original session and are not cancelled by a later offline transition.
- **Not controlled:** raw BSD sockets, `Network.framework`, third-party
  stacks that bypass the URL Loading System, background `URLSession`
  configurations (Apple does not run custom `URLProtocol`s in them), and
  anything on a physical device — SimNap is a documented pass-through there,
  with no observers, no swizzling and no blocking.

This simulates network failure at the app's transport boundary, not at the
Mac's firewall. It does not touch CoreSimulator routing, host network
interfaces, or unintegrated apps.

## Repository layout

Two independent Swift packages, kept apart on purpose: the root package is
the only thing an iOS app adds as a dependency, and it stays free of any
macOS-only code.

- **`Package.swift`** (root) — `SimulatorNetworkCore`, the iOS-side library
  (Foundation only). Owns runtime lifecycle, state reconciliation, the
  offline-only `URLProtocol` interceptor. This is the product
  you add to an app: `.package(url: ".../SimNap", ...)`.
  It also has `SimulatorPushCore`, a separate product that reads the silent
  pushes and hands them to the app. An app that does not need them does not link it.
- **`Host/Package.swift`** — macOS-only tooling, built and run separately
  (`cd Host && swift build`). Depends on the root package locally for the
  shared model types.
  - `SimulatorNetworkHostCore` — Simulator discovery, per-Simulator
    locking, persisted-state read/write, the Darwin wake-up.
  - `SimulatorPushHostCore` — the Silent Push Bridge: delivers the pushes from the
    Mac, reports each one, and keeps the Simulator connected to APNs.
  - `simnap` — the CLI.
  - `simulator-network-menubar` — an optional macOS status-bar app.
- **`Demo/SimNapDemo`** — a throwaway iOS app exercising the root package
  end to end. References the root package locally, same as any consumer
  would via a remote SPM dependency.
- **`Scripts/verify.sh`** — automated end-to-end test suite driving real CLI
  processes and real Simulators (see below).

## Integrating into an app

Add the package in Xcode using:

```text
https://github.com/Alex-Vaiman/SimNap.git
```

Select the `SimulatorNetworkCore` product and use version `1.0.1` or later. For silent pushes, select
`SimulatorPushCore` too, from version `1.3.0`.
For a manifest-based project:

```swift
dependencies: [
    .package(
        url: "https://github.com/Alex-Vaiman/SimNap.git",
        from: "1.0.1"
    )
]
```

One line, as early in launch as you can put it:

```swift
import SimulatorNetworkCore

SimulatorNetwork.start()
```

`start()` reconciles persisted Simulator state and, on the Simulator only,
makes `URLSessionConfiguration.default` and `.ephemeral` hand out
configurations that already carry the offline interceptor. Any `URLSession`
or Alamofire `Session` your app builds from those afterwards is gated, with
no further integration. `stop()` hands Foundation back.

`start()` can be called at any point — an hour into the process is fine, and
it does not have to be near launch. `URLSession` consults `protocolClasses`
per request, and SimNap exchanges that getter, so **every request issued
after `start()` is gated** no matter when its session or configuration was
created. A session that has been alive and in use for an hour starts failing
on its next request.

This reaches `URLSession.shared` as well. Requests already in flight when
`start()` runs are left alone, the same as on an offline transition.

For a session you want gated regardless of ordering, or one built from a
configuration you constructed yourself, integrate it explicitly:

```swift
let configuration = SimulatorNetwork.configuration(from: .default)
let session = URLSession(configuration: configuration)
```

This is the guaranteed path and is unaffected by `start()`.

```swift
for await state in SimulatorNetwork.states {
    // .online or .offline(.timedOut | .notConnectedToInternet)
}
```

State observation is for UI only — transport enforcement happens inside the
package regardless of whether anything observes `states`.

## App-aware reachability

Traditional reachability APIs observe the network interface. SimNap operates
inside the URL Loading System, so the interface can remain healthy while every
request from the integrated app is intentionally failing. `NWPathMonitor` may
therefore report `satisfied` during a simulated outage.

SimNap exposes the verdict the app actually experiences:

```swift
let isReachable = SimulatorNetwork.isReachable

for await isReachable in SimulatorNetwork.reachability {
    // Update retry UI, banners, logging, or diagnostics.
}
```

By default, reachability mirrors the SimNap gate and performs no background
work. Enable the optional probe when the Simulator should also detect that the
host Mac has lost real internet connectivity:

```swift
SimulatorNetwork.isReachabilityProbeEnabled = true
```

The probe starts only when explicitly enabled. It stops sending requests while
the SimNap gate is offline, because the gate already provides the definitive
answer, and resumes with a fresh session when the gate returns online.

On a physical device the package remains a pass-through: `isReachable` is
`true`, the stream yields once and finishes, and enabling the probe has no
effect. Combine it with the app's existing device reachability when sharing
the same code path:

```swift
let isReachable = appReachability.isReachable && SimulatorNetwork.isReachable
```

## Silent Push Bridge

A silent push (`content-available: 1` with no alert, sound or badge) that your
server sends does reach the Simulator. iOS then drops it, and the Simulator's
log says why: "Content-available push notifications are only supported
on-device". So code that depends on silent pushes, such as a background refresh
of a list, never runs in the Simulator.

SimNap reads the push that arrived and calls the same method of your app
delegate that iOS calls on a device:

```text
your server -> APNs -> Simulator -> SimNap -> application(_:didReceiveRemoteNotification:fetchCompletionHandler:)
```

It is the real push from your server, with its real content. The Swift package
alone is enough: run the app from Xcode as usual, and nothing has to be installed
on the Mac.

### Set it up

1. Your app must already receive visible pushes in the Simulator. That needs
   iOS 16 or later, and a Mac with Apple silicon or a T2 chip.
2. Add the `SimulatorPushCore` product to the app, and start it at launch:

   ```swift
   #if targetEnvironment(simulator)
   import SimulatorPushCore
   #endif

   func application(
       _ application: UIApplication,
       didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
   ) -> Bool {
       #if targetEnvironment(simulator)
       SimulatorPush.start()
       #endif
       return true
   }
   ```

   It is compiled only for the Simulator.
3. Keep the app in the foreground and send a silent push from your server.

The app delegate needs no change. When the content of a push was cut in the log,
the push is not delivered, and the Xcode console says so.

### The bridge

While the SimNap menu bar app runs, the bridge is on for every booted Simulator.
To turn it off for one, choose the Simulator in the menu and click **Silent Push
Bridge**. It stays off until you turn it on again or restart SimNap.

A script starts its own bridge, to get the report:

```bash
simnap push-bridge --device <UDID>
```

The menu gives way to it, and takes the Simulator back within a few seconds after
it ends. Meanwhile the menu shows **Used by the CLI**. A push that already waited
for its app still reaches it.

While a bridge is on, it delivers the pushes in place of the app, so each one
still arrives once, and it reports what happened to it. When it is off, the app
goes back to reading its own pushes. So a push that still waited when the bridge
ended, and that it reported as `notDelivered`, can still reach the app.

Use the same version of SimNap on the Mac and of the package. They need 1.3.0 or
later together.

### Without a change in the app

A test runner can load the library into the app when it launches it:

```bash
SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$(simnap push-library)" \
  xcrun simctl launch <UDID> <bundle ID>
```

### The connection to APNs

After the Mac sleeps, the Simulator can stay disconnected from APNs for hours,
and then no push arrives, silent or visible. The menu shows the state of each
Simulator:

- **APNs — Connected**
- **APNs — Disconnected**: click it to reconnect.
- **APNs — Recovering**

While the bridge is on in the menu, SimNap reconnects by itself, also after the Mac
slept. The CLI checks the connection once, when it starts. Reconnecting restarts only the Simulator's
push service, so your app keeps running.

### What the CLI prints

One JSON object per line, until you stop it with Ctrl-C:

```json
{"event":"ready","time":1798034000.1}
{"app":"com.example.app","event":"complete","id":1,"payload":"{...}","time":1798034010.2,"type":"TaskChanged"}
{"app":"com.example.app","event":"delivered","id":1,"time":1798034010.7,"type":"TaskChanged"}
{"app":"com.example.app","event":"completed","id":1,"time":1798034010.8,"type":"TaskChanged"}
```

| Event | Meaning |
| --- | --- |
| `ready` | The Simulator is connected to APNs, and its pushes are seen. |
| `complete` | A silent push arrived and all of its content was read. |
| `incomplete` | Only its type was read. It is not delivered. |
| `unreadable` | Content is missing, and so is the type. It is not delivered. |
| `delivered` | The app delegate was called. |
| `completed` | The app called the completion handler. |
| `notDelivered` | No app took it within 5 minutes or before the bridge ended: it is not running, is in the background, has no bridge library, or does not implement the method. |
| `interrupted` | The app was called and did not finish within 30 seconds, for example because it crashed, or within 2 seconds after the bridge ended. It is never delivered again. |

- `--app <bundle ID>` delivers the pushes of one app only.
- `--wait <seconds>` changes how long a push waits for its app to come to the
  foreground. The default is 5 minutes, and the minimum is 5 seconds.
- `--type-path data.type` says where your payload holds its type, so it appears
  in `type`. A field that holds JSON as text can be part of the path.

### Limits

- Only for an app in the foreground. A push that arrives while the app is in the
  background waits up to 5 minutes and is delivered when you return to the app.
  Change it with `SimulatorPush.start(wait:)`, or with `--wait` for the bridge.
  SimNap does not wake a suspended or closed app as a device does, so check that
  on a real device.
- Top-level numbers and booleans of the payload arrive as strings.
  `aps.content-available` is an integer. The content of a field that holds JSON
  as text does not change.
- The bridge is independent of the offline mode: pushes also arrive while the
  Simulator is simulated offline.
- It reads the log of the Simulator's push service, and turns on long log
  messages for that service. Apple can change that log in a new iOS version. The
  bridge then reports `unreadable`, or nothing at all.
- The first launch on a Simulator restarts its push service once, for that setting.
- One bridge for each Simulator, so that no push is delivered twice. A second CLI
  bridge for the same Simulator ends with an error.

## CLI

```bash
cd Host
swift build
.build/debug/simnap devices
.build/debug/simnap offline --device <UDID> --error timedOut
.build/debug/simnap online  --device <UDID>
.build/debug/simnap status  --device <UDID> --json
```

`offline`/`online`/`status` all require an explicit `--device` UDID — SimNap
never guesses "the first booted Simulator." State is per-Simulator: two
booted Simulators can hold different states at once, and every cooperating
app inside one Simulator shares that Simulator's state.

`simnap --version` reports the version, and it appears in
`--help`. It is the same value the menu bar shows, read from one constant in
`Host/Sources/SimulatorNetworkHostCore/SimNapVersion.swift` that the build
script also reads — so the bundle, the CLI and the menu cannot drift apart.

`offline` and `online` report the record they wrote, captured inside the
writer lock, rather than re-reading afterwards — a re-read can return another
command's write. Their `--json` output carries a `changed` field, false when
the requested state was already applied and nothing was written.

## Menu bar app

Run it from a checkout:

```bash
cd Host
swift run simulator-network-menubar
```

Or install it as a normal macOS application:

```bash
./Scripts/build-app.sh --install
```

That assembles `SimNap.app` (a `LSUIElement` accessory — status bar only, no
Dock icon), ad-hoc signs it, validates the bundle, and copies it to
`/Applications`, after which it launches from Spotlight like any other app.
Its icon is `Resources/AppIcon.icns`, committed rather than generated at build
time; regenerate it with `swift Scripts/make-icon.swift`.
Without `--install` it only builds into `Release/` (git-ignored). The CLI is bundled
inside at `Contents/MacOS/simnap-cli` and symlinked onto the first writable
directory already on your `PATH`, so `simnap` just works afterwards with no
sudo and no shell configuration to edit.

The bundled file is not called `simnap`: macOS filesystems are
case-insensitive by default, so it would be the same file as the `SimNap` app
executable beside it. The command name comes from the symlink.

The installer will not replace a `simnap` it did not create. An absent path,
or a symlink already pointing into a SimNap bundle, is written; anything else
is left alone and reported, with `--cli-dir <dir>` to pick somewhere else.

A checkout run and an installed copy exclude each other — the instance lock
lives under `~/Library/Caches`, not in `TMPDIR`, which is launch-context
dependent.

Convenience UI over the same `SimulatorNetworkHostCore` the CLI uses — lists
booted Simulators, lets you toggle each online/offline, and copies the
equivalent CLI command. It also has the [Silent Push Bridge](#silent-push-bridge) and the
APNs status. Not required for anything; the CLI and the package
are fully functional without it.

The menu header shows the running version, so which build is installed is
answered by opening it; "About SimNap" repeats it with a little more context.

Opening the menu triggers the refresh, so there is no progress line for it and
the device toggles stay usable while it runs — a read in flight is no reason to
grey them out. Only a mutation disables them. A toggle made while a read is in
flight discards that read rather than letting a pre-mutation snapshot land on
top of it.

There is no manual "Refresh" item: the menu refreshes when you open it, and
a timer keeps the status-bar icon current while it is closed. Only one
instance runs at a time — a second launch exits with a message rather than
adding a second, indistinguishable status item.

The status-bar icon is an SF Symbol with one glyph per aggregate state:
`network` when every booted Simulator is online, `network.slash` when at
least one is simulated offline, and `questionmark.circle` while the status is
unknown. The `wifi` family is deliberately avoided — the system's own network
indicator uses it, and sharing the shape made SimNap read as a second system
indicator. Tinting cannot separate them, since a template image is recoloured
by the menu bar by definition.

An unknown status is never shown as a confident "all online" — that includes
the second or two after every launch, before the first snapshot returns. The
tooltip spells the state out.

## Demo app

`Demo/SimNapDemo.xcodeproj` is a one-screen iOS app: a live state badge, a
quick request button, and a 6-second delayed request button for comparing a
request admitted online with new requests started after an offline transition.
It references `SimulatorNetworkCore` as a local
Swift package (`../`).

```bash
xcodebuild -project Demo/SimNapDemo.xcodeproj -scheme SimNapDemo \
  -destination 'platform=iOS Simulator,id=<UDID>' build
```

## Verification

```bash
./Scripts/verify.sh
```

Builds the root package, the Host package, and the demo app for real, then
drives real `simctl`/CLI processes against a real booted Simulator — no
mocks. It boots a second, disposable Simulator for the isolation check and
deletes it afterward. Requires exactly one Simulator already booted and `jq`
installed.

Covers:

- CLI behavior, generation ordering, idempotent re-application, corrupt-record
  repair, and a running app accepting a new record epoch.
- The cold-launch guarantee and both simulated error modes.
- Reachability mirroring the live gate, delivery to already-running observers,
  opt-in probing, probe shutdown while offline, and recovery when probing is
  disabled again.
- `stop()` leaving pass-through, and an explicit `start()` re-applying the
  persisted record.
- Header, redirect, and **POST body** round-trips while online, asserting the
  server echoes the body back. A request that lost its body still returns HTTP
  200, so a status code alone would prove nothing about online traffic being
  untouched.
- The documented boundary — already-running requests, unintegrated
  `URLSession`, and raw `Network.framework` traffic staying unaffected.
- Per-Simulator isolation.
- The per-Simulator writer lock under a concurrent command burst. Each
  command reports the record it wrote inside the lock, so the assertions are
  exact: every writing command owns a distinct generation, and the record
  advances by exactly one per writing command. Verified to fail with the lock
  disabled, where eight commands lost seven updates.
- A headless menu self-check (`simulator-network-menubar --self-check`)
  asserting every actionable menu item has a target that responds to its
  action, that submenu parents are left to AppKit, that automatic enabling
  stays off, and that repopulating the menu in place is idempotent. A menu is
  otherwise only exercised by clicking it, so a mis-targeted item raises
  `unrecognized selector` in the user's face and nothing catches it. The same
  check covers the status icon: every symbol resolves (an unresolved one
  renders an empty, invisible status item), no two states share a symbol, and
  the state mapping is asserted case by case.
- The menu bar single-instance lock: a second launch is refused, the
  self-check still runs alongside a live instance, and the lock is released
  when the app exits.
- The application bundle: `Info.plist` keys including `LSUIElement`,
  `CFBundleExecutable` naming a file that exists, the ad-hoc signature, and
  both bundled binaries running under an empty environment the way launchd
  starts a Finder-launched app. Plus that the lock directory is outside
  `TMPDIR`, so every launch context shares one lock.

The demo app's `ScenarioRunner` (`Demo/SimNapDemo/ScenarioRunner.swift`) is
what makes this possible headlessly: set `SIMNAP_SCENARIO` in its
environment and a fresh process run of the app executes that scenario,
prints one `SIMNAP_RESULT {...}` JSON line, and exits — no UI automation or
tap coordinates involved.

## How it works

- A silent push is one file in the app's own container. The folder it is in is
  its state, `inbox`, `started`, then `completed`, and it only moves forward. The
  app moves it to `started` before it calls the delegate, so a crash can never
  cause a second delivery. The Darwin notification only wakes the app.
- Persisted state lives in one JSON record under a package-owned key in the
  target Simulator's global defaults domain, written via
  `simctl spawn <udid> defaults write NSGlobalDomain ...`. This is
  Simulator-only host-tooling plumbing — not a production storage contract.
- A Darwin notification (posted via `simctl notify_post <udid> <name>`, not
  `simctl spawn ... notifyutil` — the latter silently fails to reach the
  Simulator's notifyd on some Xcode/macOS combinations) wakes up already
  running cooperating processes to re-read that record. The notification
  carries no state itself; a missed, duplicated, or reordered one is
  harmless because every reconciliation re-reads the persisted record and a
  monotonic generation number rejects stale reads within one record epoch.
  Recreating or repairing the record assigns a new epoch, so a running app
  accepts its generation even when numbering starts again at one.
- While online, the custom `URLProtocol` declines every request and the
  original URL loading system remains fully responsible for it. While
  offline, the protocol claims new HTTP/HTTPS requests and immediately fails
  them with the configured `URLError`; requests admitted earlier keep running.

## License

SimNap is available under the [MIT License](LICENSE.md).

Copyright © 2026 Alex Vaiman.
