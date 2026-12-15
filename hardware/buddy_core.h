#pragma once

// =========================================================
//  Buddy — multi-mascot Bluetooth pet, shared firmware core
//
//  This header contains everything that is independent of the
//  display/board: BLE protocol, pairing, scenes, mascot table and
//  layout drawing.  A board sketch provides the hardware hooks and
//  may override the layout macros below before including this file.
//
//  Board contract (implemented by the board .ino):
//    void buddyDisplaySetup();
//    void buddyDisplayPresent();
//    void buddyDisplaySetBrightness(uint8_t value);   // 0..255
//    void buddyDisplaySetRotation(uint8_t rotation);  // 0..3
//
//  Required board macros: LCD_W, LCD_H, BTN_PIN.
//  BUDDY_BOARD_NAME and every layout macro has a C6-compatible default.
//
//  This header defines globals and functions, so include it from exactly
//  one translation unit: the board's .ino file.
// =========================================================

#include <math.h>
#include <string.h>
#include <pgmspace.h>
#include <Preferences.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include "mascot_common.h"

#if !defined(LCD_W) || !defined(LCD_H)
#error "Board sketch must define LCD_W and LCD_H before including buddy_core.h"
#endif
#if !defined(BTN_PIN)
#error "Board sketch must define BTN_PIN before including buddy_core.h"
#endif

// ---------------------------------------------------------
//  Board defaults (override before including this header)
// ---------------------------------------------------------
#ifndef BUDDY_BOARD_NAME
#define BUDDY_BOARD_NAME "ESP32-C6-LCD-1.47"
#endif
#ifndef BUDDY_BUTTON_NAME
#define BUDDY_BUTTON_NAME "BOOT"
#endif

#ifndef LCD_ROT
#define LCD_ROT 0
#endif

#ifndef DEBOUNCE_MS
#define DEBOUNCE_MS 30
#endif
#ifndef LONG_PRESS_MS
#define LONG_PRESS_MS 600
#endif

#ifndef BUDDY_ACTIVE_BRIGHT
#define BUDDY_ACTIVE_BRIGHT 180   // 0-255
#endif
#ifndef BUDDY_SLEEP_BRIGHT
#define BUDDY_SLEEP_BRIGHT 80
#endif
#ifndef BUDDY_IDLE_BRIGHT
#define BUDDY_IDLE_BRIGHT 40
#endif
#ifndef BUDDY_IDLE_TIMEOUT_MS
#define BUDDY_IDLE_TIMEOUT_MS 30000UL
#endif

#ifndef BUDDY_FPS_ACTIVE
#define BUDDY_FPS_ACTIVE 25
#endif
#ifndef BUDDY_FPS_SLEEP
#define BUDDY_FPS_SLEEP 10
#endif
#define BUDDY_FRAME_MS_ACTIVE (1000 / BUDDY_FPS_ACTIVE)
#define BUDDY_FRAME_MS_SLEEP  (1000 / BUDDY_FPS_SLEEP)

// ---- Layout defaults: portrait 172x320 (ESP32-C6-LCD-1.47) ----
#ifndef BUDDY_NAME_Y
#define BUDDY_NAME_Y 8
#endif
#ifndef BUDDY_NAME_SIZE
#define BUDDY_NAME_SIZE 1
#endif
#ifndef BUDDY_NAME_PLAIN_Y
#define BUDDY_NAME_PLAIN_Y 6
#endif
#ifndef BUDDY_NAME_PLAIN_SIZE
#define BUDDY_NAME_PLAIN_SIZE 2
#endif

#ifndef BUDDY_WORKSPACE_Y
#define BUDDY_WORKSPACE_Y 224
#endif
#ifndef BUDDY_WORKSPACE_SIZE
#define BUDDY_WORKSPACE_SIZE 1
#endif
#ifndef BUDDY_WORKSPACE_COLOR
#define BUDDY_WORKSPACE_COLOR RGB565(80, 180, 220)
#endif

#ifndef BUDDY_WORK_WORKSPACE_Y
#define BUDDY_WORK_WORKSPACE_Y 292
#endif
#ifndef BUDDY_WORK_TOOL_Y
#define BUDDY_WORK_TOOL_Y 304
#endif
#ifndef BUDDY_ALERT_WORKSPACE_Y
#define BUDDY_ALERT_WORKSPACE_Y 274
#endif
#ifndef BUDDY_ALERT_TOOL_Y
#define BUDDY_ALERT_TOOL_Y 286
#endif

#ifndef BUDDY_TOOL_Y
#define BUDDY_TOOL_Y 240
#endif
#ifndef BUDDY_TOOL_TEXT_SIZE
#define BUDDY_TOOL_TEXT_SIZE 2
#endif
#ifndef BUDDY_TOOL_TEXT_COLOR
#define BUDDY_TOOL_TEXT_COLOR RGB565(120, 120, 130)
#endif

#ifndef BUDDY_STATS_Y
#define BUDDY_STATS_Y 236
#endif
#ifndef BUDDY_STATS_TEXT_SIZE
#define BUDDY_STATS_TEXT_SIZE 1
#endif
#ifndef BUDDY_STATS_COLOR
#define BUDDY_STATS_COLOR RGB565(100, 100, 120)
#endif

#ifndef BUDDY_TIMELINE_Y
#define BUDDY_TIMELINE_Y 248
#endif
#ifndef BUDDY_TIMELINE_STEP
#define BUDDY_TIMELINE_STEP 10
#endif
#ifndef BUDDY_TIMELINE_MAX
#define BUDDY_TIMELINE_MAX 5
#endif
#ifndef BUDDY_TIMELINE_TEXT_SIZE
#define BUDDY_TIMELINE_TEXT_SIZE 1
#endif
#ifndef BUDDY_TIMELINE_X
#define BUDDY_TIMELINE_X 14
#endif
#ifndef BUDDY_TIMELINE_TEXT_OFFSET
#define BUDDY_TIMELINE_TEXT_OFFSET (8 * BUDDY_ICON_SCALE)
#endif

#ifndef BUDDY_HEATMAP_Y
#define BUDDY_HEATMAP_Y (LCD_H - 24)
#endif
#ifndef BUDDY_HEATMAP_H
#define BUDDY_HEATMAP_H 8
#endif

#ifndef BUDDY_ALERT_HINT_Y1
#define BUDDY_ALERT_HINT_Y1 (LCD_H - 18)
#endif
#ifndef BUDDY_ALERT_HINT_Y2
#define BUDDY_ALERT_HINT_Y2 (LCD_H - 8)
#endif
#ifndef BUDDY_ALERT_HINT_SIZE
#define BUDDY_ALERT_HINT_SIZE 1
#endif

#ifndef BUDDY_DONE_Y
#define BUDDY_DONE_Y (LCD_H - 30)
#endif
#ifndef BUDDY_DONE_SIZE
#define BUDDY_DONE_SIZE 2
#endif

#ifndef BUDDY_DEMO_Y
#define BUDDY_DEMO_Y 0
#endif
#ifndef BUDDY_DEMO_SIZE
#define BUDDY_DEMO_SIZE 1
#endif

#ifndef BUDDY_DOT_W
#define BUDDY_DOT_W 6
#endif
#ifndef BUDDY_DOT_H
#define BUDDY_DOT_H 3
#endif

// ---- Pair confirmation screen ----
#ifndef BUDDY_PAIR_TITLE_Y
#define BUDDY_PAIR_TITLE_Y 40
#endif
#ifndef BUDDY_PAIR_TITLE_SIZE
#define BUDDY_PAIR_TITLE_SIZE 3
#endif
#ifndef BUDDY_PAIR_HOST_Y
#define BUDDY_PAIR_HOST_Y 80
#endif
#ifndef BUDDY_PAIR_HOST_SIZE
#define BUDDY_PAIR_HOST_SIZE 1
#endif
#ifndef BUDDY_PAIR_ACCEPT_Y1
#define BUDDY_PAIR_ACCEPT_Y1 140
#endif
#ifndef BUDDY_PAIR_ACCEPT_Y2
#define BUDDY_PAIR_ACCEPT_Y2 162
#endif
#ifndef BUDDY_PAIR_ACCEPT_SIZE
#define BUDDY_PAIR_ACCEPT_SIZE 2
#endif
#ifndef BUDDY_PAIR_REJECT_Y1
#define BUDDY_PAIR_REJECT_Y1 210
#endif
#ifndef BUDDY_PAIR_REJECT_Y2
#define BUDDY_PAIR_REJECT_Y2 224
#endif
#ifndef BUDDY_PAIR_REJECT_SIZE
#define BUDDY_PAIR_REJECT_SIZE 1
#endif
#ifndef BUDDY_PAIR_TIMEOUT_Y
#define BUDDY_PAIR_TIMEOUT_Y (LCD_H - 30)
#endif
#ifndef BUDDY_PAIR_TIMEOUT_SIZE
#define BUDDY_PAIR_TIMEOUT_SIZE 2
#endif

// ---- Onboarding screen ----
#ifndef BUDDY_ONBOARD_TITLE_Y
#define BUDDY_ONBOARD_TITLE_Y 22
#endif
#ifndef BUDDY_ONBOARD_TITLE_SIZE
#define BUDDY_ONBOARD_TITLE_SIZE 3
#endif
#ifndef BUDDY_ONBOARD_NAME_Y
#define BUDDY_ONBOARD_NAME_Y 50
#endif
#ifndef BUDDY_ONBOARD_NAME_SIZE
#define BUDDY_ONBOARD_NAME_SIZE 1
#endif
#ifndef BUDDY_ONBOARD_SCAN_Y
#define BUDDY_ONBOARD_SCAN_Y 64
#endif
#ifndef BUDDY_ONBOARD_SCAN_SIZE
#define BUDDY_ONBOARD_SCAN_SIZE 1
#endif
#ifndef BUDDY_ONBOARD_QR_Y
#define BUDDY_ONBOARD_QR_Y 84
#endif
#ifndef BUDDY_ONBOARD_QR_SCALE
#define BUDDY_ONBOARD_QR_SCALE 4
#endif
#ifndef BUDDY_ONBOARD_HELP_Y
#define BUDDY_ONBOARD_HELP_Y (BUDDY_ONBOARD_QR_Y + CODEISLAND_QR_SIZE * BUDDY_ONBOARD_QR_SCALE + 16)
#endif
#ifndef BUDDY_ONBOARD_HELP_STEP
#define BUDDY_ONBOARD_HELP_STEP 14
#endif
#ifndef BUDDY_ONBOARD_HELP_SIZE
#define BUDDY_ONBOARD_HELP_SIZE 1
#endif
#ifndef BUDDY_ONBOARD_WAITING_Y
#define BUDDY_ONBOARD_WAITING_Y (BUDDY_ONBOARD_HELP_Y + 50)
#endif
#ifndef BUDDY_ONBOARD_WAITING_SIZE
#define BUDDY_ONBOARD_WAITING_SIZE 1
#endif
#ifndef BUDDY_ONBOARD_PAIRED_Y
#define BUDDY_ONBOARD_PAIRED_Y (BUDDY_ONBOARD_WAITING_Y + 14)
#endif
#ifndef BUDDY_ONBOARD_PAIRED_SIZE
#define BUDDY_ONBOARD_PAIRED_SIZE 1
#endif
#ifndef BUDDY_ONBOARD_FOOTER_Y
#define BUDDY_ONBOARD_FOOTER_Y (LCD_H - 18)
#endif
#ifndef BUDDY_ONBOARD_FOOTER_SIZE
#define BUDDY_ONBOARD_FOOTER_SIZE 1
#endif

// --- QR code for https://github.com/wxtsky/CodeIsland (version 3, ECC M, border 2).
#define CODEISLAND_QR_SIZE 33
static const char CODEISLAND_QR[CODEISLAND_QR_SIZE][CODEISLAND_QR_SIZE + 1] PROGMEM = {
  "000000000000000000000000000000000",
  "000000000000000000000000000000000",
  "001111111011101101000110111111100",
  "001000001010010100000010100000100",
  "001011101001110000001110101110100",
  "001011101011100011010010101110100",
  "001011101001001011100100101110100",
  "001000001001110100110100100000100",
  "001111111010101010101010111111100",
  "000000000011111001111010000000000",
  "001011011101110101111010100101100",
  "000110100100110110110110111000100",
  "000100111011111100110001010011000",
  "001111000001000000101011101000100",
  "000001011111010011011010000110000",
  "001010110011111011100100100011100",
  "001000101010000100111110100011100",
  "000000010000001011100111111001000",
  "000011101101011011011110001101000",
  "000001000111010011000000010111000",
  "001010001110111111111010111010000",
  "000011000101110111011000111010000",
  "000111011001111110011011111110000",
  "000000000010001000111010001111100",
  "001111111011001010101110101101000",
  "001000001011011110101010001100100",
  "001011101001000000010011111010000",
  "001011101010001100110101011100100",
  "001011101011010100001010010010100",
  "001000001000010111101011010101000",
  "001111111010101100001111100001000",
  "000000000000000000000000000000000",
  "000000000000000000000000000000000",
};

// --- BLE UUIDs ---
// Device name is generated at runtime as "Buddy-XXXXXX" using the lower
// 24 bits of the eFuse MAC, so multiple Buddies can be distinguished.
#define BLE_DEVICE_NAME_PREFIX "Buddy-"
#define BLE_DEVICE_NAME_LEN  16   // "Buddy-" + 6 hex + NUL + headroom
static char bleDeviceName[BLE_DEVICE_NAME_LEN] = "Buddy";
#define SERVICE_UUID         "0000beef-0000-1000-8000-00805f9b34fb"
#define CHARACTERISTIC_UUID  "0000beef-0001-1000-8000-00805f9b34fb"
#define NOTIFY_CHAR_UUID     "0000beef-0002-1000-8000-00805f9b34fb"

// --- Buddy config frames ---
#define BUDDY_BRIGHTNESS_FRAME          0xFE
#define BUDDY_ORIENTATION_FRAME         0xFD
#define BUDDY_BRIGHTNESS_MIN_PERCENT    10
#define BUDDY_BRIGHTNESS_MAX_PERCENT    100
#define BUDDY_BRIGHTNESS_DEFAULT_PERCENT 70
#define BUDDY_SCREEN_UP                 0
#define BUDDY_SCREEN_DOWN               1

// --- Pairing protocol ---
#define PAIR_REQUEST_MARKER    0xE0
#define UNPAIR_MARKER          0xE1
#define PAIR_ACCEPTED_MARKER   0xE0
#define PAIR_REJECTED_MARKER   0xE1
#define PAIR_PENDING_MARKER    0xE2
#define CAPABILITY_NOTIFY_MARKER 0xE3
#define CAPABILITY_RICH_INFO     0x01
#define QUOTA_FRAME_MARKER       0xED
#define RICH_TEXT_FRAME_MARKER   0xEE
#define RICH_FIELD_MODEL         0
#define RICH_FIELD_ACTIVITY      1
#define RICH_FIELD_WORKSPACE     2
#define RICH_MODEL_MAX_BYTES     48
#define RICH_ACTIVITY_MAX_BYTES  64
#define RICH_WORKSPACE_MAX_BYTES 40
#define RICH_MAX_SEGMENT_BYTES   16
#define BUDDY_QUOTA_PROVIDERS    2
#define BUDDY_QUOTA_MAX_WINDOWS  3
#define HOST_ID_LENGTH         6
#define PAIR_CONFIRM_TIMEOUT_MS 30000UL
#define PAIR_REJECT_DELAY_MS   500UL
#define SUPER_LONG_PRESS_MS    3000

