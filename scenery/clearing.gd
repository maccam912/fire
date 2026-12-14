extends Node3D
## One static batch per surface type. Positions and radii are in metres.

var _rng := RandomNumberGenerator.new()
var _shape := FastNoiseLite.new()
var _vertex_count := 0

func build() -> void:
	_rng.seed = 76849
	_shape.seed = 233
	_shape.frequency = 1.55
	_shape.fractal_octaves = 3
	_ground()
	_stones()
	_trees()
	_ferns()
	_litter()
	_grass()
	_distance()

func _range(low: float, high: float) -> float:
	return _rng.randf_range(low, high)

func _radial(angle: float) -> Vector3:
	return Vector3(cos(angle), 0, sin(angle))

func _height(p: Vector3) -> float:
	var r := p.length()
	var rough := _shape.get_noise_2d(p.x, p.z)
	return (rough * 0.04 * smoothstep(0.52, 1.2, r)
			+ smoothstep(1.6, 4.7, r) * 0.31 * _shape.get_noise_2d(p.x * 0.33, p.z * 0.33)
			+ smoothstep(4.5, 15.0, r) * 0.85)

func _begin() -> SurfaceTool:
	_vertex_count = 0
	var batch := SurfaceTool.new()
	batch.begin(Mesh.PRIMITIVE_TRIANGLES)
	return batch

func _finish(batch: SurfaceTool, title: String, material: Material, shadows := false) -> void:
	batch.generate_normals()
	batch.index()
	var instance := MeshInstance3D.new()
	instance.name = title
	instance.mesh = batch.commit()
	instance.material_override = material
	if not shadows:
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)

func _vertex(batch: SurfaceTool, p: Vector3, color: Color, uv := Vector2.ZERO) -> void:
	batch.set_color(color)
	batch.set_uv(uv)
	batch.add_vertex(p)
	_vertex_count += 1

func _quad(batch: SurfaceTool, a: int, b: int, c: int, d: int) -> void:
	batch.add_index(a)
	batch.add_index(b)
	batch.add_index(c)
	batch.add_index(a)
	batch.add_index(c)
	batch.add_index(d)

func _ground() -> void:
	var batch := _begin()
	# A grid with higher density at the fire and increasingly coarse terrain outside.
	const SIDE := 81
	for z in SIDE:
		for x in SIDE:
			var u := float(x - 40) / 40.0
			var v := float(z - 40) / 40.0
			var p := Vector3(u * (1.25 + pow(u, 4) * 22.0), 0.0, v * (1.25 + pow(v, 4) * 22.0))
			p.y = _height(p)
			var brightness := 1.0 - 0.64 * smoothstep(1.1, 6.0, p.length())
			batch.set_tangent(Plane(1, 0, 0, 1))
			_vertex(batch, p, Color(brightness, brightness, brightness), Vector2(p.x, p.z))
			if x > 0 and z > 0:
				var i := z * SIDE + x
				_quad(batch, i - SIDE - 1, i - SIDE, i, i - 1)
	var surface := ShaderMaterial.new()
	surface.shader = preload("res://scenery/ground.gdshader")
	surface.set_shader_parameter("litter", preload("res://scenery/burned_ground_01_diff_1k.jpg"))
	surface.set_shader_parameter("litter_normal", preload("res://scenery/burned_ground_01_nor_gl_1k.jpg"))
	surface.set_shader_parameter("forest", preload("res://scenery/forrest_ground_01_diff_1k.jpg"))
	surface.set_shader_parameter("forest_normal", preload("res://scenery/forrest_ground_01_nor_gl_1k.jpg"))
	_finish(batch, "Forest floor", surface)

