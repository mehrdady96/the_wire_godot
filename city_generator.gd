extends Node3D
## Procedural city following THE WIRE's circular rope.
## Assign imported .glb scenes in Building Models. No player script edits needed.

@export_group("Models")
@export var building_models: Array[PackedScene] = []
@export var player: Node3D
@export var cast_shadows: bool = false

@export_group("Circular Path")
@export var rope_radius: float = 1000.0
@export var row_offsets: Array[float] = [-12.0, 12.0]
@export var ground_height: float = -15.0
@export var building_rotation_y: float = 90.0
@export var follow_curve: bool = false
@export_range(0, 2) var biome_index: int = 1
@export var enabled: bool = true

@export_group("City")
@export_range(1, 1000) var buildings_per_chunk: int = 12
@export var minimum_scale: float = 1.0
@export var maximum_scale: float = 1.0
@export var city_seed: int = 91
@export_group("Inner Ring")
@export var inner_row_enabled: bool = false
@export var inner_row_model: PackedScene
@export var inner_row_offset: float = -20.0
@export_range(1, 1000) var inner_row_density: int = 40
@export var inner_row_scale: float = 1.0

@export_group("Streaming")
@export_range(20.0, 500.0) var chunk_length: float = 100.0
@export_range(0, 12) var chunks_ahead: int = 3
@export_range(0, 12) var chunks_behind: int = 2

var _models: Array = []
var _active_chunks: Dictionary = {}
var _chunk_count: int = 0
var _current_chunk: int = -1
var _regular_model_count: int = 0
var _inner_model_index: int = -1


func _ready() -> void:
	if player == null:
		player = get_node_or_null("../ProtoController") as Node3D

	if player == null:
		push_error("CityGenerator: assign Player in the Inspector.")
		set_process(false)
		return

	if rope_radius <= 0.0 or row_offsets.is_empty() or chunk_length <= 0.0 or minimum_scale <= 0.0 or maximum_scale < minimum_scale:
		push_error("CityGenerator: check radius, offsets, chunk length and scales.")
		set_process(false)
		return

	for offset in row_offsets:
		if rope_radius + offset <= 0.0:
			push_error("CityGenerator: a row has invalid radius.")
			set_process(false)
			return

	# Read the meshes and materials once, without adding the model scenes
	# themselves to the game. MultiMesh instances reuse these resources.
	for scene in building_models:
		if scene == null:
			continue
		var template: Node = scene.instantiate()
		var parts: Array = []
		_collect_meshes(template, Transform3D.IDENTITY, parts)
		template.free()
		if not parts.is_empty():
			_models.append(parts)

	if _models.is_empty():
		push_error("CityGenerator: add at least one GLB scene to Building Models.")
		set_process(false)
		return
	_regular_model_count = _models.size()

	if inner_row_enabled and inner_row_model != null:
		var template = inner_row_model.instantiate()
		var parts: Array = []

		_collect_meshes(template, Transform3D.IDENTITY, parts)

		template.free()

		if not parts.is_empty():
			_inner_model_index = _models.size()
			_models.append(parts)
	_chunk_count = maxi(1, ceili(TAU * rope_radius / chunk_length))
	_update_chunks()


func _process(_delta: float) -> void:
	if is_instance_valid(player):
		_update_chunks()


func _collect_meshes(node: Node, parent_transform: Transform3D, parts: Array) -> void:
	var local_transform: Transform3D = parent_transform
	if node is Node3D:
		local_transform = parent_transform * (node as Node3D).transform

	if node is MeshInstance3D:
		var visual := node as MeshInstance3D
		if visual.mesh != null:
			var source_mesh: Mesh = visual.mesh
			# Preserve per-surface material overrides from imported scenery.
			var has_override: bool = false
			for i in range(source_mesh.get_surface_count()):
				if visual.get_surface_override_material(i) != null:
					has_override = true
					break
			if has_override:
				source_mesh = source_mesh.duplicate() as Mesh
				for i in range(source_mesh.get_surface_count()):
					var override_material: Material = visual.get_surface_override_material(i)
					if override_material != null:
						source_mesh.surface_set_material(i, override_material)

			parts.append({
				"mesh": source_mesh,
				"transform": local_transform,
				"material": visual.material_override
			})

	for child in node.get_children():
		_collect_meshes(child, local_transform, parts)


