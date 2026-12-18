# esp32-f9p-bridge-lpf.ino — Code Walkthrough & Diagrams

Test copy of the hybrid **ZED-F9P → XIAO ESP32S3 → USB / Wi-Fi** bridge with an
optional **NMEA GGA low-pass filter**.

The original `../esp32-f9p-bridge/esp32-f9p-bridge.ino` is untouched. This sketch
only adds smoothing of the position values in the NMEA **GGA** sentence before
forwarding them. UBX binary frames, raw observations (`RAWX`, `SFRBX`), RTCM on
the return path, and all other NMEA sentences (`RMC`, `GSA`, `GSV`, …) stay
byte-exact.

---

## 1. System overview

```mermaid
flowchart LR
    F9P["ZED-F9P UART1<br/>TX1 / RX1"]
    ESP["XIAO ESP32S3<br/>auto-baud + streaming"]
    PC["Windows COM port<br/>(USB-CDC)"]
    MON["MRTKLIB Monitor<br/>(Wi-Fi TCP :9000)"]

    F9P -->|"NMEA + UBX bytes"| ESP
    ESP -->|"filtered/native bytes"| PC
    ESP -->|"filtered/native bytes"| MON
    MON -->|"TCP return path<br/>(UBX config / RTCM)"| ESP
    ESP -->|"raw bytes to RX1"| F9P
```

ASCII view:

```text
 ZED-F9P                XIAO ESP32S3                     Host
┌──────────┐  UART1   ┌──────────────────────┐  USB-CDC  ┌────────────────┐
│ TX1 ─────┼─────────►│ Gnss.read(buf)       │──────────►│ COM port       │
│ RX1 ◄────┼──────────│ forwardChunk(buf,n)  │           │ (byte stream)  │
│          │          │   │                  │           └────────────────┘
│          │          │   ├─ UBX  → raw      │  Wi-Fi    ┌────────────────┐
│          │          │   ├─ GGA  → LPF ─────┼──────────►│ TCP :9000      │
│          │          │   └─ other NMEA → raw│◄──────────│ MRTKLIB Monitor│
└──────────┘          └──────────────────────┘  RX path  └────────────────┘
```

Key hardware pins:

| Signal | F9P | XIAO ESP32S3 | GPIO |
|---|---|---|---|
| UART1 TX | TX1 | D7 | 44 |
| UART1 RX | RX1 | D6 | 43 |
| LED | — | user LED | 21 (active LOW) |

---

## 2. Firmware structure

```mermaid
flowchart TD
    A["setup()"] --> B["pinMode(LED), Serial.begin"]
    B --> C["scanAndLock()<br/>auto-detect baud"]
    C --> D["setupWifiTransport()<br/>connect Wi-Fi if configured"]
    D --> E["loop()"]

    E --> F["serviceWifiTransport()<br/>server, client, return path"]
    E --> G["Gnss.available() / read"]
    G --> H["forwardChunk(buf, n)"]
    H --> I["scanner counters + LED health"]
    I --> E
```

Main functions:

| Function | Purpose |
|---|---|
| `setup()` | LED init, UART RX buffer, serial, baud lock, Wi-Fi setup |
| `loop()` | Wi-Fi service, read F9P bytes, forwarded bytes, health checks, LED |
| `probeBaud()` | listen 1100 ms at one baud rate and count NMEA/UBX frames |
| `scanAndLock()` | choose best baud, reopen UART, reset forward/filter state |
| `setupWifiTransport()` / `serviceWifiTransport()` | TCP server `:9000`, one client, return path |
| `forwardChunk()` | new entry point: either raw relay or filtered relay |
| `forwardByte()` | streaming protocol state machine for UBX/NMEA |
| `processNmeaSentence()` | parse GGA, apply LPF, rebuild GGA + checksum |

---

## 3. Auto-baud / link lock

```mermaid
flowchart TD
    S["scanAndLock()"] --> C{"FORCE_BAUD set?"}
    C -->|"yes"| O["open that baud"]
    C -->|"no"| P["for each candidate baud<br/>115200, 38400, 9600, 460800,<br/>57600, 19200, 230400, 4800"]
    P --> Q["probeBaud(): listen 1100 ms<br/>score = nmea*4 + ubx*4"]
    Q --> R{"best score >= 8?"}
    R -->|"yes"| L["lock baud"]
    R -->|"no"| P
    Q --> L
    L --> X["resetForwardState()<br/>clear filter + protocol state"]
    X --> W["start 10 s health window"]
```

During streaming, if more than 1500 bytes arrive in a 10 s window with **zero**
valid frames, the link is considered broken and `scanAndLock()` runs again.

---

