# Single Point Positioning with MATLAB

## GPS-only and multi-GNSS analysis of the 2026 day-342 dataset

## 1. Purpose of this work

This project implements and evaluates **Single Point Positioning (SPP)** from RINEX observation and broadcast-navigation data. Two positioning modes are calculated independently at every observation epoch:

1. **GPS-only SPP**, using GPS C1C pseudoranges.
2. **Multi-GNSS SPP**, supporting matching observations from GPS, GLONASS, Galileo, BeiDou, and QZSS, subject to observation and healthy-ephemeris availability.

Both modes are evaluated in two forms:

- **Unscreened weighted least squares (WLS)**, which uses all accepted measurements.
- **WLS with residual screening**, which tests suspicious measurements and excludes one or more inconsistent satellites when enough redundancy exists.

The main questions are:

- How is an SPP position calculated from pseudoranges and broadcast ephemerides?
- How repeatable are the computed positions?
- How large are the errors relative to the coordinate supplied in the RINEX header?
- How do satellite geometry, satellite count, and measurement residuals affect the solution?
- Does multi-GNSS improve the result, and when can it make the result worse?
- What unexpected behaviour occurred, and how was it addressed?

The implementation is self-contained MATLAB. It does not call a ready-made GNSS positioning function and does not require the Mapping Toolbox.

---

## 2. Dataset and reference coordinate

### 2.1 Input files

| Item | Value |
|---|---|
| Observation file | `office-data-from-gnss-rovr_342a.obs` |
| Navigation file | `office-data-from-gnss-rovr_342a.nav` |
| RINEX version | 3.04 |
| Observation type | Mixed GNSS |
| Marker | `ZEDF9P` |
| First observation | 2026-12-08 00:11:29.993, GPS time label |
| Last observation | 2026-12-08 03:55:04.995, GPS time label |
| Nominal sampling interval | 1 s |
| Number of parsed epochs | 13,402 |
| Observation duration | Approximately 3.726 hours |
| MATLAB version used | R2026a |

The files are read from:

```text
\\wsl.localhost\Ubuntu-24.04\GNSSSYSUdata\official\rinex\2026\342
```

The original RINEX files are not modified.

The epoch-time check found 13,395 intervals of 1.000 s and five of 1.001 s (normal timestamp rounding). There is one 14.997 s gap after epoch 2324 at 00:50:12.994, corresponding to approximately 14 missing 1 Hz epochs. No positions are interpolated across this gap.

### 2.2 Observation selections

| Constellation | RINEX system letter | Pseudorange selected |
|---|---:|---|
| GPS | G | C1C |
| GLONASS | R | C1C |
| Galileo | E | C1C |
| BeiDou | C | C2I |
| QZSS | J | C1C |

Although several carriers, Doppler observables, and additional codes are present, this experiment is deliberately a **single-frequency pseudorange SPP** implementation. Carrier-phase ambiguity resolution and RTK are outside its scope.

The navigation file contains the following records:

| System | Navigation records | Satellites with ephemerides |
|---|---:|---:|
| GPS | 27 | 16 |
| GLONASS | 58 | 12 |
| Galileo | 107 | 11 |
| BeiDou | 50 | 16 |
| QZSS | 4 | 1 |

A satellite observation is used only when a healthy, sufficiently recent matching ephemeris is available. In particular, observing a satellite ID does not guarantee that its navigation message exists in the file.

The four QZSS records are all for J02 and have the health flag set to 1. They are therefore rejected by the health check. QZSS is supported by the software, but **the effective multi-GNSS results in this dataset contain GPS, GLONASS, Galileo, and BeiDou only**. No BeiDou GEO satellite was observed in the selected measurements.

### 2.3 Nominal reference coordinate

The observation header contains:

```text
APPROX POSITION XYZ
X = -2321205.2521 m
Y =  5391164.7615 m
Z =  2487320.0960 m
```

Conversion to WGS-84 geodetic coordinates gives approximately:

| Quantity | Value |
|---|---:|
| Latitude | 23.103885441° N |
| Longitude | 113.294646752° E |
| Ellipsoidal height | 37.345 m |

This coordinate is used as the **nominal reference** for ENU error plots, bias, and RMSE.

**Important limitation:** `APPROX POSITION XYZ` is not necessarily a surveyed antenna coordinate. Therefore, the resulting RMSE is strictly **error relative to the RINEX nominal coordinate**, not a guaranteed measure of absolute accuracy. Standard deviation and scatter around the estimated mean are the more reliable precision indicators when no independent ground truth is available.

---

## 3. SPP principle

### 3.1 What a pseudorange represents

A GNSS pseudorange is similar to a geometric receiver–satellite distance, but it also contains clock and atmospheric errors. A simplified observation equation for satellite \(i\) is

\[
P_i = \rho_i + c\,\delta t_r - c\,\delta t^i + I_i + T_i + \varepsilon_i,
\]

where:

- \(P_i\) is the measured pseudorange in metres;
- \(\rho_i\) is the true geometric distance in metres;
- \(c\) is the speed of light;
- \(\delta t_r\) is the receiver clock offset;
- \(\delta t^i\) is the satellite clock correction;
- \(I_i\) is ionospheric delay;
- \(T_i\) is tropospheric delay;
- \(\varepsilon_i\) contains measurement noise, multipath, and unmodelled errors.

The geometric range is

\[
\rho_i = \sqrt{(X^i-X_r)^2+(Y^i-Y_r)^2+(Z^i-Z_r)^2}.
\]

For one GNSS constellation, the four main unknowns are

\[
\mathbf{x} = [X_r, Y_r, Z_r, b_r]^T,
\]

where \(b_r=c\delta t_r\) is the receiver clock bias expressed in metres. The clock must be estimated because even a small timing error corresponds to a large distance: \(1\,\mu\text{s}\) is approximately 300 m.

### 3.2 Why multi-GNSS needs additional clock states

Different constellations can have different system-time offsets and receiver hardware biases. The multi-GNSS solver therefore estimates a separate clock/inter-system-bias state for every constellation actually used at an epoch:

