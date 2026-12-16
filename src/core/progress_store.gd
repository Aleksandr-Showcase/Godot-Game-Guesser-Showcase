class_name ProgressStore
extends RefCounted

## Persistent portable progress. Every stored result is reconstructed by replaying
## the approved graph; imported names, question text and result claims are not used.
const DecisionStoreType = preload("res://src/core/decision_store.gd")
const FORMAT: String = "game-guesser-progress"
const ARCHIVE_FORMAT: String = "game-guesser-archive"
const FORMAT_VERSION: int = 2
const LEGACY_VERSION: int = 1
const MAX_BYTES: int = 8 * 1024 * 1024

var archive: Array = []
var draft: Dictionary = {}
var visited_nodes: Array = []
var visited_edges: Array = []
var unlocked_games: Array = []
var rare_frames: Array = []
var settings: Dictionary = {"reduced_motion": false, "volume": 0.65, "atmosphere": "sunset"}
var storage_path: String = ""
var storage_error: String = ""
var _store: DecisionStoreType
var _storage_warning: String = ""
var _corrupt_source: String = ""


func setup(store: DecisionStoreType, runtime_dir: String, test_file: String = "") -> void:
	_store = store
	archive = []
	draft = {}
	visited_nodes = []
	visited_edges = []
	unlocked_games = []
	rare_frames = []
	settings = {"reduced_motion": false, "volume": 0.65, "atmosphere": "sunset"}
	_storage_warning = ""
	_corrupt_source = ""
	storage_error = ""
	if not test_file.is_empty():
		storage_path = ProjectSettings.globalize_path(test_file)
	else:
		var portable: String = ProjectSettings.globalize_path(runtime_dir.path_join("saves/user_progress.json"))
		if _directory_writable(portable.get_base_dir()):
			storage_path = portable
		else:
			storage_path = _fallback_storage_path()
			_storage_warning = "Папка программы недоступна для записи. Прогресс сохраняется на этом компьютере: " + storage_path + ". Для переноса используйте экспорт архива."
	storage_error = _storage_warning
	load_progress()


## Kept as a method so headless tests can substitute a project-local fallback.
func _fallback_storage_path() -> String:
	return ProjectSettings.globalize_path("user://saves/user_progress.json")


func _directory_writable(directory: String) -> bool:
	var ancestor: String = directory
	while not DirAccess.dir_exists_absolute(ancestor):
		if FileAccess.file_exists(ancestor):
			return false
		var parent: String = ancestor.get_base_dir()
		if parent.is_empty() or parent == ancestor:
			break
		ancestor = parent
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	var probe: String = directory.path_join(".write-probe-" + str(Time.get_ticks_usec()))
	var handle: FileAccess = FileAccess.open(probe, FileAccess.WRITE)
	if handle == null:
		return false
	handle.store_8(1)
	handle.flush()
	var valid: bool = handle.get_error() == OK
	handle.close()
	DirAccess.remove_absolute(probe)
	return valid


func load_progress() -> bool:
	if _store == null or _store.start_id.is_empty():
		_error("Дерево решений не загружено.")
		return false
	var path: String = storage_path
	if not FileAccess.file_exists(path):
		if FileAccess.file_exists(path + ".bak"):
			var recovered: Dictionary = _read_and_validate(path + ".bak")
			if recovered["ok"]:
				_apply(recovered["data"])
				_error("Основной файл отсутствовал. Прогресс восстановлен из резервной копии.")
				return true
			_corrupt_source = path + ".bak"
			_error("Резервная копия не прочитана: " + str(recovered["error"]) + " Исходный файл сохранён без изменений.")
			return false
		storage_error = _storage_warning
		return true
	var result: Dictionary = _read_and_validate(path)
	if not result["ok"]:
		_corrupt_source = path
		var backup: Dictionary = _read_and_validate(path + ".bak") if FileAccess.file_exists(path + ".bak") else {"ok": false}
		if backup["ok"]:
			_apply(backup["data"])
			_error("Основной файл повреждён; загружена резервная копия. Исходный файл будет сохранён отдельно при следующей записи.")
			return true
		_error("Сохранение не прочитано: " + str(result["error"]) + " Исходный файл сохранён без изменений.")
		return false
	_apply(result["data"])
	storage_error = _storage_warning
	return true


