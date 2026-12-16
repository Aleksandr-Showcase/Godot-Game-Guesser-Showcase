class_name DecisionStore
extends RefCounted

## Q000 is an explicit opt-in. Its refusal is an exit, never a game result.
## The twelve comparison levels remain deterministic and archive-compatible.
var data: Dictionary = {}
var nodes: Dictionary = {}
var games: Dictionary = {}
var exits: Dictionary = {}
var start_id: String = ""
var last_error: String = ""


func load_data(path: String = "res://data/decision_tree.json") -> bool:
	_clear_data()
	last_error = ""
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		last_error = "Не удалось открыть данные дерева: " + path
		return false
	var parser: JSON = JSON.new()
	var parse_error: Error = parser.parse(file.get_as_text())
	file.close()
	if parse_error != OK:
		last_error = "Ошибка JSON в строке %d: %s" % [parser.get_error_line(), parser.get_error_message()]
		return false
	var parsed: Variant = parser.data
	if not parsed is Dictionary:
		last_error = "Корень данных дерева должен быть объектом."
		return false
	var root: Dictionary = parsed
	if not root.get("nodes") is Dictionary or not root.get("games") is Dictionary or not root.get("exits") is Dictionary:
		last_error = "В данных отсутствуют словари nodes, games или exits."
		return false
	if not root.get("start") is String or root.get("version") != 2:
		last_error = "Неизвестная версия данных или отсутствует начальный вопрос."
		return false
	data = root
	nodes = root["nodes"]
	games = root["games"]
	exits = root["exits"]
	start_id = root["start"]
	var report: Dictionary = validate_all()
	if not report["ok"]:
		last_error = "; ".join(report["errors"])
		_clear_data()
		return false
	return true


## complete means a game was selected. exited is a separate terminal outcome.
## Partial paths are valid with complete=false, exited=false and no error.
func replay(answers: Array) -> Dictionary:
	var node_id: String = start_id
	var steps: Array = []
	if node_id.is_empty() or not nodes.has(node_id):
		return _failure(node_id, steps, "Дерево решений не загружено.")
	for raw_answer: Variant in answers:
		if not raw_answer is bool:
			return _failure(node_id, steps, "Ответ должен иметь тип bool: Да или Нет.")
		if games.has(node_id) or exits.has(node_id):
			return _failure(node_id, steps, "После завершения маршрута не должно быть ответов.")
		var problem: String = _node_error(node_id)
		if not problem.is_empty():
			return _failure(node_id, steps, problem)
		var node: Dictionary = nodes[node_id]
		var answer: bool = raw_answer
		var intro: bool = int(node["level"]) == 0
		var chosen_id: String = "" if intro else (node["newId"] if answer else node["currentId"])
		var next_id: String = node["yes"] if answer else node["no"]
		steps.append({"node_id": node_id, "question": node["question"], "answer": answer,
			"current_id": node["currentId"], "new_id": node["newId"], "chosen_id": chosen_id, "next_id": next_id})
		node_id = next_id
	if not nodes.has(node_id) and not games.has(node_id) and not exits.has(node_id):
		return _failure(node_id, steps, "Маршрут ведёт к неизвестному узлу.")
	var complete: bool = games.has(node_id)
	var exited: bool = exits.has(node_id)
	return {"node_id": node_id, "steps": steps, "game_id": node_id if complete else "",
		"complete": complete, "exited": exited, "exit_message": str(exits[node_id]["message"]) if exited else "",
		"valid": true, "error": ""}


