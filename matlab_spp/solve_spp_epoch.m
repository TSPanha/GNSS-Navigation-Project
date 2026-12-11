function solution = solve_spp_epoch(epoch, nav, systems, referenceEcef, useRobust, initialSolution)
% Solve one independent SPP epoch, optionally applying residual screening.

excluded = false(size(epoch.P));
rejected = strings(0, 1);
if nargin >= 6 && ~isempty(initialSolution)
    solution = initialSolution;
else
    solution = estimate_solution(epoch, nav, systems, referenceEcef, excluded);
end
for attempt = 1:5
    solution.nRejected = numel(rejected);
    solution.rejected = rejected;
    if ~useRobust || ~solution.ok || numel(rejected) >= 5
        return;
    end
    residuals = solution.residuals;
    centre = median(residuals);
    robustSigma = 1.4826 * median(abs(residuals - centre));
    threshold = min(30, max(15, 3 * robustSigma));
    [largestResidual, ~] = max(abs(residuals));
    minimumUnknowns = 3 + numel(solution.activeSystems);
    if largestResidual <= threshold || solution.nsat < minimumUnknowns + 2
        return;
    end
    [~, order] = sort(abs(residuals), 'descend');
    best = solution;
    bestExcluded = excluded;
    bestRejected = strings(0, 1);
    for index = order(1:min(3, numel(order))).'
        candidate = solution.sats(index);
        trialExcluded = excluded;
        trialExcluded(strcmp(epoch.sats, candidate)) = true;
        trial = estimate_solution(epoch, nav, systems, referenceEcef, trialExcluded);
        if trial.ok && trial.resRMS < best.resRMS
            best = trial;
            bestExcluded = trialExcluded;
            bestRejected = candidate;
        end
    end
    % Simultaneous faults can mask each other. Try their joint exclusion only
    % when the best single-satellite trial remains clearly inconsistent.
    if best.resRMS > threshold && numel(rejected) + 3 <= 5 ...
            && solution.nsat >= minimumUnknowns + 4
        candidates = solution.sats(order(1:3));
        trialExcluded = excluded;
        trialExcluded(ismember(epoch.sats, candidates)) = true;
        trial = estimate_solution(epoch, nav, systems, referenceEcef, trialExcluded);
        if trial.ok && trial.resRMS < best.resRMS
            best = trial;
            bestExcluded = trialExcluded;
            bestRejected = candidates;
        end
    end
    if isempty(bestRejected) || best.resRMS > 0.9 * solution.resRMS
        return;
    end
    excluded = bestExcluded;
    rejected = [rejected; bestRejected]; %#ok<AGROW>
    solution = best;
    solution.nRejected = numel(rejected);
    solution.rejected = rejected;
end
end

function solution = estimate_solution(epoch, nav, systems, referenceEcef, excluded)
solution = struct('ok', false, 'pos', nan(1, 3), 'clocks', [], ...
    'activeSystems', {{}}, 'dop', nan(1, 5), 'nsat', 0, ...
    'resRMS', NaN, 'maxRes', NaN, 'residuals', [], 'sats', strings(0, 1), ...
    'G', [], 'R', eye(3), 'iterations', 0, 'nRejected', 0, ...
    'rejected', strings(0, 1));
mask = 10 * pi / 180;
raw = ~excluded & epoch.P >= 1e7 & epoch.P <= 5e7;
for k = 1:numel(epoch.P)
    text = char(epoch.sats(k));
    raw(k) = raw(k) && any(strcmp(systems, text(1)));
end
if ~any(raw)
    return;
end
rawSats = epoch.sats(raw);
rawP = epoch.P(raw);
rawSystems = {};
for k = 1:numel(systems)
    if any(startsWith(rawSats, systems{k}))
        rawSystems{end+1} = systems{k}; %#ok<AGROW>
    end
end
x = [referenceEcef(:); zeros(numel(rawSystems), 1)];
[G, residuals, weights, meta] = build_design(rawSats, rawP, epoch.time, ...
    nav, rawSystems, x, mask); %#ok<ASGLU>
if isempty(meta.sats)
    return;
end
activeSystems = {};
for k = 1:numel(rawSystems)
    if any(startsWith(meta.sats, rawSystems{k}))
        activeSystems{end+1} = rawSystems{k}; %#ok<AGROW>
    end
