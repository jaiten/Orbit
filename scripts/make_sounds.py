"""Writes Orbit's short completion sounds as WAV files for iOS (ios/App/Sounds).

The layers match OrbitSounds in windows/ui/rewards-ui.js (Windows synthesises them live). Each layer is
(kind, frequency Hz, start s, length s, volume, end frequency Hz):
  "sine" / "triangle": a tone with a 3 ms attack and an exponential fade; the pitch falls from the
      frequency to the end frequency over the first 35% of the layer (the "thock": a knock, not a beep).
  "noise": a short burst of white noise through a band-pass filter centred on the frequency (Q 1.2),
      the click of a key bottoming out. The end frequency is ignored.
Phone speakers barely play below ~200 Hz, so bodies start around 300 Hz and fall: low to the ear,
still audible on the speaker.
Run: python3 scripts/make_sounds.py
"""
import math, random, struct, wave
from pathlib import Path

SOUNDS = {
    # A check-off: a soft wooden key press.
    "orbit-tick": [
        ("sine", 300, 0, 0.12, 0.16, 120),
        ("triangle", 600, 0, 0.05, 0.035, 260),
        ("noise", 2400, 0, 0.014, 0.05, 0),
    ],
    # A finished day: four mallet knocks rising through a C major chord, the last one ringing longer.
    "orbit-day": [
        ("sine", 523.25, 0, 0.22, 0.09, 392), ("noise", 3000, 0, 0.01, 0.03, 0),
        ("sine", 659.25, 0.09, 0.22, 0.09, 494), ("noise", 3200, 0.09, 0.01, 0.03, 0),
        ("sine", 783.99, 0.18, 0.24, 0.09, 587), ("noise", 3400, 0.18, 0.01, 0.03, 0),
        ("sine", 1046.5, 0.3, 0.6, 0.08, 1000), ("triangle", 523.25, 0.3, 0.4, 0.04, 500),
        ("noise", 3600, 0.3, 0.012, 0.035, 0),
    ],
    # A new badge: two warm knocks, a fifth apart.
    "orbit-badge": [
        ("sine", 440, 0, 0.18, 0.11, 300), ("noise", 2800, 0, 0.012, 0.04, 0),
        ("sine", 659.25, 0.11, 0.45, 0.09, 620), ("triangle", 329.6, 0.11, 0.3, 0.035, 300),
        ("noise", 3200, 0.11, 0.012, 0.04, 0),
    ],
}
RATE = 44100
# Phones play quieter than a desktop's Web Audio graph; scale up while keeping headroom.
GAIN = 4.0
ATTACK = 0.003

def bandpass(signal, centre, q=1.2):
    """RBJ biquad band-pass (constant 0 dB peak), the same filter Web Audio's BiquadFilterNode uses."""
    w = 2 * math.pi * centre / RATE
    alpha = math.sin(w) / (2 * q)
    b0, b2, a0, a1, a2 = alpha, -alpha, 1 + alpha, -2 * math.cos(w), 1 - alpha
    out, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for x in signal:
        y = (b0 * x + b2 * x2 - a1 * y1 - a2 * y2) / a0
        out.append(y); x2, x1, y2, y1 = x1, x, y1, y
    return out

def envelope(t, dur, vol):
    return t / ATTACK if t < ATTACK else (0.0001 / vol) ** ((t - ATTACK) / (dur - ATTACK))

def render(layers):
    rng = random.Random(7)  # the same click every time the script runs
    length = max(at + dur for _, _, at, dur, _, _ in layers) + 0.05
    samples = [0.0] * int(length * RATE)
    for kind, freq, at, dur, vol, end in layers:
        start, count = int(at * RATE), int(dur * RATE)
        if kind == "noise":
            burst = bandpass([rng.uniform(-1, 1) for _ in range(count)], freq)
            for i, s in enumerate(burst):
                samples[start + i] += vol * GAIN * envelope(i / RATE, dur, vol) * s
            continue
        phase = 0.0
        for i in range(count):
            t = i / RATE
            f = freq * (end / freq) ** min(1, t / (dur * 0.35)) if end else freq
            phase += 2 * math.pi * f / RATE
            wave_value = math.sin(phase) if kind == "sine" else 2 / math.pi * math.asin(math.sin(phase))
            samples[start + i] += vol * GAIN * envelope(t, dur, vol) * wave_value
    peak = max(abs(s) for s in samples)
    return [s * 0.9 / peak for s in samples] if peak > 0.9 else samples

out = Path(__file__).resolve().parents[1] / "ios/App/Sounds"
out.mkdir(parents=True, exist_ok=True)
for name, layers in SOUNDS.items():
    with wave.open(str(out / f"{name}.wav"), "wb") as file:
        file.setnchannels(1); file.setsampwidth(2); file.setframerate(RATE)
        file.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in render(layers)))
    print("Wrote", out / f"{name}.wav")
