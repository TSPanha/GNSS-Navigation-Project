function [summaryTable, stats] = analyse_spp_results(gps, multi, outputDirectory)
% Calculate accuracy/precision statistics and create result tables and figures.

if ~exist(outputDirectory, 'dir')
    mkdir(outputDirectory);
end
modes = {gps, multi};
solutionNames = {'base', 'screened'};
solutionLabels = {'WLS unscreened', 'WLS + screening'};
stats = struct('mode', {}, 'solution', {}, 'valid', {}, 'total', {}, ...
    'stdEnu', {}, 'biasEnu', {}, 'rmseEnu', {}, 'horizontalRMS', {}, ...
    'horizontal95', {}, 'threeRMS', {}, 'three95', {}, 'medianPdop', {}, ...
    'medianHdop', {}, 'medianVdop', {}, 'medianResidualRms', {}, ...
    'meanRejected', {}, 'pdopHorizontalCorr', {});
row = 0;
for modeIndex = 1:2
    mode = modes{modeIndex};
    for solutionIndex = 1:2
        solution = mode.(solutionNames{solutionIndex});
        valid = solution.ok;
        enu = solution.enu(valid, :);
        horizontal = sqrt(sum(enu(:, 1:2).^2, 2));
        three = sqrt(sum(enu.^2, 2));
        pdop = solution.dop(valid, 2);
        goodCorrelation = isfinite(pdop) & isfinite(horizontal);
        correlation = NaN;
        if sum(goodCorrelation) > 2 && std(pdop(goodCorrelation)) > 0 ...
                && std(horizontal(goodCorrelation)) > 0
            matrix = corrcoef(pdop(goodCorrelation), horizontal(goodCorrelation));
            correlation = matrix(1, 2);
        end
        row = row + 1;
        stats(row).mode = mode.name;
        stats(row).solution = solutionLabels{solutionIndex};
        stats(row).valid = sum(valid);
        stats(row).total = numel(valid);
        stats(row).stdEnu = std(enu, 0, 1);
        stats(row).biasEnu = mean(enu, 1);
        stats(row).rmseEnu = sqrt(mean(enu.^2, 1));
        stats(row).horizontalRMS = sqrt(mean(horizontal.^2));
        stats(row).horizontal95 = percentile_linear(horizontal, 95);
        stats(row).threeRMS = sqrt(mean(three.^2));
        stats(row).three95 = percentile_linear(three, 95);
        stats(row).medianPdop = median(pdop, 'omitnan');
        stats(row).medianHdop = median(solution.dop(valid, 3), 'omitnan');
        stats(row).medianVdop = median(solution.dop(valid, 4), 'omitnan');
        stats(row).medianResidualRms = median(solution.resRMS(valid), 'omitnan');
        stats(row).meanRejected = mean(solution.nRejected(valid));
        stats(row).pdopHorizontalCorr = correlation;
        fprintf(['%-6s %-17s valid=%5d/%5d std ENU=[%7.3f %7.3f %7.3f] m, ' ...
            'bias ENU=[%7.3f %7.3f %7.3f] m, H-RMS=%7.3f m, PDOP=%5.2f\n'], ...
            mode.name, solutionLabels{solutionIndex}, sum(valid), numel(valid), ...
            stats(row).stdEnu, stats(row).biasEnu, stats(row).horizontalRMS, ...
            stats(row).medianPdop);
    end
    plot_mode(mode, 'screened', outputDirectory);
    write_epoch_table(mode, outputDirectory);
end

