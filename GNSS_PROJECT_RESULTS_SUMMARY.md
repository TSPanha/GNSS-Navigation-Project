# ProjectGNSS results summary

**Screened multi-GNSS gave the best results in the December MATLAB experiment.** It computed a position at all 13,402 recorded epochs. On the 13,099 epochs where both modes had a valid solution, it reduced horizontal RMS from **66.00 m to 31.20 m** and 3D RMS from **114.28 m to 43.92 m**. Those errors are measured from the approximate coordinate in the RINEX header. The experiment establishes better repeatability and closer agreement with that coordinate, while absolute accuracy remains unverified. [MATLAB report](matlab_spp/SPP_analysis_report.md) · [Paired results](matlab_spp/output/paired_screened_comparison.csv)

## 1. What the project does

The project has three parts. A **ZED-F9P** receiver supplies live positions and raw satellite measurements. A **XIAO ESP32S3** bridges that stream over USB or Wi-Fi. **MRTKLIB** records the data, converts it to RINEX, and can calculate positions in post-processing. The **MATLAB** code independently estimates single-point positions from RINEX observations and broadcast navigation data. The November files demonstrate the recording and post-processing workflow. The December files contain the main GPS-only versus multi-GNSS experiment. [Bridge README](esp32-f9p-bridge/README.md) · [MRTKLIB workflow](mrtklib/END-TO-END-GUIDE.md)

## 2. December 8 MATLAB experiment

The recording covers **3 hours 43 minutes**, from **00:11:29.993 to 03:55:04.995 in GPS time**, at roughly one observation per second. There was one **14.997 s** gap, equivalent to about 14 missing samples. The 100% multi-GNSS availability figure refers to the epochs actually recorded. The nominal antenna coordinate was **23.103885441° N, 113.294646752° E**, at **37.345 m ellipsoidal height**. [Run log](matlab_spp/output/run_log.txt) · [MATLAB report](matlab_spp/SPP_analysis_report.md)

The solver estimates position independently at each epoch using **elevation-weighted least squares** on single-frequency pseudoranges. It applies broadcast orbit and clock corrections, Earth rotation during signal travel, and a Saastamoinen tropospheric correction. It uses a 10° elevation cutoff and gives higher-elevation observations more weight. The navigation header lacked coefficients for an ionospheric correction. The multi-GNSS run used **GPS, GLONASS, Galileo, and BeiDou**, with a separate clock term for each active system. All four QZSS navigation records were for J02 and flagged unhealthy, so QZSS contributed zero observations. [Main MATLAB script](matlab_spp/run_spp_analysis.m) · [Epoch solver](matlab_spp/solve_spp_epoch.m)

### Full-record results

| Solution | Valid epochs | Horizontal RMS | Horizontal 95th percentile | 3D RMS | Median PDOP | Median residual RMS |
|---|---:|---:|---:|---:|---:|---:|
| GPS, unscreened | 13,099 (97.74%) | 80.33 m | 163.04 m | 134.77 m | 2.82 | 13.37 m |
| GPS, screened | 13,099 (97.74%) | 66.00 m | 126.76 m | 114.28 m | 3.16 | 4.23 m |
| Multi-GNSS, unscreened | 13,402 (100%) | 59.42 m | 98.73 m | 105.97 m | 1.28 | 33.32 m |
| **Multi-GNSS, screened** | **13,402 (100%)** | **31.09 m** | **57.45 m** | **43.82 m** | **1.58** | **5.47 m** |

The 95th percentile is the error distance that about 95% of valid positions fell within. PDOP measures how strongly satellite geometry amplifies range errors. Residual RMS measures how closely the fitted position and clock terms reproduce the accepted pseudoranges. This distinction explains why screened GPS had a smaller median residual than screened multi-GNSS even though its positions scattered much more. [Summary CSV](matlab_spp/output/summary.csv) · [Comparison figure](matlab_spp/output/constellation_comparison.png)

### What improved, and where errors remained

- **The improvement holds at the same timestamps.** On the 13,099 common valid epochs, screened multi-GNSS lowered horizontal RMS by **52.73%**, 3D RMS by **61.57%**, and the horizontal 95th percentile from **126.76 m to 57.46 m**. Multi-GNSS also supplied positions for the **303** recorded epochs where GPS-only had no valid solution. [Paired results](matlab_spp/output/paired_screened_comparison.csv)
- **The largest precision gain was vertical.** Screened GPS had East, North, and Up standard deviations of **21.58, 45.89, and 90.30 m**. Screened multi-GNSS had **8.38, 17.10, and 25.38 m** over its full record. Its mean position remained **1.55 m east, 24.53 m north, and 17.58 m above** the nominal reference. The scatter measures repeatability around each solution’s mean. The mean offset may combine reference-coordinate uncertainty, multipath, atmospheric delays, and modelling errors. [GPS ENU plot](matlab_spp/output/gps_enu_errors.png) · [Multi-GNSS ENU plot](matlab_spp/output/multi_enu_errors.png)
- **Large outliers survived screening.** GPS had **1,106** valid epochs over **100 m** horizontally, with a maximum of **631.0 m**. Multi-GNSS had **22**, with a maximum of **163.6 m**. At the worst GPS epoch, PDOP was **23.48** and the solver had too little measurement redundancy to validate an exclusion. The screened solutions used a median of **6 GPS satellites** and **21 multi-GNSS satellites**. [GPS epoch data](matlab_spp/output/gps_epochs.csv) · [Multi-GNSS epoch data](matlab_spp/output/multi_epochs.csv)