## A forward inference chain quotes relative comparisons. No is NOT interpreted
## as an absolute dislike of a feature; it negates only this A-versus-B choice.
func forward_chain(answers: Array) -> Dictionary:
	var result: Dictionary = replay(answers)
	var conditions: Array[String] = []
	for step: Dictionary in result["steps"]:
		var node: Dictionary = nodes[step["node_id"]]
		if int(node["level"]) == 0:
			conditions.append("вы хотите подобрать интересную мобильную игру" if step["answer"] else "вы не хотите подбирать мобильную игру")
		else:
			var relation: String = "предпочли" if step["answer"] else "не предпочли"
			conditions.append("вы %s вариант «%s» варианту «%s»" % [relation, node["yes_label"], node["no_label"]])
	var conclusion: String = ""
	if not result["valid"]:
		conclusion = "то маршрут не завершён: " + str(result["error"])
	elif result["exited"]:
		conclusion = "то подбор завершён без выбора игры. " + str(result["exit_message"])
	elif result["complete"]:
		conclusion = "то результат — «" + str(games[result["game_id"]]["name"]) + "»."
	else:
		conclusion = "то следующий вопрос — «" + str(nodes[result["node_id"]]["question"]) + "»."
	var lines: PackedStringArray = []
	for index: int in range(conditions.size()):
		lines.append(("Если " if index == 0 else "и если ") + conditions[index])
	lines.append(conclusion)
	return {"valid": result["valid"], "conditions": conditions, "conclusion": conclusion,
		"text": "\n".join(lines), "complete": result["complete"], "exited": result["exited"], "error": result["error"]}


## routes/min_steps/max_steps describe GAME paths; exit metrics are separate.
func validate_all() -> Dictionary:
	var errors: Array[String] = []
	var routes: int = 0
	var exit_routes: int = 0
	var min_steps: int = 0
	var max_steps: int = 0
	var exit_min: int = 0
	var exit_max: int = 0
	var reached_games: Dictionary = {}
	var reached_nodes: Dictionary = {}
	if start_id != "Q000" or not nodes.has(start_id):
		errors.append("Начальным вопросом должен быть Q000.")
	if nodes.size() != 116 or games.size() != 48:
		errors.append("Должно быть 116 вопросов и 48 игр.")
	if exits.size() != 1 or not exits.has("EXIT_PC"):
		errors.append("Должен существовать один неигровой исход EXIT_PC.")
	else:
		var outcome: Variant = exits["EXIT_PC"]
		if not outcome is Dictionary or outcome.get("id") != "EXIT_PC" or not outcome.get("message") is String or str(outcome.get("message", "")).is_empty():
			errors.append("Некорректное сообщение EXIT_PC.")
	var names: Dictionary = {}
	for raw_game_id: Variant in games:
		var game_id: String = str(raw_game_id)
		var game_value: Variant = games[raw_game_id]
		if not game_value is Dictionary or game_value.get("id") != game_id or not game_value.get("name") is String:
			errors.append("Некорректная запись игры: " + game_id)
			continue
		var name: String = game_value["name"]
		if name.is_empty() or names.has(name):
			errors.append("Пустое или повторное название игры: " + name)
		names[name] = true
	for raw_node_id: Variant in nodes:
		var node_id: String = str(raw_node_id)
		var problem: String = _node_error(node_id)
		if not problem.is_empty():
			errors.append(problem)
			continue
		var node: Dictionary = nodes[node_id]
		var level: int = int(node["level"])
		for branch: String in ["yes", "no"]:
			var target_id: String = node[branch]
			if level == 0:
				if branch == "no":
					if target_id != "EXIT_PC": errors.append("Отказ в Q000 должен вести в EXIT_PC.")
				elif target_id != "Q1_SAMPLE_NODE":
					errors.append("Согласие в Q000 должно вести к прежнему корню.")
				continue
			var chosen: String = node["newId"] if branch == "yes" else node["currentId"]
			if games.has(target_id):
				if level != 12 or target_id != chosen:
					errors.append("Неверный или ранний игровой итог у " + node_id)
			elif nodes.has(target_id):
				var target: Variant = nodes[target_id]
				if not target is Dictionary or target.get("level") != level + 1 or target.get("currentId") != chosen:
					errors.append("Переход теряет выбор или пропускает уровень: " + node_id)
			else:
				errors.append("Неизвестная цель у вопроса " + node_id)
	if not errors.is_empty():
		return _report(false, routes, min_steps, max_steps, 0, errors, exit_routes, exit_min, exit_max)
	var pending: Array[Dictionary] = [{"node_id": start_id, "depth": 0, "discarded": {}}]
	while not pending.is_empty():
		var item: Dictionary = pending.pop_back()
		var current_id: String = item["node_id"]
		var depth: int = item["depth"]
		var discarded: Dictionary = item["discarded"]
		if exits.has(current_id):
			exit_routes += 1
			exit_min = depth if exit_routes == 1 else mini(exit_min, depth)
			exit_max = maxi(exit_max, depth)
			if depth != 1: _add_error(errors, "Отказ должен завершаться после одного вопроса.")
			continue
		if games.has(current_id):
			routes += 1
			min_steps = depth if routes == 1 else mini(min_steps, depth)
			max_steps = maxi(max_steps, depth)
			reached_games[current_id] = true
			if depth != 13: _add_error(errors, "Игровой путь должен содержать 13 решений.")
			if discarded.has(current_id): _add_error(errors, "Отложенный кандидат повторно стал результатом: " + current_id)
			continue
		if depth >= 13:
			_add_error(errors, "Маршрут превысил 13 решений.")
			continue
		var node: Dictionary = nodes[current_id]
		reached_nodes[current_id] = true
		if int(node["level"]) != depth: _add_error(errors, "Уровень вопроса не соответствует глубине: " + current_id)
		var intro: bool = int(node["level"]) == 0
		if not intro and (discarded.has(node["currentId"]) or discarded.has(node["newId"])):
			_add_error(errors, "Кандидат повторно предложен на том же пути: " + current_id)
		for branch: String in ["yes", "no"]:
			var branch_discarded: Dictionary = discarded.duplicate()
			if not intro: branch_discarded[node["currentId"] if branch == "yes" else node["newId"]] = true
			pending.append({"node_id": node[branch], "depth": depth + 1, "discarded": branch_discarded})
	if routes != 4096 or exit_routes != 1: _add_error(errors, "Ожидаются 4096 игровых путей и один отказ.")
	if reached_games.size() != 48 or reached_nodes.size() != nodes.size(): _add_error(errors, "Не все вопросы и игры достижимы.")
	return _report(errors.is_empty(), routes, min_steps, max_steps, reached_games.size(), errors, exit_routes, exit_min, exit_max)