func save() -> bool:
	if _store == null or storage_path.is_empty():
		_error("Не настроено сохранение прогресса.")
		return false
	var payload: Dictionary = {
		"format": FORMAT, "version": FORMAT_VERSION,
		"archive": archive, "draft": draft,
		"visited_nodes": visited_nodes, "visited_edges": visited_edges,
		"unlocked_games": unlocked_games, "rare_frames": rare_frames, "settings": settings,
	}
	var checked: Dictionary = _validate_progress(payload)
	if not checked["ok"]:
		_error("Прогресс не записан: " + str(checked["error"]))
		return false
	var compact: Dictionary = checked["data"].duplicate(true)
	compact["archive"] = _compact_sessions(compact["archive"])
	var text: String = JSON.stringify(compact)
	if not _corrupt_source.is_empty() and FileAccess.file_exists(_corrupt_source):
		var preserved: String = _corrupt_source + ".corrupt-" + str(int(Time.get_unix_time_from_system())) + "-" + str(Time.get_ticks_usec()) + ".json"
		if DirAccess.copy_absolute(_corrupt_source, preserved) != OK:
			_error("Повреждённый файл не удалось скопировать. Запись отменена, чтобы сохранить исходные данные.")
			return false
	if not _atomic_write(storage_path, text, not _corrupt_source.is_empty()):
		return false
	_corrupt_source = ""
	_apply(checked["data"])
	storage_error = _storage_warning
	return true


func set_draft(answers: Array) -> void:
	if _store == null:
		_error("Дерево решений не загружено.")
		return
	var replay: Dictionary = _store.replay(answers)
	if answers.size() >= 13 or not replay["valid"] or replay["complete"] or replay["exited"]:
		_error("Черновик должен содержать от 0 до 12 ответов Да/Нет без конечного исхода.")
		return
	draft = {"answers": answers.duplicate(), "node_id": replay["node_id"]}
	_mark_path(answers)
	save()


func clear_draft() -> bool:
	# Clearing a draft is not a visit and does not fabricate any exploration.
	draft = {}
	return save()


func record_exit(answers: Array) -> bool:
	if _store == null:
		return false
	var route: Dictionary = _store.replay(answers)
	if not route["valid"] or not route["exited"]:
		_error("Для отказа нужен завершённый неигровой исход.")
		return false
	_mark_path(answers)
	draft = {}
	return save()


func complete_run(answers: Array, title: String = "") -> Dictionary:
	if _store == null:
		_error("Дерево решений не загружено.")
		return {}
	var replay: Dictionary = _store.replay(answers)
	if answers.size() != 13 or not replay["valid"] or not replay["complete"] or replay["exited"]:
		_error("Завершённое игровое прохождение должно содержать ровно 13 ответов Да/Нет.")
		return {}
	var game_id: String = replay["game_id"]
	var final_title: String = _safe_title(title)
	if final_title.is_empty():
		final_title = "Мой путь к «" + str(_store.games[game_id]["name"]) + "»"
	var session: Dictionary = {
		"id": "story_" + str(int(Time.get_unix_time_from_system())) + "_" + str(Time.get_ticks_usec()),
		"date": Time.get_datetime_string_from_system(true) + "Z",
		"title": final_title.left(80), "game_id": game_id,
		"answers": answers.duplicate(), "steps": _canonical_steps(replay),
	}
	archive.append(session)
	_add_unique(unlocked_games, game_id)
	_mark_path(answers)
	draft = {}
	save()
	return session.duplicate(true)


func record_rare(id: String) -> bool:
	if _store == null:
		return false
	if not _valid_rare(id) or rare_frames.has(id):
		return false
	rare_frames.append(id)
	save()
	return true


