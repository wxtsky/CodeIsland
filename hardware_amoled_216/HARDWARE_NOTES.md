# ESP32-S3-Touch-AMOLED-2.16 硬件适配笔记

本文件记录 Buddy 固件在 ESP32-S3-Touch-AMOLED-2.16 上的板级信息、驱动要点和踩坑，避免重复检索。

---

## 1. 开发板信息

| 项目 | 参数 |
| --- | --- |
| 板型 | `Waveshare ESP32-S3-Touch-AMOLED-2.16` |
| 主控 | `ESP32-S3R8`（双核 Xtensa LX7，240 MHz） |
| 内存 | 512 KB SRAM + **8 MB PSRAM（OPI）** |
| 存储 | **16 MB NOR Flash** |
| 屏幕 | 2.16 寸 AMOLED，`480×480`，驱动 `CO5300`，`QSPI` |
| 触摸 | `CST9220`（I2C `0x5A` + INT/RST，本固件用于上滑设置界面） |
| 电源管理 | `AXP2101`（I2C，共享总线） |
| IMU | `QMI8658A/C`（I2C + INT，本固件用于四方向重力自动旋转） |
| RTC | `PCF85063ATL`（I2C + INT，本固件未使用） |
| 音频 | `ES8311` Codec + NS4150B 功放（本固件用于待审批语音提醒）；`ES7210` 麦克风 ADC 未使用 |
| 按键 | `KEY3` = GPIO18（10K 上拉，按下接地）；`BOOT` = GPIO0；`PWR` 电源键 |
| USB | 原生 USB（GPIO19/20），支持 USB CDC 串口与下载 |

---

## 2. 引脚定义（本固件实际使用）

### 2.1 AMOLED QSPI

| 信号 | GPIO |
| --- | --- |
| `LCD_SDIO0` | 4 |
| `LCD_SDIO1` | 5 |
| `LCD_SDIO2` | 6 |
| `LCD_SDIO3` | 7 |
| `LCD_SCLK` | 38 |
| `LCD_CS` | 12 |
| `LCD_RESET` | 39 |

### 2.2 按键与 I2C

| 信号 | GPIO | 说明 |
| --- | --- | --- |
| `BTN_PIN` | 18 | 业务键，`INPUT_PULLUP`，低电平按下 |
| `IIC_SDA` | 15 | 板载共享 I2C（AXP2101/触摸/IMU/RTC/Codec） |
| `IIC_SCL` | 14 | 板载共享 I2C |

> `Wire.begin(15, 14)` 只是按官方示例初始化共享 I2C 总线，本固件不访问任何 I2C 设备。不要把这些引脚再分配给其它用途。

### 2.3 其它板载外设（未使用）

| 外设 | 引脚 |
| --- | --- |
| 触摸 `TP_INT` / `TP_RST` | 11 / 40 |
| IMU `QMI_INT1` / `QMI_INT2` | 17 / 21 |
| RTC `RTC_INT` | 13 |
| SD `CMD/CLK/D0/CS` | 1 / 2 / 3 / 41 |
| 音频 `BCLK/LRCK/DIN/MCLK/DOUT` | 9 / 45 / 10 / 42 / 8 |
| 功放使能 `PA_CTRL` | 46 |
| 串口 `U0TXD/U0RXD` | 43 / 44 |

---

## 3. Arduino 环境

### 3.1 版本要求

| 组件 | 版本 | 说明 |
| --- | --- | --- |
| Arduino-ESP32 | **3.3.11** | 不要用 4.0.0：旧版 `BLEDevice` BLE API 已被移除 |
| GFX Library for Arduino | **≥ 1.7.0** | 1.6.4 与 Arduino-ESP32 3.3.11 的 SPI API 不兼容 |
| Adafruit 系列 | 不需要 | AMOLED 工程不依赖 Adafruit_GFX / ST7789 |

> 微雪文档写的是 GFX 1.6.4 + Arduino-ESP32 3.3.11，但他们示例包内是打过补丁的库；从 Arduino 库管理器安装的官方 1.6.4 会报 `spiFrequencyToClockDiv` 参数错误。用 1.7.0 即可。

### 3.2 开发板设置（Arduino IDE → Tools）