\[
\mathbf{x} = [X_r,Y_r,Z_r,b_G,b_R,b_E,b_C,b_J]^T.
\]

If a constellation is absent at an epoch, its state is omitted for that solution. This avoids an unobservable column in the least-squares matrix. With \(S\) active constellations there are \(3+S\) unknowns; this implementation requires at least \(4+S\) accepted satellites so that the epoch has at least one redundant observation.

These states should not all be interpreted as pure physical receiver clock offsets. Non-GPS states also absorb inter-system time and code-bias differences.

---

## 4. From an observation epoch to a position

The processing flow is:

```text
RINEX observation and navigation files
                |
                v
       Parse epochs and ephemerides
                |
                v
  Select pseudoranges and healthy ephemerides
                |
                v
 Estimate signal transmission time for each satellite
                |
                v
 Calculate satellite position and satellite clock
                |
                v
 Apply Earth-rotation, clock, group-delay and tropospheric terms
                |
                v
 Form linearized pseudorange equations
                |
                v
 Iterative elevation-weighted least squares
                |
                v
 Residual screening with alternative satellite subsets
                |
                v
 ECEF position, ENU errors, residuals, satellite count and DOP
                |
                v
 Statistics, tables and figures
```

### 4.1 Signal transmission time

The pseudorange first estimates the signal travel time:

\[
\tau_i \approx \frac{P_i}{c}.
\]

The transmission time is initialized from the observation epoch tag, not from the receiver-clock-corrected reception time:

\[
t^{i,(0)}_{tx}=t_{epoch}-\frac{P_i}{c},
\qquad
t^{i,(m+1)}_{tx}=t_{epoch}-\frac{P_i}{c}-\delta t^i(t^{i,(m)}_{tx}).
\]

The satellite clock correction is evaluated at transmission time and iterated twice. Separately, the estimated receiver clock refines the reception time used for the geometric travel time and Sagnac rotation:

\[
t_{rx}=t_{epoch}-\frac{b_G}{c},
\qquad
\tau_{geo}=t_{rx}-t^i_{tx}.
\]

Keeping these two time calculations separate is essential: subtracting the receiver clock bias when calculating transmission time would incorrectly move the satellite along its orbit. The correction is necessary because the satellite moves while its signal travels to the receiver.

### 4.2 GPS, Galileo, BeiDou, and QZSS satellite positions

These systems use Keplerian broadcast ephemerides with harmonic corrections. For each satellite, the implementation:

1. Computes semi-major axis \(A=(\sqrt{A})^2\).
2. Computes corrected mean motion \(n=\sqrt{\mu/A^3}+\Delta n\).
3. Computes elapsed time from the ephemeris reference epoch \(t_k=t-t_{oe}\), with week crossover handling.
4. Computes mean anomaly \(M=M_0+nt_k\).
5. Solves Kepler's equation iteratively for eccentric anomaly \(E\):

\[
M=E-e\sin E.
\]

6. Computes true anomaly and the argument of latitude.
7. Applies the \(C_{uc},C_{us},C_{rc},C_{rs},C_{ic},C_{is}\) harmonic corrections.
8. Computes the corrected orbital radius, inclination, and ascending node.
9. Rotates the orbital-plane position into ECEF coordinates.

The closest healthy ephemeris within four hours is used for GPS, Galileo, and QZSS. BeiDou is limited to one hour because the investigation below showed that long extrapolation of its hourly ephemerides could create large pseudorange inconsistencies.

### 4.3 GLONASS satellite positions

GLONASS navigation messages contain position, velocity, and acceleration rather than the same Keplerian parameter set. The implementation numerically integrates the GLONASS equations of motion with a fourth-order Runge–Kutta method and a maximum integration step of 60 s.

The force model includes:

- Central Earth gravity.
- The \(J_2\) oblateness term.
- Earth-rotation terms in the GLONASS coordinate model.
- Broadcast acceleration components.

The closest healthy GLONASS record within one hour is used. Small PZ-90/ITRF frame differences are not separately transformed in this metre-level experiment.

### 4.4 Satellite clock and relativistic corrections

For Keplerian systems, the broadcast polynomial is evaluated as

\[
\delta t^i = a_{f0}+a_{f1}(t-t_{oc})+a_{f2}(t-t_{oc})^2+\Delta t_{rel}.
\]

The relativistic term is

\[
\Delta t_{rel} = F e \sqrt{A}\sin E,
\qquad F=-4.442807633\times10^{-10}\ \text{s}/\sqrt{\text{m}}.
\]

Group-delay terms are applied for the selected single-frequency codes:

- GPS and QZSS: broadcast TGD.
- BeiDou B1I: TGD1.
- Galileo E1: the broadcast E1/E5b BGD field. All 107 Galileo records in this file have data-source flag 517, identifying the relevant I/NAV E1-B/E5b-I source, so this is the applicable field for the selected records.

GLONASS uses its broadcast clock-bias and frequency-offset fields.

### 4.5 Earth rotation during signal travel: the Sagnac correction

The satellite position is computed at transmission time, while the receiver position is estimated at reception time. Earth rotates during this interval. The satellite coordinates are therefore rotated into the reception-time ECEF frame before calculating the geometric range.

Omitting this correction can produce metre-level to much larger systematic errors, depending on geometry and processing choices.

### 4.6 Tropospheric correction

A Saastamoinen zenith-delay model with an elevation mapping function is used. It assumes standard atmospheric conditions and 50% relative humidity because no meteorological observations were supplied.

Tropospheric delay increases strongly at low elevation because the signal travels through a longer atmospheric path.

### 4.7 Why ionospheric correction is not applied

The navigation header contains no broadcast ionospheric correction coefficients. Consequently, this implementation does **not** invent Klobuchar parameters and does not claim to remove the ionosphere.

Residual ionospheric delay remains an error source, especially for a single-frequency solution. A future improvement is to form a dual-frequency ionosphere-free pseudorange combination or to use an external ionospheric product, with careful treatment of the associated code biases.