// --- Agent state from BLE ---
volatile uint8_t  bleSourceId = 0;    // 0=claude, 1=codex, ...
volatile uint8_t  bleStatusId = 0;    // 0=idle, 1=processing, 2=running, 3=waitApproval, 4=waitQuestion
volatile bool     bleConnected = false;
volatile uint16_t bleConnId = 0;
volatile bool     bleConnIdValid = false;
volatile unsigned long lastBleData = 0;
volatile uint8_t  buddyBrightnessPercent = BUDDY_BRIGHTNESS_DEFAULT_PERCENT;
volatile uint8_t  buddyScreenOrientation = BUDDY_SCREEN_UP;
volatile bool     buddyOrientationDirty = false;
// Optional board IMU: canvas rotation (0..3) that keeps the UI upright for
// the current physical orientation.  Boards without an IMU leave it at 0.
volatile uint8_t  buddyGravityRotation = 0;
volatile bool     buddyGravityDirty = false;
// Set by a board while a local settings overlay is open: keep active frame
// rate/brightness so the overlay is responsive and readable.
volatile bool     buddySettingsOpen = false;
char              bleToolName[18] = {0};
char              bleWorkspaceName[20] = {0};
char              bleModelName[20] = {0};
// Extended info for HD boards (segmented 0xEE frames); legacy C6 display
// keeps using the short buffers above so its 172px layout is unchanged.
char              bleModelFull[RICH_MODEL_MAX_BYTES + 1] = {0};
char              bleWorkspaceFull[RICH_WORKSPACE_MAX_BYTES + 1] = {0};
char              bleActivityDetail[RICH_ACTIVITY_MAX_BYTES + 1] = {0};
uint8_t           bleRichTextNext[3] = {0};

// Subscription quota snapshots sent by the Mac (0xED frames):
// provider 0 = Claude (5h, weekly, scoped weekly), provider 1 = Codex (5h, weekly).
struct QuotaWindowState {
  uint8_t percent;        // 0xFF = unavailable
  uint16_t resetMinutes;  // 0 = unknown / already reset
};
struct QuotaProviderState {
  uint8_t windowCount;
  char label[8];          // scoped model name or Codex plan
  QuotaWindowState windows[BUDDY_QUOTA_MAX_WINDOWS];
};
QuotaProviderState bleQuota[BUDDY_QUOTA_PROVIDERS] = {};
BLECharacteristic* pNotifyChar = nullptr;
portMUX_TYPE      bleMux = portMUX_INITIALIZER_UNLOCKED;

// --- Session stats from BLE ---
uint8_t bleActiveSessionCount = 0;
uint8_t bleTotalSessionCount = 0;
uint16_t bleToolCallCount = 0;
uint8_t bleSessionDurationMin = 0;

// --- Subagent count ---
uint8_t bleSubagentCount = 0;

// --- Progress-aware animation ---
volatile unsigned long lastBleWriteTime = 0;
volatile unsigned long bleWriteInterval = 5000;

// --- Transient animation ---
enum TransientAnim { ANIM_NONE, ANIM_CELEBRATE, ANIM_FRUSTRATED };
TransientAnim pendingAnim = ANIM_NONE;
unsigned long animStartTime = 0;
#define ANIM_DURATION_MS 2000

// --- Tool history ---
#define MAX_TOOL_HISTORY 10
struct ToolHistEntry {
    char name[12];
    bool success;
};
ToolHistEntry toolHistory[MAX_TOOL_HISTORY];
uint8_t toolHistCount = 0;

// --- Activity heatmap ---
uint8_t heatmap[24] = {0};
uint8_t heatmapSlot = 0;
uint8_t bleCurrentHour = 255;
bool heatmapStatsBaselineReady = false;

// --- Global bored flag (checked by mascot sleep functions) ---
bool globalBored = false;
float globalBoredEyeOffsetX = 0.0f;

// --- Activity-based time scale for work animations ---
float globalWorkTimeScale = 1.0f;

// --- NVS persistence ---
Preferences prefs;
unsigned long lastNvsSave = 0;
volatile bool nvsDirty = false;
#define NVS_DEBOUNCE_MS 5000

#ifdef BUDDY_OTA_ENABLED
// --- OTA state ---
bool otaEnabled = false;
volatile bool otaPending = false;
char otaSsid[33] = {0};
char otaPassword[65] = {0};
#endif

// --- Dirty flags for partial screen refresh ---
volatile bool headerDirty = true;
volatile bool infoDirty = true;
// Track previous values for dirty detection
uint8_t prevSourceId = 0xFF;
uint8_t prevStatusId = 0xFF;
char prevToolName[18] = {0};
char prevWorkspaceName[20] = {0};

// --- Scenes ---
enum Scene { SCENE_SLEEP, SCENE_WORK, SCENE_ALERT, SCENE_QUESTION, SCENE_COUNT };

// --- App mode ---
enum AppMode { MODE_ONBOARD, MODE_DEMO, MODE_AGENT, MODE_PAIR_CONFIRM };
volatile AppMode appMode = MODE_ONBOARD;
bool hasEverConnected = false;

// --- Pairing state ---
// These are accessed from both BLE callbacks (may run on BLE task) and loop().
// Use volatile + bleMux for compound reads/writes.
volatile bool isPaired = false;
uint8_t pairedHostId[HOST_ID_LENGTH] = {0};
uint8_t pendingHostId[HOST_ID_LENGTH] = {0};
volatile unsigned long pairRequestTime = 0;
volatile bool pairRejectPending = false;
volatile unsigned long pairRejectTime = 0;
volatile bool pairAuthenticated = false;
bool superLongPressFired = false;

// --- Include all mascot headers ---
#include "mascot_clawd.h"
#include "mascot_dex.h"
#include "mascot_gemini.h"
#include "mascot_cursor.h"
#include "mascot_copilot.h"
#include "mascot_trae.h"
#include "mascot_qoder.h"
#include "mascot_droid.h"
#include "mascot_buddy.h"
#include "mascot_stepfun.h"
#include "mascot_opencode.h"
#include "mascot_qwen.h"
#include "mascot_antigrav.h"
#include "mascot_workbuddy.h"
#include "mascot_hermes.h"
#include "mascot_kimi.h"

// --- Drawing canvas, created by the board's buddyDisplaySetup() ---
BuddyCanvas* gfx = nullptr;

// --- Board hardware hooks ---
void buddyDisplaySetup();
void buddyDisplayPresent();
void buddyDisplaySetBrightness(uint8_t value);
void buddyDisplaySetRotation(uint8_t rotation);
#ifdef BUDDY_HAS_VOICE
void buddyVoiceAnnounce(uint8_t sourceId);
#endif

// --- Mascot function pointer table ---
typedef void (*DrawFunc)(float t);

struct Mascot {
  DrawFunc sleep;
  DrawFunc work;
  DrawFunc alert;
  DrawFunc question;
  const char* name;
};

#define NUM_MASCOTS 16

Mascot mascots[NUM_MASCOTS] = {
  { clawdSleep,     clawdWork,     clawdAlert,     clawdQuestion,     "Claude"      },  // 0
  { dexSleep,       dexWork,       dexAlert,       dexQuestion,       "Codex"       },  // 1
  { geminiSleep,    geminiWork,    geminiAlert,    geminiQuestion,    "Gemini"      },  // 2
  { cursorSleep,    cursorWork,    cursorAlert,    cursorQuestion,    "Cursor"      },  // 3
  { copilotSleep,   copilotWork,   copilotAlert,   copilotQuestion,   "Copilot"     },  // 4
  { traeSleep,      traeWork,      traeAlert,      traeQuestion,      "Trae"        },  // 5
  { qoderSleep,     qoderWork,     qoderAlert,     qoderQuestion,     "Qoder"       },  // 6
  { droidSleep,     droidWork,     droidAlert,     droidQuestion,     "Factory"     },  // 7
  { buddySleep,     buddyWork,     buddyAlert,     buddyQuestion,     "CodeBuddy"   },  // 8
  { stepfunSleep,   stepfunWork,   stepfunAlert,   stepfunQuestion,   "StepFun"     },  // 9
  { opencodeSleep,  opencodeWork,  opencodeAlert,  opencodeQuestion,  "OpenCode"    },  // 10
  { qwenSleep,      qwenWork,      qwenAlert,      qwenQuestion,      "Qwen"        },  // 11
  { antigravSleep,  antigravWork,  antigravAlert,  antigravQuestion,  "AntiGravity" },  // 12
  { workbuddySleep, workbuddyWork, workbuddyAlert, workbuddyQuestion, "WorkBuddy"  },  // 13
  { hermesSleep,    hermesWork,    hermesAlert,    hermesQuestion,    "Hermes"      },  // 14
  { kimiSleep,      kimiWork,      kimiAlert,      kimiQuestion,      "Kimi"        },  // 15
};

// --- Source ids 16..23: agents with no sprite of their own here yet ---
// CodeIsland sends each of these agents its own sourceId. Until they get a
// sprite, each is drawn as the mascot in `sprite` under its own name: MiMo (an
// OpenCode fork) as OpenCode, the rest as Claude, which is how they were all
// drawn before they had an id. An id past this table draws Claude, as before.
struct StandInMascot {
  const char* name;
  uint8_t sprite;
};

const StandInMascot standInMascots[] = {
  { "Grok",     0  },  // 16
  { "Cline",    0  },  // 17
  { "Pi",       0  },  // 18
  { "OpenClaw", 0  },  // 19
  { "Kiro",     0  },  // 20
  { "MiniMax",  0  },  // 21
  { "AiWork",   0  },  // 22
  { "MiMo",     10 },  // 23
};

#define NUM_SOURCE_IDS (NUM_MASCOTS + sizeof(standInMascots) / sizeof(standInMascots[0]))

// The sprite drawn for an on-wire sourceId.
uint8_t spriteForSource(uint8_t sourceId) {
  if (sourceId < NUM_MASCOTS) return sourceId;
  if (sourceId < NUM_SOURCE_IDS) return standInMascots[sourceId - NUM_MASCOTS].sprite;
  return 0;
}

// The name shown for an on-wire sourceId.
const char* nameForSource(uint8_t sourceId) {
  if (sourceId < NUM_MASCOTS) return mascots[sourceId].name;
  if (sourceId < NUM_SOURCE_IDS) return standInMascots[sourceId - NUM_MASCOTS].name;
  return mascots[0].name;
}

// --- Device-side agent filter / carousel selection ---
// Bit i = sourceId i enabled (0..23). Default: all selected. Persisted in
// NVS key "agents" from the AMOLED settings overlay.
#define AGENT_MASK_DEFAULT 0x00FFFFFFUL
#define AGENT_MASK_ALL_SOURCES 0x00FFFFFFUL
uint32_t buddyAgentMask = AGENT_MASK_DEFAULT;
volatile bool bleSessionInfoSuppressed = false;
bool bleAllowedAgentSeen = false;

inline bool isAgentEnabledById(uint8_t sourceId) {
  if (sourceId >= NUM_SOURCE_IDS) return true;
  return ((buddyAgentMask >> sourceId) & 1UL) != 0;
}

// Next enabled mascot index (0..NUM_MASCOTS-1) after `from`.
uint8_t nextEnabledMascot(uint8_t from) {
  for (uint8_t i = 1; i <= NUM_MASCOTS; ++i) {
    uint8_t idx = (uint8_t)((from + i) % NUM_MASCOTS);
    if (isAgentEnabledById(idx)) return idx;
  }
  return (uint8_t)(from % NUM_MASCOTS);
}

// First enabled mascot index (fallback 0). The settings UI keeps at least one
// of the 16 mascot slots enabled.
uint8_t firstEnabledMascot() {
  for (uint8_t i = 0; i < NUM_MASCOTS; ++i) {
    if (isAgentEnabledById(i)) return i;
  }
  return 0;
}

#if defined(BUDDY_HD_UI)
// --- Per-agent cached info + device-driven Agent carousel ---
// The Mac sends info for one displayed session at a time (it rotates active
// sessions); the firmware caches each sourceId's latest snapshot so the
// dashboard carousel can rotate through every enabled Agent showing its own
// mascot + activity details + matching subscription quota.
#define AGENT_SLOT_HISTORY 4
#ifndef AGENT_SLOT_STALE_MS
#define AGENT_SLOT_STALE_MS 60000UL
#endif
#ifndef BUDDY_AGENT_CAROUSEL_MS
#define BUDDY_AGENT_CAROUSEL_MS 5000UL
#endif

struct AgentSlotState {
  bool seen;
  unsigned long lastSeenMs;
  uint8_t status;
  char tool[18];
  char model[RICH_MODEL_MAX_BYTES + 1];
  char workspace[RICH_WORKSPACE_MAX_BYTES + 1];
  char activity[RICH_ACTIVITY_MAX_BYTES + 1];
  uint8_t activeSessions;
  uint8_t totalSessions;
  uint8_t durationMin;
  uint8_t subagents;
  uint16_t toolCalls;
  ToolHistEntry hist[AGENT_SLOT_HISTORY];
  uint8_t histCount;
};

AgentSlotState agentSlots[NUM_SOURCE_IDS] = {};
uint8_t hdCarouselSource = 0;
uint8_t hdCarouselPinned = 0xFF;
bool hdBuddyForceFullRedraw = false;
unsigned long hdCarouselLastAdvance = 0;
AppMode hdCarouselLastMode = MODE_ONBOARD;

static void slotCopyText(char* dst, size_t cap, const char* src) {
  if (!cap) return;
  size_t n = src ? strlen(src) : 0;
  if (n >= cap) n = cap - 1;
  if (n) memcpy(dst, src, n);
  dst[n] = '\0';
}

uint8_t firstEnabledSource() {
  for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
    if (isAgentEnabledById(i)) return i;
  }
  return 0;
}

uint8_t nextEnabledSource(uint8_t from) {
  for (uint8_t i = 1; i <= NUM_SOURCE_IDS; ++i) {
    uint8_t idx = (uint8_t)((from + i) % NUM_SOURCE_IDS);
    if (isAgentEnabledById(idx)) return idx;
  }
  return (uint8_t)(from % NUM_SOURCE_IDS);
}