| 选项 | 推荐值 |
| --- | --- |
| Board | **ESP32S3 Dev Module** |
| USB CDC On Boot | **Enabled** |
| CPU Frequency | **240 MHz** |
| Flash Size | **16 MB (128 Mb)** |
| PSRAM | **OPI PSRAM** |
| Partition Scheme | **16M Flash (3MB APP/9.9MB FATFS)** |
| Upload Speed | 921600（失败时 460800） |

---

## 4. 显示驱动要点

### 4.1 初始化顺序

```cpp
Arduino_DataBus* bus = new Arduino_ESP32QSPI(
  LCD_CS, LCD_SCLK, LCD_SDIO0, LCD_SDIO1, LCD_SDIO2, LCD_SDIO3);

Arduino_CO5300* panel = new Arduino_CO5300(
  bus, LCD_RESET, 0 /* rotation */, 480, 480, 0, 0, 0, 0);

Wire.begin(IIC_SDA, IIC_SCL);
panel->begin(80000000);       // 80 MHz QSPI（实测稳定；40 MHz 时约 13.3 FPS）
bus->writeC8D8(0x36, 0xA0);   // 面板方向，官方示例固定值
```

- `Arduino_CO5300` 走 QSPI，不能用 Adafruit_ST7789 或普通 `SPI.begin()` 驱动。
- `0xA0` 是微雪所有 CO5300 示例使用的 `MADCTL`。如果装壳后画面上下颠倒，改成 `0x60`；如果红蓝颜色颠倒，改成 `0xA8`（置 BGR 位）。
- 面板没有背光 GPIO；亮度用 `panel->setBrightness(0..255)`（命令 `0x51`）。

### 4.2 双缓冲画布

```cpp
canvas = new BuddyHDCanvas(480, 480, panel);  // 继承 Arduino_Canvas，高清渲染层
canvas->begin(GFX_SKIP_OUTPUT_BEGIN);        // 面板已 begin，跳过重复初始化
gfx = canvas;                                // 吉祥物代码统一通过 gfx 绘制

// 每帧
canvas->flush();                             // 460800 字节经 QSPI 推给面板
```

- 画布必须放在 **PSRAM**：`480 × 480 × 2 = 460800` 字节，内部 SRAM 放不下。Arduino-ESP32 在 PSRAM 开启时，大块 `aligned_alloc` 会落到 PSRAM。
- 启动日志会打印 `Canvas buffer: 460800 bytes (PSRAM: yes)`；若不是，先检查 PSRAM 设置。
- `Arduino_Canvas` 的 `setRotation(0/2)` 只改绘制坐标，不重写面板 `MADCTL`；Mac 端“朝上/朝下”通过它实现。
- `BuddyHDCanvas` 记录上一帧实际绘制区域（脏矩形），黑色 `fillScreen()` 只清除该区域而不是 memset 全部 460800 字节；旋转变化或首次清屏时仍全屏清除。

### 4.3 帧率

- 全屏 480×480 RGB565 每帧 460800 字节，QSPI 初始化为 **80 MHz**（实测稳定），但 CPU 还要做 FIFO 转换；面板 flush 实测约 49–50 ms/帧。
- 目标 **15 FPS**（`BUDDY_FPS_ACTIVE`），高清渲染上板实测 **14.8–15.1 FPS**（渲染约 13–14 ms，其中脏区清屏约 8 ms、吉祥物约 3 ms、文字/信息约 1.5–2.5 ms）；Sleep/Onboard 10 FPS。
- 全屏 `memset` 清屏在 PSRAM 上约 12.8 ms，会把帧时间推到 68 ms 以上掉到 ~14 FPS；因此 `BuddyHDCanvas` 用脏矩形清屏，把渲染压回 ~13–14 ms。
- Demo 自动轮播为 **5 秒/场景**（`AUTO_CYCLE_MS`，约 20 秒/只吉祥物）；短按 KEY3 可立即切下一只。若觉得慢/快，直接改这个宏。
- AMOLED 在极低亮度（约 `< 20/255`）可能出现 PWM 调光闪烁；若遇到，调高 `BUDDY_IDLE_BRIGHT` / `BUDDY_SLEEP_BRIGHT`。
- 调试/测帧率：在 sketch 顶部临时 `#define BUDDY_START_IN_DEMO 1`，可跳过二维码直接进 Demo；测完删除即可。

### 4.4 重力感应四方向自动旋转