func _update_chunks() -> void:
	var local_player: Vector3 = to_local(player.global_position)
	var angle: float = fposmod(atan2(-local_player.z, local_player.x), TAU)
	var index: int = mini(floori(angle / TAU * _chunk_count), _chunk_count - 1)
	if index == _current_chunk:
		return
	_current_chunk = index

	var wanted: Dictionary = {}
	for offset in range(-chunks_behind, chunks_ahead + 1):
		wanted[posmod(index + offset, _chunk_count)] = true

	# Remove distant chunks before creating new ones.
	for old_index in _active_chunks.keys():
		if not wanted.has(old_index):
			var old_chunk: Node3D = _active_chunks[old_index]
			remove_child(old_chunk)
			old_chunk.queue_free()
			_active_chunks.erase(old_index)

	for new_index in wanted.keys():
		if not _active_chunks.has(new_index):
			_active_chunks[new_index] = _create_chunk(new_index)


func _create_chunk(index: int) -> Node3D:
	var chunk := Node3D.new()
	chunk.name = "CityChunk_%d" % index
	add_child(chunk)

	var biome: int = floori(float(index) * 3.0 / float(_chunk_count))
	if biome != biome_index:
		return chunk

	# Same seed for a given sector: the city looks identical on each lap.
	var rng := RandomNumberGenerator.new()
	rng.seed = city_seed + index * 7919
	var angle_per_chunk: float = TAU / float(_chunk_count)
	var transforms_by_model: Array = []
	for i in range(_models.size()):
		transforms_by_model.append([])

	var row_count: int = row_offsets.size()
	var slots: int = ceili(float(buildings_per_chunk) / float(row_count))
	for i in range(buildings_per_chunk):
		var slot: int = floori(float(i) / float(row_count))
		var angle: float = (float(index) + (float(i) + 0.5) / float(buildings_per_chunk)) * angle_per_chunk
		var radius: float = rope_radius + row_offsets[i % row_count]
		var position_on_ring := Vector3(
			radius * cos(angle),
			ground_height,
			-radius * sin(angle)
		)
		var model_index: int = rng.randi_range(0, _regular_model_count - 1)
		var building_scale: float = rng.randf_range(minimum_scale, maximum_scale)
		var yaw: float = deg_to_rad(building_rotation_y)
		if follow_curve:
			yaw += angle
		var building_basis := Basis(Vector3.UP, yaw)
		building_basis = building_basis.scaled(Vector3.ONE * building_scale)
		transforms_by_model[model_index].append(Transform3D(building_basis, position_on_ring))

	if inner_row_enabled and _inner_model_index != -1:

		for offset in [inner_row_offset, -inner_row_offset]:

			var inner_radius: float = rope_radius + offset

			for i in range(inner_row_density):

				var angle: float = (
					float(index) +
					(float(i) + 0.5) / float(inner_row_density)
				) * angle_per_chunk

				var pos := Vector3(
					inner_radius * cos(angle),
					ground_height,
					-inner_radius * sin(angle)
				)

				var yaw: float = deg_to_rad(building_rotation_y)

				if follow_curve:
					yaw += angle

				var hill_basis := Basis(Vector3.UP, yaw)

				hill_basis = hill_basis.scaled(
					Vector3.ONE * inner_row_scale
				)

				transforms_by_model[_inner_model_index].append(
					Transform3D(hill_basis, pos)
				)

		var inner_radius: float = rope_radius + inner_row_offset

		for i in range(inner_row_density):

			var angle: float = (
				float(index) +
				(float(i) + 0.5) / float(inner_row_density)
			) * angle_per_chunk

			var pos := Vector3(
				inner_radius * cos(angle),
				ground_height,
				-inner_radius * sin(angle)
			)

			var yaw: float = deg_to_rad(building_rotation_y)

			if follow_curve:
				yaw += angle

			var hill_basis := Basis(Vector3.UP, yaw)

			hill_basis = hill_basis.scaled(
				Vector3.ONE * inner_row_scale
			)

			transforms_by_model[_inner_model_index].append(
				Transform3D(hill_basis, pos)
			)
	# Each model (and each mesh part inside it) gets a single MultiMesh.
	for model_index in range(_models.size()):
		var placements: Array = transforms_by_model[model_index]
		if placements.is_empty():
			continue
		for part in _models[model_index]:
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.mesh = part["mesh"]
			multimesh.instance_count = placements.size()
			var part_transform: Transform3D = part["transform"]
			for i in range(placements.size()):
				var placement: Transform3D = placements[i]
				multimesh.set_instance_transform(i, placement * part_transform)

			var instance := MultiMeshInstance3D.new()
			instance.multimesh = multimesh
			instance.material_override = part["material"]
			if not cast_shadows:
				instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			chunk.add_child(instance)

	return chunk
