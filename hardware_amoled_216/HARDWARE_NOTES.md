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
- `BuddyHDCanvas` 记录上一帧实际绘制区域（脏矩形），黑色 `fillScreen()` 只清除该区域而不是 memset 全部 460800 字节；旋转变化或首次清屏时仍全屏清除。`setRotation()` 现在无条件要求全屏清除。
- 旋转/重力方向变化时，`applyBuddyScreenOrientation()` 置位 `hdBuddyForceFullRedraw`：下一帧核心重新全清并强制仪表盘重绘标题/面板/按钮（清除静态缓存），避免旧方向内容残影或面板缺失。- `BuddyHDCanvas::fillSpan()` 在 rotation 1/3 时改为逐像素写色并移动指针（`*p = color; p += _height` / `p -= _height`），修复此前 `*p += _height` 误改像素值导致横屏图像/文字完全错乱的问题；rotation 0/2 原逻辑不变。

### 4.3 帧率

- 全屏 480×480 RGB565 每帧 460800 字节，QSPI 初始化为 **80 MHz**（实测稳定），但 CPU 还要做 FIFO 转换；面板 flush 实测约 49–50 ms/帧。
- 目标 **15 FPS**（`BUDDY_FPS_ACTIVE`），仪表盘上板实测活动场景约 **14.3–15.0 FPS**（Agent 切换/数据变更帧偶有单帧波动）；Sleep/Onboard 10 FPS。
- 全屏 `memset` 清屏在 PSRAM 上约 12.8 ms；仪表盘面板/文字每帧重绘也会让帧率掉到 ~12 FPS。最终方案：
  - 吉祥物列画布裁剪到 `274×410`，每帧只清除并重绘这一列（约 112K 像素）；
  - 顶部标题区与右侧面板按内容哈希缓存，只在当前轮播 Agent 的模型/状态/工具/工作区/统计/详情/最近工具/额度变化或每 5 秒切换 Agent 时重绘；
  - 按 Agent 缓存槽位只在一次 BLE flush 的关键节点提交（quota 帧尾或下一条 agent 帧前），避免分段的富文本/模型帧造成多次半成品重绘；
  - `fillSpan` 在旋转 0 下使用 32/64-bit 宽写提升 PSRAM 填充带宽；
  - 模式切换、设置覆盖层关闭后强制全清并重绘面板。
- 设置覆盖层打开时核心跳过底层场景渲染，只画 settings 覆盖层，保持响应速度。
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
- **左右滑切换 Agent**：AGENT 模式下水平位移 >70px、纵向 <60px、时长 <1.2s 时，左滑调用 `buddyCarouselSwipe(+1)`、右滑 `buddyCarouselSwipe(-1)`，遍历启用的 sourceId 并重置自动轮播计时（`hdCarouselLastAdvance`）。
- **审批触摸操作**：`hdBuddyApprovalActionsVisible()` 仅在当前轮播 Agent 与实时 BLE source 一致且 status 3/4 时返回 true；吉祥物列底部弹出 action sheet（x=6..268, y=396..472，按钮 y=404..462）：
  - 普通审批：两个按钮左 `Allow`（绿，发 `0xF0`）、右 `Deny`（红，发 `0xF1`），按钮宽度 `(250-12)/2=119`。
  - AntiGravity（source 12）display-only 审批：单个 `Open AntiGravity`（琥珀色，发 sourceId=12 的聚焦通知）。
  - 提问：左 `Open`（蓝，发 sourceId 聚焦通知）、右 `Skip`（灰，发 `0xF2`）。
  - `buddyHandleApprovalTouch(x,y)` 使用与绘制相同的 `hdApprovalButtonRect()` 命中区域；物理 KEY3 的短按/长按逻辑保持不变。
