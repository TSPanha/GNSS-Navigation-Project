/*
 * esp32-f9p-bridge-lpf.ino — test copy with NMEA GGA low-pass smoothing
 *
 * Same hybrid USB + Wi-Fi raw GNSS bridge as esp32-f9p-bridge.ino, plus an
 * optional first-order low-pass filter applied to the NMEA GGA latitude,
 * longitude, and altitude fields before forwarding. UBX frames and all other
 * NMEA sentences stay byte-exact.
 *
 * The original esp32-f9p-bridge.ino is untouched; use this sketch only for
 * testing the filter.
 */

#include <Arduino.h>
#include <WiFi.h>
#include <ESPmDNS.h>
#include <cmath>

#if __has_include("secrets.h")
  #include "secrets.h"
#elif __has_include("../esp32-f9p-bridge/secrets.h")
  #include "../esp32-f9p-bridge/secrets.h"
#endif
#ifndef WIFI_SSID
  #define WIFI_SSID ""
#endif
#ifndef WIFI_PASSWORD
  #define WIFI_PASSWORD ""
#endif
#ifndef WIFI_USE_ENTERPRISE
  #define WIFI_USE_ENTERPRISE 0
#endif
#ifndef EAP_IDENTITY
  #define EAP_IDENTITY "anonymous"
#endif
#ifndef EAP_USERNAME
  #define EAP_USERNAME ""
#endif
#ifndef EAP_PASSWORD
  #define EAP_PASSWORD ""
#endif

// ------------------------------------------------------------------ pin / config
static const int  PIN_GNSS_RX = 44;          // XIAO D7  <- F9P TX1
static const int  PIN_GNSS_TX = 43;          // XIAO D6  -> F9P RX1
static const int  PIN_LED     = 21;          // XIAO ESP32S3 user LED, active LOW

// 0 = auto-detect. Set to a fixed rate (e.g. 115200) to skip scanning entirely.
#define FORCE_BAUD 0

static const uint32_t CANDIDATES[] = {
  115200, 38400, 9600, 460800, 57600, 19200, 230400, 4800
};
static const size_t   N_CAND      = sizeof(CANDIDATES) / sizeof(CANDIDATES[0]);
static const uint32_t PROBE_MS    = 1100;    // listen time per candidate
static const uint32_t WINDOW_MS   = 10000;   // streaming health window

static const uint16_t WIFI_TCP_PORT     = 9000;
static const uint32_t WIFI_RETRY_MS     = 10000;
static const char     MDNS_HOSTNAME[]   = "xiao-f9p";  // try xiao-f9p.local

HardwareSerial Gnss(1);
static uint8_t   buf[1024];
static uint32_t  gnssBaud   = 0;
static bool      locked     = false;
static uint32_t  winStart   = 0;
static uint32_t  winBytes   = 0;
static uint32_t  winFrames  = 0;
static uint32_t  lastRxMs   = 0;

WiFiServer gnssTcpServer(WIFI_TCP_PORT);
WiFiClient gnssTcpClient;
static bool     tcpServerStarted = false;
static bool     mdnsStarted      = false;
static uint32_t lastWifiRetry    = 0;
static uint8_t  tcpRxBuf[512];

static void resetForwardState();

// ------------------------------------------------------------------- measurement
struct Probe {
  uint32_t bytes     = 0;
  uint32_t nmea      = 0;   // complete $...<CR><LF> sentences with a plausible body
  uint32_t ubx       = 0;   // B5 62 sync pairs
  uint32_t printable = 0;
  uint32_t score() const { return nmea * 4 + ubx * 4; }
};

// Shared byte scanner, used both while probing and while streaming.
struct Scanner {
  bool     inNmea   = false;
  uint16_t nmeaLen  = 0;
  bool     prevB5   = false;

  inline void feed(uint8_t c, Probe &p) {
    p.bytes++;
    if (c >= 0x20 && c <= 0x7E) p.printable++;

    if (prevB5 && c == 0x62) { p.ubx++; prevB5 = false; }
    else                     { prevB5 = (c == 0xB5); }

    if (c == '$') { inNmea = true; nmeaLen = 0; return; }
    if (!inNmea) return;
    if (c == '\n') {
      if (nmeaLen > 20) p.nmea++;
      inNmea = false;
    } else if (c >= 0x20 && c <= 0x7E) {
      nmeaLen++;
      if (nmeaLen > 200) inNmea = false;
    } else if (c != '\r') {
      inNmea = false;                  // binary inside a sentence => not NMEA
    }
  }
};

