# 📂 Your GNSS Data Folder — START HERE

Location (Ubuntu): `/GNSSSYSUdata`
Location (Windows): paste into Explorer → `\\wsl$\Ubuntu-24.04\GNSSSYSUdata`

## What's inside

| Folder | What it is | How to look at it |
|---|---|---|
| `rtlog/` | **Raw recordings** straight from your module (`.ubx` + `.tag`), auto-sorted by year/day | You normally don't open these — they're the "master tapes" |
| `csv/` | **Position tables** — the easiest file to use | Double-click → opens in **Excel** |
| `rinex/` | Standard GNSS format (`.obs` measurements, `.nav` satellite orbits) | For other software (RTKLIB, Emlid Studio…) |
| `solutions/` | Computed positions (`.pos`, plain text) | Notepad / VS Code |

## Your first processed recording (30 Nov 2026)

- **File:** `rtlog/2026/334/rovr_334b_2.ubx` (~2 MB)
- **Duration:** 01:40 → 01:48 UTC (about 8 minutes)
- **427 position fixes**, 1 per second
- **Where you were:** ≈ 23.10393 N, 113.29466 E
- **Quality:** SINGLE (normal, metre-level — no base station yet)

### The one file you'll use most

`csv/rovr_334b_2.csv` — one row per second:

| Column | Meaning |
|---|---|
| `utc_time` | time of the fix (UTC) |
| `lat`, `lon` | your position in degrees |
| `quality` | 1 = SINGLE |
| `num_sats` | satellites used |
| `hdop` | lower = better geometry (< 1 is good) |
| `altitude_m` | height above mean sea level |

## Turn a NEW recording into CSV / RINEX / solution

Full commands are in **`GNSS-COMPLETE-GUIDE.md` (Part 5)** — same steps I used here.
New raw recordings always land in `rtlog/` automatically when you press **Start Stream 1**.

💡 Tip: in Windows Explorer, right-click `\\wsl$\Ubuntu-24.04\GNSSSYSUdata` → **Pin to Quick access**, so your data is always one click away.