- 每 20ms 轮询一次触摸；上滑判定：水平位移 <140px、向上 >70px、时长 <1.2s，打开 Settings 覆盖层。覆盖层由 `buddyDisplayPresent()` 在 flush 前绘制在画布上；`buddySettingsOpen` 会让核心保持 15 FPS 与活动亮度。
- Settings 主页控件（逻辑坐标 480×480）：Voice（按钮 `300,100,152×56`）、Volume `−`/`+`（`190/360,172,80×56`）、Brightness `−`/`+`（`190/360,244,80×56`）、Agents 入口（`190,316,250×56`，显示 `24 / 24` 等启用计数）、Close（`160,400,160×56`）；点击 Close 或向下滑关闭。
- **Agents 配置页**（点 Agents 入口进入）：顶部 `Agents` 标题 + `Tap to toggle - N of 24 enabled`；中部 2 列 × 12 行共 24 个 Agent 复选框（源 id 0..23，名称来自 `nameForSource`，行坐标左列 `x=16`、右列 `x=248`，`y=76 + row*25`，点击整行约 222×24 区域切换）；启用为绿色圆角方块+白色对勾，禁用为深灰空框且文字变暗。底部 `All On`（`24,404,200×52`）一键全选，`Back`（`256,404,200×52`）返回主页；再次向下滑直接关闭整层设置。
- 持久化：`voice`（bool）、`vol`（uint8）、`bright`（uint8，由 `buddy_core.h` 的 NVS 防抖保存）、`agents`（uint32 位掩码，默认 `0xFFFFFF` 全选）；重启后自动恢复。调整亮度时设置 `nvsDirty=true`，核心会平滑过渡到新亮度。
- 代理过滤逻辑（`buddy_core.h`）：`buddyAgentMask`/`isAgentEnabledById`；`nextEnabledMascot`/`firstEnabledMascot` 用于 Demo 自动轮播（5s）与短按切下一只；`buddyOnAgentMaskChanged` 在设置切换后校正当前显示/轮播索引。BLE 收到禁用 sourceId 的 agent 帧时置 `bleSessionInfoSuppressed=true` 并丢弃该帧，随后同一会话的 0xFC/0xF9/0xFA/0xF8/0xF7/0xFB/0xF5/0xEE 帧也被抑制（0xFE/0xFD/0xF6/0xED 等全局帧继续处理）；若此前没有已显示的允许 Agent，回退为第一个启用的吉祥物空闲态。Settings 页禁止把 id 0–15 的吉祥物全部关掉。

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

### 4.8 扩展 BLE 信息与 HD 仪表盘

