
extends CharacterBody3D

@onready var character_model: Node3D = $CharacterModel

@export var body_tilt_amount: float = 25.0
@export var body_tilt_speed: float = 5.0
@export_group("Input Actions")
@export var input_left: String = "move_left"
@export var input_right: String = "move_right"
@export var input_forward: String = "move_up"

@export_group("Movement")
@export var cruise_speed: float = 6.3
@export var max_speed: float = 12.45
@export var acceleration: float = 4.95
@export var deceleration: float = 3.15
@export var rope_radius: float = 1000.0

@export_group("Balance System")
@export var balance_drift: float = 0.08
@export var balance_correction: float = 0.4
@export var high_speed_drift: float = 0.35
@export var weak_balance_multiplier: float = 2.5

@export_group("Progressive Difficulty")
@export var difficulty_distance: float = 100.0
@export var speed_growth: float = 1.10
@export var balance_decay: float = 0.95
@export var max_speed_multiplier: float = 3.0
@export var minimum_balance_limit: float = 0.25

var current_speed: float = 6.3
var orbit_angle: float = 0.0
var balance: float = 0.0
var drift_direction: float = 1.0
var drift_timer: float = 0.0
var has_fallen: bool = false

var total_distance: float = 0.0
var speed_multiplier: float = 1.0
var balance_limit: float = 1.0
var best_record: float = 0.0

const SAVE_PATH = "user://record.save"

@onready var distance_label: Label = $"../HUD/DistanceLabel"
@onready var record_label: Label = $"../HUD/RecordLabel"
@onready var head: Node3D = $Head
@onready var balance_bar: ProgressBar = $"../HUD/BalanceBar"
@onready var rope = $"../MeshInstance3D"
var starting_record: float = 0.0

@onready var game_over = $"../HUD/GameOver"
@onready var final_distance_label = $"../HUD/GameOver/CenterContainer/VBoxContainer/FinalDistanceLabel"
@onready var best_record_label = $"../HUD/GameOver/CenterContainer/VBoxContainer/BestRecordLabel"
@onready var new_record_label = $"../HUD/GameOver/CenterContainer/VBoxContainer/NewRecordLabel"
@onready var restart_button = $"../HUD/GameOver/CenterContainer/VBoxContainer/RestartButton"
@export_group("Test Mode")
@export var test_mode: bool = false

@export var test_speed: float = 50.0
@onready var character_animation: AnimationPlayer = $CharacterModel/AnimationPlayer
var test_distance: float = 0.0


func _ready() -> void:
	var arms_modifier := BalanceArmsModifier.new()
	$CharacterModel/CharacterArmature/Skeleton3D.add_child(arms_modifier)
	current_speed = cruise_speed
	orbit_angle = atan2(-global_position.z, global_position.x)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	starting_record = best_record
	game_over.hide()
	restart_button.pressed.connect(restart_game)
	load_record()
	record_label.text = "BEST: %d m" % int(best_record)
	character_animation.get_animation("Walk").loop_mode = Animation.LOOP_LINEAR
	character_animation.get_animation("Run").loop_mode = Animation.LOOP_LINEAR
	character_animation.play("Walk")
	