func metrics() -> Dictionary:
	var longest: int = 0
	var genre_counts: Dictionary = {}
	for raw_session: Variant in archive:
		var session: Dictionary = raw_session
		longest = maxi(longest, session["answers"].size())
		var genre: String = str(_store.games[session["game_id"]].get("genre", "Без жанра"))
		genre_counts[genre] = int(genre_counts.get(genre, 0)) + 1
	var favorite: String = "Пока нет"
	var best_count: int = 0
	var genres: Array = genre_counts.keys()
	genres.sort()
	for raw_genre: Variant in genres:
		var genre: String = str(raw_genre)
		if int(genre_counts[genre]) > best_count:
			favorite = genre
			best_count = int(genre_counts[genre])
	var total_nodes: int = _store.nodes.size() if _store != null else 0
	return {
		"completed": archive.size(), "unique_games": unlocked_games.size(),
		"explored_nodes": visited_nodes.size(),
		"explored_percent": round(1000.0 * visited_nodes.size() / total_nodes) / 10.0 if total_nodes else 0.0,
		"rare_count": rare_frames.size(), "longest_path": longest, "favorite_genre": favorite,
	}


func export_archive(path: String) -> bool:
	var sessions: Array = []
	for item: Variant in archive:
		var checked: Dictionary = _canonical_session(item)
		if not checked["ok"]:
			_error("Экспорт отменён: " + str(checked["error"]))
			return false
		sessions.append(checked["data"])
	var payload: Dictionary = {"format": ARCHIVE_FORMAT, "version": FORMAT_VERSION, "sessions": _compact_sessions(sessions)}
	var text: String = JSON.stringify(payload, "\t")
	var destination: String = ProjectSettings.globalize_path(path)
	if destination == storage_path or destination == storage_path + ".bak":
		_error("Архив нельзя записать поверх файла прогресса. Выберите другое имя.")
		return false
	if not _atomic_write(destination, text):
		return false
	if text.to_utf8_buffer().size() > MAX_BYTES:
		_error("Архив сохранён, но превышает лимит импорта 8 МБ. Для переноса большого прогресса скопируйте папку saves целиком.")
	return true


func import_archive(path: String) -> Dictionary:
	if _store == null:
		return {"ok": false, "added": 0, "error": "Дерево решений не загружено."}
	var parsed: Dictionary = _read_json(ProjectSettings.globalize_path(path))
	if not parsed["ok"]:
		return {"ok": false, "added": 0, "error": parsed["error"]}
	var raw: Variant = parsed["data"]
	if not raw is Dictionary or raw.get("format") != ARCHIVE_FORMAT or not _supported_version(raw.get("version")) or not raw.get("sessions") is Array:
		return {"ok": false, "added": 0, "error": "Это не архив Game Guesser Mobile поддерживаемой версии."}
	var source_version: int = int(raw["version"])
	var incoming: Array = raw["sessions"]
	var ids: Dictionary = {}
	for old: Dictionary in archive:
		ids[old["id"]] = true
	var pending: Array = []
	for item: Variant in incoming:
		var checked: Dictionary = _canonical_session(item, source_version)
		if not checked["ok"]:
			return {"ok": false, "added": 0, "error": checked["error"]}
		var session: Dictionary = checked["data"]
		if not ids.has(session["id"]):
			ids[session["id"]] = true
			pending.append(session)
	if pending.is_empty():
		return {"ok": true, "added": 0, "error": ""}
	var previous: Dictionary = {"archive": archive.duplicate(true), "draft": draft.duplicate(true), "visited_nodes": visited_nodes.duplicate(), "visited_edges": visited_edges.duplicate(), "unlocked_games": unlocked_games.duplicate(), "rare_frames": rare_frames.duplicate(), "settings": settings.duplicate(true)}
	for session: Dictionary in pending:
		archive.append(session)
		_add_unique(unlocked_games, session["game_id"])
		_mark_path(session["answers"])
	if not save():
		var message: String = storage_error
		_apply(previous)
		return {"ok": false, "added": 0, "error": message}
	return {"ok": true, "added": pending.size(), "error": ""}


func _mark_path(answers: Array) -> void:
	if _store == null:
		return
	var replay: Dictionary = _store.replay(answers)
	if not replay["valid"]:
		return
	for step: Dictionary in replay["steps"]:
		_add_unique(visited_nodes, step["node_id"])
		_add_unique(visited_edges, str(step["node_id"]) + (":yes" if step["answer"] else ":no"))
	if _store.nodes.has(replay["node_id"]):
		_add_unique(visited_nodes, replay["node_id"])


