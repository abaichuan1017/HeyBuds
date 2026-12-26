<p align="center"><img src="Speaker/images/HeySpeaker.png" alt="HeySpeaker" width="112"></p>
<h1 align="center">HeySpeaker</h1>
<p align="center">Choose a Mac output, adjust volume and control speaker inputs and lighting from the menu bar.</p>
<p align="center"><strong><a href="https://github.com/abaichuan1017/HeyBuds/releases/download/heyspeaker-v0.1-beta.1/HeySpeaker-arm64.dmg">Download HeySpeaker 0.1 Beta 1</a></strong> · Apple silicon · macOS 26 or later</p>
<p align="center"><a href="README.md">简体中文</a> · <a href="https://github.com/abaichuan1017/HeyBuds/releases/tag/heyspeaker-v0.1-beta.1">Release notes</a> · <a href="https://github.com/abaichuan1017/HeyBuds/tree/main">HeyBuds for earbuds</a></p>

<p align="center">
<img src="Speaker/images/en-home.png" width="340" alt="Mac audio outputs and speaker controls">
<img src="Speaker/images/en-alerts.png" width="340" alt="Speaker icons, connection and volume alerts">
</p>

## Getting started

Open the DMG, drag **HeySpeaker** into Applications and launch it. Click the speaker icon in the menu bar. It can run alongside HeyBuds with separate preferences. This beta is ad hoc signed and has no Apple notarization, so macOS may block the first launch. [Apple guidance](https://support.apple.com/en-us/102445)

- **Mac audio output** lists available system outputs. Connect the speaker in macOS, then click its name to make it the default output. Volume and mute depend on the audio driver. Use the physical controls on fixed-level outputs.
- Connection and volume alerts apply to speakers identified by macOS and other outputs you pin. Use the top-right menu to turn either type of alert off.
- **Speaker controls** changes the speaker’s own input. Choose a model, click **Find speaker**, allow Bluetooth access and select the device. Control requires Bluetooth Low Energy even during USB or AUX playback. Switching may interrupt playback. Keep the panel open until the readback arrives.

## Experimental hardware controls

| Model | Inputs | Lighting |
|---|---|---|
| [EDIFIER M60](Speaker/EDIFIER.md) | Bluetooth, USB, AUX | Smart backlight timer and sensitivity, no RGB |
| [EDIFIER M90](Speaker/EDIFIER.md) | Bluetooth, USB, HDMI, optical, AUX | Unavailable |
| [Klipsch ProMedia Lumina 2.1](Speaker/LUMINA.md) | Bluetooth, analog, PC (USB-C), USB | Static, breathe, rainbow, aurora, music and off. Six colors for static and breathe. |

<p align="center">
<img src="Speaker/images/en-edifier.png" width="340" alt="M60 backlight controls">
<img src="Speaker/images/en-lumina-dark.png" width="340" alt="Lumina lighting and color">
</p>

Images use simulated devices. These independent implementations use published community observations. They have been tested with simulated replies only. EDIFIER input changes are queried again after about three seconds. Lumina requires model 1073451 and firmware 1.0.1. Close its phone app first. Readback may lag, so check the speaker itself.

Scans are brief and start on request. Leaving the controls ends the Bluetooth control session. Music effects run on the speaker. HeySpeaker does not capture the screen, analyze audio, upload data or use the HeyBuds update feed.

## Development and feedback

[Build and test](Speaker/README.md) · [Report an issue](https://github.com/abaichuan1017/HeyBuds/issues)

Licensed under [GPL-3.0-or-later](LICENSE). Thanks to [kralonur](Speaker/EDIFIER.md) and [idlivada](Speaker/LUMINA.md) for their protocol observations. [HeyBuds acknowledgements](THIRD_PARTY_NOTICES.md)

HeySpeaker and HeyBuds are independent community projects, unaffiliated with the listed brands.