func _physics_process(delta: float) -> void:
	if test_mode:
		head.rotation.z = 0.0
		velocity = Vector3.ZERO

		var lap_length: float = TAU * rope_radius
		var step: float = minf(test_speed * delta, lap_length - test_distance)

		test_distance += step
		orbit_angle = fposmod(orbit_angle + step / rope_radius, TAU)

		global_position = Vector3(
			rope_radius * cos(orbit_angle),
			1.0,
			-rope_radius * sin(orbit_angle)
			)

		rotation.y = orbit_angle
		return

	# Gravity
	if has_fallen:
		velocity += get_gravity() * delta
	else:
		velocity.y = 0.0
		global_position.y = 1.0

	# Falling and restart
	if has_fallen:
		move_and_slide()

		if global_position.y < -10.0:
			show_game_over()

		return

	# Progressive difficulty
	var progression = total_distance / difficulty_distance

	speed_multiplier = minf(
		pow(speed_growth, progression),
		max_speed_multiplier
	)

	balance_limit = maxf(
		pow(balance_decay, progression),
		minimum_balance_limit
	)

	var dynamic_cruise_speed = cruise_speed * speed_multiplier
	var dynamic_max_speed = max_speed * speed_multiplier

	# Speed control
	if Input.is_action_pressed(input_forward):
		current_speed = move_toward(
			current_speed,
			dynamic_max_speed,
			acceleration * speed_multiplier * delta
		)
	else:
		current_speed = move_toward(
			current_speed,
			dynamic_cruise_speed,
			deceleration * speed_multiplier * delta
		)

	# Total distance
	total_distance += current_speed * delta
	distance_label.text = "DISTANCE: %d m" % int(total_distance)

	if total_distance > best_record:
		best_record = total_distance
		record_label.text = "BEST: %d m" % int(best_record)
	if not has_fallen:
		if Input.is_action_pressed(input_forward):
			if character_animation.current_animation != "Run":
				character_animation.play("Run", 0.2)
		else:
			if character_animation.current_animation != "Walk":
				character_animation.play("Walk", 0.2)
	# Circular movement
	orbit_angle += current_speed / rope_radius * delta
	orbit_angle = fposmod(orbit_angle, TAU)

	var target_x = rope_radius * cos(orbit_angle)
	var target_z = -rope_radius * sin(orbit_angle)

	velocity.x = (target_x - global_position.x) / delta
	velocity.z = (target_z - global_position.z) / delta

	rotation.y = orbit_angle

	# Balance system
	drift_timer -= delta

	if drift_timer <= 0.0:
		drift_direction = randf_range(-1.0, 1.0)
		drift_timer = randf_range(3.0, 6.0)

	var speed_ratio = clampf(
		(current_speed - dynamic_cruise_speed) /
		maxf(dynamic_max_speed - dynamic_cruise_speed, 0.001),
		0.0,
		1.0
	)

	var effective_drift = lerpf(
		balance_drift,
		high_speed_drift,
		speed_ratio
	)

	# Weak rope sections
	var distance = orbit_angle * rope_radius
	var thickness = rope.get_rope_thickness(distance)

	var weakness = clampf(
		(rope.normal_radius - thickness) /
		(rope.normal_radius - rope.weak_radius),
		0.0,
		1.0
	)

	var difficulty = lerpf(
		1.0,
		weak_balance_multiplier,
		weakness
	)

	balance += drift_direction * effective_drift * difficulty * delta

	# Player correction
	var correction = Input.get_axis(
		input_left,
		input_right
	)

	balance += correction * balance_correction * delta

	# Loss of balance
	if abs(balance) >= balance_limit:
		has_fallen = true
		character_animation.play("Death")
		save_record()
		var fall_direction = transform.basis.x * sign(balance)

		velocity.x = fall_direction.x * 3.0
		velocity.z = fall_direction.z * 3.0

	# Apply movement
	move_and_slide()

	# Update HUD
	balance_bar.value = clampf(
		balance / balance_limit,
		-1.0,
		1.0
	)

	# Camera tilt
	head.rotation.z = lerpf(
		head.rotation.z,
		-balance * 2,
		clampf(delta * 5.0, 0.0, 1.0)
	)
	var target_body_tilt = balance * deg_to_rad(body_tilt_amount)

	character_model.rotation.z = lerpf(
		character_model.rotation.z,
		target_body_tilt,
		clampf(delta * body_tilt_speed, 0.0, 1.0)
		)
	# Restart
	if global_position.y < -10.0:
		show_game_over()

func save_record() -> void:
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)

	if file != null:
		file.store_float(best_record)
		file.close()


func load_record() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		var file = FileAccess.open(SAVE_PATH, FileAccess.READ)

		if file != null:
			best_record = file.get_float()
			file.close()

func show_game_over() -> void:
	save_record()

	final_distance_label.text = "DISTANCE: %d m" % int(total_distance)

	best_record_label.text = "BEST: %d m" % int(best_record)

	new_record_label.visible = int(total_distance) > int(starting_record)

	game_over.show()
	set_physics_process(false)

	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	restart_button.grab_focus()


func restart_game() -> void:
	get_tree().reload_current_scene()

