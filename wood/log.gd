extends Node3D

# The solver and the mesh share a cylinder along local +X. UV.x goes from
# butt to tip and UV.y wraps from +Y toward +Z, in turns.
const SURFACE := preload("res://wood/log.gdshader")
const BARK := preload("res://wood/pine_bark_diff_1k.jpg")
const HEIGHT := preload("res://wood/pine_bark_disp_1k.jpg")
const NORMALS := preload("res://wood/pine_bark_nor_gl_1k.jpg")
const CARBON := preload("res://wood/carbon.png")
const SIDES := 36
const SLICES := 48
const CAP_RINGS := [0.0, 0.48, 0.84, 0.94, 1.0]
# Native record: position, yaw, length, radius, mean scale, pitch, id,
# original id, fracture side, each section relative to the mean, roll.
const STRIDE := 11 + 24 + 1

var _body := MeshInstance3D.new()
var _surface := ShaderMaterial.new()
var _state: ImageTexture
var _highlighted := false
var length_m: float
var _half: int
var _previous: Transform3D
var _next: Transform3D

func build(length: float, radius_m: float, source: int, side: int, bed: ImageTexture) -> void:
	# Roll about the log's own X axis before pitching and turning the log.
	rotation_order = EULER_ORDER_YZX
	length_m = length
	_half = side
	var rng := RandomNumberGenerator.new()
	rng.seed = (source - 1) * 919 + 4202
	var phase := rng.randf_range(0.0, TAU)
	_surface.shader = SURFACE
	_surface.set_shader_parameter("bark", BARK)
	_surface.set_shader_parameter("bark_depth", HEIGHT)
	_surface.set_shader_parameter("bark_normal", NORMALS)
	_surface.set_shader_parameter("carbon", CARBON)
	_surface.set_shader_parameter("bed", bed)
	# Keep the grain continuous across the break. The second piece begins
	# exactly one half-length farther along the original bark texture.
	var grain := Vector2(rng.randf(), rng.randf())
	if side == 1:
		grain.y += length_m / (TAU * radius_m)
	_surface.set_shader_parameter("offset", grain)
	_surface.set_shader_parameter("broken_side", float(side))
	_surface.set_shader_parameter("aspect", length_m / (TAU * radius_m))
	_surface.set_shader_parameter("rings", clampf(radius_m * 250.0, 7.0, 23.0))
	_surface.set_shader_parameter("radius_m", radius_m)
	_body.extra_cull_margin = radius_m * 2.0
	_body.material_override = _surface
	_body.mesh = _make_mesh(length_m, radius_m, phase)
	add_child(_body)


func sync(info: PackedFloat32Array, k: int, data: PackedByteArray, interpolate := false) -> void:
	_previous = _next
	var angles := Vector3(info[k+35], info[k+3], info[k+7])
	_next = Transform3D(Basis.from_euler(angles, rotation_order), Vector3(info[k], info[k+1], info[k+2]))
	if not interpolate or not _state:
		_previous = _next
		transform = _next
	var img := Image.create_from_data(24, 12, false, Image.FORMAT_RGBA8, data)
	if _state:
		_state.update(img)
	else:
		_state = ImageTexture.create_from_image(img)
		_surface.set_shader_parameter("surface_state", _state)
	_surface.set_shader_parameter("profile", info.slice(k+11, k+35))
	_body.scale = Vector3(1.0, info[k+6], info[k+6])

func interpolate_pose(weight: float) -> void:
	transform = _previous.interpolate_with(_next, weight)

func highlight(selected: bool) -> void:
	if selected != _highlighted:
		_highlighted = selected
		_surface.set_shader_parameter("selected", selected)


