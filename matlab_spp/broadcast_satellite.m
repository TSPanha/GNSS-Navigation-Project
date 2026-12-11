function [satPosition, satelliteClock, ok] = broadcast_satellite(nav, satId, time)
% Calculate a satellite ECEF position and clock correction at system transmission time.

satPosition = nan(3, 1);
satelliteClock = NaN;
ok = false;
satText = char(satId);
system = satText(1);
prn = str2double(satText(2:3));
if prn < 1 || prn > numel(nav.(system)) || isempty(nav.(system){prn})
    return;
end
records = nav.(system){prn};
records = records([records.health] == 0);
if isempty(records)
    return;
end
if system == 'R'
    maximumAge = 3600;
elseif system == 'C'
    % BDS ephemerides are normally refreshed hourly; avoid long extrapolation.
    maximumAge = 3600;
else
    maximumAge = 4 * 3600;
end
ages = abs([records.toc] - time);
valid = ages <= maximumAge;
if ~any(valid)
    return;
end
records = records(valid);
ages = ages(valid);
[~, index] = min(ages);
eph = records(index);

if system == 'R'
    [satPosition, satelliteClock] = glonass_state(eph, time);
    ok = all(isfinite(satPosition));
    return;
end

switch system
    case {'G', 'J'}
        mu = 3.986005e14;
        earthRate = 7.2921151467e-5;
    case 'E'
        mu = 3.986004418e14;
        earthRate = 7.2921151467e-5;
    case 'C'
        mu = 3.986004418e14;
        earthRate = 7.292115e-5;
end

tk = time - eph.toe;
tk = adjust_week(tk);
A = eph.sqrtA^2;
meanMotion = sqrt(mu / A^3) + eph.deltaN;
meanAnomaly = eph.M0 + meanMotion * tk;
eccentricAnomaly = meanAnomaly;
for k = 1:12
    eccentricAnomaly = meanAnomaly + eph.e * sin(eccentricAnomaly);
end
trueAnomaly = atan2(sqrt(1 - eph.e^2) * sin(eccentricAnomaly), ...
    cos(eccentricAnomaly) - eph.e);
argument = trueAnomaly + eph.omega;

sin2u = sin(2 * argument);
cos2u = cos(2 * argument);
deltaU = eph.cus * sin2u + eph.cuc * cos2u;
deltaR = eph.crs * sin2u + eph.crc * cos2u;
deltaI = eph.cis * sin2u + eph.cic * cos2u;
u = argument + deltaU;
radius = A * (1 - eph.e * cos(eccentricAnomaly)) + deltaR;
inclination = eph.i0 + eph.idot * tk + deltaI;
xOrbital = radius * cos(u);
yOrbital = radius * sin(u);
ascendingNode = eph.Omega0 + (eph.OmegaDot - earthRate) * tk ...
    - earthRate * eph.toeSow;

cosNode = cos(ascendingNode);
sinNode = sin(ascendingNode);
cosI = cos(inclination);
sinI = sin(inclination);
satPosition = [xOrbital * cosNode - yOrbital * cosI * sinNode; ...
    xOrbital * sinNode + yOrbital * cosI * cosNode; ...
    yOrbital * sinI];

relativistic = -4.442807633e-10 * eph.e * eph.sqrtA * sin(eccentricAnomaly);
clockTime = adjust_week(time - eph.toc);
satelliteClock = eph.af0 + eph.af1 * clockTime + eph.af2 * clockTime^2 ...
    + relativistic;
switch system
    case {'G', 'J', 'C'}
        codeBias = eph.tgd(1);
    case 'E'
        % C1C is the E1 code; apply the broadcast E1/E5b group delay.
        codeBias = eph.tgd(2);
end
if ~isfinite(codeBias)
    codeBias = 0;
end
satelliteClock = satelliteClock - codeBias;
ok = all(isfinite(satPosition)) && isfinite(satelliteClock);
end

function value = adjust_week(value)
if value > 302400
    value = value - 604800;
elseif value < -302400
    value = value + 604800;
end
end

function [position, clock] = glonass_state(eph, time)
position = [eph.pos; eph.vel];
dt = time - eph.toe;
while abs(dt) > 1e-9
    step = sign(dt) * min(60, abs(dt));
    position = runge_kutta_step(position, step, eph.acc);
    dt = dt - step;
end
clock = eph.af0 + eph.af1 * (time - eph.toc);
end

function next = runge_kutta_step(state, step, acceleration)
k1 = glonass_derivative(state, acceleration);
k2 = glonass_derivative(state + step*k1/2, acceleration);
k3 = glonass_derivative(state + step*k2/2, acceleration);
k4 = glonass_derivative(state + step*k3, acceleration);
next = state + step * (k1 + 2*k2 + 2*k3 + k4) / 6;
end

function derivative = glonass_derivative(state, acceleration)
mu = 3.9860044e14;
earthRadius = 6378136.0;
j2 = 1.0826257e-3;
earthRate = 7.292115e-5;
r2 = sum(state(1:3).^2);
r = sqrt(r2);
a = 1.5 * j2 * mu * earthRadius^2 / (r2^2 * r);
b = 5 * state(3)^2 / r2;
c = -mu / (r2 * r) - a * (1 - b);
derivative = zeros(6, 1);
derivative(1:3) = state(4:6);
derivative(4) = (c + earthRate^2) * state(1) ...
    + 2 * earthRate * state(5) + acceleration(1);
derivative(5) = (c + earthRate^2) * state(2) ...
    - 2 * earthRate * state(4) + acceleration(2);
derivative(6) = (c - 2*a) * state(3) + acceleration(3);
end
