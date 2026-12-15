#!/usr/bin/env bash
# Regenerate voice_clips.h for the Buddy AMOLED approval prompt.
#
# Requires macOS (say + afconvert) and python3.  The generated clips are:
#   您有 (Tingting, zh_CN) + <Agent name> (Samantha, en_US) + 待审批请求
# at 8 kHz, 16-bit signed little-endian mono PCM.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$HERE/voice_clips.h}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

names=(Claude Codex Gemini Cursor Copilot Trae Qoder Factory CodeBuddy StepFun \
       OpenCode Qwen AntiGravity WorkBuddy Hermes Kimi Grok Cline Pi OpenClaw \
       Kiro MiniMax AiWork MiMo)

say -v Tingting -r 230 -o "$TMP/prefix.aiff" "您有"
say -v Tingting -r 230 -o "$TMP/suffix.aiff" "待审批请求"
for n in "${names[@]}"; do
  say -v Samantha -r 200 -o "$TMP/$n.aiff" "$n"
done

for f in "$TMP"/*.aiff; do
  base="$(basename "$f" .aiff)"
  afconvert -f WAVE -d LEI16@8000 -c 1 "$f" "$TMP/$base.wav"
done

python3 - "$TMP" "$OUT" "${names[@]}" <<'PY'
import sys
import wave
from pathlib import Path

tmp = Path(sys.argv[1])
out_path = Path(sys.argv[2])
names = sys.argv[3:]

out = []
out.append('#pragma once')
out.append('// Auto-generated voice clips for the Buddy AMOLED approval prompt.')
out.append('// Phrase: "您有 <Agent name> 待审批请求"')
out.append('// Parts: prefix/suffix = macOS Tingting (zh_CN) @ 230 wpm; names = Samantha (en_US) @ 200 wpm.')
out.append('// Format: 8 kHz, 16-bit signed little-endian mono PCM. Playback upsamples 2x to 16 kHz stereo I2S.')
out.append('// Regenerate with scripts/generate_voice_clips.sh (macOS `say` + afconvert).')
out.append('')
out.append('#include <stdint.h>')
out.append('#include <pgmspace.h>')
out.append('')
out.append('struct BuddyVoiceClip {')
out.append('  const uint8_t* data;')
out.append('  uint16_t bytes;')
out.append('};')
out.append('')

def emit(var, wav_path, comment):
    with wave.open(str(wav_path), 'rb') as w:
        assert w.getnchannels() == 1, wav_path
        assert w.getsampwidth() == 2, wav_path
        assert w.getframerate() == 8000, wav_path
        data = w.readframes(w.getnframes())
    out.append(f'// {comment} ({len(data)} bytes)')
    out.append(f'static const uint8_t {var}[] PROGMEM = {{')
    for i in range(0, len(data), 16):
        chunk = data[i:i + 16]
        out.append('  ' + ','.join(f'0x{b:02X}' for b in chunk) + ',')
    out.append('};')
    out.append('')

emit('BUDDY_VOICE_PREFIX', tmp / 'prefix.wav', '"您有"')
emit('BUDDY_VOICE_SUFFIX', tmp / 'suffix.wav', '"待审批请求"')
for i, name in enumerate(names):
    emit(f'BUDDY_VOICE_NAME_{i}', tmp / f'{name}.wav', name)

out.append('static const BuddyVoiceClip BUDDY_VOICE_NAMES[] = {')
for i, name in enumerate(names):
    out.append(f'  {{ BUDDY_VOICE_NAME_{i}, (uint16_t)sizeof(BUDDY_VOICE_NAME_{i}) }},  // {i}: {name}')
out.append('};')
out.append('')
out.append('constexpr uint8_t BUDDY_VOICE_SOURCE_COUNT = 24;')
out.append('')
out.append('static inline const BuddyVoiceClip& buddyVoiceNameForSource(uint8_t sourceId) {')
out.append('  if (sourceId >= BUDDY_VOICE_SOURCE_COUNT) sourceId = 0;')
out.append('  return BUDDY_VOICE_NAMES[sourceId];')
out.append('}')

out_path.write_text('\n'.join(out) + '\n')
print(f'wrote {out_path} ({len(out)} lines)')
PY