func _node_error(node_id: String) -> String:
	if not nodes.has(node_id) or not nodes[node_id] is Dictionary:
		return "Отсутствует вопрос: " + node_id
	var node: Dictionary = nodes[node_id]
	for field: String in ["id", "question", "currentId", "newId", "yes", "no"]:
		if not node.get(field) is String: return "Некорректное поле %s у %s." % [field, node_id]
	if node["id"] != node_id or str(node["question"]).is_empty() or node["yes"] == node["no"]:
		return "Некорректный идентификатор, вопрос или ветви: " + node_id
	var level: Variant = node.get("level")
	if not (level is int or level is float) or float(level) != int(level): return "Некорректный уровень: " + node_id
	if int(level) == 0:
		if node_id != "Q000" or node["currentId"] != "" or node["newId"] != "": return "Вводный вопрос не должен ссылаться на игру."
		return ""
	if int(level) < 1 or int(level) > 12: return "Некорректный номер уровня: " + node_id
	if not games.has(node["currentId"]) or not games.has(node["newId"]) or node["currentId"] == node["newId"]:
		return "Вопрос должен сравнивать две известные разные игры: " + node_id
	for field: String in ["yes_label", "no_label"]:
		if not node.get(field) is String or str(node[field]).is_empty(): return "Отсутствует анонимная подпись: " + node_id
	return ""


func _failure(node_id: String, steps: Array, message: String) -> Dictionary:
	return {"node_id": node_id, "steps": steps, "game_id": "", "complete": false,
		"exited": false, "exit_message": "", "valid": false, "error": message}


func _report(ok: bool, routes: int, min_steps: int, max_steps: int, unique_games: int, errors: Array[String], exit_routes: int, exit_min: int, exit_max: int) -> Dictionary:
	return {"ok": ok, "routes": routes, "min_steps": min_steps, "max_steps": max_steps,
		"unique_games": unique_games, "errors": errors, "exit_routes": exit_routes,
		"exit_min_steps": exit_min, "exit_max_steps": exit_max, "total_routes": routes + exit_routes,
		"all_min_steps": mini(min_steps, exit_min) if routes and exit_routes else maxi(min_steps, exit_min),
		"all_max_steps": maxi(max_steps, exit_max)}


func _add_error(errors: Array[String], message: String) -> void:
	if not errors.has(message): errors.append(message)


func _clear_data() -> void:
	data = {}
	nodes = {}
	games = {}
	exits = {}
	start_id = ""