class BalanceArmsModifier extends SkeletonModifier3D:
	var arm_tilt: float = 0.0
	func _process_modification_with_delta(_delta: float) -> void:

		var skeleton := get_skeleton()

		if skeleton == null:
			return

		var controller := skeleton.find_parent("ProtoController")

		if controller != null and controller.get("has_fallen") == true:
			return

		var bones = [
			"Shoulder.L",
			"UpperArm.L",
			"LowerArm.L",
			"Fist.L",
			"Shoulder.R",
			"UpperArm.R",
			"LowerArm.R",
			"Fist.R"
		]

		for bone_name in bones:
			var index := skeleton.find_bone(bone_name)

			if index != -1:
				skeleton.reset_bone_pose(index)

		var left_arm := skeleton.find_bone("UpperArm.L")
		var right_arm := skeleton.find_bone("UpperArm.R")

		if left_arm == -1 or right_arm == -1:
			return

		var up := (
			skeleton.global_basis.inverse() * Vector3.UP
		).normalized()

		var side := (
			skeleton.get_bone_global_pose(left_arm).origin -
			skeleton.get_bone_global_pose(right_arm).origin
		)

		side = (side - up * side.dot(up)).normalized()

		var player_balance: float = float(controller.get("balance"))

		var target_tilt = clampf(
			player_balance, -1.0, 1.0
		) * deg_to_rad(45.0)

		arm_tilt = lerpf(
			arm_tilt,
			target_tilt,
			clampf(_delta * 6.0, 0.0, 1.0)
		)

		var left_direction = (
			side * cos(arm_tilt) +
			up * sin(arm_tilt)
		).normalized()

		var right_direction = -left_direction

		aim_bone(skeleton, "UpperArm.L", "LowerArm.L", left_direction)
		aim_bone(skeleton, "LowerArm.L", "Fist.L", left_direction)

		aim_bone(skeleton, "UpperArm.R", "LowerArm.R", right_direction)
		aim_bone(skeleton, "LowerArm.R", "Fist.R", right_direction)
		var left_hip := skeleton.find_bone("UpperLeg.L")
		var right_hip := skeleton.find_bone("UpperLeg.R")

		if left_hip != -1 and right_hip != -1:
			var center := (
				skeleton.get_bone_global_pose(left_hip).origin +
				skeleton.get_bone_global_pose(right_hip).origin
			) * 0.5

			align_leg(skeleton, "L", center, side)
			align_leg(skeleton, "R", center, side)

	func aim_bone(
		skeleton: Skeleton3D,
		bone_name: String,
		child_name: String,
		direction: Vector3
	) -> void:

		var bone := skeleton.find_bone(bone_name)
		var child := skeleton.find_bone(child_name)

		if bone == -1 or child == -1:
			return

		var pose := skeleton.get_bone_global_pose(bone)
		var child_pose := skeleton.get_bone_global_pose(child)

		var current_direction := (
			child_pose.origin - pose.origin
		).normalized()

		if current_direction.is_zero_approx():
			return

		var adjustment := Quaternion(
			current_direction,
			direction.normalized()
		)

		pose.basis = Basis(adjustment) * pose.basis

		skeleton.set_bone_global_pose(bone, pose)
		
	func align_leg(
		skeleton: Skeleton3D,
		suffix: String,
		center: Vector3,
		side: Vector3
	) -> void:

		var upper := skeleton.find_bone("UpperLeg." + suffix)
		var lower := skeleton.find_bone("LowerLeg." + suffix)
		var foot := skeleton.find_bone("Foot." + suffix)

		if upper == -1 or lower == -1 or foot == -1:
			return

		var upper_pose := skeleton.get_bone_global_pose(upper)
		var lower_pose := skeleton.get_bone_global_pose(lower)
		var foot_pose := skeleton.get_bone_global_pose(foot)

		var hip := upper_pose.origin
		var knee := lower_pose.origin
		var ankle := foot_pose.origin

		var thigh_length := hip.distance_to(knee)
		var shin_length := knee.distance_to(ankle)

		if thigh_length < 0.001 or shin_length < 0.001:
			return

		# Move foot toward the center line
		var lateral_offset := (ankle - center).dot(side)

		var target := ankle - side * lateral_offset

		# Calculate knee position
		var direction := (target - hip).normalized()

		if direction.is_zero_approx():
			return

		var reach := clampf(
			hip.distance_to(target),
			absf(thigh_length - shin_length) + 0.0001,
			thigh_length + shin_length - 0.0001
		)

		target = hip + direction * reach

		var along := (
			thigh_length * thigh_length -
			shin_length * shin_length +
			reach * reach
		) / (2.0 * reach)

		var height := sqrt(maxf(
			thigh_length * thigh_length - along * along,
			0.0
		))

		var bend := knee - hip
		bend -= direction * bend.dot(direction)

		if bend.is_zero_approx():
			var pole := skeleton.find_bone("PoleTarget." + suffix)

			if pole != -1:
				bend = skeleton.get_bone_global_pose(pole).origin - hip
				bend -= direction * bend.dot(direction)

		if bend.is_zero_approx():
			return

		bend = bend.normalized()

		var new_knee := hip + direction * along + bend * height

		# Correct thigh rotation
		var upper_adjustment := Quaternion(
			(knee - hip).normalized(),
			(new_knee - hip).normalized()
		)

		upper_pose.basis = Basis(upper_adjustment) * upper_pose.basis

		skeleton.set_bone_global_pose(upper, upper_pose)

		# Correct shin rotation
		var lower_adjustment := Quaternion(
			(ankle - knee).normalized(),
			(target - new_knee).normalized()
		)

		lower_pose.origin = new_knee
		lower_pose.basis = Basis(lower_adjustment) * lower_pose.basis

		skeleton.set_bone_global_pose(lower, lower_pose)

		# Correct foot position
		foot_pose.origin = target
		skeleton.set_bone_global_pose(foot, foot_pose)
