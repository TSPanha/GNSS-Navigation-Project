function seconds = rinex_time(calendarValues, system)
% Convert a RINEX calendar epoch to continuous seconds from the GPS epoch.
% Observation epochs and G/E/J navigation epochs use GPS-system time.
% BeiDou navigation epochs use BDT (GPST - 14 s); GLONASS uses UTC.

seconds = (datenum(calendarValues(1), calendarValues(2), ...
    calendarValues(3), calendarValues(4), calendarValues(5), ...
    calendarValues(6)) - datenum(1980, 1, 6)) * 86400;

switch system
    case 'C'
        seconds = seconds + 14;
    case 'R'
        % GPS-UTC was 18 s on the 2026-12-08 observation date.
        seconds = seconds + 18;
end
end
