# GNSS Startup Guide — plug in → record → read your data

**Hardware:** ZED-F9P → XIAO ESP32S3 → USB cable → your PC (COM4)
**Software:** Docker Desktop + Chrome + the `mrtklib-web-ui` container (already set up)

The whole idea in one line: **Chrome reads COM4, Docker decodes it, and a file is written on your PC.**

---

## Step 1 — Plug in the hardware

1. F9P wiring (already done, just check): `TX1 → D7`, `RX1 → D6`, `GND → GND`, antenna connected.
2. USB cable from XIAO to PC. Windows shows **COM4**.
3. Close Arduino Serial Monitor or anything else using COM4 — **only one program may own the port.**

## Step 2 — Start Docker

1. Open **Docker Desktop**, wait until it says running.
2. Start the container (PowerShell):

```powershell
docker start mrtklib-web-ui
```

## Step 3 — Open the web page

In **Chrome**, go to:

```
http://localhost:8080
```

Keep this tab open the whole time. **Closing the tab stops the data flow** (files already saved are safe).

## Step 4 — Tell it where to save

Click **Streams** (top right), then fill in Stream 1:

| Field | Value to choose / paste |
|---|---|
| Input | `Browser serial`, `115200 baud` |
| Output 1 | `File` → `/workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T` |
| Output 2 *(optional, only for live graphs)* | `TCP Server` → `:9001` |

The odd-looking path is automatic: `%Y` = year, `%n` = day of year, `%H` = hour code.
It just means "a new folder per day, a new file per hour". `/workspace` is your own
Windows folder `ProjectGNSS\mrtklib\workspace`.

## Step 5 — Start recording

1. Click **Start Stream 1**.
2. In the popup choose **USB JTAG/serial debug unit (COM4)** → **Connect**.
3. Status becomes **RUNNING**, and the Messages table fills with `GNGGA`, `RXM-RAWX`, `RXM-SFRBX`.

✅ **You are now recording.** Nothing else to do — let it run.

## Step 6 — Check that the file is really growing

Your data lands here (paste into Explorer):

```
E:\Master Degree\Term 1\Satelilite Navigation and Positioning Technology\ProjectGNSS\mrtklib\workspace\rtlog
```

Open the year/day folder and watch `rovr_….ubx` — its size should increase every few seconds
(roughly 4–5 KB per second ≈ 16 MB per hour).

*Optional live view:* **Monitor → Stream 1 → Input type `Streams` → Relay output `Stream 1 · :9001` → Start.**
You get position, sky plot and SNR. Needs Output 2 from Step 4.

## Step 7 — Stop recording

**Streams → Stop Stream 1.** The file stays on disk. Done.

## Step 8 — Read your data

PowerShell, from the `ProjectGNSS` folder (change the file name to yours):

```powershell
python mrtklib\read_gnss_log.py "mrtklib\workspace\rtlog\2026\333\rovr_333k.ubx" --csv mrtklib\workspace\positions.csv
```

You get a summary on screen plus **positions.csv** — open it in Excel.
Columns: UTC time, latitude, longitude, fix quality, satellites, HDOP, altitudes.

Quality `1` = single point (metres), `4` = RTK FIXED (centimetres), `5` = RTK FLOAT.
Without a correction feed you will always see `1` — that is normal.

*Optional, for RTK/PPP later:* convert the same file to RINEX inside Docker:

```powershell
docker exec mrtklib-web-ui sh -lc "mrtk convert -r ubx -ti 1 -o /workspace/rinex/rovr.obs -n /workspace/rinex/rovr.nav /workspace/rtlog/2026/333/rovr_333k.ubx"
```

*Optional, one step further:* re-compute positions offline into `solutions\rovr.pos`:

```powershell
docker exec mrtklib-web-ui sh -lc "mrtk post -p 0 -sys G -u -t -o /workspace/solutions/rovr.pos /workspace/rinex/rovr.obs /workspace/rinex/rovr.nav"
```

`-p 0` means single-point (no base station). **Do not omit it** — the default mode
expects a base station and fails with `station pos computation`.
Offline results are noisier than the receiver's own NMEA solution until you record
longer and add proper settings/corrections, so use `positions.csv` for everyday plots.

---

## Next time (30-second version)

1. Plug in, close other COM4 users.
2. `docker start mrtklib-web-ui`
3. Chrome → `localhost:8080` → **Streams** → **Start Stream 1** → COM4 → Connect.
4. When finished: **Stop Stream 1**, then run the reader script.

Your settings are remembered by the page, so usually it's just Start → Connect → Stop.

## If something goes wrong

| Symptom | Cause → fix |
|---|---|
| Can't pick COM4 / port busy | Another program holds it. Close Arduino Serial Monitor or a second stream. |
| `Cannot open device/file` | You used `Serial / ttyUSB0`. Use **Browser serial** instead — Windows COM ports cannot be passed into this container. |
| Bytes arriving but garbage / UNDECODED | Baud mismatch. The XIAO firmware auto-detects; keep **115200** in the web page. |
| No data at all | Check the Chrome tab wasn't reloaded, then Stop → Start the stream and pick COM4 again. |
| Page won't open | Docker Desktop or the container is stopped → repeat Step 2. |
| Quality never becomes FIXED | No RTCM corrections connected. Single point is expected; RTK needs an NTRIP/base feed. |

More detail on formats and fields: `mrtklib\DATA-GUIDE.md`.
Docker maintenance: `mrtklib\README.md`.