end
sats = meta.sats;
pseudoranges = meta.P;
unknownCount = 3 + numel(activeSystems);
if numel(sats) < unknownCount + 1
    return;
end
x = [referenceEcef(:); zeros(numel(activeSystems), 1)];
converged = false;

for iteration = 1:10
    [G, residuals, weights, meta] = build_design(sats, pseudoranges, ...
        epoch.time, nav, activeSystems, x, mask);
    if size(G, 1) < unknownCount + 1 || rank(G) < unknownCount
        return;
    end
    sqrtWeights = sqrt(weights);
    weightedG = G .* sqrtWeights;
    weightedResiduals = residuals .* sqrtWeights;
    increment = weightedG \ weightedResiduals;
    if any(~isfinite(increment))
        return;
    end
    x = x + increment;
    if norm(increment(1:3)) < 1e-4 && max(abs(increment(4:end))) < 1e-3
        converged = true;
        break;
    end
end
if ~converged
    return;
end
[G, residuals, ~, meta] = build_design(sats, pseudoranges, epoch.time, ...
    nav, activeSystems, x, mask);
if size(G, 1) < unknownCount + 1 || rank(G) < unknownCount
    return;
end
solution.ok = true;
solution.pos = x(1:3).';
solution.clocks = x(4:end).';
solution.activeSystems = activeSystems;
solution.dop = calculate_dop(G, meta.R);
solution.nsat = size(G, 1);
solution.resRMS = sqrt(mean(residuals.^2));
solution.maxRes = max(abs(residuals));
solution.residuals = residuals;
solution.sats = meta.sats;
solution.G = G;
solution.R = meta.R;
solution.iterations = iteration;
end

function [G, residuals, weights, meta] = build_design(sats, pseudoranges, ...
    epochTime, nav, activeSystems, x, elevationMask)
c = 299792458;
earthRate = 7.2921151467e-5;
unknownCount = 3 + numel(activeSystems);
G = zeros(numel(sats), unknownCount);
residuals = zeros(numel(sats), 1);
weights = zeros(numel(sats), 1);
usedP = zeros(numel(sats), 1);
usedSats = strings(numel(sats), 1);
[~, ~, ~, R] = spp_coordinates(x(1:3));
receiveTime = epochTime - x(4) / c;
row = 0;

for k = 1:numel(sats)
    satellite = sats(k);
    system = char(satellite);
    system = system(1);
    travelTime = pseudoranges(k) / c;
    transmissionTime = epochTime - travelTime;
    [satellitePosition, satelliteClock, ok] = ...
        broadcast_satellite(nav, satellite, transmissionTime);
    if ~ok
        continue;
    end
    for clockIteration = 1:2
        transmissionTime = epochTime - travelTime - satelliteClock;
        [satellitePosition, satelliteClock, ok] = ...
            broadcast_satellite(nav, satellite, transmissionTime);
        if ~ok
            break;
        end
    end
    if ~ok
        continue;
    end
    geometricTravelTime = receiveTime - transmissionTime;
    angle = earthRate * geometricTravelTime;
    xSat = satellitePosition(1);
    ySat = satellitePosition(2);
    satellitePosition = [cos(angle)*xSat + sin(angle)*ySat; ...
        -sin(angle)*xSat + cos(angle)*ySat; satellitePosition(3)];
    lineOfSight = satellitePosition - x(1:3);
    geometricRange = norm(lineOfSight);
    if geometricRange <= 0
        continue;
    end
    unitVector = lineOfSight / geometricRange;
    elevation = asin(max(-1, min(1, R(3, :) * unitVector)));
    if elevation < elevationMask
        continue;
    end
    [latitude, ~, height] = spp_coordinates(x(1:3));
    troposphere = saastamoinen(latitude, height, elevation);
    clockIndex = 4 + find(strcmp(activeSystems, system), 1) - 1;
    predicted = geometricRange + x(clockIndex) - c * satelliteClock ...
        + troposphere;
    row = row + 1;
    G(row, 1:3) = -unitVector.';
    G(row, clockIndex) = 1;
    residuals(row) = pseudoranges(k) - predicted;
    weights(row) = max(sin(elevation)^2, 0.01);
    usedP(row) = pseudoranges(k);
    usedSats(row) = satellite;
end

G = G(1:row, :);
residuals = residuals(1:row);
weights = weights(1:row);
meta.P = usedP(1:row);
meta.sats = usedSats(1:row);
meta.R = R;
end
