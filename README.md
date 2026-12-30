# RoastWeave — Home Roasting

<img src="Screenshots/roastweave-brand.png" width="300" alt="RoastWeave home roasting logo, an angled interwoven coffee bean with amber center curves">

An independent native SwiftUI iPhone companion for IKAWA Home coffee roasters (formerly IKAWA Home Companion). An experimental community preview of a local-first, read-only workflow. It is not affiliated with, endorsed by, or supported by IKAWA.

**Prototype identity:** RoastWeave and its logo are a working name and visual identity for this early community prototype, not a final branding decision. Suggestions and collaborative discussion from fellow home roasters are welcome, including ideas for changing the name or logo. The public repository URL and current Build 17 source remain unchanged; older screenshots and source still display the original prototype name.

## What's in this preview

- Direct Bluetooth discovery, read-only machine information and loaded-recipe inspection.
- Live measured inlet-air temperature and reported target curves, fan RPM, and inlet-air rate of rise when supported by received samples. Expanded graph, manual roast-event markers, foreground screen-awake option, local checkpoint and CSV export.
- Fahrenheit or Celsius display; original Celsius data remains unchanged in CSV exports.
- Offline recipe catalog, legacy Home share-link import, editable local temperature drafts (six documented Home editor temperature points), visual profile comparisons, manual tasting notes and JSON backup/import.
- No account or cloud service; monitoring and library data remain on your device unless you export them yourself.

All included recipe examples and test telemetry are synthetic, display-only examples, not machine-ready recipes. Missing data and interruptions are not fabricated. Inlet air is not direct bean temperature. The latest monitored session can be exported before a new one; a persistent multi-roast telemetry archive and comparison are under development.

## Screenshots

Actual iPhone simulator screenshots, using synthetic sample data (not live device readings).

| Roast dashboard | Expanded graph | Offline point editor |
| --- | --- | --- |
| <img src="Screenshots/roast-dashboard-synthetic.png" width="240" alt="Synthetic roast dashboard"> | <img src="Screenshots/expanded-roast-graph-synthetic.png" width="240" alt="Expanded synthetic inlet and target curve"> | <img src="Screenshots/temperature-draft.png" width="240" alt="Offline temperature draft"> |

### Light and dark appearance

| Latte & Cocoa (light) | Charcoal & Amber (dark) |
| --- | --- |
| <img src="Screenshots/library-light.png" width="280" alt="Native profile library in light mode"> | <img src="Screenshots/library-dark.png" width="280" alt="Native profile library in dark mode"> |

Light, Dark, and System appearance are selectable from the settings menu.

### Point Editor Dashboard — Build 20 preview

The updated dashboard keeps the continuously changing planned temperature and raw fan readouts fixed above their respective graphs, clear of the curves. A single slider below both graphs moves the synchronized vertical cursor while displaying elapsed time. The screenshot uses a fictional demonstration recipe, not a real roast or recommended settings. This privately tested Build 20 interface is not yet included in the current public Build 17 source release.

<img src="Screenshots/build20-point-editor-dashboard-synthetic.png" width="360" alt="Build 20 Point Editor Dashboard with fixed temperature and fan readouts, synchronized graph cursor and a single slider beneath both graphs">

## Hardware and safety

This app cannot start, stop or modify a roast, send a recipe, adjust heat/fan, or change firmware. It only sends a narrow allowlist of read-only query messages. The read-only monitor was tested in a supervised roast on one IKAWA Home 100g v4 unit; 50g compatibility and other hardware/firmware variants have not been verified. No IKAWA Pro compatibility claim. Use the official roaster operating instructions, a verified recipe and appropriate batch. Remain with your roaster. Physical controls remain the only means of starting or stopping roasting. Do not intentionally interrupt a hot roast. Bluetooth background polling on iOS is best effort, not a guaranteed live connection. Review the latest status and export data before replacing the checkpoint.

## Build and run

This repository contains **source code**, not a signed IPA or an App Store/TestFlight download. You need a Mac with Xcode and the iOS SDK (deployment target iOS 17 or later). Open `IkawamodCompanion.xcodeproj`, select the shared `IkawamodCompanion` scheme, select an iPhone simulator and Run. Simulator examples and UI tests do not connect to hardware.

For a personal physical-device build, set your own Apple development team and unique bundle identifier in Signing & Capabilities, connect your iPhone, and follow Xcode's standard device signing rules. Do not install a build signed by another developer. No signing credentials or provisioning profile are included.

## Offline tests

From the repo root on macOS:

```sh
swiftc IKAWAProtocol.swift Tests/ExpectedVectors.swift Tests/ProtocolTests.swift -o /tmp/ikawa-protocol-tests && /tmp/ikawa-protocol-tests
swiftc -DDEBUG IKAWAProtocol.swift IKAWABluetooth.swift Tests/RecoveryTests.swift -o /tmp/ikawa-recovery-tests && /tmp/ikawa-recovery-tests
swiftc -DDEBUG IKAWAProtocol.swift IKAWABluetooth.swift Tests/RoastMonitorTests.swift -o /tmp/ikawa-monitor-tests && /tmp/ikawa-monitor-tests
swiftc IKAWAProtocol.swift OfflineLibrary.swift Tests/OfflineLibraryTests.swift -o /tmp/ikawa-library-tests && /tmp/ikawa-library-tests
swiftc ProfileDraft.swift Tests/ProfileDraftTests.swift -o /tmp/ikawa-draft-tests && /tmp/ikawa-draft-tests
python3 Tests/AppearanceContrast.py
```

Verification: all six offline commands above passed (372 protocol, 12 recovery, 104 monitor, 22 draft, 128 semantic color contrast pairs and the offline library suite). The initial sanitized snapshot passed all seven simulator UI tests. A later text-only correction clarifies that all catalog examples are illustrative; both affected catalog and appearance UI tests passed again.

Use the shared scheme on a simulator for UI tests. Test mode is explicitly marked synthetic and does not create a Bluetooth central. Never intentionally run UI tests against a roasting physical device.

## Community and acknowledgments

The design was inspired by [Taylor Chapman's Ikawamod](https://github.com/heytchap/ikawamod-app) (MIT). The independent Swift implementation was informed by [Tyler Gunderson's FreeKAWA](https://github.com/tylergunderson/freekawa-web) (MIT) and [libikawa](https://github.com/nkraetzschmar/libikawa) (Apache-2.0) protocol research. No upstream source file is bundled, and no code is taken from the separate 55hikky55 Windows GUI. These are independent community projects; this preview is not official IKAWA software. Thanks to the community for sharing its work.

See [community references and upstream licenses](THIRD_PARTY_REFERENCES.md). This project is available under the [MIT license](LICENSE).

Constructive reports on model, firmware and expected vs actual behavior are welcome. Redact device identifiers, profiles and personal data before sharing diagnostic information. Never post private keys or signing assets.
