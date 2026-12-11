# MRTKLIB on Ubuntu (WSL) + Docker — Beginner Guide

**Your data now flows like this (no Chrome serial needed):**

```
ZED-F9P → XIAO ESP32S3 → USB → usbipd → Ubuntu /dev/ttyACM0
        → Docker container → mrtk relay
             ├─ saves .ubx log in Ubuntu home   (your recording)
             └─ TCP :9001 → Monitor page        (your live view)
```

- Web page: <http://localhost:8080>
- Repository (cloned): `/home/ponareaysr/mrtklib-docker-ui`
- **Your recordings:** `/home/ponareaysr/mrtklib-docker-ui/workspace/rtlog/<year>/<day>/`
- Old Windows recordings are untouched in `ProjectGNSS\mrtklib\workspace\rtlog`.

---

## 1. Every time you start (3 steps)

### Step 1 — Give the USB device to Ubuntu (Windows Terminal)

```powershell
usbipd list                        # find the XIAO busid (usually 1-4)
usbipd attach --wsl --busid 1-4
```

> First time only, if it says "not shared": `usbipd bind --busid 1-4` (administrator).
> **Do not press RESET on the XIAO while attached** — it disconnects the USB.
> COM4 disappears from Windows while attached. That is normal.

### Step 2 — Start the container (Ubuntu)

```bash
cd /home/ponareaysr/mrtklib-docker-ui
docker compose up -d --no-build
docker compose ps        # wait for (healthy)
```

### Step 3 — Start recording in the web page

Open <http://localhost:8080> → **Streams** → set **Stream 1** exactly like this:

| Field | Type | Value |
|---|---|---|
| Input | `Serial` | `ttyACM0:115200` |
| Output 1 | `File` | `/workspace/rtlog/%Y/%n/rovr_%n%H.ubx::T` |
| Output 2 | `TCP Server` | `:9001` |

Click **Start Stream 1** → status **RUNNING** = you are recording. ✅

**Two things that caused your earlier ERROR (now fixed):**

1. **Output 2 must be type `TCP Server`, not `File`.** If it is `File` with `:9001`, the server answers *403 Forbidden* because `:9001` is not a real file path.
2. Keep the input as plain `ttyACM0:115200`. The page adds `serial://` by itself; if you type `serial://` too, it becomes doubled and fails.

### Optional — live view

**Monitor** → Stream 1 → Input type `Streams`, Relay output `:9001` → **Start Stream 1**.
Status **RECEIVING** + coordinates = live data from your module.

---

## 2. Where is my data? How do I open it from Windows?

The file is written **inside Ubuntu**, not on your Windows drive.

Ubuntu path example:

```
/home/ponareaysr/mrtklib-docker-ui/workspace/rtlog/2026/334/rovr_334b.ubx
```

From Windows Explorer, copy this into the address bar:

```
\\wsl$\Ubuntu-24.04\home\ponareaysr\mrtklib-docker-ui\workspace\rtlog
```

- `.ubx` = raw bytes from your module (NMEA + UBX).
- `.ubx.tag` = small sidecar file with time tags for each epoch.
- `rovr` = rover, `334` = day-of-year, letter = hour code (it may differ from your PC clock — that's fine).
- If you restart recording in the same hour, the page creates `rovr_334b_2.ubx`, `_3`, … so old files are **never overwritten**.

---

## 3. Read the data

### Quick check / positions CSV (from Ubuntu)

```bash
python3 "/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/read_gnss_log.py" \
  /home/ponareaysr/mrtklib-docker-ui/workspace/rtlog/2026/334/rovr_334b.ubx --csv \
  /home/ponareaysr/mrtklib-docker-ui/workspace/positions.csv
```

### RINEX + single-point solution (inside the container)

```bash
cd /home/ponareaysr/mrtklib-docker-ui
docker compose exec mrtklib-web-ui mrtk convert \
  -ti 1 /workspace/rtlog/2026/334/rovr_334b.ubx -o /workspace/rovr.obs -n /workspace/rovr.nav
docker compose exec mrtklib-web-ui mrtk post -p 0 \
  /workspace/rovr.obs -n /workspace/rovr.nav -o /workspace/rovr.pos
```

(`-p 0` = single point, no base station. Without RTCM corrections your result stays **SINGLE**, a few metres.)

---

## 4. When you finish

1. Web page → **Streams → Stop Stream 1** (this closes the log file cleanly).
2. Give COM4 back to Windows (Windows Terminal):

```powershell
usbipd detach --busid 1-4
```

3. Optional, stop the container (your files stay on disk):

```bash
cd /home/ponareaysr/mrtklib-docker-ui && docker compose down
```

More USB details: see `USBIPD-NOTES.md`.

---

## 5. If something doesn't work

| Symptom | What to do |
|---|---|
| `Cannot open device` | `usbipd list` — is it **Attached**? If not, `usbipd attach --wsl --busid 1-4`. |
| ERROR right after Start | Check Output 2 type = `TCP Server` (not File); input = plain `ttyACM0:115200`. |
| No data / 0 bytes | Re-attach the device, then Stop and Start Stream 1 again. |
| Device vanished after pressing RESET | Normal — attach again. |
| Page won't open | `docker compose ps` → `docker compose up -d --no-build`. |
| Want the old Windows setup back | `docker start mrtklib-web-ui` (old container is kept, but stop the new one first: same port 8080). |
