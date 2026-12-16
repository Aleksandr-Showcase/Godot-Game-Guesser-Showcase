class_name AmbientAudio
extends Node
## Original, quiet synthesized ambience; no recordings or third-party music.
## Three lazily cached 8-second mono loops occupy about 1.1 MB in total.

const SAMPLE_RATE := 22050
const LOOP_SECONDS := 8.0
const FRAME_COUNT := 176400
const SYNTH_STEP := 4
const SYNTH_FRAMES := 44100
const OUTPUT_GAIN := 0.12
const MOODS: Array[String] = ["sunset", "rain", "night"]

var _mood := "sunset"
var _current_mood := ""
var _volume := 0.65
var _ducked := false
var _enabled := true
var _headless := false
var _gain := 0.0
var _player: AudioStreamPlayer
var _cache: Dictionary = {}


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	if _headless:
		# Tests and non-graphical tools must not generate buffers or open audio.
		set_process(false)
		return
	_player = AudioStreamPlayer.new()
	_player.name = "OriginalAmbientLoop"
	_player.volume_db = -80.0
	_player.bus = &"Master"
	add_child(_player)
	set_process(true)


func set_mood(id: String) -> void:
	_mood = id if id in MOODS else "sunset"


func set_volume(value: float) -> void:
	_volume = clampf(value, 0.0, 1.0)


func set_ducked(value: bool) -> void:
	_ducked = value


func set_enabled(value: bool) -> void:
	_enabled = value


func _process(delta: float) -> void:
	if _headless or not is_instance_valid(_player):
		return
	var changing_mood := _current_mood != _mood
	var target := OUTPUT_GAIN * _volume * (0.12 if _ducked else 1.0)
	if not _enabled or changing_mood:
		target = 0.0
	_gain = lerpf(_gain, target, 1.0 - exp(-delta * 7.0))
	_player.volume_db = linear_to_db(maxf(_gain, 0.00001))
	if _gain < 0.00015:
		if not _enabled or _volume <= 0.0:
			_player.stop()
		elif changing_mood:
			_activate_mood()
	if _enabled and _volume > 0.0 and not _current_mood.is_empty() and not changing_mood and not _player.playing:
		_player.play()


func _activate_mood() -> void:
	if _headless or not _enabled:
		return
	_player.stop()
	if not _cache.has(_mood):
		_cache[_mood] = _make_stream(_mood)
	_player.stream = _cache[_mood]
	_current_mood = _mood
	_player.play()


func _make_stream(mood: String) -> AudioStreamWAV:
	var notes: Array[float]
	match mood:
		"rain": notes = [146.8324, 174.6141, 220.0, 261.6256]
		"night": notes = [110.0, 130.8128, 164.8138, 246.9417]
		_: notes = [130.8128, 164.8138, 195.9977, 246.9417]
	# Quantizing frequencies to the loop's Fourier bins makes every oscillator
	# continue at the exact same phase on repetition, with no splice or click.
	var frequencies := PackedFloat64Array()
	for note in notes:
		frequencies.append(round(note * LOOP_SECONDS) / LOOP_SECONDS)
	var noise := PackedFloat32Array()
	var noise_state := 0.0
	if mood == "rain":
		noise.resize(SYNTH_FRAMES)
		var rng := RandomNumberGenerator.new()
		rng.seed = 274189
		for index in range(SYNTH_FRAMES):
			noise[index] = rng.randf_range(-1.0, 1.0)
		# Warm the low-pass filter with the end of the same periodic noise.
		# Its state at the first and last sample consequently matches.
		for index in range(SYNTH_FRAMES - 512, SYNTH_FRAMES):
			noise_state += 0.13 * (noise[index] - noise_state)
	# The deliberately soft voices contain no high partials. Synthesize at one
	# quarter rate, then interpolate to 22050 Hz to avoid a long UI stall.
	var samples := PackedFloat32Array()
	samples.resize(SYNTH_FRAMES)
	for index in range(SYNTH_FRAMES):
		var t := float(index * SYNTH_STEP) / SAMPLE_RATE
		var phase := TAU * t / LOOP_SECONDS
		var value := 0.0
		for voice in range(4):
			var frequency := frequencies[voice]
			var angle := TAU * frequency * t + voice * 0.61
			var swell := 0.72 + 0.16 * sin(phase + voice * 1.37)
			# Mostly fundamentals, with just a quiet second harmonic for warmth.
			value += 0.09 * swell * (sin(angle) + 0.14 * sin(angle * 2.0))
			var onset := float(voice) * 2.0 + 0.31
			var age := fposmod(t - onset, LOOP_SECONDS)
			var envelope := (1.0 - exp(-age * 14.0)) * exp(-age * 2.2)
			var echo_age := fposmod(t - onset - 0.28, LOOP_SECONDS)
			var echo := (1.0 - exp(-echo_age * 14.0)) * exp(-echo_age * 2.2)
			value += 0.036 * (envelope + echo * 0.32) * sin(angle * 2.0)
		if mood == "rain":
			noise_state += 0.13 * (noise[index] - noise_state)
			value += noise_state * 0.042
		if mood == "night":
			value *= 0.76
		samples[index] = value
	var pcm := PackedByteArray()
	pcm.resize(FRAME_COUNT * 2)
	for index in range(SYNTH_FRAMES):
		var next := samples[(index + 1) % SYNTH_FRAMES]
		for part in range(SYNTH_STEP):
			var value := lerpf(samples[index], next, float(part) / SYNTH_STEP)
			pcm.encode_s16((index * SYNTH_STEP + part) * 2, clampi(roundi(value * 32767.0), -32768, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = FRAME_COUNT
	stream.data = pcm
	return stream


func _exit_tree() -> void:
	set_process(false)
	if is_instance_valid(_player):
		_player.stop()
		_player.stream = null
	_cache.clear()
