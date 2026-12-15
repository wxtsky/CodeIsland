#pragma once

// ============================================================
//  BuddyHDCanvas — high-resolution rendering layer for the
//  480x480 AMOLED board.
//
//  Wraps Arduino_Canvas (PSRAM framebuffer) and hides the default
//  5x7 bitmap font / aliased primitives used by the shared mascot
//  code with:
//    - 4bpp anti-aliased proportional fonts (buddy_hd_fonts.h)
//    - anti-aliased rounded rectangles with soft vertical gradients
//    - anti-aliased circles, triangles, convex polygons and lines
//
//  All coordinates are logical 0..479 in the current rotation; pixels
//  are mapped into the canvas framebuffer using the same rotation
//  convention as Arduino_Canvas.
// ============================================================

#include <Arduino_GFX_Library.h>
#include <math.h>
#include <string.h>
#include "buddy_hd_fonts.h"

#ifndef min
#define min(a, b) ((a) < (b) ? (a) : (b))
#endif
#ifndef max
#define max(a, b) ((a) > (b) ? (a) : (b))
#endif

class BuddyHDCanvas : public Arduino_Canvas {
 public:
  BuddyHDCanvas(int16_t w, int16_t h, Arduino_G* output,
                int16_t output_x = 0, int16_t output_y = 0,
                uint8_t rotation = 0)
      : Arduino_Canvas(w, h, output, output_x, output_y, rotation) {
    clipX0_ = 0;
    clipY0_ = 0;
    clipX1_ = _width;
    clipY1_ = _height;
  }