func _canonical_steps(replay: Dictionary) -> Array:
	var steps: Array = replay["steps"].duplicate(true)
	for step: Dictionary in steps:
		step["selected_name"] = _store.games[step["chosen_id"]]["name"] if _store.games.has(step["chosen_id"]) else ""
	return steps


func _canonical_session(raw: Variant, source_version: int = FORMAT_VERSION) -> Dictionary:
	if not raw is Dictionary or not raw.get("answers") is Array:
		return _invalid("В прохождении отсутствует массив ответов.")
	var raw_answers: Array = raw["answers"]
	var expected_length: int = 12 if source_version == LEGACY_VERSION else 13
	if raw_answers.size() != expected_length:
		return _invalid("Версия %d требует %d ответов в прохождении." % [source_version, expected_length])
	var answers: Array = raw_answers.duplicate()
	if source_version == LEGACY_VERSION:
		answers.push_front(true)
	var replay: Dictionary = _store.replay(answers)
	if not replay["valid"] or not replay["complete"] or replay["exited"]:
		return _invalid("Прохождение содержит недопустимые ответы или маршрут.")
	var id_regex: RegEx = RegEx.new()
	id_regex.compile("^[A-Za-z0-9_-]{1,100}$")
	if not raw.get("id") is String or id_regex.search(raw["id"]) == null:
		return _invalid("Некорректный идентификатор прохождения.")
	if not raw.get("date") is String or not _valid_date(raw["date"]):
		return _invalid("Некорректная дата прохождения.")
	if not raw.get("title") is String or str(raw["title"]).length() > 1000:
		return _invalid("Некорректное название прохождения.")
	if raw.get("game_id") != replay["game_id"]:
		return _invalid("Итоговая игра не соответствует ответам.")
	var steps: Array = _canonical_steps(replay)
	if raw.has("steps"):
		if not raw["steps"] is Array or raw["steps"].size() != expected_length:
			return _invalid("Количество шагов не соответствует версии архива.")
		for index: int in range(expected_length):
			var supplied: Variant = raw["steps"][index]
			if not supplied is Dictionary:
				return _invalid("Некорректный шаг истории.")
			var canonical_index: int = index + 1 if source_version == LEGACY_VERSION else index
			for key: String in ["node_id", "answer", "current_id", "new_id", "chosen_id", "next_id"]:
				if supplied.has(key) and (typeof(supplied[key]) != typeof(steps[canonical_index][key]) or supplied[key] != steps[canonical_index][key]):
					return _invalid("История содержит подменённый маршрут.")
	return {"ok": true, "data": {"id": raw["id"], "date": raw["date"], "title": _safe_title(raw["title"]), "game_id": replay["game_id"], "answers": answers.duplicate(), "steps": steps}, "error": ""}