static Scanner sc;

static Probe probeBaud(uint32_t baud) {
  Probe p;
  Gnss.end();
  Gnss.begin(baud, SERIAL_8N1, PIN_GNSS_RX, PIN_GNSS_TX);
  sc = Scanner();                       // reset framing state per candidate
  uint32_t t0 = millis();
  while (millis() - t0 < PROBE_MS) {
    int c = Gnss.read();
    if (c < 0) { delay(2); continue; }
    sc.feed((uint8_t)c, p);
  }
  return p;
}

static void scanAndLock() {
  locked = false;
  digitalWrite(PIN_LED, HIGH);          // LED off while scanning

#if FORCE_BAUD
  gnssBaud = FORCE_BAUD;
  locked   = true;
  Gnss.end();
  Gnss.begin(gnssBaud, SERIAL_8N1, PIN_GNSS_RX, PIN_GNSS_TX);
  sc = Scanner();
#else
  uint32_t bestBaud  = 115200;          // fallback if nothing decodes anywhere
  uint32_t bestScore = 0;
  uint32_t bestBytes = 0;

  for (size_t i = 0; i < N_CAND; i++) {
    Probe p = probeBaud(CANDIDATES[i]);
    if (p.score() > bestScore ||
        (p.score() == bestScore && p.bytes > bestBytes && p.score() > 0)) {
      bestScore = p.score();
      bestBytes = p.bytes;
      bestBaud  = CANDIDATES[i];
    }
    if (bestScore >= 8) break;          // unambiguous signal, stop early
  }

  gnssBaud = bestBaud;
  locked   = (bestScore > 0);
  Gnss.end();
  Gnss.begin(gnssBaud, SERIAL_8N1, PIN_GNSS_RX, PIN_GNSS_TX);
  sc = Scanner();
#endif

  resetForwardState();
  winStart  = millis();
  winBytes  = 0;
  winFrames = 0;
  digitalWrite(PIN_LED, locked ? LOW : HIGH);
}

// ---------------------------------------------------------------------- Wi-Fi
static bool wifiConfigured() {
#if WIFI_USE_ENTERPRISE
  return strlen(WIFI_SSID) > 0 && strlen(EAP_USERNAME) > 0 &&
         strcmp(EAP_USERNAME, "YOUR_STUDENT_ID") != 0;
#else
  return strlen(WIFI_SSID) > 0 && strcmp(WIFI_SSID, "YOUR_2.4GHZ_WIFI_NAME") != 0;
#endif
}

static void connectWifi() {
#if WIFI_USE_ENTERPRISE
  // School/university network: WPA2-Enterprise with PEAP/MSCHAPv2.
  // EAP_IDENTITY is the outer identity ("anonymous" works on many networks).
  WiFi.begin(WIFI_SSID, WPA2_AUTH_PEAP, EAP_IDENTITY, EAP_USERNAME, EAP_PASSWORD);
#else
  // Normal WPA2-Personal network (home router, phone/Windows hotspot).
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
#endif
}

static void setupWifiTransport() {
  if (!wifiConfigured()) return;        // USB-only mode; no Wi-Fi radio traffic

  WiFi.persistent(false);
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.setAutoReconnect(true);
  WiFi.setHostname(MDNS_HOSTNAME);
  connectWifi(); // non-blocking; loop() handles retries
  lastWifiRetry = millis();
}