- **能力握手（向后兼容）**：固件在配对接受通知 `0xE0` 之前先发一条通知 `[0xE3, 0x01]`（`CAPABILITY_RICH_INFO`）。旧 Mac app 的 `BuddyUplinkEvent` 会忽略未知 opcode；新 Mac `ESP32BridgeManager` 记录 `firmwareCapabilities`，仅当 bit0 置位时才发送 `0xEE` / `0xED` 扩展帧，因此新 app 连接旧固件不会污染旧固件的 agent 帧解析。
- **完整模型 / 活动详情 / 完整工作区（`0xEE` 分段文本帧）**：`[0xEE, fieldId, segIdx, segLen(≤16), bytes...]`，字段 0=model（最长 48B）、1=activity detail（64B）、2=workspace（40B）。Mac 端用 `BuddyDeviceText.asciiSafe` 折叠换行/非 ASCII、按 16B 分段发送；空值发送 `segIdx=0,len=0` 清除。固件为 HD 板单独维护 `bleModelFull` / `bleActivityDetail` / `bleWorkspaceFull`（带段序校验），旧 `0xF9`/`0xFC` 短帧只保留给 C6 布局使用。
- **完整模型格式**：`esp32FullModelLabel` 使用 `ModelLabel.displayName` 并追加 ASCII 形式的 effort，例如 `deepseek-v4.1-flash`、`gemini-3-pro-preview (high)`、`Opus 5.5 1M (xhigh)`；旧 `shortModelName`（`gemini`/`flash`）只作为 `0xF9` 兼容帧和模型缺失时的回退。
- **订阅额度帧（`0xED`）**：`[0xED, provider, count, (percent, resetMinHi, resetMinLo)×count, labelLen, label]`；provider 0=Claude 固定 3 槽（5H / 7D / 7D scoped，`label` 为 scoped 模型名如 Opus/Fable），provider 1=Codex 固定 2 槽（5H / 7D，`label` 为套餐名如 plus/pro）。`percent=0xFF` 表示不可用，`resetMinutes` 为距重置分钟数（0 表示未知/已重置）。Mac 端在每次 flush（心跳默认 5s）时发送两家快照；不可用发送哨兵，固件据此清除旧数据。额度依赖 Mac 端已有的 Claude Quota / Codex rate limits 数据源（设置开启后才有值）。
- **Agent 活动详情**：Mac 端 activity 字段优先取 `toolDescription`，否则 `sessionTitle`；等待审批时取审批工具描述；等待回答时取问题 header（secret 问题使用占位符）。
- **HD 仪表盘** (`buddy_dashboard.h`) + **Agent 轮播** (`buddy_core.h`)：
  - 顶部：连接状态点（圆心 `28,21`）、当前轮播 Agent 名（x=46, y=4，size3 自动缩放）、状态胶囊（右边缘距屏右 46px、y=8，IDLE/THINKING/RUNNING/APPROVAL/QUESTION/DEMO）、完整模型行（x=46, y=30，size2 自动缩放/截断）。左右各缩进 46px 是为了避开 AMOLED 屏幕圆角，防止顶角文字显示不全；状态只在右上角胶囊显示，右侧面板不再重复 `THINKING` 等状态文字。
  - **Agent 驱动轮播**：`hdAgentCarouselTick(now)` 每 `BUDDY_AGENT_CAROUSEL_MS`（5 秒）在启用的 sourceId 0..23 间切换；轮播到某 Agent 时左侧吉祥物（`spriteForSource` + 该 Agent 槽位状态场景）、顶部名称/模型、右侧活动/额度全部同步。BLE 收到 status 3/4（等待审批/回答）时立即 pin 到该 Agent；状态解除后恢复轮播。
  - **按 Agent 缓存槽位**（`AgentSlotState agentSlots[NUM_SOURCE_IDS]`）：BLE 收到每个 sourceId 的快照（status/tool/model/workspace/activity/stats/history）保存在对应槽位；在 quota 帧尾或下一条 agent 帧前提交完整快照，避免分段富文本半边状态；`AGENT_SLOT_STALE_MS=60000` 未刷新视为空闲，显示 `No active session`。
  - 右侧 `194×410` 面板：
    - 当轮播到 Claude（source 0）且 Claude 额度有数据，或 Codex（source 1）且 Codex 额度有数据时：上方为紧凑活动区（TOOL/WORKSPACE/统计/分隔线/活动详情 2 行/最近工具 2–3 条），下方为对应 provider 的额度区（标题 + 5H/7D/7D 模型行、重置倒计时、百分比、进度条，Codex 右侧显示套餐大写名）。等待审批/回答时在活动区显示操作提示，额度区仍保留。
    - 其他 Agent，或当前 Agent 对应 provider 无数据（如无 Claude 订阅）：不显示额度区，也不出现 `No quota data`；活动区占满高度（TOOL/WORKSPACE/统计/分隔线/DETAIL 最多 3 行/RECENT 最多 4 条）。
  - 左侧吉祥物列 `274×410`（`x=0,y=66`），吉祥物按宽度/高度自适应居中；`BuddyHDCanvas::setClipRect` 将其限制在左侧列内。
  - 面板/标题缓存按 FNV-1a 哈希比较字段内容；缓存不重绘时只清理/重绘吉祥物列；模式切换、设置层关闭、数据或轮播 Agent 变化时重绘对应区域。

---

## 5. UI 布局

AMOLED 主画面采用三区仪表盘：

