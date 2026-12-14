extends Node3D

const Clearing = preload("res://scenery/clearing.gd")
const Timber = preload("res://wood/log.gd")
const Audio = preload("res://sound/fire_audio.gd")
const STEP := 1.0 / 36.0
enum Update { EDIT, SNAP, BLEND }
var model := Hearth.new()
var controls := preload("res://scripts/controls.gd").new()
var tour := false
var camera := Camera3D.new()
var flame := OmniLight3D.new()
var coals := OmniLight3D.new()
var audio := Audio.new()
var bed := preload("res://scripts/bed.gd").new()
var plume := ShaderMaterial.new()
var atlas: ImageTexture
var previous_atlas: ImageTexture
var previous_stats: PackedFloat32Array
var previous_drift := 0.0
var log_nodes: Dictionary[int, Timber] = {}
var selected := 0
var drag_plane := Plane(Vector3.UP)
var drag_offset := Vector3.ZERO
var panel_shift := 0.0
var editing_view := 0.0
var stack_top := 0.0
var extra_height := 0.0
var remainder := 0.0
var drift := 0.0
var speed := 1.0
var playback := 1.0:
	set(rate):
		playback = rate
		audio.set_playback(rate)
var wind := 0.18
var moisture := 0.18
var oxygen := 21.0
var flammability := 1.0
var small := true
var yaw := 0.44
var elevation := 0.285
var distance := 1.39
var captures := {}
var frame := 0
var record := false
var stats: PackedFloat32Array

func _ready() -> void:
	var override_distance := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			for n in arg.trim_prefix("--shots=").split(","):
				captures[int(n)] = true
		if arg.begins_with("--speed="):
			speed = clampf(float(arg.trim_prefix("--speed=")),0.1,12.0)
		if arg.begins_with("--playback="):
			var rate := float(arg.trim_prefix("--playback="))
			if rate in controls.PLAYBACK_RATES:
				playback = rate
		if arg.begins_with("--wind="):
			wind = clampf(float(arg.trim_prefix("--wind=")),-6.0,6.0)
		if arg.begins_with("--wet="):
			moisture = clampf(float(arg.trim_prefix("--wet=")),0.0,0.60)
		if arg.begins_with("--oxygen="):
			oxygen = clampf(float(arg.trim_prefix("--oxygen=")),0.0,42.0)
		if arg.begins_with("--flammability="):
			flammability = clampf(float(arg.trim_prefix("--flammability=")),0.25,2.0)
		if arg == "--large":
			small = false
		if arg.begins_with("--yaw="):
			yaw = float(arg.trim_prefix("--yaw="))
		if arg.begins_with("--distance="):
			override_distance = true
			distance = clampf(float(arg.trim_prefix("--distance=")),0.66,2.68)
		if arg == "--tour":
			tour = true
		if arg == "--controls":
			controls.opened = true
		if arg == "--film":
			record = true
	if not small and not override_distance:
		distance = 1.91
	if OS.has_feature("android"):
		get_viewport().scaling_3d_scale = clampf(600.0/get_viewport().size.y,0.35,1.0)
	RenderingServer.set_default_clear_color(Color("111722"))
	_setup_scene()
	var clearing := Clearing.new()
	add_child(clearing)
	clearing.build()
	add_child(audio)
	audio.set_playback(playback)
	model.reset(moisture,small)
	_setup_volume()
	add_child(bed)
	for i in 24:
		model.tick(wind,1.0,oxygen,flammability)
	_update_view()
	_display(Update.SNAP)
	var canvas := CanvasLayer.new()
	add_child(canvas)
	controls.camp = self
	canvas.add_child(controls)

func relight() -> void:
	selected = 0
	extra_height = 0.0
	_clear_wood()
	model.reset(moisture,small)
	remainder = 0
	drift = 0
	for i in 24:
		model.tick(wind,1.0,oxygen,flammability)
	flame.position = Vector3(0,0.38,0)
	distance = 1.39 if small else 1.91
	_update_view()
	_display(Update.SNAP)

func log_count() -> int:
	return log_nodes.size()

func selected_length() -> float:
	return log_nodes[selected].length_m if log_nodes.has(selected) else 0.0

func add_log(length_m:float,kindling:=false) -> bool:
	var id := model.add_log(length_m,moisture,kindling)
	if id == 0:
		return false
	selected = id
	_display()
	return true

func delete_log() -> void:
	if selected != 0:
		model.remove_log(selected)
		selected = 0
		_display()

func rotate_log(radians:float) -> void:
	if log_nodes.has(selected):
		var log_piece := log_nodes[selected]
		var pos := log_piece.position
		model.move_log(selected,pos.x,pos.z,log_piece.rotation.y+radians)
		_display()

func select_log(point:Vector2) -> bool:
	var eye := camera.project_ray_origin(point)
	var ray := camera.project_ray_normal(point)
	# Expand narrow touch targets by about ten pixels only on a miss.
	selected = model.pick_log(eye,ray,distance*0.010)
	if not log_nodes.has(selected):
		return false
	var center := log_nodes[selected].position
	drag_plane = Plane(Vector3.UP,center.y)
	var hit = drag_plane.intersects_ray(eye,ray)
	if hit == null:
		return false
	drag_offset = center - hit
	return true

