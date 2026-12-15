#pragma once

#include <Wire.h>
#include <Arduino.h>

// Minimal accelerometer-only driver for the QMI8658 on the shared I2C bus
// (SDA=15, SCL=14, address 0x6B).  Only gravity is needed for screen
// auto-rotation, so the gyroscope and FIFO are left disabled.
namespace BuddyImu {

constexpr uint8_t I2C_ADDR = 0x6B;
constexpr uint8_t REG_WHO_AM_I = 0x00;
constexpr uint8_t REG_CTRL1 = 0x02;
constexpr uint8_t REG_CTRL2 = 0x03;
constexpr uint8_t REG_CTRL5 = 0x06;
constexpr uint8_t REG_CTRL7 = 0x08;
constexpr uint8_t REG_RESET = 0x60;
constexpr uint8_t REG_RST_RESULT = 0x4D;
constexpr uint8_t REG_AX_L = 0x35;
constexpr uint8_t WHO_AM_I_VALUE = 0x05;

inline bool writeReg(uint8_t reg, uint8_t val) {
  Wire.beginTransmission(I2C_ADDR);
  Wire.write(reg);
  Wire.write(val);
  return Wire.endTransmission() == 0;
}

inline bool readRegs(uint8_t reg, uint8_t* buf, size_t len) {
  Wire.beginTransmission(I2C_ADDR);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom((int)I2C_ADDR, (int)len) != (int)len) return false;
  for (size_t i = 0; i < len; i++) buf[i] = (uint8_t)Wire.read();
  return true;
}

inline bool begin() {
  uint8_t id = 0;
  if (!readRegs(REG_WHO_AM_I, &id, 1) || id != WHO_AM_I_VALUE) {
    return false;
  }

  // Soft reset, then wait for the reset-result register to read 0x80.
  if (!writeReg(REG_RESET, 0xB0)) return false;
  uint32_t start = millis();
  uint8_t rst = 0;
  while (millis() - start < 200) {
    if (readRegs(REG_RST_RESULT, &rst, 1) && rst == 0x80) break;
    delay(5);
  }

  writeReg(REG_CTRL1, 0x40);  // address auto-increment
  writeReg(REG_CTRL2, 0x16);  // accelerometer ±4g, 125 Hz
  writeReg(REG_CTRL5, 0x01);  // accelerometer low-pass filter, mode 0
  writeReg(REG_CTRL7, 0x01);  // enable accelerometer only
  delay(20);
  return true;
}

inline bool readAccel(int16_t& ax, int16_t& ay, int16_t& az) {
  uint8_t b[6];
  if (!readRegs(REG_AX_L, b, 6)) return false;
  ax = (int16_t)((uint16_t)b[0] | ((uint16_t)b[1] << 8));
  ay = (int16_t)((uint16_t)b[2] | ((uint16_t)b[3] << 8));
  az = (int16_t)((uint16_t)b[4] | ((uint16_t)b[5] << 8));
  return true;
}

// ---- Gravity -> canvas rotation ----------------------------------------
// Canvas rotation 0 is the panel's native upright orientation (MADCTL 0xA0).
// The four macros map the dominant in-plane gravity direction to the canvas
// rotation that keeps the UI upright.  Calibrated on the Waveshare 2.16
// board (QMI8658 @ 0x6B, ±4g):
//   gravity +Y -> rotation 0
//   gravity +X -> rotation 1
//   gravity -Y -> rotation 2
//   gravity -X -> rotation 3
// If the IMU mounting changes, rotate the board into four positions and
// update these four values.
#ifndef BUDDY_GRAV_ROT_POS_X
#define BUDDY_GRAV_ROT_POS_X 1
#endif
#ifndef BUDDY_GRAV_ROT_NEG_X
#define BUDDY_GRAV_ROT_NEG_X 3
#endif
#ifndef BUDDY_GRAV_ROT_POS_Y
#define BUDDY_GRAV_ROT_POS_Y 0
#endif
#ifndef BUDDY_GRAV_ROT_NEG_Y
#define BUDDY_GRAV_ROT_NEG_Y 2
#endif

// At ±4g range QMI8658 reports 8192 LSB per g.  Require at least ~0.6g on
// the dominant in-plane axis AND that it be >1.5x the other axis, so a
// board lying/tilted on a desk does not pick an arbitrary direction.
constexpr int32_t ORIENTATION_THRESHOLD = 5000;
constexpr unsigned long ORIENTATION_STABLE_MS = 400;

inline int gravityRotation(int16_t ax, int16_t ay) {
  int32_t absx = ax < 0 ? -(int32_t)ax : ax;
  int32_t absy = ay < 0 ? -(int32_t)ay : ay;
  if (absy >= absx) {
    if (absy < ORIENTATION_THRESHOLD || absy * 2 < absx * 3) return -1;
    return ay > 0 ? BUDDY_GRAV_ROT_POS_Y : BUDDY_GRAV_ROT_NEG_Y;
  }
  if (absx < ORIENTATION_THRESHOLD || absx * 2 < absy * 3) return -1;
  return ax > 0 ? BUDDY_GRAV_ROT_POS_X : BUDDY_GRAV_ROT_NEG_X;
}

struct GravityFilter {
  int pending = -1;
  unsigned long pendingSince = 0;
};

// Returns the new canvas rotation after the candidate has been stable for
// ORIENTATION_STABLE_MS, or -1 when nothing should change yet.
inline int filterGravityRotation(GravityFilter& f, int current,
                                 int16_t ax, int16_t ay, unsigned long now) {
  int candidate = gravityRotation(ax, ay);
  if (candidate < 0 || candidate == current) {
    f.pending = -1;
    return -1;
  }
  if (candidate != f.pending) {
    f.pending = candidate;
    f.pendingSince = now;
    return -1;
  }
  if (now - f.pendingSince < ORIENTATION_STABLE_MS) return -1;
  f.pending = -1;
  return candidate;
}

}  // namespace BuddyImu
