# GNSS Data Guide — what is being recorded and how to read it

Hardware chain: **u-blox ZED-F9P → UART1 @115200 → XIAO ESP32S3 → USB (COM4) → Chrome → Docker (MRTKLIB)**

Recording chain configured on 2026-11-29:



```
COM4 (Browser serial, 115200 baud)
        |
        v
Streams > Stream 1 (mrtk relay)  ---->  File output : /workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T
        |
        +------------------------->  TCP server  :9001
                                            |
                                            v
                                   Monitor > Stream 1 (live plots)
```

Only the **Streams** page owns COM4. Monitor just watches a copy, so you can open

or close Monitor without disturbing the recording.



***

## 1. Where your data is saved



| Purpose            | Windows path (under `ProjectGNSS\mrtklib\workspace`) | Container path         |
| ------------------ | ---------------------------------------------------- | ---------------------- |
| Raw receiver logs  | `rtlog\<year>\<doy>\rovr_*.ubx`                      | `/workspace/rtlog/...` |
| Replay time tags   | `rtlog\<year>\<doy>\rovr_*.ubx.tag`                  | same                   |
| RINEX files        | `rinex\`                                             | `/workspace/rinex`     |
| Solutions (`.pos`) | `solutions\`                                         | `/workspace/solutions` |

WSL (Ubuntu-24.04) sees the same files at:



```
/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/workspace
```

Quote that path in the shell because it contains spaces.

### File naming

The pattern is `/workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T`



| Token | Meaning                                          | Example                  |
| ----- | ------------------------------------------------ | ------------------------ |
| `%Y`  | 4-digit year                                     | `2026`                   |
| `%n`  | day of year (001–366)                            | `333` = 29 November 2026 |
| `%H`  | hour code `0-9` then `a-x` (a = 10, x = 23)      | `rovr_333k.ubx`          |
| `::T` | also write a `.tag` file with receive timestamps | `rovr_333k.ubx.tag`      |

A new file starts every hour, so a long session produces a sequence of hourly

files instead of one giant file.



* `.ubx` — the raw byte stream, exactly as the F9P sent it. **This is your master data.**

* `.ubx.tag` — replay timing only (when each block arrived). Not needed for RINEX.

* `rtlog/rtkrcv/rtkrcv.nav` — small broadcast-ephemeris cache written by the real-time engine.

`/data` is mounted read-only and the container's own filesystem is disposable,

so keep everything under `workspace`.



***

## 2. What is inside a `.ubx` log

It is **not** pure binary. Two message families are mixed in one stream:



| Family    | What it looks like                                        | Contains                                                                   |
| --------- | --------------------------------------------------------- | -------------------------------------------------------------------------- |
| NMEA 0183 | ASCII text lines starting with `$`, ending `*hh` checksum | position, speed, satellite geometry — human readable                       |
| UBX       | binary frames starting with bytes `B5 62`                 | raw measurements (pseudorange, carrier phase, Doppler) and navigation data |

### 2.1 NMEA sentences you have

The first two letters are the **talker** (constellation): `GP` GPS, `GL` GLONASS,

`GA` Galileo, `GB`/`BD` BeiDou, `GQ` QZSS, `GN` = all constellations combined.



| Sentence | Meaning                                                                    |
| -------- | -------------------------------------------------------------------------- |
| `GNGGA`  | time, latitude, longitude, fix quality, satellites used, HDOP, altitude    |
| `GNRMC`  | recommended minimum: time, date, position, speed, course                   |
| `GNGSA`  | which satellite IDs are used + PDOP/HDOP/VDOP (one per constellation)      |
| `GxGSV`  | satellites in view: PRN, elevation, azimuth, SNR — this feeds the sky plot |
| `GNVTG`  | course over ground and speed                                               |
| `GNGLL`  | latitude/longitude only                                                    |

### 2.2 Reading a real GGA line from your receiver



```
$GNGGA,091642.00,2306.23751,N,11317.67880,E,1,12,1.03,24.7,M,-5.5,M,,*66
```



| Field | Value           | Meaning                                                    |
| ----- | --------------- | ---------------------------------------------------------- |
| 1     | `091642.00`     | UTC time 09:16:42.00 (**not** local time)                  |
| 2–3   | `2306.23751,N`  | 23° 06.23751′ N → 23 + 6.23751/60 = **23.1039585° N**      |
| 4–5   | `11317.67880,E` | 113° 17.67880′ E → **113.2946467° E**                      |
| 6     | `1`             | fix quality, see table below                               |
| 7     | `12`            | 12 satellites used in this solution                        |
| 8     | `1.03`          | HDOP — horizontal dilution of precision, smaller is better |
| 9–10  | `24.7,M`        | altitude above mean sea level = 24.7 m                     |
| 11–12 | `-5.5,M`        | geoid separation N = −5.5 m                                |
| 13–14 | empty           | age of differential corrections, differential station ID   |

Ellipsoidal height (what RTKLIB plots as H) is **h = H + N = 24.7 + (−5.5) = 19.2 m**.

Fix quality values:



| Q | Meaning            | Typical accuracy             |
| - | ------------------ | ---------------------------- |
| 0 | no fix             | —                            |
| 1 | single point (SPS) | \~1–3 m                      |
| 2 | DGPS / SBAS        | \~0.5–1 m                    |
| 4 | **RTK FIXED**      | \~1–3 cm                     |
| 5 | RTK FLOAT          | \~10–50 cm, still converging |
| 6 | estimated / PPP    | varies                       |

Your current data is quality **1 (SINGLE)** because no RTCM correction stream is

connected yet. That is expected, not a fault.

### 2.3 UBX binary frames

Frame layout:



```
B5 62 | CLASS | ID | LEN(2 bytes, little endian) | PAYLOAD (LEN bytes) | CK_A CK_B
```



| Message             | Rate in your log | Why it matters                                                                                              |
| ------------------- | ---------------- | ----------------------------------------------------------------------------------------------------------- |
| `RXM-RAWX` (02 15)  | 1 Hz, \~1.6 kB   | per-satellite pseudorange, **carrier phase**, Doppler, C/N0, lock time. This is what makes RTK/PPP possible |
| `RXM-SFRBX` (02 13) | \~20 Hz          | raw navigation subframes → decoded into broadcast **ephemeris** (satellite orbits and clocks)               |

Both are present and verified in your recording, so the log is suitable for

RINEX conversion and post-processing.



***

## 3. Read the log yourself (no extra software)

Script: `mrtklib/read_gnss_log.py` (Python 3, standard library only).

Windows PowerShell, from the project folder:



```
python mrtklib\read_gnss_log.py "mrtklib\workspace\rtlog\2026\333\rovr_333k.ubx" --csv mrtklib\workspace\positions.csv
```

WSL:



```
cd "/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS"
python3 mrtklib/read_gnss_log.py mrtklib/workspace/rtlog/2026/333/rovr_333k.ubx --csv mrtklib/workspace/positions.csv
```

It prints message counts, the first RAWX epoch (GPS week + time of week), a table

of fixes, and writes `positions.csv` with these columns:

`utc, lat_deg, lon_deg, quality, quality_text, sats_used, hdop, msl_alt_m, geoid_sep_m, ellipsoid_h_m`

Open the CSV in Excel to plot the track or statistics. Re-run it any time; it

reads a snapshot, even while recording continues.

Verified on your first file: 205 fixes between 10:51:56 and 10:55:20 UTC,

204 RAWX epochs, 3496 SFRBX frames.



***

## 4. Convert to RINEX (for RTK / PPP post-processing)

The container has no separate `convbin`; use the unified CLI `mrtk convert`.

Tested and working on your log:



```
docker exec mrtklib-web-ui sh -lc "mrtk convert -r ubx -ti 1 -hm ZEDF9P `
  -o /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav `
  /workspace/rtlog/2026/333/rovr_333k.ubx"
```