func _stones() -> void:
	var batch := _begin()
	var count := 18
	var arcs := PackedFloat32Array()
	var total := 0.0
	for i in count:
		var arc := _range(0.47, 1.61)
		total += arc
		arcs.append(arc)
	var angle := 0.13
	for arc in arcs:
		var span := TAU * arc / total
		angle += span * 0.5
		var center := _radial(angle) * _range(0.605, 0.666)
		var height := _range(0.052, 0.11)
		center.y = height * _range(0.18, 0.60)
		var scale_xyz := Vector3(_range(0.076, 0.132), height, span * 0.312)
		_stone(batch, center, scale_xyz, angle + _range(-0.31, 0.31), 16)
		angle += span * 0.5
	for i in 130:
		var center := _radial(_range(0.0, TAU)) * _range(0.67, 1.6)
		center.y = _height(center)
		var size := _range(0.006, 0.037)
		_stone(batch, center, Vector3(size, size * _range(0.37, 0.83), size * 1.31), _range(0, TAU), 6)
	for i in 18:
		var center := _radial(_range(0.0, TAU)) * _range(2.5, 7.0)
		center.y = _height(center)
		var size := _range(0.18, 0.65)
		_stone(batch, center, Vector3(size * 1.12, size * 0.8, size), _range(0, TAU), 8)
	var surface := ShaderMaterial.new()
	surface.shader = preload("res://scenery/stone.gdshader")
	surface.set_shader_parameter("granite", preload("res://scenery/rock_boulder_cracked_diff_1k.jpg"))
	surface.set_shader_parameter("fissures", preload("res://scenery/rock_boulder_cracked_nor_gl_1k.jpg"))
	_finish(batch, "Fire ring and gravel", surface, true)

func _stone(batch: SurfaceTool, center: Vector3, radii: Vector3, angle: float, sides: int) -> void:
	var tilt := Basis(Vector3.UP, -angle) * Basis(Vector3.RIGHT, _range(-0.41, 0.41))
	var color := Color("d7dbe4").lerp(Color("dcb795"), _range(0.0, 0.8)) * _range(0.29, 0.78)
	var seed_pos := center * 8.0
	var corner := _range(0.42, 1.01)
	var edge := _radial(_range(0.0, TAU)) * 0.74 + Vector3.UP * 0.72
	var start := _vertex_count
	var bands := sides >> 1
	for j in bands + 1:
		var latitude := PI * (float(j) / bands - 0.5)
		for k in sides:
			var p := _radial(TAU * k / sides) * cos(latitude) + Vector3.UP * sin(latitude)
			# Flatten weathered faces and cut a bevel at a different angle on each rock.
			p = p.sign() * Vector3(pow(abs(p.x), corner), pow(abs(p.y), corner), pow(abs(p.z), corner))
			p -= edge * maxf(0.0, p.dot(edge) - 0.85)
			var q := seed_pos + p * 0.83
			p *= 1.0 + _shape.get_noise_3dv(q) * 0.32
			var point := center + tilt * (radii * p)
			var soot := smoothstep(0.51, 0.68, Vector2(point.x, point.z).length())
			var contact := smoothstep(0.0, radii.y * 0.84, point.y - center.y + radii.y * 0.38)
			_vertex(batch, point, color * lerpf(0.24, 1.0, soot) * lerpf(0.18, 1.0, contact))
			if j > 0:
				var a := start + (j - 1) * sides + k
				var b := start + (j - 1) * sides + (k + 1) % sides
				_quad(batch, a, b, b + sides, a + sides)

func _trees() -> void:
	var batch := _begin()
	for i in 65:
		var distance := _range(2.6, 6.0) if i < 14 else _range(5.7, 11.0)
		var foot := _radial(_range(0, TAU)) * distance
		foot.y = _height(foot)
		var radius := _range(0.071, 0.22)
		var sides := 9 if distance < 6 else 6
		var shade := _range(0.18, 0.51)
		var color := Color(shade, shade, shade)
		var bend := _radial(_range(0, TAU)) * _range(0.03, 0.12)
		var offset := _range(0, 1)
		# A flared, fluted base merges into the trunk above the root line.
		for layer in 4:
			var h: float = [-0.38, 0.08, 0.66, 13.0][layer]
			var width: float = [1.88, 1.31, 1.0, 0.64][layer] * radius
			for side in sides + 1:
				var t := float(side) / sides
				var ray := _radial(TAU * t)
				var flute := 1.0 + 0.25 * sin(4.0 * TAU * t + offset) * maxf(0, 1.0 - 1.5 * h)
				var p := foot + Vector3.UP * h + bend * (h - sin(h)) + width * ray * flute
				_vertex(batch, p, color, Vector2(t + offset, -h * 0.81))
				if layer > 0 and side > 0:
					var j := _vertex_count - 1
					_quad(batch, j - sides - 2, j - sides - 1, j, j - 1)
		if distance > 10:
			continue
		for root in 4:
			var axis := _radial(_range(0, TAU))
			var end := foot + axis * radius * _range(2.8, 4.2)
			end.y = _height(Vector3(end.x, 0, end.z)) - 0.03
			_branch(batch, foot + Vector3.UP * radius * 0.72, end, radius * 0.51, color)
		for j in _rng.randi_range(3, 8):
			var h := _range(1.4, 6.3)
			var base := foot + Vector3.UP * h + bend * (h - sin(h))
			var ray := _radial(_range(0.0, TAU))
			var tip := base + ray * _range(0.22, 0.8) + Vector3.UP * _range(-0.49, 0.24)
			_branch(batch, base, tip, radius * 0.13, color)
			_branch(batch, base.lerp(tip, 0.5), tip + 0.23 * (ray.cross(Vector3.UP) + Vector3.UP), radius * 0.07, color)
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = preload("res://scenery/pine_bark_diff.jpg")
	bark.vertex_color_use_as_albedo = true
	bark.roughness = 0.95
	_finish(batch, "Forest", bark)