func _validate_progress(raw: Variant) -> Dictionary:
	if not raw is Dictionary or raw.get("format") != FORMAT or not _supported_version(raw.get("version")):
		return _invalid("Неизвестный формат или версия сохранения.")
	var source_version: int = int(raw["version"])
	if not raw.get("archive") is Array:
		return _invalid("Некорректный архив прохождений.")
	var sessions: Array = []
	var ids: Dictionary = {}
	var completed_games: Array = []
	for item: Variant in raw["archive"]:
		var session: Dictionary = _canonical_session(item, source_version)
		if not session["ok"]:
			return session
		var value: Dictionary = session["data"]
		if not ids.has(value["id"]):
			ids[value["id"]] = true
			sessions.append(value)
			_add_unique(completed_games, value["game_id"])
	var clean_draft: Dictionary = {}
	if not raw.get("draft", {}) is Dictionary:
		return _invalid("Некорректный черновик.")
	var raw_draft: Dictionary = raw.get("draft", {})
	if not raw_draft.is_empty():
		var maximum: int = 11 if source_version == LEGACY_VERSION else 12
		if not raw_draft.get("answers") is Array or raw_draft["answers"].size() > maximum:
			return _invalid("Некорректные ответы черновика.")
		var answers: Array = raw_draft["answers"].duplicate()
		var legacy_empty: bool = source_version == LEGACY_VERSION and answers.is_empty()
		if source_version == LEGACY_VERSION and not legacy_empty:
			answers.push_front(true)
		var replay: Dictionary = _store.replay(answers)
		if not replay["valid"] or replay["complete"] or replay["exited"]:
			return _invalid("Некорректный маршрут черновика.")
		var supplied_node: String = "Q1_SAMPLE_NODE" if legacy_empty else str(replay["node_id"])
		if raw_draft.has("node_id") and raw_draft["node_id"] != supplied_node:
			return _invalid("Подменён узел черновика.")
		clean_draft = {"answers": answers, "node_id": replay["node_id"]}
	var clean_lists: Dictionary = {}
	for field: String in ["visited_nodes", "visited_edges", "unlocked_games", "rare_frames"]:
		var list: Variant = raw.get(field, [])
		if not list is Array or list.size() > 1000:
			return _invalid("Некорректный список прогресса: " + field)
		var clean: Array = []
		for item: Variant in list:
			if not item is String:
				return _invalid("Идентификаторы прогресса должны быть строками.")
			var valid: bool = false
			match field:
				"visited_nodes": valid = _store.nodes.has(item)
				"visited_edges": valid = _valid_edge(item)
				"unlocked_games": valid = completed_games.has(item)
				"rare_frames": valid = _valid_rare(item)
			if not valid:
				return _invalid("Неизвестный или неподтверждённый идентификатор: " + item)
			_add_unique(clean, item)
		clean_lists[field] = clean
	var raw_settings: Variant = raw.get("settings", {})
	if not raw_settings is Dictionary:
		return _invalid("Некорректные настройки.")
	var motion: Variant = raw_settings.get("reduced_motion", false)
	var volume: Variant = raw_settings.get("volume", 0.65)
	var atmosphere: Variant = raw_settings.get("atmosphere", "sunset")
	if not motion is bool or not (volume is int or volume is float) or not is_finite(float(volume)):
		return _invalid("Некорректная громкость или режим анимации.")
	if not atmosphere is String or atmosphere.is_empty() or atmosphere.length() > 40:
		return _invalid("Некорректная атмосфера.")
	var result: Dictionary = {
		"format": FORMAT, "version": FORMAT_VERSION, "archive": sessions, "draft": clean_draft,
		"visited_nodes": clean_lists["visited_nodes"], "visited_edges": clean_lists["visited_edges"],
		"unlocked_games": completed_games, "rare_frames": clean_lists["rare_frames"],
		"settings": {"reduced_motion": motion, "volume": clampf(float(volume), 0.0, 1.0), "atmosphere": atmosphere},
	}
	# Reconstruct everything that can be proven from actual saved paths. The
	# explicit visited lists additionally retain branches explored before Back.
	var paths: Array = []
	for session: Dictionary in sessions:
		paths.append(session["answers"])
	if not clean_draft.is_empty():
		paths.append(clean_draft["answers"])
	for answers: Array in paths:
		var replay: Dictionary = _store.replay(answers)
		for step: Dictionary in replay["steps"]:
			_add_unique(result["visited_nodes"], step["node_id"])
			_add_unique(result["visited_edges"], str(step["node_id"]) + (":yes" if step["answer"] else ":no"))
		if _store.nodes.has(replay["node_id"]):
			_add_unique(result["visited_nodes"], replay["node_id"])
	return {"ok": true, "data": result, "error": ""}


func _read_and_validate(path: String) -> Dictionary:
	var raw: Dictionary = _read_json(path, 0)
	if not raw["ok"]:
		return raw
	return _validate_progress(raw["data"])


func _read_json(path: String, max_bytes: int = MAX_BYTES) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _invalid("Не удалось открыть файл.")
	if max_bytes > 0 and file.get_length() > max_bytes:
		file.close()
		return _invalid("Размер файла превышает 8 МБ.")
	var text: String = file.get_as_text()
	file.close()
	var parser: JSON = JSON.new()
	if parser.parse(text) != OK:
		return _invalid("Файл не является корректным JSON.")
	return {"ok": true, "data": parser.data, "error": ""}