// Copy the current live BLE session state into its per-source slot.
void syncCurrentAgentSlot(unsigned long now) {
  portENTER_CRITICAL(&bleMux);
  if (bleSessionInfoSuppressed || !bleAllowedAgentSeen) {
    portEXIT_CRITICAL(&bleMux);
    return;
  }
  uint8_t src = bleSourceId;
  if (src >= NUM_SOURCE_IDS) src = 0;
  AgentSlotState& slot = agentSlots[src];
  slot.seen = true;
  slot.lastSeenMs = now;
  slot.status = bleStatusId;
  memcpy(slot.tool, bleToolName, sizeof(slot.tool));
  if (bleModelFull[0] != '\0') slotCopyText(slot.model, sizeof(slot.model), bleModelFull);
  else slotCopyText(slot.model, sizeof(slot.model), bleModelName);
  if (bleWorkspaceFull[0] != '\0') slotCopyText(slot.workspace, sizeof(slot.workspace), bleWorkspaceFull);
  else slotCopyText(slot.workspace, sizeof(slot.workspace), bleWorkspaceName);
  slotCopyText(slot.activity, sizeof(slot.activity), bleActivityDetail);
  slot.activeSessions = bleActiveSessionCount;
  slot.totalSessions = bleTotalSessionCount;
  slot.toolCalls = bleToolCallCount;
  slot.durationMin = bleSessionDurationMin;
  slot.subagents = bleSubagentCount;
  int total = toolHistCount;
  if (total > MAX_TOOL_HISTORY) total = MAX_TOOL_HISTORY;
  int n = 0;
  for (int i = total - 1; i >= 0 && n < AGENT_SLOT_HISTORY; --i) {
    slot.hist[n++] = toolHistory[i];
  }
  slot.histCount = (uint8_t)n;
  portEXIT_CRITICAL(&bleMux);
}

// Advance the Agent carousel; urgent waiting states pin the carousel.
void hdAgentCarouselTick(unsigned long now) {
  if (appMode != MODE_AGENT) {
    hdCarouselLastMode = appMode;
    return;
  }
  if (hdCarouselLastMode != MODE_AGENT) {
    hdCarouselLastMode = MODE_AGENT;
    hdCarouselSource = firstEnabledSource();
    hdCarouselPinned = 0xFF;
    hdCarouselLastAdvance = now;
  }
  if (!isAgentEnabledById(hdCarouselSource)) {
    hdCarouselSource = firstEnabledSource();
  }
  if (hdCarouselPinned != 0xFF) {
    if (!isAgentEnabledById(hdCarouselPinned)) {
      hdCarouselPinned = 0xFF;
    } else {
      hdCarouselSource = hdCarouselPinned;
      return;
    }
  }
  if ((now - hdCarouselLastAdvance) >= BUDDY_AGENT_CAROUSEL_MS) {
    hdCarouselLastAdvance = now;
    hdCarouselSource = nextEnabledSource(hdCarouselSource);
  }
  static uint8_t lastLoggedSource = 0xFF;
  if (hdCarouselSource != lastLoggedSource) {
    lastLoggedSource = hdCarouselSource;
    Serial.printf("[CAROUSEL] -> %s (#%u)\n",
                  nameForSource(hdCarouselSource), hdCarouselSource);
  }
}

bool hdSlotFresh(const AgentSlotState& slot, unsigned long now) {
  // BLE callbacks run concurrently and may stamp lastSeenMs a few ms ahead of
  // the loop's `now` snapshot; use a signed delta so a "future" stamp counts
  // as fresh instead of wrapping unsigned and flapping stale.
  if (!slot.seen) return false;
  int32_t age = (int32_t)(now - slot.lastSeenMs);
  return age <= (int32_t)AGENT_SLOT_STALE_MS;
}

uint8_t hdCarouselEffectiveStatus(unsigned long now) {
  uint8_t src = hdCarouselSource;
  bool fresh = false;
  uint8_t status = 0;
  portENTER_CRITICAL(&bleMux);
  if (src < NUM_SOURCE_IDS) {
    fresh = hdSlotFresh(agentSlots[src], now);
    status = agentSlots[src].status;
  }
  portEXIT_CRITICAL(&bleMux);
  return fresh ? status : 0;
}

uint8_t hdCarouselSubagentCount(unsigned long now) {
  uint8_t src = hdCarouselSource;
  uint8_t count = 0;
  portENTER_CRITICAL(&bleMux);
  if (src < NUM_SOURCE_IDS && hdSlotFresh(agentSlots[src], now)) {
    count = agentSlots[src].subagents;
  }
  portEXIT_CRITICAL(&bleMux);
  return count;
}

uint8_t previousEnabledSource(uint8_t from) {
  for (uint8_t i = 1; i <= NUM_SOURCE_IDS; ++i) {
    uint8_t idx = (uint8_t)((from + NUM_SOURCE_IDS - i) % NUM_SOURCE_IDS);
    if (isAgentEnabledById(idx)) return idx;
  }
  return (uint8_t)(from % NUM_SOURCE_IDS);
}

// Manual Agent switch from a horizontal touch swipe.
void buddyCarouselSwipe(int8_t direction, unsigned long now) {
  if (appMode != MODE_AGENT) return;
  hdCarouselPinned = 0xFF;
  hdCarouselSource = direction > 0 ? nextEnabledSource(hdCarouselSource)
                                   : previousEnabledSource(hdCarouselSource);
  hdCarouselLastAdvance = now;
  Serial.printf("[CAROUSEL] swipe -> %s (#%u)\n",
                nameForSource(hdCarouselSource), hdCarouselSource);
}

// Approval/question touch controls shown in the lower-left mascot column.
bool hdBuddyApprovalActionsVisible() {
  if (appMode != MODE_AGENT) return false;
  bool visible = false;
  portENTER_CRITICAL(&bleMux);
  visible = bleConnected && !bleSessionInfoSuppressed && bleAllowedAgentSeen &&
            (bleStatusId == 3 || bleStatusId == 4) &&
            hdCarouselSource == bleSourceId;
  portEXIT_CRITICAL(&bleMux);
  return visible;
}

uint8_t hdApprovalButtonCount(uint8_t statusId, uint8_t sourceId) {
  if (statusId == 3 && sourceId == 12) return 1;  // AntiGravity is display-only
  return 2;
}

void hdApprovalButtonRect(uint8_t index, uint8_t count,
                          int16_t& x, int16_t& y, int16_t& w, int16_t& h) {
  const int16_t sheetX = 12, sheetY = 404;
  const int16_t sheetW = 250, sheetH = 58, gap = 12;
  if (count <= 1) {
    x = sheetX;
    w = sheetW;
  } else {
    w = (int16_t)((sheetW - gap) / 2);
    x = (int16_t)(sheetX + index * (w + gap));
  }
  y = sheetY;
  h = sheetH;
}

bool buddyHandleApprovalTouch(int16_t x, int16_t y) {
  if (!hdBuddyApprovalActionsVisible()) return false;
  uint8_t statusId, sourceId;
  portENTER_CRITICAL(&bleMux);
  statusId = bleStatusId;
  sourceId = bleSourceId;
  portEXIT_CRITICAL(&bleMux);
  uint8_t count = hdApprovalButtonCount(statusId, sourceId);
  int hit = -1;
  for (uint8_t i = 0; i < count; ++i) {
    int16_t bx, by, bw, bh;
    hdApprovalButtonRect(i, count, bx, by, bw, bh);
    if (x >= bx && x < bx + bw && y >= by && y < by + bh) {
      hit = (int)i;
      break;
    }
  }
  if (hit < 0) return false;

  uint8_t payload;
  if (statusId == 3 && sourceId != 12) {
    payload = (hit == 0) ? 0xF0 : 0xF1;  // approve / deny
  } else if (statusId == 3) {
    payload = sourceId;                  // AntiGravity: focus its window
  } else {
    payload = (hit == 0) ? sourceId : 0xF2;  // question: open / skip
  }
  if (pNotifyChar) {
    pNotifyChar->setValue(&payload, 1);
    pNotifyChar->notify();
  }
  Serial.printf("[TOUCH] action source=%u status=%u payload=0x%02X\n",
                (unsigned)sourceId, (unsigned)statusId, (unsigned)payload);
  return true;
}
#endif  // BUDDY_HD_UI

#ifdef BUDDY_HAS_VOICE
// Announce when an agent enters "waiting for approval" (status 3).  The Mac
// repeats frames on every heartbeat and may alternate between active agents,
// so track state per source:
//   - non-3 -> 3 edge announces immediately
//   - while staying in status 3, a changed non-empty tool name re-announces
//     (usually a new approval request), with a 3 s guard
//   - a 30 s reminder repeats while the same approval stays pending
// Leaving AGENT mode / disconnecting resets the tracking so a reconnect
// re-announces a still-pending approval.
#ifndef BUDDY_VOICE_REMINDER_MS
#define BUDDY_VOICE_REMINDER_MS 30000UL
#endif
static uint8_t voiceLastStatus[NUM_SOURCE_IDS];
static uint32_t voiceLastToolHash[NUM_SOURCE_IDS];
static unsigned long voiceLastAnnounceMs[NUM_SOURCE_IDS];
static bool voiceTrackingActive = false;

static uint32_t hashToolName(const char* s) {
  uint32_t h = 2166136261u;
  while (*s) {
    h ^= (uint8_t)*s++;
    h *= 16777619u;
  }
  return h;
}

void buddyCheckApprovalVoice() {
  if (appMode != MODE_AGENT || !bleConnected) {
    if (voiceTrackingActive) {
      voiceTrackingActive = false;
    }
    return;
  }
  if (!voiceTrackingActive) {
    memset(voiceLastStatus, 0xFF, sizeof(voiceLastStatus));
    memset(voiceLastToolHash, 0, sizeof(voiceLastToolHash));
    memset(voiceLastAnnounceMs, 0, sizeof(voiceLastAnnounceMs));
    voiceTrackingActive = true;
  }

  uint8_t src, sts;
  char tool[18];
  portENTER_CRITICAL(&bleMux);
  src = bleSourceId;
  sts = bleStatusId;
  memcpy(tool, bleToolName, sizeof(tool));
  portEXIT_CRITICAL(&bleMux);
  tool[sizeof(tool) - 1] = '\0';
  if (src >= NUM_SOURCE_IDS) src = 0;

  unsigned long now = millis();
  uint8_t prev = voiceLastStatus[src];
  uint32_t toolHash = hashToolName(tool);
  uint32_t prevToolHash = voiceLastToolHash[src];
  voiceLastStatus[src] = sts;
  voiceLastToolHash[src] = toolHash;

  bool announce = false;
  if (sts == 3) {
    if (prev != 3) {
      announce = true;
    } else if (tool[0] != '\0' && toolHash != prevToolHash &&
               (now - voiceLastAnnounceMs[src]) > 3000UL) {
      announce = true;
    } else if ((now - voiceLastAnnounceMs[src]) >= BUDDY_VOICE_REMINDER_MS) {
      announce = true;
    }
  }
  if (announce) {
    voiceLastAnnounceMs[src] = now;
    buddyVoiceAnnounce(src);
  }
}
#endif

// --- Mode ---
uint8_t currentMascotIdx = 0;
Scene currentScene = SCENE_SLEEP;
#ifndef AUTO_CYCLE_MS
#define AUTO_CYCLE_MS 8000UL
#endif
#define BLE_TIMEOUT_MS 60000UL
unsigned long lastSceneChange = 0;
unsigned long lastInteraction = 0;
unsigned long lastFrameTime = 0;
uint8_t currentBrightness = BUDDY_ACTIVE_BRIGHT;

// --- Logging ---
#define LOG_INTERVAL_MS 2000UL
unsigned long lastLogTime = 0;
unsigned long frameCount = 0;
unsigned long loopCount = 0;
unsigned long lastFpsCalcTime = 0;
float currentFps = 0;

static const char* sceneStr(Scene s) {
  switch (s) {
    case SCENE_SLEEP:    return "SLEEP";
    case SCENE_WORK:     return "WORK";
    case SCENE_ALERT:    return "ALERT";
    case SCENE_QUESTION: return "QUESTION";
    default:             return "?";
  }
}

static const char* appModeStr(AppMode m) {
  switch (m) {
    case MODE_ONBOARD:       return "ONBOARD";
    case MODE_DEMO:          return "DEMO";
    case MODE_AGENT:         return "AGENT";
    case MODE_PAIR_CONFIRM:  return "PAIR_CONFIRM";
    default:                 return "?";
  }
}

static const char* statusStr(uint8_t s) {
  switch (s) {
    case 0: return "idle";
    case 1: return "processing";
    case 2: return "running";
    case 3: return "waitApproval";
    case 4: return "waitQuestion";
    default: return "unknown";
  }
}

uint8_t clampBuddyBrightness(uint8_t percent) {
  if (percent < BUDDY_BRIGHTNESS_MIN_PERCENT) return BUDDY_BRIGHTNESS_MIN_PERCENT;
  if (percent > BUDDY_BRIGHTNESS_MAX_PERCENT) return BUDDY_BRIGHTNESS_MAX_PERCENT;
  return percent;
}

uint8_t clampBuddyOrientation(uint8_t orientation) {
  return orientation == BUDDY_SCREEN_DOWN ? BUDDY_SCREEN_DOWN : BUDDY_SCREEN_UP;
}

uint8_t tftRotationForBuddyOrientation(uint8_t orientation) {
  uint8_t base = (uint8_t)((LCD_ROT + (buddyGravityRotation & 0x03)) & 0x03);
  uint8_t flip = (orientation == BUDDY_SCREEN_DOWN) ? 2 : 0;
  return (uint8_t)((base + flip) & 0x03);
}

const char* buddyOrientationStr(uint8_t orientation) {
  return orientation == BUDDY_SCREEN_DOWN ? "down" : "up";
}

void applyBuddyScreenOrientation(uint8_t orientation) {
  uint8_t clamped = clampBuddyOrientation(orientation);
  uint8_t rotation = tftRotationForBuddyOrientation(clamped);
#if defined(BUDDY_HD_UI)
  // Rotation invalidates the cached header/panel bitmaps and logical
  // coordinates; force a full clear + complete dashboard repaint next frame.
  hdBuddyForceFullRedraw = true;
#endif
  buddyDisplaySetRotation(rotation);
  if (gfx) gfx->fillScreen(0x0000);
  Serial.printf("[LCD]  Screen orientation applied: %s (rotation=%d)\n",
    buddyOrientationStr(clamped), rotation);
}

uint8_t scaledBrightness(uint8_t base) {
  uint8_t percent = buddyBrightnessPercent;
  uint16_t scaled = (uint16_t)base * percent / BUDDY_BRIGHTNESS_DEFAULT_PERCENT;
  if (scaled > 255) return 255;
  if (scaled < 1) return 1;
  return (uint8_t)scaled;
}

uint8_t activeBrightness() {
  return scaledBrightness(BUDDY_ACTIVE_BRIGHT);
}

uint8_t sleepBrightness() {
  return scaledBrightness(BUDDY_SLEEP_BRIGHT);
}

uint8_t idleBrightness() {
  return scaledBrightness(BUDDY_IDLE_BRIGHT);
}

