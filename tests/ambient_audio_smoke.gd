extends SceneTree

const Ambient = preload("res://src/audio/ambient_audio.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var ambient := Ambient.new()
	root.add_child(ambient)
	await process_frame
	assert(ambient._headless)
	assert(ambient._player == null and ambient._cache.is_empty())
	ambient.set_mood("rain")
	ambient.set_volume(0.7)
	ambient.set_ducked(true)
	ambient.set_enabled(true)
	ambient._process(1.0)
	assert(ambient._player == null and ambient._cache.is_empty())
	ambient.set_volume(-1.0)
	assert(is_zero_approx(ambient._volume))
	ambient.set_volume(2.0)
	assert(is_equal_approx(ambient._volume, 1.0))
	# Explicit offline unit test of the synthesizer only: never play its output.
	var total_bytes := 0
	var began := Time.get_ticks_msec()
	for mood in Ambient.MOODS:
		var stream: AudioStreamWAV = ambient._make_stream(mood)
		assert(stream.format == AudioStreamWAV.FORMAT_16_BITS)
		assert(stream.mix_rate == 22050 and not stream.stereo)
		assert(stream.loop_mode == AudioStreamWAV.LOOP_FORWARD)
		assert(stream.loop_begin == 0 and stream.loop_end == 176400)
		var bytes: PackedByteArray = stream.data
		assert(bytes.size() == 352800)
		total_bytes += bytes.size()
		var peak := 0.0
		var max_delta := 0.0
		var previous := float(bytes.decode_s16(0)) / 32768.0
		var first := previous
		for index in range(1, 176400):
			var value := float(bytes.decode_s16(index * 2)) / 32768.0
			peak = maxf(peak, absf(value))
			max_delta = maxf(max_delta, absf(value - previous))
			previous = value
		assert(peak > 0.08 and peak < 0.6)
		assert(absf(first - previous) <= max_delta * 1.5)
	assert(total_bytes < 2 * 1024 * 1024)
	ambient.queue_free()
	await process_frame
	print("PASS: headless silent/no generation; 3 original 8-second PCM loops; no clipping or seam spike; cache=", total_bytes, " bytes; synth test=", Time.get_ticks_msec() - began, " ms")
	quit(0)
