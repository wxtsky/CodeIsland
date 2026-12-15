#pragma once

// ============================================================
//  AMOLED HD dashboard
//
//  Replaces the C6-style single centered label column on the
//  480x480 board with:
//    - top header: connection dot, agent name, status pill,
//      full model label (name + reasoning effort)
//    - left: mascot animation area (274x264)
//    - right: Agent activity card (status / tool / workspace /
//      stats / activity detail / recent tools or action hints)
//    - bottom: subscription quota panels for Claude and Codex
//
//  Included from hardware/buddy_core.h only when BUDDY_HD_UI is set.
// ============================================================

static int16_t hdFitText(const char* text, int16_t x, int16_t y, int16_t maxW,
                         uint8_t maxSize, uint8_t minSize, uint16_t color,
                         bool rightAlign = false) {
  if (!text || !*text) return 0;
  uint8_t sz = maxSize;
  while (sz > minSize && buddyTextWidth(text, sz) > maxW) sz--;
  char display[96];
  snprintf(display, sizeof(display), "%s", text);
  size_t len = strlen(display);
  if (buddyTextWidth(display, sz) > maxW) {
    char trial[100];
    while (len > 0) {
      snprintf(trial, sizeof(trial), "%.*s..", (int)len, display);
      if (buddyTextWidth(trial, sz) <= maxW) {
        strcpy(display, trial);
        break;
      }
      len--;
    }
    if (len == 0) display[0] = '\0';
  }
  int16_t tw = buddyTextWidth(display, sz);
  int16_t px = rightAlign ? (int16_t)(x + maxW - tw) : x;
  gfx->setTextSize(sz);
  gfx->setTextColor(color);
  gfx->setCursor(px, y);
  gfx->print(display);
  return tw;
}

static void hdDrawText(const char* text, int16_t x, int16_t y,
                       uint8_t size, uint16_t color) {
  gfx->setTextSize(size);
  gfx->setTextColor(color);
  gfx->setCursor(x, y);
  gfx->print(text);
}

// Character-wrapped text, limited to maxLines. The final line ends in ".."
// when the source does not fit.
static void hdDrawWrapped(const char* text, int16_t x, int16_t y,
                          int16_t maxW, uint8_t size, int16_t pitch,
                          int maxLines, uint16_t color) {
  if (!text || !*text) return;
  size_t total = strlen(text);
  size_t i = 0;
  int drawn = 0;
  char line[96];
  while (i < total && drawn < maxLines) {
    while (i < total && text[i] == ' ') i++;
    if (i >= total) break;
    size_t start = i;
    int n = 0;
    int lastSpace = -1;
    while (i < total) {
      if (n >= (int)sizeof(line) - 2) break;
      line[n] = text[i];
      line[n + 1] = '\0';
      if (buddyTextWidth(line, size) > maxW) {
        if (n == 0) {
          // Single character wider than the line: consume it anyway.
          line[0] = text[i];
          line[1] = '\0';
          n = 1;
          i++;
        } else if (lastSpace > 0) {
          // Break at the last space so words stay intact.
          line[lastSpace] = '\0';
          n = lastSpace;
          i = start + (size_t)lastSpace + 1;
        } else {
          line[n] = '\0';
        }
        break;
      }
      if (line[n] == ' ') lastSpace = n;
      n++;
      i++;
    }
    while (n > 0 && line[n - 1] == ' ') line[--n] = '\0';
    bool more = (i < total);
    if (more && drawn == maxLines - 1) {
      while (n > 0) {
        char trial[100];
        snprintf(trial, sizeof(trial), "%.*s..", n, line);
        if (buddyTextWidth(trial, size) <= maxW) {
          strcpy(line, trial);
          break;
        }
        n--;
      }
      if (n == 0) line[0] = '\0';
    }
    if (line[0] != '\0') {
      hdDrawText(line, x, y + drawn * pitch, size, color);
      drawn++;
    }
    if (drawn >= maxLines) break;
  }
}

static void hdFormatReset(uint16_t minutes, char* out, size_t outSize) {
  if (minutes == 0) {
    out[0] = '\0';
    return;
  }
  if (minutes < 60) {
    snprintf(out, outSize, "%um", (unsigned)minutes);
  } else if (minutes < 24 * 60) {
    unsigned h = minutes / 60;
    unsigned m = minutes % 60;
    if (m == 0) snprintf(out, outSize, "%uh", h);
    else snprintf(out, outSize, "%uh%02um", h, m);
  } else {
    unsigned d = minutes / (24 * 60);
    unsigned h = (minutes / 60) % 24;
    if (h == 0) snprintf(out, outSize, "%ud", d);
    else snprintf(out, outSize, "%ud%uh", d, h);
  }
}