void drawShadowedText(const char* text, int x, int y, uint8_t textSize, uint16_t color) {
  gfx->setTextSize(textSize);
  // Black drop shadow keeps the header readable when an animated mascot
  // jumps behind it on the larger AMOLED panel.  The HD font is thicker,
  // so it gets a 2px offset; the C6 keeps its original 1px shadow.
  // On AMOLED only the header area (y < 120) can overlap a jumping mascot,
  // so the lower info labels skip the second text pass.
#if defined(BUDDY_HD_UI)
  if (y < 120) {
    gfx->setTextColor(0x0000);
    gfx->setCursor(x + 2, y + 2);
    gfx->print(text);
  }
#else
  gfx->setTextColor(0x0000);
  gfx->setCursor(x + 1, y + 1);
  gfx->print(text);
#endif
  gfx->setTextColor(color);
  gfx->setCursor(x, y);
  gfx->print(text);
}

void drawCenteredText(const char* text, int y, uint8_t textSize, uint16_t color) {
  int16_t tw = buddyTextWidth(text, textSize);
  drawShadowedText(text, (LCD_W - tw) / 2, y, textSize, color);
}

void drawCodeIslandQR(int x, int y, uint8_t scale) {
  int qrPixels = CODEISLAND_QR_SIZE * scale;
  int border = (scale > 4) ? scale : 4;
#if defined(BUDDY_HD_UI)
  // Keep the quiet zone crisp and square so the QR code scans reliably.
  gfx->fillRectHard(x - border, y - border, qrPixels + 2 * border, qrPixels + 2 * border, RGB565(245, 245, 245));
#else
  gfx->fillRect(x - border, y - border, qrPixels + 2 * border, qrPixels + 2 * border, RGB565(245, 245, 245));
#endif
  for (int row = 0; row < CODEISLAND_QR_SIZE; row++) {
    for (int col = 0; col < CODEISLAND_QR_SIZE; col++) {
      char bit = (char)pgm_read_byte(&CODEISLAND_QR[row][col]);
      if (bit == '1') {
        gfx->fillRect(x + col * scale, y + row * scale, scale, scale, RGB565(10, 10, 14));
      }
    }
  }
}

// --- Button state ---
bool   btnStable   = HIGH;
bool   btnLastRead = HIGH;
unsigned long btnLastChange  = 0;
unsigned long btnPressStart  = 0;
bool   btnPressed  = false;
bool   btnLongFired = false;

int pollButton(unsigned long now) {
  bool raw = digitalRead(BTN_PIN);
  if (raw != btnLastRead) {
    btnLastRead = raw;
    btnLastChange = now;
    Serial.printf("[BTN]  raw %s\n", raw == HIGH ? "HIGH (release)" : "LOW (press)");
  }
  if ((now - btnLastChange) < DEBOUNCE_MS) return 0;
  if (btnStable == btnLastRead) {
    if (btnPressed && !btnLongFired && (now - btnPressStart) >= LONG_PRESS_MS) {
      btnLongFired = true;
      return 2;
    }
    return 0;
  }
  btnStable = btnLastRead;
  if (btnStable == LOW) { btnPressed = true; btnLongFired = false; btnPressStart = now; return 0; }
  btnPressed = false;
  return btnLongFired ? 0 : 1;
}

static void rememberBleConnection(uint16_t connId) {
  portENTER_CRITICAL(&bleMux);
  bleConnId = connId;
  bleConnIdValid = true;
  portEXIT_CRITICAL(&bleMux);
}

static void clearBleConnection() {
  portENTER_CRITICAL(&bleMux);
  bleConnIdValid = false;
  portEXIT_CRITICAL(&bleMux);
}

static bool currentBleConnectionId(uint16_t* outConnId) {
  portENTER_CRITICAL(&bleMux);
  bool valid = bleConnIdValid;
  uint16_t connId = bleConnId;
  portEXIT_CRITICAL(&bleMux);
  if (!valid) return false;
  *outConnId = connId;
  return true;
}

static void disconnectCurrentClient(const char* reason) {
  uint16_t connId = 0;
  if (!currentBleConnectionId(&connId)) {
    Serial.printf("[BLE]  Cannot disconnect client (%s): no active connId\n", reason);
    return;
  }
  BLEServer* server = BLEDevice::getServer();
  if (!server) {
    Serial.printf("[BLE]  Cannot disconnect client (%s): server unavailable\n", reason);
    return;
  }
  server->disconnect(connId);
  Serial.printf("[BLE]  Disconnecting client (%s, connId=%u)\n", reason, connId);
}

static void resetExtendedBleInfo();

// --- BLE Callbacks ---
class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* pServer) override {
    rememberBleConnection(pServer->getConnId());
    bleConnected = true;
    pairAuthenticated = false;
    resetExtendedBleInfo();
    Serial.println("[BLE] Connected, waiting for pair handshake...");
  }
  void onDisconnect(BLEServer* pServer) override {
    bleConnected = false;
    clearBleConnection();
    pairAuthenticated = false;
    if (appMode == MODE_PAIR_CONFIRM) {
      appMode = MODE_ONBOARD;
      Serial.println("[BLE] Disconnected during pairing, back to ONBOARD");
    }
    Serial.println("[BLE] Disconnected, re-advertising...");
    BLEDevice::startAdvertising();
  }
#if defined(CONFIG_BLUEDROID_ENABLED)
  void onConnect(BLEServer* pServer, esp_ble_gatts_cb_param_t* param) override {
    rememberBleConnection(param->connect.conn_id);
  }
  void onDisconnect(BLEServer* pServer, esp_ble_gatts_cb_param_t* param) override {
    clearBleConnection();
  }
#endif
};

// --- Pairing helpers (called from BLE callback context) ---
static void sendPairNotify(uint8_t marker) {
  if (pNotifyChar) {
    pNotifyChar->setValue(&marker, 1);
    pNotifyChar->notify();
  }
}

// Tell the Mac which extended frames this firmware understands.  Sent before
// the pair-accepted notify: old Mac apps ignore the unknown notify opcode,
// while new ones set the capability flag before their first flush.
// Only the HD dashboard consumes rich text / quota frames; C6 boards do not
// advertise the capability so the Mac keeps sending just the legacy frames.
#if defined(BUDDY_HD_UI)
#define BUDDY_CAPABILITY_FLAGS CAPABILITY_RICH_INFO
#else
#define BUDDY_CAPABILITY_FLAGS 0
#endif
static void sendCapabilityNotify() {
  if (!pNotifyChar || BUDDY_CAPABILITY_FLAGS == 0) return;
  uint8_t payload[2] = { CAPABILITY_NOTIFY_MARKER, (uint8_t)BUDDY_CAPABILITY_FLAGS };
  pNotifyChar->setValue(payload, sizeof(payload));
  pNotifyChar->notify();
}

static void resetExtendedBleInfo() {
  portENTER_CRITICAL(&bleMux);
  bleModelName[0] = '\0';
  bleWorkspaceName[0] = '\0';
  bleToolName[0] = '\0';
  bleModelFull[0] = '\0';
  bleWorkspaceFull[0] = '\0';
  bleActivityDetail[0] = '\0';
  memset(bleRichTextNext, 0, sizeof(bleRichTextNext));
  memset(bleQuota, 0, sizeof(bleQuota));
  toolHistCount = 0;
  bleSessionInfoSuppressed = false;
  bleAllowedAgentSeen = false;
#if defined(BUDDY_HD_UI)
  memset(agentSlots, 0, sizeof(agentSlots));
  hdCarouselPinned = 0xFF;
  hdCarouselSource = firstEnabledSource();
#endif
  portEXIT_CRITICAL(&bleMux);
}

static void savePairedHost(const uint8_t* hostId) {
  memcpy(pairedHostId, hostId, HOST_ID_LENGTH);
  isPaired = true;
  prefs.putBytes("ph", pairedHostId, HOST_ID_LENGTH);
  prefs.putBool("ps", true);
  Serial.printf("[PAIR] Saved paired host: %02X%02X%02X%02X%02X%02X\n",
    pairedHostId[0], pairedHostId[1], pairedHostId[2],
    pairedHostId[3], pairedHostId[4], pairedHostId[5]);
}

static void clearPairedHost() {
  memset(pairedHostId, 0, HOST_ID_LENGTH);
  isPaired = false;
  prefs.remove("ph");
  prefs.putBool("ps", false);
  Serial.println("[PAIR] Cleared paired host");
}

static bool hostIdMatches(const uint8_t* a, const uint8_t* b) {
  return memcmp(a, b, HOST_ID_LENGTH) == 0;
}

class CharCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) override {
    uint8_t* data = pChar->getData();
    size_t len = pChar->getLength();
    // Message preview segments arrive many times per second; logging each one
    // over USB CDC slows the main loop noticeably, so skip them here.
    if (!(len >= 4 && data[0] == 0xFB)) {
      Serial.printf("[BLE] Write received, len=%d, raw hex:", len);
      for (size_t i = 0; i < len && i < 24; i++) Serial.printf(" %02X", data[i]);
      Serial.println();
    }

    // --- Pair Request (0xE0) — always processed regardless of auth state ---
    if (len >= 1 + HOST_ID_LENGTH && data[0] == PAIR_REQUEST_MARKER) {
      uint8_t incomingId[HOST_ID_LENGTH];
      memcpy(incomingId, data + 1, HOST_ID_LENGTH);
      Serial.printf("[PAIR] Request from host: %02X%02X%02X%02X%02X%02X\n",
        incomingId[0], incomingId[1], incomingId[2],
        incomingId[3], incomingId[4], incomingId[5]);

      portENTER_CRITICAL(&bleMux);
      bool localIsPaired = isPaired;
      bool hostMatch = localIsPaired && hostIdMatches(pairedHostId, incomingId);
      bool alreadyConfirming = (appMode == MODE_PAIR_CONFIRM);
      portEXIT_CRITICAL(&bleMux);

      if (hostMatch) {
        portENTER_CRITICAL(&bleMux);
        pairAuthenticated = true;
        hasEverConnected = true;
        appMode = MODE_AGENT;
        lastBleData = millis();
        portEXIT_CRITICAL(&bleMux);
        sendCapabilityNotify();
        sendPairNotify(PAIR_ACCEPTED_MARKER);
        Serial.println("[PAIR] Accepted (known host)");
      } else if (!localIsPaired && !alreadyConfirming) {
        portENTER_CRITICAL(&bleMux);
        memcpy(pendingHostId, incomingId, HOST_ID_LENGTH);
        pairRequestTime = millis();
        appMode = MODE_PAIR_CONFIRM;
        portEXIT_CRITICAL(&bleMux);
        sendPairNotify(PAIR_PENDING_MARKER);
        Serial.println("[PAIR] Pending — waiting for button confirmation");
      } else if (!localIsPaired && alreadyConfirming) {
        sendPairNotify(PAIR_REJECTED_MARKER);
        pairRejectPending = true;
        pairRejectTime = millis();
        Serial.println("[PAIR] Rejected (already confirming another host)");
      } else {
        sendPairNotify(PAIR_REJECTED_MARKER);
        pairRejectPending = true;
        pairRejectTime = millis();
        Serial.println("[PAIR] Rejected (already paired to different host)");
      }
      return;
    }

    // --- Unpair (0xE1) — always processed regardless of auth state ---
    if (len >= 1 + HOST_ID_LENGTH && data[0] == UNPAIR_MARKER) {
      uint8_t incomingId[HOST_ID_LENGTH];
      memcpy(incomingId, data + 1, HOST_ID_LENGTH);
      Serial.printf("[PAIR] Unpair from host: %02X%02X%02X%02X%02X%02X\n",
        incomingId[0], incomingId[1], incomingId[2],
        incomingId[3], incomingId[4], incomingId[5]);

      portENTER_CRITICAL(&bleMux);
      bool shouldUnpair = isPaired && hostIdMatches(pairedHostId, incomingId);
      portEXIT_CRITICAL(&bleMux);

      if (shouldUnpair) {
        clearPairedHost();
        portENTER_CRITICAL(&bleMux);
        pairAuthenticated = false;
        appMode = MODE_ONBOARD;
        portEXIT_CRITICAL(&bleMux);
        Serial.println("[PAIR] Unpaired successfully");
      } else {
        Serial.println("[PAIR] Unpair ignored (host mismatch or not paired)");
      }
      return;
    }

    // --- All other frames require successful pairing ---
    if (!pairAuthenticated) {
      Serial.println("[BLE] WARN: data frame rejected (not paired/authenticated)");
      return;
    }

    if (len == 2 && data[0] == BUDDY_BRIGHTNESS_FRAME) {
      uint8_t percent = clampBuddyBrightness(data[1]);
      portENTER_CRITICAL(&bleMux);
      buddyBrightnessPercent = percent;
      nvsDirty = true;
      portEXIT_CRITICAL(&bleMux);
      lastInteraction = millis();
      Serial.printf("[BLE] Brightness config: %d%%\n", percent);
      return;
    }

    if (len == 2 && data[0] == BUDDY_ORIENTATION_FRAME) {
      uint8_t orientation = clampBuddyOrientation(data[1]);
      portENTER_CRITICAL(&bleMux);
      if (buddyScreenOrientation != orientation) {
        buddyScreenOrientation = orientation;
        buddyOrientationDirty = true;
        nvsDirty = true;
      }
      portEXIT_CRITICAL(&bleMux);
      lastInteraction = millis();
      Serial.printf("[BLE] Screen orientation config: %s\n", buddyOrientationStr(orientation));
      return;
    }

    // While the currently pushed agent is disabled on-device, ignore all
    // per-session metadata frames so its model/workspace/activity/stats do
    // not leak onto the screen. Global frames (brightness, orientation,
    // time hint, quota) still pass through.
    bool sessionSuppressed = bleSessionInfoSuppressed;

