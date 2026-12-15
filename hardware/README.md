# Buddy — CodeIsland 的硬件桌宠

> 把 macOS 灵动岛上的 AI Coding Agent 状态动画，搬到一颗放在桌上的 ESP32 小屏幕上。

Buddy 是 [CodeIsland](https://github.com/wxtsky/CodeIsland) 的硬件外设功能。Mac 上运行的 CodeIsland 通过蓝牙低功耗（BLE）把当前 AI Coding Agent（Claude / Codex / Gemini / Cursor / Copilot / Trae / Qoder / Factory / CodeBuddy / OpenCode / Kimi / …）的工作状态实时推送给 ESP32，ESP32 在彩屏上播放对应的像素吉祥物动画：

- **空闲（idle）→ Sleep 场景**：吉祥物闭眼休眠
- **处理中（processing / running）→ Work 场景**：吉祥物在敲代码
- **等待批准（waitApproval）→ Alert 场景**：吉祥物呼叫你
- **等待回答（waitQuestion）→ Question 场景**：吉祥物提示你打开问题

未连接 BLE 时，Buddy 会显示引导页（含项目 GitHub 二维码与设备名）；长按按键即可切到 Demo 模式，自动轮播全部 16 只吉祥物。

---

## 1. 选择开发板

> 上手 Buddy 需要一定的动手能力和基本的 AI 使用能力（便于辅助排查问题）。

当前固件适配两款微雪（Waveshare）开发板，业务逻辑完全一致，仅屏幕驱动、引脚和 UI 布局不同。

| 项目 | ESP32-C6-LCD-1.47 | ESP32-S3-Touch-AMOLED-2.16 |
| --- | --- | --- |
| 主控 | ESP32-C6FH4（RISC-V 单核，160 MHz） | ESP32-S3R8（双核 LX7，240 MHz） |
| 内存 / 存储 | 512 KB SRAM / 4 MB Flash | 512 KB SRAM + 8 MB PSRAM / 16 MB Flash |
| 屏幕 | 1.47 寸 IPS，172×320，ST7789（SPI） | 2.16 寸 AMOLED，480×480，CO5300（QSPI） |
| 业务按键 | 板载 `BOOT`（GPIO9） | 板载 `KEY3`（GPIO18） |
| 固件工程 | [`hardware/`](.) | [`hardware_amoled_216/`](../hardware_amoled_216/) |
| 参考价格 | 约 60 CNY | 以官方店铺为准 |

**购买参考（非赞助）：**

- **ESP32-C6-LCD-1.47**
  - 产品页：<https://www.waveshare.com/product/iot-communication/esp32-c6-lcd-1.47.htm>
  - Wiki：<https://www.waveshare.com/wiki/ESP32-C6-LCD-1.47>
- **ESP32-S3-Touch-AMOLED-2.16**
  - 产品页：<https://www.waveshare.net/shop/ESP32-S3-Touch-AMOLED-2.16.htm>
  - 文档中心：<https://docs.waveshare.net/ESP32-S3-Touch-AMOLED-2.16/>

> **关于按键**：
> - C6 板的 `BOOT` 键已被复用为业务按键（GPIO9），无需外接按钮。
> - AMOLED 板使用独立的 `KEY3` 用户键（GPIO18，按下接地），不是 `BOOT`（GPIO0）。屏幕上原本显示 `BOOT` 的提示文字会自动替换为 `KEY3`。

更多板级细节见：

- C6：[HARDWARE_NOTES.md](HARDWARE_NOTES.md)
- AMOLED：[../hardware_amoled_216/HARDWARE_NOTES.md](../hardware_amoled_216/HARDWARE_NOTES.md)

---

## 2. 拉取代码与代码结构

```bash
git clone https://github.com/wxtsky/CodeIsland.git
cd CodeIsland
```

`hardware/` 目录同时存放共享核心和 C6 工程，AMOLED 工程是独立 sketch：

| 路径 | 说明 |
| --- | --- |
| [`hardware/hardware.ino`](hardware.ino) | C6 板级入口：ST7789 初始化、背光 PWM、按键、显示钩子 |
| [`hardware/buddy_core.h`](buddy_core.h) | **共享固件核心**：BLE 协议、配对、场景状态机、全部 UI 绘制 |
| [`hardware/buddy_gfx.h`](buddy_gfx.h) | 画布后端选择（Adafruit / Arduino GFX） |
| [`hardware/mascot_*.h`](.) | 16 只吉祥物的动画绘制函数（C6 像素风；AMOLED 高清矢量渲染） |
| [`hardware_amoled_216/hardware_amoled_216.ino`](../hardware_amoled_216/hardware_amoled_216.ino) | AMOLED 板级入口：CO5300 QSPI 初始化、亮度、按键、显示钩子 |
| [`hardware/HARDWARE_NOTES.md`](HARDWARE_NOTES.md) | C6 引脚 / 上传踩坑笔记 |
| [`hardware_amoled_216/HARDWARE_NOTES.md`](../hardware_amoled_216/HARDWARE_NOTES.md) | AMOLED 引脚 / 驱动 / 烧录笔记 |
| [`hardware/RENDER_OPTIMIZATION.md`](RENDER_OPTIMIZATION.md) | C6 双缓冲渲染优化笔记 |

> 两块板共用 `buddy_core.h` 和 `mascot_*.h`。新增第三块板时，只需再写一个板级 `.ino`，提供 4 个显示钩子并覆盖布局宏即可，不要复制 BLE 协议代码。

---

## 3. 安装 Arduino IDE

到 <https://www.arduino.cc/en/software> 下载 **Arduino IDE 2.x**（macOS Universal 安装包），双击安装即可。

> 偏好 PlatformIO / arduino-cli 的同学可以照搬下方依赖清单，本指南以官方 IDE 2.x 为准。

---

## 4. 添加 ESP32 开发板支持

1. 打开 **Arduino IDE → Settings…**（快捷键 `⌘,`）。
2. 在 **Additional boards manager URLs** 里添加（已有其它链接时用逗号分隔）：

   ```
   https://espressif.github.io/arduino-esp32/package_esp32_index.json
   ```

3. 打开 **Tools → Board → Boards Manager…**，搜索 `esp32`，安装 **"esp32 by Espressif Systems"**。

> **重要：请使用 Arduino-ESP32 3.3.x（推荐 3.3.11），不要用 4.0.0。**
> 4.0.0 移除了本固件使用的旧版 `BLEDevice` / `BLEServer` API，编译会直接报 `BLEDevice.h: No such file or directory`。3.3.11 也是微雪 AMOLED 示例的验证版本。

安装完成后：

- C6：**Tools → Board → esp32** 列表里应能看到 `ESP32C6 Dev Module`。
- AMOLED：应能看到 `ESP32S3 Dev Module`。

---

## 5. 安装依赖库

打开 **Sketch → Include Library → Manage Libraries…**，按下表安装。

### 5.1 ESP32-C6-LCD-1.47

| 库名 | 作者 | 用途 |
| --- | --- | --- |
| `Adafruit GFX Library` | Adafruit | 2D 图形基础库 |
| `Adafruit ST7735 and ST7789 Library` | Adafruit | ST7789 屏幕驱动 |
| `Adafruit BusIO` | Adafruit | 前两者的依赖（IDE 通常会自动提示一起装） |

### 5.2 ESP32-S3-Touch-AMOLED-2.16

| 库名 | 版本要求 | 用途 |
| --- | --- | --- |
| `GFX Library for Arduino` | **≥ 1.7.0** | CO5300 QSPI 驱动 + Arduino_Canvas 双缓冲 |
| `SensorLib` | **≥ 0.3.3** | CST9220 触摸驱动（上滑设置界面） |

> **版本坑**：Waveshare 文档写的是 `GFX Library for Arduino` v1.6.4，但库管理器里的 1.6.4 与 Arduino-ESP32 3.3.11 的 SPI API 不兼容（`spiFrequencyToClockDiv` 参数变化），会编译失败。请安装 **1.7.0 或更新版本**；1.7.0 已包含本板所需的 `Arduino_CO5300` 和 `Arduino_Canvas`。
>
> AMOLED 工程**不需要** Adafruit 系列库，也不需要 LVGL。IMU（QMI8658）使用固件内置的最小驱动实现四方向重力自动旋转；ES8311 音频驱动（`es8311.c/h`、`es8311_reg.h`）随 sketch 一起提供，语音片段已编译进 `voice_clips.h`；高清字体数据（`buddy_hd_fonts.h`，由 `assets/fonts/Nunito-Variable.ttf` 生成，SIL OFL 1.1）和工具图标（`buddy_hd_icons.h`）均已随工程提交，**无需安装额外 Arduino 库**；只有触摸需要额外安装 `SensorLib`。RTC、ES7210 麦克风当前固件未使用。

> **BLE 库无需单独安装**：`BLEDevice` / `BLEServer` / `BLE2902` 已由 Arduino-ESP32 开发板包内置提供。

安装完毕后建议重启一次 IDE。

---

## 6. 打开工程

**C6：**

1. **File → Open…**，选择 `CodeIsland/hardware/hardware.ino`。
2. 若 IDE 提示 "this sketch needs to be inside a folder named hardware"，直接确认/忽略即可。

**AMOLED：**

1. **File → Open…**，选择 `CodeIsland/hardware_amoled_216/hardware_amoled_216.ino`。
2. 该 sketch 会通过相对路径 `#include "../hardware/buddy_core.h"` 复用共享核心与吉祥物头文件；**请保持仓库目录结构不变**，不要只单独拷贝 `hardware_amoled_216/` 文件夹。

---

## 7. 配置开发板参数

### 7.1 ESP32-C6-LCD-1.47

| 选项 | 推荐值 |
| --- | --- |
| Board | **ESP32C6 Dev Module** |
| USB CDC On Boot | **Enabled**（必须，否则串口不工作） |
| CPU Frequency | 160 MHz |
| Flash Size | 4 MB (32 Mb) |
| Partition Scheme | **Huge APP (3MB No OTA/1MB SPIFFS)** |
| Upload Speed | 921600（失败时降到 460800） |
| Port | `/dev/cu.usbmodem*` |

### 7.2 ESP32-S3-Touch-AMOLED-2.16

| 选项 | 推荐值 |
| --- | --- |
| Board | **ESP32S3 Dev Module** |
| USB CDC On Boot | **Enabled**（原生 USB 串口） |
| CPU Frequency | **240 MHz** |
| Flash Size | **16 MB (128 Mb)** |
| PSRAM | **OPI PSRAM**（必须；480×480 画布约 450 KB） |
| Partition Scheme | **16M Flash (3MB APP/9.9MB FATFS)** |
| Upload Speed | 921600（失败时降到 460800） |
| Port | `/dev/cu.usbmodem*` |

> **PSRAM 必须开启**：本固件为 480×480 全屏双缓冲分配 `480 × 480 × 2 = 460800` 字节，必须落在 8 MB PSRAM 上。启动日志会打印 `Canvas buffer: 460800 bytes (PSRAM: yes)`；如果显示 `PSRAM: no` 或 `canvas allocation failed`，请检查 PSRAM 选项。

> **关于分区方案与 OTA**：C6 使用 "Huge APP (3MB No OTA)" 是因为固件体积较大，需要完整 3MB APP 分区。固件中的 `ArduinoOTA` 是实验性 WiFi network OTA（单分区直接覆写，非 ESP32 原生双分区 OTA），仅在通过 BLE 下发 WiFi 凭据后才会激活。AMOLED 当前使用 3MB APP 分区，同样未启用 OTA。生产环境建议仍通过 USB 烧录。

---

## 8. 烧录固件

1. 用 USB-C **数据线**连接开发板与 Mac（只能充电的线不行）。
2. 点击工具栏 **✓ Verify** 编译，首次编译耗时较长。
3. 编译通过后点击 **→ Upload**。
4. 若上传卡在 `Connecting...`，手动进入下载模式：
   1. 按住板上的 **BOOT** 键
   2. 点按一下 **RESET** 键（AMOLED 板为 `RST` / `CHIP_PU`）
   3. 松开 **BOOT** 键
   4. 立即重新点 **Upload**
5. 上传完成后开发板会自动复位，显示引导页（含 GitHub 二维码与设备名 `Buddy-XXXXXX`）。

> **AMOLED 首次烧录**：板子出厂带微雪演示固件，直接点 Upload 一般即可进入下载模式；若端口反复断开，按上面的 BOOT+RESET 组合进入 ROM 下载模式。烧录后若屏幕全黑但串口有日志，优先检查 `PSRAM=OPI PSRAM` 与 `Flash Size=16MB` 是否选对。

### 8.1 命令行编译（可选）

本仓库的两个工程已用以下命令在 Arduino-ESP32 3.3.11 下验证通过：

```bash
# ESP32-C6-LCD-1.47
arduino-cli compile \
  --fqbn "esp32:esp32:esp32c6:CDCOnBoot=cdc,FlashSize=4M,PartitionScheme=huge_app,CPUFreq=160" \
  hardware

# ESP32-S3-Touch-AMOLED-2.16
arduino-cli compile \
  --fqbn "esp32:esp32:esp32s3:CDCOnBoot=cdc,PSRAM=opi,FlashSize=16M,PartitionScheme=app3M_fat9M_16MB,CPUFreq=240" \
  hardware_amoled_216
```

---

## 9. 与 macOS 端 CodeIsland 配对

1. 启动 [CodeIsland](https://github.com/wxtsky/CodeIsland) 主程序（需为支持 ESP32 桥接的版本）。
2. 打开 **Settings → Buddy**，启用 ESP32 桥接开关。
3. 首次连接时 macOS 会请求蓝牙权限，授权后等待扫描到 `Buddy-XXXXXX`，点击连接。
4. Buddy 屏幕出现 `Pair?` 后，短按业务键确认配对；如果不想配对，长按业务键拒绝。
5. 触发任意 AI Coding Agent（例如让 Claude Code 跑一条命令），Buddy 屏幕会立即切到对应吉祥物的 **Work** 场景。
6. 在 macOS 端可远程调节屏幕亮度（10%–100%）与翻转方向（朝上 / 朝下），无需重新烧录。

> 一直扫不到设备？请到 **系统设置 → 隐私与安全性 → 蓝牙** 确认 CodeIsland 已被授权，然后关掉再打开 Buddy 桥接开关重新触发扫描。

---

## 10. 按键说明

| 场景 | C6（BOOT / GPIO9） | AMOLED（KEY3 / GPIO18） |
| --- | --- | --- |
| Onboard / Demo 短按 | Demo 下切下一只吉祥物；Onboard 下无动作 | 同左 |
| Onboard / Demo 长按 | 切换 Demo 模式（自动轮播） | 同左 |
| AGENT Alert（可回答的审批）短按 | 批准 | 同左 |
| AGENT Alert 长按 | 拒绝（≥ 0.6 秒） | 拒绝（≥ 1 秒） |
| AGENT Question 短按 / 长按 | 打开 / 跳过 | 同左 |
| AGENT 普通画面短按 | 聚焦当前 Agent | 同左 |
| AGENT 普通画面长按 | 忽略 | 同左 |
| **AntiGravity Alert** 短按 | 聚焦 AntiGravity 窗口，需在 AntiGravity 应用内批准 | 同左 |
| 配对页短按 / 长按 | 接受 / 拒绝 | 同左 |
| 配对后长按 ≥ 3 秒 | 清除配对（工厂复位） | 同左 |

> **AntiGravity 审批说明**：AntiGravity 的审批是 Mac 端的 display-only 状态，CodeIsland 只镜像、不接管，`permissionQueue` 为空。因此 Buddy 不能代批，短按只会把 AntiGravity 窗口带到前台；批准动作必须在 AntiGravity 自己的窗口完成。
>
> AMOLED 的长按阈值设为 1 秒（C6 为 0.6 秒），并改为每 1ms 采样按键，快速点按不会漏；短按批准、长按拒绝。

---

## 11. 串口调试

- 波特率：`115200`
- 启动时打印：开发板名称、芯片信息、PSRAM/画布大小、BLE 设备名（`Buddy-XXXXXX`）
- 此后每隔 ~2 秒打印一次：当前吉祥物 / 场景 / FPS / BLE 状态 / 堆内存，便于排查问题
- AMOLED 板使用原生 USB CDC；若串口监视器无输出，确认 `USB CDC On Boot = Enabled` 并重新选择端口

---

## 12. AMOLED 新板适配说明与已知差异

1. **屏幕驱动**：CO5300 走 QSPI（四线数据），不是 ST7789 的普通 SPI；因此固件使用 Arduino_GFX 的 `Arduino_ESP32QSPI` + `Arduino_CO5300`，而不是 Adafruit_ST7789。
2. **无背光 GPIO**：AMOLED 亮度通过 CO5300 的 `0x51` 命令控制（`setBrightness(0..255)`），因此原来的 LEDC PWM 背光逻辑替换为面板命令；睡眠/空闲调光逻辑保持不变。
3. **480×480 Agent 同步轮播仪表盘**：左侧为吉祥物列（**274×410**，`x=0, y=66`，带画布裁剪，动画不会越界遮住标题）；顶部为标题区（连接点、Agent 名称、状态胶囊、完整模型名 + reasoning effort），考虑屏幕圆角，左上角文字左缩进 46px、右上角状态胶囊距右边 46px 且下移，避免被圆角裁切；右侧为 **194×410** 信息面板。**整屏按启用的 Agent 轮播（每 5 秒切换一个 Agent）**：轮播到某个 Agent 时，左侧吉祥物、顶部名称/模型、右侧活动详情和对应的订阅额度**一起切换**，不再有与左侧无关的独立页面轮播；`THINKING/RUNNING/...` 状态只在右上角状态胶囊显示，面板不再重复。
   - 每个 Agent 轮播页：当前工具（大号）、工作区、会话/工具/耗时/子代理统计、活动详情（Claude/Codex 额度区存在时 2 行，否则最多 3 行）、最近工具成功/失败记录（最多 4 条）；等待审批/回答时强制跳到该 Agent 并显示 `Press: Allow / Hold: Deny` 等操作提示（AntiGravity 为 `Press KEY3 / Open AntiGravity`），状态恢复后继续轮播。
   - 订阅额度与当前 Agent 绑定：只有轮播到 **Claude**（sourceId 0）且 Claude 额度有数据时，面板下方才显示 Claude 5H/7D/7D scoped 额度；只有轮播到 **Codex**（sourceId 1）且 Codex 额度有数据时才显示 Codex 5H/7D 额度与套餐名；其他 Agent 或该 provider 无数据时完全不显示额度区，因此没有 Claude 订阅时不会长期出现 `No quota data`，也不会把 Codex/Claude 额度错配给其他 Agent。
   - 固件为 24 个 sourceId 各缓存一份最近一次完整的会话快照（status/tool/model/workspace/activity/stats/history，60 秒未刷新视为空闲并显示 `No active session`）；Mac 端当前推送的会话与缓存槽位对应，因此轮播到任一 Agent 时展示的都是它自己的吉祥物、模型、活动与额度。
4. **高清字体与矢量渲染**：AMOLED 板不再使用 5×7 点阵字体和纯直角块。新增 `BuddyHDCanvas`（继承 `Arduino_Canvas`，`buddy_hd_canvas.h`）：内置 Nunito 开源字体的 **4bpp 抗锯齿 8 档字号**（`buddy_hd_fonts.h`，`z`/`?`/`!` 也走高清字体）、抗锯齿圆角矩形（带柔和竖向渐变）、圆形、三角形、凸多边形、线条和 24×24 抗锯齿工具图标（`buddy_hd_icons.h`）。Clawd/Droid/Gemini/Qwen 等 16 只吉祥物全部使用平滑圆角/渐变/抗锯齿图形，其中 Buddy/OpenCode/Dex/Qoder/AntiGravity/WorkBuddy/Copilot 的切片或方块造型改为光滑矢量形状。C6 仍保持原有 6×8 点阵渲染，布局零变化。
5. **帧率**：目标 **15 FPS**（80MHz QSPI 下实测活动场景约 **14.3–15.0 FPS**，Agent 切换/数据变化帧偶有单帧波动；面板 flush 约 50ms），Sleep/Onboard 10 FPS。保持帧率的关键：`BuddyHDCanvas` 只清除吉祥物列（画布裁剪 + 每帧约 112K 像素）而不是全屏 230K 像素；标题区与右侧面板按内容哈希缓存，仅在所轮播 Agent 的模型/状态/工具/统计/详情/额度变化或 5 秒切换 Agent 时重绘；填充用 64-bit 宽写提升 PSRAM 带宽；设置覆盖层打开时跳过底层场景渲染。
6. **屏幕方向**：初始化时写入 `MADCTL = 0xA0`（与微雪官方示例一致）。若你的板子装壳后画面上下颠倒，把 `hardware_amoled_216/hardware_amoled_216.ino` 里的 `BUDDY_PANEL_MADCTL` 改成 `0x60` 重新烧录。
7. **重力感应四方向自动旋转**：AMOLED 板通过 QMI8658 加速度计自动识别 0°/90°/180°/270° 四个方向并旋转画布，判定带 0.61g 阈值、1.5× 主轴优势比和 400ms 稳定防抖；平放/斜放不会乱转。Mac 端“朝上/朝下”会在重力方向基础上再叠加 180°。不需要时把 sketch 里的 `BUDDY_AUTO_ROTATE` 改为 `0` 即可关闭。
8. **待审批语音提醒**：进入 `waitApproval` 状态时，AMOLED 板通过 ES8311 + NS4150B 播报“您有 <Agent 名> 待审批请求”，覆盖全部 24 个 sourceId（16 只吉祥物 + 8 个 stand-in）。I2S 使用官方 16 kHz（实测 8 kHz 配置在本板无声），8 kHz 语音片段在播放时 2× 上采样；播放在独立 FreeRTOS 任务中执行，不阻塞 15 FPS 显示。触发条件：进入待审批的边沿、待审批期间工具名变化（3 秒保护）、持续待审批每 30 秒重复提醒；`BUDDY_VOICE_ENABLED 0` 可关闭，`AUDIO_VOLUME` 调音量。语音片段可用 `hardware_amoled_216/scripts/generate_voice_clips.sh` 重新生成。
9. **上滑设置界面**：在任意画面从下往上滑（位移 ≥70px）打开 Settings 覆盖层；主页支持 **Voice** 语音提醒开关、**Volume** 音量 −/+（步进 10）、**Brightness** 屏幕亮度 −/+（10%–100%，步进 10%）以及 **Agents** 入口；点 **Close** 或向下滑关闭。设置写入 NVS（`voice` / `vol` / `bright` / `orient`），重启保留；设置界面打开时强制使用活动亮度与 15 FPS。触摸坐标会按当前重力旋转方向映射，四方向下都可操作。
   - **Agents 配置页**：点主页 `Agents 24 / 24` 进入，24 个 Agent（16 个吉祥物 + 8 个 stand-in）以两列复选框展示，点整行切换启用/禁用并立即写入 NVS `agents`（uint32 位掩码，默认 `0xFFFFFF` 全选）；底部 `All On` 一键全选、`Back` 返回主页；至少保留一个吉祥物槽（0–15）启用，禁用最后一个会被忽略。
   - 端侧屏蔽与轮播：被禁用的 Agent 在 **AGENT 模式仪表盘的 Agent 轮播**（每 5 秒遍历全部启用的 sourceId 0..23）和 Demo 吉祥物轮播（自动 5 秒切换与短按切下一只）中都会被跳过；BLE 收到禁用 Agent 的 agent 帧时会丢弃并屏蔽随后同一会话的 workspace/model/stats/subagent/message/tool-history/rich-text/event 帧（仍保持连接与全局 brightness/orientation/time/quota 帧），不会显示其状态/模型/活动，也不会触发语音提醒。若禁用当前正在显示的 Agent，会立即切到第一个启用的 Agent。
   - **左右滑动切换 Agent**：AGENT 模式下在屏幕任意位置向左滑 = 下一个启用 Agent，向右滑 = 上一个启用 Agent（位移 ≥70px、纵向 <60px、<1.2s）；手动切换会重置自动轮播的 5 秒计时。上滑仍打开 Settings。
   - **审批触摸操作**：当当前显示 Agent 有实时审批/提问时，吉祥物列底部弹出触摸按钮——普通审批为 `Allow` / `Deny`，AntiGravity display-only 审批为单个 `Open AntiGravity`，提问为 `Open` / `Skip`；点击分别发送现有 BLE 控制帧（`0xF0` / `0xF1` / 聚焦 sourceId / `0xF2`），物理 KEY3 短按/长按仍同时可用。为避免误操作，只有轮播焦点与实时 BLE source 一致且状态仍为 3/4 时才显示按钮。
10. **完整模型名、活动详情与订阅额度（新版 Mac 端 + 新固件）**：
    - 旧版 Mac 端只发送 `shortModelName`（Gemini 一律缩成 `gemini`，部分模型只留末段 `flash`），固件无法还原完整名称；新 Mac 端在固件上报 `capabilityRichInfo` 能力后，额外发送分段 `0xEE` 文本帧（完整模型 + effort、活动详情、完整工作区）与 `0xED` 额度帧（Claude 5H/7D/7D scoped、Codex 5H/7D + 套餐名）。
    - 固件用 `0xE3` 能力通知在配对确认前上报能力；旧版 Mac app 会忽略未知通知，继续按旧协议工作；新 Mac 端遇到未上报能力的旧固件时只发旧帧，不会破坏旧固件。C6 的 172px UI 保持旧布局与旧短模型名，不受影响。
    - 额度数据来自 CodeIsland 现有的 Claude Quota（设置中开启）与 Codex rate limits（本地日志）读取；轮播到对应 Agent 且该 provider 有数据时才显示额度区，无数据/非 Claude/Codex 页面完全不显示（无固定底部额度区，也不会长期显示 `No quota data`）。大写/ASCII 渲染由固件完成，非 ASCII 活动文本在 Mac 端折叠为空格。
    - 使用新版显示必须重新构建并重启 Mac 端（`./build.sh`，产物 `.build/release/CodeIsland.app`）；只刷固件、继续运行旧 app 时仍会看到旧短模型与空额度面板。
    - Mac 端所有 per-Agent payload（模型、完整模型名、工作区、统计、子代理、工具历史、富文本）统一取自 `BuddyDisplayContext.session`（待审批/待回答时优先取请求所在 session；idle 回退默认吉祥物时仅保留 source 一致的 session），修复“Agent 是 Codex 但模型显示 gemini-4-neon-high”的跨会话错位。
11. **字体与图标资源**：高清字体为 Nunito（SIL OFL 1.1，许可证位于 `hardware_amoled_216/assets/fonts/OFL.txt`），仅嵌入 ASCII 0x20–0x7E；非 ASCII 字符会显示为 `?`。修改字号/字重可编辑 `scripts/generate_hd_fonts.py` 后重新生成 `buddy_hd_fonts.h`；修改图标用 `scripts/generate_hd_icons.py`。两个脚本仅在重新生成时需要 Python + Pillow，正常编译烧录不需要。
12. **未使用的外设**：RTC、ES7210 麦克风、SD 卡、AXP2101 电量计均未接入 UI；后续可以基于它们做录音唤醒、电池显示等功能。
13. **功耗与烧屏**：AMOLED 长时间显示静态高亮画面可能留下残影。固件的 Sleep 场景本身是深色低亮；若长期插电使用，建议开启 Mac 端亮度调节或定期切换 Demo。

---

## 13. FAQ

Buddy 基于 Arduino 平台开发，上手门槛非常低；遇到问题时建议直接交给 AI 辅助排查。

常见问题：

- **C6 编译报 `BLEDevice.h` 找不到**：装成了 Arduino-ESP32 4.0.0，请降级到 3.3.11。
- **AMOLED 编译报 `spiFrequencyToClockDiv`**：GFX 库版本过低，请升级到 1.7.0+。
- **AMOLED 黑屏但串口正常**：检查 PSRAM 是否设为 OPI、Flash 是否 16MB、分区是否 3MB APP。
- **屏幕方向不对**：改 `BUDDY_PANEL_MADCTL`（上下颠倒用 `0x60`，红蓝颠倒用 `0xA8`），或在 Mac 端切换“朝上/朝下”。
- **一直扫不到 BLE**：检查 macOS 蓝牙权限，关闭再打开 Buddy 桥接开关。
- **AntiGravity 提示审批但按键没批准**：AntiGravity 是 display-only 审批，CodeIsland 不接管；短按 KEY3 只会把 AntiGravity 窗口带到前台，请在 AntiGravity 应用内完成批准。Claude/Codex 等可回答审批仍支持短按批准、长按拒绝。
- **AMOLED 顶部模型名仍只显示 `gemini` / `flash`，或 Claude/Codex 页看不到额度区**：确认运行的是本次重新构建的 Mac 端（`./build.sh` 后重启 app）；旧版 app 只发送短模型名，不会发送分段富文本与额度帧。可查看串口是否出现 `[BLE] Quota: provider=...` 确认新版 Mac 端已连接；额度区只在轮播到 Claude/Codex 且对应 provider 有数据时出现。
- **AMOLED 语音没声音**：确认 sketch 里 `BUDDY_VOICE_ENABLED` 为 `1`、`AUDIO_SAMPLE_RATE` 保持 **16000**（8 kHz 配置在本板无声），并检查 `AUDIO_VOLUME`、PA_CTRL(46) 和板载喇叭。串口应依次出现 `[VOICE] ES8311 ready`、`[VOICE] announce source=...`、`[VOICE] play source=...`、`[VOICE] done`。
- **按键短按没反应**：AMOLED 固件每 1ms 采样按键，正常短按不会漏；若串口连 `[BTN] raw` 都没有，检查是否按的是 KEY3（GPIO18）而不是 BOOT/PWR。

---

## 许可证

与主仓库一致，见根目录 [LICENSE](../LICENSE)。

Have fun & happy hacking — 让你的桌面也拥有一只 Buddy 🐾

---

最后更新：2026-12-15
