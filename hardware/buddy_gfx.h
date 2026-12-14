#pragma once

// Buddy 吉祥物只用到一组很小的绘图 API（fillRect / fillTriangle /
// setCursor / print ...）。这里根据开发板选择具体的画布实现：
//   - Adafruit GFX（ESP32-C6-LCD-1.47，ST7789 + GFXcanvas16）
//   - Arduino GFX（ESP32-S3-Touch-AMOLED-2.16，CO5300 QSPI + Arduino_Canvas）
//
// 开发板 sketch 必须在包含 buddy_core.h 之前定义 BUDDY_USE_ARDUINO_GFX
// 或保持默认的 Adafruit 实现。

#if defined(BUDDY_USE_ARDUINO_GFX)
#include <Arduino_GFX_Library.h>
typedef Arduino_GFX BuddyCanvas;
#else
#include <Adafruit_GFX.h>
typedef GFXcanvas16 BuddyCanvas;
#endif
