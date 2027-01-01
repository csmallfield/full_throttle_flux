"""The sounds of The Drop's storm, all worked out here from noise: sounds/the_drop.

    python tools/the_drop/make_storm_sounds.py                 makes them (needs numpy, scipy and ffmpeg with libvorbis)
    python tools/the_drop/make_storm_sounds.py --check DIR     measures the files and draws their spectrograms into DIR

Loops (stereo). Their noise is shaped in a circle: the last piece runs into the first as any other does, so there's no seam to hide. They begin where they're quietest.
  wind_body     the storm's low roar, buffeting
  wind_howl     three wide resonances that wander: the cold howl
  wind_whistle  thin ones, high up, that come and go
  wind_snow     the hiss of driven snow
  surf_far      the sea from high up: a deep rumble
  surf_near     breaking water close by
Once each (mono, and .wav: Godot takes 0.6 ms to start an .ogg, and these start in a race), from the moment the water goes up:
  wave_hit_1..5   a wave beats on rock or on the road's wall: a thump, the crack of the water, its roar, spray, drops that fall back
  wave_far_1..3   the same from far off: a dull boom that rolls away
drop_storm_sound.gd plays them and decides how loud each one is.
"""
import os
import subprocess
import sys

import numpy as np
from scipy import signal

RATE = 44100
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "sounds", "the_drop"))
WIN, HOP = 4096, 1024
LOUD = {"wind_body": -20.0, "wind_howl": -20.0, "wind_whistle": -24.0, "wind_snow": -26.0, "surf_far": -20.0, "surf_near": -20.0}     # LUFS of the files
QUALITY = {"wind_snow": 4}
WAV_RATE = {"wave_hit": 32000, "wave_far": 16000}       # there's nothing in them above half of that


def db(x):
	return 10.0 ** (np.asarray(x) / 20.0)


def wander(dice, frames, seconds, slow, fast):
	"""A smooth random line that ends where it began, mean 0, mostly within -1..1. slow, fast: seconds of its longest and shortest swings."""
	t = np.arange(frames) / frames
	out = np.zeros(frames)
	lo = max(1, int(round(seconds / slow)))
	hi = max(lo + 1, int(round(seconds / fast)))
	for k in range(lo, hi + 1):
		out += np.cos(2 * np.pi * (k * t + dice.random())) * dice.normal() * (lo / k) ** 0.5
	return out / (np.std(out) * 1.9 + 1e-9)


def frames_of(seconds):
	return int(round(seconds * RATE / HOP))


