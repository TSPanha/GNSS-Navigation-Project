function nav = read_rinex_nav(fileName)
% Read mixed RINEX 3 broadcast navigation messages.

fid = fopen(fileName, 'rt');
if fid < 0
    error('Cannot open navigation file: %s', fileName);
end
cleanup = onCleanup(@() fclose(fid));

systems = 'GREJC';
for system = systems
    nav.(system) = cell(1, 64);
end
nav.fileName = fileName;

while true
    line = fgetl(fid);
    if ~ischar(line)
        error('RINEX navigation header has no END OF HEADER record.');
    end
    if numel(line) < 80
        line(end+1:80) = ' ';
    end
    if strcmp(strtrim(line(61:end)), 'END OF HEADER')
        break;
    end
end

recordCount = 0;
while true
    line = fgetl(fid);
    if ~ischar(line)
        break;
    end
    if numel(line) < 30 || ~any(line(1) == systems)
        continue;
    end
    system = line(1);
    prn = str2double(line(2:3));
    if ~isfinite(prn) || prn < 1 || prn > 64
        continue;
    end
    values = sscanf(strrep(line(4:end), 'D', 'E'), '%f').';
    if numel(values) < 9
        continue;
    end
    if system == 'R'
        continuationCount = 3;
    else
        continuationCount = 7;
    end
    orbit = nan(continuationCount, 4);
    validRecord = true;
    for row = 1:continuationCount
        line = fgetl(fid);
        if ~ischar(line)
            validRecord = false;
            break;
        end
        rowValues = sscanf(strrep(line(5:end), 'D', 'E'), '%f').';
        orbit(row, 1:numel(rowValues)) = rowValues;
    end
    if ~validRecord
        break;
    end

    rec = struct('toc', NaN, 'toe', NaN, 'toeSow', NaN, 'week', NaN, ...
        'af0', NaN, 'af1', NaN, 'af2', NaN, 'iode', NaN, 'crs', NaN, ...
        'deltaN', NaN, 'M0', NaN, 'cuc', NaN, 'e', NaN, 'cus', NaN, ...
        'sqrtA', NaN, 'cic', NaN, 'Omega0', NaN, 'cis', NaN, ...
        'i0', NaN, 'crc', NaN, 'omega', NaN, 'OmegaDot', NaN, ...
        'idot', NaN, 'dataSources', NaN, 'health', NaN, 'tgd', nan(1, 2), ...
        'accuracy', NaN, 'pos', zeros(3, 1), 'vel', zeros(3, 1), ...
        'acc', zeros(3, 1), 'gloFrequency', NaN, 'gloAge', NaN);
    rec.toc = rinex_time(values(1:6), system);
    rec.af0 = values(7);
    rec.af1 = values(8);
    rec.af2 = values(9);

    if system == 'R'
        rec.toe = rec.toc;
        rec.pos = orbit(:, 1) * 1000;
        rec.vel = orbit(:, 2) * 1000;
        rec.acc = orbit(:, 3) * 1000;
        rec.health = orbit(1, 4);
        rec.gloFrequency = orbit(2, 4);
        rec.gloAge = orbit(3, 4);
    else
        rec.iode = orbit(1, 1);
        rec.crs = orbit(1, 2);
        rec.deltaN = orbit(1, 3);
        rec.M0 = orbit(1, 4);
        rec.cuc = orbit(2, 1);
        rec.e = orbit(2, 2);
        rec.cus = orbit(2, 3);
        rec.sqrtA = orbit(2, 4);
        rec.toeSow = orbit(3, 1);
        rec.cic = orbit(3, 2);
        rec.Omega0 = orbit(3, 3);
        rec.cis = orbit(3, 4);
        rec.i0 = orbit(4, 1);
        rec.crc = orbit(4, 2);
        rec.omega = orbit(4, 3);
        rec.OmegaDot = orbit(4, 4);
        rec.idot = orbit(5, 1);
        rec.dataSources = orbit(5, 2);
        rec.week = orbit(5, 3);
        rec.accuracy = orbit(6, 1);
        rec.health = orbit(6, 2);
        rec.tgd = orbit(6, 3:4);

        timeOffset = 0;
        if system == 'C'
            timeOffset = 14;
        end
        weekStart = floor((rec.toc - timeOffset) / 604800) * 604800;
        rec.toe = weekStart + rec.toeSow + timeOffset;
        if rec.toe - rec.toc > 302400
            rec.toe = rec.toe - 604800;
        elseif rec.toc - rec.toe > 302400
            rec.toe = rec.toe + 604800;
        end
    end

    if isempty(nav.(system){prn})
        nav.(system){prn} = rec;
    else
        nav.(system){prn}(end+1) = rec; %#ok<AGROW>
    end
    recordCount = recordCount + 1;
end

nav.recordCount = recordCount;
for system = systems
    count = 0;
    satellites = 0;
    for prn = 1:numel(nav.(system))
        count = count + numel(nav.(system){prn});
        satellites = satellites + ~isempty(nav.(system){prn});
    end
    fprintf('Navigation %c: %d records for %d satellites.\n', ...
        system, count, satellites);
end
end
