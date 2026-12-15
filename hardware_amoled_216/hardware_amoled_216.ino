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
#include "TouchDrvCSTXXX.hpp"
#include "qmi8658_gravity.h"

#define BUDDY_USE_ARDUINO_GFX 1
#define BUDDY_HD_UI 1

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

// --- Touch (CST9220) ---
#define TP_INT 11
#define TP_RST 40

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
#define BUDDY_MASCOT_AREA_X 0
#define BUDDY_MASCOT_AREA_Y 66
#define BUDDY_MASCOT_AREA_W 274
#define BUDDY_MASCOT_AREA_H 410

#define BUDDY_DOT_W 12
#define BUDDY_DOT_H 6

#define BUDDY_NAME_Y        10
#define BUDDY_NAME_SIZE     2
#define BUDDY_NAME_PLAIN_Y   4
#define BUDDY_NAME_PLAIN_SIZE 4

#define BUDDY_WORKSPACE_Y     352
#define BUDDY_WORKSPACE_SIZE   2
#define BUDDY_WORK_WORKSPACE_Y 352
#define BUDDY_ALERT_WORKSPACE_Y 352

#define BUDDY_STATS_Y          382
#define BUDDY_STATS_TEXT_SIZE   2

#define BUDDY_TOOL_Y           388
#define BUDDY_TOOL_TEXT_SIZE     3
#define BUDDY_WORK_TOOL_Y      388
#define BUDDY_ALERT_TOOL_Y     382

#define BUDDY_TIMELINE_Y         412
#define BUDDY_TIMELINE_STEP       26
#define BUDDY_TIMELINE_MAX         2
#define BUDDY_TIMELINE_TEXT_SIZE   1
#define BUDDY_TIMELINE_X          20
#define BUDDY_TIMELINE_TEXT_OFFSET 18

#define BUDDY_HEATMAP_Y 472
#define BUDDY_HEATMAP_H   6

#define BUDDY_ALERT_HINT_Y1 416
#define BUDDY_ALERT_HINT_Y2 446
#define BUDDY_ALERT_HINT_SIZE 2

#define BUDDY_DONE_Y    414
#define BUDDY_DONE_SIZE   4

#define BUDDY_DEMO_Y    2
#define BUDDY_DEMO_SIZE 1

#define BUDDY_PAIR_TITLE_Y      40
#define BUDDY_PAIR_TITLE_SIZE    6
#define BUDDY_PAIR_HOST_Y      126
#define BUDDY_PAIR_HOST_SIZE     2
#define BUDDY_PAIR_ACCEPT_Y1   196
#define BUDDY_PAIR_ACCEPT_Y2   236
#define BUDDY_PAIR_ACCEPT_SIZE   3
#define BUDDY_PAIR_REJECT_Y1   304
#define BUDDY_PAIR_REJECT_Y2   334
#define BUDDY_PAIR_REJECT_SIZE   2
#define BUDDY_PAIR_TIMEOUT_Y   410
#define BUDDY_PAIR_TIMEOUT_SIZE  3

#define BUDDY_ONBOARD_TITLE_Y      6
#define BUDDY_ONBOARD_TITLE_SIZE   6
#define BUDDY_ONBOARD_NAME_Y      76
#define BUDDY_ONBOARD_NAME_SIZE    2
#define BUDDY_ONBOARD_SCAN_Y     100
#define BUDDY_ONBOARD_SCAN_SIZE    2
#define BUDDY_ONBOARD_QR_Y       140
#define BUDDY_ONBOARD_QR_SCALE     6
#define BUDDY_ONBOARD_HELP_Y     346
#define BUDDY_ONBOARD_HELP_STEP   25
#define BUDDY_ONBOARD_HELP_SIZE    2
#define BUDDY_ONBOARD_WAITING_Y  424
#define BUDDY_ONBOARD_WAITING_SIZE 2
#define BUDDY_ONBOARD_PAIRED_Y   424
#define BUDDY_ONBOARD_PAIRED_SIZE  2
#define BUDDY_ONBOARD_FOOTER_Y   452
#define BUDDY_ONBOARD_FOOTER_SIZE  1