static void serviceWifiTransport() {
  if (!wifiConfigured()) return;

  if (WiFi.status() != WL_CONNECTED) {
    if (gnssTcpClient) gnssTcpClient.stop();
    if (tcpServerStarted) {
      gnssTcpServer.end();
      tcpServerStarted = false;
    }
    if (millis() - lastWifiRetry >= WIFI_RETRY_MS) {
      WiFi.disconnect();
      connectWifi();
      lastWifiRetry = millis();
    }
    return;
  }

  if (!tcpServerStarted) {
    gnssTcpServer.begin();
    gnssTcpServer.setNoDelay(true);
    tcpServerStarted = true;
  }

  if (!mdnsStarted && MDNS.begin(MDNS_HOSTNAME)) {
    MDNS.addService("gnss", "tcp", WIFI_TCP_PORT);
    mdnsStarted = true;
  }

  // Accept one client. A disconnected client is replaced automatically.
  if (!gnssTcpClient || !gnssTcpClient.connected()) {
    if (gnssTcpClient) gnssTcpClient.stop();
    WiFiClient candidate = gnssTcpServer.available();
    if (candidate) {
      gnssTcpClient = candidate;
      gnssTcpClient.setNoDelay(true);
    }
  }

  // Optional return path: MRTKLIB/u-center/RTCM -> F9P RX1.
  if (gnssTcpClient && gnssTcpClient.connected()) {
    while (gnssTcpClient.available() > 0) {
      int n = gnssTcpClient.read(tcpRxBuf, sizeof(tcpRxBuf));
      if (n <= 0) break;
      Gnss.write(tcpRxBuf, n);
    }
  }
}

static void sendTcp(const uint8_t *data, size_t len) {
  if (!gnssTcpClient || !gnssTcpClient.connected()) return;
  size_t sent = gnssTcpClient.write(data, len);
  if (sent < len) gnssTcpClient.stop();  // slow/dead client: drop and reconnect
}

// ---------------------------------------------------------------- low-pass filter
// Smooth the NMEA GGA latitude/longitude/altitude before forwarding.
// UBX frames are tracked so their binary payloads stay byte-exact.
#define ENABLE_GGA_SMOOTHING 1
#define LPF_ALPHA 0.2f          // 0..1, smaller = smoother but more lag
#define LPF_MAX_GAP_MS 3000     // restart filter after a gap between fixes

static uint8_t outBuf[1200];
static size_t  outLen = 0;

static void flushOutput() {
  if (outLen == 0) return;
  Serial.write(outBuf, outLen);
  sendTcp(outBuf, outLen);
  outLen = 0;
}

static void queueBytes(const uint8_t *data, size_t len) {
  if (len == 0) return;
  if (len > sizeof(outBuf)) {
    flushOutput();
    Serial.write(data, len);
    sendTcp(data, len);
    return;
  }
  if (outLen + len > sizeof(outBuf)) flushOutput();
  memcpy(outBuf + outLen, data, len);
  outLen += len;
}

static inline void queueByte(uint8_t c) {
  if (outLen >= sizeof(outBuf)) flushOutput();
  outBuf[outLen++] = c;
}

#if ENABLE_GGA_SMOOTHING
enum ForwardState : uint8_t {
  FW_IDLE, FW_UBX_SYNC, FW_UBX_HEADER, FW_UBX_SKIP, FW_NMEA
};
static ForwardState fwState = FW_IDLE;
static uint8_t  ubxHeader[4];
static uint8_t  ubxHeaderCount = 0;
static uint16_t ubxRemain = 0;
static char     nmeaBuf[160];
static size_t   nmeaLen = 0;

static bool     lpfInit   = false;
static uint32_t lpfLastMs = 0;
static double   lpfLat = 0.0;
static double   lpfLon = 0.0;
static double   lpfAlt = 0.0;

static double nmeaToDegrees(const char *value) {
  double v = strtod(value, nullptr);
  int deg = (int)(v / 100.0);
  return deg + (v - deg * 100.0) / 60.0;
}

static void formatNmeaDegrees(double degrees, bool isLongitude,
                              char *out, size_t outSize) {
  double magnitude = fabs(degrees);
  int deg = (int)magnitude;
  double minutes = (magnitude - deg) * 60.0;
  if (minutes >= 59.9999995) {
    minutes = 0.0;
    deg++;
  }
  if (isLongitude) {
    snprintf(out, outSize, "%03d%09.6f", deg, minutes);
  } else {
    snprintf(out, outSize, "%02d%09.6f", deg, minutes);
  }
}