def shaped(dice, gain):
	"""White noise whose spectrum is `gain` (frames x bins), in a circle."""
	frames, n = gain.shape[0], gain.shape[0] * HOP
	noise = dice.normal(size=n)
	window = np.sqrt(signal.windows.hann(WIN, sym=False))
	at = (np.arange(frames)[:, None] * HOP + np.arange(WIN)[None, :] - WIN // 2) % n
	pieces = np.fft.irfft(np.fft.rfft(noise[at] * window, axis=1) * gain, axis=1) * window
	out = np.zeros(n)
	np.add.at(out, at, pieces)
	return out / (WIN / HOP / 2)


HZ = np.fft.rfftfreq(WIN, 1.0 / RATE)
OCT = np.log2(np.maximum(HZ, 1.0))


def slopes(low, high, low_db=18.0, high_db=12.0):
	"""Flat from low to high, falling by so many dB for each octave beyond."""
	g = -np.maximum(np.log2(low) - OCT, 0.0) * low_db - np.maximum(OCT - np.log2(high), 0.0) * high_db
	out = db(g)
	out[0] = 0.0
	return out


def hump(centre, wide):
	"""A resonance: centre in Hz for each frame, wide in octaves."""
	d = (OCT[None, :] - np.log2(np.asarray(centre))[:, None]) / wide
	return 1.0 / (1.0 + d * d) ** 1.5


def stereo(make, dice, together=0.55):
	"""Two ears: partly the same, more so in the low. make(dice) gives one channel."""
	state = dice.bit_generator.state
	a, b, c = (make(np.random.default_rng(dice.integers(1 << 30))) for _ in range(3))
	dice.bit_generator.state = state
	dice.random()
	s = np.sqrt(together)
	d = np.sqrt(1.0 - together)
	out = np.stack([s * a + d * b, s * a + d * c])
	# the lowest octaves the same on both sides
	spectrum = np.fft.rfft(out, axis=1)
	hz = np.fft.rfftfreq(out.shape[1], 1.0 / RATE)
	keep = np.clip((hz - 60.0) / 120.0, 0.0, 1.0)
	mid = (spectrum[0] + spectrum[1]) / 2
	side = (spectrum[0] - spectrum[1]) / 2 * keep
	return np.fft.irfft(np.stack([mid + side, mid - side]), n=out.shape[1], axis=1)


# --- loops ---

def wind_body(dice):
	seconds, frames = 23.4, frames_of(23.4)
	edges = [(45, 95), (95, 190), (190, 380), (380, 760), (760, 1900)]
	levels = [-4.0, 0.0, -4.5, -11.0, -20.0]
	swings = [(wander(dice, frames, seconds, 9.0, 0.9) * 3.5 + wander(dice, frames, seconds, 1.2, 0.22) * 2.2) for _ in edges]
	all_of_it = wander(dice, frames, seconds, 12.0, 2.5) * 2.0
	gain = np.zeros((frames, len(HZ)))
	for (low, high), level, swing in zip(edges, levels, swings):
		gain += db(level + swing + all_of_it)[:, None] * slopes(low, high, 14.0, 14.0)[None, :]
	return stereo(lambda d: shaped(d, gain), dice, 0.5)


def wind_howl(dice):
	seconds, frames = 31.2, frames_of(31.2)
	out = 0.0
	for centre, sway, wide, level, side in [(310.0, 0.42, 0.13, 0.0, -0.45), (520.0, 0.38, 0.10, -3.0, 0.5), (840.0, 0.34, 0.085, -8.0, -0.1)]:
		hz = centre * 2.0 ** (wander(dice, frames, seconds, 11.0, 1.9) * sway)
		much = level + wander(dice, frames, seconds, 8.0, 1.3) * 7.0 + wander(dice, frames, seconds, 0.9, 0.25) * 1.2
		gain = db(much)[:, None] * (hump(hz, wide) + 0.10 * hump(hz * 2.02, wide))
		one = stereo(lambda d: shaped(d, gain), dice, 0.45)
		out = out + one * np.array([[np.cos((side + 1) * np.pi / 4)], [np.sin((side + 1) * np.pi / 4)]])
	return out


def wind_whistle(dice):
	seconds, frames = 27.1, frames_of(27.1)
	out = 0.0
	for centre, sway, wide, side in [(1180.0, 0.33, 0.021, -0.55), (1650.0, 0.28, 0.018, 0.6), (2260.0, 0.22, 0.016, 0.1)]:
		hz = centre * 2.0 ** (wander(dice, frames, seconds, 9.0, 1.4) * sway)
		much = np.clip(wander(dice, frames, seconds, 7.0, 1.1), -1.2, 1.0) * 13.0 - (centre / 1180.0 - 1.0) * 7.0
		gain = db(much)[:, None] * (hump(hz, wide) + 0.05 * hump(hz, 0.16))
		one = stereo(lambda d: shaped(d, gain), dice, 0.6)
		out = out + one * np.array([[np.cos((side + 1) * np.pi / 4)], [np.sin((side + 1) * np.pi / 4)]])
	return out


def wind_snow(dice):
	seconds, frames = 14.6, frames_of(14.6)
	centre = 4300.0 * 2.0 ** (wander(dice, frames, seconds, 6.0, 0.8) * 0.45)
	much = wander(dice, frames, seconds, 5.0, 0.7) * 4.0 + wander(dice, frames, seconds, 0.6, 0.15) * 2.0
	gain = db(much)[:, None] * (hump(centre, 0.75) * slopes(1500, 9000, 12.0, 18.0)[None, :])
	return stereo(lambda d: shaped(d, gain), dice, 0.25)


def surf_far(dice):
	seconds, frames = 28.3, frames_of(28.3)
	gain = np.zeros((frames, len(HZ)))
	for low, high, level in [(38, 80, 0.0), (80, 170, -2.0), (170, 420, -12.0), (420, 900, -24.0)]:
		much = level + wander(dice, frames, seconds, 9.5, 3.0) * 4.0 + wander(dice, frames, seconds, 2.0, 0.5) * 1.5
		gain += db(much)[:, None] * slopes(low, high, 16.0, 16.0)[None, :]
	return stereo(lambda d: shaped(d, gain), dice, 0.5)


def surf_near(dice):
	"""Seven waves that break one over the other: each is dull as it rises, opens up as it breaks, and hisses out."""
	seconds, frames = 29.7, frames_of(29.7)
	t = np.arange(frames) * HOP / RATE
	gain = db(-13.0) * np.repeat(slopes(110, 900, 12.0, 7.0)[None, :], frames, axis=0)
	out = stereo(lambda d: shaped(d, gain), dice, 0.35)
	for k in range(7):
		since = (t - (k + 0.6 * dice.random()) * seconds / 7.0) % seconds
		strong = -7.0 * dice.random()
		rises = np.clip(since / 1.3, 0.0, 1.0) ** 2
		body = rises * np.exp(-np.maximum(since - 1.3, 0.0) / 1.9)
		foam = np.clip((since - 0.7) / 1.0, 0.0, 1.0) * np.exp(-np.maximum(since - 1.7, 0.0) / 3.0)
		gain = body[:, None] * slopes(85, 700, 12.0, 8.0)[None, :] + foam[:, None] * db(-15.0) * slopes(900, 5200, 9.0, 12.0)[None, :]
		# nothing is left of it when it comes round
		gain *= np.clip((seconds - since) / 2.0, 0.0, 1.0)[:, None] * db(strong)
		side = dice.uniform(-0.7, 0.7)
		one = stereo(lambda d: shaped(d, gain), dice, 0.55)
		out = out + one * np.array([[np.cos((side + 1) * np.pi / 4)], [np.sin((side + 1) * np.pi / 4)]]) * 1.3
	return out


# --- waves that hit ---

def band(dice, n, low, high, order=2):
	return signal.sosfilt(signal.butter(order, [low, high], "bandpass", fs=RATE, output="sos"), dice.normal(size=n + 4000))[4000:]


def rolled(x, dice, seconds, low, high, much):
	"""What rock and water throw back: no room, only a soft tail."""
	n = int(seconds * RATE)
	t = np.arange(n) / RATE
	tail = band(dice, n, low, high) * np.exp(-t / (seconds / 4.5)) * np.clip(t / 0.05, 0.0, 1.0)
	tail /= np.sqrt(np.sum(tail ** 2))
	return x + much * signal.fftconvolve(x, tail)[:len(x)]


START = 0.010      # s: silence before the water hits, so that it isn't cut


def wave_hit(dice):
	seconds = 4.6
	n = int(seconds * RATE)
	t = np.arange(n) / RATE - START
	on = (t >= 0).astype(float)
	p = np.maximum(t, 0.0)
	# the thump: a big soft drum whose tone falls
	top = dice.uniform(88, 118)
	end = dice.uniform(40, 50)
	hz = end + (top - end) * np.exp(-p / 0.07)
	thump = np.sin(2 * np.pi * np.cumsum(hz) / RATE) * np.exp(-p / dice.uniform(0.20, 0.30)) * np.clip(p / 0.004, 0, 1)
	thump += 0.9 * band(dice, n, 45, 170) / 0.06 * 0.35 * np.exp(-p / 0.28) * np.clip(p / 0.008, 0, 1)
	# the crack of a sheet of water on stone, torn: three to five slaps close together
	crack = np.zeros(n)
	for k in range(dice.integers(3, 6)):
		late = 0.0 if k == 0 else dice.uniform(0.02, 0.20)
		q = np.maximum(p - late, 0.0)
		crack += band(dice, n, dice.uniform(180, 320), dice.uniform(1900, 3400)) * np.exp(-q / dice.uniform(0.035, 0.075)) * np.clip(q / 0.0025, 0, 1) * (1.0 if k == 0 else dice.uniform(0.35, 0.8))
	# its roar going up, and duller as it falls apart
	roar = band(dice, n, 130, 900) * np.clip(p / 0.06, 0, 1) * np.exp(-p / dice.uniform(0.60, 0.85))
	roar += 0.5 * band(dice, n, 600, 2600) * np.clip(p / 0.10, 0, 1) * np.exp(-p / dice.uniform(0.40, 0.60))
	# spray in the air, and the drops that come down on rock and water
	spray = band(dice, n, 2200, 8200) * np.clip(p / 0.22, 0, 1) ** 1.5 * np.exp(-p / dice.uniform(0.75, 1.05))
	falls = np.zeros(n)
	drops = int(dice.integers(700, 1000))
	when = START + np.clip(dice.normal(1.9, 0.62, drops), 0.5, 4.2)
	ring = np.arange(int(0.012 * RATE)) / RATE
	for w in when:
		at = int(w * RATE)
		if at + len(ring) < n:
			falls[at:at + len(ring)] += np.sin(2 * np.pi * dice.uniform(900, 4600) * ring + dice.random() * 6.3) * np.exp(-ring / dice.uniform(0.0008, 0.003)) * dice.random() ** 2.5
	wash = band(dice, n, 350, 2800) * np.exp(-((p - 2.0) / 0.75) ** 2)
	parts = [(thump, 0.95), (crack, 0.95), (roar, 0.95), (spray, 0.34), (falls, 0.20), (wash, 0.10)]
	out = np.zeros(n)
	for x, much in parts:
		x = x * on
		out += much * x / np.max(np.abs(signal.sosfiltfilt(signal.butter(1, 8000, fs=RATE, output="sos"), x)))
	out = rolled(out, dice, 2.0, 140, 1700, 0.30)
	return tidy(out)


def wave_far(dice):
	seconds = 5.2
	n = int(seconds * RATE)
	p = np.maximum(np.arange(n) / RATE - START, 0.0)
	boom = band(dice, n, 42, 130) * np.clip(p / 0.05, 0, 1) * np.exp(-p / dice.uniform(0.55, 0.8))
	body = band(dice, n, 120, 420) * np.clip(p / 0.09, 0, 1) * np.exp(-p / dice.uniform(0.5, 0.7))
	out = boom / np.max(np.abs(boom)) + 0.7 * body / np.max(np.abs(body))
	out = rolled(out, dice, 3.4, 60, 520, 0.75)
	return tidy(out)


def tidy(x):
	n = len(x)
	x = signal.sosfiltfilt(signal.butter(2, 28, "highpass", fs=RATE, output="sos"), x)
	x = np.tanh(x / np.max(np.abs(x)) * 1.5)        # the first peak rounded off: louder for the same peak
	edge = int(0.8 * RATE)
	x[-edge:] *= np.cos(np.linspace(0, np.pi / 2, edge)) ** 2
	x[:int(0.004 * RATE)] *= np.linspace(0, 1, int(0.004 * RATE))
	return (x / np.max(np.abs(x)) * db(-2.5))[None, :n]


# --- measuring ---

def weighted(x):
	"""K-weighting of ITU-R BS.1770 at 44.1 kHz."""
	f0, g, q = 1681.974450955533, 3.999843853973347, 0.7071752369554196
	k = np.tan(np.pi * f0 / RATE)
	vh = 10 ** (g / 20)
	vb = vh ** 0.4996667741545416
	a0 = 1 + k / q + k * k
	x = signal.lfilter([(vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0], [1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0], x)
	f0, q = 38.13547087602444, 0.5003270373238773
	k = np.tan(np.pi * f0 / RATE)
	a0 = 1 + k / q + k * k
	return signal.lfilter([1, -2, 1], [1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0], x)


def lufs(x):
	return -0.691 + 10 * np.log10(np.sum(np.mean(weighted(x) ** 2, axis=1)) + 1e-12)


def quietest(x):
	"""Where a loop is quietest for 40 ms: there it begins, because the ogg is least exact at its two ends."""
	w = int(0.04 * RATE)
	power = np.sum(x ** 2, axis=0)
	smooth = np.convolve(np.concatenate([power[-w:], power, power[:w]]), np.hanning(w), "same")[w:-w]
	return int(np.argmin(smooth))


def save(name, x):
	x = x - np.mean(x, axis=1, keepdims=True)
	if name in LOUD:
		x = x * db(LOUD[name] - lufs(x))
		top = np.max(np.abs(x))
		if top > db(-3.0):
			print("   %s: peaks at %.1f dB, turned down" % (name, 20 * np.log10(top)))
			x *= db(-3.0) / top
		x = np.roll(x, -quietest(x), axis=1)
	rate = WAV_RATE.get(name[:8])
	to = os.path.join(OUT, name + (".wav" if rate else ".ogg"))
	how = ["-ar", str(rate), "-c:a", "pcm_s16le"] if rate else ["-c:a", "libvorbis", "-q:a", str(QUALITY.get(name, 5))]
	subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", str(x.shape[0]), "-i", "-", "-map_metadata", "-1", "-fflags", "+bitexact",
			"-flags:a", "+bitexact"] + how + [to], input=x.T.astype("<f4").tobytes(), check=True)
	print("%-14s %5.1f s  %4d KB" % (name, x.shape[1] / RATE, os.path.getsize(to) // 1024))


def read(path):
	channels = int(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=channels", "-of", "csv=p=0", path], capture_output=True, text=True, check=True).stdout.split()[0])
	raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ar", str(RATE), "-"], capture_output=True, check=True).stdout
	return np.frombuffer(raw, "<f4").reshape(-1, channels).T.astype(float)


def seam(x):
	"""How the place where a loop starts again compares with all the others: the sharpest jump there (1 ms), and its high noise (6 ms), each as the
	share of places elsewhere that are sharper."""
	y = np.concatenate([x[:, -RATE:], x[:, :RATE]], axis=1)
	sharp = lambda z: np.max(np.abs(np.diff(z, n=2, axis=1)), axis=0)
	w = int(0.001 * RATE)
	here = np.max(sharp(y[:, RATE - w:RATE + w]))
	all_of_it = sharp(x)
	blocks = np.max(all_of_it[:len(all_of_it) // (2 * w) * (2 * w)].reshape(-1, 2 * w), axis=1)
	v = int(0.003 * RATE)
	high = lambda z: np.sum(np.diff(z, n=2, axis=1) ** 2, axis=0)
	here2 = np.sum(high(y[:, RATE - v:RATE + v]))
	e = high(x)
	blocks2 = np.sum(e[:len(e) // (2 * v) * (2 * v)].reshape(-1, 2 * v), axis=1)
	return np.mean(blocks > here), np.mean(blocks2 > here2)


def check(to):
	import matplotlib
	matplotlib.use("Agg")
	import matplotlib.pyplot as plt
	os.makedirs(to, exist_ok=True)
	names = sorted(n for n in os.listdir(OUT) if n.endswith((".ogg", ".wav")))
	fig, axes = plt.subplots(len(names), 1, figsize=(15, 2.6 * len(names)))
	print("%-14s %7s %8s %8s %9s %s" % ("", "s", "peak dB", "LUFS", "DC", "sharper than the seam, share of the loop"))
	for ax, file in zip(axes, names):
		name = file[:-4]
		x = read(os.path.join(OUT, file))
		line = "%-14s %7.2f %8.2f %8.1f %9.1e" % (name, x.shape[1] / RATE, 20 * np.log10(np.max(np.abs(x))), lufs(x), np.max(np.abs(np.mean(x, axis=1))))
		if name in LOUD:
			a, b = seam(x)
			line += "  %.0f %% and %.0f %%" % (a * 100, b * 100)
			x = np.concatenate([x[:, -4 * RATE:], x], axis=1)       # its seam is 4 s in
		else:
			line += "  first 1 %% of the peak at %.1f ms, last sample %.1e" % (1000 * np.argmax(np.abs(x[0]) > 0.01 * np.max(np.abs(x))) / RATE, abs(x[0, -1]))
		print(line)
		f, t, s = signal.spectrogram(x[0], RATE, nperseg=4096, noverlap=3072)
		ax.pcolormesh(t, f[1:], 10 * np.log10(s[1:] + 1e-13), vmin=-115, vmax=-45, cmap="magma", shading="auto")
		ax.set_yscale("log"); ax.set_ylim(30, 16000); ax.set_title(name, loc="left", fontsize=9)
		if name in LOUD:
			ax.axvline(4.0, color="cyan", lw=0.5)
	fig.tight_layout()
	fig.savefig(os.path.join(to, "sounds.png"), dpi=65)


def main():
	if "--check" in sys.argv:
		check(sys.argv[sys.argv.index("--check") + 1])
		return
	os.makedirs(OUT, exist_ok=True)
	for k, make in enumerate([wind_body, wind_howl, wind_whistle, wind_snow, surf_far, surf_near]):
		save(make.__name__, make(np.random.default_rng(100 + k)))
	for k in range(5):
		save("wave_hit_%d" % (k + 1), wave_hit(np.random.default_rng(200 + k)))
	for k in range(3):
		save("wave_far_%d" % (k + 1), wave_far(np.random.default_rng(300 + k)))


if __name__ == "__main__":
	main()