- QMI8658 位于共享 I2C（地址 `0x6B`），只启用加速度计：±4g、125Hz、LPF 模式 0。
- 驱动是自包含的最小实现 `qmi8658_gravity.h`，不依赖 SensorLib；每 50ms 采样一次。
- 判据：主轴分量 ≥ `5000`（约 0.61g）且主轴 > 1.5× 次轴；候选方向稳定 `400ms` 后才切换，避免平放/斜放时乱转。
- 已实机标定的映射：`+Y → 0`、`+X → 1`、`-Y → 2`、`-X → 3`；旋转通过 `canvas->setRotation()` 实现，480×480 方形布局旋转后不变形。
- Mac 端“朝上/朝下”设置会在重力方向基础上再叠加 180°。
- 关闭自动旋转：在 sketch 顶部把 `BUDDY_AUTO_ROTATE` 改为 `0`，即退回仅使用 Mac 端朝上/朝下。

### 4.5 待审批语音提醒

- 硬件：ES8311（I2C `0x18`）+ NS4150B 功放；I2S `MCLK=42 / BCLK=9 / LRCK=45 / DOUT=8 / DIN=10`，功放使能 `PA_CTRL=46`（高电平开）。
- 音频格式：I2S 必须用官方示例的 **16 kHz**（MCLK 4.096 MHz，16-bit，双声道槽）。实测 **8 kHz 配置在本板不出声**，不要改回 8 kHz。
- 语音片段（`voice_clips.h`）：8 kHz / 16-bit 单声道 PCM，播放时 2 倍线性上采样到 16 kHz 并复制到左右声道；内容为“您有 + Agent 名 + 待审批请求”，覆盖 24 个 sourceId（16 只吉祥物 + 8 个 stand-in），名字用 Samantha 英文发音、前后缀用 Tingting 中文发音。
- 重新生成片段：`scripts/generate_voice_clips.sh`（macOS `say` + `afconvert` + python3），生成约 287 KB PCM，编译进固件约 300 KB。
- 播放：独立 FreeRTOS 任务 `buddy_voice`（core 0，队列长度 4），只有播放期间拉高 PA；不阻塞 15 FPS 显示循环。PA 拉高后先等 30ms 并写约 96ms 静音预卷（pre-roll），避免功放/I2S 启动延迟吞掉开头“您”字。
- 触发逻辑（`buddy_core.h` 的 `buddyCheckApprovalVoice`）：
  - `statusId == 3` 的 `非 3 → 3` 边沿立即播报；
  - 状态持续为 3 时，若工具名变化（非空）且距上次播报 > 3 秒，视为新审批再次播报；
  - 状态持续为 3 时，每 30 秒重复提醒（`BUDDY_VOICE_REMINDER_MS`）；
  - 断开/退出 AGENT 后重置；Mac 端心跳重复帧不会重复播报；
  - AntiGravity 的 display-only 审批同样会播报。
- 开关与音量：sketch 顶部 `BUDDY_VOICE_ENABLED 0` 可整体关闭语音（省约 300 KB Flash）；`AUDIO_VOLUME`（0–100，默认 80）是初始音量。运行时可在上滑设置界面里切换语音开关和调音量，保存在 NVS 的 `voice` / `vol`。

### 4.6 触摸与上滑设置界面

- 触摸芯片 CST9220：I2C `0x5A`，`TP_INT=11`、`TP_RST=40`，使用 `SensorLib` 的 `TouchDrvCST92xx`（官方示例同样使用）。初始化：`setMaxCoordinates(480,480)`、`setSwapXY(true)`、`setMirrorXY(true,false)`，与画布旋转 0 的 UI 坐标一致。
- 触摸坐标按当前画布旋转（`tftRotationForBuddyOrientation`，含重力旋转 + Mac 180°）映射回逻辑坐标：rot0 `(x,y)`、rot1 `(y,479-x)`、rot2 `(479-x,479-y)`、rot3 `(479-y,x)`；因此四方向旋转后仍可上滑/点击。
- 每 20ms 轮询一次触摸；上滑判定：水平位移 <140px、向上 >70px、时长 <1.2s，打开 Settings 覆盖层。覆盖层由 `buddyDisplayPresent()` 在 flush 前绘制在画布上；`buddySettingsOpen` 会让核心保持 15 FPS 与活动亮度。
- Settings 控件（逻辑坐标 480×480）：Voice 开关（右侧 ON/OFF）、Volume `−`/`+`（步进 10，范围 0–100）、Brightness `−`/`+`（步进 10，范围 10%–100%）、Close 按钮；点击 Close 或向下滑（>70px）关闭。
- 持久化：`voice`（bool）、`vol`（uint8）、`bright`（uint8，由 `buddy_core.h` 的 NVS 防抖保存）；重启后自动恢复。调整亮度时设置 `nvsDirty=true`，核心会平滑过渡到新亮度。

