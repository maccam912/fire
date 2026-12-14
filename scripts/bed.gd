extends Node3D
## A single height field supports both the powder and the scattered coals.
## The grid stays in world space when the logs move or break.

const SIDE := 96
const SPAN := 1.2
const CHIPS := 2112
const CRUST := preload("res://shaders/coal.gdshader")
var texture: ImageTexture

func display(data: PackedByteArray) -> void:
	var img := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RG8, data)
	if texture:
		texture.update(img)
		return
	texture = ImageTexture.create_from_image(img)
	# Align each vertex with the centre of its texel in AshBed.
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * SPAN * (SIDE - 1) / SIDE
	plane.subdivide_width = SIDE - 2
	plane.subdivide_depth = SIDE - 2
	var powder := MeshInstance3D.new()
	powder.mesh = plane
	_attach(powder, false)
	_add_chips()

func _attach(node: GeometryInstance3D, chips: bool) -> void:
	var material := ShaderMaterial.new()
	material.shader = CRUST
	material.set_shader_parameter("carbon", preload("res://wood/carbon.png"))
	material.set_shader_parameter("litter", preload("res://scenery/burned_ground_01_diff_1k.jpg"))
	material.set_shader_parameter("litter_normal", preload("res://scenery/burned_ground_01_nor_gl_1k.jpg"))
	material.set_shader_parameter("bed", texture)
	material.set_shader_parameter("chip", chips)
	node.extra_cull_margin = 0.18
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)

func _add_chips() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 931451
	var chip := SphereMesh.new()
	chip.radial_segments = 5
	chip.rings = 2
	chip.height = 2.0
	chip.radius = 1.0
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = chip
	batch.instance_count = CHIPS
	for i in CHIPS:
		var width := rng.randf_range(0.0025, 0.015)
		var radius := sqrt(rng.randf()) * (0.27 if i % 3 == 0 else 0.53)
		var point := Vector3(radius, 0, 0).rotated(Vector3.UP, rng.randf() * TAU)
		var axes := Vector3(width, width * rng.randf_range(0.23, 0.68), width * rng.randf_range(0.44, 0.98))
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled_local(axes)
		batch.set_instance_transform(i, Transform3D(basis, point))
		batch.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	var coals := MultiMeshInstance3D.new()
	coals.multimesh = batch
	_attach(coals, true)