// Mascot jump/breathe offsets are damped on the larger panel: at 0.6 the
// motion is still lively but tall sprites stay clear of the header.
#define BUDDY_ANIM_DY_SCALE 0.6f
#define BUDDY_ICON_SCALE 3

#include "../hardware/buddy_core.h"

Arduino_DataBus* bus = new Arduino_ESP32QSPI(
  LCD_CS, LCD_SCLK, LCD_SDIO0, LCD_SDIO1, LCD_SDIO2, LCD_SDIO3);

Arduino_CO5300* panel = new Arduino_CO5300(
  bus, LCD_RESET, 0 /* rotation */, LCD_W, LCD_H, 0, 0, 0, 0);

BuddyHDCanvas* canvas = nullptr;
bool imuReady = false;
BuddyImu::GravityFilter imuFilter;
unsigned long lastImuPoll = 0;

// --- Touch + local settings ---
TouchDrvCST92xx touch;
bool touchReady = false;
bool settingsOpen = false;
uint8_t settingsPage = 0;  // 0 = main settings, 1 = agent enable/disable list
bool voiceRuntimeEnabled = true;
uint8_t voiceRuntimeVolume = AUDIO_VOLUME;
bool touchDown = false;
int16_t touchStartX = 0, touchStartY = 0;
int16_t touchLastX = 0, touchLastY = 0;
unsigned long touchStartMs = 0;
unsigned long lastTouchPoll = 0;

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
  es8311_voice_volume_set(audioCodec, voiceRuntimeVolume, NULL);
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
  Serial.printf("[VOICE] ES8311 ready (%d Hz, volume %d, runtime %s)\n",
                AUDIO_SAMPLE_RATE, voiceRuntimeVolume,
                voiceRuntimeEnabled ? "on" : "off");
}

void buddyVoiceAnnounce(uint8_t sourceId) {
  if (!voiceRuntimeEnabled || !audioReady || !voiceQueue) return;
  if (xQueueSend(voiceQueue, &sourceId, 0) == pdTRUE) {
    Serial.printf("[VOICE] announce source=%u (%s)\n",
                  (unsigned)sourceId, nameForSource(sourceId));
  }
}
#endif  // BUDDY_VOICE_ENABLED

// ============================================================
//  CST9220 touch + swipe-up settings overlay
// ============================================================
void buddyTouchSetup() {
  touch.setPins(TP_RST, TP_INT);
  if (!touch.begin(Wire, CST92XX_SLAVE_ADDRESS, IIC_SDA, IIC_SCL)) {
    Serial.println("[TOUCH] CST9220 not found");
    return;
  }
  Serial.printf("[TOUCH] %s ready\n", touch.getModelName());
  touch.setMaxCoordinates(480, 480);
  touch.setSwapXY(true);
  touch.setMirrorXY(true, false);
  touchReady = true;
}

void buddyTouchToLogical(int16_t rawX, int16_t rawY, int16_t& lx, int16_t& ly) {
  uint8_t rot = tftRotationForBuddyOrientation(buddyScreenOrientation) & 0x03;
  switch (rot) {
    case 1: lx = rawY; ly = (int16_t)(479 - rawX); break;
    case 2: lx = (int16_t)(479 - rawX); ly = (int16_t)(479 - rawY); break;
    case 3: lx = (int16_t)(479 - rawY); ly = rawX; break;
    default: lx = rawX; ly = rawY; break;
  }
}

void buddyDrawButton(int16_t x, int16_t y, int16_t w, int16_t h,
                     const char* label, uint16_t fill, uint16_t textColor) {
  gfx->fillRoundRect(x, y, w, h, 16, fill);
  gfx->setTextSize(3);
  gfx->setTextColor(textColor);
  int16_t tw = buddyTextWidth(label, 3);
  int16_t lh = buddyTextHeight(3);
  gfx->setCursor(x + (w - tw) / 2, y + (h - lh) / 2 + 1);
  gfx->print(label);
}

void buddyDrawTextAt(const char* text, int16_t cx, int16_t y, uint8_t size, uint16_t color) {
  gfx->setTextSize(size);
  gfx->setTextColor(color);
  int16_t tw = buddyTextWidth(text, size);
  gfx->setCursor(cx - tw / 2, y);
  gfx->print(text);
}