  // Restrict drawing to a logical rectangle (used to keep mascot animations
  // inside their dashboard column).
  void setClipRect(int16_t x, int16_t y, int16_t w, int16_t h) {
    int32_t x0 = x, y0 = y, x1 = (int32_t)x + w, y1 = (int32_t)y + h;
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > _width) x1 = _width;
    if (y1 > _height) y1 = _height;
    if (x1 <= x0 || y1 <= y0) {
      clipX0_ = clipX1_ = 0;
      clipY0_ = clipY1_ = 0;
      return;
    }
    clipX0_ = (int16_t)x0;
    clipY0_ = (int16_t)y0;
    clipX1_ = (int16_t)x1;
    clipY1_ = (int16_t)y1;
  }

  void clearClipRect() {
    clipX0_ = 0;
    clipY0_ = 0;
    clipX1_ = _width;
    clipY1_ = _height;
  }

  // ---------------- text metrics ----------------
  static uint8_t fontIndex(uint8_t size) {
    if (size < 1) size = 1;
    if (size > kBuddyHdFontCount) size = kBuddyHdFontCount;
    return size - 1;
  }
  static int16_t measureText(const char* text, uint8_t size) {
    if (!text) return 0;
    const BuddyHdFont& f = kBuddyHdFonts[fontIndex(size)];
    int16_t w = 0;
    for (const char* p = text; *p; ++p) {
      uint8_t c = (uint8_t)*p;
      if (c < 0x20 || c > 0x7E) c = '?';
      w += f.glyphs[c - 0x20].adv;
    }
    return w;
  }
  static int16_t lineHeight(uint8_t size) {
    return kBuddyHdFonts[fontIndex(size)].lineHeight;
  }
  static int16_t ascent(uint8_t size) {
    return kBuddyHdFonts[fontIndex(size)].ascent;
  }
  static int16_t capHeight(uint8_t size) {
    return kBuddyHdFonts[fontIndex(size)].capHeight;
  }

  // ---------------- text API (hides Arduino_GFX) ----------------
  void setTextSize(uint8_t s) {
    uint8_t idx = fontIndex(s);
    textsize_x = idx + 1;
    textsize_y = idx + 1;
  }
  void setTextColor(uint16_t c) {
    textcolor = c;
    textbgcolor = c;
  }
  void setTextColor(uint16_t c, uint16_t bg) {
    textcolor = c;
    textbgcolor = bg;
  }
  void setCursor(int16_t x, int16_t y) {
    cursor_x = x;
    cursor_y = y;
  }
  size_t write(uint8_t c) override {
    if (!_framebuffer) return 1;
    if (c == '\n') {
      cursor_x = 0;
      cursor_y += lineHeight(textsize_x);
      return 1;
    }
    if (c == '\r') return 1;
    uint8_t idx = fontIndex(textsize_x);
    const BuddyHdFont& f = kBuddyHdFonts[idx];
    uint8_t ch = c;
    if (ch < 0x20 || ch > 0x7E) ch = '?';
    const BuddyHdGlyph& g = f.glyphs[ch - 0x20];
    int16_t ox = cursor_x + g.xoff;
    int16_t oy = cursor_y + g.yoff;
    if (g.w && g.h) {
      markDirty(ox, oy, g.w, g.h);
      const uint8_t* base = f.data + g.offset;
      int16_t rowBytes = (g.w + 1) / 2;
      const uint16_t fg = textcolor;
      const bool rot0 = (_rotation == 0);
      // Clip the glyph columns to the active clip rectangle (which is always
      // within the screen bounds) once per glyph.
      int16_t col0 = (int16_t)(clipX0_ - ox);
      if (col0 < 0) col0 = 0;
      int16_t col1 = (int16_t)(clipX1_ - ox);
      if (col1 > (int16_t)g.w) col1 = (int16_t)g.w;
      if (col0 >= col1) {
        cursor_x += g.adv;
        return 1;
      }
      for (uint8_t row = 0; row < g.h; ++row) {
        int16_t py = oy + row;
        if (py < clipY0_ || py >= clipY1_) continue;
        const uint8_t* rp = base + row * rowBytes;
        if (rot0) {
          uint16_t* rowFb = _framebuffer + (int32_t)py * _width;
          for (int16_t col = col0; col < col1; ++col) {
            uint8_t byte = rp[col >> 1];
            uint8_t a = (col & 1) ? (byte & 0x0F) : (byte >> 4);
            if (!a) continue;
            uint16_t* p = rowFb + ox + col;
            if (a == 15) *p = fg;
            else *p = blend565(*p, fg, (uint8_t)(a * 17));
          }
        } else {
          for (int16_t col = col0; col < col1; ++col) {
            uint8_t byte = rp[col >> 1];
            uint8_t a = (col & 1) ? (byte & 0x0F) : (byte >> 4);
            if (!a) continue;
            putPixelA(ox + col, py, fg, (uint8_t)(a * 17));
          }
        }
      }
    }
    cursor_x += g.adv;
    return 1;
  }

  // ---------------- primitives (hide Arduino_GFX) ----------------
  // Track the region drawn in the previous frame so a black fillScreen()
  // only needs to clear that rectangle instead of all 480x480 PSRAM pixels
  // (the full clear costs ~13 ms and would push the frame past 15 FPS).
  void setRotation(uint8_t r) {
    // Orientation changes remap every logical coordinate; always require a
    // full framebuffer clear so no rotated remnants can survive.
    needFullClear_ = true;
    Arduino_GFX::setRotation(r);
    clearClipRect();
    resetDirty();
  }

  void fillScreen(uint16_t color) {
    if (!_framebuffer) return;
    const size_t bytes = (size_t)WIDTH * HEIGHT * 2;
    if (color != 0x0000) {
      uint32_t c32 = ((uint32_t)color << 16) | color;
      uint32_t* p = (uint32_t*)_framebuffer;
      for (size_t i = 0; i < bytes / 4; ++i) p[i] = c32;
      needFullClear_ = false;
      resetDirty();
      markDirty(0, 0, _width, _height);
      return;
    }
    if (needFullClear_ || !_bufferInitialized_) {
      memset(_framebuffer, 0, bytes);
      needFullClear_ = false;
      _bufferInitialized_ = true;
      resetDirty();
      return;
    }
    if (dirtyValid_) {
      int16_t x0 = dirtyMinX_, y0 = dirtyMinY_;
      int16_t x1 = dirtyMaxX_, y1 = dirtyMaxY_;
      resetDirty();
      rawFillRect(x0, y0, x1 - x0 + 1, y1 - y0 + 1, 0x0000);
    }
  }

  // Pixel-exact rectangle without rounding/gradient (QR quiet zone, etc.).
  void fillRectHard(int16_t x, int16_t y, int16_t w, int16_t h, uint16_t color) {
    if (w <= 0 || h <= 0) return;
    markDirty(x, y, w, h);
    rawFillRect(x, y, w, h, color);
  }

  void fillRect(int16_t x, int16_t y, int16_t w, int16_t h, uint16_t color) {
    if (w <= 0 || h <= 0) return;
    markDirty(x, y, w, h);
    // Tiny/UI-critical rectangles (QR modules, icons, heatmap, status dot)
    // stay pixel-exact and unrounded.
    if (w < 10 || h < 10) {
      rawFillRect(x, y, w, h, color);
      return;
    }
    float r = fminf((float)w, (float)h) * 0.22f;
    if (r > 18.0f) r = 18.0f;
    if (r < 3.0f) r = 3.0f;
    fillRoundRectGradient(x, y, w, h, r, color);
  }

  void fillRoundRect(int16_t x, int16_t y, int16_t w, int16_t h,
                     int16_t radius, uint16_t color) {
    if (w <= 0 || h <= 0) return;
    markDirty(x, y, w, h);
    fillRoundRectGradient(x, y, w, h, (float)radius, color);
  }

  void fillCircle(int16_t x0, int16_t y0, int16_t r, uint16_t color) {
    if (r < 0) return;
    markDirty(x0 - r - 1, y0 - r - 1, 2 * r + 3, 2 * r + 3);
    if (r == 0) {
      putPixelA(x0, y0, color, 255);
      return;
    }
    // Shape edge at radius R; pixel centres are offset by 0.5.
    float R = (float)r + 0.5f;
    float Ri = R - 0.5f;  // pixels within this radius are fully covered
    uint16_t top = shade565(color, 1.10f);
    uint16_t bot = shade565(color, 0.84f);
    int16_t yMin = max(0, y0 - r - 1);
    int16_t yMax = min((int16_t)_max_y, y0 + r + 1);
    for (int16_t py = yMin; py <= yMax; ++py) {
      float dy = (float)(py - y0);
      float outer2 = R * R - dy * dy;
      if (outer2 <= 0.0f) continue;
      float outer = sqrtf(outer2);
      int16_t cL = (int16_t)ceilf(-outer);
      int16_t cR = (int16_t)floorf(outer);
      if (cL > cR) continue;
      float t = (py - (y0 - r)) / (float)(2 * r + 1);
      uint16_t rowCol = lerp565(top, bot, clamp01(t));
      int16_t innerL = 1, innerR = 0;  // empty by default
      if (Ri > 0.0f) {
        float inner2 = Ri * Ri - dy * dy;
        if (inner2 > 0.0f) {
          float inner = sqrtf(inner2);
          innerL = (int16_t)ceilf(-inner);
          innerR = (int16_t)floorf(inner);
        }
      }
      // Fully covered interior span.
      if (innerL <= innerR) {
        fillSpan(x0 + innerL, x0 + innerR + 1, py, rowCol);
      }
      // Anti-aliased left fringe.
      int16_t leftEnd = (innerL <= innerR) ? innerL : cR + 1;
      for (int16_t dx = cL; dx < leftEnd; ++dx) {
        float dist = sqrtf((float)dx * dx + dy * dy);
        float cov = R - dist + 0.5f;
        if (cov > 0.0f)
          putPixelA(x0 + dx, py, rowCol, cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f));
      }
      // Anti-aliased right fringe.
      if (innerL <= innerR) {
        for (int16_t dx = innerR + 1; dx <= cR; ++dx) {
          float dist = sqrtf((float)dx * dx + dy * dy);
          float cov = R - dist + 0.5f;
          if (cov > 0.0f)
            putPixelA(x0 + dx, py, rowCol, cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f));
        }
      }
    }
  }

  void fillTriangle(int16_t x0, int16_t y0, int16_t x1, int16_t y1,
                    int16_t x2, int16_t y2, uint16_t color) {
    fillTriangleImpl(x0, y0, x1, y1, x2, y2, color, color, color, 1);
  }

  // Vertical two-stop gradient triangle.
  void fillTriangleGradient(int16_t x0, int16_t y0, int16_t x1, int16_t y1,
                            int16_t x2, int16_t y2,
                            uint16_t colorTop, uint16_t colorBottom) {
    fillTriangleImpl(x0, y0, x1, y1, x2, y2, colorTop, colorBottom, colorBottom, 2);
  }

  // Vertical three-stop gradient triangle (used by AntiGravity's rainbow "A").
  void fillTriangleGradient3(int16_t x0, int16_t y0, int16_t x1, int16_t y1,
                             int16_t x2, int16_t y2,
                             uint16_t colorTop, uint16_t colorMid,
                             uint16_t colorBottom) {
    fillTriangleImpl(x0, y0, x1, y1, x2, y2, colorTop, colorMid, colorBottom, 3);
  }

  // Convex polygon with anti-aliased edges (used for rotated limbs).
  void fillConvexPolygon(const int16_t* xs, const int16_t* ys, int n,
                         uint16_t color) {
    if (n < 3) return;
    {
      int16_t bx0 = xs[0], bx1 = xs[0], by0 = ys[0], by1 = ys[0];
      for (int i = 1; i < n; ++i) {
        if (xs[i] < bx0) bx0 = xs[i];
        if (xs[i] > bx1) bx1 = xs[i];
        if (ys[i] < by0) by0 = ys[i];
        if (ys[i] > by1) by1 = ys[i];
      }
      markDirty(bx0 - 1, by0 - 1, bx1 - bx0 + 3, by1 - by0 + 3);
    }
    // Determine signed area to orient edges consistently.
    long area2 = 0;
    for (int i = 0; i < n; ++i) {
      int j = (i + 1) % n;
      area2 += (long)xs[i] * ys[j] - (long)xs[j] * ys[i];
    }
    if (area2 == 0) return;
    float sign = area2 > 0 ? 1.0f : -1.0f;
    // Precompute inward half-plane coefficients: E_i(p) = ax*x + ay*y + c.
    struct Plane { float ax, ay, c; };
    Plane pl[8];
    if (n > 8) n = 8;
    for (int i = 0; i < n; ++i) {
      int j = (i + 1) % n;
      float ex = (float)xs[j] - xs[i];
      float ey = (float)ys[j] - ys[i];
      float len = sqrtf(ex * ex + ey * ey);
      if (len < 0.0001f) len = 1.0f;
      // Edge edge(x,y) = ex*(y - yi) - ey*(x - xi); inside has same sign
      // as area. Divide by len to get signed distance.
      float nx = -ey / len * sign;
      float ny = ex / len * sign;
      pl[i].ax = nx;
      pl[i].ay = ny;
      pl[i].c = -(nx * xs[i] + ny * ys[i]);
    }
    int16_t xMin = xs[0], xMax = xs[0], yMin = ys[0], yMax = ys[0];
    for (int i = 1; i < n; ++i) {
      xMin = min(xMin, xs[i]); xMax = max(xMax, xs[i]);
      yMin = min(yMin, ys[i]); yMax = max(yMax, ys[i]);
    }
    xMin = max((int16_t)0, (int16_t)(xMin - 1));
    yMin = max((int16_t)0, (int16_t)(yMin - 1));
    xMax = min((int16_t)_max_x, (int16_t)(xMax + 1));
    yMax = min((int16_t)_max_y, (int16_t)(yMax + 1));
    for (int16_t py = yMin; py <= yMax; ++py) {
      float yc = py + 0.5f;
      for (int16_t px = xMin; px <= xMax; ++px) {
        float xc = px + 0.5f;
        float d = 1e9f;
        for (int i = 0; i < n; ++i) {
          float di = pl[i].ax * xc + pl[i].ay * yc + pl[i].c;
          if (di < d) d = di;
        }
        float cov = d + 0.5f;
        if (cov <= 0.0f) continue;
        putPixelA(px, py, color, cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f));
      }
    }
  }

  void drawLine(int16_t x0, int16_t y0, int16_t x1, int16_t y1,
                uint16_t color, float thickness = 2.0f) {
    markDirty(min(x0, x1) - 2, min(y0, y1) - 2,
              abs(x1 - x0) + 5, abs(y1 - y0) + 5);
    int16_t xMin = max((int16_t)0, (int16_t)(min(x0, x1) - 2));
    int16_t xMax = min((int16_t)_max_x, (int16_t)(max(x0, x1) + 2));
    int16_t yMin = max((int16_t)0, (int16_t)(min(y0, y1) - 2));
    int16_t yMax = min((int16_t)_max_y, (int16_t)(max(y0, y1) + 2));
    float ax = x0 + 0.5f, ay = y0 + 0.5f;
    float bx = x1 + 0.5f, by = y1 + 0.5f;
    float vx = bx - ax, vy = by - ay;
    float len2 = vx * vx + vy * vy;
    if (len2 < 0.0001f) {
      fillCircle(x0, y0, 1, color);
      return;
    }
    float halfT = thickness * 0.5f;
    for (int16_t py = yMin; py <= yMax; ++py) {
      for (int16_t px = xMin; px <= xMax; ++px) {
        float cxp = px + 0.5f - ax;
        float cyp = py + 0.5f - ay;
        float t = (cxp * vx + cyp * vy) / len2;
        if (t < 0.0f) t = 0.0f;
        if (t > 1.0f) t = 1.0f;
        float dx = cxp - vx * t;
        float dy = cyp - vy * t;
        float dist = sqrtf(dx * dx + dy * dy);
        float cov = halfT + 0.5f - dist;
        if (cov <= 0.0f) continue;
        putPixelA(px, py, color, cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f));
      }
    }
  }

  // 4bpp alpha bitmap (used for HD tool icons) — optional helper.
  void drawAlphaBitmap(const uint8_t* data, int16_t x, int16_t y,
                       int16_t w, int16_t h, uint16_t color) {
    markDirty(x, y, w, h);
    int16_t rowBytes = (w + 1) / 2;
    for (int16_t row = 0; row < h; ++row) {
      int16_t py = y + row;
      if (py < 0 || py > _max_y) continue;
      const uint8_t* rp = data + row * rowBytes;
      for (int16_t col = 0; col < w; ++col) {
        int16_t px = x + col;
        if (px < 0 || px > _max_x) continue;
        uint8_t byte = rp[col >> 1];
        uint8_t a = (col & 1) ? (byte & 0x0F) : (byte >> 4);
        if (!a) continue;
        putPixelA(px, py, color, (uint8_t)(a * 17));
      }
    }
  }

 private:
  bool needFullClear_ = true;
  bool _bufferInitialized_ = false;
  int16_t clipX0_ = 0, clipY0_ = 0, clipX1_ = 0, clipY1_ = 0;
  bool dirtyValid_ = false;
  int16_t dirtyMinX_ = 0, dirtyMinY_ = 0, dirtyMaxX_ = -1, dirtyMaxY_ = -1;

  void resetDirty() {
    dirtyValid_ = false;
    dirtyMinX_ = 0; dirtyMinY_ = 0;
    dirtyMaxX_ = -1; dirtyMaxY_ = -1;
  }

  void markDirty(int16_t x, int16_t y, int16_t w, int16_t h) {
    if (w <= 0 || h <= 0) return;
    int32_t x0 = x, y0 = y, x1 = (int32_t)x + w - 1, y1 = (int32_t)y + h - 1;
    if (x1 < 0 || y1 < 0 || x0 > _max_x || y0 > _max_y) return;
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > _max_x) x1 = _max_x;
    if (y1 > _max_y) y1 = _max_y;
    if (!dirtyValid_) {
      dirtyValid_ = true;
      dirtyMinX_ = (int16_t)x0; dirtyMinY_ = (int16_t)y0;
      dirtyMaxX_ = (int16_t)x1; dirtyMaxY_ = (int16_t)y1;
    } else {
      if (x0 < dirtyMinX_) dirtyMinX_ = (int16_t)x0;
      if (y0 < dirtyMinY_) dirtyMinY_ = (int16_t)y0;
      if (x1 > dirtyMaxX_) dirtyMaxX_ = (int16_t)x1;
      if (y1 > dirtyMaxY_) dirtyMaxY_ = (int16_t)y1;
    }
  }

  static float clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
  }

  static uint16_t shade565(uint16_t c, float k) {
    int r = (int)(((c >> 11) & 0x1F) * k + 0.5f);
    int g = (int)(((c >> 5) & 0x3F) * k + 0.5f);
    int b = (int)((c & 0x1F) * k + 0.5f);
    if (r > 31) r = 31; if (r < 0) r = 0;
    if (g > 63) g = 63; if (g < 0) g = 0;
    if (b > 31) b = 31; if (b < 0) b = 0;
    return (uint16_t)((r << 11) | (g << 5) | b);
  }

  static uint16_t lerp565(uint16_t a, uint16_t b, float t) {
    if (t <= 0.0f) return a;
    if (t >= 1.0f) return b;
    int ar = (a >> 11) & 0x1F, ag = (a >> 5) & 0x3F, ab = a & 0x1F;
    int br = (b >> 11) & 0x1F, bg = (b >> 5) & 0x3F, bb = b & 0x1F;
    int r = (int)(ar + (br - ar) * t + 0.5f);
    int g = (int)(ag + (bg - ag) * t + 0.5f);
    int bl = (int)(ab + (bb - ab) * t + 0.5f);
    return (uint16_t)((r << 11) | (g << 5) | bl);
  }

  static uint16_t blend565(uint16_t dst, uint16_t src, uint8_t alpha) {
    if (alpha == 255) return src;
    if (alpha == 0) return dst;
    uint32_t a = (uint32_t)alpha + (alpha >> 7);  // 0..256
    uint32_t ia = 256 - a;
    uint32_t r = ((((src >> 11) & 0x1F) * a + ((dst >> 11) & 0x1F) * ia) >> 8);
    uint32_t g = ((((src >> 5) & 0x3F) * a + ((dst >> 5) & 0x3F) * ia) >> 8);
    uint32_t b = (((src & 0x1F) * a + (dst & 0x1F) * ia) >> 8);
    return (uint16_t)((r << 11) | (g << 5) | b);
  }

  inline uint16_t* fbPtr(int16_t x, int16_t y) {
    uint16_t* fb = _framebuffer;
    switch (_rotation) {
      case 1:
        fb += (int32_t)x * _height;
        fb += _max_y - y;
        break;
      case 2:
        fb += (int32_t)(_max_y - y) * _width;
        fb += _max_x - x;
        break;
      case 3:
        fb += (int32_t)(_max_x - x) * _height;
        fb += y;
        break;
      default:
        fb += (int32_t)y * _width;
        fb += x;
        break;
    }
    return fb;
  }

  inline void putPixel(int16_t x, int16_t y, uint16_t color) {
    if (x < 0 || y < 0 || x > _max_x || y > _max_y) return;
    *fbPtr(x, y) = color;
  }

  inline void putPixelA(int16_t x, int16_t y, uint16_t color, uint8_t alpha) {
    if (x < clipX0_ || y < clipY0_ || x >= clipX1_ || y >= clipY1_) return;
    uint16_t* p = (_rotation == 0)
        ? (_framebuffer + (int32_t)y * _width + x)
        : fbPtr(x, y);
    if (alpha >= 255) {
      *p = color;
    } else if (alpha > 0) {
      *p = blend565(*p, color, alpha);
    }
  }

  void fillSpan(int16_t x0, int16_t x1, int16_t y, uint16_t color) {
    if (y < clipY0_ || y >= clipY1_) return;
    if (x0 < clipX0_) x0 = clipX0_;
    if (x1 > clipX1_) x1 = clipX1_;
    if (x0 >= x1) return;
    if (_rotation == 0) {
      // Wide stores make PSRAM fills noticeably faster than one 16-bit
      // store per pixel (the framebuffer lives in PSRAM).
      int16_t count = (int16_t)(x1 - x0);
      uint16_t* p = _framebuffer + (int32_t)y * _width + x0;
      if (((uintptr_t)p & 1) && count > 0) {
        *p++ = color;
        --count;
      }
      if (count >= 2) {
        uint32_t c32 = ((uint32_t)color << 16) | color;
        uint32_t* p32 = (uint32_t*)p;
        if (((uintptr_t)p32 & 7) == 0 && count >= 4) {
          uint64_t c64 = ((uint64_t)c32 << 32) | c32;
          int32_t quads = count / 4;
          uint64_t* p64 = (uint64_t*)p32;
          for (int32_t i = 0; i < quads; ++i) p64[i] = c64;
          p32 += quads * 2;
          count -= (int16_t)(quads * 4);
        }
        int32_t pairs = count / 2;
        for (int32_t i = 0; i < pairs; ++i) p32[i] = c32;
        p32 += pairs;
        count -= (int16_t)(pairs * 2);
        p = (uint16_t*)p32;
      }
      if (count > 0) *p = color;
      return;
    }
    uint16_t* p = fbPtr(x0, y);
    if (_rotation == 2) {
      for (int16_t x = x0; x < x1; ++x) *p-- = color;
    } else if (_rotation == 1) {
      // 90-degree rotation: each logical x step walks one physical column
      // down; advance the pointer, never mutate the pixel value.
      for (int16_t x = x0; x < x1; ++x) { *p = color; p += _height; }
    } else {
      // 270-degree rotation: each logical x step walks one physical column up.
      for (int16_t x = x0; x < x1; ++x) { *p = color; p -= _height; }
    }
  }

  void rawFillRect(int16_t x, int16_t y, int16_t w, int16_t h, uint16_t color) {
    int16_t x0 = max((int16_t)0, x);
    int16_t y0 = max((int16_t)0, y);
    int16_t x1 = min((int16_t)(_max_x + 1), (int16_t)(x + w));
    int16_t y1 = min((int16_t)(_max_y + 1), (int16_t)(y + h));
    if (x0 >= x1 || y0 >= y1) return;
    for (int16_t py = y0; py < y1; ++py) fillSpan(x0, x1, py, color);
  }

  // Fill one horizontal span with anti-aliased fractional endpoints.
  void fillAASpan(float leftF, float rightF, int16_t y, uint16_t color) {
    if (rightF <= leftF) return;
    int16_t leftEdge = (int16_t)floorf(leftF);
    int16_t rightEdge = (int16_t)floorf(rightF);
    int16_t fullStart = (int16_t)ceilf(leftF);
    int16_t fullEnd = (int16_t)floorf(rightF);
    if (leftEdge == rightEdge) {
      float cov = rightF - leftF;
      if (cov > 1.0f) cov = 1.0f;
      if (cov > 0.0f) putPixelA(leftEdge, y, color, (uint8_t)(cov * 255.0f));
      return;
    }
    float leftCov = (float)(leftEdge + 1) - leftF;
    if (leftCov > 0.001f && leftEdge < fullStart) {
      putPixelA(leftEdge, y, color, (uint8_t)(leftCov * 255.0f));
    }
    if (fullEnd > fullStart) fillSpan(fullStart, fullEnd, y, color);
    float rightCov = rightF - (float)rightEdge;
    if (rightCov > 0.001f && rightEdge >= fullEnd) {
      putPixelA(rightEdge, y, color, (uint8_t)(rightCov * 255.0f));
    }
  }

  void fillRoundRectGradient(float fx, float fy, float fw, float fh,
                             float r, uint16_t color) {
    // Snap to whole pixels to keep edges crisp; inputs are ints in practice.
    int16_t x = (int16_t)roundf(fx);
    int16_t y = (int16_t)roundf(fy);
    int16_t w = (int16_t)roundf(fw);
    int16_t h = (int16_t)roundf(fh);
    if (w <= 0 || h <= 0) return;
    if (r > w * 0.5f) r = w * 0.5f;
    if (r > h * 0.5f) r = h * 0.5f;
    if (r < 1.0f) {
      rawFillRect(x, y, w, h, color);
      return;
    }
    uint16_t top = shade565(color, 1.10f);
    uint16_t bottom = shade565(color, 0.84f);
    int16_t ir = (int16_t)ceilf(r);
    int16_t midY0 = y + ir;
    int16_t midY1 = y + h - ir;  // exclusive
    int16_t midX0 = x + ir;
    int16_t midX1 = x + w - ir;  // exclusive
    // Middle band: full-width gradient rows.
    int16_t yStart = max((int16_t)0, y);
    int16_t yEnd = min((int16_t)_max_y + 1, (int16_t)(y + h));
    for (int16_t py = yStart; py < yEnd; ++py) {
      float t = (py - y + 0.5f) / (float)h;
      uint16_t rowCol = lerp565(top, bottom, clamp01(t));
      bool isMidRow = (py >= midY0 && py < midY1);
      if (isMidRow) {
        fillSpan(x, x + w, py, rowCol);
        continue;
      }
      // Top / bottom rounded band. Compute vertical distance from the
      // corner circle centre.
      float dy;
      if (py < midY0) {
        float cy = (float)y + r;
        dy = cy - (py + 0.5f);
      } else {
        float cy = (float)(y + h) - r;
        dy = (py + 0.5f) - cy;
      }
      if (dy > r + 0.5f) continue;
      // In a rounded-corner band the whole row is one horizontal span:
      // middle flat width plus the circular corner chord. One sqrt per row
      // instead of one per corner pixel keeps large cloud/body shapes fast.
      float chord2 = r * r - dy * dy;
      if (chord2 < 0.0f) chord2 = 0.0f;
      float chord = sqrtf(chord2);
      float leftF = (float)x + r - chord;
      float rightF = (float)(x + w) - r + chord;
      fillAASpan(leftF, rightF, py, rowCol);
    }
  }

  void fillTriangleImpl(float x0, float y0, float x1, float y1,
                        float x2, float y2, uint16_t colorTop,
                        uint16_t colorMid, uint16_t colorBottom, int stops) {
    // Signed area; swap v1/v2 if clockwise so all edge distances are >= 0
    // inside the triangle.
    float area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (fabsf(area) < 0.0001f) return;
    if (area < 0.0f) {
      float tx = x1; x1 = x2; x2 = tx;
      float ty = y1; y1 = y2; y2 = ty;
    }
    struct Edge {
      float ax, ay, c;  // d = ax*x + ay*y + c (signed inside distance)
      float stepX, stepY;
    };
    Edge e[3];
    float xs[3] = {x0, x1, x2};
    float ys[3] = {y0, y1, y2};
    for (int i = 0; i < 3; ++i) {
      int j = (i + 1) % 3;
      float ex = xs[j] - xs[i];
      float ey = ys[j] - ys[i];
      float len = sqrtf(ex * ex + ey * ey);
      if (len < 0.0001f) len = 1.0f;
      // signed distance to edge a->b: (ex*(y - ay) - ey*(x - ax)) / len
      // Vertices are CCW after the swap above (in screen coordinates the
      // cross product area is > 0), and inside is to the right of a->b?
      // Use the orientation sign of the area to guarantee positive inside.
      float nx = -ey / len;
      float ny = ex / len;
      // Check sign using the opposite vertex.
      int k = 3 - i - j;
      float dOpp = nx * (xs[k] - xs[i]) + ny * (ys[k] - ys[i]);
      if (dOpp < 0.0f) { nx = -nx; ny = -ny; }
      e[i].ax = nx;
      e[i].ay = ny;
      e[i].c = -(nx * xs[i] + ny * ys[i]);
    }
    float minX = fminf(x0, fminf(x1, x2));
    float maxX = fmaxf(x0, fmaxf(x1, x2));
    float minY = fminf(y0, fminf(y1, y2));
    float maxY = fmaxf(y0, fmaxf(y1, y2));
    int16_t xMin = max((int16_t)0, (int16_t)floorf(minX) - 1);
    int16_t xMax = min((int16_t)_max_x, (int16_t)ceilf(maxX) + 1);
    int16_t yMin = max((int16_t)0, (int16_t)floorf(minY) - 1);
    int16_t yMax = min((int16_t)_max_y, (int16_t)ceilf(maxY) + 1);
    if (xMin > xMax || yMin > yMax) return;
    markDirty(xMin, yMin, xMax - xMin + 1, yMax - yMin + 1);
    float hSpan = (maxY - minY) > 0.001f ? (maxY - minY) : 1.0f;
    float ax0 = e[0].ax, ax1 = e[1].ax, ax2 = e[2].ax;
    for (int16_t py = yMin; py <= yMax; ++py) {
      float yc = py + 0.5f;
      uint16_t rowCol;
      if (stops == 1) {
        rowCol = colorTop;
      } else {
        float t = clamp01((yc - minY) / hSpan);
        if (stops == 2) rowCol = lerp565(colorTop, colorBottom, t);
        else rowCol = t < 0.5f ? lerp565(colorTop, colorMid, t * 2.0f)
                               : lerp565(colorMid, colorBottom, (t - 0.5f) * 2.0f);
      }
      // Evaluate the edge distances incrementally along the row.
      float xc0 = xMin + 0.5f;
      float d0 = ax0 * xc0 + e[0].ay * yc + e[0].c;
      float d1 = ax1 * xc0 + e[1].ay * yc + e[1].c;
      float d2 = ax2 * xc0 + e[2].ay * yc + e[2].c;
      for (int16_t px = xMin; px <= xMax; ++px) {
        float d = d0 < d1 ? d0 : d1;
        if (d2 < d) d = d2;
        float cov = d + 0.5f;
        if (cov > 0.0f) {
          putPixelA(px, py, rowCol, cov >= 1.0f ? 255 : (uint8_t)(cov * 255.0f));
        }
        d0 += ax0;
        d1 += ax1;
        d2 += ax2;
      }
    }
  }
};