static void processNmeaSentence(const uint8_t *raw, size_t len) {
  char line[160];
  if (len >= sizeof(line)) {
    queueBytes(raw, len);
    return;
  }
  memcpy(line, raw, len);
  line[len] = '\0';
  size_t end = len;
  while (end > 0 && (line[end - 1] == '\n' || line[end - 1] == '\r')) {
    line[--end] = '\0';
  }
  if (end < 7 || line[0] != '$' || line[3] != 'G' || line[4] != 'G' ||
      line[5] != 'A' || line[6] != ',') {
    queueBytes(raw, len);
    return;
  }

  char *star = strchr(line, '*');
  if (star) *star = '\0';
  char *fields[20];
  int fieldCount = 0;
  char *cursor = line;
  while (fieldCount < 20) {
    fields[fieldCount++] = cursor;
    char *comma = strchr(cursor, ',');
    if (!comma) break;
    *comma = '\0';
    cursor = comma + 1;
  }
  if (fieldCount < 10) {
    queueBytes(raw, len);
    return;
  }

  if (fields[6][0] < '1' || fields[6][0] > '9' ||
      fields[2][0] == '\0' || fields[3][0] == '\0' ||
      fields[4][0] == '\0' || fields[5][0] == '\0' ||
      fields[9][0] == '\0') {
    lpfInit = false;             // invalid fix: restart smoothing next fix
    queueBytes(raw, len);
    return;
  }

  double lat = nmeaToDegrees(fields[2]);
  if (fields[3][0] == 'S') lat = -lat;
  double lon = nmeaToDegrees(fields[4]);
  if (fields[5][0] == 'W') lon = -lon;
  double alt = strtod(fields[9], nullptr);
  if (!std::isfinite(lat) || !std::isfinite(lon) || !std::isfinite(alt)) {
    lpfInit = false;
    queueBytes(raw, len);
    return;
  }

  uint32_t now = millis();
  if (!lpfInit || (uint32_t)(now - lpfLastMs) > LPF_MAX_GAP_MS) {
    lpfLat = lat;
    lpfLon = lon;
    lpfAlt = alt;
    lpfInit = true;
  } else {
    const double a = (double)LPF_ALPHA;
    lpfLat = a * lat + (1.0 - a) * lpfLat;
    lpfLon = a * lon + (1.0 - a) * lpfLon;
    lpfAlt = a * alt + (1.0 - a) * lpfAlt;
  }
  lpfLastMs = now;

  char latText[16], lonText[16], altText[16];
  formatNmeaDegrees(lpfLat, false, latText, sizeof(latText));
  formatNmeaDegrees(lpfLon, true, lonText, sizeof(lonText));
  snprintf(altText, sizeof(altText), "%.3f", lpfAlt);

  char body[160];
  size_t pos = 0;
  const char *first = fields[0];
  if (first[0] == '$') first++;
  int written = snprintf(body + pos, sizeof(body) - pos, "%s", first);
  if (written < 0 || (size_t)written >= sizeof(body)) {
    queueBytes(raw, len);
    return;
  }
  pos += (size_t)written;
  for (int i = 1; i < fieldCount; i++) {
    const char *value = fields[i];
    if (i == 2) value = latText;
    else if (i == 4) value = lonText;
    else if (i == 9) value = altText;
    if (pos + 1 >= sizeof(body)) {
      queueBytes(raw, len);
      return;
    }
    body[pos++] = ',';
    written = snprintf(body + pos, sizeof(body) - pos, "%s", value);
    if (written < 0 || (size_t)written >= sizeof(body) - pos) {
      queueBytes(raw, len);
      return;
    }
    pos += (size_t)written;
  }
  body[pos] = '\0';

  uint8_t checksum = 0;
  for (size_t i = 0; i < pos; i++) checksum ^= (uint8_t)body[i];
  char output[170];
  int outputLength = snprintf(output, sizeof(output), "$%s*%02X\r\n",
                              body, checksum);
  if (outputLength <= 0 || outputLength >= (int)sizeof(output)) {
    queueBytes(raw, len);
    return;
  }
  queueBytes((const uint8_t *)output, (size_t)outputLength);
}