void buddyDrawButtonSized(int16_t x, int16_t y, int16_t w, int16_t h,
                          const char* label, uint16_t fill, uint16_t textColor,
                          uint8_t textSize) {
  gfx->fillRoundRect(x, y, w, h, 16, fill);
  gfx->setTextSize(textSize);
  gfx->setTextColor(textColor);
  int16_t tw = buddyTextWidth(label, textSize);
  int16_t lh = buddyTextHeight(textSize);
  gfx->setCursor(x + (w - tw) / 2, y + (h - lh) / 2 + 1);
  gfx->print(label);
}

void buddyDrawAgentsScreen() {
  gfx->fillScreen(0x0000);
  drawCenteredText("Agents", 2, 4, RGB565(235, 235, 245));
  int enabledCount = 0;
  for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
    if (isAgentEnabledById(i)) enabledCount++;
  }
  char sub[48];
  snprintf(sub, sizeof(sub), "Tap to toggle - %d of %u enabled", enabledCount,
           (unsigned)NUM_SOURCE_IDS);
  drawCenteredText(sub, 42, 1, RGB565(100, 100, 118));

  const int16_t gridTop = 76;
  const int16_t rowPitch = 25;
  for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
    uint8_t col = (i < 12) ? 0 : 1;
    uint8_t row = (uint8_t)(i % 12);
    int16_t x = 16 + col * 232;
    int16_t y = gridTop + row * rowPitch;
    bool on = isAgentEnabledById(i);
    uint16_t boxCol = on ? RGB565(40, 175, 95) : RGB565(58, 60, 76);
    gfx->fillRoundRect(x, y + 3, 18, 18, 5, boxCol);
    if (on) {
      gfx->drawLine(x + 4, y + 12, x + 8, y + 16, 0xFFFF, 2.0f);
      gfx->drawLine(x + 8, y + 16, x + 14, y + 7, 0xFFFF, 2.0f);
    }
    gfx->setTextSize(1);
    gfx->setTextColor(on ? RGB565(225, 228, 238) : RGB565(105, 108, 125));
    gfx->setCursor(x + 26, y);
    gfx->print(nameForSource(i));
  }

  buddyDrawButtonSized(24, 404, 200, 52, "All On", RGB565(52, 52, 68), 0xFFFF, 3);
  buddyDrawButtonSized(256, 404, 200, 52, "Back", RGB565(52, 52, 68), 0xFFFF, 3);
}

void buddyDrawSettingsScreen() {
  if (settingsPage == 1) {
    buddyDrawAgentsScreen();
    return;
  }
  gfx->fillScreen(0x0000);
  drawCenteredText("Settings", 8, 5, RGB565(235, 235, 245));
  drawCenteredText("Swipe down to close", 68, 1, RGB565(100, 100, 118));

  // Voice reminder toggle
  gfx->setTextSize(3);
  gfx->setTextColor(RGB565(205, 205, 215));
  gfx->setCursor(28, 112);
  gfx->print("Voice");
  buddyDrawButton(300, 100, 152, 56, voiceRuntimeEnabled ? "ON" : "OFF",
                  voiceRuntimeEnabled ? RGB565(40, 180, 95) : RGB565(78, 78, 92),
                  0xFFFF);

  // Volume row
  gfx->setTextSize(3);
  gfx->setTextColor(RGB565(205, 205, 215));
  gfx->setCursor(28, 184);
  gfx->print("Volume");
  buddyDrawButton(190, 172, 80, 56, "-", RGB565(60, 60, 78), 0xFFFF);
  char valueBuf[8];
  snprintf(valueBuf, sizeof(valueBuf), "%u", (unsigned)voiceRuntimeVolume);
  buddyDrawTextAt(valueBuf, 315, 184, 3,
                  voiceRuntimeEnabled ? 0xFFFF : RGB565(110, 110, 120));
  buddyDrawButton(360, 172, 80, 56, "+", RGB565(60, 60, 78), 0xFFFF);

  // Brightness row
  gfx->setTextSize(3);
  gfx->setTextColor(RGB565(205, 205, 215));
  gfx->setCursor(28, 256);
  gfx->print("Brightness");
  buddyDrawButton(190, 244, 80, 56, "-", RGB565(60, 60, 78), 0xFFFF);
  snprintf(valueBuf, sizeof(valueBuf), "%u%%", (unsigned)buddyBrightnessPercent);
  buddyDrawTextAt(valueBuf, 315, 256, 3, 0xFFFF);
  buddyDrawButton(360, 244, 80, 56, "+", RGB565(60, 60, 78), 0xFFFF);

  // Agents row
  gfx->setTextSize(3);
  gfx->setTextColor(RGB565(205, 205, 215));
  gfx->setCursor(28, 328);
  gfx->print("Agents");
  int enabledCount = 0;
  for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
    if (isAgentEnabledById(i)) enabledCount++;
  }
  char agentBuf[16];
  snprintf(agentBuf, sizeof(agentBuf), "%d / %u", enabledCount, (unsigned)NUM_SOURCE_IDS);
  buddyDrawButton(190, 316, 250, 56, agentBuf, RGB565(60, 60, 78), 0xFFFF);

  // Close button
  buddyDrawButton(160, 400, 160, 56, "Close", RGB565(52, 52, 68), 0xFFFF);
}