## 4. Streaming + low-pass protocol state machine

Only when `ENABLE_GGA_SMOOTHING` is `1`. The parser has five states:

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> NMEA: byte == '$'
    IDLE --> UBX_SYNC: byte == 0xB5
    IDLE --> IDLE: other byte → emit raw

    UBX_SYNC --> UBX_HEADER: next byte == 0x62
    UBX_SYNC --> UBX_SYNC: next byte == 0xB5
    UBX_SYNC --> IDLE: other byte

    UBX_HEADER --> UBX_SKIP: 4 bytes collected<br/>(class, id, lenLo, lenHi)
    UBX_SKIP --> IDLE: len + 2 checksum bytes emitted raw

    NMEA --> NMEA: printable byte appended
    NMEA --> IDLE: '\n' → processNmeaSentence()
    NMEA --> IDLE: non-printable byte or overflow → flush raw
```

Why this is needed: UBX binary payloads can contain `0x24` (`'$'`) and `0x0A`
(`'\n'`). The state machine tracks UBX frame length so those bytes are **never**
misinterpreted as the start of an NMEA sentence. UBX bytes are emitted
immediately and byte-exact.

### Output buffering

All emitted bytes go through:

```text
forwardByte() → queueByte() / queueBytes() → outBuf[1200] → flushOutput()
                                                              ├─ Serial.write()
                                                              └─ sendTcp()
```

`forwardChunk()` flushes at the end of each chunk, so USB and TCP receive the
same processed stream in order.

---

## 5. GGA sentence processing

`processNmeaSentence(raw, len)` runs only for complete NMEA lines (ending in
`\n`):

```mermaid
flowchart TD
    A["complete NMEA sentence"] --> B{"ends with '$' + GGA, ?"}
    B -->|"no"| R["forward raw unchanged"]
    B -->|"yes"| C["strip '*checksum', split by ','"]
    C --> D{"field count >= 10,<br/>quality 1..9,<br/>lat/lon/alt present?"}
    D -->|"no"| R
    D -->|"yes"| E["parse lat ddmm.mmmm + N/S<br/>lon dddmm.mmmm + E/W<br/>altitude (m)"]
    E --> F["apply EMA low-pass"]
    F --> G["format new lat/lon/alt<br/>rebuild other fields"]
    G --> H["recompute XOR checksum<br/>emit '$' + body + '*XX\r\n'"]
```

### GGA field layout and what changes

Typical sentence:

```text
$GNGGA,hhmmss.ss,ddmm.mmmmmm,N,dddmm.mmmmmm,E,fs,num,hdop,alt,M,geoid,M,age,ref*CS
```

| Index | Field | Action |
|---:|---|---|
| 0 | `$GNGGA` / talker | kept |
| 1 | UTC time | kept |
| **2** | **latitude** | **replaced with filtered value** |
| 3 | N/S | kept |
| **4** | **longitude** | **replaced with filtered value** |
| 5 | E/W | kept |
| 6 | fix quality (`0` invalid, `1` GPS, `2` DGPS, `4` RTK fixed, `5` RTK float) | kept; `0` resets filter |
| 7 | satellites used | kept |
| 8 | HDOP | kept |
| **9** | **altitude** | **replaced with filtered value** |
| 10 | altitude unit `M` | kept |
| 11–14 | geoid, age, reference | kept |

Checksum is recomputed as the XOR of every character between `$` and `*`.

### Coordinate conversion

```text
NMEA "2356.123456"  →  deg = 23, minutes = 56.123456
                       decimal degrees = 23 + 56.123456 / 60
```

`S` negates latitude, `W` negates longitude. Formatting back:

| Value | Format |
|---|---|
| Latitude | `%02d%09.6f` (ddmm.mmmmmm) |
| Longitude | `%03d%09.6f` (dddmm.mmmmmm) |
| Altitude | `%.3f` metres |

---

## 6. Low-pass filter math

Core block inside `processNmeaSentence()`:

```cpp
#define LPF_ALPHA 0.2f
#define LPF_MAX_GAP_MS 3000

uint32_t now = millis();
if (!lpfInit || (uint32_t)(now - lpfLastMs) > LPF_MAX_GAP_MS) {
  lpfLat = lat;
  lpfLon = lon;
  lpfAlt = alt;
  lpfInit = true;
} else {
  const double a = (double)LPF_ALPHA;
  lpfLat = a * lat + (1.0 - a) * lpfLat;
  lpfLon = a * lon + (1.0 - a) * lpfLon;
  lpfAlt = a * alt + (1.0 - a) * lpfAlt;
}
lpfLastMs = now;
```

This is a **first-order exponential moving average (EMA)** — a digital low-pass
filter, not a hardware RLC/RL circuit.

\[
y_k = \alpha\,x_k + (1-\alpha)\,y_{k-1}
\]

```mermaid
flowchart LR
    X["new measurement x_k"] --> M["× α (0.2)"]
    Y["previous filtered y_(k-1)"] --> N["× (1 − α) = 0.8"]
    M --> S["+"]
    N --> S
    S --> Y2["new filtered y_k"]
    Y2 -.->|"stored for next epoch"| Y