### 4.7 高清字体与矢量渲染（`BUDDY_HD_UI`）

- sketch 顶部定义 `BUDDY_HD_UI 1`；`hardware/buddy_gfx.h` 据此把 `BuddyCanvas` 切换为 `BuddyHDCanvas`，C6 不定义该宏，仍用 Adafruit `GFXcanvas16` 与原 6×8 点阵字体，行为/布局完全不变。
- `buddy_hd_canvas.h`：继承 `Arduino_Canvas`，隐藏基类的 `fillRect/fillRoundRect/fillCircle/fillTriangle/drawLine/fillScreen` 及文字接口：
  - `fillRect`：`w<10 || h<10` 时保持像素精确（QR 模块、图标、热力图、状态点等）；其余自动画成带竖向柔和渐变（顶部 +10%、底部 -16%）的抗锯齿圆角矩形（圆角半径 `min(w,h)×0.22`，上限 18px）。
  - `fillRoundRect`：按指定半径绘制抗锯齿圆角渐变矩形。
  - `fillCircle`：按行解析求内/外弦长，内部整行填充、仅边缘 1–2 像素做距离抗锯齿，带竖向渐变。
  - `fillTriangle` / `fillTriangleGradient` / `fillTriangleGradient3`：边上距离场抗锯齿，行内增量求边界；三档渐变用于 AntiGravity 的蓝→粉→橙三角形。
  - `fillConvexPolygon`：凸多边形半平面距离场抗锯齿，用于旋转手臂（替代两个三角形拼接的接缝）。
  - `drawLine`：距离场抗锯齿，默认 2px 宽；Dex 的 `>` 终端提示用宽线条绘制。
  - `drawAlphaBitmap`：4bpp alpha 位图着色叠加，用于 24×24 HD 工具图标。
- 字体（`buddy_hd_fonts.h`，约 313 KB 二进制，由 `scripts/generate_hd_fonts.py` 从 `assets/fonts/Nunito-Variable.ttf` 生成）：
  - 仅 ASCII 0x20–0x7E，Nunito 可变字体按字号选字重；4bpp alpha（16 级抗锯齿），每行按字节对齐（高半字节在前）。
  - `textSize 1..8` 对应 em 18/21/26/32/40/54/64/76 px，行高 26/30/37/45/56/75/88/104 px；字重 Semibold/Semibold/Bold/Bold/ExtraBold/ExtraBold/Black/Black。
  - `buddy_core.h` 的居中/标签/工具名宽度全部改用 `buddyTextWidth()`，C6 返回原始的 `strlen×6×size`，AMOLED 返回真实字形步进。
  - 只有 `y < 120` 的顶部标题绘制 2px 黑色投影（会被跳跃吉祥物遮挡）；底部信息/引导页/配对页/设置页在纯黑背景上，跳过投影节省渲染时间。
- 图标（`buddy_hd_icons.h`，由 `scripts/generate_hd_icons.py` 用 Pillow 4× 超采样后 LANCZOS 缩小生成）：Terminal/File/Web/Agent/Search 五个 24×24 4bpp alpha 图标，以当前强调色着色，拼在工具名左侧。
- 吉祥物平滑化：公共宏 `BUDDY_HD_UI` 下，`mascot_common.h` 的 `fillRotatedRect` 改用 `fillConvexPolygon`、`drawBang` 改用高清字体 `!`；Buddy/OpenCode/Dex/Qoder/AntiGravity/WorkBuddy/Copilot 的像素切片或方块拼接造型在 HD 分支改为圆角矩形/圆形/云朵圆角组合/三档渐变三角形/圆角耳机壳+屏幕，C6 保留原实现。
- 预览/迭代：字体与图标脚本仅重新生成资源时需要 Python 3 + Pillow；正常 `arduino-cli compile` 不需要 Python。字体来源 Nunito（SIL OFL 1.1，许可证见 `assets/fonts/OFL.txt`）。