void buddyAdjustVolume(int delta) {
  int v = (int)voiceRuntimeVolume + delta;
  if (v < 0) v = 0;
  if (v > 100) v = 100;
  voiceRuntimeVolume = (uint8_t)v;
  prefs.putUChar("vol", voiceRuntimeVolume);
#if BUDDY_VOICE_ENABLED
  if (audioCodec) es8311_voice_volume_set(audioCodec, voiceRuntimeVolume, NULL);
#endif
  Serial.printf("[CFG] volume=%u\n", (unsigned)voiceRuntimeVolume);
}

void buddyAdjustBrightness(int delta) {
  int v = (int)buddyBrightnessPercent + delta;
  if (v < BUDDY_BRIGHTNESS_MIN_PERCENT) v = BUDDY_BRIGHTNESS_MIN_PERCENT;
  if (v > BUDDY_BRIGHTNESS_MAX_PERCENT) v = BUDDY_BRIGHTNESS_MAX_PERCENT;
  buddyBrightnessPercent = (uint8_t)v;
  nvsDirty = true;
  Serial.printf("[CFG] brightness=%u%%\n", (unsigned)buddyBrightnessPercent);
}

void buddyToggleVoice() {
  voiceRuntimeEnabled = !voiceRuntimeEnabled;
  prefs.putBool("voice", voiceRuntimeEnabled);
  Serial.printf("[CFG] voice=%s\n", voiceRuntimeEnabled ? "on" : "off");
}

void buddyToggleAgent(uint8_t id) {
  if (id >= NUM_SOURCE_IDS) return;
  uint32_t next = buddyAgentMask ^ (1UL << id);
  if ((next & 0xFFFFUL) == 0) {
    Serial.println("[CFG] keep at least one mascot enabled");
    return;
  }
  buddyAgentMask = next;
  prefs.putULong("agents", buddyAgentMask);
  buddyOnAgentMaskChanged();
  Serial.printf("[CFG] agent %u (%s) = %s mask=0x%06lX\n",
                (unsigned)id, nameForSource(id),
                isAgentEnabledById(id) ? "on" : "off",
                (unsigned long)buddyAgentMask);
}

void buddyEnableAllAgents() {
  buddyAgentMask = AGENT_MASK_ALL_SOURCES;
  prefs.putULong("agents", buddyAgentMask);
  buddyOnAgentMaskChanged();
  Serial.printf("[CFG] all agents enabled mask=0x%06lX\n", (unsigned long)buddyAgentMask);
}

void buddyCloseSettings() {
  settingsOpen = false;
  buddySettingsOpen = false;
  settingsPage = 0;
  Serial.println("[SETTINGS] closed");
}