func drag_log(point:Vector2) -> void:
	if not log_nodes.has(selected):
		return
	# Keep the grab point fixed even as the support height changes.
	var hit = drag_plane.intersects_ray(camera.project_ray_origin(point),camera.project_ray_normal(point))
	if hit != null:
		var pos: Vector3 = hit + drag_offset
		model.move_log(selected,pos.x,pos.z,log_nodes[selected].rotation.y)
		_display()

func orbit(turn:Vector2) -> void:
	yaw -= turn.x
	elevation = clampf(elevation+turn.y,-0.035,1.42)
	_update_view()

func zoom(amount:float) -> void:
	distance = clampf(distance+amount*0.003,0.66,2.68)
	_update_view()

func _setup_scene() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("475568")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("95b6e0")
	environment.ambient_light_energy = 0.175
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 0.94
	environment.fog_enabled = true
	environment.fog_light_color = Color("475774")
	environment.fog_light_energy = 0.48
	environment.fog_density = 0.046
	environment.fog_sky_affect = 0.8
	environment.glow_enabled = true
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	environment.glow_intensity = 0.31
	environment.glow_hdr_threshold = 1.04
	environment.glow_hdr_scale = 1.4
	camera.environment = environment
	camera.fov = 39
	camera.near = 0.035
	camera.far = 48
	add_child(camera)
	add_child(flame)
	flame.light_color = Color("ffae62")
	flame.omni_range = 3.7
	flame.omni_attenuation = 0.83
	flame.shadow_enabled = true
	flame.shadow_bias = 0.043
	flame.shadow_normal_bias = 0.6
	flame.shadow_blur = 2.5
	add_child(coals)
	coals.light_color = Color("ff6725")
	coals.omni_range = 1.19
	var moon := DirectionalLight3D.new()
	add_child(moon)
	moon.rotation_degrees = Vector3(-53,-146,0)
	moon.light_color = Color("acc6f8")
	moon.light_energy = 0.16

func _setup_volume() -> void:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	box.scale = Vector3(1.75,1.75,1.5)
	box.position.y = 0.84375
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.shader = preload("res://shaders/plume.gdshader")
	atlas = ImageTexture.create_from_image(_volume())
	plume.set_shader_parameter("grid",atlas)
	var texture := ImageTexture3D.new()
	var layers: Array[Image] = []
	var data := model.turbulence()
	for z in 64:
		layers.append(Image.create_from_data(64,64,false,Image.FORMAT_RGBA8,data.slice(z*16384,(z+1)*16384)))
	texture.create(Image.FORMAT_RGBA8,64,64,64,false,layers)
	plume.set_shader_parameter("turbulence",texture)
	if OS.has_feature("android"):
		plume.set_shader_parameter("step_m",0.026)
	box.material_override = plume
	add_child(box)

func _volume() -> Image:
	return Image.create_from_data(448,336,false,Image.FORMAT_RGBA8,model.volume())

func _clear_wood() -> void:
	for piece in log_nodes.values():
		piece.queue_free()
	log_nodes.clear()

func _sync_wood(interpolate: bool) -> void:
	# Native array order changes with stacking. Preserve meshes by ID so a
	# drag, a cut, or a deletion never transfers the bark of an adjacent log.
	var info := model.logs()
	var live := {}
	stack_top = 0.0
	for i in range(info.size() / Timber.STRIDE):
		var k := Timber.STRIDE*i
		var id := int(info[k+8])
		live[id] = true
		var top := info[k+1] + info[k+4]*0.5*absf(sin(info[k+7])) + info[k+5]*info[k+6]
		stack_top = maxf(stack_top,top)
		if not log_nodes.has(id):
			var piece := Timber.new()
			add_child(piece)
			piece.build(info[k+4],info[k+5],int(info[k+9]),int(info[k+10]),bed.texture)
			log_nodes[id] = piece
		log_nodes[id].sync(info,k,model.surface(i),interpolate)
	for id in log_nodes.keys():
		if not live.has(id):
			log_nodes[id].queue_free()
			log_nodes.erase(id)
	if not live.has(selected):
		selected = 0

func _display(mode := Update.EDIT) -> void:
	# During slow motion, reuse two atlases and upload only on solver ticks.
	# A wood edit updates the solid mask in place, preserving the playback clock.
	var image := _volume()
	if mode == Update.BLEND:
		var spare := previous_atlas
		previous_atlas = atlas
		if spare:
			spare.update(image)
			atlas = spare
		else:
			atlas = ImageTexture.create_from_image(image)
		plume.set_shader_parameter("previous_grid",previous_atlas)
		plume.set_shader_parameter("grid",atlas)
		previous_stats = stats
	else:
		atlas.update(image)
		if mode == Update.SNAP:
			previous_stats = PackedFloat32Array()
	bed.display(model.bed())
	_sync_wood(mode == Update.BLEND)
	stats = model.stats()
	if mode == Update.EDIT:
		_present(1.0 if previous_stats.is_empty() else remainder / STEP,0.0)
	elif mode == Update.SNAP:
		_present(1.0,1.0)

