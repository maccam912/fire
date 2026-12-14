extends SceneTree
## Run with tools/godot.sh --headless --fixed-fps 30 --script res://tools/interaction_test.gd
## Omit --headless to also save panel captures in build/.

const Camp := preload("res://scripts/camp.gd")
var camp: Camp
var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, description: String) -> void:
	if not ok:
		failed = true
		push_error(description)

func _touch(at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)

func _tap(at: Vector2) -> void:
	_touch(at, true)
	_touch(at, false)

func _drag(start: Vector2, target: Vector2) -> void:
	_touch(start, true)
	var event := InputEventScreenDrag.new()
	event.position = target
	event.relative = target - start
	root.push_input(event, true)
	_touch(target, false)

func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)

func _settle() -> void:
	for i in 14:
		await process_frame

func _capture(title: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://build/" + title + ".png")

func _check_playback(at: Vector2) -> void:
	# Align the timing window in both headless and post-draw capture runs.
	await process_frame
	var panel := camp.controls
	var fuel := camp.speed
	_tap(at + panel._playback_button(0).get_center())
	_check(camp.playback == 0.25 and camp.speed == fuel, "Playback changed the fuel rate")
	_check(camp.audio._players[0].pitch_scale == 0.25 and camp.audio._players[3].pitch_scale == 1.0,
			"Fire and forest playback")
	var start := camp.stats[14] + camp.remainder
	var elapsed := 0.0
	var motion_between_ticks := false
	for i in 30:
		var tick := camp.stats[14]
		var seconds: float = camp.plume.get_shader_parameter("seconds")
		elapsed += minf(camp.get_process_delta_time(), 0.085)
		await process_frame
		if tick == camp.stats[14] and camp.plume.get_shader_parameter("seconds") > seconds:
			motion_between_ticks = true
	_check(absf(camp.stats[14] + camp.remainder - start - elapsed * 0.25) < 0.001, "Quarter speed clock")
	_check(motion_between_ticks and camp.atlas != camp.previous_atlas, "No interpolation between solver ticks")
	await _capture("slow-motion")
	_tap(at + panel.PAUSE.get_center())
	var frozen: float = camp.plume.get_shader_parameter("seconds")
	camp.selected = 9
	camp.rotate_log(0.0)
	camp.selected = 0
	_check(camp.plume.get_shader_parameter("seconds") == frozen, "Wood edit advanced paused playback")
	_tap(at + panel._playback_button(1).get_center())
	await _settle()
	_check(camp.playback == 0.5 and camp.plume.get_shader_parameter("seconds") == frozen, "Paused speed change")
	_key(KEY_SPACE)
	await _settle()
	_check(camp.playback == 0.5 and camp.plume.get_shader_parameter("seconds") > frozen, "Resume at half speed")
	_key(KEY_S)
	_check(camp.playback == 0.25, "Slow motion shortcut")
	_tap(at + panel._playback_button(2).get_center())
	await _settle()
	_check(camp.playback == 1 and camp.plume.get_shader_parameter("grid_blend") == 1, "Normal playback")

func _run() -> void:
	camp = Camp.new()
	root.add_child(camp)
	await _settle()
	var panel := camp.controls
	_check(camp.small and camp.log_count() == 9, "Expected a compact stack")
	_check(camp.stats[6] > 0, "No initial fire")
	var first_ash := camp.model.bed()
	_tap(Vector2(20, 40))
	await _settle()
	_check(panel.opened and not panel.editing(), "Tap did not open Fire")
	var at := panel._origin()
	await _capture("fire-panel")
	await _check_playback(at)
	_drag(at + Vector2(210, panel._track_y(0)), at + Vector2(386, panel._track_y(0)))
	_tap(at + Vector2(34, panel._track_y(1)))
	_tap(at + Vector2(386, panel._track_y(2)))
	_tap(at + Vector2(212, panel._track_y(3)))
	_check(camp.wind == 6 and camp.oxygen == 0 and camp.flammability == 2, "Slider range")
	_check(is_equal_approx(camp.speed, 6.1), "Fuel slider")
	_tap(at + panel._speed_button(4).get_center())
	_check(is_equal_approx(camp.speed, 6.2), "Fine speed increase")
	_tap(at + panel._speed_button(0).get_center())
	_check(is_equal_approx(camp.speed, 6.1), "Fine speed decrease")
	_tap(at + Vector2(210, panel._track_y(0)))
	_tap(at + Vector2(210, panel._track_y(1)))
	_tap(at + Vector2(185, panel._track_y(2)))
	_tap(at + panel._speed_button(3).get_center())
	_tap(at + panel.WOOD_TAB.get_center())
	await _settle()
	_check(panel.editing() and camp.speed == 12, "Wood tab or speed preset")
	# Project the top log through the actual game camera after the panel slides in.
	var top: Node3D = camp.log_nodes[9]
	var center := camp.camera.unproject_position(top.position)
	_tap(center)
	_check(camp.selected == 9, "Selecting a burning log")
	await _capture("wood-panel")
	var before := top.position
	var initial_time := camp.stats[14]
	_drag(center, center + Vector2(188, 48))
	await process_frame
	await process_frame
	_check(top.position.distance_to(before) > 0.1, "Live drag did not move wood")
	_check(camp.stats[14] > initial_time, "Drag interrupted simulation")
	_tap(at + panel.PAUSE.get_center())
	var paused_time := camp.stats[14]
	var ash := camp.model.bed()
	_check(panel.paused and ash != first_ash, "Pause or deposition failed")
	var heading := top.rotation.y
	_tap(at + panel.RIGHT.get_center())
	_check(absf(top.rotation.y - heading) > 0.2, "Rotation")
	await _capture("wood-moved")
	_tap(at + panel.DELETE.get_center())
	_check(camp.selected == 0 and not camp.log_nodes.has(9), "Delete selected piece")
	_tap(at + Vector2(122, 215))
	_tap(at + Vector2(386, 295))
	_tap(at + panel.ADD.get_center())
	_check(camp.log_count() == 9 and camp.selected > 9, "Add and select new log")
	_check(is_equal_approx(camp.selected_length(), 0.3048) and is_equal_approx(camp.moisture, 0.6),
			"New wood settings")
	await _capture("wood-added")
	_check(camp.stats[14] == paused_time and camp.model.bed() == ash, "Edits changed time or ground ash")
	_key(KEY_DELETE)
	for id in camp.log_nodes.keys():
		camp.selected = id
		_key(KEY_DELETE)
	_check(camp.log_count() == 0 and camp.model.bed() == ash, "Empty stack lost deposited ash")
	_key(KEY_A)
	_check(camp.log_count() == 1, "Add to empty pit")
	_tap(at + panel.KINDLING.get_center())
	_check(camp.log_count() == 2 and camp.stats[0] > 500 and camp.model.bed() == ash,
			"Lit kindling should leave previous ash in place")
	for i in 16:
		_key(KEY_A)
	await _settle()
	_check(panel.full_warning > 0.0, "Stack height or capacity guard")
	var high := camp.camera.unproject_position(camp.log_nodes[camp.selected].position)
	_check(high.y > 0 and high.x < at.x, "Tall stack is out of frame")
	await _capture("wood-full")
	# The tall tower was assembled while paused. It should topple under its
	# own weight once released, long before a pile of cold logs burns away.
	var tower_height := camp.stack_top
	var pieces := camp.log_count()
	var end := camp.stats[14] + 3.0
	camp.speed = 1.0
	_key(KEY_SPACE)
	for i in 360:
		await process_frame
		if camp.stats[14] >= end:
			break
	_check(camp.stack_top < tower_height * 0.7 and camp.log_count() == pieces, "Unstable tower did not fall intact")
	await _capture("wood-settled")
	_tap(at + panel.LARGE.get_center())
	_check(not camp.small and not panel.opened and not panel.paused, "Restart large")
	_check(camp.log_nodes[1].length_m > 0.7 and camp.model.bed() != ash, "New stack or clearing")
	_key(KEY_W)
	await _settle()
	_tap(panel._origin() + panel.SMALL.get_center())
	_check(camp.small and camp.log_nodes[1].length_m < 0.33, "Restart small")
	print("Interaction checks ", "FAILED" if failed else "passed")
	camp.queue_free()
	await process_frame
	quit(1 if failed else 0)
