extends Node3D
## Procedural forest following THE WIRE's circular rope.
## Assign imported .glb scenes in Tree Models. No player script edits needed.

@export_group("Models")
@export var tree_models: Array[PackedScene] = []
@export var player: Node3D
@export var cast_shadows: bool = false

@export_group("Circular Path")
@export var rope_radius: float = 1000.0
@export var minimum_offset: float = 5.0
@export var maximum_offset: float = 50.0
@export var ground_height: float = -8.0

@export_group("Forest")
@export_range(1, 1000) var trees_per_chunk: int = 80
@export var minimum_scale: float = 0.8
@export var maximum_scale: float = 1.5
@export var forest_seed: int = 43

@export_group("Streaming")
@export_range(20.0, 500.0) var chunk_length: float = 100.0
@export_range(0, 12) var chunks_ahead: int = 3
@export_range(0, 12) var chunks_behind: int = 2

var _models: Array = []
var _active_chunks: Dictionary = {}
var _chunk_count: int = 0
var _current_chunk: int = -1


func _ready() -> void:
	if player == null:
		player = get_node_or_null("../ProtoController") as Node3D

	if player == null:
		push_error("ForestGenerator: assign Player in the Inspector.")
		set_process(false)
		return

	if rope_radius <= maximum_offset or minimum_offset < 0.0 or maximum_offset < minimum_offset or chunk_length <= 0.0 or minimum_scale <= 0.0 or maximum_scale < minimum_scale:
		push_error("ForestGenerator: check radius, offsets, chunk length and scales.")
		set_process(false)
		return

	# Read the meshes and materials once, without adding the model scenes
	# themselves to the game. MultiMesh instances reuse these resources.
	for scene in tree_models:
		if scene == null:
			continue
		var template: Node = scene.instantiate()
		var parts: Array = []
		_collect_meshes(template, Transform3D.IDENTITY, parts)
		template.free()
		if not parts.is_empty():
			_models.append(parts)

	if _models.is_empty():
		push_error("ForestGenerator: add at least one GLB scene to Tree Models.")
		set_process(false)
		return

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
	chunk.name = "ForestChunk_%d" % index
	add_child(chunk)

	var biome: int = floori(float(index) * 3.0 / float(_chunk_count))

	if biome != 0:
		return chunk

	# Same seed for a given sector: the forest looks identical on each lap.
	var rng := RandomNumberGenerator.new()
	rng.seed = forest_seed + index * 7919
	var angle_per_chunk: float = TAU / float(_chunk_count)
	var transforms_by_model: Array = []
	for i in range(_models.size()):
		transforms_by_model.append([])

	for i in range(trees_per_chunk):
		var angle: float = (float(index) + (floorf(float(i) / 5.0) + 0.5) / ceilf(float(trees_per_chunk) / 5.0)) * angle_per_chunk
		var offsets: Array[float] = [-4.0, -2.0, 2.0, 4.0, 6.0]
		var radius: float = rope_radius + offsets[i % 5]
		var position_on_ring := Vector3(
			radius * cos(angle),
			ground_height,
			-radius * sin(angle)
		)
		var model_index: int = rng.randi_range(0, _models.size() - 1)

		if _models.size() >= 3:
			if i % 5 == 0 or i % 5 == 4:
				model_index = 2
			else:
				model_index = rng.randi_range(0, _models.size() - 2)
				if model_index >= 2:
					model_index += 1
		var tree_scale: float = rng.randf_range(minimum_scale, maximum_scale)
		var tree_basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU))
		tree_basis = tree_basis.scaled(Vector3.ONE * tree_scale)
		transforms_by_model[model_index].append(Transform3D(tree_basis, position_on_ring))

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