summaryTable = table(string({stats.mode}).', string({stats.solution}).', ...
    [stats.valid].', [stats.total].', 100*[stats.valid].'./[stats.total].', ...
    cellfun(@(x)x(1), {stats.stdEnu}).', cellfun(@(x)x(2), {stats.stdEnu}).', ...
    cellfun(@(x)x(3), {stats.stdEnu}).', ...
    cellfun(@(x)x(1), {stats.biasEnu}).', cellfun(@(x)x(2), {stats.biasEnu}).', ...
    cellfun(@(x)x(3), {stats.biasEnu}).', ...
    cellfun(@(x)x(1), {stats.rmseEnu}).', cellfun(@(x)x(2), {stats.rmseEnu}).', ...
    cellfun(@(x)x(3), {stats.rmseEnu}).', ...
    [stats.horizontalRMS].', [stats.horizontal95].', [stats.threeRMS].', ...
    [stats.three95].', [stats.medianPdop].', [stats.medianHdop].', ...
    [stats.medianVdop].', [stats.medianResidualRms].', ...
    [stats.meanRejected].', [stats.pdopHorizontalCorr].', ...
    'VariableNames', {'Mode','Solution','ValidEpochs','TotalEpochs','ValidPercent', ...
    'StdEast_m','StdNorth_m','StdUp_m','BiasEast_m','BiasNorth_m','BiasUp_m', ...
    'RmseEast_m','RmseNorth_m','RmseUp_m','HorizontalRMS_m','Horizontal95_m', ...
    'ThreeDRMS_m','ThreeD95_m','MedianPDOP','MedianHDOP','MedianVDOP', ...
    'MedianResidualRMS_m','MeanRejectedSatellites','PDOPHorizontalCorrelation'});
writetable(summaryTable, fullfile(outputDirectory, 'summary.csv'));
pairedTable = make_paired_comparison(gps, multi);
writetable(pairedTable, fullfile(outputDirectory, 'paired_screened_comparison.csv'));
write_rejection_counts(gps, multi, outputDirectory);
plot_comparison(gps, multi, stats, outputDirectory);
end

function plot_mode(mode, solutionName, outputDirectory)
base = mode.base;
solution = mode.(solutionName);
t = mode.elapsedHours;
valid = solution.ok;