---

## 5. Iterative weighted least squares

### 5.1 Linearized observation equation

Let the unit vector from the receiver to satellite \(i\) be

\[
\mathbf{e}_i = \frac{\mathbf{r}^i-\mathbf{r}_r}{\rho_i}.
\]

After applying the satellite clock and tropospheric terms, the measured-minus-predicted pseudorange is approximated by

\[
v_i = -\mathbf{e}_i^T\Delta\mathbf{r}_r + \Delta b_s + \text{remaining error},
\]

where \(b_s\) is the clock state for the constellation of satellite \(i\).

Each satellite therefore contributes one row to the design matrix:

\[
\mathbf{H}_i =
\begin{bmatrix}
-e_{x,i} & -e_{y,i} & -e_{z,i} & \text{clock-column entries}
\end{bmatrix}.
\]

### 5.2 Elevation weighting

A 10° elevation cutoff is applied. Remaining measurements are weighted by

\[
w_i = \sin^2(\text{elevation}_i).
\]

This gives lower-elevation observations less influence because they are generally more affected by atmospheric delay, multipath, and obstruction.

The iterative update is

\[
\Delta\mathbf{x}=
(\mathbf{H}^T\mathbf{W}\mathbf{H})^{-1}
\mathbf{H}^T\mathbf{W}\mathbf{v},
\qquad
\mathbf{x}\leftarrow\mathbf{x}+\Delta\mathbf{x}.
\]

The solver starts at the RINEX nominal coordinate independently at every epoch. It does not force temporal smoothness or use the previous epoch as a position constraint. At most ten iterations are allowed, with convergence thresholds of \(10^{-4}\) m for position and \(10^{-3}\) m for the clock-state increments.

---

## 6. Residual screening and why it is necessary

### 6.1 Post-fit residual

After convergence, the residual is the measured pseudorange minus the reconstructed pseudorange:

\[
r_i=P_i-\widehat{P}_i.
\]

Small residuals do not prove that a position is absolutely accurate, but very large or inconsistent residuals are a warning that a measurement or model may be faulty. Reported residual RMS values are **unweighted** post-fit RMS values; elevation weights are used for position estimation but are not allowed to hide a large residual in the quality statistic.

### 6.2 Screening rule used here

The implementation first estimates a robust residual scale:

\[
\widehat{\sigma}_r = 1.4826\,\operatorname{median}
\left|r_i-\operatorname{median}(r)\right|.
\]

Screening is triggered when the largest absolute residual exceeds

\[
r_{limit}=\min\left(30,\ \max\left(15,\ 3\widehat{\sigma}_r\right)\right)\ \text{m}.
\]

When triggered, the solver tests exclusion of each of the **three satellites with the largest absolute residuals**, one at a time. It retains the exclusion that produces the greatest post-fit RMS reduction, provided:

- the RMS reduction is at least 10%;
- enough satellites remain for position, clock states, and redundancy;
- the reduced solution still converges.

If the best single-satellite trial still exceeds the residual threshold, simultaneous faults may be masking one another. Provided sufficient redundancy remains, the solver therefore also tests **joint exclusion of the same three largest-residual candidates**. The joint subset is accepted only if it improves on the best single-satellite trial and passes the same overall 10% RMS-reduction test. Sequential decisions recompute the position and all residuals after every accepted exclusion.

At most five satellites are excluded at one epoch. The joint rescue is attempted only when the best single trial remains inconsistent and its three exclusions plus any earlier exclusions do not exceed this cap.

This is a practical gross-error screen, not a formal RAIM protection-level calculation. The RMS comparison uses each candidate's remaining measurements and does not leverage-normalize residuals, so the 10% rule is a heuristic rather than a calibrated false-alarm test; screened output is not guaranteed to be outlier-free.

### 6.3 Why not simply remove the largest residual?

With few satellites, one bad pseudorange can distort the position so that a healthy satellite receives the largest residual. An early six-satellite GPS example demonstrated exactly this behaviour: directly rejecting the largest residual removed G13 and made the result worse. The leave-one-satellite-out comparison instead identified G26 and restored a consistent solution.

### 6.4 Limitation with too few satellites

Screening requires redundancy. If removing one satellite would leave only enough observations to solve the unknowns with no independent residual check, the program does not claim that it can identify the faulty measurement. Such epochs can remain vulnerable to undetectable errors.

---

## 7. Precision, nominal-reference error, and DOP

### 7.1 ENU coordinates

ECEF differences from the nominal reference are rotated into a local East–North–Up frame. ENU is easier to interpret than ECEF because:

- East and North describe horizontal displacement;
- Up describes vertical displacement;
- horizontal and vertical precision can be compared directly.

### 7.2 Standard deviation: repeatability

For each ENU component, the sample standard deviation is calculated around the solution's own mean. For East, for example,

\[
\sigma_E=\sqrt{\frac{1}{N-1}\sum_{k=1}^{N}(E_k-\overline{E})^2}.
\]

A small standard deviation means high repeatability. It does **not** prove that the mean is close to the true antenna coordinate.

### 7.3 Bias and RMSE relative to the nominal coordinate

The mean ENU error is reported as bias. Component RMSE is

\[
\operatorname{RMSE}_E=\sqrt{\frac{1}{N}\sum_{k=1}^{N}E_k^2}.
\]

RMSE includes both scatter and mean offset. North and Up are treated similarly.

The report also gives:

\[
\operatorname{Horizontal\ RMS}=\sqrt{\operatorname{mean}(E^2+N^2)},
\]

\[
\operatorname{3D\ RMS}=\sqrt{\operatorname{mean}(E^2+N^2+U^2)},
\]

and empirical 95th-percentile horizontal and 3D errors. The percentiles are calculated from the samples rather than assuming a Gaussian distribution.

### 7.4 DOP: geometry, not measurement quality

DOP values are dimensionless indicators derived from the satellite geometry matrix. Conventional unweighted DOP is calculated from