* `-r ubx` input format, `-ti 1` 1-second epochs, `-hm` marker name.

* Output lands in `mrtklib\workspace\rinex\` on Windows.

* `.obs` = observations (pseudorange + carrier phase per satellite per epoch),

  `.nav` = broadcast ephemeris.

**Time note:** conversion messages are stamped in GPS time, which is currently

**UTC + 18 s** (leap seconds). A log line at 10:52:14 GPS time is 10:51:56 UTC.

Do not "correct" this offset — it is normal.

The already-generated proof files are `rinex\sample.obs` (268 epochs) and

`rinex\sample.nav` (27 navigation messages) from your first \~5 minutes.



***

## 5. Everyday operation

**Keep recording:** leave the Chrome tab open. Browser serial lives in the tab;

closing or reloading it stops the byte flow into the container.

**Stop:** Streams → **Stop Stream 1**. Files stay on disk.

**Resume later:** Streams → configure Stream 1 as above → Start Stream 1 →

choose `USB JTAG/serial debug unit (COM4)` → Connect. Then optionally start

Monitor → Stream 1 with input `Streams` → relay output `Stream 1 · :9001`.

**Only one owner of COM4.** Arduino Serial Monitor, a second Browser serial

stream, or another program will block it.

**Want centimetres (RTK FIXED)?** You need a second input carrying RTCM3

corrections from a base station or an NTRIP caster, then run the Real-time

solver with the rover fed from the relay. Single-point data alone can never

reach FIXED, no matter how long you record.