# MRTKLIB Web UI — local runbook

Containerised MRTKLIB (v0.7.17) with a browser front-end, running on Docker Desktop (WSL2 backend).

- **URL:** http://localhost:8080
- **Container:** `mrtklib-web-ui`
- **Image:** `hatognss/mrtklib-docker-ui:0.4.9-alpha` (also on `ghcr.io/h-shiono/mrtklib-docker-ui`)
- **Restart policy:** `unless-stopped` — starts automatically with Docker Desktop

## Folder layout

| Host (this machine) | Container | Access | Purpose |
|---|---|---|---|
| `...\ProjectGNSS\mrtklib\data` | `/data` | read-only | RINEX obs/nav, SBF/UBX logs, correction files — drop inputs here |
| `...\ProjectGNSS\mrtklib\workspace` | `/workspace` | read-write | Solution `.pos`, presets, `rtlog/` raw logs, converted RINEX |

Conversion output always lands in `/workspace`, never in `/data`.

## Everyday commands

```powershell
docker ps --filter name=mrtklib-web-ui          # status
docker logs -f --tail 50 mrtklib-web-ui         # live log
docker stop mrtklib-web-ui                      # stop
docker start mrtklib-web-ui                     # start again
docker exec -it mrtklib-web-ui bash             # shell inside (mrtk, crx2rnx, rnx2crx)
```

Recreate from scratch (e.g. after changing ports or mounts):

```powershell
$b = 'E:\Master Degree\Term 1\Satelilite Navigation and Positioning Technology\ProjectGNSS\mrtklib'
docker rm -f mrtklib-web-ui
docker run -d --name mrtklib-web-ui -p 8080:8000 `
  --mount "type=bind,source=$b\workspace,target=/workspace" `
  --mount "type=bind,source=$b\data,target=/data,readonly" `
  -e PUID=1000 -e PGID=1000 --restart unless-stopped `
  hatognss/mrtklib-docker-ui:0.4.9-alpha
```

## Upgrading

```powershell
docker pull hatognss/mrtklib-docker-ui:latest
docker rm -f mrtklib-web-ui      # then re-run the docker run block above with the new tag
```

`/workspace` (presets, results) survives the swap because it is a bind mount.

## Windows / WSL2 specifics

- **USB serial does not pass through.** Docker Desktop runs containers in its own
  `docker-desktop` WSL distro, so `--device=/dev/ttyUSB0` from `Ubuntu-24.04`
  is not visible. Use **Browser serial** (Streams or Monitor page) in Chrome or
  Edge — the page opens COM port on Windows itself and forwards the bytes to the
  server. This works for `mrtk relay` and Monitor immediately.
- To run an unattended long `mrtk run` off a physical receiver you need real
  device access: either install `docker-ce` natively inside `Ubuntu-24.04` and
  attach the receiver with `usbipd-win`, or run the container on a Linux SBC.
- 8 GB is allocated to WSL — fine for post-processing; very long PPP-AR batches
  benefit from raising `memory=` in `C:\Users\USER\.wslconfig`.
- Correction downloads (QZSS L6D/L6E) need no credentials. IGS products need
  NASA Earthdata login, GSI CORS needs GSI login — set them under Tools → Data
  Downloader, or mount a `.netrc` at `/home/mrtk/.netrc`.

## First-run path for a post-processing demo

1. Copy `*MO.rnx` / `*MN.rnx` (or `.crx`, `.gz`, `.Z`) into `mrtklib\data`.
2. **Post Processing** → Mode `Static` or `PPP-Static`, set Rover obs + nav paths
   under `/data`.
3. **Conversion** tab first if the input is raw SBF/UBX or Hatanaka `.crx`.
4. Run, then open the Result Viewer (2D rings / map / LLH-XYZ-NMEA auto-detect).
5. Presets are saved to `/workspace/presets/` — reuse them for the report figures.