\[
\mathbf{Q}=(\mathbf{H}^T\mathbf{H})^{-1}.
\]

After rotating the position part into ENU:

- **HDOP** describes East–North geometry;
- **VDOP** describes Up geometry;
- **PDOP** describes three-dimensional position geometry;
- **GDOP** also includes the estimated clock-state terms;
- **TDOP** is calculated from the first clock state (GPS when present), not from the sum of all multi-GNSS clock states.

A smaller PDOP generally indicates stronger geometry. However, **low PDOP does not guarantee an accurate position**: a low-PDOP solution containing a faulty pseudorange can still be badly wrong. This is why DOP, residuals, and satellite count must be interpreted together.

---

## 8. MATLAB code guide

| File | Responsibility |
|---|---|
| [run_spp_analysis.m](run_spp_analysis.m) | Main entry point, data paths, processing modes, and output creation |
| [read_rinex_obs.m](read_rinex_obs.m) | Reads the observation header and selected pseudoranges epoch by epoch |
| [read_rinex_nav.m](read_rinex_nav.m) | Reads mixed broadcast ephemerides and applies the relevant time-scale conventions |
| [rinex_time.m](rinex_time.m) | Converts RINEX calendar epochs to continuous time; BDT and GLONASS UTC offsets are handled |
| [broadcast_satellite.m](broadcast_satellite.m) | Keplerian satellite positions, GLONASS orbit integration, and satellite clock corrections |
| [solve_spp_epoch.m](solve_spp_epoch.m) | Transmission-time iteration, corrections, WLS position estimation, and residual screening |
| [process_spp_mode.m](process_spp_mode.m) | Runs all epochs for one mode and stores unscreened and screened results |
| [spp_coordinates.m](spp_coordinates.m) | WGS-84 ECEF-to-geodetic conversion and ECEF-to-ENU rotation |
| [saastamoinen.m](saastamoinen.m) | Tropospheric delay model |
| [calculate_dop.m](calculate_dop.m) | GDOP, PDOP, HDOP, VDOP, and first-clock TDOP |
| [analyse_spp_results.m](analyse_spp_results.m) | Statistics, CSV tables, and figures |

### Time-system details

- Observation epochs and GPS/QZSS navigation epochs follow the GPS time convention in this processing.
- BeiDou navigation epochs are converted from BDT to the common scale using the nominal 14 s BDT–GPST offset.
- GLONASS navigation epochs are converted from UTC using the 18 s GPS–UTC offset applicable on the observation date.

These conversions are essential. A several-second time error can make satellite positions and clock corrections inconsistent.

---

## 9. How to reproduce the analysis

Open MATLAB and run:

```matlab
cd('E:\Master Degree\Term 1\Satelilite Navigation and Positioning Technology\ProjectGNSS\matlab_spp');
run_spp_analysis
```

If the data are moved, edit `dataDirectory` in `run_spp_analysis.m`.

Outputs are written to `output/`:

| Output | Meaning |
|---|---|
| `summary.csv` | Four-row comparison of GPS/multi-GNSS and unscreened/screened solutions |
| `gps_epochs.csv` | Epoch-by-epoch screened GPS results |
| `multi_epochs.csv` | Epoch-by-epoch screened multi-GNSS results |
| `spp_results.mat` | MATLAB structures containing the complete stored results and settings |
| `run_log.txt` | Console log from the complete run |
| `paired_screened_comparison.csv` | GPS/multi-GNSS comparison using only epochs valid in both modes |
| `rejection_counts.csv` | Number and percentage of epochs rejecting each satellite |
| `*_trajectory.png` | Horizontal position/scatter plots |
| `*_enu_errors.png` | East, North, and Up time series |
| `*_quality.png` | DOP, satellite count, and residual plots |
| `constellation_comparison.png` | GPS and multi-GNSS comparison |

Each epoch CSV contains `RejectedID1` through `RejectedID5`; blank entries mean that fewer than five satellites were rejected. These columns make every screening decision traceable, while `rejection_counts.csv` summarizes how often each satellite was excluded.

The two horizontal trajectory panels intentionally use independent axis scales. This preserves visibility of the screened distribution without hiding the much larger unscreened outliers. The residual-RMS panel uses a logarithmic vertical scale for the same reason.

---

## 10. Full-record results

All numerical values below come from the **final corrected full run**, including the one-hour BeiDou ephemeris limit and the conservative joint-exclusion rescue. ENU errors and RMSE are relative to the RINEX nominal coordinate, not surveyed truth. Vector entries are ordered **[East, North, Up]**, in metres.

**Component precision, nominal-reference bias, and component RMSE**

| Mode | Solution | Valid epochs | Standard deviation ENU (m) | Bias ENU (m) | Component RMSE ENU (m) |
|---|---|---:|---|---|---|
| GPS | Unscreened WLS | 13,099/13,402 (97.739%) | [27.477, 51.682, 93.489] | [-1.889, 54.980, 54.519] | [27.541, 75.456, 108.222] |
| GPS | WLS + screening | 13,099/13,402 (97.739%) | [21.585, 45.893, 90.303] | [-1.877, 42.193, 23.457] | [21.665, 62.340, 93.297] |
| Multi-GNSS | Unscreened WLS | 13,402/13,402 (100%) | [16.626, 21.370, 45.438] | [6.218, 52.525, 75.058] | [17.750, 56.705, 87.739] |
| Multi-GNSS | WLS + screening | 13,402/13,402 (100%) | [8.383, 17.098, 25.380] | [1.554, 24.532, 17.585] | [8.526, 29.902, 30.876] |

**Aggregate error, geometry, and residual quality**