---

## 5. UI 布局

吉祥物画布固定为屏幕中部的 **480×256** 区域（`y = 92..348`），底部约 132 px 留给放大后的高清文字：

```
┌──────────────────────────────┐  y=0
│  状态点 / 设备名 · 模型         │  顶部约 0..60
│        （动画余量）            │  60..92
├──────────────────────────────┤  y=92
│                              │
│        吉祥物 480×256         │
│                              │
├──────────────────────────────┤  y=348
│  工作区 / 统计 / 工具名         │  底部约 132 px
│  时间线 / 操作提示 / 热力图      │
└──────────────────────────────┘  y=480
```

- 15×10、16×16、16×14 等不同视口会按 `480×256` 区域自动缩放；16×16 的精灵约 256×256，15×10 的精灵约 384×256。
- 布局宏（`hardware_amoled_216.ino`）按 HD 字体行高排布：头部名称 size2（em21）y=10，无模型名称 size4（em32）y=4；底部工作区 size2 y=352、工具名 size3（em26）y=388（Alert 态 y=382）、统计 size2 y=382、时间线 size1（em18）y=412 步进 26 最多 2 行、操作提示 size2 y=416/446、热力图 y=472；配对/引导页已按新字号重新排布并留出底部边距。
- 引导页二维码 scale=6（198×198，白色静区用 `fillRectHard` 保持直角与精确边界），标题 size6（em54）y=6。
- 吉祥物内部的 `z`、`?`、`!` 字符按当前视口比例动态缩放（`buddyTextScale()`），映射到高清字号；`!` 直接由高清字体绘制。
- 工具图标为 24×24 4bpp alpha 矢量风格图标（`BUDDY_ICON_SCALE = 3` 对应 24px；图标数组固定 24×24）。
- 跳跃/呼吸位移在 AMOLED 上按 `BUDDY_ANIM_DY_SCALE = 0.6` 收敛，既保留动画弹性，又避免长天线/高精灵频繁顶出屏幕。
- Alert/Question 的极端跳跃帧仍可能越过余量到达屏幕顶部（这是原作动画的一部分），顶部名称在吉祥物之后绘制并带 2px 黑色投影，保证可读。若希望完全避免，可减小 `BUDDY_MASCOT_AREA_H` 或调整对应吉祥物的跳跃关键帧。

布局宏都在 `hardware_amoled_216/hardware_amoled_216.ino` 顶部，想微调文字位置直接改宏即可，不需要动共享核心。

---

## 6. 烧录与下载模式

1. 用 USB-C 数据线接板子（原生 USB，macOS 免驱）。
2. Arduino IDE 选择 `/dev/cu.usbmodem*`。
3. 正常点 Upload；若卡在 `Connecting...`：
   1. 按住 **BOOT**（GPIO0）
   2. 点按 **RST / CHIP_PU**
   3. 松开 **BOOT**
   4. 重新 Upload

> 板子出厂固件可能是微雪演示程序，首次烧录前建议先确认串口能正常输出。烧录后如果屏幕全黑、串口有启动日志，优先检查 PSRAM / Flash Size / 分区方案。

---

## 7. 最小自检顺序（推荐新板先跑）

1. 串口 115200，确认能看到 `Board: Waveshare ESP32-S3-Touch-AMOLED-2.16`。
2. 确认 `PSRAM: yes` 与 `Canvas buffer: 460800 bytes`。
3. 确认 `CO5300 begin()` 成功（否则会打印 `FATAL: CO5300 begin() failed`）。
4. 屏幕应显示引导页（Buddy 标题 + 二维码 + `Buddy-XXXXXX`）。
5. 长按 KEY3 进入 Demo，确认 16 只吉祥物轮播、无花屏/撕裂。
6. 再与 macOS 端配对。

---

## 8. 已知差异 / 后续可做

