function dop = calculate_dop(G, R)
% DOP order: GDOP, PDOP, HDOP, VDOP, TDOP (first clock state only).

dop = nan(1, 5);
normalMatrix = G' * G;
if rcond(normalMatrix) < 1e-12
    return;
end
Q = normalMatrix \ eye(size(normalMatrix));
Qenu = R * Q(1:3, 1:3) * R';
diagonalEcef = max(diag(Q), 0);
diagonalEnu = max(diag(Qenu), 0);
dop(1) = sqrt(sum(diagonalEcef));
dop(2) = sqrt(sum(diagonalEnu));
dop(3) = sqrt(sum(diagonalEnu(1:2)));
dop(4) = sqrt(diagonalEnu(3));
dop(5) = sqrt(diagonalEcef(4));
end
