// =========================================================
//  Buddy — Waveshare ESP32-C6-LCD-1.47 board sketch
//
//  The shared firmware core (BLE protocol, pairing, scenes,
//  mascot rendering) lives in buddy_core.h so the same logic can
//  run on more than one board.  This file only contains the
//  hardware-specific bits for the C6 + ST7789 172x320 panel.
// =========================================================

#include <Adafruit_GFX.h>
#include <Adafruit_ST7789.h>
#include <SPI.h>

// --- LCD pins (board-fixed) ---
#define TFT_MOSI 6
#define TFT_SCLK 7
#define TFT_CS   14
#define TFT_DC   15
#define TFT_RST  21
#define TFT_BL   22

// --- Button ---
#define BTN_PIN  9

// --- Display ---
#define BACKLIGHT_ACTIVE_HIGH true
#define LCD_W    172
#define LCD_H    320
#define LCD_ROT  0

// --- Backlight PWM (reduce heat) ---
#define BL_PWM_FREQ     5000
#define BL_PWM_BITS     8

#define BUDDY_BOARD_NAME "Waveshare ESP32-C6-LCD-1.47"

// Shared firmware: layout defaults in buddy_core.h match this board.
#include "buddy_core.h"

Adafruit_ST7789 tft(TFT_CS, TFT_DC, TFT_RST);
GFXcanvas16 canvas(LCD_W, LCD_H);

// ============================================================
//  Board hardware hooks used by buddy_core.h
// ============================================================
void buddyDisplaySetup() {
  Serial.printf("[LCD]  Pins: MOSI=%d SCLK=%d CS=%d DC=%d RST=%d BL=%d\n",
    TFT_MOSI, TFT_SCLK, TFT_CS, TFT_DC, TFT_RST, TFT_BL);

  ledcAttach(TFT_BL, BL_PWM_FREQ, BL_PWM_BITS);
  Serial.printf("[LCD]  Backlight PWM: freq=%dHz bits=%d\n", BL_PWM_FREQ, BL_PWM_BITS);
  SPI.begin(TFT_SCLK, -1, TFT_MOSI, TFT_CS);
  tft.init(LCD_W, LCD_H);

  if (!canvas.getBuffer()) {
    Serial.println("[LCD]  FATAL: canvas allocation failed");
    while (true) delay(1000);
  }
  gfx = &canvas;
  Serial.printf("[LCD]  Canvas buffer: %d bytes\n", LCD_W * LCD_H * 2);
}

void buddyDisplayPresent() {
  tft.drawRGBBitmap(0, 0, canvas.getBuffer(), LCD_W, LCD_H);
}

void buddyDisplaySetBrightness(uint8_t value) {
  ledcWrite(TFT_BL, BACKLIGHT_ACTIVE_HIGH ? value : (uint8_t)(255 - value));
}

void buddyDisplaySetRotation(uint8_t rotation) {
  tft.setRotation(rotation);
  tft.fillScreen(0x0000);
}

// ============================================================
//  Arduino entry points
// ============================================================
void setup() {
  buddyAppSetup();
}

void loop() {
  buddyAppLoop();
}
