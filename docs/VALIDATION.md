# Validation

Protocol and session tests cover simulated device responses. Application checks cover presentation, preference migration and signed update delivery. See [Actions](https://github.com/abaichuan1017/HeyBuds/actions) for build status.

On Apple Silicon runners with macOS 15.8.2, 26.7.2 and 27.0.1, the same simulated Bluetooth connection reproduced a missed alert in 0.6.5 when the default audio output changed before the paired-device flag. The fix recognized the connection immediately and announced it once. With an offscreen menu bar anchor, the 0.6.5 notification window opened above the display on all three systems. The fixed window appeared fully inside the visible display. [Cross-version runtime comparison](https://github.com/abaichuan1017/HeyBuds/actions/runs/46810020213)

Simulated discovery covers sleep and wake, and the case where Core Audio selects a Bluetooth output before IOBluetooth reports the connection. AppKit tests check pop-up placement with an offscreen menu bar item, queued dismissals and interruptions during a fade. Simulated controls cover duplicate clicks, rejected changes, stale battery readings and custom EQ slot identity. Appearance tests cover light and dark controls with opaque and material surfaces. Hardware coverage for individual models is documented below.

Enco Air5 Pro has historical read/write observations. X4 coverage uses public EncoDeck frames and simulated sessions; HeyBuds/macOS hardware acceptance is still pending. Catalog entries do not guarantee hardware compatibility.

Sony WF-1000XM5, WH-1000XM5 and WH-CH720N coverage uses framing/parser fixtures and simulated MDR V2 sessions. Hardware acceptance for each model remains pending.

Build and release instructions are in [RELEASING.md](RELEASING.md). Model and feature limits are in [COMPATIBILITY.md](COMPATIBILITY.md).

The 0.5 expansion adds model-specific parser and simulated-session coverage for Samsung, Google Maestro, Bose BMAP, Nothing/CMF and Sony MDR V1/V2 profiles. Cases include invalid/truncated fields, checksum failures, fresh readback, delayed write completion, cancellation and stale-session events. BLE tests cover segmentation, write readiness, timeout, cancellation and disconnects using simulated inputs.

All 16 newly listed models still need hardware acceptance: proprietary service discovery, model/firmware identity, actual battery/charging reports, each exposed setting and phone synchronization, plus disconnect/reconnect and sleep/wake behavior. Bose Ultra Earbuds 2 left/right component mapping remains unresolved. Local simulation is not a hardware compatibility claim.

The subsequent [39-model desktop-controller expansion](DESKTOP_EXPANSION.md) adds protocol vectors and simulated sessions for Soundcore, Sennheiser, JBL, HONOR routing and the additional Sony, Samsung, QC35 and Nothing profiles. Coverage includes model-specific battery layouts, Soundcore's upstream EQ packet, M5/C700N firmware restrictions, Sony adaptive-field preservation, original Galaxy Buds framing, QC35's absence of transparency, and read-only Nothing product-ID verification before opening the control service. M4 peer operations check fresh capacity, target identity and continued connectivity of the current host.

These checks do not discover, connect to or control physical Bluetooth devices. All 39 profiles need model/firmware-specific hardware acceptance. In particular, newer Samsung shared status fields, Nothing product variants/checksum conventions, JBL transport behavior and phone synchronization remain unverified on HeyBuds.

The [explicit Xiaomi profiles](XIAOMI_SUPPORT.md) add published Mac frame vectors, independent authentication vectors, strict/fragmented frame parsing, mutual-authentication completion and model-bound simulated sessions. Cases cover identity mismatch, missing or malformed fresh readback, non-ANC capability gates, opposite-ear/unknown-gesture preservation, custom-EQ selection and bounds, spatial preference preservation, worn-ear find rejection and stale callbacks. System-only profiles use synthetic connected-device reports and never send private control frames. These are software checks; all newly listed Xiaomi models still require HeyBuds/macOS hardware acceptance.