static void hdDrawQuotaRow(const QuotaWindowState& w, const char* rowLabel,
                           int16_t x, int16_t y, int16_t innerW) {
  char left[40];
  char reset[16];
  hdFormatReset(w.resetMinutes, reset, sizeof(reset));
  if (reset[0]) snprintf(left, sizeof(left), "%s %s", rowLabel, reset);
  else snprintf(left, sizeof(left), "%s", rowLabel);

  uint8_t pct = w.percent;
  uint16_t levelColor = RGB565(225, 230, 240);
  if (pct >= 90) levelColor = RGB565(255, 92, 80);
  else if (pct >= 70) levelColor = RGB565(255, 190, 60);

  hdFitText(left, x, y + 3, innerW - 62, 1, 1, RGB565(135, 140, 160));
  char pctBuf[12];
  snprintf(pctBuf, sizeof(pctBuf), "%u%%", (unsigned)pct);
  hdFitText(pctBuf, x, y, innerW, 2, 2, levelColor, true);

  gfx->fillRoundRect(x, y + 24, innerW, 8, 4, RGB565(36, 38, 52));
  unsigned clamped = pct > 100 ? 100 : pct;
  int16_t fillW = (int16_t)((int32_t)innerW * clamped / 100);
  if (fillW > 0) {
    if (fillW < 8) fillW = 8;
    if (fillW > innerW) fillW = innerW;
    gfx->fillRoundRect(x, y + 24, fillW, 8, 4, levelColor);
  }
}

static void hdClearPanelCorners(int16_t x, int16_t y, int16_t w, int16_t h,
                                int16_t r) {
  // Panels are repainted opaquely when their page/data changes (not every
  // frame); reset the rounded corner squares to black so anti-aliased
  // corners blend against the background instead of accumulating.
  int16_t s = r + 2;
  gfx->fillRectHard(x, y, s, s, 0x0000);
  gfx->fillRectHard(x + w - s, y, s, s, 0x0000);
  gfx->fillRectHard(x, y + h - s, s, s, 0x0000);
  gfx->fillRectHard(x + w - s, y + h - s, s, s, 0x0000);
}

static bool hdProviderHasData(const QuotaProviderState& q) {
  int n = q.windowCount;
  if (n > BUDDY_QUOTA_MAX_WINDOWS) n = BUDDY_QUOTA_MAX_WINDOWS;
  for (int i = 0; i < n; ++i) {
    if (q.windows[i].percent != 0xFF) return true;
  }
  return false;
}

static int hdProviderValidCount(const QuotaProviderState& q) {
  int n = q.windowCount;
  if (n > BUDDY_QUOTA_MAX_WINDOWS) n = BUDDY_QUOTA_MAX_WINDOWS;
  int count = 0;
  for (int i = 0; i < n; ++i) {
    if (q.windows[i].percent != 0xFF) count++;
  }
  return count;
}

// Touch action sheet at the bottom of the mascot column, drawn after the
// mascot each frame when a live approval/question belongs to the selected
// Agent. Buttons use the exact rects hdApprovalButtonRect() exposes to touch.
static void hdDrawApprovalButtons() {
  if (!hdBuddyApprovalActionsVisible()) return;
  uint8_t statusId, sourceId;
  portENTER_CRITICAL(&bleMux);
  statusId = bleStatusId;
  sourceId = bleSourceId;
  portEXIT_CRITICAL(&bleMux);
  uint8_t count = hdApprovalButtonCount(statusId, sourceId);
  gfx->fillRoundRect(6, 396, 262, 76, 18, RGB565(14, 16, 24));
  for (uint8_t i = 0; i < count; ++i) {
    int16_t bx, by, bw, bh;
    hdApprovalButtonRect(i, count, bx, by, bw, bh);
    const char* label;
    uint16_t fill;
    if (statusId == 3 && sourceId == 12) {
      label = "Open AntiGravity";
      fill = RGB565(180, 120, 30);
    } else if (statusId == 3) {
      label = (i == 0) ? "Allow" : "Deny";
      fill = (i == 0) ? RGB565(40, 180, 95) : RGB565(200, 70, 70);
    } else {
      label = (i == 0) ? "Open" : "Skip";
      fill = (i == 0) ? RGB565(40, 130, 200) : RGB565(85, 85, 100);
    }
    gfx->fillRoundRect(bx, by, bw, bh, 16, fill);
    int16_t tw = buddyTextWidth(label, 3);
    int16_t lh = buddyTextHeight(3);
    gfx->setTextSize(3);
    gfx->setTextColor(0xFFFF);
    gfx->setCursor(bx + (bw - tw) / 2, by + (bh - lh) / 2 + 1);
    gfx->print(label);
  }
}

