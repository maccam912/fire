extends Control
## Tap for instruments. In the Wood tab the logs themselves become handles.
const INK := Color("f9eede")
const SOFT := Color("b9bfbf")
const ACCENT := Color("ffb566")
const WELL := Color("ffffff14")
const WARM := Color("ffb56625")
const WIDTH := 420.0
const HEIGHT := 668.0
const MARGIN := 36.0
const TRACK := 352.0
const INCH := 0.0254
const TURN := PI / 12.0
const RATES := [1, 4, 12]
const PLAYBACK_RATES := [0.25, 0.5, 1.0]

# The same rectangles drive the drawing and the touch targets.
const CLOSE := Rect2(346, 4, 66, 64)
const FIRE_TAB := Rect2(24, 96, 186, 54)
const WOOD_TAB := Rect2(210, 96, 186, 54)
const PAUSE := Rect2(24, 605, 186, 58)
const SOUND := Rect2(210, 605, 186, 58)
const ADD := Rect2(24, 323, 181, 54)
const KINDLING := Rect2(215, 323, 181, 54)
const LEFT := Rect2(24, 430, 118, 54)
const RIGHT := Rect2(150, 430, 118, 54)
const DELETE := Rect2(278, 430, 118, 54)
const SMALL := Rect2(24, 532, 181, 54)
const LARGE := Rect2(215, 532, 181, 54)
const FIRE_ROWS := ["wind", "oxygen", "flammability", "speed"]
const WOOD_ROWS := ["length", "moisture"]

var camp: Node
var opened := false
var muted := false
var paused := false
var wood := false
var length_in := 12
var fingers := {}
var drag := ""
var start := Vector2.ZERO
var pad := StyleBoxFlat.new()
var fade := 0.0
var tab_slide := 0.0
var full_warning := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE


func editing() -> bool:
	return opened and wood


func panel_width() -> float:
	return WIDTH + MARGIN


func _origin() -> Vector2:
	return Vector2(size.x - panel_width() + (1.0 - modulate.a) * 28.0, (size.y - HEIGHT) * 0.5)


func _process(delta: float) -> void:
	if opened or fade > 0.0:
		fade = move_toward(fade, 1.0 if opened else 0.0, delta * 6.0)
		modulate.a = smoothstep(0.0, 1.0, fade)
		tab_slide = move_toward(tab_slide, 1.0 if wood else 0.0, delta * 8.0)
		full_warning = maxf(0.0, full_warning - delta)
		queue_redraw()


func _box(rect: Rect2, color: Color, radius := 10) -> void:
	pad.bg_color = color
	pad.set_corner_radius_all(radius)
	draw_style_box(pad, rect)


