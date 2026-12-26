# Validation

For [1.4](DEVICES_1_4.md), simulated sessions cover product and service collisions, malformed and delayed replies, write completion, partial controls and read-only variants. Helper tests cover control handoff, interruption during a change, resuming with saved controls, conflicting identities, missing battery readings and recovery after a storage failure. Test both normal and interrupted setup on each target headset, including reconnection after quitting Helper and changing firmware.

Protocol and session tests cover simulated device responses. Application checks cover presentation, preference migration and signed update delivery. See [Actions](https://github.com/abaichuan1017/HeyBuds/actions) for build status.

On Apple Silicon runners with macOS 15.8.2, 26.7.2 and 27.0.1, the same simulated Bluetooth connection reproduced a missed alert in 0.6.5 when the default audio output changed before the paired-device flag. The fix recognized the connection immediately and announced it once. With an offscreen menu bar anchor, the 0.6.5 notification window opened above the display on all three systems. The fixed window appeared fully inside the visible display. [Cross-version runtime comparison](https://github.com/abaichuan1017/HeyBuds/actions/runs/46810020213)

The panel test places a native popover at the desktop origin, both during setup and after the first layout. It checks that the same window moves back under the menu item and stays closed after cancellation. Packaged app checks alternate cold launches and reopening from background mode before opening Helper alongside HeyBuds.

Simulated discovery covers sleep and wake, and the case where Core Audio selects a Bluetooth output before IOBluetooth reports the connection. AppKit tests check pop-up placement with an offscreen menu bar item, queued dismissals and interruptions during a fade. Simulated controls cover duplicate clicks, rejected changes, stale battery readings and custom EQ slot identity. Appearance tests cover light and dark controls with opaque and material surfaces. Hardware coverage for individual models is documented below.

Enco Air5 Pro has historical read/write observations. X4 coverage uses public EncoDeck frames and simulated sessions; HeyBuds/macOS hardware acceptance is still pending. Catalog entries do not guarantee hardware compatibility.

Sony WF-1000XM5, WH-1000XM5 and WH-CH720N coverage uses framing/parser fixtures and simulated MDR V2 sessions. Hardware acceptance for each model remains pending.

Build and release instructions are in [RELEASING.md](RELEASING.md). Model and feature limits are in [COMPATIBILITY.md](COMPATIBILITY.md).

The 0.5 expansion adds model-specific parser and simulated-session coverage for Samsung, Google Maestro, Bose BMAP, Nothing/CMF and Sony MDR V1/V2 profiles. Cases include invalid/truncated fields, checksum failures, fresh readback, delayed write completion, cancellation and stale-session events. BLE tests cover segmentation, write readiness, timeout, cancellation and disconnects using simulated inputs.

All 16 newly listed models still need hardware acceptance: proprietary service discovery, model/firmware identity, actual battery/charging reports, each exposed setting and phone synchronization, plus disconnect/reconnect and sleep/wake behavior. Bose Ultra Earbuds 2 left/right component mapping remains unresolved. Local simulation is not a hardware compatibility claim.

The subsequent [39-model desktop-controller expansion](DESKTOP_EXPANSION.md) adds protocol vectors and simulated sessions for Soundcore, Sennheiser, JBL, HONOR routing and the additional Sony, Samsung, QC35 and Nothing profiles. Coverage includes model-specific battery layouts, Soundcore's upstream EQ packet, M5/C700N firmware restrictions, Sony adaptive-field preservation, original Galaxy Buds framing, QC35's absence of transparency, and read-only Nothing product-ID verification before opening the control service. M4 peer operations check fresh capacity, target identity and continued connectivity of the current host.

These checks do not discover, connect to or control physical Bluetooth devices. All 39 profiles need model/firmware-specific hardware acceptance. In particular, newer Samsung shared status fields, Nothing product variants/checksum conventions, JBL transport behavior and phone synchronization remain unverified on HeyBuds.

The [17 Xiaomi / Redmi profiles](XIAOMI_SUPPORT.md) use public frame and authentication vectors, simulated sessions and synthetic macOS battery reports. Tests cover identity mismatches, malformed responses, capability checks, fresh readback, gesture preservation, EQ bounds, spatial preferences, worn-ear find rejection and stale callbacks. Xiaomi Buds 4 Pro simulations also cover the battery mask, two-byte noise settings, whole-table gesture updates and auto-answer, spatial audio and find readback.

In [PR #5](https://github.com/abaichuan1017/HeyBuds/pull/5), shlllshlll reports testing Xiaomi Buds 4 Pro on macOS 27.0 (26A428) with firmware 2.5.7.4 on 2026-10-31. The contributor read battery, charging and wear/in-case status and tested noise modes and levels, six EQ presets, dual connection, auto-answer, find, gestures and spatial audio. Wear/in-case status is read-only. The report contains no product ID. The global variant, other firmware, post-review changes and remaining Xiaomi / Redmi models still require hardware testing.
