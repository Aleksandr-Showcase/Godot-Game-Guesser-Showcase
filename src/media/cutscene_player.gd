class_name CutscenePlayer
extends Control
## A local, cinematic video surface. There is deliberately no player UI, pause,
## replay or illustrative fallback. External OGVs stay beside the executable.

signal closed
signal playback_started(game_id: String)
signal unavailable(message: String)

const FADE_SECONDS := 0.8
const SKIP_FADE_SECONDS := 0.45
const HOLD_SECONDS := 0.85
const START_TIMEOUT := 4.0
const STALL_TIMEOUT := 5.0
const UNKNOWN_LENGTH_TIMEOUT := 600.0

enum State { IDLE, STARTING, PLAYING, OUTRO, CLOSED }

var _game: Dictionary = {}
var _runtime_dir := ""
var _user_volume := 0.65
var _reduced_motion := false
var _configured := false
var _generation := 0
var _state := State.IDLE
var _video: VideoStreamPlayer
var _black: ColorRect
var _hold_overlay: Control
var _duration := 0.0
var _startup_elapsed := 0.0
var _intro_elapsed := 0.0
var _wall_elapsed := 0.0
var _started_ticks_msec := 0
var _stall_elapsed := 0.0
var _inactive_elapsed := 0.0
var _last_position := 0.0
var _has_frame := false
var _started_sent := false
var _unavailable_sent := false
var _closed_sent := false
var _mouse_armed := true
var _space_armed := true
var _mouse_down := false
var _space_down := false
var _hold_elapsed := 0.0
var _outro_elapsed := 0.0
var _outro_duration := FADE_SECONDS
var _outro_alpha := 0.0
var _outro_volume := 0.0


func setup(game: Dictionary, runtime_dir: String, volume: float, reduced_motion: bool = false) -> void:
	_game = game.duplicate(true)
	_runtime_dir = runtime_dir
	_user_volume = clampf(volume, 0.0, 1.0)
	_reduced_motion = reduced_motion
	_configured = true
	if is_inside_tree():
		_prepare()


func _ready() -> void:
	position = Vector2.ZERO
	size = Vector2(1600, 900)
	mouse_filter = Control.MOUSE_FILTER_STOP
	resized.connect(_fit_video)
	if _configured:
		_prepare()


func _prepare() -> void:
	_generation += 1
	_cleanup_video()
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_state = State.STARTING
	_duration = 0.0
	_startup_elapsed = 0.0
	_intro_elapsed = 0.0
	_wall_elapsed = 0.0
	_started_ticks_msec = 0
	_stall_elapsed = 0.0
	_inactive_elapsed = 0.0
	_last_position = 0.0
	_has_frame = false
	_started_sent = false
	_unavailable_sent = false
	_closed_sent = false
	_mouse_down = false
	_space_down = false
	_hold_elapsed = 0.0
	# A click/key which opened the scene never becomes a skip gesture.
	_mouse_armed = not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	_space_armed = not Input.is_key_pressed(KEY_SPACE)
	_video = VideoStreamPlayer.new()
	_video.name = "CutsceneVideo"
	_video.expand = true
	_video.autoplay = false
	_video.loop = false
	_video.volume = 0.0
	_video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_video.finished.connect(_on_video_finished)
	add_child(_video)
	_black = ColorRect.new()
	_black.name = "CinematicFade"
	_black.color = Color.BLACK
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_black)
	_hold_overlay = Control.new()
	_hold_overlay.name = "HoldToSkipHint"
	_hold_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hold_overlay.draw.connect(_draw_hold_hint)
	add_child(_hold_overlay)
	_fit_video()
	set_process(true)
	set_process_input(true)
	queue_redraw()
	call_deferred("_start_video", _generation)


func _start_video(generation: int) -> void:
	if generation != _generation or _state != State.STARTING or not is_inside_tree():
		return
	var relative := str(_game.get("video_file", ""))
	if relative.is_empty() or relative.is_absolute_path() or relative.replace("\\", "/").split("/").has(".."):
		_fail("Для этой игры не указан корректный локальный видеофайл.")
		return
	var path := _runtime_dir.path_join(relative).simplify_path()
	if path.begins_with("res://") or path.begins_with("user://"):
		path = ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(path):
		_fail("Видеосцена пока не добавлена: %s" % relative)
		return
	if relative.get_extension().to_lower() != "ogv" or not _has_theora_header(path):
		_fail("Видеосцену не удалось прочитать. Нужен исправный файл Ogg Theora (.ogv).")
		return
	var stream := VideoStreamTheora.new()
	stream.file = path
	_video.stream = stream
	_video.paused = false
	_video.volume = 0.0
	_video.play()
	_duration = maxf(0.0, _video.get_stream_length())
	_fit_video()