| Mode | Solution | Horizontal RMS (m) | Horizontal 95th percentile (m) | 3D RMS (m) | 3D 95th percentile (m) | Median PDOP | Median residual RMS (m) | Mean rejected satellites/epoch |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| GPS | Unscreened WLS | 80.325 | 163.036 | 134.774 | 296.538 | 2.819 | 13.371 | 0 |
| GPS | WLS + screening | 65.997 | 126.763 | 114.280 | 257.637 | 3.161 | 4.227 | 0.533 |
| Multi-GNSS | Unscreened WLS | 59.418 | 98.735 | 105.965 | 186.748 | 1.276 | 33.322 | 0 |
| Multi-GNSS | WLS + screening | 31.094 | 57.447 | 43.819 | 83.214 | 1.583 | 5.475 | 2.662 |

Because GPS has 303 epochs without a valid solution while multi-GNSS has none, the four-row table alone is not a perfectly like-for-like constellation comparison. The following paired table therefore uses only the **13,099 epochs valid in both screened modes**:

| Common epochs | GPS horizontal RMS (m) | Multi horizontal RMS (m) | Horizontal RMS reduction | GPS horizontal 95th (m) | Multi horizontal 95th (m) | GPS 3D RMS (m) | Multi 3D RMS (m) | GPS median PDOP | Multi median PDOP |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 13,099 | 65.997 | 31.196 | 52.732% | 126.763 | 57.458 | 114.280 | 43.917 | 3.161 | 1.582 |

The complete numerical outputs are available in `summary.csv`, `paired_screened_comparison.csv`, and `rejection_counts.csv`.

**Convergence and availability.** Multi-GNSS produced a valid solution at every parsed epoch, including after the BeiDou age limit was introduced. GPS-only produced 13,099 valid solutions, so 303 epochs (2.261% of the record) did not satisfy the measurement, geometry, rank, or convergence requirements. Screening did not change either availability count. The 14.997 s observation gap is preserved in both modes and is not filled with artificial epochs.

**Effect of residual screening.** For GPS-only, screening reduced horizontal RMS by **17.838%**, from 80.325 m to 65.997 m, and reduced median post-fit residual RMS from 13.371 m to 4.227 m. The standard deviations improved in every component, although the Up improvement was modest: 93.489 m to 90.303 m. North and Up nominal-reference biases also decreased, while East bias remained almost unchanged.

For multi-GNSS, screening reduced horizontal RMS by **47.670%**, from 59.418 m to 31.094 m, and reduced median residual RMS from 33.322 m to 5.475 m. Screened standard deviations fell to [8.383, 17.098, 25.380] m, compared with [16.626, 21.370, 45.438] m before screening. The screened component RMSE values are only [8.526, 29.902, 30.876] m. Thus, multi-GNSS benefits substantially from both additional observations and explicit measurement-consistency checks.

**Fair GPS versus multi-GNSS comparison.** On the 13,099 common valid epochs, screened multi-GNSS reduced horizontal RMS by **52.732%** and 3D RMS by **61.571%** relative to screened GPS-only. The horizontal 95th percentile decreased by **54.673%**, from 126.763 m to 57.458 m. Paired standard deviations were [21.585, 45.893, 90.303] m for GPS and [8.351, 17.051, 25.334] m for multi-GNSS. These paired results, rather than a comparison over different epoch sets, are the strongest numerical evidence that multi-GNSS improved repeatability for this file.

**PDOP and satellite geometry.** Screening increased median PDOP from 2.819 to 3.161 for GPS and from 1.276 to 1.583 for multi-GNSS because rejecting satellites weakens nominal geometry. Nevertheless, positions improved. This is the same behaviour seen in the early G26/R06/R11 examples: a solution with more satellites and lower PDOP can be worse if its measurements are inconsistent.

The correlation between PDOP and horizontal error was weakly positive (**0.255**) for screened GPS and negative (**-0.450**) for screened multi-GNSS. The negative multi-GNSS value does **not** mean that better geometry causes worse positions. It shows that time-varying measurement/model errors and nominal-reference offsets dominate a simple linear correlation with DOP in this dataset. PDOP must therefore be interpreted together with residuals, satellite availability, and the actual error distribution.

**Residual RMS is not absolute accuracy.** Screened GPS has a slightly lower median residual RMS (4.227 m) than screened multi-GNSS (5.475 m), despite much worse position statistics. Residual RMS measures fit consistency for the particular accepted satellites and model; it does not include nominal-reference error and is not directly comparable as an absolute-accuracy score across different constellations and subset sizes. The much larger multi-GNSS reduction from its unscreened median of 33.322 m shows why screening was especially important there.

**Rejection behaviour.** GPS screening rejected at least one satellite in 5,781 valid epochs (44.133% of valid GPS epochs), with 6,978 total exclusions and at most four at one epoch. Multi-GNSS screening rejected at least one satellite in 12,731 epochs (94.993%), with 35,680 total exclusions and a maximum of five at one epoch. The most frequently rejected GPS-only satellites were G29 (1,573 epochs), G25 (878), and G32 (853). In multi-GNSS, the most frequent were G29 (2,339), R12 (2,278), R07 (2,050), R08 (1,911), and C06 (1,648). These frequencies identify measurements that were often inconsistent with the chosen model and remaining observations; they do not establish corresponding satellite hardware faults.

**Remaining error tails.** Screening did not convert the results into uniformly metre-level SPP. GPS horizontal error had median 35.922 m, 99th percentile 252.235 m, and maximum 631.003 m; 1,106 valid GPS epochs exceeded 100 m horizontally. Multi-GNSS was much better behaved, with median 21.220 m, 99th percentile 74.885 m, and maximum 163.577 m; only 22 multi-GNSS epochs exceeded 100 m horizontally. The large GPS RMS values are therefore influenced by heavy tails as well as ordinary scatter, consistent with the weak-geometry and limited-redundancy example in Section 11.12.

**Bias and reference interpretation.** Positive North bias remains in every solution, and the screened multi-GNSS mean ENU offset is [1.554, 24.532, 17.585] m. This may include nominal-coordinate error, residual atmospheric delay, code biases, multipath, and other unmodelled common errors. It should not be interpreted as antenna motion. Strict absolute-accuracy claims require an independent surveyed coordinate or reference trajectory.