```
┌──────────────────────────────┐  y=0
│ ● Agent 名            [状态]  │  顶部 0..66
│ 完整模型名 (effort)            │
├──────────────────┬───────────┤  y=66
│                  │ ACTIVITY  │  整屏按启用的 Agent 轮播（5s）：
│                  │ TOOL      │  左侧吉祥物 + 名称/模型 +
│   吉祥物 274×410  │ WORKSPACE │  右侧活动详情同步切换
│   （左侧裁剪列）    │ 统计       │
│                  │ DETAIL    │  右侧面板 194×410
│                  │ RECENT    │  仅当该 Agent 是 Claude/Codex
│                  │ ──────────│  且有对应额度数据时，下方
│                  │ CLAUDE/CODEX 额度区 │  显示该 provider 额度区
└──────────────────┴───────────┘  y=476
```

- 布局宏（`hardware_amoled_216.ino`）：`BUDDY_MASCOT_AREA_X=0, Y=66, W=274, H=410`；15×10、16×16、16×14 等视口在该列内自动缩放；吉祥物绘制通过 `setClipRect` 裁剪，跳跃/天线不会覆盖标题。
- 配对页、Onboarding 页（QR scale=6）、Settings 覆盖层仍为全屏页面，沿用 HD 字体布局（标题 size6/5、按钮 size3、说明 size1/2）。
- C6 仍沿用旧的 480/172 布局宏与原有文字/时间线/热力图位置，不受 AMOLED 仪表盘布局影响。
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
- 高清渲染：主机端预览工具核对设置主页/Agents 页/引导页/配对页、圆角内缩顶栏、Agent 同步轮播页（Antigravity 无额度/Claude+Claude 额度/Codex+Codex 额度/Claude 无订阅无额度区/OpenCode 审批/空槽位/Demo）及 16 只吉祥物三状态；上板后 `arduino-cli compile` AMOLED 1,417,867 字节（45%）、C6 882,696 字节（28%，未受影响）；启动日志 `TOUCH ready / IMU ready / ES8311 ready / Canvas buffer 460800 (PSRAM: yes)`；活动场景实测 `fps≈14.3–15.0`，堆内存约 195,8xx 字节。
- Mac 端模型错位修复：`BuddyDisplayContext` 新增 `session`（待审批/待回答取请求会话；idle 回退仅当 source 与默认吉祥物一致才保留会话），模型/统计/子代理/工具历史/富文本统一取自该会话；`AppStatePrimarySourceTests` 12 项（含 `testESP32ModelDoesNotBorrowDifferentIdleSession`）通过，`ESP32ProtocolTests` 48 项通过。
- Agent 同步轮播实机：NVS 掩码 `agents=0x001402`（仅启用 Codex/OpenCode/AntiGravity）时串口日志依次出现 `[CAROUSEL] -> Codex (#1)`、`OpenCode (#10)`、`AntiGravity (#12)`，每 5 秒切换；等待审批时自动 pin 到 AntiGravity 显示提示；活动场景 `fps≈14.4–14.9`。
- 新增手势/审批触摸：主机端预览核对 `Allow/Deny`、`Open AntiGravity`、`Open/Skip` 三种 action sheet；固件编译通过、已烧录；实际左右滑与点击命中待实机确认（串口会打印 `[CAROUSEL] swipe -> ...` 与 `[TOUCH] action source=... payload=0x...`）。
- 端侧 Agent 过滤：Settings 新增 Agents 页（24 个复选框、All On/Back、NVS `agents` 默认全选），Demo 轮播跳过禁用 Agent，BLE 帧按 sourceId 过滤并抑制同会话元数据；设置/Agents 触控命中待实机点按确认。
- 扩展信息联调：新版 Mac 端（`./build.sh` 产出的 `.build/release/CodeIsland.app`）连接后串口出现 `[BLE] Quota: provider=0 windows=3`、`provider=1 windows=2 label="plus"`；分段时间帧正确重组出完整模型 `deepseek-v4.1-flash`、工作区与活动详情（旧版 app 只发短名 `flash`/`gemini` 时保持兼容回退）；Swift `ESP32ProtocolTests` 48 项通过；仪表盘预览核对 Antigravity/OpenCode/Approval/Idle/Demo 场景。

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
