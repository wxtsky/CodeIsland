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

// Approval voice reminder over the onboard ES8311 + speaker. Set to 0 to
// disable the audio task and drop the embedded voice clips (~300 KB).
#define BUDDY_VOICE_ENABLED 1
#if BUDDY_VOICE_ENABLED
#define BUDDY_HAS_VOICE 1
#include "ESP_I2S.h"
#include "es8311.h"
#include "voice_clips.h"
#endif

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

// --- Audio: ES8311 codec + speaker amp (official Waveshare pinout) ---
#define AUDIO_I2S_BCK  9
#define AUDIO_I2S_WS   45
#define AUDIO_I2S_DOUT 8
#define AUDIO_I2S_DIN  10
#define AUDIO_I2S_MCLK 42
#define AUDIO_PA_PIN   46
#define AUDIO_SAMPLE_RATE 16000
#define AUDIO_VOLUME      80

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

#if BUDDY_VOICE_ENABLED
// ============================================================
//  Voice reminder: ES8311 codec + speaker amp on a dedicated task
// ============================================================
I2SClass audioI2s;
es8311_handle_t audioCodec = nullptr;
QueueHandle_t voiceQueue = nullptr;
bool audioReady = false;

bool buddyAudioHardwareInit() {
  pinMode(AUDIO_PA_PIN, OUTPUT);
  digitalWrite(AUDIO_PA_PIN, LOW);

  audioI2s.setPins(AUDIO_I2S_BCK, AUDIO_I2S_WS, AUDIO_I2S_DOUT,
                   AUDIO_I2S_DIN, AUDIO_I2S_MCLK);
  if (!audioI2s.begin(I2S_MODE_STD, AUDIO_SAMPLE_RATE, I2S_DATA_BIT_WIDTH_16BIT,
                      I2S_SLOT_MODE_STEREO, I2S_STD_SLOT_BOTH)) {
    Serial.println("[VOICE] I2S init failed");
    return false;
  }

  audioCodec = es8311_create(0, ES8311_ADDRRES_0);
  if (!audioCodec) {
    Serial.println("[VOICE] ES8311 create failed");
    return false;
  }
  const es8311_clock_config_t clk = {
    .mclk_inverted = false,
    .sclk_inverted = false,
    .mclk_from_mclk_pin = true,
    .mclk_frequency = AUDIO_SAMPLE_RATE * 256,
    .sample_frequency = AUDIO_SAMPLE_RATE,
  };
  if (es8311_init(audioCodec, &clk, ES8311_RESOLUTION_16, ES8311_RESOLUTION_16) != ESP_OK ||
      es8311_sample_frequency_config(audioCodec, clk.mclk_frequency, clk.sample_frequency) != ESP_OK) {
    Serial.println("[VOICE] ES8311 init failed");
    return false;
  }
  es8311_microphone_config(audioCodec, false);
  es8311_voice_volume_set(audioCodec, AUDIO_VOLUME, NULL);
  return true;
}

// Voice clips are 8 kHz / 16-bit signed mono.  The ES8311/I2S runs at the
// official 16 kHz rate, so upsample 2x (linear midpoint + current sample)
// and duplicate mono to both stereo slots.
void buddyPlayVoicePcm(const uint8_t* data, uint16_t bytes) {
  int16_t frame[512];  // 256 stereo frames = 128 input samples upsampled 2x
  size_t remaining = bytes;
  int32_t prev = 0;
  bool havePrev = false;
  while (remaining >= 2) {
    size_t inSamples = remaining / 2;
    if (inSamples > 128) inSamples = 128;
    size_t outFrames = 0;
    for (size_t i = 0; i < inSamples; i++) {
      int16_t cur = (int16_t)((uint16_t)data[0] | ((uint16_t)data[1] << 8));
      data += 2;
      if (!havePrev) {
        prev = cur;
        havePrev = true;
      }
      int16_t mid = (int16_t)((prev + (int32_t)cur) / 2);
      frame[2 * outFrames] = mid;
      frame[2 * outFrames + 1] = mid;
      outFrames++;
      frame[2 * outFrames] = cur;
      frame[2 * outFrames + 1] = cur;
      outFrames++;
      prev = cur;
    }
    size_t written = audioI2s.write((const uint8_t*)frame, outFrames * 4);
    if (written == 0) break;
    remaining -= inSamples * 2;
  }
}

void buddyPlaySilence() {
  static const int16_t silence[1024] = {0};  // 32 ms at 16 kHz stereo
  audioI2s.write((const uint8_t*)silence, sizeof(silence));
}

void buddyVoiceTask(void*) {
  for (;;) {
    uint8_t sourceId = 0;
    if (xQueueReceive(voiceQueue, &sourceId, portMAX_DELAY) != pdTRUE) continue;
    const BuddyVoiceClip& nameClip = buddyVoiceNameForSource(sourceId);
    Serial.printf("[VOICE] play source=%u (%s)\n",
                  (unsigned)sourceId, nameForSource(sourceId));
    digitalWrite(AUDIO_PA_PIN, HIGH);
    delay(30);
    // Pre-roll: let the NS4150B amp and I2S DMA settle so the first
    // syllable ("您") is not clipped.
    buddyPlaySilence();
    buddyPlaySilence();
    buddyPlaySilence();
    buddyPlayVoicePcm(BUDDY_VOICE_PREFIX, (uint16_t)sizeof(BUDDY_VOICE_PREFIX));
    buddyPlaySilence();
    buddyPlayVoicePcm(nameClip.data, nameClip.bytes);
    buddyPlaySilence();
    buddyPlayVoicePcm(BUDDY_VOICE_SUFFIX, (uint16_t)sizeof(BUDDY_VOICE_SUFFIX));
    buddyPlaySilence();
    delay(20);
    digitalWrite(AUDIO_PA_PIN, LOW);
    Serial.println("[VOICE] done");
  }
}

void buddyAudioSetup() {
  if (!buddyAudioHardwareInit()) return;
  voiceQueue = xQueueCreate(4, sizeof(uint8_t));
  if (!voiceQueue) {
    Serial.println("[VOICE] queue alloc failed");
    return;
  }
  if (xTaskCreatePinnedToCore(buddyVoiceTask, "buddy_voice", 6144, nullptr, 1, nullptr, 0) != pdPASS) {
    Serial.println("[VOICE] task create failed");
    return;
  }
  audioReady = true;
  Serial.printf("[VOICE] ES8311 ready (%d Hz, volume %d)\n",
                AUDIO_SAMPLE_RATE, AUDIO_VOLUME);
}

void buddyVoiceAnnounce(uint8_t sourceId) {
  if (!audioReady || !voiceQueue) return;
  if (xQueueSend(voiceQueue, &sourceId, 0) == pdTRUE) {
    Serial.printf("[VOICE] announce source=%u (%s)\n",
                  (unsigned)sourceId, nameForSource(sourceId));
  }
}
#endif  // BUDDY_VOICE_ENABLED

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

#if BUDDY_VOICE_ENABLED
  buddyAudioSetup();
#endif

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