```

### Reset / initialisation rules

- First valid fix → output equals measurement (filter initialised).
- Gap since previous fix > `LPF_MAX_GAP_MS` (3 s) → re-initialise.
- Invalid fix (`quality = 0`), malformed fields, or NaN → forward raw GGA and set
  `lpfInit = false`, so the next valid fix restarts from its own value.

### Interpretation of `alpha`

| `LPF_ALPHA` | Behaviour |
|---:|---|
| 1.0 | no smoothing (pass-through) |
| 0.2 | moderate smoothing (default); ~4–5 epoch time constant at 1 Hz |
| 0.1 | heavier smoothing, more lag |
| 0.5 | light smoothing, less lag |

At 1 Hz, `α = 0.2` corresponds to an approximate time constant
`τ ≈ Δt / α ≈ 5 s`; smaller `α` lowers the cutoff frequency and increases lag.

### What is smoothed and what is not

| Data | Filtered? | Reason |
|---|---|---|
| NMEA GGA lat/lon/alt | **Yes** (when enabled) | position display/track smoothing |
| NMEA GGA other fields | No | must preserve time, fix quality, DOP, etc. |
| NMEA RMC/GSA/GSV | No | pass through byte-exact |
| UBX binary frames (`NAV-PVT`, `RAWX`, `SFRBX`, …) | No | binary/raw data must not be modified |
| TCP return path (UBX config / RTCM) | No | receiver input must be bit-exact |

---

## 7. Wi-Fi path and return channel

```mermaid
flowchart TD
    W["serviceWifiTransport()"] --> S{"WiFi configured & connected?"}
    S -->|"no"| R["retry every 10 s"]
    S -->|"yes"| B["start TCP server :9000 + mDNS xiao-f9p.local"]
    B --> C["accept one client (non-blocking)"]
    C --> D["outgoing bytes: sendTcp() same filtered stream"]
    C --> E["incoming TCP bytes → Gnss.write() → F9P RX1"]
```

- If the TCP client disconnects, the server automatically accepts the next one.
- `sendTcp()` closes the socket on a partial write so a slow/dead client cannot
  block the bridge.
- `secrets.h` is looked up first in this folder, then in
  `../esp32-f9p-bridge/secrets.h`. If neither exists, the sketch runs USB-only.

---

## 8. LED and health checks

| Condition | LED (GPIO21, active LOW) |
|---|---|
| Scanning baud | off |
| Locked and bytes received within 400 ms | solid ON |
| Locked but no recent data | slow blink (500 ms) |
| Link broken: >1500 bytes in 10 s and 0 valid frames | re-run `scanAndLock()` |

---

## 9. Configuration summary

| Macro | Default | Meaning |
|---|---:|---|
| `FORCE_BAUD` | `0` | `0` = auto-detect; otherwise fixed baud |
| `ENABLE_GGA_SMOOTHING` | `1` | `1` = smooth GGA; `0` = raw pass-through |
| `LPF_ALPHA` | `0.2f` | EMA weight (smaller = smoother) |
| `LPF_MAX_GAP_MS` | `3000` | Reset filter after this gap |

---

## 10. Testing checklist

1. Flash `esp32-f9p-bridge-lpf.ino` to the XIAO_ESP32S3 (USB CDC On Boot = Enabled).
2. Open USB or MRTKLIB Monitor and confirm NMEA GGA positions are smoother than
   the original sketch's output.
3. Set `ENABLE_GGA_SMOOTHING 0` and reflash to confirm the original byte-exact
   behaviour is restored.
4. Adjust `LPF_ALPHA` to compare noise reduction vs lag.
5. Keep `ENABLE_GGA_SMOOTHING 1` only for position-display testing; raw UBX
   observations and RTCM are unaffected.

### Limitations

- Smoothing only affects NMEA **GGA**. If your consumer uses UBX `NAV-PVT` for
  position, that message is still unsmoothed.
- The filter reduces short-term scatter but does **not** remove systematic
  biases (ionosphere, multipath, offset from the true antenna coordinate).
- It adds phase lag; for kinematic use use a larger `LPF_ALPHA`, and for RTK
  Fixed solutions consider disabling it or using a very large alpha.