func _make_mesh(length_m: float, radius_m: float, phase: float) -> ArrayMesh:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Duplicate each fracture ring. It joins its neighbor seamlessly until
	# the load-bearing charcoal is spent and that section can break away.
	var start := 0
	var slice := 0
	var first := 0.0
	var center := 0.0
	while slice < SLICES:
		var span := 2 + int(2.6 * absf(sin(slice * 3.3 + phase)))
		if slice + span >= SLICES - 1:
			span = SLICES - slice
		center = (slice + span * 0.5) / SLICES
		if slice == 0:
			first = center
		for ring in range(span + 1):
			var u := float(slice + ring) / SLICES
			var seam := ring == 0 or ring == span
			_ring(mesh, u, 1.0, false, length_m, radius_m, phase, seam, center)
			if ring > 0:
				_stitch(mesh, start - SIDES - 1, false)
			start += SIDES + 1
		slice += span
	for end in [0.0, 1.0]:
		for ring in range(CAP_RINGS.size()):
			_ring(mesh, end, CAP_RINGS[ring], true, length_m, radius_m, phase,
					true, first if end == 0.0 else center)
			if ring > 0:
				_stitch(mesh, start - SIDES - 1, end > 0.5, ring == 1)
			start += SIDES + 1
	return mesh.commit()


func _ring(mesh: SurfaceTool, u: float, r: float, cap: bool,
		length_m: float, radius_m: float, phase: float, seam: bool, center: float) -> void:
	var sign_x := signf(u - 0.5)
	var axial := u if _half == 0 else u * 0.5 + (0.5 if _half > 0 else 0.0)
	var taper := 1.0 + (axial - 0.5) * 0.07 * cos(phase)
	var bend := Vector3(0, sin(phase + 4.0 * axial), cos(phase - 3.0 * axial)) * 0.032
	for i in range(SIDES + 1):
		var v := float(i) / SIDES
		var a := v * TAU
		var radial := Vector3(0, cos(a), sin(a))
		# Low ridges and a slightly uneven saw cut. The final end-grain
		# ring reuses the exact contour of the corresponding bark ring.
		var lobes := 0.028 * sin(3.0 * a + phase + axial) + 0.018 * cos(5.0 * a - 4.0 * axial)
		lobes += 0.014 * sin(9.0 * a + phase - 7.0 * axial) + 0.009 * cos(14.0 * a + axial)
		var edge := (taper + lobes) * r
		var pos := radius_m * (radial * edge + bend)
		pos.x = length_m * (u - 0.5)
		var cut := r * (0.062 * sin(a + phase) + 0.027 * sin(a * 13.0 + phase) * r * r)
		if _half != 0 and sign_x == -_half:
			cut += r * (0.13 * sin(7.0 * a + phase) + 0.09 * cos(16.0 * a))
		pos.x += radius_m * sign_x * (cut - 0.042) * smoothstep(0.38, 0.50, absf(u - 0.5))
		var normal := radial
		var tangent := Plane(Vector3(0, -sin(a), cos(a)), -1.0)
		if cap:
			pos.x += radius_m * sign_x * 0.042 * (1.0 - smoothstep(0.88, 1.0, r))
			normal = (Vector3.RIGHT * sign_x + radial * 0.7 * smoothstep(0.9, 1.0, r)).normalized()
			tangent = Plane(Vector3.UP.slide(normal).normalized(), -sign_x)
		mesh.set_normal(normal)
		mesh.set_tangent(tangent)
		mesh.set_uv(Vector2(u, v))
		mesh.set_uv2(Vector2(radial.y, radial.z) * edge)
		mesh.set_color(Color(float(cap), r, float(seam), center))
		mesh.add_vertex(pos)


func _stitch(mesh: SurfaceTool, start: int, flip: bool, center := false) -> void:
	for i in range(start, start + SIDES):
		var next := i + SIDES + 1
		if not center:
			mesh.add_index(i)
			mesh.add_index(i + 1 if flip else next)
			mesh.add_index(next if flip else i + 1)
		mesh.add_index(next)
		mesh.add_index(i + 1 if flip else next + 1)
		mesh.add_index(next + 1 if flip else i + 1)
