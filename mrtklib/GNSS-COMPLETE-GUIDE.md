# GNSS Data Collection — Complete Beginner Guide

**Hardware:** ZED-F9P → UART1 → XIAO ESP32S3 → USB → your PC

**Software:** usbipd → WSL Ubuntu-24.04 → Docker → MRTKLIB web UI

**Web page:** [http://localhost:8080](http://localhost:8080) (Chrome window inside your virtual desktop)

This is the **one master guide**. Older notes (`DATA-GUIDE.md`, `STARTUP-GUIDE.md`, `USBIPD-NOTES.md`, `UBUNTU-DOCKER-GUIDE.md`) are kept, but you only need this file.



***

## PART 1 — How the system works (30 seconds)



```
ZED-F9P (GNSS receiver)
   │  raw NMEA + UBX bytes, 115200 baud
   ▼
XIAO ESP32S3 (your bridge firmware — just copies bytes to USB)
   │  USB cable
   ▼
usbipd  ── gives the USB device to Ubuntu (COM4 disappears from Windows)
   ▼
Ubuntu: /dev/ttyACM0
   ▼
Docker container "mrtklib-web-ui"
   ▼
mrtk relay (one input, two outputs)
   ├── Output 1: File  → saves .ubx log in Ubuntu home   = YOUR RECORDING
   └── Output 2: TCP Server :9001 → Monitor page         = YOUR LIVE VIEW
```

**Key idea:** the module produces **one stream of bytes**. The relay copies it to two places.

The file and the live view contain **the same data** — the file is not a "processed" version.



***

## PART 2 — Start everything (every time)

### Step 1 — Give the USB device to Ubuntu

Open **Windows Terminal (PowerShell)**:



```
usbipd list                        # optional: check the XIAO busid (usually 1-4)
usbipd attach --wsl --busid 1-4
```



* COM4 disappears from Windows. **This is normal** — the device now belongs to Ubuntu.

* **Do NOT press RESET on the XIAO while attached.** RESET re-enumerates USB and breaks the connection.

* First time only, if it says "not shared": run `usbipd bind --busid 1-4` as Administrator (already done on your PC).

### Step 2 — Start the Docker container

Open **Ubuntu (WSL)**:



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose up -d --no-build
docker compose ps        # optional: wait until it says (healthy)
```

### Step 3 — Start recording

Open [http://localhost:8080](http://localhost:8080) → **Streams** tab. Set **Stream 1** to:



| Field    | Type         | Value                                     |
| -------- | ------------ | ----------------------------------------- |
| Input    | `Serial`     | `ttyACM0:115200`                          |
| Output 1 | `File`       | `/workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T` |
| Output 2 | `TCP Server` | `:9001`                                   |

Click **Start Stream 1**. Status **RUNNING** = you are recording. ✅

⚠️ **Two mistakes that cause ERROR (both already fixed once on your machine):**



1. Output 2 must be type **TCP Server**, not `File`. `File` + `:9001` → server answers **403 Forbidden**, because `:9001` is not a file path.

2. Input stays plain `ttyACM0:115200`. The page adds `serial://` itself. Typing `serial://` too → doubled prefix → fails.

### Step 4 (optional) — Watch it live

**Monitor** tab → Stream 1:



* Input type = `Streams`

* Relay output = `:9001`

* Click **Start Stream 1** → **RECEIVING** + coordinates + satellite sky plot.

### Stop when finished



1. **Streams → Stop Stream 1** (closes the log file cleanly).

2. Windows Terminal: `usbipd detach --busid 1-4` → **COM4 comes back to Windows**.

3. Optional, stop the container (files stay on disk):



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose down        # stop + remove container (data is kept in ./workspace)
# docker compose up -d --no-build   ← brings it back next time
```



***

## PART 3 — Where your data is saved

**Inside Ubuntu**, in your own data folder `/GNSSSYSUdata` (MRTKLIB's `/workspace` is mapped here, so the web UI settings never change):



```
/GNSSSYSUdata/rtlog/<year>/<day-of-year>/
```

**Open it from Windows Explorer** — paste this in the address bar:



```
\\wsl$\Ubuntu-24.04\GNSSSYSUdata\rtlog
```

Your **old** Windows recordings are untouched at:

`ProjectGNSS\mrtklib\workspace\rtlog`

### What the file name means — example `rovr_334b_2.ubx`



| Part       | Meaning                                                                                                      |
| ---------- | ------------------------------------------------------------------------------------------------------------ |
| `rovr`     | **rover** = your moving/handheld receiver (a base station file would be called `base`)                       |
| `334`      | **day of year**: 334 = 30 Nov, 333 = 29 Nov (not a size, not a count!)                                       |
| `b`        | **hour code in UTC**: `a`=00, `b`=01, `c`=02 … `k`=10 … `x`=23. So `rovr_333k` = day 333, 10:00–11:00 UTC    |
| `_2`       | restart protection: recording again in the same hour creates `_2`, `_3`… **old files are never overwritten** |
| `.ubx`     | raw receiver bytes (NMEA text + UBX binary)                                                                  |
| `.ubx.tag` | small sidecar with time tags for each epoch — keep it next to the `.ubx`                                     |

So `/workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T` means: *"year folder / day folder / rover\_day hour.ubx, with time tags"*. Yes — next time you record, you use **exactly this same line**; the folders and names are generated automatically.



***

## PART 4 — What is inside the data

Two families of messages, mixed in the same `.ubx` file:

**NMEA (text, human-readable)** — the receiver's own solution:



* `GGA` — time, latitude, longitude, fix quality, satellites used, HDOP, altitude

* `RMC` — time, position, speed, course

* `GSV` — satellites in view and their signal strength (SNR)

**UBX (binary, u-blox protocol)** — the raw measurements:



* `RXM-RAWX` — **pseudorange + carrier phase + Doppler per satellite**. This is what RINEX conversion needs.

* `RXM-SFRBX` — raw navigation subframes (satellite orbit/clock info)

* `NAV-PVT` — receiver position/velocity/time solution

**Fix quality you will see:**



* `SINGLE` / `1 single point (SPS)` — normal, a few metres accuracy. **This is what you have.**

* `RTK FLOAT` / `RTK FIXED` — only possible when you also feed RTCM corrections from a base station or NTRIP caster. You have no corrections connected, so you will never see FIX yet — nothing is broken.



***

## PART 5 — Read your data (3 levels)

### Level 1 — Quick summary + positions CSV

In **Ubuntu**:



```
python3 "/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/read_gnss_log.py" \
  /GNSSSYSUdata/rtlog/2026/334/rovr_334b.ubx \
  --csv /GNSSSYSUdata/positions.csv
```

You get: file size, message counts, number of fixes, first/last fix time, last position.

The CSV has one row per GGA fix: `utc_time, lat, lon, quality, num_sats, hdop, altitude_m`.

**For everyday plots, use this CSV** — it is the receiver's own solution.

### Level 2 — RINEX (the standard exchange format)

**What the&#x20;**`rinex`**&#x20;folder is for:** it holds your **converted** files, so your raw `.ubx` stays untouched.

RINEX = Receiver Independent Exchange Format — the format almost every GNSS post-processing tool understands.



* `.obs` — observation file: the measurements per epoch (from RXM-RAWX)

* `.nav` — navigation file: satellite orbits/clocks (broadcast ephemeris)

Convert (inside the container):



```
cd /home/ponareaysr/mrtklib-docker-ui
docker compose exec mrtklib-web-ui mrtk convert \
  -ti 1 /workspace/rtlog/2026/334/rovr_334b.ubx \
  -o /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav
```

### Level 3 — Position solution (.pos)



```
docker compose exec mrtklib-web-ui mrtk post -p 0 \
  /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav \
  -o /workspace/solutions/rovr.pos
```



* `-p 0` = **single point**, no base station needed.

* The default mode (`-p 2` kinematic) needs a base station and fails with `station pos computation` — that's why we use `-p 0`.

* The offline solution can look noisier than the receiver's own NMEA. **That's normal** — for daily use, prefer the Level 1 CSV.



***

## PART 6 — Terms you asked about (mini glossary)



| Term                   | Plain meaning                                                                                                                                                                          |
| ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `rovr`                 | rover = your receiver                                                                                                                                                                  |
| `333` / `334`          | day-of-year folders (29 Nov / 30 Nov), auto-created                                                                                                                                    |
| `333k`                 | day 333 + hour code `k` = 10:00 UTC                                                                                                                                                    |
| `TCP Server :9001`     | the relay opens a "door" on port 9001 inside the container and waits; the Monitor page connects to that door to watch the same bytes live. It does **not** change what's saved to file |
| `:9001` vs `COM4`      | COM4 = Windows serial port; `:9001` = network port for live viewing                                                                                                                    |
| `usbipd`               | Windows tool that passes a USB device into WSL Ubuntu                                                                                                                                  |
| `WSL`                  | Windows Subsystem for Linux = your Ubuntu inside Windows                                                                                                                               |
| `Docker container`     | a boxed Linux app (MRTKLIB) with its own filesystem; `./workspace` is shared with Ubuntu so your files survive                                                                         |
| `docker compose up -d` | start the container in the background                                                                                                                                                  |
| `docker compose down`  | stop and remove the container (your `workspace` files stay)                                                                                                                            |
| `.ubx` / `.tag`        | raw log / its time-tag sidecar                                                                                                                                                         |
| RINEX `.obs` / `.nav`  | converted measurements / satellite orbits                                                                                                                                              |
| `SINGLE`               | standalone fix, metre-level — expected without RTCM corrections                                                                                                                        |
| `RTK FIXED`            | centimetre fix — needs a base station/NTRIP (future step)                                                                                                                              |



***

## PART 7 — Troubleshooting



| Symptom                          | Fix                                                                                                                           |
| -------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `Cannot open device/file`        | `usbipd list` → if not **Attached**, run `usbipd attach --wsl --busid 1-4`                                                    |
| ERROR immediately after Start    | Output 2 type = **TCP Server** (not File); input = plain `ttyACM0:115200`                                                     |
| Real-time page shows BASE error  | You started **Real-time** processing too. Stop it — only **Streams** should use the serial port, otherwise they fight over it |
| No data / 0 bytes                | Re-attach the device, then **Stop** and **Start Stream 1** again                                                              |
| Device vanished after XIAO RESET | Normal. Attach again                                                                                                          |
| Page won't open                  | `docker compose ps` → `docker compose up -d --no-build`                                                                       |
| Can't find the window            | It's the **Chrome window inside the virtual desktop** — double-click its title bar to maximize                                |
| Want the old Windows setup back  | Stop the new container first (both use port 8080), then `docker start mrtklib-web-ui`                                         |
| COM4 missing in Windows          | `usbipd detach --busid 1-4`                                                                                                   |



***

## PART 8 — Your one-time setup (already done — for reference)



* XIAO firmware: auto-baud bridge, locked at **115200**, F9P TX1→D7/GPIO44, RX1→D6/GPIO43, GND common, 3.3 V logic

* usbipd-win **5.3.0** installed; device **BUSID 1-4**, VID:PID `303a:1001`

* Repo cloned: `/home/ponareaysr/mrtklib-docker-ui`

* Compose adjusted: prebuilt image `hatognss/mrtklib-docker-ui:0.4.9-alpha`, `devices: /dev/ttyACM0`, data in `./workspace` and `./data`

* Backup of original compose: `docker-compose.yml.bak`

* Old container `mrtklib-web-ui` kept (stopped) for rollback