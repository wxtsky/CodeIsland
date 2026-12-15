// =========================================================
//  Buddy — Waveshare ESP32-S3-Touch-AMOLED-2.16 board sketch
//
//  Hardware:
//    - ESP32-S3R8, 16 MB Flash, 8 MB PSRAM
//    - 2.16" 480x480 AMOLED, CO5300 over QSPI
//    - User key on GPIO18 (active low), shared I2C on GPIO14/15
//
//  The display is driven through Arduino_GFX (the library used by
//  Waveshare's official examples).  All Buddy logic is shared with
//  the C6 build through ../hardware/buddy_core.h.
// =========================================================

#include <Arduino_GFX_Library.h>
#include <Wire.h>
#include "qmi8658_gravity.h"

#define BUDDY_USE_ARDUINO_GFX 1

// --- Display (board-fixed) ---
#define LCD_SDIO0 4
#define LCD_SDIO1 5
#define LCD_SDIO2 6
#define LCD_SDIO3 7
#define LCD_SCLK  38
#define LCD_RESET 39
#define LCD_CS    12

#define LCD_W   480
#define LCD_H   480
#define LCD_ROT 0

// --- Shared I2C (AXP2101 / touch / IMU / RTC / codec) ---
#define IIC_SDA 15
#define IIC_SCL 14

// --- User key ---
#define BTN_PIN 18
// A deliberate 1 s hold is required to deny/skip; a quick tap approves.
// This is intentionally longer than the C6 default (600 ms) to avoid
// accidentally denying an approval with a slightly slow tap.
#define LONG_PRESS_MS 1000

// --- Display panel ---
// CO5300 has no backlight pin: brightness is a panel command (0x51).
#define BUDDY_ACTIVE_BRIGHT 180
#define BUDDY_SLEEP_BRIGHT   80
#define BUDDY_IDLE_BRIGHT    40

// Panel orientation used by every Waveshare CO5300 example for this
// board.  If the image is upside down on your unit, use 0x60 instead.
#define BUDDY_PANEL_MADCTL 0xA0

// Full-frame QSPI flush of 480x480 needs a little more headroom per
// frame than the 172x320 ST7789.  At 80 MHz QSPI the measured demo
// frame rate is ~15.6 FPS, so target 15 FPS to keep the loop steady.
#define BUDDY_FPS_ACTIVE 15
#define BUDDY_FPS_SLEEP  10

// Demo auto-cycle: 5 s per scene (20 s per mascot).  Short press still
// switches mascot immediately.
#define AUTO_CYCLE_MS 5000UL

#define BUDDY_BOARD_NAME "Waveshare ESP32-S3-Touch-AMOLED-2.16"
#define BUDDY_BUTTON_NAME "KEY3"

// The mascot art is laid out on a 15x10 grid.  On a 480x480 panel the
// mascot gets a 480x280 area (y=110..390).  The space between the name
// (ends at y=40) and the area is headroom for antennas, floating z
// particles and jump animations.  All info labels live in the bottom
// 90 px, matching the C6 layout philosophy and keeping the top header
// to just the device/agent name.
#define BUDDY_MASCOT_AREA_Y 110
#define BUDDY_MASCOT_AREA_H 280

#define BUDDY_DOT_W 12
#define BUDDY_DOT_H 6

#define BUDDY_NAME_Y        14
#define BUDDY_NAME_SIZE     2
#define BUDDY_NAME_PLAIN_Y   8
#define BUDDY_NAME_PLAIN_SIZE 4

#define BUDDY_WORKSPACE_Y     402
#define BUDDY_WORKSPACE_SIZE   2
#define BUDDY_WORK_WORKSPACE_Y 402
#define BUDDY_ALERT_WORKSPACE_Y 402

#define BUDDY_STATS_Y          422
#define BUDDY_STATS_TEXT_SIZE   2

#define BUDDY_TOOL_Y           422
#define BUDDY_TOOL_TEXT_SIZE     3
#define BUDDY_WORK_TOOL_Y      422
#define BUDDY_ALERT_TOOL_Y     422

#define BUDDY_TIMELINE_Y         442
#define BUDDY_TIMELINE_STEP       14
#define BUDDY_TIMELINE_MAX         2
#define BUDDY_TIMELINE_TEXT_SIZE   1
#define BUDDY_TIMELINE_X          20

#define BUDDY_HEATMAP_Y 474
#define BUDDY_HEATMAP_H   6

#define BUDDY_ALERT_HINT_Y1 448
#define BUDDY_ALERT_HINT_Y2 464
#define BUDDY_ALERT_HINT_SIZE 2

#define BUDDY_DONE_Y    448
#define BUDDY_DONE_SIZE   3

#define BUDDY_DEMO_Y    2
#define BUDDY_DEMO_SIZE 2

#define BUDDY_PAIR_TITLE_Y      56
#define BUDDY_PAIR_TITLE_SIZE    6
#define BUDDY_PAIR_HOST_Y      124
#define BUDDY_PAIR_HOST_SIZE     2
#define BUDDY_PAIR_ACCEPT_Y1   208
#define BUDDY_PAIR_ACCEPT_Y2   244
#define BUDDY_PAIR_ACCEPT_SIZE   3
#define BUDDY_PAIR_REJECT_Y1   316
#define BUDDY_PAIR_REJECT_Y2   348
#define BUDDY_PAIR_REJECT_SIZE   2
#define BUDDY_PAIR_TIMEOUT_Y   424
#define BUDDY_PAIR_TIMEOUT_SIZE  3