**Effect of the BeiDou correction.** The final unscreened multi-GNSS figures no longer contain the kilometre-level late-session ramp seen during development. The late epoch-13,221 regression solution remains close to the nominal coordinate without rejection, and C07 has zero rejected epochs in the final `rejection_counts.csv`. This supports treating the earlier behaviour as an ephemeris-selection/extrapolation problem rather than blaming the satellite or masking it through screening.

### 10.1 GPS figures

![GPS horizontal trajectory](output/gps_trajectory.png)

![GPS ENU errors](output/gps_enu_errors.png)

![GPS DOP, satellite count, and residuals](output/gps_quality.png)

### 10.2 Multi-GNSS figures

![Multi-GNSS horizontal trajectory](output/multi_trajectory.png)

![Multi-GNSS ENU errors](output/multi_enu_errors.png)

![Multi-GNSS DOP, satellite count, and residuals](output/multi_quality.png)

### 10.3 Direct comparison

![GPS and multi-GNSS comparison](output/constellation_comparison.png)

---

## 11. Problems and unexpected phenomena

### 11.1 A newly used GPS satellite caused large position jumps

At observation epoch 20, G26 entered a six-satellite GPS solution and caused a large position jump. The corrected final implementation gives:

| Quantity | Unscreened | Screened |
|---|---:|---:|
| East relative to nominal reference | 16.904 m | -0.322 m |
| North relative to nominal reference | 81.269 m | 5.247 m |
| Up relative to nominal reference | 172.001 m | -9.252 m |
| Post-fit residual RMS | 19.839 m | 0.122 m |
| PDOP | 2.351 | 5.716 |
| Satellites used | 6 | 5 |
| Satellite action | All six used | G26 excluded |

The formal least-squares solution converged in both cases; convergence alone was therefore not a sufficient quality test.

There is useful signal-quality evidence at this epoch: G26 has C1C SNR of only **20 dB-Hz**, compared with 37–48 dB-Hz for the other five GPS satellites. Its elevation is 18.75°, while the others range from 24.44° to 80.29°. The weak, relatively low-elevation signal is consistent with difficult tracking and/or multipath; residual atmospheric error may also contribute. These data do **not** prove a satellite hardware fault. The defensible conclusion is that **G26's measurement was inconsistent with the other measurements at those epochs**, and SNR/elevation weighting or screening is a reasonable response.

### 11.2 The first rejection strategy removed the wrong satellite

Initially, only the largest residual was rejected. At epoch 20, the contaminated six-satellite solution assigned G13 the largest residual (-32.211 m), while G26 had +27.688 m. Removing G13 left a 9.780 m residual RMS and moved Up to +218.134 m; removing G26 reduced the RMS to 0.122 m and brought Up to -9.252 m.

The leave-one-satellite-out comparison fixed this specific failure by testing alternative subsets instead of assuming that the largest residual always identifies the bad observation. This illustrates the effect of leverage and limited redundancy in GNSS outlier detection.

One exclusion is not always sufficient. At multi-GNSS epoch 20, sequential testing rejected R06, G26, and R11 and reduced residual RMS from 38.303 m to 2.293 m. The solution and all residuals are recomputed after each accepted exclusion, so the next decision uses the remaining measurements rather than the original contaminated fit.

### 11.3 More satellites initially made multi-GNSS worse

At the first test epoch, five-satellite GPS-only SPP gave ENU [-0.342, 5.620, -9.319] m and 0.046 m residual RMS, despite a relatively high PDOP of 5.728. The 24-satellite unscreened multi-GNSS solution was much worse even though its PDOP was only 1.397. Screening identified large inconsistencies associated with R06 and R11.

For observation epoch 1, the corrected final implementation gives:

| Quantity | Unscreened multi-GNSS | Screened multi-GNSS |
|---|---:|---:|
| East | 11.758 m | -0.068 m |
| North | 54.080 m | 0.662 m |
| Up | 113.299 m | -8.233 m |
| Residual RMS | 33.136 m | 1.914 m |
| PDOP | 1.397 | 2.108 |
| Satellites used | 24 | 22 |
| Action | All accepted satellites used | R06 and R11 excluded |

The signal metadata again support a measurement-quality explanation: R06 is at only 14.06° elevation with 32 dB-Hz SNR, and R11 has 23 dB-Hz SNR at 27.54° elevation. The other accepted satellites at this epoch have 36–49 dB-Hz. R06 therefore combines low elevation with relatively weak signal, while R11 is particularly weak. These conditions are consistent with multipath or tracking errors, although they do not uniquely identify the physical cause.

This is an important and initially counterintuitive result:

- Adding satellites improved nominal geometry and reduced PDOP.
- Bad measurements nevertheless degraded the unscreened position.
- Rejecting two satellites increased PDOP but produced a much more plausible and internally consistent result.

**Geometry and observation quality are different things.**

### 11.4 Approximate header coordinate and constant offsets

The RINEX coordinate is labelled approximate. Constant ENU offsets, especially in Up, should therefore not automatically be interpreted as physical antenna motion or pure SPP error. They can include reference-coordinate error, residual atmospheric delay, code biases, and multipath.

A surveyed coordinate or an independently validated reference trajectory is required for strict absolute-accuracy claims.

### 11.5 No ionospheric coefficients in the navigation header

A Klobuchar correction could not be derived from the supplied file. The remaining ionospheric error is one reason not to expect centimetre-level or perfectly unbiased single-frequency SPP results.

### 11.6 Trajectory interpretation

The dataset has one nominal antenna coordinate and is analysed as a stationary-antenna experiment for precision statistics. Apparent movement in the plots therefore primarily represents positioning variation and possible outliers, not confirmed receiver motion. If the antenna actually moved, a time-aligned reference trajectory would be required for genuine kinematic accuracy analysis.

### 11.7 A transmission-time implementation error was found during verification

An initial development version incorrectly included the receiver clock bias in the satellite transmission-time calculation. That wrongly shifted the evaluated satellite position along its orbit. The preliminary numerical results were discarded rather than mixed with the corrected run.

