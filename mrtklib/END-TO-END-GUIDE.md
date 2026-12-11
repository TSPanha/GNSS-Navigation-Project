# GNSS End-to-End Guide — From Git Repo to Finished Data

**Hardware:** ZED-F9P + XIAO ESP32S3

**Computer:** Windows 11 + WSL Ubuntu-24.04 + Docker

**Connections:** Wi-Fi TCP or USB — use one receiver input at a time

**Data folder:** `/GNSSSYSUdata`

**MRTKLIB:** [http://localhost:8080](http://localhost:8080)

This guide covers the complete workflow: repository setup, hybrid firmware, Wi-Fi/USB connection, recording, stopping, automatic conversion, results, RTK concepts, and troubleshooting.



***

# PART A — Understand the system

## A1. Current working data path



```
ZED-F9P UART1, 115200 baud
        │ NMEA + UBX data
        ▼
XIAO ESP32S3 hybrid bridge
        │
        ├── Wi-Fi TCP Server :9000 ───────────────┐
        │                                          │
        └── USB CDC, normally COM4 / ttyACM0 ──────┤
                                                   ▼
                                   MRTKLIB in Docker, port 8080
                                                   │
                                     mrtk relay: one input, two outputs
                                                   │
                     ┌─────────────────────────────┴──────────────────────┐
                     ▼                                                    ▼
       File /workspace/official/rtlog/...                              TCP Server :9001
       = raw recording                                        = optional Monitor view
                     │
                     ▼
       Automatic watcher detects that the .ubx stopped growing
                     │
                     ▼
       RINEX .obs + .nav, solution .pos, and Excel-ready .csv
```

**Important:** MRTKLIB's `/workspace` is the container name for the real Ubuntu folder `/GNSSSYSUdata`.



```
/workspace  →  /GNSSSYSUdata
```

In Windows, open the same data through:



```
\\wsl$\Ubuntu-24.04\GNSSSYSUdata
```

## A2. Verified machine facts



| Item                   | Value                                            |
| ---------------------- | ------------------------------------------------ |
| Receiver               | u-blox ZED-F9P, UART1                            |
| Receiver baud          | **115200**                                       |
| XIAO firmware          | Hybrid USB + Wi-Fi, auto-baud, bidirectional TCP |
| XIAO USB identity      | VID:PID `303a:1001`                              |
| Historical USB names   | Windows `COM4`, Ubuntu `/dev/ttyACM0`            |
| usbipd bus             | `1-4`                                            |
| Wi-Fi hostname         | `xiao-f9p.local`                                 |
| Wi-Fi TCP port         | **9000**                                         |
| Tested hotspot address | `192.168.137.116:9000` — may change later        |
| MRTKLIB repository     | `/home/ponareaysr/mrtklib-docker-ui`             |
| Docker image           | `hatognss/mrtklib-docker-ui:0.4.9-alpha`         |
| Data storage           | `/GNSSSYSUdata`                                  |
| Automatic converter    | `/home/ponareaysr/auto_convert_gnss.sh`          |

Wi-Fi streaming was verified with **46,166 bytes in 10 seconds**, including NMEA and UBX data. The tested `192.168.137.x` network is the Windows private hotspot network. School WPA2-Enterprise support exists in the firmware, but the school connection has not been verified end to end.

## A3. Four ways to run MRTKLIB

### Mode 1 — Wi-Fi receiver, recommended for normal use

The XIAO can be powered by USB, a charger, or a power bank. No USB data cable is required between the XIAO and computer.

Start normal Docker mode:



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose up -d --no-build
```

Use MRTKLIB input **TCP Client&#x20;**`<XIAO_IP>:9000`.

### Mode 2 — No XIAO connected

Use the same normal Docker command. The web UI still opens for:



* Post-processing old recordings

* File inputs

* Network/NTRIP inputs

* Viewing previous results

There is no live F9P data unless another receiver or network stream is provided.

### Mode 3 — XIAO direct Ubuntu/Docker serial

Attach the XIAO to Ubuntu, then enable the optional USB Compose override:



```
& 'C:\Program Files\usbipd-win\usbipd.exe' attach --wsl Ubuntu-24.04 --busid 1-4
```



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose -f docker-compose.yml -f docker-compose.usb.yml up -d --no-build
```

Use MRTKLIB input **Serial&#x20;**`ttyACM0:115200`.

### Mode 4 — XIAO through Windows Browser serial

Do **not** attach the XIAO through usbipd. Leave it as Windows `COM4`, start normal Docker mode, then choose **Browser serial / 115200** in MRTKLIB and select `COM4` in Chrome.

**Golden rule:** use only one receiver input path for a recording. Do not record USB and Wi-Fi into the same file; that would duplicate or interleave data.



***

# PART B — One-time setup

> Most of this part is already complete on your computer. Keep it for recovery, reinstallation, or a second computer.

## B1. Wire the F9P to the XIAO

Power off before changing wiring.



| ZED-F9P | XIAO ESP32S3 | Purpose                     |
| ------- | ------------ | --------------------------- |
| TX1     | D7 / GPIO44  | F9P data → XIAO             |
| RX1     | D6 / GPIO43  | Configuration or RTCM → F9P |
| GND     | GND          | Required common ground      |

Use **3.3 V logic**, not 5 V, on the signal pins.

If Wi-Fi connects but both USB and Wi-Fi return zero GNSS bytes, check F9P power, TX1, GND, and UART1 output before changing MRTKLIB.

## B2. Hybrid firmware features

The firmware in `esp32-f9p-bridge` provides:



* Automatic F9P baud detection

* Byte-exact USB output without debug text

* Wi-Fi TCP Server on port **9000**

* One Wi-Fi TCP client at a time

* Wi-Fi reconnect attempts every **10 seconds**

* TCP client bytes forwarded to F9P RX1

* WPA2-Personal hotspot/router support

* WPA2-Enterprise PEAP/MSCHAPv2 support

* mDNS hostname `xiao-f9p.local`

Wi-Fi streaming removes the USB cable, but **does not remove the need for a recording computer**. If MRTKLIB records on your PC, the PC must remain on. True computer-off recording needs an SD logger or another always-on computer such as a Raspberry Pi.

“OTA” normally means wireless **firmware updates**. OTA updating is not implemented; the current wireless feature is GNSS **data streaming over Wi-Fi**.

## B3. Configure Wi-Fi privately

Edit `secrets.h` in the firmware folder. Never commit or share this file.

For a phone, home router, or Windows hotspot:



```
#define WIFI_USE_ENTERPRISE 0
#define WIFI_SSID "YOUR_HOTSPOT_NAME"
#define WIFI_PASSWORD "YOUR_HOTSPOT_PASSWORD"
```

For SYSU-SECURE-2.4G enterprise mode:



```
#define WIFI_USE_ENTERPRISE 1
#define WIFI_SSID "SYSU-SECURE-2.4G"
#define EAP_IDENTITY "anonymous"
#define EAP_USERNAME "YOUR_NETID"
#define EAP_PASSWORD "YOUR_NETID_PASSWORD"
```

Use the outer identity specified by school IT; some instructions require it to be blank instead of `anonymous`. Enterprise login can succeed while device-to-device TCP remains blocked by **client isolation**. If that happens, use a private hotspot or ask IT to allow communication between your devices.

The ESP32-S3 supports **2.4 GHz Wi-Fi only**. A computer on 5 GHz can communicate with it only when the network allows traffic between the two devices.

## B4. Flash and verify the hybrid firmware



1. Stop MRTKLIB/Browser-serial streams using the XIAO.

2. If attached through usbipd, detach it:



```
& 'C:\Program Files\usbipd-win\usbipd.exe' detach --busid 1-4
```



1. Connect the XIAO with a data USB cable.

2. Flash with Arduino IDE using board **XIAO\_ESP32S3** and **USB CDC On Boot: Enabled**, or use the verified CLI method:



```
$env:PATH = 'C:\Windows\System32;C:\Windows;' + $env:PATH
$cli = "$env:LOCALAPPDATA\Programs\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe"
$fqbn = 'esp32:esp32:XIAO_ESP32S3:USBMode=hwcdc,CDCOnBoot=default,CPUFreq=240,FlashSize=8M'
& $cli compile --upload --verify --port COM4 --fqbn $fqbn 'E:\Master Degree\Term 1\Satelilite Navigation and Positioning Technology\ProjectGNSS\esp32-f9p-bridge'
```

A successful upload ends with **Hash of data verified** and a hard reset. Do not flash while usbipd owns the device. Avoid pressing RESET while it is attached through usbipd.

The original USB-only firmware is retained as `esp32-f9p-bridge-usb-only.ino.bak`.

## B5. Install Windows/Ubuntu software



1. Install WSL Ubuntu-24.04:



```
wsl --install -d Ubuntu-24.04
```



1. Install Docker Desktop and enable **Settings → Resources → WSL Integration → Ubuntu-24.04**.

2. Install usbipd-win only if direct Ubuntu USB is required.

3. For direct USB, bind once as Administrator and attach when needed:



```
& 'C:\Program Files\usbipd-win\usbipd.exe' bind --busid 1-4
& 'C:\Program Files\usbipd-win\usbipd.exe' attach --wsl Ubuntu-24.04 --busid 1-4
```

## B6. Clone MRTKLIB and configure storage



```
cd /home/ponareaysr
git clone https://github.com/h-shiono/mrtklib-docker-ui.git
cd mrtklib-docker-ui
```

The base `docker-compose.yml` no longer requires a serial device. The optional `docker-compose.usb.yml` adds `/dev/ttyACM0` only for direct Ubuntu USB mode.

The `.env` file contains:



```
CLAS_INPUT_DEVICE=/dev/ttyACM0
WORKSPACE_DIR=/GNSSSYSUdata
DATA_DIR=./data
PUID=1000
PGID=1000
```

Create the storage folders:



```
sudo mkdir -p /GNSSSYSUdata/{official,comparable}/{rtlog,csv,rinex,solutions}
sudo chown -R 1000:1000 /GNSSSYSUdata
```

Start and check MRTKLIB:



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose up -d --no-build
docker compose ps
```

Wait for **healthy**, then open [http://localhost:8080](http://localhost:8080).



***

# PART C — Test the receiver before recording

## C1. Find and test the XIAO over Wi-Fi

In Windows PowerShell:



```
ping xiao-f9p.local
Test-NetConnection xiao-f9p.local -Port 9000
```

Expected results:



* Ping replies from the XIAO address

* `TcpTestSucceeded : True`

Use the **numeric IP** in MRTKLIB. mDNS works in Windows on the tested hotspot, but may not resolve inside WSL/Docker or on a managed school network.

If the name does not resolve, find the XIAO in the hotspot/router client list. The address can change after reconnecting; check it before a new session.

## C2. Understand a zero-byte result

`TcpTestSucceeded: True` proves only that Wi-Fi and the TCP server work. It does not prove that the F9P is sending data.

If TCP connects but returns zero bytes:



1. Check F9P power.

2. Check F9P TX1 → XIAO D7/GPIO44.

3. Check common GND.

4. Check that F9P UART1 outputs NMEA/UBX.

5. Allow time for auto-baud scanning.

If both Wi-Fi and USB have zero bytes, the problem is almost certainly before the two output paths: F9P power, wiring, UART output, or baud detection.



***

# PART D — Record data

## D1. Start the automatic converter

The watcher must be running if you want automatic RINEX/CSV/POS conversion. It does not start automatically after a WSL reboot.

First make sure Docker/MRTKLIB is healthy, then run:



```
nohup /home/ponareaysr/auto_convert_gnss.sh >> /GNSSSYSUdata/auto-convert.log 2>&1 &
```

Check it:



```
pgrep -af '[a]uto_convert_gnss.sh'
```

A process line containing `bash /home/ponareaysr/auto_convert_gnss.sh` means it is running. Do not start duplicate watchers.

## D2. Configure Stream 1 for Wi-Fi

Open **MRTKLIB → Streams → Stream 1**:



| Field              | Type         | Value                                                     |
| ------------------ | ------------ | --------------------------------------------------------- |
| Input              | `TCP Client` | `192.168.137.116:9000` — replace with the current XIAO IP |
| Output 1           | `File`       | `/workspace/official/rtlog/%Y/%n/rovr_%n%H.ubx::T`                 |
| Output 2, optional | `TCP Server` | `:9001`                                                   |

A descriptive filename is also valid, for example:



```
/workspace/official/rtlog/%Y/%n/dorm-data-from-gnss-rovr_%n%H.ubx::T
```

Click the green play button on **Stream 1**. Do not click **Start All** unless you intentionally want every configured stream to start.

A second NTRIP/correction stream is not required for ordinary raw recording. Recording a correction stream separately does not automatically turn Stream 1 into an RTK solution.

### Stream 2 — Comparable/base data

For an NTRIP RTCM3 comparison stream, use a separate folder and the `.rtcm3` extension:

```text
/workspace/comparable/rtlog/%Y/%n/compare-data-base_%n%H.rtcm3::T
```

The watcher converts this file to base `.obs` and `.nav` only. RTCM3 correction data does not contain your rover's NMEA position, so it does not produce the rover CSV or standalone POS files. If Stream 2 is another genuine UBX receiver instead, use `.ubx`; the watcher will apply the full UBX conversion pipeline.

## D3. USB recording alternative

For direct Ubuntu serial, use:



| Field              | Type         | Value                                     |
| ------------------ | ------------ | ----------------------------------------- |
| Input              | `Serial`     | `ttyACM0:115200`                          |
| Output 1           | `File`       | `/workspace/official/rtlog/%Y/%n/rovr_%n%H.ubx::T` |
| Output 2, optional | `TCP Server` | `:9001`                                   |

Do not add `serial://` yourself; the UI adds it.

## D4. Optional live Monitor

If Stream 1 has TCP Server output `:9001`:



1. Open **Monitor**.

2. Choose the stream/relay input.

3. Select relay output `:9001`.

4. Start Monitor Stream 1.

Do not connect a second independent client directly to XIAO port 9000 while MRTKLIB is using it; the XIAO accepts one Wi-Fi client at a time.

## D5. Prove that recording is working

In Ubuntu:



```
ls -l /GNSSSYSUdata/rtlog/*/*/
```

Run it twice several seconds apart. The newest `.ubx` file must grow. A stream that says RUNNING but produces a fixed-size or zero-byte file is not recording useful GNSS data.

To inspect an existing file:



```
python3 "/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/read_gnss_log.py" \
  /GNSSSYSUdata/rtlog/2026/341/dorm-data-from-gnss-rovr_341c.ubx
```

## D6. Understand filenames

Example:



```
rtlog/2026/341/dorm-data-from-gnss-rovr_341c.ubx
```



| Part       | Meaning                                          |
| ---------- | ------------------------------------------------ |
| `2026/341` | Year / day of year; 341 = 7 December 2026        |
| `rovr`     | Rover receiver                                   |
| `c`        | UTC hour code: `a`=00, `b`=01, `c`=02, …, `x`=23 |
| `_2`, `_3` | Restart suffix used to avoid overwriting         |
| `.ubx`     | Raw NMEA + UBX bytes                             |
| `.ubx.tag` | Replay timing sidecar; keep beside the raw file  |

`::T` enables time tags. `%Y`, `%n`, and `%H` create the year, day-of-year, and hour components.



***

# PART E — Stop and convert correctly

## E1. Normal stop with automatic conversion



1. In MRTKLIB, stop the recording stream(s)—**Stream 1 and Stream 2** if both are active.

2. Wait about **2 minutes** after the `.ubx` or `.rtcm3` file stops growing.

3. Keep Docker/MRTKLIB running until conversion finishes.

4. Check the watcher log:



```
tail -f /GNSSSYSUdata/auto-convert.log
```

Press **Ctrl+C** to leave the log view; this does not stop the watcher.

A successful log contains:



```
Finished:
  /GNSSSYSUdata/official/rinex/.../<name>.obs
  /GNSSSYSUdata/official/rinex/.../<name>.nav
  /GNSSSYSUdata/official/solutions/.../<name>.pos
  /GNSSSYSUdata/official/csv/.../<name>.csv
```

**Stopping MRTKLIB alone does not create RINEX files.** The separate watcher performs the conversion.

## E2. What the watcher does

Every 10 seconds, the script checks `official/rtlog/` and `comparable/rtlog/` for `.ubx` and `.rtcm3` recordings.



* If a file is still growing, it waits.

* If the size is unchanged for **120 seconds**, it treats the recording as finished.

* If a previously converted file grows later, it automatically reconverts the newer complete file.

* If the file grows during conversion, the watcher does not mark it finished.

* Stream 1 `.ubx` produces `.obs`, `.nav`, `.pos`, and `.csv`.

* Stream 2 `.rtcm3` produces base `.obs` and `.nav` only.

* It computes a single-point `.pos` solution.

* It exports receiver positions to `.csv`.

* It writes a completion marker under `/GNSSSYSUdata/.auto-convert` to prevent duplicate work.

Outputs preserve the year/day folder structure, preventing same-name recordings on different days from overwriting each other.

The first run may convert older recordings that do not have completion markers. This is expected.

## E3. Watcher management

Check status:



```
pgrep -af '[a]uto_convert_gnss.sh'
```

Stop it:



```
pkill -f auto_convert_gnss.sh
```

Start it again after WSL restarts:



```
nohup /home/ponareaysr/auto_convert_gnss.sh >> /GNSSSYSUdata/auto-convert.log 2>&1 &
```

The reusable project copy is:



```
E:\Master Degree\Term 1\Satelilite Navigation and Positioning Technology\ProjectGNSS\mrtklib\auto_convert_gnss.sh
```

## E4. Optional USB/full shutdown

Only if the XIAO was attached through usbipd:



```
& 'C:\Program Files\usbipd-win\usbipd.exe' detach --busid 1-4
```

After conversion is complete, optionally stop Docker:



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose down
```

Your data remains in `/GNSSSYSUdata`.

## E5. Manual conversion without the XIAO

The F9P and XIAO are not required for conversion. If the main MRTKLIB container is stopped, use one-off containers:



```
docker run --rm --entrypoint mrtk -v /GNSSSYSUdata:/workspace \
  hatognss/mrtklib-docker-ui:0.4.9-alpha convert -r ubx -ti 1 \
  /workspace/rtlog/2026/334/rovr_334b_2.ubx \
  -o /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav

docker run --rm --entrypoint mrtk -v /GNSSSYSUdata:/workspace \
  hatognss/mrtklib-docker-ui:0.4.9-alpha post -p 0 \
  /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav \
  -o /workspace/solutions/rovr.pos
```



***

# PART F — Understand and use the results

## F1. Folder layout



```
/GNSSSYSUdata
├── START-HERE.md
├── official/              Stream 1 — official F9P recording
│   ├── rtlog/             Raw .ubx + .tag
│   ├── rinex/             Rover .obs + .nav
│   ├── solutions/         Rover .pos
│   └── csv/               Excel-ready receiver positions
├── comparable/            Stream 2 — comparison/base recording
│   ├── rtlog/             Raw .rtcm3 (or .ubx for another receiver)
│   ├── rinex/             Base .obs + .nav
│   ├── solutions/         Not used for RTCM3
│   └── csv/               Not used for RTCM3
├── archive/tests/         Earlier test recordings and outputs
├── auto-convert.log       Watcher activity and errors
└── .auto-convert/         Completion markers and watcher state
```

Windows Explorer:



```
\\wsl$\Ubuntu-24.04\GNSSSYSUdata
```

## F2. Which file should you open?



* **Everyday viewing and Excel:** `.csv`

* **Raw master data:** `.ubx`

* **GNSS post-processing/software exchange:** `.obs` and `.nav`

* **MRTKLIB-computed position history:** `.pos`

CSV columns include UTC time, latitude, longitude, quality, satellites used, HDOP, mean-sea-level altitude, geoid separation, and ellipsoid height.

## F3. Accuracy and RTK

Programming the XIAO can improve transport, logging, and correction delivery, but it does not independently make the receiver centimetre-accurate.

Accuracy depends mainly on:



* Antenna quality and ground plane

* Clear sky visibility and reduced multipath

* F9P configuration

* RTCM corrections from a base station or NTRIP service

Typical states:



| State       | Meaning                                            |
| ----------- | -------------------------------------------------- |
| `SINGLE`    | Standalone receiver, normally metre-level          |
| `RTK FLOAT` | RTK ambiguity resolution not yet fixed             |
| `RTK FIXED` | Potentially centimetre-level under good conditions |

The automatic converter uses `mrtk post -p 0`, meaning **single-point**. Without base/RTCM data, a SINGLE result is normal, not a fault.

Simple averaging can smooth a stationary track, but it is not a substitute for RTK and is not appropriate for ordinary moving measurements.

The hybrid firmware can forward bytes from its TCP client to F9P RX1, which provides a path for receiver configuration or RTCM. A standalone NTRIP client on the XIAO is not implemented yet. Recording an NTRIP stream beside the rover stream also does not automatically produce RTK; the processing mode must explicitly use both observations and corrections.



***

# PART G — Optional real-time positioning

Real-time mode makes MRTKLIB compute the solution rather than only relaying and recording bytes.

For Wi-Fi rover input:



| Field            | Setting                   |
| ---------------- | ------------------------- |
| Rover type       | `TCP Client`              |
| Rover path       | `<XIAO_IP>:9000`          |
| Rover format     | `u-blox`                  |
| Base Station     | `OFF` without corrections |
| Correction       | `OFF` without corrections |
| Positioning mode | `Single`                  |

For direct Ubuntu USB, use Rover type `Serial` and path `ttyACM0:115200` instead.

Only one process should own the receiver input:



* Streams **or** Real-time for direct serial

* One direct Wi-Fi client at a time for XIAO port 9000

If another stream already owns the input, stop it before starting Real-time mode.



***

# PART H — Troubleshooting



| Symptom                                           | Cause and fix                                                                                                      |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `403 Forbidden` after Start                       | Output `:9001` was configured as **File**. Change it to **TCP Server**.                                            |
| `serial://serial://…`                             | You typed `serial://` manually. Use plain `ttyACM0:115200`.                                                        |
| Container fails because `/dev/ttyACM0` is missing | You started the USB override without an attached device. Attach it or use plain `docker compose up -d --no-build`. |
| `Cannot open device/file`                         | USB is detached, not mapped, or another stream owns it.                                                            |
| `xiao-f9p.local` does not resolve                 | Use the numeric IP from the hotspot/router client list. Managed Wi-Fi may block mDNS.                              |
| XIAO joins Wi-Fi but PC cannot reach port 9000    | Check client isolation, correct IP, and whether devices are on the same permitted network.                         |
| TCP port 9000 connects but zero bytes arrive      | Check F9P power, TX1→D7, GND, UART1 output, and auto-baud.                                                         |
| Wi-Fi refuses another connection                  | The firmware allows one Wi-Fi client. Stop the previous client first.                                              |
| No COM port while using Wi-Fi                     | Normal if the XIAO is powered by a charger/power bank or its USB cable is disconnected.                            |
| MRTKLIB page does not open                        | Start Docker Desktop, then `docker compose up -d --no-build`; check `docker compose ps`.                           |
| Watcher does not convert                          | Check whether the `.ubx` is still growing, MRTKLIB is healthy, and `auto-convert.log` for errors.                  |
| Conversion repeats after failure                  | The watcher intentionally retries until it can write a completion marker. Fix the logged error.                    |
| Old recordings convert on first watcher run       | Expected; they did not have completion markers.                                                                    |
| `.obs` or `.nav` missing after stopping           | MRTKLIB does not do this automatically. Start the watcher or use manual conversion.                                |
| `.pos` is empty after conversion                  | MRTKLIB returned `Q=0`: no valid computed epochs. The recording may lack usable raw observations or ephemeris; the CSV can still contain valid receiver positions. |
| `station pos computation` in post-processing      | Use `-p 0` for single-point when no base-station observations are available.                                       |
| Device disappears after RESET while attached      | USB/IP drops during re-enumeration. Attach again; avoid RESET while attached.                                      |

USB direct-serial check order:



```
# 1. Ubuntu sees the Espressif device
lsusb

# 2. Ubuntu created the serial device
ls -l /dev/ttyACM*

# 3. Container sees it when using the USB override
docker compose exec mrtklib-web-ui ls -l /dev/ttyACM0
```



***

# PART I — Cheat sheet

## Recommended Wi-Fi workflow

### 1. Start MRTKLIB



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose up -d --no-build
docker compose ps
```

### 2. Start the automatic converter if not already running



```
pgrep -af '[a]uto_convert_gnss.sh'
```

If no watcher is listed:



```
nohup /home/ponareaysr/auto_convert_gnss.sh >> /GNSSSYSUdata/auto-convert.log 2>&1 &
```

### 3. Test the XIAO



```
ping xiao-f9p.local
Test-NetConnection xiao-f9p.local -Port 9000
```

### 4. Record

MRTKLIB → **Streams → Stream 1**:



```
Input:    TCP Client  <CURRENT_XIAO_IP>:9000
Output 1: File        /workspace/official/rtlog/%Y/%n/rovr_%n%H.ubx::T
Output 2: TCP Server  :9001                    (optional Monitor)
```

Click **Stream 1 play**, verify that the newest `.ubx` grows, then leave the computer on while recording.

### 5. Stop

Click **Stop Stream 1**. Keep Docker running and wait for conversion.



```
tail -f /GNSSSYSUdata/auto-convert.log
```

### 6. Open results



```
\\wsl$\Ubuntu-24.04\GNSSSYSUdata
```

Open `csv/` for Excel, `rinex/` for `.obs`/`.nav`, and `solutions/` for `.pos`.

## Golden rules



1. Use **one receiver input path** at a time.

2. Output `:9001` must be **TCP Server**, never File.

3. Use the numeric XIAO IP in MRTKLIB; recheck it after reconnecting.

4. TCP connectivity does not prove GNSS data—verify that bytes and the `.ubx` file grow.

5. Stop recording before shutting down Docker; wait for automatic conversion.

6. The watcher must be restarted after WSL shuts down.

7. SINGLE without corrections is normal; RTK requires RTCM/base data and suitable processing.

8. Wi-Fi removes the cable, not the need for a recording computer.