    // Workspace frame (0xFC)
    if (len >= 2 && data[0] == 0xFC) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t wsLen = data[1];
      if (wsLen > 18) wsLen = 18;
      portENTER_CRITICAL(&bleMux);
      memset(bleWorkspaceName, 0, sizeof(bleWorkspaceName));
      bleWorkspaceFull[0] = '\0';
      if (wsLen > 0 && len >= 2u + wsLen) {
        memcpy(bleWorkspaceName, data + 2, wsLen);
      }
      bleWorkspaceName[wsLen] = '\0';
      lastBleData = millis();
      portEXIT_CRITICAL(&bleMux);
      infoDirty = true;
      Serial.printf("[BLE] Workspace: \"%s\"\n", bleWorkspaceName);
      return;
    }

    // Model info frame (0xF9)
    if (len >= 2 && data[0] == 0xF9) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t mLen = data[1];
      if (mLen > 18) mLen = 18;
      portENTER_CRITICAL(&bleMux);
      memset(bleModelName, 0, sizeof(bleModelName));
      bleModelFull[0] = '\0';
      if (mLen > 0 && len >= 2u + mLen) memcpy(bleModelName, data + 2, mLen);
      headerDirty = true;
      lastBleData = millis();
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Model: \"%s\"\n", bleModelName);
      return;
    }

    // Session stats frame (0xFA)
    if (len >= 6 && data[0] == 0xFA) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t loggedActiveSessions;
      uint8_t loggedTotalSessions;
      uint16_t loggedToolCount;
      uint8_t loggedDuration;
      portENTER_CRITICAL(&bleMux);
      bleActiveSessionCount = data[1];
      bleTotalSessionCount = data[2];
      uint16_t newToolCount = ((uint16_t)data[3] << 8) | data[4];
      if (!heatmapStatsBaselineReady || bleCurrentHour == 255 || newToolCount < bleToolCallCount) {
        heatmapStatsBaselineReady = true;
      } else if (newToolCount > bleToolCallCount) {
        uint16_t delta = newToolCount - bleToolCallCount;
        uint16_t newVal = heatmap[heatmapSlot] + delta;
        heatmap[heatmapSlot] = (newVal > 255) ? 255 : (uint8_t)newVal;
      }
      bleToolCallCount = newToolCount;
      bleSessionDurationMin = data[5];
      lastBleData = millis();
      loggedActiveSessions = bleActiveSessionCount;
      loggedTotalSessions = bleTotalSessionCount;
      loggedToolCount = bleToolCallCount;
      loggedDuration = bleSessionDurationMin;
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Stats: sessions=%d/%d tools=%d duration=%dm\n",
        loggedActiveSessions, loggedTotalSessions, loggedToolCount, loggedDuration);
      return;
    }

    // Subagent count frame (0xF8)
    if (len >= 2 && data[0] == 0xF8) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      portENTER_CRITICAL(&bleMux);
      bleSubagentCount = data[1];
      lastBleData = millis();
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Subagents: %d\n", bleSubagentCount);
      return;
    }

    // Event frame (0xF7) — transient animations
    if (len >= 2 && data[0] == 0xF7) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t eventId = data[1];
      portENTER_CRITICAL(&bleMux);
      lastBleData = millis();
      if (eventId == 1) { pendingAnim = ANIM_CELEBRATE; animStartTime = millis(); }
      else if (eventId == 2) { pendingAnim = ANIM_FRUSTRATED; animStartTime = millis(); }
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Event: %d\n", eventId);
      return;
    }

    // Time hint frame (0xF6)
    if (len >= 2 && data[0] == 0xF6) {
      uint8_t newHour = data[1];
      uint8_t loggedHour;
      portENTER_CRITICAL(&bleMux);
      if (bleCurrentHour != 255 && newHour != bleCurrentHour) {
        heatmapSlot = newHour % 24;
        heatmap[heatmapSlot] = 0;
      } else if (bleCurrentHour == 255) {
        heatmapSlot = newHour % 24;
      }
      bleCurrentHour = newHour;
      lastBleData = millis();
      loggedHour = bleCurrentHour;
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Hour: %d\n", loggedHour);
      return;
    }

#ifdef BUDDY_OTA_ENABLED
    // OTA SSID frame (0xF4)
    if (len >= 2 && data[0] == 0xF4) {
      uint8_t ssidLen = data[1];
      if (ssidLen > 31) ssidLen = 31;
      memset(otaSsid, 0, sizeof(otaSsid));
      if (ssidLen > 0 && len >= 2u + ssidLen) {
        memcpy(otaSsid, data + 2, ssidLen);
      }
      lastBleData = millis();
      #ifdef DEBUG
      Serial.printf("[BLE] OTA SSID: \"%s\"\n", otaSsid);
      #else
      Serial.println("[BLE] OTA SSID received");
      #endif
      return;
    }

    // OTA Password frame (0xF3)
    if (len >= 3 && data[0] == 0xF3) {
      uint8_t chunkIdx = data[1];
      uint8_t chunkLen = data[2];
      if (chunkLen > 17) chunkLen = 17;
      if (chunkIdx == 0) memset(otaPassword, 0, sizeof(otaPassword));
      size_t curLen = strlen(otaPassword);
      if (curLen + chunkLen < sizeof(otaPassword) - 1 && len >= 3u + chunkLen) {
        memcpy(otaPassword + curLen, data + 3, chunkLen);
        otaPassword[curLen + chunkLen] = '\0';
      }
      lastBleData = millis();
      #ifdef DEBUG
      Serial.printf("[BLE] OTA password chunk %d (%d bytes, total=%zu)\n", chunkIdx, chunkLen, strlen(otaPassword));
      #endif
      if (otaSsid[0] != '\0' && otaPassword[0] != '\0' && !otaEnabled) {
        otaPending = true;
      }
      return;
    }
#endif

    // Message preview frame (0xFB)
    if (len >= 4 && data[0] == 0xFB) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t msgIdx = data[1];
      uint8_t msgTotal = data[2];
      portENTER_CRITICAL(&bleMux);
      lastBleData = millis();
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] MsgPreview: idx=%d/%d\n", msgIdx, msgTotal);
      return;
    }

    // Tool history frame (0xF5)
    if (len >= 3 && data[0] == 0xF5) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t entryIdx = data[1];
      uint8_t flagsByte = data[2];
      bool success = (flagsByte & 0x80) != 0;
      uint8_t nameLen = flagsByte & 0x7F;
      if (nameLen > 11) nameLen = 11;
      portENTER_CRITICAL(&bleMux);
      if (entryIdx == 0) toolHistCount = 0;
      if (entryIdx == 0 && nameLen == 0) {
        lastBleData = millis();
        portEXIT_CRITICAL(&bleMux);
        Serial.println("[BLE] Tool history cleared");
        return;
      }
      if (toolHistCount < MAX_TOOL_HISTORY) {
        ToolHistEntry& entry = toolHistory[toolHistCount];
        memset(entry.name, 0, sizeof(entry.name));
        if (nameLen > 0 && len >= 3u + nameLen) {
          memcpy(entry.name, data + 3, nameLen);
        }
        entry.success = success;
        toolHistCount++;
      }
      lastBleData = millis();
      portEXIT_CRITICAL(&bleMux);
      return;
    }

    // Rich text frame (0xEE): segmented model / activity / workspace text
    if (len >= 4 && data[0] == RICH_TEXT_FRAME_MARKER) {
      if (sessionSuppressed) { lastBleData = millis(); return; }
      uint8_t field = data[1];
      uint8_t segIdx = data[2];
      uint8_t segLen = data[3];
      if (segLen > RICH_MAX_SEGMENT_BYTES) segLen = RICH_MAX_SEGMENT_BYTES;
      if (field <= RICH_FIELD_WORKSPACE && len >= 4u + segLen) {
        char* buf = bleModelFull;
        size_t cap = sizeof(bleModelFull);
        if (field == RICH_FIELD_ACTIVITY) {
          buf = bleActivityDetail;
          cap = sizeof(bleActivityDetail);
        } else if (field == RICH_FIELD_WORKSPACE) {
          buf = bleWorkspaceFull;
          cap = sizeof(bleWorkspaceFull);
        }
        portENTER_CRITICAL(&bleMux);
        if (segIdx == 0) {
          memset(buf, 0, cap);
          bleRichTextNext[field] = 0;
        }
        if (segIdx == bleRichTextNext[field]) {
          size_t cur = strlen(buf);
          size_t n = segLen;
          if (cur + n >= cap) n = (cap - 1 > cur) ? (cap - 1 - cur) : 0;
          if (n > 0) {
            memcpy(buf + cur, data + 4, n);
            buf[cur + n] = '\0';
          }
          bleRichTextNext[field] = (uint8_t)(segIdx + 1);
        }
        lastBleData = millis();
        portEXIT_CRITICAL(&bleMux);
        if (field == RICH_FIELD_MODEL) headerDirty = true;
        else infoDirty = true;
      }
      return;
    }

    // Subscription quota frame (0xED)
    if (len >= 4 && data[0] == QUOTA_FRAME_MARKER) {
      uint8_t provider = data[1];
      uint8_t count = data[2];
      if (provider < BUDDY_QUOTA_PROVIDERS && count <= BUDDY_QUOTA_MAX_WINDOWS) {
        size_t labelPos = 3u + count * 3u;
        if (len >= labelPos + 1u) {
          uint8_t labelLen = data[labelPos];
          if (labelLen > 7) labelLen = 7;
          if (len >= labelPos + 1u + labelLen) {
            QuotaProviderState local = {};
            local.windowCount = count;
            for (uint8_t i = 0; i < count; i++) {
              local.windows[i].percent = data[3 + i * 3];
              local.windows[i].resetMinutes =
                  ((uint16_t)data[4 + i * 3] << 8) | data[5 + i * 3];
            }
            memcpy(local.label, data + labelPos + 1, labelLen);
            local.label[labelLen] = '\0';
            portENTER_CRITICAL(&bleMux);
            bleQuota[provider] = local;
            lastBleData = millis();
            portEXIT_CRITICAL(&bleMux);
            infoDirty = true;
            Serial.printf("[BLE] Quota: provider=%u windows=%u label=\"%s\"\n",
                          provider, count, local.label);
            // Quota frames are the last frames of a new-Mac flush: commit the
            // complete session snapshot to its per-Agent slot atomically.
#if defined(BUDDY_HD_UI)
            syncCurrentAgentSlot(millis());
#endif
          }
        }
      }
      return;
    }

    if (len < 3) {
      Serial.println("[BLE] WARN: payload too short (<3), ignored");
      return;
    }

    // Save the previous session's completed snapshot before this new frame
    // burst overwrites the live globals (also covers a dropped quota frame).
#if defined(BUDDY_HD_UI)
    syncCurrentAgentSlot(millis());
#endif

    // Device-side agent filter: silently drop frames from disabled agents.
    if (!isAgentEnabledById(data[0])) {
      portENTER_CRITICAL(&bleMux);
      bleSessionInfoSuppressed = true;
      lastBleData = millis();
      appMode = MODE_AGENT;
      if (!bleAllowedAgentSeen) {
        uint8_t fallback = firstEnabledMascot();
        bleSourceId = fallback;
        bleStatusId = 0;
        memset(bleToolName, 0, sizeof(bleToolName));
        bleModelName[0] = '\0';
        bleModelFull[0] = '\0';
        bleWorkspaceName[0] = '\0';
        bleWorkspaceFull[0] = '\0';
        bleActivityDetail[0] = '\0';
        toolHistCount = 0;
      }
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[BLE] Blocked disabled agent source=%u (%s)\n",
                    data[0], nameForSource(data[0]));
      return;
    }

    portENTER_CRITICAL(&bleMux);
    bleSessionInfoSuppressed = false;
    bleAllowedAgentSeen = true;
    if (bleSourceId != data[0]) {
      // New source: drop the previous session's info immediately so frames
      // queued behind previews can never attach an old model/workspace/
      // activity to the new Agent (also clears the per-source slot).
      headerDirty = true;
      bleModelName[0] = '\0';
      bleModelFull[0] = '\0';
      bleWorkspaceName[0] = '\0';
      bleWorkspaceFull[0] = '\0';
      bleActivityDetail[0] = '\0';
      memset(bleRichTextNext, 0, sizeof(bleRichTextNext));
      toolHistCount = 0;
      bleSubagentCount = 0;
      bleSessionDurationMin = 0;
#if defined(BUDDY_HD_UI)
      if (data[0] < NUM_SOURCE_IDS) {
        memset(&agentSlots[data[0]], 0, sizeof(agentSlots[data[0]]));
      }
#endif
    }
    if (bleStatusId != data[1]) infoDirty = true;
    bleSourceId = data[0];
    bleStatusId = data[1];
    uint8_t toolLen = data[2];
    if (toolLen > 17) toolLen = 17;
    memset(bleToolName, 0, sizeof(bleToolName));
    if (toolLen > 0 && len >= 3u + toolLen) {
      memcpy(bleToolName, data + 3, toolLen);
    }
    bleToolName[toolLen] = '\0';
    lastBleData = millis();
    appMode = MODE_AGENT;
    unsigned long now_write = millis();
#if defined(BUDDY_HD_UI)
    if (data[1] == 3 || data[1] == 4) {
      // Waiting approval/question: jump the carousel to this Agent immediately.
      hdCarouselPinned = data[0];
      hdCarouselSource = data[0];
      hdCarouselLastAdvance = now_write;
    } else if (hdCarouselPinned == data[0]) {
      hdCarouselPinned = 0xFF;
      hdCarouselLastAdvance = now_write;
    }
#endif
    if (lastBleWriteTime > 0) {
      bleWriteInterval = now_write - lastBleWriteTime;
    }
    lastBleWriteTime = now_write;
    portEXIT_CRITICAL(&bleMux);

    const char* srcName = nameForSource(bleSourceId);
    Serial.printf("[BLE] Parsed: source=%d(%s) status=%d(%s) tool=\"%s\"\n",
      bleSourceId, srcName, bleStatusId, statusStr(bleStatusId), bleToolName);
  }
};

// --- Map BLE status to scene ---
Scene statusToScene(uint8_t status) {
  switch (status) {
    case 0: return SCENE_SLEEP;       // idle
    case 1: return SCENE_WORK;        // processing
    case 2: return SCENE_WORK;        // running
    case 3: return SCENE_ALERT;       // waitingApproval
    case 4: return SCENE_QUESTION;    // waitingQuestion
    default: return SCENE_SLEEP;
  }
}

// --- Draw tool name label ---
void drawToolLabel(int baseY = BUDDY_TOOL_Y) {
  char localTool[18];
  uint8_t localStatus;
  portENTER_CRITICAL(&bleMux);
  memcpy(localTool, bleToolName, sizeof(localTool));
  localStatus = bleStatusId;
  portEXIT_CRITICAL(&bleMux);
  if (localTool[0] == '\0') return;
  if (localStatus < 1 || localStatus > 4) return;

  ToolIcon icon = classifyTool(localTool);
  const int16_t charH = buddyTextHeight(BUDDY_TOOL_TEXT_SIZE);
  const int16_t iconW = 8 * BUDDY_ICON_SCALE;
  const int16_t iconGap = (icon != ICON_NONE) ? 4 * BUDDY_ICON_SCALE : 0;
  int16_t tw = buddyTextWidth(localTool, BUDDY_TOOL_TEXT_SIZE);
  int16_t totalW = tw + (icon != ICON_NONE ? iconW + iconGap : 0);
  int16_t startX = (LCD_W - totalW) / 2;

  if (icon != ICON_NONE) {
#if defined(BUDDY_HD_UI)
    // Align the icon with the visual centre of the cap height.
    int16_t textCenterY = baseY + buddyTextAscent(BUDDY_TOOL_TEXT_SIZE) -
                          buddyTextCapHeight(BUDDY_TOOL_TEXT_SIZE) / 2;
    (void)charH;
    drawToolIcon(icon, startX, textCenterY - iconW / 2, RGB565(80, 180, 220));
#else
    drawToolIcon(icon, startX, baseY + (charH - iconW) / 2, RGB565(80, 180, 220));
#endif
    startX += iconW + iconGap;
  }

  gfx->setTextColor(BUDDY_TOOL_TEXT_COLOR);
  gfx->setTextSize(BUDDY_TOOL_TEXT_SIZE);
  gfx->setCursor(startX, baseY);
  gfx->print(localTool);
}

