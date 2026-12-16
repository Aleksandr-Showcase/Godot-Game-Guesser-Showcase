extends Control
class_name BranchBoard

signal node_selected(id: String)
var store
var progress
var text_font: Font
var positions: Dictionary = {}
var graph_scale = .55
var graph_size = Vector2(3800, 3400)
var selected_id = ""
var buttons: Array = []
var rare_keys: Array = []

func setup(decision_store, progress_store, font: Font) -> void:
	store = decision_store
	progress = progress_store
	text_font = font
	var levels: Dictionary = {}
	for id in store.nodes:
		var level = int(store.nodes[id].level)
		if not levels.has(level): levels[level] = []
		levels[level].append(id)
	var maximum = 1
	for level in levels:
		levels[level].sort()
		maximum = maxi(maximum, levels[level].size())
	graph_size = Vector2(14 * 275 + 280, maxi(maximum, 48) * 90 + 100)
	for level in levels:
		var list: Array = levels[level]
		for index in range(list.size()):
			var id: String = list[index]
			positions[id] = Vector2(45 + int(level) * 275, 35 + (index + .5) * (graph_size.y - 70) / list.size() - 29)
	var finals: Array = store.games.keys()
	finals.sort()
	for i in range(finals.size()):
		positions[finals[i]] = Vector2(45 + 13 * 275, 35 + i * (graph_size.y - 70) / finals.size())
	for id in store.data.get("exits", {}):
		positions[id] = Vector2(320, positions[store.start_id].y + 145)
	for id in positions:
		var button = Button.new()
		button.position = positions[id]
		button.size = Vector2(210, 59)
		button.add_theme_font_override("font", text_font)
		button.add_theme_font_size_override("font_size", 17)
		var visited = _is_known(id)
		button.text = "?  НЕ ИССЛЕДОВАНО"
		if store.nodes.has(id) and visited:
			var node: Dictionary = store.nodes[id]
			button.text = str(int(node.level) + 1) + ". " + str(store.games.get(node.currentId, {}).get("preference", "Начало истории"))
		elif store.games.has(id) and visited: button.text = store.games[id].name
		elif store.data.get("exits", {}).has(id) and visited: button.text = "ДРУГОЙ МАРШРУТ · ПК"
		if id == store.start_id: button.text = "СТАРТ · ПЕРВЫЙ ВЫБОР"
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.tooltip_text = store.nodes[id].question if store.nodes.has(id) and visited else (store.games[id].name if store.games.has(id) and visited else "Пройди эту ветку, чтобы открыть запись")
		var style = StyleBoxFlat.new()
		style.bg_color = Color("fff0b4") if visited else Color("baad94")
		style.border_color = Color("a88b42") if visited else Color("978c79")
		style.set_border_width_all(2)
		style.set_corner_radius_all(3)
		button.add_theme_stylebox_override("normal", style)
		button.add_theme_stylebox_override("hover", style)
		button.add_theme_color_override("font_color", Color("302b24"))
		button.add_theme_color_override("font_hover_color", Color("302b24"))
		button.pressed.connect(func(): node_selected.emit(id))
		add_child(button)
		buttons.append(button)
	apply_scale(graph_scale)

func _is_known(id: String) -> bool:
	if store.nodes.has(id): return id in progress.visited_nodes
	if store.games.has(id): return id in progress.unlocked_games
	return (store.start_id + ":no") in progress.visited_edges

func apply_scale(value: float) -> void:
	graph_scale = value
	custom_minimum_size = graph_size * value
	size = custom_minimum_size
	for i in range(buttons.size()):
		var button = buttons[i]
		var id = positions.keys()[i]
		button.position = positions[id] * value
		button.scale = Vector2.ONE * value
	queue_redraw()

func _draw() -> void:
	if store == null: return
	for id in store.nodes:
		var node: Dictionary = store.nodes[id]
		for answer in [false, true]:
			var target: String = node.yes if answer else node.no
			var a: Vector2 = (positions[id] + Vector2(210, 30)) * graph_scale
			var b: Vector2 = (positions[target] + Vector2(0, 30)) * graph_scale
			var explored = (id + (":yes" if answer else ":no")) in progress.visited_edges
			var points = PackedVector2Array()
			for i in range(17):
				var t = i / 16.0
				points.append(a.bezier_interpolate(a + Vector2(85, 0) * graph_scale, b - Vector2(85, 0) * graph_scale, b, t))
			if explored:
				draw_polyline(points, Color(1, .83, .28, .35), 9 * graph_scale, true)
			draw_polyline(points, Color("d4a92b") if explored else Color(.44, .36, .27, .24), (3 if explored else 1.5) * graph_scale, true)
			var key: String = id + (":yes" if answer else ":no")
			if id in progress.visited_nodes:
				var label_pos: Vector2 = points[3] + Vector2(2, -4 if answer else 12)
				draw_string(text_font, label_pos, "Да" if answer else "Нет", HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(10, int(16 * graph_scale)), Color("624e30"))
			if key in rare_keys:
				draw_string(text_font, points[9] + Vector2(0, -7), "*", HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(16, int(30 * graph_scale)), Color("a87822"))