The final implementation uses the equations in Section 4.1: observation epoch and pseudorange determine transmission time, while the receiver clock is used separately for reception time and Sagnac rotation. As a post-fix check, GPS epoch 1 gives only 0.046 m post-fit residual RMS with five satellites and no rejection. This problem shows why a converged least-squares solution and an apparently reasonable plot are not substitutes for checking the physical time equations.

### 11.8 There is a short observation outage

The epoch timestamps contain one 14.997 s gap after epoch 2324 at 00:50:12.994, rather than the nominal 1 s spacing. Approximately 14 epochs are absent. This is a data-availability interruption, not a failure of the WLS iteration. The processing preserves the actual timestamps and does not fabricate or interpolate positions across the outage.

### 11.9 QZSS observations could not be used with healthy ephemerides

The navigation file contains four J02 records, but every record has health flag 1. Using them would contradict the broadcast health status. They are therefore excluded. The resulting multi-GNSS mode is effectively GPS + GLONASS + Galileo + BeiDou for this file, even though the code supports QZSS when healthy records are available.

### 11.10 Long BeiDou ephemeris extrapolation caused a late-session error ramp

The first complete run allowed BeiDou ephemerides to be as much as four hours from their clock reference epoch, matching the generic limit initially used for GPS and the other Keplerian systems. This was inappropriate for the observed late-session BeiDou behaviour. C07 still had strong signal quality and high elevation, so ordinary multipath or weak-signal explanations did not account for the growing inconsistency.

Diagnostic solutions instead showed a strong relationship with ephemeris age:

| C07 ephemeris age | C07 post-fit residual in the diagnostic solution |
|---:|---:|
| 1.881 h | -334 m |
| 2.468 h | -864 m |
| 3.864 h | -2,703 m |

The unscreened multi-GNSS residual RMS developed a large late-session ramp as old BeiDou records were extrapolated farther from their reference epochs. This does **not** establish a satellite hardware fault; the processing was using a broadcast record outside a sensible extrapolation interval.

The final implementation therefore limits BeiDou records to **one hour**, while retaining the one-hour GLONASS limit and the four-hour limit for GPS, Galileo, and QZSS. This is a conservative, dataset-specific processing choice, not a claim that every BeiDou ephemeris becomes invalid exactly one hour after its reference epoch. As a direct regression check at epoch 13,221 near the end of the file, the corrected unscreened multi-GNSS solution gives ENU **[-0.995, 13.380, -7.953] m** and residual RMS **3.836 m**, with no satellite rejection. This replaces the old extrapolated solution rather than attempting to repair it by repeatedly rejecting otherwise healthy measurements.

### 11.11 Simultaneous faults could mask one another

Leave-one-satellite-out testing works well when one dominant error is present, but several inconsistent pseudoranges can distort a solution together. In that situation, every single-exclusion trial can remain above the residual threshold even though a suitable multi-satellite subset is consistent.

The final screening algorithm adds a conservative joint test of the three largest-residual candidates, but only when:

- the best single-satellite trial still exceeds the threshold;
- the joint trial improves on that best single trial and reduces the original RMS by at least 10%;
- at least one redundant measurement remains after joint exclusion; and
- the total number of exclusions remains at most five.

At multi-GNSS epoch 161, the joint rescue rejects **R11, E13, and R06** and gives ENU **[0.353, 0.401, -3.008] m** with residual RMS **2.725 m**. Other verified rescued epochs have final RMS values of 2.530 m (epoch 6,084), 8.175 m (epoch 8,197), and 3.612 m (epoch 2,801). The early epoch-1 and epoch-20 regression examples are unchanged, showing that the additional subset test does not alter cases already handled correctly by sequential single-satellite exclusions.

This remains a heuristic subset screen. It is not an exhaustive search of all possible satellite combinations and does not guarantee detection of every simultaneous fault.

### 11.12 GPS-only screening cannot overcome insufficient redundancy

Multi-GNSS usually supplies enough satellites to test alternative subsets. GPS-only solutions are sometimes limited to five or six usable satellites, leaving little or no redundancy after estimating three position coordinates and receiver clock.

A clear example is GPS epoch 2,249: the solution has **PDOP 23.475** and a horizontal error of approximately **631 m**, but no rejection passes the validation rules. With such weak geometry and limited redundancy, a large residual does not uniquely identify a faulty satellite, and deleting more measurements can make the solution less observable rather than more reliable.

The program therefore retains the epoch and reports its poor quality instead of forcing a rejection. This explains why the screened GPS-only full-record statistics can remain much worse than the multi-GNSS statistics even after successful gross-error screening. A formal integrity analysis would need to flag such epochs as unavailable rather than treat every converged position as trustworthy.

### 11.13 Screening was frequent, especially in multi-GNSS

The final audit found at least one rejection in 44.133% of valid GPS epochs and 94.993% of multi-GNSS epochs. This high multi-GNSS rate should not be interpreted as evidence that almost every epoch contained a failed satellite. The unscreened multi-GNSS median residual RMS was 33.322 m, showing that large inconsistencies were common; because the largest-residual trigger is capped at 30 m, many epochs naturally entered the screening process.

Frequent exclusions can also reflect systematic single-frequency model limitations: residual ionosphere, standard-atmosphere troposphere, orbit and clock errors, constellation-dependent code biases, and multipath. Separate clock states remove common per-constellation range offsets, but they do not remove every satellite-dependent error. Repeated rejection of a particular PRN is therefore a reason to inspect its SNR, elevation, ephemeris, and tracking indicators, not proof of a space-segment fault.

The large rejection fraction also shows that the heuristic is aggressive and should not be confused with certified RAIM fault detection. A future integrity-focused implementation should use normalized residuals, calibrated test statistics, explicit availability criteria, and protection levels rather than relying only on RMS reduction.

---

## 12. Conclusions and choice of processing mode

