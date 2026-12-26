# EDIFIER M60 / M90

Choose **Find speaker** and select the nearby device. Discovery lasts up to ten seconds and starts only on request. The M60 can be hard to find when idle. Try again while Bluetooth audio is playing. If several speakers share the same Bluetooth name, isolate the intended speaker before changing settings.

| Model | Speaker inputs | Smart backlight |
|---|---|---|
| M60 | Bluetooth, USB, AUX | 5, 10, 20 seconds or always on. High, normal or low sensitivity. |
| M90 | Bluetooth, USB, HDMI, optical, AUX | Unavailable |

These controls change the speaker itself. Choosing another input can interrupt playback. The Mac output menu is independent. Keep the control panel open for the confirmation. Refresh after changes made with another controller. Leaving the panel ends BLE control.

## Verification and references

Discovery names and advertisements only suggest candidates. After selection, HeySpeaker requires one recognized GATT service, the corresponding notification and write characteristics and a matching source group in a valid state reply. M60 backlight changes additionally require a valid timer and sensitivity reading. The app sends a new query after each change, waiting about three seconds for input switching. Setter acknowledgements are ignored. Readback only confirms the reported setting. It cannot verify audio playback or the visible effect.

Independent implementation informed by kralonur’s community protocol notes for [M60 firmware 2.4.1](https://github.com/kralonur/edifier-speakers-ble/blob/985ca8f50a4898af32a2769cb4b0fb1bd8962aa5/docs/edifier-m60-ble.md) and [M90 firmware 2.5.1](https://github.com/kralonur/edifier-speakers-ble/blob/985ca8f50a4898af32a2769cb4b0fb1bd8962aa5/docs/edifier-m90-ble.md). HeySpeaker validation uses simulated frames. Hardware compatibility on macOS remains unverified.
