clear;
clc;
close all;

projectDirectory = fileparts(mfilename('fullpath'));
dataDirectory = '\\wsl.localhost\Ubuntu-24.04\GNSSSYSUdata\official\rinex\2026\342';
observationFile = fullfile(dataDirectory, 'office-data-from-gnss-rovr_342a.obs');
navigationFile = fullfile(dataDirectory, 'office-data-from-gnss-rovr_342a.nav');
outputDirectory = fullfile(projectDirectory, 'output');
if ~exist(outputDirectory, 'dir')
    mkdir(outputDirectory);
end
diaryFile = fullfile(outputDirectory, 'run_log.txt');
if exist(diaryFile, 'file')
    delete(diaryFile);
end
diary(diaryFile);
diaryCleanup = onCleanup(@() diary('off'));

fprintf('MATLAB SPP analysis, version %s\n', version);
fprintf('Observation file: %s\n', observationFile);
fprintf('Navigation file: %s\n', navigationFile);
obs = read_rinex_obs(observationFile);
nav = read_rinex_nav(navigationFile);
if numel(obs.approxPosition) ~= 3 || any(~isfinite(obs.approxPosition))
    error('The observation header does not contain a valid APPROX POSITION XYZ.');
end
[latitude, longitude, height] = spp_coordinates(obs.approxPosition);
fprintf(['Nominal reference: %.10f deg N, %.10f deg E, %.4f m ellipsoidal height\n' ...
    'ECEF: %.4f %.4f %.4f m\n'], latitude*180/pi, longitude*180/pi, height, ...
    obs.approxPosition);
fprintf(['Processing choices: 10-degree elevation cutoff; sin(elevation)^2 weights; ' ...
    'Saastamoinen troposphere; no ionospheric correction because the navigation ' ...
    'header contains no coefficients.\n']);

modes(1) = struct('name', 'gps', 'label', 'GPS-only SPP', 'systems', {{'G'}});
modes(2) = struct('name', 'multi', 'label', 'Multi-GNSS SPP', ...
    'systems', {{'G', 'R', 'E', 'C', 'J'}});
gps = process_spp_mode(obs, nav, modes(1));
multi = process_spp_mode(obs, nav, modes(2));
[summaryTable, stats] = analyse_spp_results(gps, multi, outputDirectory);
metadata = rmfield(obs, 'epochs');
processingSettings = struct('elevationMaskDegrees', 10, ...
    'weighting', 'sin(elevation)^2', 'maximumRejectedSatellites', 5, ...
    'residualScreening', ...
    ['Trigger at min(30 m, max(15 m, 3 robust sigma)); test exclusion of the ' ...
    'three largest residuals and retain the greatest RMS reduction. If single-' ...
    'satellite exclusion remains inconsistent, test joint exclusion of those ' ...
    'three satellites when sufficient redundancy exists. At most five exclusions.'], ...
    'ephemerisAgeLimitHours', 'GPS/Galileo/QZSS: 4; GLONASS/BeiDou: 1', ...
    'ionosphere', 'Not applied: no broadcast coefficients in navigation header', ...
    'reference', 'RINEX APPROX POSITION XYZ; nominal, not surveyed ground truth');
save(fullfile(outputDirectory, 'spp_results.mat'), 'gps', 'multi', ...
    'summaryTable', 'stats', 'metadata', 'processingSettings', '-v7.3');
fprintf('\nAnalysis complete. Tables, figures, log, and MAT results saved in:\n%s\n', ...
    outputDirectory);
disp(summaryTable);