func _branch(batch: SurfaceTool, start: Vector3, tip: Vector3, radius: float, color: Color) -> void:
	var axis := (tip - start).normalized()
	var side := axis.cross(Vector3.UP).normalized()
	var across := side.cross(axis)
	var n := _vertex_count
	for j in 4:
		var t := TAU * j / 4.0
		var radial := side * cos(t) + across * sin(t)
		_vertex(batch, start + radial * radius, color, Vector2(j * 0.11, 0))
		_vertex(batch, tip + radial * radius * 0.18, color, Vector2(j * 0.11, 1))
		var a := n + j * 2
		var b := n + (j + 1) % 4 * 2
		_quad(batch, a, b, b + 1, a + 1)

func _ferns() -> void:
	var batch := _begin()
	# Each UV rectangle runs from the tip of one scanned frond to its stem.
	const FRONDS := [
		Rect2(0.075, 0.099, 0.18, 0.86), Rect2(0.303, 0.013, 0.171, 0.76),
		Rect2(0.52, 0.014, 0.16, 0.49), Rect2(0.502, 0.507, 0.145, 0.48),
		Rect2(0.704, 0.09, 0.16, 0.83)
	]
	for i in 56:
		var distance := _range(1.45, 2.41) if i < 12 else _range(2.42, 7.0)
		var foot := _radial(_range(0, TAU)) * distance
		foot.y = _height(foot) - 0.012
		var size := minf(0.35 + 0.36 * smoothstep(2.35, 3.0, distance), _range(0.36, 0.76))
		for j in _rng.randi_range(6, 14):
			var axis := _radial(_range(0, TAU))
			var side := axis.cross(Vector3.UP)
			var length := size * _range(0.6, 1.18)
			var rise := _range(0.13, 0.94)
			var twist := _range(-0.68, 0.68)
			var uv: Rect2 = FRONDS[_rng.randi_range(0, FRONDS.size() - 1)]
			var shade := _range(0.65, 1.17)
			for k in 6:
				var t := float(k) / 5.0
				var reach := axis * t * (1.0 - rise * 0.58)
				var bow := Vector3.UP * t * (rise + 0.81 * (1.0 - t))
				var center := foot + length * (reach + bow)
				var width := side.rotated(axis, twist * t) * length * 0.5 * uv.size.x / uv.size.y
				var c := Color(1, 1, 0.9) * shade * (0.32 + 0.68 * t)
				var v := uv.end.y - uv.size.y * t
				_vertex(batch, center - width, c, Vector2(uv.position.x, v))
				_vertex(batch, center + width, c, Vector2(uv.end.x, v))
				if k > 0:
					var a := _vertex_count - 4
					_quad(batch, a, a + 1, a + 3, a + 2)
	var surface := ShaderMaterial.new()
	surface.shader = preload("res://scenery/fern.gdshader")
	surface.set_shader_parameter("frond", preload("res://scenery/fern_02_diff_1k.jpg"))
	surface.set_shader_parameter("mask", preload("res://scenery/fern_02_alpha_1k.jpg"))
	_finish(batch, "Bracken", surface)