// Main HD dashboard drawing entry point, called from the render loop in
// buddy_core.h for AGENT and DEMO modes. In AGENT mode the carousel rotates
// every enabled Agent; the mascot (drawn by the core), header, activity
// details and the current Agent's matching subscription quota all switch
// together. Header and right panel are cached until their content changes;
// only the clipped mascot column is repainted every frame.
static void drawHdDashboard(const char* agentName, Scene scene, unsigned long now,
                            bool forceRedraw) {
  (void)scene;

  const uint8_t selectedSource = (appMode == MODE_AGENT) ? hdCarouselSource : 0;
  const bool demo = (appMode == MODE_DEMO);

  char tool[18] = {0};
  char workspace[RICH_WORKSPACE_MAX_BYTES + 1] = {0};
  char model[RICH_MODEL_MAX_BYTES + 1] = {0};
  char activity[RICH_ACTIVITY_MAX_BYTES + 1] = {0};
  ToolHistEntry hist[4];
  int histCount = 0;
  QuotaProviderState quota[BUDDY_QUOTA_PROVIDERS];
  uint8_t statusId = 0, activeSessions = 0, totalSessions = 0, durationMin = 0, subagents = 0;
  uint16_t toolCalls = 0;
  bool connected = bleConnected;
  bool slotActive = false;

  portENTER_CRITICAL(&bleMux);
  connected = bleConnected;
  memcpy(quota, bleQuota, sizeof(quota));
  if (!demo && selectedSource < NUM_SOURCE_IDS) {
    const AgentSlotState& slot = agentSlots[selectedSource];
    slotActive = hdSlotFresh(slot, now);
    if (slotActive) {
      statusId = slot.status;
      memcpy(tool, slot.tool, sizeof(tool));
      slotCopyText(model, sizeof(model), slot.model);
      slotCopyText(workspace, sizeof(workspace), slot.workspace);
      slotCopyText(activity, sizeof(activity), slot.activity);
      activeSessions = slot.activeSessions;
      totalSessions = slot.totalSessions;
      toolCalls = slot.toolCalls;
      durationMin = slot.durationMin;
      subagents = slot.subagents;
      histCount = slot.histCount;
      if (histCount > 4) histCount = 4;
      for (int i = 0; i < histCount; ++i) hist[i] = slot.hist[i];
    }
  }
  portEXIT_CRITICAL(&bleMux);

  const char* statusLabel = "IDLE";
  uint16_t statusFg = RGB565(180, 185, 200);
  uint16_t statusBg = RGB565(42, 44, 58);
  if (demo) {
    statusLabel = "DEMO";
    statusFg = RGB565(210, 180, 255);
    statusBg = RGB565(58, 42, 86);
  } else {
    switch (statusId) {
      case 1:
        statusLabel = "THINKING";
        statusFg = RGB565(120, 200, 255);
        statusBg = RGB565(24, 52, 78);
        break;
      case 2:
        statusLabel = "RUNNING";
        statusFg = RGB565(90, 235, 130);
        statusBg = RGB565(22, 66, 40);
        break;
      case 3:
        statusLabel = "APPROVAL";
        statusFg = RGB565(255, 200, 80);
        statusBg = RGB565(84, 56, 16);
        break;
      case 4:
        statusLabel = "QUESTION";
        statusFg = RGB565(120, 210, 255);
        statusBg = RGB565(24, 58, 78);
        break;
      default:
        break;
    }
  }
  bool waitingApproval = (!demo && statusId == 3);
  bool waitingQuestion = (!demo && statusId == 4);
  bool waiting = waitingApproval || waitingQuestion;

  // Subscription quota is tied to the Agent currently on screen:
  // source 0 = Claude -> Claude windows, source 1 = Codex -> Codex windows.
  // Other agents have no tracked subscription quota; unavailable providers
  // are omitted entirely (no persistent "No quota data").
  int quotaProvider = -1;
  if (!demo) {
    if (selectedSource == 0 && hdProviderHasData(quota[0])) quotaProvider = 0;
    else if (selectedSource == 1 && hdProviderHasData(quota[1])) quotaProvider = 1;
  }

  uint32_t hash = 2166136261u;
  auto hashBytes = [&](const void* data, size_t len) {
    const uint8_t* p = (const uint8_t*)data;
    for (size_t i = 0; i < len; ++i) {
      hash ^= p[i];
      hash *= 16777619u;
    }
  };
  auto beginHash = [&]() { hash = 2166136261u; };

  // Rounded display corners: keep header text and the status pill inset
  // from the top-left / top-right arcs so nothing is clipped.
  const int16_t headerLeft = 46;
  const int16_t headerRight = 46;
  int16_t pillTw = buddyTextWidth(statusLabel, 1);
  int16_t pillW = pillTw + 20;
  int16_t pillH = 28;
  int16_t pillX = 480 - headerRight - pillW;
  int16_t pillY = 8;
  const char* displayName = agentName ? agentName : "";
  if (demo && (!displayName || !*displayName)) displayName = "Demo";

  // ---------------- Header (cached until contents change) ----------------
  beginHash();
  hashBytes(&selectedSource, sizeof(selectedSource));
  hashBytes(displayName, strlen(displayName) + 1);
  hashBytes(&demo, sizeof(demo));
  hashBytes(&statusId, sizeof(statusId));
  hashBytes(&connected, sizeof(connected));
  if (!demo) hashBytes(model, strlen(model) + 1);

  static uint32_t lastHeaderHash = 0;
  static bool headerDrawn = false;
  if (forceRedraw || !headerDrawn || hash != lastHeaderHash) {
    lastHeaderHash = hash;
    headerDrawn = true;
    gfx->fillRectHard(0, 0, 480, 66, 0x0000);

    gfx->fillCircle(28, 21, 4, connected ? RGB565(60, 225, 110) : RGB565(95, 98, 115));
    gfx->fillRoundRect(pillX, pillY, pillW, pillH, 14, statusBg);
    hdDrawText(statusLabel, pillX + (pillW - pillTw) / 2, pillY + 1, 1, statusFg);

    int16_t nameMaxW = pillX - headerLeft - 10;
    hdFitText(displayName, headerLeft, 4, nameMaxW, 3, 2, RGB565(238, 240, 248));

    int16_t modelMaxW = 480 - headerLeft - 36;
    if (demo) {
      hdFitText("Demo mode - long press KEY3 to exit", headerLeft, 30, modelMaxW, 2, 1,
                RGB565(130, 135, 155), false);
    } else if (model[0] != '\0') {
      hdFitText(model, headerLeft, 30, modelMaxW, 2, 1, RGB565(125, 205, 255), false);
    } else {
      hdFitText("Model -", headerLeft, 30, modelMaxW, 2, 1, RGB565(105, 110, 128), false);
    }
  }

  // ---------------- Right info panel (cached until data changes) ----------------
  bool approvalActions = hdBuddyApprovalActionsVisible();
  hdDrawApprovalButtons();

  beginHash();
  hashBytes(&selectedSource, sizeof(selectedSource));
  hashBytes(&demo, sizeof(demo));
  hashBytes(&statusId, sizeof(statusId));
  hashBytes(&slotActive, sizeof(slotActive));
  hashBytes(&approvalActions, sizeof(approvalActions));
  hashBytes(tool, strlen(tool) + 1);
  hashBytes(workspace, strlen(workspace) + 1);
  hashBytes(model, strlen(model) + 1);
  hashBytes(activity, strlen(activity) + 1);
  hashBytes(&activeSessions, sizeof(activeSessions));
  hashBytes(&totalSessions, sizeof(totalSessions));
  hashBytes(&toolCalls, sizeof(toolCalls));
  hashBytes(&durationMin, sizeof(durationMin));
  hashBytes(&subagents, sizeof(subagents));
  hashBytes(&histCount, sizeof(histCount));
  for (int i = 0; i < histCount; ++i) {
    hashBytes(hist[i].name, strlen(hist[i].name) + 1);
    hashBytes(&hist[i].success, sizeof(hist[i].success));
  }
  int qp = quotaProvider;
  hashBytes(&qp, sizeof(qp));
  if (quotaProvider >= 0) {
    hashBytes(&quota[quotaProvider].windowCount, sizeof(quota[quotaProvider].windowCount));
    hashBytes(quota[quotaProvider].label, strlen(quota[quotaProvider].label) + 1);
    for (int w = 0; w < BUDDY_QUOTA_MAX_WINDOWS; ++w) {
      hashBytes(&quota[quotaProvider].windows[w].percent,
                sizeof(quota[quotaProvider].windows[w].percent));
      hashBytes(&quota[quotaProvider].windows[w].resetMinutes,
                sizeof(quota[quotaProvider].windows[w].resetMinutes));
    }
  }

  static uint32_t lastPanelHash = 0;
  static bool panelsDrawn = false;
  if (!forceRedraw && panelsDrawn && hash == lastPanelHash) return;
  lastPanelHash = hash;
  panelsDrawn = true;

  const int16_t actX = 280, actY = 66, actW = 194, actH = 410;
  hdClearPanelCorners(actX, actY, actW, actH, 18);
  gfx->fillRoundRect(actX, actY, actW, actH, 18, RGB565(18, 20, 29));

  const int16_t cx = actX + 11;
  const int16_t contentW = actW - 22;
  const uint16_t labelColor = RGB565(95, 100, 122);
  const uint16_t dividerColor = RGB565(38, 42, 58);

  hdDrawText("ACTIVITY", cx, actY + 8, 1, labelColor);

  bool hasQuotaSection = (quotaProvider >= 0);
  int quotaRows = 0;
  int16_t qY = actY + actH - 8;
  if (hasQuotaSection) {
    quotaRows = hdProviderValidCount(quota[quotaProvider]);
    int16_t qH = (int16_t)(30 + quotaRows * 34 + 4);
    qY = (int16_t)(actY + actH - 8 - qH);
  }

  const char* toolText = (demo || tool[0] == '\0') ? "-" : tool;
  uint16_t toolColor = (demo || tool[0] == '\0') ? RGB565(105, 110, 128) : RGB565(240, 242, 250);
  const char* wsText = (demo || workspace[0] == '\0') ? "-" : workspace;
  uint16_t wsColor = (demo || workspace[0] == '\0') ? RGB565(105, 110, 128) : RGB565(120, 200, 255);

  char stats[48];
  if (demo) {
    snprintf(stats, sizeof(stats), "S -   T -   -");
  } else if (subagents > 0) {
    snprintf(stats, sizeof(stats), "S:%u/%u T:%u %um A:%u",
             (unsigned)activeSessions, (unsigned)totalSessions,
             (unsigned)toolCalls, (unsigned)durationMin,
             (unsigned)subagents);
  } else {
    snprintf(stats, sizeof(stats), "S:%u/%u T:%u %um",
             (unsigned)activeSessions, (unsigned)totalSessions,
             (unsigned)toolCalls, (unsigned)durationMin);
  }

  const char* detail = demo ? "" : (slotActive ? (activity[0] ? activity : "No activity detail")
                                               : "No active session");
  uint16_t detailColor = RGB565(205, 210, 222);

  auto drawHints = [&](int16_t y1, int16_t y2) {
    const char* hint1 = "";
    const char* hint2 = "";
    uint16_t h1Col = RGB565(255, 200, 80);
    uint16_t h2Col = RGB565(255, 200, 80);
    if (waitingApproval && selectedSource == 12) {
      hint1 = approvalActions ? "Open AntiGravity" : "Press KEY3";
      hint2 = approvalActions ? "Tap below" : "Open AntiGravity";
      h1Col = h2Col = RGB565(255, 190, 60);
    } else if (waitingApproval) {
      hint1 = approvalActions ? "Allow / Deny" : "Press: Allow";
      hint2 = approvalActions ? "Touch below" : "Hold: Deny";
      h1Col = RGB565(70, 220, 110);
      h2Col = approvalActions ? RGB565(120, 190, 255) : RGB565(235, 90, 90);
    } else {
      hint1 = approvalActions ? "Open / Skip" : "Press: Open";
      hint2 = approvalActions ? "Touch below" : "Hold: Skip";
      h1Col = RGB565(90, 190, 255);
      h2Col = RGB565(160, 165, 180);
    }
    hdFitText(hint1, cx, y1, contentW, 2, 2, h1Col);
    hdFitText(hint2, cx, y2, contentW, 2, 2, h2Col);
  };

  if (hasQuotaSection) {
    // Compact activity block above the quota section.
    hdDrawText("TOOL", cx, actY + 28, 1, labelColor);
    hdFitText(toolText, cx, actY + 44, contentW, 3, 2, toolColor);
    hdDrawText("WORKSPACE", cx, actY + 84, 1, labelColor);
    hdFitText(wsText, cx, actY + 100, contentW, 2, 1, wsColor);
    hdFitText(stats, cx, actY + 132, contentW, 1, 1, RGB565(120, 125, 145));

    if (waiting) {
      drawHints(actY + 170, actY + 206);
    } else {
      gfx->fillRect(cx, actY + 154, contentW, 2, dividerColor);
      if (detail && detail[0]) {
        hdDrawWrapped(detail, cx, actY + 162, contentW, 1, 20, 2, detailColor);
      }
      int maxRecent = (qY - (actY + 206) - 6) / 20;
      if (maxRecent < 0) maxRecent = 0;
      if (maxRecent > 3) maxRecent = 3;
      for (int i = 0; i < histCount && i < maxRecent; ++i) {
        int16_t ly = actY + 206 + i * 20;
        uint16_t dot = hist[i].success ? RGB565(60, 210, 105) : RGB565(235, 90, 90);
        gfx->fillCircle(cx + 4, ly + 13, 4, dot);
        hdFitText(hist[i].name, cx + 16, ly, contentW - 16, 1, 1, RGB565(150, 155, 172));
      }
    }

    // Quota section tied to this Agent (Claude or Codex).
    gfx->fillRect(cx, qY - 8, contentW, 2, dividerColor);
    const char* title = quotaProvider == 0 ? "CLAUDE" : "CODEX";
    uint16_t accent = quotaProvider == 0 ? RGB565(235, 155, 115) : RGB565(115, 205, 255);
    hdDrawText(title, cx, qY, 2, accent);
    if (quotaProvider == 1 && quota[1].label[0] != '\0') {
      char plan[8];
      size_t pl = strlen(quota[1].label);
      if (pl > sizeof(plan) - 1) pl = sizeof(plan) - 1;
      for (size_t c = 0; c < pl; ++c) {
        char ch = quota[1].label[c];
        plan[c] = (ch >= 'a' && ch <= 'z') ? (char)(ch - 'a' + 'A') : ch;
      }
      plan[pl] = '\0';
      hdFitText(plan, cx, qY + 3, contentW, 1, 1, RGB565(120, 125, 145), true);
    } else {
      hdFitText("QUOTA", cx, qY + 3, contentW, 1, 1, RGB565(120, 125, 145), true);
    }
    int16_t rowY = qY + 30;
    int n = quota[quotaProvider].windowCount;
    if (n > BUDDY_QUOTA_MAX_WINDOWS) n = BUDDY_QUOTA_MAX_WINDOWS;
    for (int j = 0; j < n; ++j) {
      const QuotaWindowState& win = quota[quotaProvider].windows[j];
      if (win.percent == 0xFF) continue;
      char label[24];
      if (j == 0) snprintf(label, sizeof(label), "5H");
      else if (j == 1) snprintf(label, sizeof(label), "7D");
      else if (quotaProvider == 0 && quota[0].label[0] != '\0') {
        snprintf(label, sizeof(label), "7D %s", quota[0].label);
      } else {
        snprintf(label, sizeof(label), "7D+");
      }
      hdDrawQuotaRow(win, label, cx, rowY, contentW);
      rowY += 34;
    }
    return;
  }

  // Full-height activity view (no matching quota for this Agent).
  hdDrawText("TOOL", cx, actY + 34, 1, labelColor);
  hdFitText(toolText, cx, actY + 54, contentW, 3, 2, toolColor);
  hdDrawText("WORKSPACE", cx, actY + 100, 1, labelColor);
  hdFitText(wsText, cx, actY + 120, contentW, 2, 1, wsColor);
  hdFitText(stats, cx, actY + 158, contentW, 1, 1, RGB565(120, 125, 145));

  if (waiting) {
    drawHints(actY + 212, actY + 252);
    return;
  }

  gfx->fillRect(cx, actY + 192, contentW, 2, dividerColor);
  hdDrawText("DETAIL", cx, actY + 200, 1, labelColor);
  if (detail && detail[0]) {
    hdDrawWrapped(detail, cx, actY + 220, contentW, 1, 20, 3, detailColor);
  }
  hdDrawText("RECENT", cx, actY + 298, 1, labelColor);
  if (!demo) {
    for (int i = 0; i < histCount && i < 4; ++i) {
      int16_t ly = actY + 320 + i * 20;
      uint16_t dot = hist[i].success ? RGB565(60, 210, 105) : RGB565(235, 90, 90);
      gfx->fillCircle(cx + 4, ly + 13, 4, dot);
      hdFitText(hist[i].name, cx + 16, ly, contentW - 16, 1, 1, RGB565(150, 155, 172));
    }
  }
}