fig = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 1400 650]);
layout = tiledlayout(1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
nexttile;
hold on;
plot(base.enu(base.ok, 1), base.enu(base.ok, 2), '.', ...
    'Color', [0.20 0.45 0.75], 'DisplayName', 'Unscreened WLS');
plot(0, 0, 'kx', 'MarkerSize', 13, 'LineWidth', 2, ...
    'DisplayName', 'RINEX nominal reference');
axis equal;
grid on;
xlabel('East relative to reference (m)');
ylabel('North relative to reference (m)');
title('Unscreened: independent scale');
legend('Location', 'best');
nexttile;
hold on;
scatter(solution.enu(valid, 1), solution.enu(valid, 2), 10, t(valid), ...
    'filled', 'DisplayName', 'Screened WLS');
plot(0, 0, 'kx', 'MarkerSize', 13, 'LineWidth', 2, ...
    'DisplayName', 'RINEX nominal reference');
meanPosition = mean(solution.enu(valid, 1:2), 1);
plot(meanPosition(1), meanPosition(2), 'rp', 'MarkerSize', 12, ...
    'MarkerFaceColor', 'r', 'DisplayName', 'Mean solution');
axis equal;
grid on;
xlabel('East relative to reference (m)');
ylabel('North relative to reference (m)');
title('Screened: independent scale');
legend('Location', 'best');
colorbar;
colormap(turbo);
title(layout, [mode.label, ': horizontal position (colour: elapsed hours)']);
theme(fig, 'light');
exportgraphics(fig, fullfile(outputDirectory, [mode.name, '_trajectory.png']), ...
    'Resolution', 170);
close(fig);

fig = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 1100 850]);
layout = tiledlayout(3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
componentNames = {'East', 'North', 'Up'};
colors = [0.00 0.35 0.80; 0.00 0.60 0.35; 0.85 0.25 0.15];
for component = 1:3
    nexttile;
    hold on;
    plot(t(base.ok), base.enu(base.ok, component), '.', ...
        'Color', [0.80 0.80 0.80], 'DisplayName', 'Unscreened');
    plot(t(valid), solution.enu(valid, component), '.', ...
        'Color', colors(component, :), 'MarkerSize', 4, 'DisplayName', 'Screened');
    yline(0, 'k:', 'HandleVisibility', 'off');
    grid on;
    ylabel([componentNames{component}, ' error (m)']);
    if component == 1
        title([mode.label, ': ENU error relative to RINEX nominal coordinate']);
        legend('Location', 'best');
    end
end
xlabel(layout, 'Elapsed time (hours)');
theme(fig, 'light');
exportgraphics(fig, fullfile(outputDirectory, [mode.name, '_enu_errors.png']), ...
    'Resolution', 170);
close(fig);

fig = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 1100 850]);
layout = tiledlayout(3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
nexttile;
hold on;
plot(t(valid), solution.dop(valid, 2), '.', 'DisplayName', 'PDOP');
plot(t(valid), solution.dop(valid, 3), '.', 'DisplayName', 'HDOP');
plot(t(valid), solution.dop(valid, 4), '.', 'DisplayName', 'VDOP');
grid on;
ylabel('DOP');
title([mode.label, ': geometry, satellite count, and residuals']);
legend('Location', 'best');
nexttile;
hold on;
plot(t(base.ok), base.nsat(base.ok), '.', 'Color', [0.65 0.65 0.65], ...
    'DisplayName', 'Unscreened');
plot(t(valid), solution.nsat(valid), '.', 'DisplayName', 'Screened');
grid on;
ylabel('Satellites');
legend('Location', 'best');
nexttile;
hold on;
plot(t(base.ok), base.resRMS(base.ok), '.', 'Color', [0.75 0.75 0.75], ...
    'DisplayName', 'Unscreened');
plot(t(valid), solution.resRMS(valid), '.', 'DisplayName', 'Screened');
set(gca, 'YScale', 'log');
grid on;
ylabel('Residual RMS (m), log scale');
legend('Location', 'best');
xlabel(layout, 'Elapsed time (hours)');
theme(fig, 'light');
exportgraphics(fig, fullfile(outputDirectory, [mode.name, '_quality.png']), ...
    'Resolution', 170);
close(fig);
end

function write_epoch_table(mode, outputDirectory)
solution = mode.screened;
t = mode.time;
elapsed = mode.elapsedHours;
names = {'GPS_Time_s','ElapsedHours','ECEF_X_m','ECEF_Y_m','ECEF_Z_m', ...
    'EastError_m','NorthError_m','UpError_m','GDOP','PDOP','HDOP','VDOP','TDOP', ...
    'SatellitesUsed','ResidualRMS_m','MaxAbsResidual_m','SatellitesRejected','Converged'};
values = [t, elapsed, solution.pos, solution.enu, solution.dop, solution.nsat, ...
    solution.resRMS, solution.maxRes, solution.nRejected, double(solution.ok)];
for k = 1:numel(mode.systems)
    system = mode.systems{k};
    values = [values, solution.clock(:, k), solution.sysCount(:, k)]; %#ok<AGROW>
    names = [names, {[system, '_Clock_m'], [system, '_Count']}]; %#ok<AGROW>
end
epochTable = array2table(values, 'VariableNames', names);
for k = 1:size(solution.rejected, 2)
    epochTable.(['RejectedID', num2str(k)]) = solution.rejected(:, k);
end
writetable(epochTable, fullfile(outputDirectory, [mode.name, '_epochs.csv']));
end

function pairedTable = make_paired_comparison(gps, multi)
common = gps.screened.ok & multi.screened.ok;
gpsEnu = gps.screened.enu(common, :);
multiEnu = multi.screened.enu(common, :);
gpsHorizontal = sqrt(sum(gpsEnu(:, 1:2).^2, 2));
multiHorizontal = sqrt(sum(multiEnu(:, 1:2).^2, 2));
gpsThree = sqrt(sum(gpsEnu.^2, 2));
multiThree = sqrt(sum(multiEnu.^2, 2));
gpsHorizontalRms = sqrt(mean(gpsHorizontal.^2));
multiHorizontalRms = sqrt(mean(multiHorizontal.^2));
pairedTable = table(sum(common), gpsHorizontalRms, multiHorizontalRms, ...
    100 * (1 - multiHorizontalRms / gpsHorizontalRms), ...
    percentile_linear(gpsHorizontal, 95), percentile_linear(multiHorizontal, 95), ...
    sqrt(mean(gpsThree.^2)), sqrt(mean(multiThree.^2)), ...
    std(gpsEnu(:, 1)), std(multiEnu(:, 1)), ...
    std(gpsEnu(:, 2)), std(multiEnu(:, 2)), ...
    std(gpsEnu(:, 3)), std(multiEnu(:, 3)), ...
    median(gps.screened.dop(common, 2), 'omitnan'), ...
    median(multi.screened.dop(common, 2), 'omitnan'), ...
    'VariableNames', {'CommonEpochs','GPS_HorizontalRMS_m','Multi_HorizontalRMS_m', ...
    'HorizontalRMSReductionPercent','GPS_Horizontal95_m','Multi_Horizontal95_m', ...
    'GPS_ThreeDRMS_m','Multi_ThreeDRMS_m','GPS_StdEast_m','Multi_StdEast_m', ...
    'GPS_StdNorth_m','Multi_StdNorth_m','GPS_StdUp_m','Multi_StdUp_m', ...
    'GPS_MedianPDOP','Multi_MedianPDOP'});
fprintf('Paired screened comparison on %d common epochs: horizontal RMS %.3f -> %.3f m.\n', ...
    sum(common), gpsHorizontalRms, multiHorizontalRms);
end

function write_rejection_counts(gps, multi, outputDirectory)
modes = {gps, multi};
modeColumn = strings(0, 1);
satelliteColumn = strings(0, 1);
countColumn = zeros(0, 1);
percentColumn = zeros(0, 1);
for modeIndex = 1:numel(modes)
    mode = modes{modeIndex};
    rejected = mode.screened.rejected(mode.screened.ok, :);
    ids = rejected(:);
    ids = ids(strlength(ids) > 0);
    satellites = unique(ids);
    counts = zeros(numel(satellites), 1);
    for k = 1:numel(satellites)
        counts(k) = sum(ids == satellites(k));
    end
    modeColumn = [modeColumn; repmat(string(mode.name), numel(satellites), 1)]; %#ok<AGROW>
    satelliteColumn = [satelliteColumn; satellites]; %#ok<AGROW>
    countColumn = [countColumn; counts]; %#ok<AGROW>
    percentColumn = [percentColumn; 100 * counts / numel(mode.time)]; %#ok<AGROW>
end
rejectionTable = table(modeColumn, satelliteColumn, countColumn, percentColumn, ...
    'VariableNames', {'Mode','Satellite','RejectedEpochs','PercentOfTotalEpochs'});
writetable(rejectionTable, fullfile(outputDirectory, 'rejection_counts.csv'));
end

function plot_comparison(gps, ~, stats, outputDirectory)
fig = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 1100 800]);
layout = tiledlayout(2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
nexttile;
bar([stats(2).stdEnu; stats(4).stdEnu]);
set(gca, 'XTickLabel', {'GPS', 'Multi-GNSS'});
grid on;
ylabel('Standard deviation (m)');
title('Screened precision around the mean');
legend({'East','North','Up'}, 'Location', 'best');
nexttile;
bar([stats(2).rmseEnu; stats(4).rmseEnu]);
set(gca, 'XTickLabel', {'GPS', 'Multi-GNSS'});
grid on;
ylabel('RMSE from nominal reference (m)');
title('Screened component RMSE');
legend({'East','North','Up'}, 'Location', 'best');
nexttile;
bar([[stats(1).medianPdop, stats(2).medianPdop]; ...
    [stats(3).medianPdop, stats(4).medianPdop]]);
set(gca, 'XTickLabel', {'GPS', 'Multi-GNSS'});
grid on;
ylabel('Median PDOP');
title('Satellite geometry');
legend({'Unscreened','Screened'}, 'Location', 'best');
nexttile;
bar([[stats(1).horizontalRMS, stats(2).horizontalRMS]; ...
    [stats(3).horizontalRMS, stats(4).horizontalRMS]]);
set(gca, 'XTickLabel', {'GPS', 'Multi-GNSS'});
grid on;
ylabel('Horizontal RMS (m)');
title('Effect of residual screening');
legend({'Unscreened','Screened'}, 'Location', 'best');
title(layout, ['GPS reference: ', num2str(gps.referenceLlh(1), '%.8f'), ' deg N, ', ...
    num2str(gps.referenceLlh(2), '%.8f'), ' deg E']);
theme(fig, 'light');
exportgraphics(fig, fullfile(outputDirectory, 'constellation_comparison.png'), ...
    'Resolution', 170);
close(fig);
end

function value = percentile_linear(samples, percentage)
samples = sort(samples(isfinite(samples)));
if isempty(samples)
    value = NaN;
    return;
end
position = 1 + (numel(samples) - 1) * percentage / 100;
lower = floor(position);
upper = ceil(position);
value = samples(lower) + (position - lower) * (samples(upper) - samples(lower));
end
