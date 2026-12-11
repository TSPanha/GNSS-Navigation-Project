/*
 * esp32-f9p-bridge.ino — hybrid USB + Wi-Fi raw GNSS bridge
 *
 *   ZED-F9P UART1 -> XIAO ESP32S3 -> USB-CDC (COMx / ttyACM0)
 *                              \-> Wi-Fi TCP server :9000 -> MRTKLIB TCP Client
 *
 * USB remains a byte-exact binary pipe: this sketch NEVER prints text to Serial.
 * Wi-Fi is optional. With empty/placeholder credentials in secrets.h, the sketch
 * behaves exactly like the original USB-only bridge.
 *
 * Auto-baud: probes common F9P UART1 rates, scores valid NMEA/UBX frames, locks
 * onto the best rate, and re-scans if the stream stays garbage for 10 seconds.
 *
 * Wi-Fi TCP is bidirectional: bytes received from the TCP client are forwarded
 * to F9P RX1 (useful for receiver configuration or RTCM). One TCP client at a
 * time keeps the data path simple and avoids accidental duplicate consumers.
 *
 * Board: XIAO_ESP32S3, Tools > USB CDC On Boot = Enabled.
 * LED (GPIO21, active LOW): off = scanning, solid = locked/receiving,
 * slow blink = no GNSS signal.
 */

#include <Arduino.h>
#include <WiFi.h>
#include <ESPmDNS.h>

#if __has_include("secrets.h")
  #include "secrets.h"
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
      Serial.write(buf, n);             // USB: byte-exact relay, nothing added
      sendTcp(buf, n);                  // Wi-Fi: same bytes to TCP client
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
