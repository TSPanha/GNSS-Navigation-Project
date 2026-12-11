function [latitude, longitude, height, R] = spp_coordinates(ecef)
% Convert ECEF XYZ to WGS-84 latitude, longitude, height and ECEF-to-ENU rotation.

xyz = ecef(:);
a = 6378137.0;
f = 1 / 298.257223563;
e2 = f * (2 - f);
x = xyz(1);
y = xyz(2);
z = xyz(3);
longitude = atan2(y, x);
p = hypot(x, y);
latitude = atan2(z, p * (1 - e2));
height = 0;

for k = 1:12
    sinLat = sin(latitude);
    N = a / sqrt(1 - e2 * sinLat^2);
    height = p / cos(latitude) - N;
    denominator = p * (1 - e2 * N / (N + height));
    newLatitude = atan2(z, denominator);
    if abs(newLatitude - latitude) < 1e-13
        latitude = newLatitude;
        break;
    end
    latitude = newLatitude;
end
sinLat = sin(latitude);
N = a / sqrt(1 - e2 * sinLat^2);
height = p / cos(latitude) - N;

sinLon = sin(longitude);
cosLon = cos(longitude);
cosLat = cos(latitude);
R = [-sinLon, cosLon, 0; ...
    -sinLat*cosLon, -sinLat*sinLon, cosLat; ...
    cosLat*cosLon, cosLat*sinLon, sinLat];
end