func _has_theora_header(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var bytes := file.get_buffer(mini(file.get_length(), 65536))
	file.close()
	if bytes.size() < 64 or bytes.slice(0, 4).get_string_from_ascii() != "OggS":
		return false
	for index in range(0, bytes.size() - 7):
		if bytes[index] == 0x80 and bytes.slice(index + 1, index + 7).get_string_from_ascii() == "theora":
			return true
	return false


func _process(delta: float) -> void:
	if _state == State.CLOSED or _state == State.IDLE:
		return
	if _state == State.OUTRO:
		_outro_elapsed += delta
		var progress := smoothstep(0.0, _outro_duration, _outro_elapsed)
		_black.color.a = lerpf(_outro_alpha, 1.0, progress)
		_video.volume = minf(_user_volume, lerpf(_outro_volume, 0.0, progress))
		if _outro_elapsed >= _outro_duration:
			_finish_closed()
		return
	_startup_elapsed += delta
	var texture := _video.get_video_texture()
	var valid_frame := texture != null and texture.get_width() > 1 and texture.get_height() > 1
	if not _has_frame:
		if valid_frame and _video.is_playing():
			_has_frame = true
			_state = State.PLAYING
			_started_ticks_msec = Time.get_ticks_msec()
			if not _started_sent:
				_started_sent = true
				playback_started.emit(str(_game.get("id", "")))
		elif _startup_elapsed >= START_TIMEOUT:
			_fail("Видеосцену не удалось запустить. Проверьте целостность файла ролика.")
			return
		else:
			return
	_intro_elapsed += delta
	_wall_elapsed += delta
	var position := maxf(0.0, _video.stream_position)
	if _duration <= 0.0:
		_duration = maxf(0.0, _video.get_stream_length())
	if position > _last_position + 0.002:
		_stall_elapsed = 0.0
		_last_position = position
	else:
		_stall_elapsed += delta
	_inactive_elapsed = 0.0 if _video.is_playing() else _inactive_elapsed + delta
	if _stall_elapsed >= STALL_TIMEOUT or _inactive_elapsed >= 0.4:
		_fail("Воспроизведение видеосцены прервалось. Вернитесь к результату и проверьте файл ролика.")
		return
	if (_duration > 0.0 and _wall_elapsed > _duration + 6.0) or (_duration <= 0.0 and _wall_elapsed > UNKNOWN_LENGTH_TIMEOUT):
		_fail("Видеосцена не завершилась корректно. Возвращаемся к результату.")
		return
	var gain := _envelope_gain(position, _intro_elapsed)
	_black.color.a = 1.0 - gain
	_video.volume = _user_volume * gain
	if _mouse_down or _space_down:
		_hold_elapsed = minf(_hold_elapsed + delta, HOLD_SECONDS)
		_hold_overlay.queue_redraw()
		if _hold_elapsed >= HOLD_SECONDS:
			request_skip()
	else:
		_reset_hold()
	_fit_video()


func _envelope_gain(position: float, entrance_elapsed: float) -> float:
	var gain := smoothstep(0.0, FADE_SECONDS, entrance_elapsed)
	if _duration > 0.0:
		gain = minf(gain, smoothstep(0.0, FADE_SECONDS, maxf(0.0, _duration - position)))
	return clampf(gain, 0.0, 1.0)


func request_skip() -> void:
	if _state == State.OUTRO or _state == State.CLOSED or _state == State.IDLE:
		return
	_begin_outro(SKIP_FADE_SECONDS)


func _begin_outro(seconds: float) -> void:
	if _state == State.OUTRO or _state == State.CLOSED:
		return
	_state = State.OUTRO
	_outro_elapsed = 0.0
	_outro_duration = maxf(seconds, 0.01)
	_outro_alpha = _black.color.a
	_outro_volume = minf(_video.volume, _user_volume)
	_mouse_down = false
	_space_down = false
	_reset_hold()


func _on_video_finished() -> void:
	if _state == State.CLOSED or _state == State.OUTRO:
		return
	var real_elapsed := float(Time.get_ticks_msec() - _started_ticks_msec) / 1000.0
	if not _has_frame:
		_fail("Файл видеосцены не удалось декодировать.")
	elif _duration > 3.0 and _last_position + 1.5 < _duration and real_elapsed + 1.5 < _duration:
		_fail("Видеосцена оборвалась раньше конца. Проверьте целостность файла ролика.")
	elif _black.color.a >= 0.985 or _user_volume <= 0.0 and _envelope_gain(_last_position, _intro_elapsed) < 0.02:
		_finish_closed()
	else:
		# Unknown lengths and a late finished signal still get a graceful exit.
		_begin_outro(FADE_SECONDS)


func _input(event: InputEvent) -> void:
	if _state == State.CLOSED or _state == State.IDLE:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_set_mouse_pressed(event.pressed)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		if event.echo:
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_SPACE or event.physical_keycode == KEY_SPACE:
			_set_space_pressed(event.pressed)
		elif event.keycode == KEY_ESCAPE and event.pressed:
			request_skip()
		elif event.keycode == KEY_F11:
			# Preserve the host application's window/full-screen shortcut.
			return
		get_viewport().set_input_as_handled()


func _set_mouse_pressed(pressed: bool) -> void:
	if not pressed:
		_mouse_armed = true
		_mouse_down = false
	elif _mouse_armed:
		_mouse_down = true
	if not _mouse_down and not _space_down:
		_reset_hold()


func _set_space_pressed(pressed: bool) -> void:
	if not pressed:
		_space_armed = true
		_space_down = false
	elif _space_armed:
		_space_down = true
	if not _mouse_down and not _space_down:
		_reset_hold()


func _reset_hold() -> void:
	if _hold_elapsed <= 0.0:
		return
	_hold_elapsed = 0.0
	if is_instance_valid(_hold_overlay):
		_hold_overlay.queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_mouse_down = false
		_space_down = false
		_mouse_armed = false
		_space_armed = false
		_reset_hold()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_mouse_armed = not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		_space_armed = not Input.is_key_pressed(KEY_SPACE)


func _fit_video() -> void:
	if not is_instance_valid(_video):
		return
	var area := size if size.x > 0 and size.y > 0 else Vector2(1600, 900)
	if is_instance_valid(_black):
		_black.size = area
	if is_instance_valid(_hold_overlay):
		_hold_overlay.size = area
	var texture := _video.get_video_texture()
	if texture == null or texture.get_width() < 1 or texture.get_height() < 1:
		_video.position = Vector2.ZERO
		_video.size = area
		return
	var ratio := minf(area.x / texture.get_width(), area.y / texture.get_height())
	_video.size = texture.get_size() * ratio
	_video.position = (area - _video.size) * 0.5


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.BLACK)