void buddySettingsTap(int16_t x, int16_t y) {
  Serial.printf("[SETTINGS] tap logical=(%d,%d) page=%u\n", x, y, settingsPage);
  if (settingsPage == 1) {
    if (y >= 394 && y <= 470) {
      if (x >= 16 && x <= 232) { buddyEnableAllAgents(); return; }
      if (x >= 248 && x <= 468) {
        settingsPage = 0;
        Serial.println("[SETTINGS] page=main");
        return;
      }
    }
    if (y >= 72 && y <= 376) {
      for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
        uint8_t col = (i < 12) ? 0 : 1;
        uint8_t row = (uint8_t)(i % 12);
        int16_t rx = 16 + col * 232;
        int16_t ry = 76 + row * 25;
        if (x >= rx && x <= rx + 222 && y >= ry - 1 && y <= ry + 23) {
          buddyToggleAgent(i);
          return;
        }
      }
    }
    return;
  }
  if (y >= 96 && y <= 162 && x >= 286) { buddyToggleVoice(); return; }
  if (y >= 166 && y <= 234) {
    if (x >= 178 && x <= 282) { buddyAdjustVolume(-10); return; }
    if (x >= 350 && x <= 456) { buddyAdjustVolume(+10); return; }
  }
  if (y >= 238 && y <= 306) {
    if (x >= 178 && x <= 282) { buddyAdjustBrightness(-10); return; }
    if (x >= 350 && x <= 456) { buddyAdjustBrightness(+10); return; }
  }
  if (y >= 310 && y <= 386 && x >= 178) {
    settingsPage = 1;
    Serial.println("[SETTINGS] page=agents");
    return;
  }
  if (y >= 392 && y <= 480 && x >= 140 && x <= 340) {
    buddyCloseSettings();
  }
}
void buddyTouchPoll() {
  if (!touchReady) return;
  unsigned long now = millis();
  if (now - lastTouchPoll < 20) return;
  lastTouchPoll = now;

  int16_t rx[5], ry[5];
  uint8_t points = touch.getPoint(rx, ry, touch.getSupportTouchPoint());
  bool down = points > 0;
  int16_t lx = 0, ly = 0;
  if (down) buddyTouchToLogical(rx[0], ry[0], lx, ly);

  if (down && !touchDown) {
    touchDown = true;
    touchStartX = touchLastX = lx;
    touchStartY = touchLastY = ly;
    touchStartMs = now;
  } else if (down) {
    touchLastX = lx;
    touchLastY = ly;
  } else if (touchDown) {
    touchDown = false;
    int16_t dx = (int16_t)(touchLastX - touchStartX);
    int16_t dy = (int16_t)(touchLastY - touchStartY);
    unsigned long dur = now - touchStartMs;
    if (settingsOpen) {
      if (dy > 70 && abs(dx) < 120 && dur < 1200) {
        settingsOpen = false;
        buddySettingsOpen = false;
        settingsPage = 0;
        Serial.println("[SETTINGS] closed (swipe down)");
      } else if (abs(dx) < 30 && abs(dy) < 30 && dur < 800) {
        buddySettingsTap(touchStartX, touchStartY);
      }
    } else if (appMode == MODE_AGENT && abs(dx) > 70 && abs(dy) < 60 && dur < 1200) {
      // Horizontal swipe: manually step through enabled Agents.
      buddyCarouselSwipe(dx < 0 ? 1 : -1, now);
    } else if (abs(dx) < 30 && abs(dy) < 30 && dur < 800) {
      // Tap: approval/question touch action sheet (drawn at bottom-left).
      if (appMode == MODE_AGENT) {
        buddyHandleApprovalTouch(touchStartX, touchStartY);
      }
    } else if (dy < -70 && abs(dx) < 140 && dur < 1200) {
      settingsOpen = true;
      buddySettingsOpen = true;
      settingsPage = 0;
      Serial.println("[SETTINGS] opened (swipe up)");
    }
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

  // Runtime settings from NVS (voice toggle / volume; brightness is restored
  // by buddy_core.h before the board hook runs).
  voiceRuntimeEnabled = prefs.getBool("voice", true);
  voiceRuntimeVolume = prefs.getUChar("vol", AUDIO_VOLUME);
  if (voiceRuntimeVolume > 100) voiceRuntimeVolume = 100;
  Serial.printf("[CFG]  Voice reminder=%s volume=%u\n",
                voiceRuntimeEnabled ? "on" : "off", (unsigned)voiceRuntimeVolume);

  buddyTouchSetup();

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
  canvas = new BuddyHDCanvas(LCD_W, LCD_H, panel);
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
  if (settingsOpen) {
    buddyDrawSettingsScreen();
  }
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
  buddyTouchPoll();
  buddyImuPoll();
  buddyAppLoop();
}
