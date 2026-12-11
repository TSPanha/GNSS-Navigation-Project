function result = process_spp_mode(obs, nav, mode)
% Process all epochs in one constellation mode, with and without residual screening.

referenceEcef = obs.approxPosition(:);
[latitude, longitude, height, R] = spp_coordinates(referenceEcef);
result.name = mode.name;
result.label = mode.label;
result.systems = mode.systems;
result.referenceEcef = referenceEcef.';
result.referenceLlh = [latitude, longitude, height] .* [180/pi, 180/pi, 1];
result.time = [obs.epochs.time].';
result.elapsedHours = (result.time - result.time(1)) / 3600;
result.base = empty_result(numel(obs.epochs), numel(mode.systems));
result.screened = empty_result(numel(obs.epochs), numel(mode.systems));

fprintf('\nProcessing %s (%d epochs)...\n', mode.label, numel(obs.epochs));
for k = 1:numel(obs.epochs)
    base = solve_spp_epoch(obs.epochs(k), nav, mode.systems, referenceEcef, false);
    screened = solve_spp_epoch(obs.epochs(k), nav, mode.systems, referenceEcef, true, base);
    result.base = store_solution(result.base, base, k, mode.systems);
    result.screened = store_solution(result.screened, screened, k, mode.systems);
    if mod(k, 1000) == 0
        fprintf('  %s: %d/%d epochs.\n', mode.name, k, numel(obs.epochs));
    end
end
result.base = add_enu(result.base, referenceEcef, R);
result.screened = add_enu(result.screened, referenceEcef, R);
fprintf('%s converged epochs: base %d, screened %d.\n', mode.label, ...
    sum(result.base.ok), sum(result.screened.ok));
end

function output = empty_result(epochCount, systemCount)
output.ok = false(epochCount, 1);
output.pos = nan(epochCount, 3);
output.enu = nan(epochCount, 3);
output.clock = nan(epochCount, systemCount);
output.dop = nan(epochCount, 5);
output.nsat = zeros(epochCount, 1);
output.sysCount = zeros(epochCount, systemCount);
output.resRMS = nan(epochCount, 1);
output.maxRes = nan(epochCount, 1);
output.nRejected = zeros(epochCount, 1);
output.rejected = strings(epochCount, 5);
end

function output = store_solution(output, solution, epoch, systems)
if ~solution.ok
    return;
end
output.ok(epoch) = true;
output.pos(epoch, :) = solution.pos;
output.clock(epoch, :) = nan(1, numel(systems));
for k = 1:numel(solution.activeSystems)
    index = find(strcmp(systems, solution.activeSystems{k}), 1);
    output.clock(epoch, index) = solution.clocks(k);
end
output.dop(epoch, :) = solution.dop;
output.nsat(epoch) = solution.nsat;
for k = 1:numel(systems)
    output.sysCount(epoch, k) = sum(startsWith(solution.sats, systems{k}));
end
output.resRMS(epoch) = solution.resRMS;
output.maxRes(epoch) = solution.maxRes;
output.nRejected(epoch) = solution.nRejected;
count = min(numel(solution.rejected), size(output.rejected, 2));
output.rejected(epoch, 1:count) = solution.rejected(1:count).';
end

function output = add_enu(output, referenceEcef, R)
valid = output.ok;
delta = output.pos(valid, :) - referenceEcef.';
output.enu(valid, :) = (R * delta.').';
end