// --- Draw mascot name label (header area) ---
void drawMascotName(const char* name) {
  if (name == nullptr) return;

  char localModel[20];
  portENTER_CRITICAL(&bleMux);
  memcpy(localModel, bleModelName, sizeof(localModel));
  portEXIT_CRITICAL(&bleMux);

  if (localModel[0] != '\0') {
    char headerBuf[40];
    snprintf(headerBuf, sizeof(headerBuf), "%s | %s", name, localModel);
    int16_t tw = buddyTextWidth(headerBuf, BUDDY_NAME_SIZE);
    drawShadowedText(headerBuf, (LCD_W - tw) / 2, BUDDY_NAME_Y, BUDDY_NAME_SIZE,
                     RGB565(160, 160, 170));
  } else {
    int16_t tw = buddyTextWidth(name, BUDDY_NAME_PLAIN_SIZE);
    drawShadowedText(name, (LCD_W - tw) / 2, BUDDY_NAME_PLAIN_Y, BUDDY_NAME_PLAIN_SIZE,
                     RGB565(160, 160, 170));
  }
}

// --- Draw workspace label ---
void drawWorkspaceLabel(int baseY = BUDDY_WORKSPACE_Y) {
  char localWs[20];
  portENTER_CRITICAL(&bleMux);
  memcpy(localWs, bleWorkspaceName, sizeof(localWs));
  portEXIT_CRITICAL(&bleMux);
  if (localWs[0] == '\0') return;
  int16_t tw = buddyTextWidth(localWs, BUDDY_WORKSPACE_SIZE);
  drawShadowedText(localWs, (LCD_W - tw) / 2, baseY, BUDDY_WORKSPACE_SIZE, BUDDY_WORKSPACE_COLOR);
}

// --- Draw action hints for Alert/Question scenes ---
void drawAlertActionHints(uint8_t status) {
  uint8_t localSource;
  portENTER_CRITICAL(&bleMux);
  localSource = bleSourceId;
  portEXIT_CRITICAL(&bleMux);

  // Antigravity reports approvals as display-only notifications: CodeIsland
  // mirrors them but has no PermissionRequest in its queue to answer, so the
  // Buddy cannot approve/deny.  Point the user at the Antigravity window.
  if (status == 3 && localSource == 12) {
    char buf[24];
    snprintf(buf, sizeof(buf), "Press %s", BUDDY_BUTTON_NAME);
    drawCenteredText(buf, BUDDY_ALERT_HINT_Y1, BUDDY_ALERT_HINT_SIZE, RGB565(255, 190, 60));
    drawCenteredText("Open AntiGravity", BUDDY_ALERT_HINT_Y2, BUDDY_ALERT_HINT_SIZE, RGB565(255, 190, 60));
    return;
  }

  if (status == 3) {
    drawCenteredText("Press: Allow", BUDDY_ALERT_HINT_Y1, BUDDY_ALERT_HINT_SIZE, RGB565(50, 200, 50));
    drawCenteredText("Hold:  Deny",  BUDDY_ALERT_HINT_Y2, BUDDY_ALERT_HINT_SIZE, RGB565(200, 60, 60));
  } else if (status == 4) {
    drawCenteredText("Press: Open", BUDDY_ALERT_HINT_Y1, BUDDY_ALERT_HINT_SIZE, RGB565(80, 180, 255));
    drawCenteredText("Hold:  Skip", BUDDY_ALERT_HINT_Y2, BUDDY_ALERT_HINT_SIZE, RGB565(150, 150, 160));
  }
}

// --- Draw session stats panel (shown during idle, below workspace) ---
void drawStatsPanel() {
  uint8_t actS, totS, durM;
  uint16_t toolC;
  portENTER_CRITICAL(&bleMux);
  actS = bleActiveSessionCount;
  totS = bleTotalSessionCount;
  toolC = bleToolCallCount;
  durM = bleSessionDurationMin;
  portEXIT_CRITICAL(&bleMux);

  if (actS == 0 && totS == 0 && toolC == 0) return;

  char buf[32];
  snprintf(buf, sizeof(buf), "S:%d/%d  T:%d  %dm", actS, totS, toolC, durM);
  int16_t tw = buddyTextWidth(buf, BUDDY_STATS_TEXT_SIZE);
  drawShadowedText(buf, (LCD_W - tw) / 2, BUDDY_STATS_Y, BUDDY_STATS_TEXT_SIZE, BUDDY_STATS_COLOR);
}

// --- Draw tool history timeline (shown during idle, below stats) ---
void drawToolTimeline() {
  if (toolHistCount == 0) return;
  gfx->setTextSize(BUDDY_TIMELINE_TEXT_SIZE);
  uint8_t localCount;
  ToolHistEntry localHist[MAX_TOOL_HISTORY];
  portENTER_CRITICAL(&bleMux);
  localCount = toolHistCount;
  memcpy(localHist, toolHistory, sizeof(localHist));
  portEXIT_CRITICAL(&bleMux);

  uint8_t maxVisible = min(localCount, (uint8_t)BUDDY_TIMELINE_MAX);
  for (uint8_t i = 0; i < maxVisible; i++) {
    int y = BUDDY_TIMELINE_Y + i * BUDDY_TIMELINE_STEP;
    uint16_t markCol = localHist[i].success ? RGB565(50, 200, 50) : RGB565(200, 60, 60);
    int markSize = 3 * BUDDY_ICON_SCALE;
#if defined(BUDDY_HD_UI)
    int markY = y + buddyTextAscent(BUDDY_TIMELINE_TEXT_SIZE) -
                buddyTextCapHeight(BUDDY_TIMELINE_TEXT_SIZE) / 2 - markSize / 2;
#else
    int markY = y + 2;
#endif
    gfx->fillRect(BUDDY_TIMELINE_X, markY, markSize, markSize, markCol);
    gfx->setTextColor(RGB565(120, 120, 140));
    gfx->setCursor(BUDDY_TIMELINE_X + BUDDY_TIMELINE_TEXT_OFFSET, y);
    gfx->print(localHist[i].name);
  }
}

// --- Draw heatmap bar (24h activity, bottom of idle screen) ---
void drawHeatmapBar() {
  uint8_t localHeatmap[24];
  uint8_t localSlot;
  portENTER_CRITICAL(&bleMux);
  memcpy(localHeatmap, heatmap, sizeof(localHeatmap));
  localSlot = heatmapSlot;
  portEXIT_CRITICAL(&bleMux);

  bool hasData = false;
  for (int i = 0; i < 24; i++) { if (localHeatmap[i] > 0) { hasData = true; break; } }
  if (!hasData) return;

  int barY = BUDDY_HEATMAP_Y;
  int slotW = (LCD_W - 4) / 24;
  for (int i = 0; i < 24; i++) {
    uint8_t val = localHeatmap[(localSlot + 1 + i) % 24];
    float intensity = val / 255.0f;
    uint8_t r = (uint8_t)(20 + intensity * 30);
    uint8_t g = (uint8_t)(40 + intensity * 200);
    uint8_t b = (uint8_t)(80 + intensity * 50);
    gfx->fillRect(2 + i * slotW, barY, slotW - 1, BUDDY_HEATMAP_H, RGB565(r, g, b));
  }
}

// --- Draw celebration animation ---
void drawCelebration(float t, uint8_t mascotIdx, unsigned long animationStartTime) {
  float elapsed = (millis() - animationStartTime) / 1000.0f;
  mascots[mascotIdx].work(t);
  for (int i = 0; i < 5; i++) {
    float px = 3.0f + i * 2.5f + sinf(elapsed * 3 + i) * 1.5f;
    float py = 4.0f - elapsed * 3.0f + i * 0.5f;
    float op = fmaxf(0, 1.0f - elapsed * 0.5f);
    gfx->fillRect(sx(px), sy(py), sw(1), sh(1), dim565(RGB565(255, 220, 50), op));
  }
#if !defined(BUDDY_HD_UI)
  drawCenteredText("Done!", BUDDY_DONE_Y, BUDDY_DONE_SIZE,
                   dim565(RGB565(50, 230, 50), fmaxf(0, 1.0f - elapsed * 0.4f)));
#endif
}

// --- Draw frustrated animation ---
void drawFrustrated(float t, uint8_t mascotIdx, unsigned long animationStartTime) {
  float elapsed = (millis() - animationStartTime) / 1000.0f;
  float shakeX = sinf(elapsed * 30.0f) * (1.0f - elapsed * 0.5f) * 2.0f;
  setViewportShiftX(shakeX);
  mascots[mascotIdx].work(t);
  setViewportShiftX(0.0f);
  float op = fmaxf(0, 1.0f - elapsed * 0.5f);
  gfx->setTextSize(buddyTextScale(3));
  gfx->setTextColor(dim565(RGB565(255, 60, 60), op));
  gfx->setCursor(sx(12.0f), sy(4.0f));
  gfx->print("X");
}

// --- Draw connection status ---
void drawStatusBar() {
  uint16_t col = bleConnected ? RGB565(50, 230, 50) : RGB565(100, 100, 100);
  gfx->fillRect(LCD_W / 2 - BUDDY_DOT_W / 2, 0, BUDDY_DOT_W, BUDDY_DOT_H, col);
  if (appMode == MODE_DEMO) {
    gfx->setTextColor(RGB565(60, 60, 70));
    gfx->setTextSize(BUDDY_DEMO_SIZE);
    gfx->setCursor(2, BUDDY_DEMO_Y);
    gfx->print("DEMO");
  }
}

// --- Draw pair confirmation screen ---
void drawPairConfirmScreen(float t) {
  drawCenteredText("Pair?", BUDDY_PAIR_TITLE_Y, BUDDY_PAIR_TITLE_SIZE, RGB565(235, 235, 245));

  char hostHex[18];
  snprintf(hostHex, sizeof(hostHex), "%02X%02X%02X-%02X%02X%02X",
    pendingHostId[0], pendingHostId[1], pendingHostId[2],
    pendingHostId[3], pendingHostId[4], pendingHostId[5]);
  drawCenteredText(hostHex, BUDDY_PAIR_HOST_Y, BUDDY_PAIR_HOST_SIZE, RGB565(120, 200, 255));

  float pulse = (sinf(t * 2.5f) + 1.0f) * 0.5f;
  uint8_t g = 140 + (uint8_t)(pulse * 60);
  char buttonBuf[32];
  snprintf(buttonBuf, sizeof(buttonBuf), "Press %s", BUDDY_BUTTON_NAME);
  drawCenteredText(buttonBuf, BUDDY_PAIR_ACCEPT_Y1, BUDDY_PAIR_ACCEPT_SIZE, RGB565(50, (uint8_t)g, 50));
  drawCenteredText("to accept", BUDDY_PAIR_ACCEPT_Y2, BUDDY_PAIR_ACCEPT_SIZE, RGB565(50, (uint8_t)g, 50));

  snprintf(buttonBuf, sizeof(buttonBuf), "Hold %s", BUDDY_BUTTON_NAME);
  drawCenteredText(buttonBuf, BUDDY_PAIR_REJECT_Y1, BUDDY_PAIR_REJECT_SIZE, RGB565(180, 80, 80));
  drawCenteredText("to reject", BUDDY_PAIR_REJECT_Y2, BUDDY_PAIR_REJECT_SIZE, RGB565(180, 80, 80));

  unsigned long elapsed = millis() - pairRequestTime;
  unsigned long remaining = 0;
  if (elapsed < PAIR_CONFIRM_TIMEOUT_MS) {
    remaining = (PAIR_CONFIRM_TIMEOUT_MS - elapsed) / 1000;
  }
  char timeBuf[8];
  snprintf(timeBuf, sizeof(timeBuf), "%lus", remaining);
  drawCenteredText(timeBuf, BUDDY_PAIR_TIMEOUT_Y, BUDDY_PAIR_TIMEOUT_SIZE, RGB565(100, 100, 120));
}

// --- Draw onboarding screen ---
void drawOnboardScreen(float t) {
  drawCenteredText("Buddy", BUDDY_ONBOARD_TITLE_Y, BUDDY_ONBOARD_TITLE_SIZE, RGB565(235, 235, 245));
  drawCenteredText(bleDeviceName, BUDDY_ONBOARD_NAME_Y, BUDDY_ONBOARD_NAME_SIZE, RGB565(120, 200, 255));
  drawCenteredText("Scan to get app", BUDDY_ONBOARD_SCAN_Y, BUDDY_ONBOARD_SCAN_SIZE, RGB565(130, 130, 150));

  int qrPixels = CODEISLAND_QR_SIZE * BUDDY_ONBOARD_QR_SCALE;
  int qrX = (LCD_W - qrPixels) / 2;
  int qrY = BUDDY_ONBOARD_QR_Y;
  drawCodeIslandQR(qrX, qrY, BUDDY_ONBOARD_QR_SCALE);

  int y = BUDDY_ONBOARD_HELP_Y;
  drawCenteredText("Open CodeIsland", y, BUDDY_ONBOARD_HELP_SIZE, RGB565(170, 170, 190));
  drawCenteredText("Settings > Buddy", y + BUDDY_ONBOARD_HELP_STEP, BUDDY_ONBOARD_HELP_SIZE, RGB565(120, 200, 255));
  drawCenteredText("Connect by Bluetooth", y + BUDDY_ONBOARD_HELP_STEP * 2, BUDDY_ONBOARD_HELP_SIZE, RGB565(130, 130, 150));

  if (bleConnected) {
    drawCenteredText("Bluetooth connected", BUDDY_ONBOARD_WAITING_Y, BUDDY_ONBOARD_WAITING_SIZE, RGB565(50, 230, 50));
  } else {
    float pulse = (sinf(t * 3.0f) + 1.0f) * 0.5f;
    uint8_t g = 80 + (uint8_t)(pulse * 80);
    drawCenteredText("Waiting for Buddy...", BUDDY_ONBOARD_WAITING_Y, BUDDY_ONBOARD_WAITING_SIZE,
                     RGB565(g, g, (uint8_t)(g + 30)));
  }

  if (isPaired) {
    drawCenteredText("Paired", BUDDY_ONBOARD_PAIRED_Y, BUDDY_ONBOARD_PAIRED_SIZE, RGB565(80, 200, 80));
    drawCenteredText("Hold 3s: unpair", BUDDY_ONBOARD_FOOTER_Y, BUDDY_ONBOARD_FOOTER_SIZE, RGB565(60, 60, 80));
  } else {
    drawCenteredText("Long press: demo", BUDDY_ONBOARD_FOOTER_Y, BUDDY_ONBOARD_FOOTER_SIZE, RGB565(60, 60, 80));
  }
}

#if defined(BUDDY_HD_UI)
#include "../hardware_amoled_216/buddy_dashboard.h"
#endif