static void forwardByte(uint8_t c) {
  switch (fwState) {
    case FW_IDLE:
      if (c == '$') {
        nmeaLen = 0;
        nmeaBuf[nmeaLen++] = (char)c;
        fwState = FW_NMEA;
      } else if (c == 0xB5) {
        queueByte(c);
        fwState = FW_UBX_SYNC;
      } else {
        queueByte(c);
      }
      break;
    case FW_UBX_SYNC:
      queueByte(c);
      if (c == 0x62) {
        ubxHeaderCount = 0;
        fwState = FW_UBX_HEADER;
      } else if (c != 0xB5) {
        fwState = FW_IDLE;
      }
      break;
    case FW_UBX_HEADER:
      queueByte(c);
      ubxHeader[ubxHeaderCount++] = c;
      if (ubxHeaderCount == 4) {
        uint16_t payloadLength = (uint16_t)ubxHeader[2] |
                                 ((uint16_t)ubxHeader[3] << 8);
        ubxRemain = payloadLength + 2;   // payload + 2 checksum bytes
        fwState = FW_UBX_SKIP;
      }
      break;
    case FW_UBX_SKIP:
      queueByte(c);
      if (ubxRemain > 0 && --ubxRemain == 0) fwState = FW_IDLE;
      break;
    case FW_NMEA:
      if (c != '\r' && c != '\n' && (c < 0x20 || c > 0x7E)) {
        queueBytes((const uint8_t *)nmeaBuf, nmeaLen);
        nmeaLen = 0;
        fwState = FW_IDLE;
        queueByte(c);
        break;
      }
      if (nmeaLen < sizeof(nmeaBuf) - 1) {
        nmeaBuf[nmeaLen++] = (char)c;
        if (c == '\n') {
          processNmeaSentence((const uint8_t *)nmeaBuf, nmeaLen);
          nmeaLen = 0;
          fwState = FW_IDLE;
        }
      } else {
        queueBytes((const uint8_t *)nmeaBuf, nmeaLen);
        nmeaLen = 0;
        fwState = FW_IDLE;
        queueByte(c);
      }
      break;
  }
}
#endif

static void forwardChunk(const uint8_t *data, size_t len) {
#if ENABLE_GGA_SMOOTHING
  for (size_t i = 0; i < len; i++) forwardByte(data[i]);
  flushOutput();
#else
  Serial.write(data, len);
  sendTcp(data, len);
#endif
}

static void resetForwardState() {
#if ENABLE_GGA_SMOOTHING
  fwState = FW_IDLE;
  ubxHeaderCount = 0;
  ubxRemain = 0;
  nmeaLen = 0;
  lpfInit = false;
  outLen = 0;
#endif
}

// ------------------------------------------------------------------------- setup
void setup() {
  pinMode(PIN_LED, OUTPUT);
  digitalWrite(PIN_LED, HIGH);

  Gnss.setRxBufferSize(8192);
  Serial.begin(115200);                 // nominal only; a CDC port ignores this
  scanAndLock();
  setupWifiTransport();
  lastRxMs = millis();
}

// -------------------------------------------------------------------------- loop
void loop() {
  serviceWifiTransport();

  Probe live;                           // lightweight per-chunk counters
  int avail = Gnss.available();
  if (avail > 0) {
    if (avail > (int)sizeof(buf)) avail = (int)sizeof(buf);
    int n = Gnss.read(buf, avail);
    if (n > 0) {
      forwardChunk(buf, n);             // USB + Wi-Fi relay (GGA may be smoothed)
      lastRxMs = millis();
      for (int i = 0; i < n; i++) sc.feed(buf[i], live);
      winBytes  += live.bytes;
      winFrames += live.nmea + live.ubx;
    }
  }

  // Health check: lots of bytes but zero valid frames for a whole window means
  // the receiver's rate changed (or the first guess was wrong) -> measure again.
  if (millis() - winStart >= WINDOW_MS) {
    if (winBytes > 1500 && winFrames == 0) {
      scanAndLock();
    } else {
      winStart  = millis();
      winBytes  = 0;
      winFrames = 0;
    }
  }

  // LED: solid while locked and receiving, slow blink when there is no signal.
  bool receiving = (millis() - lastRxMs) < 400;
  if (locked && receiving) {
    digitalWrite(PIN_LED, LOW);
  } else {
    digitalWrite(PIN_LED, (millis() / 500) % 2 ? LOW : HIGH);
  }
}