func _litter() -> void:
	var batch := _begin()
	for i in 205:
		var root := _radial(_range(0, TAU)) * _range(0.74, 1.7)
		var length := _range(0.026, 0.085)
		for j in _rng.randi_range(4, 12):
			var axis := _radial(_range(0, TAU))
			var foot := root + _radial(_range(0, TAU)) * _range(0, 0.063)
			foot.y = _height(foot) + 0.002
			var side := axis.cross(Vector3.UP) * 0.0012
			var tip := foot + axis * length * _range(0.55, 1.1)
			tip.y = _height(Vector3(tip.x, 0, tip.z)) + 0.002
			var c := Color("684323") * _range(0.33, 1.4)
			_vertex(batch, foot - side, c * 0.22)
			_vertex(batch, tip, c)
			_vertex(batch, foot + side, c * 0.42)
	# Curved blades close to the fire keep their volume as the camera swings low.
	for i in 82:
		var root := _radial(_range(0, TAU)) * _range(1.26, 2.53)
		var height := _range(0.06, 0.17)
		for j in _rng.randi_range(7, 18):
			var aim := _radial(_range(0, TAU))
			var foot := root + aim * _range(0.008, 0.049)
			foot.y = _height(foot) - 0.007
			var reach := aim * _range(0.018, 0.072)
			var tip := foot + reach + Vector3.UP * height * _range(0.36, 1.0)
			var mid := foot.lerp(tip, 0.56) - reach * 0.29
			var side := aim.cross(Vector3.UP) * _range(0.0012, 0.0036)
			var c := Color("4c5625") * _range(0.34, 0.78)
			_vertex(batch, foot - side, c * 0.26)
			_vertex(batch, mid - side, c * 0.64)
			_vertex(batch, mid + side, c * 0.64)
			_vertex(batch, foot + side, c * 0.26)
			_vertex(batch, foot - side, c * 0.26)
			_vertex(batch, mid + side, c * 0.64)
			_vertex(batch, mid - side, c * 0.64)
			_vertex(batch, tip, c)
			_vertex(batch, mid + side, c * 0.64)
	var foliage := StandardMaterial3D.new()
	foliage.cull_mode = BaseMaterial3D.CULL_DISABLED
	foliage.vertex_color_use_as_albedo = true
	foliage.roughness = 1.0
	_finish(batch, "Understory", foliage)

func _grass() -> void:
	var batch := _begin()
	const TUFTS := [Rect2(0.186, 0.743, 0.311, 0.139), Rect2(0.584, 0.75, 0.235, 0.108),
		Rect2(0.554, 0.865, 0.241, 0.128), Rect2(0.217, 0.891, 0.282, 0.109)]
	for i in 450:
		var distance := _range(2.0, 7.8)
		var root := _radial(_range(0, TAU)) * distance
		var spread := _range(0.031, 0.08) * minf(distance, 3.0)
		for j in 3:
			var foot := root + _radial(_range(0, TAU)) * _range(0, 0.09)
			foot.y = _height(foot) - 0.012
			var axis := _radial(_range(0, TAU))
			var side := axis * spread * _range(0.62, 1.25)
			var tip := foot + Vector3.UP * spread + axis.cross(Vector3.UP) * spread * _range(-0.6, 0.6)
			var uv: Rect2 = TUFTS[_rng.randi_range(0, TUFTS.size() - 1)]
			var c := Color(1, 0.91, 0.74) * _range(0.96, 1.54)
			_vertex(batch, foot - side, c * 0.37, Vector2(uv.position.x, uv.end.y))
			_vertex(batch, foot + side, c * 0.37, uv.end)
			_vertex(batch, tip + side, c, Vector2(uv.end.x, uv.position.y))
			_vertex(batch, tip - side, c, uv.position)
			var n := _vertex_count - 4
			_quad(batch, n, n + 1, n + 2, n + 3)
	var surface := ShaderMaterial.new()
	surface.shader = preload("res://scenery/fern.gdshader")
	surface.set_shader_parameter("frond", preload("res://scenery/grass_medium_01_diff_1k.jpg"))
	surface.set_shader_parameter("mask", preload("res://scenery/grass_medium_01_alpha_1k.jpg"))
	_finish(batch, "Grass", surface)

func _distance() -> void:
	# Near trees have geometry, with a cool soft-focus treeline behind them.
	var batch := _begin()
	for i in 65:
		var u := i / 64.0
		var base := _radial(u * TAU) * 12.0
		_vertex(batch, base - Vector3.UP, Color.WHITE, Vector2(u, 0.51))
		_vertex(batch, base + Vector3.UP * 10.0, Color.WHITE, Vector2(u, 0.19))
		if i > 0:
			var a := _vertex_count - 4
			_quad(batch, a, a + 2, a + 3, a + 1)
	var surface := ShaderMaterial.new()
	surface.shader = preload("res://scenery/distance.gdshader")
	surface.set_shader_parameter("forest", preload("res://scenery/misty_pines.jpg"))
	_finish(batch, "Treeline", surface)