// Called by the settings UI after toggling agent enable bits so the current
// display / demo carousel never stays on a now-disabled agent.
void buddyOnAgentMaskChanged() {
  portENTER_CRITICAL(&bleMux);
  if (!isAgentEnabledById(bleSourceId)) {
    bleSourceId = firstEnabledMascot();
    bleStatusId = 0;
    memset(bleToolName, 0, sizeof(bleToolName));
    bleModelName[0] = '\0';
    bleModelFull[0] = '\0';
    bleWorkspaceName[0] = '\0';
    bleWorkspaceFull[0] = '\0';
    bleActivityDetail[0] = '\0';
    toolHistCount = 0;
    bleSessionInfoSuppressed = false;
    bleAllowedAgentSeen = false;
  }
  if (appMode == MODE_DEMO && !isAgentEnabledById(currentMascotIdx)) {
    currentMascotIdx = firstEnabledMascot();
  }
#if defined(BUDDY_HD_UI)
  for (uint8_t i = 0; i < NUM_SOURCE_IDS; ++i) {
    if (!isAgentEnabledById(i)) memset(&agentSlots[i], 0, sizeof(agentSlots[i]));
  }
  if (!isAgentEnabledById(hdCarouselSource)) hdCarouselSource = firstEnabledSource();
  if (hdCarouselPinned != 0xFF && !isAgentEnabledById(hdCarouselPinned)) {
    hdCarouselPinned = 0xFF;
  }
  hdCarouselLastAdvance = millis();
#endif
  portEXIT_CRITICAL(&bleMux);
  headerDirty = true;
  infoDirty = true;
}

// ============================================================
//  Setup
// ============================================================
void buddySetup() {
  Serial.begin(115200);
  delay(100);
  Serial.println();
  Serial.println("========================================");
  Serial.println("  Buddy — Multi-mascot Bluetooth Pet");
  Serial.printf("  Board: %s\n", BUDDY_BOARD_NAME);
  Serial.println("========================================");

  // NVS — restore persisted settings
  prefs.begin("buddy", false);
  buddyBrightnessPercent = prefs.getUChar("bright", BUDDY_BRIGHTNESS_DEFAULT_PERCENT);
  buddyScreenOrientation = prefs.getUChar("orient", BUDDY_SCREEN_UP);
  buddyAgentMask = prefs.getULong("agents", AGENT_MASK_DEFAULT) & AGENT_MASK_ALL_SOURCES;
  if ((buddyAgentMask & 0xFFFFUL) == 0) buddyAgentMask |= 0xFFFFUL;
  Serial.printf("[NVS]  Restored brightness=%d%% orientation=%s agentMask=0x%06lX\n",
    buddyBrightnessPercent, buddyOrientationStr(buddyScreenOrientation),
    (unsigned long)buddyAgentMask);

  // NVS — restore pairing state
  isPaired = prefs.getBool("ps", false);
  if (isPaired) {
    size_t readLen = prefs.getBytes("ph", pairedHostId, HOST_ID_LENGTH);
    if (readLen != HOST_ID_LENGTH) {
      memset(pairedHostId, 0, HOST_ID_LENGTH);
      isPaired = false;
    }
  }
  Serial.printf("[NVS]  Pairing: %s", isPaired ? "paired to " : "not paired\n");
  if (isPaired) {
    Serial.printf("%02X%02X%02X%02X%02X%02X\n",
      pairedHostId[0], pairedHostId[1], pairedHostId[2],
      pairedHostId[3], pairedHostId[4], pairedHostId[5]);
  }
  Serial.printf("[BOOT] Chip: %s  Rev: %d  Cores: %d\n",
    ESP.getChipModel(), ESP.getChipRevision(), ESP.getChipCores());
  Serial.printf("[BOOT] CPU freq: %d MHz\n", ESP.getCpuFreqMHz());
  Serial.printf("[BOOT] Free heap: %d bytes\n", ESP.getFreeHeap());
  Serial.printf("[BOOT] Flash: %d KB  Speed: %d MHz\n",
    ESP.getFlashChipSize() / 1024, ESP.getFlashChipSpeed() / 1000000);

  // Display — board-specific init, then shared brightness/orientation state
  buddyDisplaySetup();
  if (!gfx) {
    Serial.println("[LCD]  FATAL: board did not provide a drawing canvas");
    while (true) delay(1000);
  }

  pinMode(BTN_PIN, INPUT_PULLUP);
  Serial.printf("[BTN]  Pin=%d (INPUT_PULLUP)\n", BTN_PIN);

  currentBrightness = activeBrightness();
  buddyDisplaySetBrightness(currentBrightness);
  Serial.printf("[LCD]  Size: %dx%d  Rotation: %d (%s)\n",
    LCD_W, LCD_H, tftRotationForBuddyOrientation(buddyScreenOrientation),
    buddyOrientationStr(buddyScreenOrientation));
  Serial.printf("[LCD]  Brightness=%d/255 (%d%%)\n",
    currentBrightness, buddyBrightnessPercent);
  applyBuddyScreenOrientation(buddyScreenOrientation);
  Serial.println("[LCD]  OK");

  // BLE — derive a unique name from the eFuse MAC so multiple Buddies
  // can co-exist and be distinguished from the macOS app.
  uint64_t mac = ESP.getEfuseMac();
  uint32_t suffix = (uint32_t)(mac & 0xFFFFFFULL);
  snprintf(bleDeviceName, BLE_DEVICE_NAME_LEN,
           BLE_DEVICE_NAME_PREFIX "%06X", (unsigned int)suffix);
  Serial.printf("[BLE]  Device name: %s\n", bleDeviceName);
  Serial.println("[BLE]  Initializing...");
  BLEDevice::init(bleDeviceName);
  BLEServer* pServer = BLEDevice::createServer();
  pServer->setCallbacks(new ServerCallbacks());

  BLEService* pService = pServer->createService(SERVICE_UUID);
  BLECharacteristic* pChar = pService->createCharacteristic(
    CHARACTERISTIC_UUID,
    BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR
  );
  pChar->setCallbacks(new CharCallbacks());

  pNotifyChar = pService->createCharacteristic(
    NOTIFY_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY
  );
  pNotifyChar->addDescriptor(new BLE2902());

  pService->start();

  BLEAdvertising* pAdv = BLEDevice::getAdvertising();
  pAdv->addServiceUUID(SERVICE_UUID);
  pAdv->setScanResponse(true);
  pAdv->setMinPreferred(0x06);
  BLEDevice::startAdvertising();
  Serial.printf("[BLE]  Service UUID: %s\n", SERVICE_UUID);
  Serial.printf("[BLE]  Write UUID:   %s\n", CHARACTERISTIC_UUID);
  Serial.printf("[BLE]  Notify UUID:  %s\n", NOTIFY_CHAR_UUID);
  Serial.printf("[BLE]  Advertising as: %s\n", bleDeviceName);

  Serial.printf("[MASCOT] Loaded %d mascots:", NUM_MASCOTS);
  for (int i = 0; i < NUM_MASCOTS; i++) Serial.printf(" %s", mascots[i].name);
  Serial.println();

  Serial.printf("[CFG]  FPS active=%d sleep=%d\n", BUDDY_FPS_ACTIVE, BUDDY_FPS_SLEEP);
  Serial.printf("[CFG]  Backlight active=%d sleep=%d idle=%d brightness=%d%%  idle_timeout=%lums\n",
    activeBrightness(), sleepBrightness(), idleBrightness(), buddyBrightnessPercent, BUDDY_IDLE_TIMEOUT_MS);
  Serial.printf("[CFG]  Auto-cycle=%lums  BLE timeout=%lums\n", AUTO_CYCLE_MS, BLE_TIMEOUT_MS);

  lastSceneChange = millis();
  lastInteraction = millis();
  lastFrameTime = millis();
  lastFpsCalcTime = millis();

#ifdef BUDDY_START_IN_DEMO
  // Debug helper: skip the onboarding screen and start cycling mascots.
  appMode = MODE_DEMO;
  currentScene = SCENE_SLEEP;
  currentMascotIdx = firstEnabledMascot();
  lastSceneChange = millis();
  Serial.println("[BOOT] Debug: starting in DEMO mode");
#endif

  Serial.printf("[BOOT] Setup complete, free heap: %d bytes\n", ESP.getFreeHeap());
  Serial.println("========================================");
  Serial.println("[LOOP] Starting main loop...");
}