### Why screening mattered

Screening reduced full-record horizontal RMS by **17.84% for GPS** and **47.67% for multi-GNSS**. Median PDOP increased in both modes because removing satellites weakened the geometry. The improvement in position despite that higher PDOP shows how strongly inconsistent pseudoranges affected the fit. The screen removed at least one observation at **44.13% of valid GPS epochs** and **94.99% of multi-GNSS epochs**. In multi-GNSS, the most frequent exclusions included **G29, R12, R07, R08, and C06**. The high rate reflects how frequently observations disagreed with the model and the other measurements. The project used a heuristic consistency check, so a rejection count alone cannot establish a satellite fault or provide an integrity guarantee. [GPS quality plot](matlab_spp/output/gps_quality.png) · [Multi-GNSS quality plot](matlab_spp/output/multi_quality.png) · [Rejection counts](matlab_spp/output/rejection_counts.csv)

Three examples explain the main corrections:

1. **GPS G26, epoch 20.** The weak G26 measurement pushed the unscreened solution **172.0 m above** the nominal reference. G13 had the largest fitted residual, but removing it worsened the vertical result to **218.1 m above**. Testing alternative exclusions identified G26. Removing it brought the result to **9.25 m below** the reference and cut residual RMS from **19.84 m to 0.12 m**.
2. **GLONASS R06 and R11, epoch 1.** The 24-satellite multi-GNSS solution had PDOP **1.40** and an Up error of **+113.30 m**. After excluding R06 and R11, PDOP rose to **2.11**, but the Up error fell to **−8.23 m** and residual RMS dropped from **33.14 m to 1.91 m**. A later case required testing three exclusions together because individual removals left the fit inconsistent.
3. **BeiDou C07 near the end of the session.** During development, extrapolating its broadcast ephemeris for **3.86 hours** produced a diagnostic residual of roughly **−2.7 km**. The final run limited BeiDou ephemeris age to **one hour**, eliminating the late-session ramp documented in the report. The project also corrected an earlier transmission-time calculation that applied the receiver clock bias when evaluating the satellite’s orbit. [Diagnostics in the MATLAB report](matlab_spp/SPP_analysis_report.md)

## 3. November receiver and MRTKLIB results

The **November 29** recording `rovr_333k.ubx` yielded **1,845 receiver-reported GGA positions** from **10:51:56 to 11:22:41 UTC**. All were standalone fixes. The median coordinate was approximately **23.10393183° N, 113.29465333° E**, with **0.77 HDOP** and **20.5 m ellipsoidal height**. RINEX conversion reported **1,827 observation epochs and 61 navigation records**. [Receiver position CSV](mrtklib/workspace/positions.csv) · [RINEX conversion log](mrtklib/workspace/rinex/convert.log)

| November 29 output | Positions | Median satellites | Median ellipsoidal height |
|---|---:|---:|---:|
| Receiver GGA | 1,845 | 12 | 20.5 m |
| MRTKLIB GPS-only | 1,827 | 7 | 33.8 m |
| MRTKLIB multi-GNSS | 1,827 | 23 | 87.8 m |

Both MRTKLIB outputs were marked **`Q=5`**, meaning single-point solutions. Matching them to receiver GGA by UTC second gave median horizontal differences of approximately **33.8 m for GPS-only** and **34.1 m for multi-GNSS**. Multi-GNSS used more satellites but differed more from the receiver in height. The receiver positions provide a comparison, and these files contain no surveyed reference to establish which result was closest to the antenna’s true position. The multi-GNSS processing log also records a BeiDou configuration warning whose effect was not isolated in the saved outputs. [GPS-only solution](mrtklib/workspace/solutions/rovr_gps.pos) · [Multi-GNSS solution](mrtklib/workspace/solutions/rovr.pos) · [Processing log](mrtklib/workspace/solutions/post.log)

I also decoded the later `rovr_333n.ubx` recording, which contained **2,477 GGA fixes and 2,477 raw measurement epochs** from **13:07:33 to 13:48:49 UTC**. The short `output.ubx` capture contained **171 fixes and 171 raw measurement epochs**. Both included broadcast navigation frames. The data-folder guide documents a separate November 30 run with **427 standalone fixes**. Its named recording is outside the files available in this workspace. [Later recording](mrtklib/workspace/rtlog/2026/333/rovr_333n.ubx) · [Short capture](mrtklib/workspace/output.ubx) · [Data-folder guide](mrtklib/DATA-FOLDER-README.md)

## What I verified

I cross-checked the December report against the saved summary and run log, and independently recomputed the paired horizontal RMS, screened outlier counts, and satellite rejection totals from the epoch CSVs. I also calculated the November receiver-versus-MRTKLIB differences from the saved position files. The December source RINEX files were referenced through a Windows/WSL path and were absent from this workspace, so the review uses the saved outputs without a fresh MATLAB solve.
