#pragma once
#include <string.h>

// Buddy 吉祥物只用到一组很小的绘图 API（fillRect / fillTriangle /
// setCursor / print ...）。这里根据开发板选择具体的画布实现：
//   - Adafruit GFX（ESP32-C6-LCD-1.47，ST7789 + GFXcanvas16）
//   - Arduino GFX（ESP32-S3-Touch-AMOLED-2.16，CO5300 QSPI + 高清画布）
//
// 开发板 sketch 必须在包含 buddy_core.h 之前定义 BUDDY_USE_ARDUINO_GFX
// 或保持默认的 Adafruit 实现。定义 BUDDY_HD_UI 后启用 AMOLED 高清画布：
// 4bpp 抗锯齿字体 + 抗锯齿圆角/渐变/多边形渲染。

#if defined(BUDDY_USE_ARDUINO_GFX)
  #if defined(BUDDY_HD_UI)
    #include "../hardware_amoled_216/buddy_hd_canvas.h"
    typedef BuddyHDCanvas BuddyCanvas;
  #else
    #include <Arduino_GFX_Library.h>
    typedef Arduino_GFX BuddyCanvas;
  #endif
#else
  #include <Adafruit_GFX.h>
  typedef GFXcanvas16 BuddyCanvas;
#endif

// 文本度量：默认是 6x8 点阵字体的近似宽度；高清画布使用真实字形步进。
// 返回值与旧代码保持像素级一致（C6 布局零变化）。
#if defined(BUDDY_HD_UI)
inline int16_t buddyTextWidth(const char* text, uint8_t textSize) {
  return BuddyHDCanvas::measureText(text, textSize);
}
inline int16_t buddyTextHeight(uint8_t textSize) {
  return BuddyHDCanvas::lineHeight(textSize);
}
inline int16_t buddyTextAscent(uint8_t textSize) {
  return BuddyHDCanvas::ascent(textSize);
}
inline int16_t buddyTextCapHeight(uint8_t textSize) {
  return BuddyHDCanvas::capHeight(textSize);
}
#else
inline int16_t buddyTextWidth(const char* text, uint8_t textSize) {
  return (int16_t)(strlen(text) * 6 * textSize);
}
inline int16_t buddyTextHeight(uint8_t textSize) {
  return (int16_t)(8 * textSize);
}
inline int16_t buddyTextAscent(uint8_t textSize) {
  return (int16_t)(8 * textSize);
}
inline int16_t buddyTextCapHeight(uint8_t textSize) {
  return (int16_t)(8 * textSize);
}
#endif