Both requested processing modes were implemented and evaluated over the complete 13,402-epoch file. For this dataset, **screened multi-GNSS is the stronger numerical choice**:

- It supplied valid positions at all 13,402 epochs, compared with 13,099 for GPS-only.
- On the 13,099 common valid epochs, it reduced screened horizontal RMS from 65.997 m to 31.196 m (**52.732% lower**) and 3D RMS from 114.280 m to 43.917 m (**61.571% lower**).
- Its paired median PDOP was 1.582 rather than 3.161, and all three paired ENU standard deviations were smaller.
- Its remaining horizontal error tail was much shorter: 22 epochs above 100 m, compared with 1,106 for GPS-only.

Residual screening is essential to these results. It reduced multi-GNSS horizontal RMS by 47.670% and GPS-only horizontal RMS by 17.838%, even though median PDOP increased after satellite removal. Better geometry alone therefore did not guarantee a better position.

The experiment also demonstrates why a converged WLS result should not automatically be trusted. Transmission-time handling, broadcast-message age, simultaneous measurement inconsistencies, limited redundancy, and nominal-reference uncertainty all affected the outcome. The BeiDou age limit removed the late-session extrapolation ramp, while joint subset testing recovered examples that single-satellite rejection could not repair. GPS-only still contains severe weak-geometry outliers, and the heuristic multi-GNSS screen is not a formal integrity guarantee.

Finally, the reported RMSE values are relative to `APPROX POSITION XYZ`, not an independently surveyed antenna position. The defensible conclusion is that **multi-GNSS with residual screening gave better availability, geometry, repeatability, and nominal-reference error statistics for this dataset**, not that its absolute accuracy has been certified.

For the course assignment, retaining both modes is useful:

- **GPS-only** is easier to explain and has only one receiver clock state.
- **Multi-GNSS** provides more observations, better redundancy, and usually stronger geometry, but requires correct time-scale handling and additional clock states.
- **Residual screening** is necessary in this dataset because good PDOP alone does not detect inconsistent pseudoranges.

The professor's preferred constellation scope can therefore be selected without changing the underlying SPP implementation.

---

## 13. Limitations and sensible next improvements

1. Obtain a surveyed antenna coordinate or an independent reference trajectory for strict accuracy assessment.
2. Add a dual-frequency ionosphere-free code combination or external ionospheric correction, including correct differential code-bias handling.
3. Compare elevation-only weighting with SNR/elevation weighting.
4. Use SNR, lock-time, and loss-of-lock indicators to help distinguish multipath and tracking anomalies.
5. Add a formal RAIM/FDE method and protection-level analysis if integrity is a project objective.
6. Apply antenna phase-centre and reference-frame corrections if higher accuracy is required.
7. If the receiver is kinematic, add a suitable dynamics model only as a separate experiment; do not confuse temporal smoothing with independent epoch-by-epoch SPP.
8. Replace the simple nearest-healthy-record age windows with full issue-of-data and constellation-specific fit-interval consistency checks, especially where navigation-data gaps make orbit or clock extrapolation significant.

---

## 14. Verification performed

- Parsed all 13,402 observation epochs and all supplied navigation records.
- Tested GPS-only and multi-GNSS convergence on individual epochs before the full run.
- Compared GPS, GPS/Galileo, GPS/BeiDou, and GPS/Galileo/BeiDou residuals as implementation diagnostics.
- Reproduced the early G26 anomaly and verified that leave-one-out screening selects G26 rather than G13.
- Reproduced the early GLONASS inconsistency and verified the effect of excluding R06 and R11.
- Inspected C1C SNR and satellite elevation for the affected epochs; the weak/low-elevation evidence is reported with the G26, R06, and R11 examples.
- Verified that all four QZSS J02 navigation records are marked unhealthy and are excluded rather than silently used.
- Checked all 107 Galileo data-source flags (all 517) to confirm that E1/E5b is the applicable broadcast group-delay field for the selected records.
- Checked the satellite transmission-time and reception-time calculations independently; the receiver clock is used for Sagnac rotation but is not incorrectly inserted into satellite transmission time.
- Checked that the WGS-84 conversion of the nominal coordinate gives plausible latitude, longitude, and height.
- Ran MATLAB Code Analyzer over all 11 source files; no syntax failure prevented execution.
- Generated machine-readable CSV summaries and epoch tables so the reported statistics can be checked independently.
- Re-ran output generation separately before the final full run, including light-theme export, paired-epoch comparison, rejection-count tables, and logarithmic residual plotting.
- Investigated the late-session C07 errors against ephemeris age, added the one-hour BeiDou limit, and verified the corrected late-epoch solution.
- Tested joint exclusion only after single-satellite trials remained inconsistent, with regression checks confirming that the early documented examples remained unchanged.
- Completed the final corrected run over all 13,402 epochs: GPS valid counts were 13,099 for both solutions; multi-GNSS counts were 13,402 for both solutions.
- Recomputed the GPS/multi-GNSS comparison on the 13,099 common valid screened epochs to avoid an availability mismatch.
- Audited all stored rejected-satellite IDs against the per-epoch rejection counts; both modes had zero consistency errors, and neither exceeded the five-satellite cap.
- Inspected every final trajectory, ENU, DOP/satellite/residual, and constellation-comparison figure. Confirmed that the previous late-session multi-GNSS ramp was absent and that C07 had zero final rejections.
- Checked the report's final tables against the generated CSV files and removed all preliminary-result placeholders.

---

## 15. Background references

- [BeiDou Navigation Satellite System — Interface Control Documents](http://en.beidou.gov.cn/SYSTEMS/ICD/): official constellation and broadcast-message documentation, including the [B1I ICD, version 3.0](http://en.beidou.gov.cn/SYSTEMS/ICD/201902/P020190227702348791891.pdf).
- [Recommendations to RTCM on BeiDou use](https://www.gpsworld.com/recommendations-rtcm-on-beidou-use-dhs-on-critical-timing-receivers/): background on BeiDou broadcast-message validity and receiver handling considered during the extrapolation investigation.