#define BUDDY_ONBOARD_TITLE_Y     24
#define BUDDY_ONBOARD_TITLE_SIZE   6
#define BUDDY_ONBOARD_NAME_Y      84
#define BUDDY_ONBOARD_NAME_SIZE    2
#define BUDDY_ONBOARD_SCAN_Y     108
#define BUDDY_ONBOARD_SCAN_SIZE    2
#define BUDDY_ONBOARD_QR_Y       132
#define BUDDY_ONBOARD_QR_SCALE     7
#define BUDDY_ONBOARD_HELP_Y     380
#define BUDDY_ONBOARD_HELP_STEP   20
#define BUDDY_ONBOARD_HELP_SIZE    2
#define BUDDY_ONBOARD_WAITING_Y  442
#define BUDDY_ONBOARD_WAITING_SIZE 2
#define BUDDY_ONBOARD_PAIRED_Y   442
#define BUDDY_ONBOARD_PAIRED_SIZE  2
#define BUDDY_ONBOARD_FOOTER_Y   460
#define BUDDY_ONBOARD_FOOTER_SIZE  2

// Mascot jump/breathe offsets are damped on the larger panel: at 0.6 the
// motion is still lively but tall sprites stay clear of the header.
#define BUDDY_ANIM_DY_SCALE 0.6f
#define BUDDY_ICON_SCALE 3

#include "../hardware/buddy_core.h"

Arduino_DataBus* bus = new Arduino_ESP32QSPI(
  LCD_CS, LCD_SCLK, LCD_SDIO0, LCD_SDIO1, LCD_SDIO2, LCD_SDIO3);

Arduino_CO5300* panel = new Arduino_CO5300(
  bus, LCD_RESET, 0 /* rotation */, LCD_W, LCD_H, 0, 0, 0, 0);

Arduino_Canvas* canvas = nullptr;
bool imuReady = false;
BuddyImu::GravityFilter imuFilter;
unsigned long lastImuPoll = 0;

// Four-direction gravity auto-rotation (0/90/180/270).  Set to 0 to disable
// the IMU and fall back to the Mac's up/down setting only.
#define BUDDY_AUTO_ROTATE 1

void buddyImuPoll() {
  if (!BUDDY_AUTO_ROTATE || !imuReady) return;
  unsigned long now = millis();
  if (now - lastImuPoll < 50) return;
  lastImuPoll = now;

  int16_t ax, ay, az;
  if (!BuddyImu::readAccel(ax, ay, az)) return;

  int next = BuddyImu::filterGravityRotation(
    imuFilter, buddyGravityRotation, ax, ay, now);
  if (next >= 0) {
    buddyGravityRotation = (uint8_t)next;
    buddyGravityDirty = true;
    Serial.printf("[IMU]  gravity rotation -> %d (ax=%d ay=%d az=%d)\n",
                  next, ax, ay, az);
  }
}

// ============================================================
//  Board hardware hooks used by buddy_core.h
// ============================================================
void buddyDisplaySetup() {
  Serial.printf("[LCD]  Pins: CS=%d SCLK=%d D0..D3=%d/%d/%d/%d RST=%d\n",
    LCD_CS, LCD_SCLK, LCD_SDIO0, LCD_SDIO1, LCD_SDIO2, LCD_SDIO3, LCD_RESET);

  // The board shares one I2C bus between AXP2101, touch, IMU and RTC.
  // The display itself does not need it, but initialising it mirrors the
  // official Waveshare examples and keeps the PMU/touch rails available.
  Wire.begin(IIC_SDA, IIC_SCL);

  imuReady = (BUDDY_AUTO_ROTATE != 0) && BuddyImu::begin();
  Serial.printf("[IMU]  QMI8658 %s (auto-rotate %s)\n",
    imuReady ? "ready" : (BUDDY_AUTO_ROTATE ? "not found" : "disabled"),
    BUDDY_AUTO_ROTATE ? "on" : "off");
  // The first sample right after enabling the accelerometer can be stale;
  // let buddyImuPoll() establish the initial orientation with debounce.

  if (!panel->begin(80000000)) {
    Serial.println("[LCD]  FATAL: CO5300 begin() failed");
    while (true) delay(1000);
  }

  // Orientation used by every Waveshare CO5300 example for this panel.
  bus->writeC8D8(0x36, BUDDY_PANEL_MADCTL);
  Serial.printf("[LCD]  MADCTL=0x%02X\n", BUDDY_PANEL_MADCTL);

  if (!psramFound()) {
    Serial.println("[LCD]  ERROR: PSRAM not detected; enable PSRAM (OPI) in Tools menu");
  }
  canvas = new Arduino_Canvas(LCD_W, LCD_H, panel);
  if (!canvas || !canvas->begin(GFX_SKIP_OUTPUT_BEGIN)) {
    Serial.println("[LCD]  FATAL: 480x480 canvas allocation failed");
    while (true) delay(1000);
  }
  gfx = canvas;

  canvas->fillScreen(0x0000);
  canvas->flush();
  Serial.printf("[LCD]  Canvas buffer: %d bytes (PSRAM: %s)\n",
    LCD_W * LCD_H * 2, psramFound() ? "yes" : "no");
}

void buddyDisplayPresent() {
  canvas->flush();
}

void buddyDisplaySetBrightness(uint8_t value) {
  panel->setBrightness(value);
}

void buddyDisplaySetRotation(uint8_t rotation) {
  canvas->setRotation(rotation);
  canvas->fillScreen(0x0000);
  canvas->flush();
}

// ============================================================
//  Arduino entry points
// ============================================================
void setup() {
  buddyAppSetup();
}

void loop() {
  buddyImuPoll();
  buddyAppLoop();
}