// ============================================================
//  Loop
// ============================================================
void buddyLoop() {
  unsigned long now = millis();
  loopCount++;
#if defined(BUDDY_HD_UI)
  hdAgentCarouselTick(now);
#endif

  bool shouldApplyOrientation = false;
  uint8_t localOrientation = BUDDY_SCREEN_UP;
  portENTER_CRITICAL(&bleMux);
  if (buddyOrientationDirty || buddyGravityDirty) {
    buddyOrientationDirty = false;
    buddyGravityDirty = false;
    localOrientation = buddyScreenOrientation;
    shouldApplyOrientation = true;
  }
  portEXIT_CRITICAL(&bleMux);
  if (shouldApplyOrientation) {
    applyBuddyScreenOrientation(localOrientation);
  }

#ifdef BUDDY_HAS_VOICE
  buddyCheckApprovalVoice();
#endif

  // Button handling
  int btn = pollButton(now);

  // Super-long-press detection (3s): clear pairing (factory reset) from
  // ONBOARD/DEMO/AGENT modes. MODE_PAIR_CONFIRM uses normal long press.
  if (btnPressed && !superLongPressFired &&
      (now - btnPressStart) >= SUPER_LONG_PRESS_MS &&
      appMode != MODE_PAIR_CONFIRM) {
    superLongPressFired = true;
    if (isPaired) {
      Serial.println("[BTN]  Super-long press -> factory reset pairing");
      clearPairedHost();
      portENTER_CRITICAL(&bleMux);
      pairAuthenticated = false;
      appMode = MODE_ONBOARD;
      portEXIT_CRITICAL(&bleMux);
      if (bleConnected) {
        disconnectCurrentClient("factory reset pairing");
      }
    }
  }
  if (!btnPressed) {
    superLongPressFired = false;
  }

  if (appMode == MODE_PAIR_CONFIRM) {
    if (btn == 1) {
      uint8_t localPending[HOST_ID_LENGTH];
      portENTER_CRITICAL(&bleMux);
      memcpy(localPending, pendingHostId, HOST_ID_LENGTH);
      portEXIT_CRITICAL(&bleMux);
      savePairedHost(localPending);
      portENTER_CRITICAL(&bleMux);
      pairAuthenticated = true;
      hasEverConnected = true;
      appMode = MODE_AGENT;
      lastBleData = now;
      portEXIT_CRITICAL(&bleMux);
      sendCapabilityNotify();
      sendPairNotify(PAIR_ACCEPTED_MARKER);
      lastInteraction = now;
      Serial.println("[BTN]  Pairing accepted");
    } else if (btn == 2) {
      sendPairNotify(PAIR_REJECTED_MARKER);
      pairRejectPending = true;
      pairRejectTime = now;
      portENTER_CRITICAL(&bleMux);
      appMode = MODE_ONBOARD;
      portEXIT_CRITICAL(&bleMux);
      Serial.println("[BTN]  Pairing rejected");
    }
  } else if (appMode == MODE_AGENT) {
    Scene agentScene = statusToScene(bleStatusId);
    uint8_t localSource;
    portENTER_CRITICAL(&bleMux);
    localSource = bleSourceId;
    portEXIT_CRITICAL(&bleMux);
    bool displayOnlyApproval = (bleStatusId == 3 && localSource == 12);

    if (displayOnlyApproval) {
      // Antigravity approvals cannot be answered over the Buddy protocol;
      // use the button to bring the Antigravity window forward instead.
      if (btn == 1 && bleConnected && pNotifyChar) {
        uint8_t focusPayload = localSource;
        pNotifyChar->setValue(&focusPayload, 1);
        pNotifyChar->notify();
        Serial.println("[BTN]  AntiGravity display-only approval -> focus request");
      } else if (btn == 1) {
        Serial.println("[BTN]  Short press (display-only approval, BLE not ready)");
      } else if (btn == 2) {
        Serial.println("[BTN]  Long press ignored (display-only approval)");
      }
    } else if ((agentScene == SCENE_ALERT || agentScene == SCENE_QUESTION) && bleConnected && pNotifyChar) {
      if (btn == 1) {
        uint8_t payload;
        if (bleStatusId == 3) {
          payload = 0xF0;
          Serial.println("[BTN]  Approve sent (0xF0)");
        } else {
          payload = bleSourceId;
          Serial.println("[BTN]  Focus request (question mode)");
        }
        pNotifyChar->setValue(&payload, 1);
        pNotifyChar->notify();
      } else if (btn == 2) {
        uint8_t payload = (bleStatusId == 3) ? 0xF1 : 0xF2;
        pNotifyChar->setValue(&payload, 1);
        pNotifyChar->notify();
        Serial.printf("[BTN]  %s sent (0x%02X)\n",
            bleStatusId == 3 ? "Deny" : "Skip", payload);
      }
    } else if (btn == 1 && bleConnected && pNotifyChar) {
      uint8_t focusPayload = bleSourceId;
      pNotifyChar->setValue(&focusPayload, 1);
      pNotifyChar->notify();
      const char* srcName = nameForSource(bleSourceId);
      Serial.printf("[BTN]  Focus request sent: sourceId=%d(%s)\n", bleSourceId, srcName);
    } else if (btn == 1) {
      Serial.println("[BTN]  Short press (AGENT mode, BLE not ready)");
    } else if (btn == 2) {
      Serial.println("[BTN]  Long press ignored (in AGENT mode)");
    }
  } else {
    // ONBOARD or DEMO mode
    if (btn == 1) {
      lastInteraction = now;
      if (appMode == MODE_DEMO) {
        currentMascotIdx = nextEnabledMascot(currentMascotIdx);
        lastSceneChange = now;
        Serial.printf("[BTN]  Short press -> next mascot: %s (#%d)\n",
          mascots[currentMascotIdx].name, currentMascotIdx);
      } else {
        Serial.println("[BTN]  Short press (onboard mode, no action)");
      }
    } else if (btn == 2) {
      lastInteraction = now;
      AppMode prevMode = appMode;
      if (appMode == MODE_ONBOARD) {
        appMode = MODE_DEMO;
        if (!isAgentEnabledById(currentMascotIdx)) {
          currentMascotIdx = firstEnabledMascot();
        }
        lastSceneChange = now;
      } else {
        appMode = MODE_ONBOARD;
      }
      Serial.printf("[BTN]  Long press -> %s -> %s\n", appModeStr(prevMode), appModeStr(appMode));
    }
  }

  // Frame rate limiter
  bool isSleepy = (appMode == MODE_DEMO && currentScene == SCENE_SLEEP)
               || (appMode == MODE_AGENT && statusToScene(bleStatusId) == SCENE_SLEEP)
               || (appMode == MODE_ONBOARD)
               || (appMode == MODE_PAIR_CONFIRM);
  if (buddySettingsOpen) isSleepy = false;
  unsigned long frameInterval = isSleepy ? BUDDY_FRAME_MS_SLEEP : BUDDY_FRAME_MS_ACTIVE;
  if ((now - lastFrameTime) < frameInterval) {
    delay(1);
    return;
  }
  lastFrameTime = now;
  frameCount++;

  // FPS calculation
  if ((now - lastFpsCalcTime) >= 1000) {
    currentFps = frameCount * 1000.0f / (now - lastFpsCalcTime);
    frameCount = 0;
    lastFpsCalcTime = now;
  }

  float t = now / 1000.0f;

  // Pair confirm timeout
  if (appMode == MODE_PAIR_CONFIRM && (now - pairRequestTime) > PAIR_CONFIRM_TIMEOUT_MS) {
    sendPairNotify(PAIR_REJECTED_MARKER);
    pairRejectPending = true;
    pairRejectTime = now;
    appMode = MODE_ONBOARD;
    Serial.println("[PAIR] Confirmation timeout, rejected");
  }

  // Delayed disconnect after pair rejection
  if (pairRejectPending && (now - pairRejectTime) > PAIR_REJECT_DELAY_MS) {
    pairRejectPending = false;
    if (bleConnected) {
      disconnectCurrentClient("pair rejected");
    }
  }

  // BLE timeout: agent mode -> back to previous mode
  if (appMode == MODE_AGENT && (now - lastBleData) > BLE_TIMEOUT_MS) {
    appMode = hasEverConnected ? MODE_ONBOARD : MODE_ONBOARD;
    Serial.printf("[BLE]  Timeout (%lus no data), -> %s\n", BLE_TIMEOUT_MS / 1000, appModeStr(appMode));
  }

  // Dynamic backlight brightness (with night mode)
  uint8_t targetBright;
  if (appMode == MODE_PAIR_CONFIRM) {
    targetBright = activeBrightness();
  } else if (appMode == MODE_AGENT && bleConnected) {
    lastInteraction = now;
    Scene agentScene = statusToScene(bleStatusId);
    targetBright = (agentScene == SCENE_SLEEP) ? sleepBrightness() : activeBrightness();
  } else if ((now - lastInteraction) > BUDDY_IDLE_TIMEOUT_MS) {
    targetBright = idleBrightness();
  } else if (appMode == MODE_ONBOARD) {
    targetBright = sleepBrightness();
  } else {
    targetBright = (currentScene == SCENE_SLEEP) ? sleepBrightness() : activeBrightness();
  }
  // Night mode: reduce brightness during late hours
  if (bleCurrentHour != 255) {
    if (bleCurrentHour >= 22 || bleCurrentHour < 6) {
      targetBright = min(targetBright, idleBrightness());
    } else if (bleCurrentHour >= 18) {
      targetBright = min(targetBright, sleepBrightness());
    }
  }
  if (buddySettingsOpen) targetBright = activeBrightness();
  if (currentBrightness != targetBright) {
    uint8_t prevBright = currentBrightness;
    if (currentBrightness < targetBright) currentBrightness += min((uint8_t)3, (uint8_t)(targetBright - currentBrightness));
    else currentBrightness -= min((uint8_t)3, (uint8_t)(currentBrightness - targetBright));
    buddyDisplaySetBrightness(currentBrightness);
    if (currentBrightness == targetBright) {
      Serial.printf("[LCD]  Brightness %d -> %d (target reached)\n", prevBright, currentBrightness);
    }
  }

  // ---- Render ----
  // The AMOLED board draws its own settings overlay in buddyDisplayPresent();
  // skip the underlying scene while it is open to keep the frame budget.
#if defined(BUDDY_HD_UI)
  static bool hdSettingsWereOpen = false;
  static bool hdDashboardWasActive = false;
  if (buddySettingsOpen) hdSettingsWereOpen = true;
#endif
  if (!buddySettingsOpen) {
#if defined(BUDDY_HD_UI)
  // The HD dashboard repaints its opaque panels itself; only clear the
  // header + mascot regions each frame. Full clears happen on mode changes
  // and after closing the settings overlay.
  bool hdDashboardActive = (appMode == MODE_AGENT || appMode == MODE_DEMO);
  bool hdForceDashboardRedraw = false;
  if (hdDashboardActive) {
    if (!hdDashboardWasActive || hdSettingsWereOpen || hdBuddyForceFullRedraw) {
      gfx->fillScreen(0x0000);
      hdSettingsWereOpen = false;
      hdBuddyForceFullRedraw = false;
      hdForceDashboardRedraw = true;
    } else {
      // Header and panels are cached by the dashboard; only the animated
      // mascot column needs clearing.
      gfx->fillRectHard(BUDDY_MASCOT_AREA_X, BUDDY_MASCOT_AREA_Y,
                        BUDDY_MASCOT_AREA_W, BUDDY_MASCOT_AREA_H, 0x0000);
    }
  } else {
    gfx->fillScreen(0x0000);
    hdSettingsWereOpen = false;
    hdBuddyForceFullRedraw = false;
  }
  hdDashboardWasActive = hdDashboardActive;
#else
  gfx->fillScreen(0x0000);
#endif

  if (appMode == MODE_PAIR_CONFIRM) {
    drawPairConfirmScreen(t);
  } else if (appMode == MODE_ONBOARD) {
    drawOnboardScreen(t);
  } else {
    uint8_t drawIdx;
    const char* drawName;
    Scene drawScene;

    if (appMode == MODE_DEMO) {
      drawIdx = currentMascotIdx;
      if ((now - lastSceneChange) >= AUTO_CYCLE_MS) {
        Scene prevScene = currentScene;
        currentScene = (Scene)((currentScene + 1) % SCENE_COUNT);
        if (currentScene == SCENE_SLEEP) {
          uint8_t prevIdx = currentMascotIdx;
          currentMascotIdx = nextEnabledMascot(currentMascotIdx);
          Serial.printf("[DEMO] Cycle mascot: %s(#%d) -> %s(#%d)\n",
            mascots[prevIdx].name, prevIdx, mascots[currentMascotIdx].name, currentMascotIdx);
        }
        Serial.printf("[DEMO] Cycle scene: %s -> %s\n", sceneStr(prevScene), sceneStr(currentScene));
        lastSceneChange = now;
        drawIdx = currentMascotIdx;
      }
      drawName = mascots[drawIdx].name;
      drawScene = currentScene;
    } else {
#if defined(BUDDY_HD_UI)
      uint8_t sourceId = hdCarouselSource;
      drawIdx = spriteForSource(sourceId);
      drawName = nameForSource(sourceId);
      drawScene = statusToScene(hdCarouselEffectiveStatus(now));
#else
      uint8_t sourceId = bleSourceId;
      drawIdx = spriteForSource(sourceId);
      drawName = nameForSource(sourceId);
      drawScene = statusToScene(bleStatusId);
#endif
    }

    // Mascot animation area
    Mascot& m = mascots[drawIdx];
#if defined(BUDDY_HD_UI)
    if (hdDashboardActive) {
      gfx->setClipRect(BUDDY_MASCOT_AREA_X, BUDDY_MASCOT_AREA_Y,
                       BUDDY_MASCOT_AREA_W, BUDDY_MASCOT_AREA_H);
    }
#endif

    // Check transient animations
    bool playingTransient = false;
    TransientAnim localPendingAnim;
    unsigned long localAnimStartTime;
    portENTER_CRITICAL(&bleMux);
    localPendingAnim = pendingAnim;
    localAnimStartTime = animStartTime;
    portEXIT_CRITICAL(&bleMux);
    if (localPendingAnim != ANIM_NONE && (now - localAnimStartTime) < ANIM_DURATION_MS) {
      playingTransient = true;
      if (localPendingAnim == ANIM_CELEBRATE) {
        drawCelebration(t, drawIdx, localAnimStartTime);
      } else if (localPendingAnim == ANIM_FRUSTRATED) {
        drawFrustrated(t, drawIdx, localAnimStartTime);
      }
    } else {
      if (localPendingAnim != ANIM_NONE) {
        portENTER_CRITICAL(&bleMux);
        if (pendingAnim == localPendingAnim && animStartTime == localAnimStartTime) {
          pendingAnim = ANIM_NONE;
        }
        portEXIT_CRITICAL(&bleMux);
      }

      // Bored detection for idle mascots
      if (drawScene == SCENE_SLEEP) {
        unsigned long idleDuration = now - lastBleData;
        globalBored = (idleDuration > 300000UL);  // 5 minutes
        if (globalBored) {
          float boredCycle = fmodf(t, 8.0f);
          if (boredCycle < 1.0f) globalBoredEyeOffsetX = -1.0f;
          else if (boredCycle > 3.0f && boredCycle < 4.0f) globalBoredEyeOffsetX = 1.0f;
          else globalBoredEyeOffsetX = 0.0f;
        } else {
          globalBoredEyeOffsetX = 0.0f;
        }
      } else {
        globalBored = false;
        globalBoredEyeOffsetX = 0.0f;
      }

      // Compute activity-based time scale for work animations
      if (drawScene == SCENE_WORK) {
        globalWorkTimeScale = 1.0f;
        if (bleWriteInterval < 2000) globalWorkTimeScale = 1.5f;
        if (bleWriteInterval < 500)  globalWorkTimeScale = 2.0f;
      }

      switch (drawScene) {
        case SCENE_SLEEP:    m.sleep(t); break;
        case SCENE_WORK:     m.work(t * globalWorkTimeScale);  break;
        case SCENE_ALERT:    m.alert(t); break;
        case SCENE_QUESTION: m.question(t); break;
        default: break;
      }

      // Subagent dots during work scene
#if defined(BUDDY_HD_UI)
      uint8_t dotCount = (appMode == MODE_AGENT) ? hdCarouselSubagentCount(now) : bleSubagentCount;
      if (drawScene == SCENE_WORK && dotCount > 0) {
        drawSubagentDots(dotCount, 0);
      }
#else
      if (drawScene == SCENE_WORK && bleSubagentCount > 0) {
        drawSubagentDots(bleSubagentCount, 0);
      }
#endif
    }

#if defined(BUDDY_HD_UI)
    // AMOLED dashboard: header (agent + full model), right activity panel
    // and bottom quota panels.
    if (hdDashboardActive) gfx->clearClipRect();
    (void)playingTransient;
    drawHdDashboard(drawName, drawScene, now, hdForceDashboardRedraw);
#else
    // Header area — draw after the mascot so jump animations cannot hide
    // the device name or connection dot on tall/square panels.
    drawStatusBar();
    drawMascotName(drawName);

    // Info area (AGENT mode only)
    if (appMode == MODE_AGENT && !playingTransient) {
      if (drawScene == SCENE_SLEEP) {
        drawWorkspaceLabel(BUDDY_WORKSPACE_Y);
        drawStatsPanel();
        drawToolTimeline();
        drawHeatmapBar();
      } else if (drawScene == SCENE_ALERT || drawScene == SCENE_QUESTION) {
        drawWorkspaceLabel(BUDDY_ALERT_WORKSPACE_Y);
        drawToolLabel(BUDDY_ALERT_TOOL_Y);
        drawAlertActionHints(bleStatusId);
      } else {
        drawWorkspaceLabel(BUDDY_WORK_WORKSPACE_Y);
        drawToolLabel(BUDDY_WORK_TOOL_Y);
      }
    }
#endif
  }
  }  // !buddySettingsOpen

  buddyDisplayPresent();

  // NVS debounce write
  if ((now - lastNvsSave) > NVS_DEBOUNCE_MS) {
    bool shouldSaveNvs = false;
    uint8_t nvsBrightness = BUDDY_BRIGHTNESS_DEFAULT_PERCENT;
    uint8_t nvsOrientation = BUDDY_SCREEN_UP;
    portENTER_CRITICAL(&bleMux);
    if (nvsDirty) {
      nvsBrightness = buddyBrightnessPercent;
      nvsOrientation = buddyScreenOrientation;
      nvsDirty = false;
      shouldSaveNvs = true;
    }
    portEXIT_CRITICAL(&bleMux);
    if (shouldSaveNvs) {
      prefs.putUChar("bright", nvsBrightness);
      prefs.putUChar("orient", nvsOrientation);
      lastNvsSave = now;
      Serial.printf("[NVS]  Saved brightness=%d%% orientation=%s\n",
        nvsBrightness, buddyOrientationStr(nvsOrientation));
    }
  }

#ifdef BUDDY_OTA_ENABLED
  // OTA initialization (deferred from BLE callback to avoid blocking)
  if (otaPending && !otaEnabled) {
    otaPending = false;
    Serial.println("[OTA] Starting WiFi + OTA from main loop...");
    WiFi.begin(otaSsid, otaPassword);
    ArduinoOTA.setHostname(bleDeviceName);
    ArduinoOTA.onStart([]() {
      gfx->fillScreen(0x0000);
      drawCenteredText("OTA Update", 100, 2, RGB565(255, 200, 50));
      buddyDisplayPresent();
    });
    ArduinoOTA.onProgress([](unsigned int progress, unsigned int total) {
      int pct = progress * 100 / total;
      char buf[16];
      snprintf(buf, sizeof(buf), "%d%%", pct);
      gfx->fillScreen(0x0000);
      drawCenteredText("OTA Update", 100, 2, RGB565(255, 200, 50));
      drawCenteredText(buf, 140, 2, RGB565(200, 200, 200));
      int barW = LCD_W * pct / 100;
      gfx->fillRect(0, 160, barW, 8, RGB565(50, 200, 50));
      gfx->fillRect(barW, 160, LCD_W - barW, 8, RGB565(40, 40, 40));
      buddyDisplayPresent();
    });
    ArduinoOTA.onEnd([]() {
      gfx->fillScreen(0x0000);
      drawCenteredText("Rebooting...", 120, 2, RGB565(50, 230, 50));
      buddyDisplayPresent();
    });
    ArduinoOTA.begin();
    otaEnabled = true;
  }

  // OTA handle
  if (otaEnabled) ArduinoOTA.handle();
#endif

  // Periodic status log
  if ((now - lastLogTime) >= LOG_INTERVAL_MS) {
    lastLogTime = now;
    unsigned long upSec = now / 1000;
    unsigned long idleSec = (now - lastInteraction) / 1000;

    Serial.printf("[STAT] up=%lus | fps=%.1f | heap=%d | bright=%d/255 (%d%%)\n",
      upSec, currentFps, ESP.getFreeHeap(), currentBrightness, buddyBrightnessPercent);
    Serial.printf("[STAT] mode=%s | ble=%s | paired=%s | auth=%s\n",
      appModeStr(appMode),
      bleConnected ? "CONNECTED" : "disconnected",
      isPaired ? "yes" : "no",
      pairAuthenticated ? "yes" : "no");

    if (appMode == MODE_AGENT) {
      char toolBuf[18];
      portENTER_CRITICAL(&bleMux);
      memcpy(toolBuf, bleToolName, sizeof(toolBuf));
      uint8_t localSrc = bleSourceId;
      uint8_t localSts = bleStatusId;
      portEXIT_CRITICAL(&bleMux);
      Serial.printf("[STAT] agent=%s(#%d) status=%s tool=\"%s\"\n",
        nameForSource(localSrc),
        localSrc, statusStr(localSts), toolBuf);
    } else if (appMode == MODE_DEMO) {
      Serial.printf("[STAT] mascot=%s(#%d) scene=%s idle=%lus next_cycle=%lus\n",
        mascots[currentMascotIdx].name, currentMascotIdx,
        sceneStr(currentScene), idleSec,
        (AUTO_CYCLE_MS - min(AUTO_CYCLE_MS, now - lastSceneChange)) / 1000);
    } else {
      Serial.printf("[STAT] onboard idle=%lus\n", idleSec);
    }
  }
}

// Board sketches expose Arduino's setup()/loop() by calling these two.
void buddyAppSetup() { buddySetup(); }
void buddyAppLoop() { buddyLoop(); }
