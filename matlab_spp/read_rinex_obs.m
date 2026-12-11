function obs = read_rinex_obs(fileName)
% Read the pseudoranges needed for SPP from a RINEX 3 observation file.

fid = fopen(fileName, 'rt');
if fid < 0
    error('Cannot open observation file: %s', fileName);
end
cleanup = onCleanup(@() fclose(fid));

obs = struct();
obs.fileName = fileName;
obs.approxPosition = nan(1, 3);
obs.interval = NaN;
obs.startTime = nan(1, 6);
obs.endTime = nan(1, 6);
types = struct();
currentSystem = '';

while true
    line = fgetl(fid);
    if ~ischar(line)
        error('RINEX observation header has no END OF HEADER record.');
    end
    if numel(line) < 80
        line(end+1:80) = ' ';
    end
    label = strtrim(line(61:end));
    switch label
        case 'APPROX POSITION XYZ'
            obs.approxPosition = sscanf(line(1:60), '%f').';
        case 'INTERVAL'
            obs.interval = sscanf(line(1:60), '%f');
        case 'TIME OF FIRST OBS'
            values = sscanf(line(1:60), '%f').';
            obs.startTime = values(1:6);
        case 'TIME OF LAST OBS'
            values = sscanf(line(1:60), '%f').';
            obs.endTime = values(1:6);
        case 'SYS / # / OBS TYPES'
            if line(1) ~= ' '
                currentSystem = line(1);
                types.(currentSystem) = cell(1, 0);
            end
            lastColumn = min(60, numel(line));
            for column = 7:4:lastColumn-3
                code = strtrim(line(column:column+3));
                if ~isempty(code)
                    types.(currentSystem){end+1} = code; %#ok<AGROW>
                end
            end
        case 'END OF HEADER'
            break;
    end
end

codeFor = struct('G', 'C1C', 'R', 'C1C', 'E', 'C1C', ...
    'C', 'C2I', 'J', 'C1C');
codeIndex = struct();
snrIndex = struct();
systemNames = fieldnames(codeFor);
for k = 1:numel(systemNames)
    system = systemNames{k};
    if ~isfield(types, system)
        continue;
    end
    index = find(strcmp(types.(system), codeFor.(system)), 1);
    if ~isempty(index)
        codeIndex.(system) = index;
        snr = ['S', codeFor.(system)(2:end)];
        snrIndex.(system) = find(strcmp(types.(system), snr), 1);
    end
end
obs.observationTypes = types;
obs.selectedCodes = codeFor;

emptyEpoch = struct('time', NaN, 'sats', strings(0, 1), ...
    'P', zeros(0, 1), 'SNR', zeros(0, 1));
epochs = repmat(emptyEpoch, 15000, 1);
epochCount = 0;
lineCount = 0;

while true
    line = fgetl(fid);
    if ~ischar(line)
        break;
    end
    lineCount = lineCount + 1;
    if isempty(line) || line(1) ~= '>'
        continue;
    end
    values = sscanf(line(2:end), '%f').';
    if numel(values) < 8
        continue;
    end
    satelliteCount = values(8);
    eventFlag = values(7);
    satIds = strings(satelliteCount, 1);
    pseudoranges = nan(satelliteCount, 1);
    snrs = nan(satelliteCount, 1);

    for k = 1:satelliteCount
        line = fgetl(fid);
        if ~ischar(line)
            error('Observation file ended inside an epoch.');
        end
        if numel(line) < 3
            continue;
        end
        satIds(k) = string(line(1:3));
        system = line(1);
        if ~isfield(codeIndex, system) || isempty(codeIndex.(system))
            continue;
        end
        index = codeIndex.(system);
        firstColumn = 4 + 16 * (index - 1);
        lastColumn = firstColumn + 13;
        if numel(line) < lastColumn
            line(end+1:lastColumn) = ' ';
        end
        pseudoranges(k) = str2double(line(firstColumn:lastColumn));
        indexSnr = snrIndex.(system);
        if ~isempty(indexSnr)
            firstSnr = 4 + 16 * (indexSnr - 1);
            lastSnr = firstSnr + 13;
            if numel(line) < lastSnr
                line(end+1:lastSnr) = ' ';
            end
            snrs(k) = str2double(line(firstSnr:lastSnr));
        end
    end

    if eventFlag > 1
        continue;
    end
    valid = ~isnan(pseudoranges) & satIds ~= "";
    if ~any(valid)
        continue;
    end
    epochCount = epochCount + 1;
    if epochCount > numel(epochs)
        epochs(end+1:end+5000) = repmat(emptyEpoch, 5000, 1); %#ok<AGROW>
    end
    epochs(epochCount).time = rinex_time(values(1:6), 'G');
    epochs(epochCount).sats = satIds(valid);
    epochs(epochCount).P = pseudoranges(valid);
    epochs(epochCount).SNR = snrs(valid);
    if mod(epochCount, 2000) == 0
        fprintf('  Read %d observation epochs...\n', epochCount);
    end
end

obs.epochs = epochs(1:epochCount);
obs.firstGpsSeconds = obs.epochs(1).time;
obs.lastGpsSeconds = obs.epochs(end).time;
obs.durationHours = (obs.lastGpsSeconds - obs.firstGpsSeconds) / 3600;
obs.headerLinesRead = lineCount;
fprintf('Observation file: %d epochs, %.3f hours, %d selected pseudorange types.\n', ...
    epochCount, obs.durationHours, numel(fieldnames(codeIndex)));
end
