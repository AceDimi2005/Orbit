# Third-party notices

## Electricity price data (orbit_energy.py)

The household electricity prices that Orbit uses to estimate what the PC's electricity costs come
from these public sources. Orbit stores one price per country (national currency, all taxes
included) and may download a newer copy of the Eurostat table; nothing about the user is sent.

- **Eurostat**, dataset `nrg_pc_204` "Electricity prices for household consumers - bi-annual data",
  https://ec.europa.eu/eurostat/databrowser/view/nrg_pc_204/default/table. Source: Eurostat.
  Reused under the Commission's reuse policy (Decision 2011/833/EU) and CC BY 4.0. Changes: Orbit
  keeps only the all-taxes price per kWh for each country (the all-consumption-bands average, else
  the 2,500-4,999 kWh band) from the newest period, maps Eurostat geo codes to ISO codes (EL to GR)
  and labels each value with its period.
- **U.S. Energy Information Administration**, Electric Power Monthly, average residential price
  2025 (public domain). Source: U.S. Energy Information Administration (October 2026).
- **Ofgem**, energy price cap unit rates for 1 October to 31 December 2026 (Great Britain average,
  Direct Debit). Contains public sector information licensed under the Open Government Licence v3.0.
- **ElCom** (Swiss Federal Electricity Commission), median household tariff 2026.

## EarTrumpet audio policy interface definitions

Orbit's independently written Python audio policy adapter references the factual
GUIDs and interface layout from the original EarTrumpet project:
https://github.com/File-New-Project/EarTrumpet

Original source paths:

- `EarTrumpet/Interop/MMDeviceAPI/IAudioPolicyConfigFactoryVariantFor21H2.cs`
- `EarTrumpet/Interop/MMDeviceAPI/IAudioPolicyConfigFactoryVariantForDownlevel.cs`
- `EarTrumpet/DataModel/WindowsAudio/Internal/AudioPolicyConfigService.cs`

The original project's license is reproduced below in full. It includes explicit
excluded entities in addition to the MIT terms.

The following legal persons or entities (collectively, the "Excluded Entities") are
expressly excluded from the licensing terms set forth below and, as such, do not
have the right to reproduce, distribute, or create derivative works from the
software or associated documentation files:

    Yellow Elephant Productions
    Tidal Media Inc.
    Articent Group LLC

The Excluded Entities may not exercise any of the rights granted to other users
under these licensing terms.

---

The MIT License (MIT)

Copyright (c) 2015

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Softcam (iPhone webcam)

`webcam/softcam64.dll` and `webcam/softcam32.dll` are unmodified builds of Softcam, a DirectShow
virtual camera by tshino: https://github.com/tshino/softcam (tag v1.8.1, commit
afb424c2415b04da627fa1a7b4706575c2ba3010), built by this repository's
`.github/workflows/softcam.yml`. Orbit PC Companion copies them to
`%ProgramFiles%\Orbit\Webcam\` and registers them when you set up the iPhone webcam (and
unregisters and deletes them when you remove it). The license also ships as
`webcam/LICENSE-softcam.txt`.

MIT License

Copyright (c) 2020 tshino

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## DirectShow BaseClasses (inside the Softcam DLLs)

The Softcam DLLs statically link Microsoft's DirectShow BaseClasses, which Softcam vendors in
`src/baseclasses`. They come from Microsoft's Windows-classic-samples repository
(`Samples/Win7Samples/multimedia/directshow/baseclasses`,
https://github.com/microsoft/Windows-classic-samples). The license also ships as
`webcam/LICENSE-BaseClasses.txt`.

The MIT License (MIT)

Copyright (c) Microsoft Corporation

Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
 all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 THE SOFTWARE.

## Virtual Display Driver and OBS Studio (external PC software)

- **Virtual Display Driver (VDD)** by MikeTheTech and VirtualDrivers (MIT,
  https://github.com/VirtualDrivers/Virtual-Display-Driver) can be installed separately on the PC
  with `winget install -e --id VirtualDrivers.Virtual-Display-Driver` for Fill Screen and Second
  Screen streaming (`orbit_stream_display.py`). It is not bundled with Orbit.
- **OBS Studio** by the OBS Project (GPLv2+, https://obsproject.com) runs separately on the PC;
  `orbit_deck.py` communicates with its built-in `obs-websocket` server over localhost.
- **pycaw** by Andre Miras and contributors (MIT, https://github.com/AndreMiras/pycaw) is installed
  via `pip` (`requirements.txt`) and used by `orbit_desktop.py` for per-session audio volume/mute
  and for switching Windows' default output and input audio devices.

## DualSense on the PC (orbit_virtual_dualsense.py, orbit_dualsense.py)

The USB/IP server, the endpoint handling and the descriptors of Orbit's software DualSense are
adapted from "Bluetooth DualSense as wired USB" by arpan2711:
https://github.com/arpan2711/dualsense-bluetooth-as-usb

MIT License

Copyright (c) 2026 arpan2711

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

**usbip-win2** by Vadym Hrynchyshyn (BSD-2-Clause, https://github.com/vadimgrn/usbip-win2) is the
Windows driver that plugs it in. It is not bundled with Orbit: when the user asks for it,
`orbit_dualsense.py` downloads version 0.9.8.1 from its GitHub releases, checks its SHA-256 and runs
its own installer. The driver's licence comes with that installer.

DualSense is a trademark of Sony Interactive Entertainment. Orbit is not affiliated with or endorsed by Sony.