func _present(weight: float, elapsed_ticks: float) -> void:
	var sample := stats
	if not previous_stats.is_empty():
		sample = stats.duplicate()
		for i in range(3,15):
			sample[i] = lerpf(previous_stats[i],stats[i],weight)
		for piece in log_nodes.values():
			piece.interpolate_pose(weight)
	var power := clampf(sqrt(sample[6]/(500.0 if small else 850.0)),0.0,1.6)
	var glow := clampf(sample[3]*(4.0 if small else 2.0),0.0,1.0)
	var center := Vector3(sample[7],sample[8],sample[9])
	# The extended flame casts softer, slower-moving shadows than a
	# point source at the instantaneous centroid.
	var source := Vector3(center.x*0.65,center.y,center.z*0.65) + Vector3(0,0.131,0)
	flame.position = source if frame == 0 else flame.position.lerp(source,1.0-pow(0.925,elapsed_ticks))
	flame.light_energy = lerpf(flame.light_energy,pow(power,1.12)*1.60,1.0-pow(0.78,elapsed_ticks) if frame else 1.0)
	coals.position = Vector3(sample[10],sample[11],sample[12]) + Vector3(0,0.076,0)
	coals.light_energy = glow*0.76
	audio.mix_fire(power,glow,sample[4]*130.0,sqrt(absf(sample[13])/6.0))
	plume.set_shader_parameter("intensity",power)
	plume.set_shader_parameter("seconds",sample[14])
	plume.set_shader_parameter("drift",lerpf(previous_drift,drift,weight))
	plume.set_shader_parameter("grid_blend",weight)

func _update_view() -> void:
	var height := lerpf(0.15,0.385,smoothstep(0.66,1.84,distance))
	var edit_weight := smoothstep(0.0,1.0,editing_view)
	var target := Vector3.UP * (lerpf(height,0.12 if small else 0.19,edit_weight) + extra_height*0.54)
	var reach := distance + extra_height*1.65
	# Move the fire into the open part of the screen and look down into
	# the ring for editing. Orbit and zoom still work with either tab up.
	var angle := lerpf(elevation,lerpf(0.52,1.42,(elevation+0.035)/1.455),edit_weight)
	var shift := smoothstep(0.0,1.0,panel_shift)*controls.panel_width()*tan(deg_to_rad(camera.fov*0.5))
	target += Vector3(cos(yaw),0,-sin(yaw)) * (shift*reach/get_viewport().get_visible_rect().size.y)
	camera.position = target+Vector3(sin(yaw)*cos(angle),sin(angle),cos(yaw)*cos(angle))*reach
	camera.look_at(target)

func _process(dt:float) -> void:
	var overlay := 1.0 if controls.opened else 0.0
	var edit := 1.0 if controls.editing() else 0.0
	# Pull back for tall stacks. Keep the camera still during a drag.
	var fit := maxf(0.0,stack_top-(0.34 if small else 0.55))
	if controls.drag in ["log", "move_log"]:
		fit = extra_height
	if panel_shift != overlay or editing_view != edit or extra_height != fit:
		panel_shift = move_toward(panel_shift,overlay,dt*5.0)
		editing_view = move_toward(editing_view,edit,dt*3.5)
		# Reframe rapid additions promptly and ease back in as the pile settles.
		var rate := 7.5 if fit > extra_height else 4.5
		extra_height = lerpf(extra_height,fit,1.0-exp(-dt*rate))
		if absf(extra_height-fit) < 0.0005:
			extra_height = fit
		_update_view()
	for id in log_nodes:
		log_nodes[id].highlight(id == selected and controls.editing())
	if tour:
		yaw += dt*0.114
		elevation = 0.24 + smoothstep(21,42,frame/30.0)*0.70
		distance = (1.36 if small else 2.06) - smoothstep(19,42,frame/30.0)*(0.52 if small else 0.72)
		_update_view()
	if not controls.paused:
		# Only the simulation clock slows. Camera motion and taps stay responsive.
		var elapsed := minf(dt,0.085) * playback
		remainder += elapsed
		if remainder >= STEP:
			previous_drift = drift
			while remainder >= STEP:
				remainder -= STEP
				drift += model.tick(wind,speed,oxygen,flammability)*STEP
			_display(Update.BLEND if playback < 1.0 else Update.SNAP)
		if not previous_stats.is_empty():
			_present(remainder / STEP,elapsed / STEP)
	frame += 1
	if record or captures.has(frame):
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://captures/frame-%05d.png" % frame)
		if captures.erase(frame):
			print(frame," ",stats)
			if captures.is_empty():
				record = false
				audio.stop_audio()
				for i in 4:
					await get_tree().process_frame
				get_tree().quit()