func _atomic_write(path: String, text: String, preserve_backup: bool = false) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		_error("Не удалось создать папку сохранений: " + path.get_base_dir())
		return false
	var temporary: String = path + ".tmp"
	var handle: FileAccess = FileAccess.open(temporary, FileAccess.WRITE)
	if handle == null:
		_error("Не удалось записать файл: " + path)
		return false
	handle.store_string(text)
	handle.flush()
	var write_ok: bool = handle.get_error() == OK
	handle.close()
	if not write_ok:
		_error("Запись прервалась. Предыдущее сохранение не изменено.")
		return false
	var backup: String = path + (".invalid-" + str(Time.get_ticks_usec()) if preserve_backup else ".bak")
	var had_original: bool = FileAccess.file_exists(path)
	if had_original:
		if FileAccess.file_exists(backup) and DirAccess.remove_absolute(backup) != OK:
			_error("Не удалось обновить резервную копию. Предыдущее сохранение не изменено.")
			return false
		if DirAccess.rename_absolute(path, backup) != OK:
			_error("Не удалось создать резервную копию. Предыдущее сохранение не изменено.")
			return false
	if DirAccess.rename_absolute(temporary, path) != OK:
		if had_original:
			DirAccess.rename_absolute(backup, path)
		_error("Не удалось завершить запись. Используйте сохранённую резервную копию.")
		return false
	if preserve_backup and had_original:
		DirAccess.remove_absolute(backup)
	return true


func _compact_sessions(sessions: Array) -> Array:
	var result: Array = []
	for session: Dictionary in sessions:
		result.append({"id": session["id"], "date": session["date"], "title": session["title"], "game_id": session["game_id"], "answers": session["answers"].duplicate()})
	return result


func _apply(value: Dictionary) -> void:
	archive = value["archive"].duplicate(true)
	draft = value["draft"].duplicate(true)
	visited_nodes = value["visited_nodes"].duplicate()
	visited_edges = value["visited_edges"].duplicate()
	unlocked_games = value["unlocked_games"].duplicate()
	rare_frames = value["rare_frames"].duplicate()
	settings = value["settings"].duplicate(true)


func _supported_version(value: Variant) -> bool:
	# JSON numbers are decoded as floats. Array.has()/`in` is type-sensitive,
	# so [1, 2].has(2.0) rejects the program's own saved JSON on reload.
	if not (value is int or value is float) or not is_finite(float(value)):
		return false
	return float(value) == float(LEGACY_VERSION) or float(value) == float(FORMAT_VERSION)


func _valid_edge(value: String) -> bool:
	var delimiter: int = value.rfind(":")
	if delimiter <= 0:
		return false
	return _store.nodes.has(value.left(delimiter)) and value.substr(delimiter + 1) in ["yes", "no"]


func _valid_rare(value: String) -> bool:
	for index: int in range(1, 16):
		if value == "rare_%02d" % index:
			return true
	return false


func _valid_date(value: String) -> bool:
	var pattern: RegEx = RegEx.new()
	pattern.compile("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})Z?$")
	var matched: RegExMatch = pattern.search(value)
	if matched == null:
		return false
	var year: int = matched.get_string(1).to_int()
	var month: int = matched.get_string(2).to_int()
	var day: int = matched.get_string(3).to_int()
	if year < 1970 or month < 1 or month > 12 or day < 1:
		return false
	var days: Array = [31, 29 if year % 400 == 0 or (year % 4 == 0 and year % 100 != 0) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	return day <= days[month - 1] and matched.get_string(4).to_int() < 24 and matched.get_string(5).to_int() < 60 and matched.get_string(6).to_int() < 60


func _safe_title(value: String) -> String:
	var result: String = ""
	for character: String in value:
		var code: int = character.unicode_at(0)
		if code >= 32 and code != 127:
			result += character
	return result.strip_edges().left(80)


func _add_unique(array: Array, value: Variant) -> void:
	if not array.has(value):
		array.append(value)


func _invalid(message: String) -> Dictionary:
	return {"ok": false, "data": {}, "error": message}


func _error(message: String) -> void:
	storage_error = _storage_warning + ("\n" if not _storage_warning.is_empty() else "") + message
