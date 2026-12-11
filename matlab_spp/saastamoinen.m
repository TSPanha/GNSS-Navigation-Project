function delay = saastamoinen(latitude, height, elevation)
% Standard-atmosphere Saastamoinen zenith delays with a simple mapping function.

temperatureC = 15 - 6.5e-3 * height;
temperatureK = temperatureC + 273.15;
pressure = 1013.25 * (1 - 2.2557e-5 * height)^5.2568;
saturationPressure = 6.1121 * exp(17.502 * temperatureC / ...
    (240.97 + temperatureC));
waterPressure = 0.5 * saturationPressure;
heightKm = height / 1000;

zenithHydrostatic = 0.0022768 * pressure / ...
    (1 - 0.00266 * cos(2 * latitude) - 0.00028 * heightKm);
zenithWet = 0.0022768 * (1255 / temperatureK + 0.05) * waterPressure;
sinElevation = max(sin(elevation), 0.01);
mapping = 1.001 / sqrt(0.002001 + sinElevation^2);
delay = (zenithHydrostatic + zenithWet) * mapping;
end
