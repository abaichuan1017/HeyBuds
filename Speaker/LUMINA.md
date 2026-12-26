# Klipsch ProMedia Lumina 2.1

HeySpeaker implements the following controls independently using CoreBluetooth. The reference is [idlivada's public protocol observations](https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/PROTOCOL.md). This integration has been tested with simulated replies only.

## Connecting

Quit the phone controller before selecting **Find speaker**. The speaker can accept one control connection at a time. An explicit nine-second search uses the [advertised service FFC0](https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/LUMINA_SPEAKER_APP.md) and a local name containing “Lumina” to build a list. Selecting an entry connects and checks the [Device Information service, vendor services and initial values](https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/probe-dumps/00-baseline.txt). The current profile requires manufacturer Klipsch Group, Inc., model 1073451 and firmware 1.0.1. Leaving the page ends the control session.

## Controls

- [Speaker input](https://github.com/idlivada/klipsch-promedia-lumina-mac-app/blob/b15d003877f17ac95da83cc3b9040ddd03499b96/probe-dumps/08-input-select.txt) uses FD2 under FD1. The values 0–3 correspond to Bluetooth, analog, PC over USB-C, and USB. This control does not set the Mac’s default output. Switching inputs may interrupt audio.
- Lighting uses FF2 under FE1. Values 1–6 select rainbow, breathing, static, aurora, music and off. Static and breathing support six colors via FF3. Aurora and music each use a preset pair. Music runs on the speaker itself. There is no screen or audio sampling.
- After writes, the panel reads the controls again. Firmware can cache old values for minutes. Verify the result on the speaker and use **Refresh** later if necessary.