func _draw_hold_hint() -> void:
	if _hold_elapsed < 0.06 or _state != State.PLAYING:
		return
	var progress := clampf(_hold_elapsed / HOLD_SECONDS, 0.0, 1.0)
	var origin := Vector2(size.x - 65, size.y - 62)
	var font := get_theme_font("font", "Label")
	_hold_overlay.draw_circle(origin, 23, Color(0.0, 0.0, 0.0, 0.4))
	_hold_overlay.draw_arc(origin, 17, 0, TAU, 48, Color(1.0, 0.95, 0.85, 0.25), 2.0, true)
	if not _reduced_motion:
		_hold_overlay.draw_arc(origin, 17, -PI / 2, -PI / 2 + TAU * progress, 48, Color(1.0, 0.95, 0.85, 0.9), 2.5, true)
	else:
		_hold_overlay.draw_string(font, origin + Vector2(-10, 6), str(int(progress * 100)), HORIZONTAL_ALIGNMENT_CENTER, 22, 12, Color.WHITE)
	_hold_overlay.draw_string(font, origin + Vector2(-350, 6), "Удерживайте, чтобы пропустить", HORIZONTAL_ALIGNMENT_RIGHT, 308, 16, Color(1.0, 0.97, 0.9, 0.85))


func _fail(message: String) -> void:
	if _closed_sent:
		return
	if not _unavailable_sent:
		_unavailable_sent = true
		unavailable.emit(message)
	_finish_closed()


func _finish_closed() -> void:
	if _closed_sent:
		return
	_closed_sent = true
	_state = State.CLOSED
	set_process(false)
	set_process_input(false)
	_cleanup_video()
	closed.emit()
	queue_free()


func _cleanup_video() -> void:
	if is_instance_valid(_video):
		_video.volume = 0.0
		_video.stop()
		_video.stream = null


func _exit_tree() -> void:
	set_process(false)
	set_process_input(false)
	_cleanup_video()