- **AntiGravity 审批是 display-only**：CodeIsland 只镜像 `waitingApproval`，不把它的审批放进 `permissionQueue`，因此 Buddy 发 `0xF0` 会被 Mac 以 `Ignored ... permission queue is empty` 丢弃。当前固件在 AntiGravity 待审批时把提示改为 `Press KEY3 / Open AntiGravity`，短按发送 focus 请求把 AntiGravity 窗口带到前台，批准动作需在 AntiGravity 应用内完成。
- 触摸已用于上滑设置界面（语音开关/音量/亮度）；后续可扩展触摸审批、滑动场景切换等。
- IMU 目前只用于屏幕四方向自动旋转：还可以做摇一摇切换吉祥物、敲击唤醒等。
- AXP2101 未接入：可以显示电池电量、充电状态，做低电量降亮度。
- RTC 未接入：可以显示本地时间，替代 Mac 下发的 0xF6 小时提示。
- 音频目前用于待审批语音提醒；ES7210 麦克风未接入，可做唤醒/录音，ES8311 还可扩展提示音/庆祝音效。

---

## 9. 实机验证记录（2026-12-15）

- 板子：ESP32-S3 QFN56 rev v0.2，8 MB PSRAM，16 MB Flash
- 启动：`PSRAM: yes`、`Canvas buffer: 460800 bytes`、`MADCTL=0xA0`、free heap 约 224 KB
- BLE：`Buddy-1B5BF8`，服务 UUID 正确；Mac 连接、`Pair?`、KEY3 确认、保存 host 全部通过
- AGENT：实时收到 `AntiGravity waitApproval`、`OpenCode processing`，workspace `AI-SOTA2`
- 帧率：Onboard 10 FPS，Demo 约 15.6 FPS，Agent 约 15.2 FPS（80 MHz QSPI）
- Demo：5 秒/场景，16 只吉祥物轮播正常
- 显示：二维码、吉祥物、颜色/方向正常，无花屏/闪点（用户确认）
- 按键：1ms 采样；短按批准、长按拒绝。AntiGravity 的审批经 Mac 日志确认为 display-only（`permission queue is empty`），固件改为短按 focus 请求；实测短按可打开 AntiGravity 窗口。
- 重力旋转：QMI8658 四方向自动旋转实机验证通过（四个方向界面均保持正向）；平放/斜放不误触发。
- 语音提醒：ES8311 + NS4150B 在 16 kHz I2S 下实测可播报“您有 Claude 待审批请求”；8 kHz 配置在本板无声（官方 16 kHz 示例正常），因此最终采用 16 kHz + 8 kHz 片段 2× 上采样；播放前 30ms PA 等待 + 96ms 预卷，避免开头“您”被吞。
- 触摸/设置界面：CST9220 初始化成功；实测上滑打开 Settings，Volume 80→50、Brightness 80%→70%、Close 均生效并写入 NVS；重启后恢复 brightness=70%、volume=50。高清版 Settings 控件重新排版后（Voice 300,120,152×64；Volume/Brightness ± 190/360,222/326,80×64；Close 160,414,160×56）需再实机确认一次点击命中。
- 高清渲染：主机端预览工具核对设置页/引导页/配对页/三个 Agent 场景及 16 只吉祥物三状态；上板后 `arduino-cli compile` AMOLED 1,410,143 字节（44%）、C6 880,694 字节（27%，未受影响）；启动日志 `TOUCH ready / IMU ready / ES8311 ready / Canvas buffer 460800 (PSRAM: yes)`；运行日志 OpenCode/AntiGravity 实时帧 `fps=14.8–15.1`，堆内存约 201,956 字节，无花屏/崩溃。

### NimBLE 启动日志说明

启动时可能看到：

```
E (1896) NimBLE: ble_store_config_write_local_irk rc=27
E (1897) NimBLE: ble_store_util_status_rr rc=17
```

这是 NimBLE 未启用持久化绑定存储时的常见日志，不影响 BLE 广播、连接和应用层配对；实机已验证可正常连接与配对。

---

## 10. 参考资料

- 产品文档：<https://docs.waveshare.net/ESP32-S3-Touch-AMOLED-2.16/>
- Arduino 开发：<https://docs.waveshare.net/ESP32-S3-Touch-AMOLED-2.16/Arduino/>
- 示例程序（GitHub）：<https://github.com/waveshareteam/ESP32-S3-Touch-AMOLED-2.16>
- 原理图：<https://www.waveshare.net/w/upload/1/14/ESP32-S3-Touch-AMOLED-2.16-Schematic.pdf>
- GFX Library for Arduino：<https://github.com/moononournation/Arduino_GFX>

---

最后更新：2026-12-15
