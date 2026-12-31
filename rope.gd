
extends MeshInstance3D

@export_group("Rope Geometry")
@export var rope_radius: float = 1000.0
@export var normal_radius: float = 0.08
@export var weak_radius: float = 0.03
@export var rings: int = 8192
@export var ring_segments: int = 12

@export_group("Weak Sections")
@export var weak_length: float = 10.0
@export var weak_spacing: float = 80.0
@export var transition_length: float = 2.0


func _ready() -> void:
	generate_rope()


func get_rope_thickness(distance: float) -> float:
	var position_in_section = fposmod(distance, weak_spacing)

	if position_in_section < transition_length:
		return lerpf(
			normal_radius,
			weak_radius,
			position_in_section / transition_length
		)

	if position_in_section < weak_length:
		return weak_radius

	if position_in_section < weak_length + transition_length:
		return lerpf(
			weak_radius,
			normal_radius,
			(position_in_section - weak_length) / transition_length
		)

	return normal_radius


func generate_rope() -> void:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()

	for i in range(rings + 1):
		var angle = TAU * float(i) / rings
		var distance = angle * rope_radius
		var thickness = get_rope_thickness(distance)

		if i == rings:
			thickness = get_rope_thickness(0.0)

		var radial = Vector3(cos(angle), 0, -sin(angle))
		var center = radial * rope_radius

		for j in range(ring_segments):
			var tube_angle = TAU * float(j) / ring_segments

			var normal = (
				radial * cos(tube_angle)
				+ Vector3.UP * sin(tube_angle)
			)

			vertices.append(center + normal * thickness)
			normals.append(normal)

	for i in range(rings):
		for j in range(ring_segments):
			var next_j = (j + 1) % ring_segments

			var a = i * ring_segments + j
			var b = i * ring_segments + next_j
			var c = (i + 1) * ring_segments + j
			var d = (i + 1) * ring_segments + next_j

			indices.append_array([a, b, c, b, d, c])

	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var new_mesh = ArrayMesh.new()
	new_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES,
		arrays
	)

	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.55, 0.38, 0.22)
	material.roughness = 0.9
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	new_mesh.surface_set_material(0, material)

	mesh = new_mesh