func _label(text: String, x: float, y: float, height := 20, color := INK,
		width := -1.0, alignment := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(ThemeDB.fallback_font, Vector2(x, y), text, alignment, width, height, color)


func _value(text: String, y: float, color := ACCENT, height := 20) -> void:
	_label(text, 210, y, height, color, 186, HORIZONTAL_ALIGNMENT_RIGHT)


func _button(rect: Rect2, text: String, bg := WELL, fg := INK, enabled := true) -> void:
	if bg.a > 0.0:
		_box(rect, bg)
	if drag == "button" and rect.has_point(start) and enabled:
		_box(rect, WELL)
	_label(text, rect.position.x, rect.get_center().y + 7, 20,
			fg if enabled else Color("7e858a"), rect.size.x, HORIZONTAL_ALIGNMENT_CENTER)


func _track_y(row: int) -> float:
	return 215.0 + row * 80.0 if wood else 205.0 + row * 68.0


func _slider(row: int, title: String, value: String, fraction: float, baseline: float) -> void:
	var y := _track_y(row)
	_label(title, 24, y - 27)
	_value(value, y - 27)
	var left := Vector2(34, y)
	var right := Vector2(WIDTH - 34, y)
	var dot := left.lerp(right, clampf(fraction, 0.0, 1.0))
	var mark := left.lerp(right, baseline)
	draw_line(left, right, Color("50565c"), 4, true)
	# Wind grows outward from zero. Other marks show the normal setting.
	draw_line(mark if row == 0 and not wood else left, dot, ACCENT, 4, true)
	draw_line(mark - Vector2(0, 7), mark + Vector2(0, 7), SOFT, 2, true)
	if drag == (WOOD_ROWS if wood else FIRE_ROWS)[row]:
		draw_circle(dot, 20, WARM, true, -1, true)
	draw_circle(dot, 10, ACCENT, true, -1, true)


func _draw() -> void:
	if fade == 0.0:
		return
	draw_set_transform(_origin())
	_box(Rect2(0, 0, WIDTH, HEIGHT), Color("11171cf7"), 22)
	_label("Campfire", 24, 45, 27)
	for sign_y in [-1, 1]:
		var diagonal := Vector2(10, sign_y * 10)
		draw_line(CLOSE.get_center() - diagonal, CLOSE.get_center() + diagonal, INK, 2.5, true)
	var t: PackedFloat32Array = camp.stats
	var logs: int = camp.log_count()
	_label("Wood %d °C" % roundi(t[0]) if logs else "No wood left", 24, 77, 18, SOFT)
	if logs:
		_label("%d%% spent" % roundi(100 * t[5]), 144, 77, 18, SOFT, 124, HORIZONTAL_ALIGNMENT_CENTER)
	_value("Ash %d mm" % roundi(t[15] * 1000), 77, SOFT, 18)
	_box(FIRE_TAB.merge(WOOD_TAB), WELL, 13)
	var active := FIRE_TAB.grow(-3.0)
	active.position.x += FIRE_TAB.size.x * smoothstep(0.0, 1.0, tab_slide)
	_box(active, WARM, 10)
	_button(FIRE_TAB, "Fire", Color.TRANSPARENT, INK if wood else ACCENT)
	_button(WOOD_TAB, "Wood", Color.TRANSPARENT, ACCENT if wood else INK)
	if wood:
		_draw_wood(logs)
	else:
		_draw_fire()
	draw_line(Vector2(24, 602), Vector2(396, 602), WELL, 2)
	draw_line(Vector2(210, 617), Vector2(210, 651), WELL, 2)
	_button(PAUSE, "Resume" if paused else "Pause", Color.TRANSPARENT, ACCENT if paused else INK)
	_button(SOUND, "Sound off" if muted else "Sound on", Color.TRANSPARENT)


func _speed_button(index: int) -> Rect2:
	return Rect2(24 + 76 * index, 436, 68, 54)


func _playback_button(index: int) -> Rect2:
	return Rect2(140 + 88 * index, 502, 80, 54)


func _draw_fire() -> void:
	var wind: float = camp.wind
	var heading := "Still" if absf(wind) < 0.05 else ("%+.1f m/s" % wind)
	_slider(0, "Wind", heading, 0.5 + wind / 12.0, 0.5)
	_slider(1, "Oxygen", "%d%%" % roundi(camp.oxygen), camp.oxygen / 42.0, 0.5)
	_slider(2, "Flammability", "%.2f×" % camp.flammability, (camp.flammability - 0.25) / 1.75, 0.75 / 1.75)
	_slider(3, "Fuel speed", "%.1f×" % camp.speed, (camp.speed - 0.1) / 11.9, 0.9 / 11.9)
	_button(_speed_button(0), "−")
	for i in RATES.size():
		var active := is_equal_approx(camp.speed, RATES[i])
		_button(_speed_button(i + 1), "%d×" % RATES[i], ACCENT if active else WELL,
				Color("24160c") if active else INK)
	_button(_speed_button(4), "+")
	_label("Playback", 24, 536)
	for i in PLAYBACK_RATES.size():
		var active := is_equal_approx(camp.playback, PLAYBACK_RATES[i])
		_button(_playback_button(i), "%s×" % String.num(PLAYBACK_RATES[i], 2),
				ACCENT if active else WELL, Color("24160c") if active else INK)
	_label("Drag to orbit   ·   Pinch or scroll to zoom", 0, 586, 18, SOFT, WIDTH, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_wood(logs: int) -> void:
	_slider(0, "New log length", "%d in   ·   %d cm" % [length_in, roundi(length_in * INCH * 100)],
			(length_in - 6) / 24.0, 0.25)
	_slider(1, "New log moisture", "%d%%" % roundi(camp.moisture * 100), camp.moisture / 0.6, 0.3)
	var selected: bool = camp.selected > 0
	if full_warning > 0.0:
		_button(ADD.merge(KINDLING), "Fire full  ·  Remove a log first", WARM, ACCENT)
	else:
		_button(ADD, "+  Add log", ACCENT, Color("24160c"))
		_button(KINDLING, "+  Lit kindling", WARM, ACCENT)
	_label("Drag to move" if selected else "Tap or drag a log", 24, 413, 19)
	if selected:
		_value("%.1f in selected" % (camp.selected_length() / INCH), 413, ACCENT, 18)
	else:
		_value("%d log" % logs if logs == 1 else "%d logs" % logs, 413, SOFT, 18)
	_button(LEFT, "Turn left", WELL, INK, selected)
	_button(RIGHT, "Turn right", WELL, INK, selected)
	_button(DELETE, "Delete", Color("ff8c7520") if selected else WELL, Color("ffad96"), selected)
	_label("Restart and clear ash", 24, 519, 18, SOFT)
	_button(SMALL, "Small  ·  1 ft", WARM if camp.small else WELL, ACCENT if camp.small else INK)
	_button(LARGE, "Large  ·  2.5 ft", WELL if camp.small else WARM, INK if camp.small else ACCENT)


func _slide(p: Vector2) -> void:
	var fraction := clampf((p.x - 34.0) / TRACK, 0.0, 1.0)
	match drag:
		"wind": camp.wind = snappedf((fraction - 0.5) * 12.0, 0.1)
		"oxygen": camp.oxygen = roundf(fraction * 42.0)
		"flammability": camp.flammability = snappedf(0.25 + fraction * 1.75, 0.05)
		"speed": camp.speed = snappedf(0.1 + fraction * 11.9, 0.1)
		"length": length_in = 6 + roundi(fraction * 24)
		"moisture": camp.moisture = snappedf(fraction * 0.60, 0.01)


func _add_log(kindling := false) -> void:
	full_warning = 0.0 if camp.add_log(length_in * INCH, kindling) else 2.4


func _restart(small: bool) -> void:
	camp.small = small
	full_warning = 0.0
	paused = false
	camp.audio.set_muted(muted)
	camp.relight()
	opened = false


func _pause() -> void:
	paused = not paused
	camp.audio.set_muted(muted or paused)


func _activate(p: Vector2) -> void:
	if CLOSE.has_point(p):
		opened = false
	elif FIRE_TAB.has_point(p) or WOOD_TAB.has_point(p):
		wood = WOOD_TAB.has_point(p)
	elif PAUSE.has_point(p):
		_pause()
	elif SOUND.has_point(p):
		muted = not muted
		camp.audio.set_muted(muted or paused)
	elif wood:
		if ADD.has_point(p) or KINDLING.has_point(p):
			_add_log(KINDLING.has_point(p))
		elif SMALL.has_point(p) or LARGE.has_point(p):
			_restart(SMALL.has_point(p))
		elif camp.selected > 0:
			if LEFT.has_point(p) or RIGHT.has_point(p):
				camp.rotate_log(TURN if LEFT.has_point(p) else -TURN)
			elif DELETE.has_point(p):
				full_warning = 0.0
				camp.delete_log()
	else:
		for i in 5:
			if _speed_button(i).has_point(p):
				if i == 0 or i == 4:
					camp.speed = clampf(snappedf(camp.speed + (-0.1 if i == 0 else 0.1), 0.1), 0.1, 12.0)
				else:
					camp.speed = float(RATES[i - 1])
		for i in PLAYBACK_RATES.size():
			if _playback_button(i).has_point(p):
				camp.playback = PLAYBACK_RATES[i]


func _press(id: int, point: Vector2, down: bool) -> void:
	if down:
		fingers[id] = point
		if fingers.size() > 1:
			drag = "zoom"
			return
		start = point
		var local := point - _origin()
		if opened and Rect2(0, 0, WIDTH, HEIGHT).has_point(local):
			start = local
			drag = "button"
			var rows := WOOD_ROWS if wood else FIRE_ROWS
			for i in rows.size():
				if absf(local.y - _track_y(i)) <= 26:
					drag = rows[i]
					_slide(local)
					break
		elif editing() and camp.select_log(point):
			drag = "log"
		else:
			drag = "tap"
	elif fingers.has(id):
		fingers.erase(id)
		if fingers.is_empty():
			if drag == "button" and (point - _origin()).distance_to(start) < 16.0:
				_activate(start)
			elif drag == "tap" and point.distance_to(start) < 14.0 and not editing():
				opened = not opened
			drag = ""
		elif drag == "zoom":
			drag = "orbit"


func _move(id: int, point: Vector2) -> void:
	if not fingers.has(id):
		return
	var previous: Vector2 = fingers[id]
	fingers[id] = point
	if drag == "tap" and point.distance_to(start) > 10.0:
		drag = "orbit"
	elif drag == "button" and (point - _origin()).distance_to(start) >= 16.0:
		drag = "cancel"
	elif drag == "log" and point.distance_to(start) > 4.0:
		drag = "move_log"
	match drag:
		"move_log":
			camp.drag_log(point)
		"orbit":
			camp.orbit((point - previous) * 0.005)
		"zoom":
			if fingers.size() == 2:
				var keys := fingers.keys()
				var other: Vector2 = fingers[keys[1] if keys[0] == id else keys[0]]
				camp.zoom(previous.distance_to(other) - point.distance_to(other))
		"wind", "oxygen", "flammability", "speed", "moisture", "length":
			_slide(point - _origin())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		fingers.clear()
		drag = ""


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.canceled:
			drag = "cancel"
		_press(event.index, event.position, event.pressed)
	elif event is InputEventScreenDrag:
		_move(event.index, event.position)
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_press(-1, event.position, event.pressed)
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			camp.zoom(-32 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 32)
	elif event is InputEventMouseMotion:
		_move(-1, event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE, KEY_TAB: opened = not opened
			KEY_SPACE: _pause()
			KEY_S: camp.playback = PLAYBACK_RATES[PLAYBACK_RATES.find(camp.playback) - 1]
			KEY_R: _restart(camp.small)
			KEY_W:
				wood = true
				opened = true
			KEY_A when editing(): _add_log()
			KEY_Q, KEY_E when editing() and camp.selected > 0:
				camp.rotate_log(TURN if event.keycode == KEY_Q else -TURN)
			KEY_DELETE, KEY_BACKSPACE when editing() and camp.selected > 0:
				full_warning = 0.0
				camp.delete_log()
