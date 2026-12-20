@tool
extends Node3D

# ============================================================
#  Infinite Voxel Game — Optimized for PC (.exe) & Mobile (.apk)
#  Fast Local-Array Meshing | Shared Material/Particle Cache
#  Upgraded Mobile Touch UI | Daytime-Safe Zombies (Burn in Sun)
#  Villages | Articulated Mobs | Settings | Server-relayed LAN Multiplayer
# ============================================================

@export_group("Project Extraction")
## Check once in the Editor to permanently save assets into res://game_assets/
@export var extract_to_project: bool = false:
	set(value):
		if value and Engine.is_editor_hint():
			_extract_assets_to_project()
		extract_to_project = false

@export_group("Gameplay Defaults")
@export var force_touch_controls: bool = false
@export var world_seed: int = 0 # 0 = random each run

const CHUNK_SIZE := 16
const CHUNK_Y := 32
const WATER_Y := 6.3
const ASSETS_DIR := "res://game_assets"
const ATLAS_PATH := "res://game_assets/atlas.png"
const MAT_PATH := "res://game_assets/voxel_material.tres"
const ENV_PATH := "res://game_assets/world_env.tres"

const GRAVITY := 24.0
const JUMP_VELOCITY := 8.8
const MOVE_SPEED := 6.5
const SPRINT_SPEED := 10.5
const FLY_SPEED := 14.0
const REACH := 6.5
const DEFAULT_PORT := 25565

enum Block {
	AIR = 0, GRASS = 1, DIRT = 2, STONE = 3, WOOD = 4,
	LEAVES = 5, SAND = 6, PLANKS = 7, COBBLESTONE = 8, BRICK = 9,
	GLOWSTONE = 10,
}

enum Tile {
	GRASS_TOP = 0, GRASS_SIDE = 1, DIRT = 2, STONE = 3, WOOD_SIDE = 4,
	WOOD_TOP = 5, LEAVES = 6, SAND = 7, PLANKS = 8, COBBLESTONE = 9,
	BRICK = 10, GLOWSTONE = 11, COUNT = 12,
}

enum GameMode { SURVIVAL = 0, CREATIVE = 1 }

const HOTBAR_BLOCKS: Array[int] = [
	Block.GRASS, Block.DIRT, Block.STONE, Block.WOOD, Block.LEAVES,
	Block.SAND, Block.PLANKS, Block.COBBLESTONE, Block.BRICK, Block.GLOWSTONE,
]

const BLOCK_NAMES := {
	Block.GRASS: "Grass", Block.DIRT: "Dirt", Block.STONE: "Stone",
	Block.WOOD: "Wood", Block.LEAVES: "Leaves", Block.SAND: "Sand",
	Block.PLANKS: "Planks", Block.COBBLESTONE: "Cobblestone",
	Block.BRICK: "Brick", Block.GLOWSTONE: "Glowstone",
}

const SWATCH_COLORS := {
	Block.GRASS: Color(0.30, 0.68, 0.22), Block.DIRT: Color(0.50, 0.32, 0.18),
	Block.STONE: Color(0.52, 0.52, 0.55), Block.WOOD: Color(0.42, 0.28, 0.14),
	Block.LEAVES: Color(0.18, 0.50, 0.17), Block.SAND: Color(0.88, 0.81, 0.55),
	Block.PLANKS: Color(0.72, 0.54, 0.30), Block.COBBLESTONE: Color(0.43, 0.43, 0.46),
	Block.BRICK: Color(0.68, 0.26, 0.22), Block.GLOWSTONE: Color(0.98, 0.82, 0.32),
}

# CW winding (Godot 4 outward normals)
const FACES := [
	{"dir": Vector3i(0, 1, 0), "v0": Vector3(0, 1, 0), "v1": Vector3(1, 1, 0), "v2": Vector3(1, 1, 1), "v3": Vector3(0, 1, 1)},
	{"dir": Vector3i(0, -1, 0), "v0": Vector3(0, 0, 1), "v1": Vector3(1, 0, 1), "v2": Vector3(1, 0, 0), "v3": Vector3(0, 0, 0)},
	{"dir": Vector3i(1, 0, 0), "v0": Vector3(1, 1, 1), "v1": Vector3(1, 1, 0), "v2": Vector3(1, 0, 0), "v3": Vector3(1, 0, 1)},
	{"dir": Vector3i(-1, 0, 0), "v0": Vector3(0, 1, 0), "v1": Vector3(0, 1, 1), "v2": Vector3(0, 0, 1), "v3": Vector3(0, 0, 0)},
	{"dir": Vector3i(0, 0, 1), "v0": Vector3(0, 1, 1), "v1": Vector3(1, 1, 1), "v2": Vector3(1, 0, 1), "v3": Vector3(0, 0, 1)},
	{"dir": Vector3i(0, 0, -1), "v0": Vector3(1, 1, 0), "v1": Vector3(0, 1, 0), "v2": Vector3(0, 0, 0), "v3": Vector3(1, 0, 0)},
]

# Settings & runtime tuning
# Conservative defaults: the original 7x7 radius created 49 large meshes
# and collision shapes, causing severe frame spikes on modest PCs.
var render_distance: int = 2
var chunks_per_frame: int = 1
var max_mobs: int = 8
var mouse_sens: float = 0.0025
var fov_setting: float = 75.0
var day_speed: float = 0.015
var game_mode: int = GameMode.SURVIVAL
var is_mobile: bool = false

# Shared resource caches (huge speedup on mobile)
var mat_cache: Dictionary = {} # Color -> StandardMaterial3D
var particle_mesh: BoxMesh

# World state (infinite!)
var noise: FastNoiseLite
var active_seed: int = 1337
var chunk_data: Dictionary = {}
# Retain only edits for unloaded chunks; discard generated voxel arrays to bound memory.
var chunk_overrides: Dictionary = {}
var chunk_meshes: Dictionary = {}
var chunk_shapes: Dictionary = {}
var chunk_bodies: Dictionary = {}
var chunk_queue: Array[Vector2i] = []
var loaded_center := Vector2i(999999, 999999)
var village_chunks: Dictionary = {}

# Environment & Nodes
var world_env: WorldEnvironment
var sun_light: DirectionalLight3D
var water_plane: MeshInstance3D
var voxel_material: StandardMaterial3D
var player: CharacterBody3D
var head: Node3D
var camera: Camera3D
var raycast: RayCast3D
var highlight_box: MeshInstance3D
var held_pivot: Node3D
var held_block_mesh: MeshInstance3D
var held_mat: StandardMaterial3D
var time_of_day: float = 0.25 # 0.25 = bright morning/day

# Player & cached raycast state
var pitch: float = 0.0
var is_captured: bool = false
var menu_open: bool = false
var is_flying: bool = false
var last_space_time: float = -10.0
var last_floor_y: float = 16.0
var health: int = 20
var max_health: int = 20
var hurt_cooldown: float = 0.0
var selected_slot: int = 0
var inventory: Dictionary = {}
var bob_time: float = 0.0
var swing_time: float = 0.0
var cached_target: Dictionary = {}

# Mobs, Particles & Multiplayer
var mobs: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var mob_spawn_timer: float = 1.5
var sun_burn_timer: float = 1.0
var remote_players: Dictionary = {}
var remote_player_targets: Dictionary = {}
var sync_timer: float = 0.0
const PLAYER_SYNC_INTERVAL := 0.0667 # 15 Hz; server relays client states once.

# Mobile Touch State
var touch_move := Vector2.ZERO
var touch_jump: bool = false
var touch_sprint: bool = false
var touch_down: bool = false
var look_touch_id: int = -1

# UI references
var canvas: CanvasLayer
var slot_borders: Array[Panel] = []
var slot_counts: Array[Label] = []
var block_label: Label
var health_label: Label
var mode_label: Label
var time_label: Label
var coords_label: Label
var net_status_label: Label
var settings_panel: PanelContainer
var touch_root: Control
var btn_fly_down: Button
var ip_input: LineEdit
var port_input: LineEdit


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	is_mobile = force_touch_controls or OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")
	if is_mobile:
		render_distance = 1
		chunks_per_frame = 1
		max_mobs = 4

	active_seed = world_seed if world_seed != 0 else randi()
	particle_mesh = BoxMesh.new()
	particle_mesh.size = Vector3(0.14, 0.14, 0.14)

	_init_noise()
	_init_inventory()
	_setup_environment()
	_load_or_build_material()
	_setup_water_plane()
	_setup_highlight_box()
	_setup_player()
	_setup_multiplayer_signals()
	_setup_hud()
	_update_chunk_streaming(true)
	_respawn_player()
	_capture_mouse(not is_mobile)


# ---------------- Editor Permanent Extraction ----------------

func _extract_assets_to_project() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ASSETS_DIR))
	var img: Image = _generate_atlas_image()
	img.save_png(ProjectSettings.globalize_path(ATLAS_PATH))
	ResourceSaver.save(_make_material_from_image(img), MAT_PATH)
	ResourceSaver.save(_create_default_environment(), ENV_PATH)

	var scene_root: Node = get_tree().edited_scene_root
	if not has_node("WorldEnvironment"):
		var we := WorldEnvironment.new()
		we.name = "WorldEnvironment"
		we.environment = _create_default_environment()
		add_child(we)
		if scene_root:
			we.owner = scene_root
	if not has_node("SunLight"):
		var sl := DirectionalLight3D.new()
		sl.name = "SunLight"
		sl.rotation_degrees = Vector3(-52, 38, 0)
		sl.light_energy = 1.15
		sl.shadow_enabled = true
		add_child(sl)
		if scene_root:
			sl.owner = scene_root
	print("[VoxelGame] Extracted permanently to ", ASSETS_DIR)


# ---------------- Initialization & Caching ----------------

func _get_cached_mat(color: Color) -> StandardMaterial3D:
	if mat_cache.has(color):
		return mat_cache[color] as StandardMaterial3D
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.88
	mat_cache[color] = mat
	return mat


func _init_noise() -> void:
	noise = FastNoiseLite.new()
	noise.seed = active_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.028
	noise.fractal_octaves = 3


func _init_inventory() -> void:
	for b in HOTBAR_BLOCKS:
		inventory[b] = 24


func _create_default_environment() -> Environment:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.54, 0.92)
	sky_mat.sky_horizon_color = Color(0.76, 0.87, 0.99)
	sky_mat.ground_horizon_color = Color(0.76, 0.87, 0.99)
	sky_mat.ground_bottom_color = Color(0.45, 0.55, 0.65)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.58
	env.fog_enabled = true
	env.fog_light_color = Color(0.76, 0.87, 0.99)
	env.fog_density = 0.0085
	return env


func _setup_environment() -> void:
	if has_node("WorldEnvironment"):
		world_env = get_node("WorldEnvironment") as WorldEnvironment
	else:
		world_env = WorldEnvironment.new()
		world_env.name = "WorldEnvironment"
		world_env.environment = (load(ENV_PATH) as Environment) if ResourceLoader.exists(ENV_PATH) else _create_default_environment()
		add_child(world_env)

	if has_node("SunLight"):
		sun_light = get_node("SunLight") as DirectionalLight3D
	else:
		sun_light = DirectionalLight3D.new()
		sun_light.name = "SunLight"
		sun_light.rotation_degrees = Vector3(-52, 38, 0)
		sun_light.light_energy = 1.15
		add_child(sun_light)
	# Realtime shadows on large voxel meshes are expensive and add little here.
	sun_light.shadow_enabled = false


func _setup_water_plane() -> void:
	water_plane = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(180.0 if is_mobile else 220.0, 180.0 if is_mobile else 220.0)
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.16, 0.48, 0.82, 0.55)
	wmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wmat.roughness = 0.16
	pm.material = wmat
	water_plane.mesh = pm
	water_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water_plane.position = Vector3(0.0, WATER_Y, 0.0)
	add_child(water_plane)


func _load_or_build_material() -> void:
	if ResourceLoader.exists(MAT_PATH):
		var loaded: StandardMaterial3D = load(MAT_PATH) as StandardMaterial3D
		if loaded != null and loaded.albedo_texture != null:
			voxel_material = loaded
			return
	voxel_material = _make_material_from_image(_generate_atlas_image())


func _make_material_from_image(img: Image) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.texture_repeat = false
	mat.roughness = 0.90
	return mat


func _generate_atlas_image() -> Image:
	const TS := 16
	var img := Image.create(TS * Tile.COUNT, TS, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001

	for t in range(Tile.COUNT):
		var ox: int = t * TS
		for y in range(TS):
			for x in range(TS):
				var n: float = rng.randf_range(-0.06, 0.06)
				var c := Color.MAGENTA
				var r: float = rng.randf()
				match t:
					Tile.GRASS_TOP:
						c = Color(0.29, 0.67, 0.21)
						if (x + y * 3) % 7 == 0: c = Color(0.36, 0.75, 0.25)
						elif r < 0.22: c = Color(0.22, 0.56, 0.16)
					Tile.GRASS_SIDE:
						var fringe: int = 3 + ((x * 5 + 2) % 3)
						if y < fringe: c = Color(0.34, 0.72, 0.24) if y == 0 else Color(0.26, 0.62, 0.19)
						elif y == fringe: c = Color(0.34, 0.22, 0.13)
						else:
							c = Color(0.51, 0.33, 0.19)
							if r < 0.14: c = Color(0.40, 0.25, 0.14)
							elif r > 0.91: c = Color(0.60, 0.44, 0.29)
					Tile.DIRT:
						c = Color(0.51, 0.33, 0.19)
						if r < 0.16: c = Color(0.40, 0.25, 0.14)
						elif r > 0.90: c = Color(0.58, 0.55, 0.50)
					Tile.STONE:
						c = Color(0.52, 0.52, 0.54)
						if ((y + ((x * 3) % 5)) % 4 == 0) and r < 0.5: c = Color(0.43, 0.43, 0.46)
						elif r > 0.85: c = Color(0.60, 0.60, 0.63)
					Tile.WOOD_SIDE:
						var ridge: int = (x + (y / 5)) % 4
						c = Color(0.27, 0.17, 0.09) if ridge == 0 else (Color(0.46, 0.31, 0.16) if ridge == 2 else Color(0.37, 0.24, 0.12))
					Tile.WOOD_TOP:
						var d: float = maxf(absf(float(x) - 7.5), absf(float(y) - 7.5))
						c = Color(0.31, 0.20, 0.10) if d > 6.5 else (Color(0.71, 0.55, 0.34) if int(d) % 2 == 0 else Color(0.56, 0.41, 0.23))
					Tile.LEAVES:
						c = Color(0.11, 0.34, 0.10) if r < 0.26 else (Color(0.28, 0.62, 0.22) if r < 0.45 else (Color(0.36, 0.72, 0.26) if r > 0.90 else Color(0.18, 0.49, 0.16)))
					Tile.SAND:
						c = Color(0.88, 0.81, 0.55)
						if (y + (x / 3)) % 4 == 0: c = Color(0.82, 0.74, 0.48)
						elif r > 0.92: c = Color(0.95, 0.90, 0.68)
					Tile.PLANKS:
						var seam: bool = (y % 4 == 0) or (x == 0 and y < 8) or (x == 8 and y >= 8)
						var nail: bool = (y % 4 == 1) and (x == 2 or x == 14)
						c = Color(0.42, 0.29, 0.14) if seam else (Color(0.32, 0.24, 0.16) if nail else (Color(0.62, 0.46, 0.25) if y % 4 == 3 else Color(0.74, 0.56, 0.33)))
					Tile.COBBLESTONE:
						var mort: bool = (y % 4 == 0) or (((x + (y / 4) * 3) % 6) == 0)
						c = Color(0.24, 0.24, 0.27) if mort else (Color(0.62, 0.62, 0.65) if y % 4 == 1 else (Color(0.44, 0.44, 0.47) if ((x / 6) + (y / 4)) % 2 == 0 else Color(0.52, 0.52, 0.55)))
					Tile.BRICK:
						var b_mort: bool = (y % 4 == 0) or (((x + (y / 4) * 4) % 8) == 0)
						c = Color(0.80, 0.76, 0.70) if b_mort else (Color(0.78, 0.34, 0.28) if y % 4 == 1 else Color(0.64, 0.23, 0.19))
					Tile.GLOWSTONE:
						var frame: bool = (x == 0 or x == 15 or y == 0 or y == 15)
						var cross: bool = (x == 7 or x == 8 or y == 7 or y == 8)
						c = Color(0.42, 0.30, 0.14) if frame else (Color(0.82, 0.58, 0.22) if cross else (Color(1.00, 0.94, 0.62) if r > 0.45 else Color(0.96, 0.78, 0.30)))
				img.set_pixel(ox + x, y, Color(clampf(c.r + n, 0.0, 1.0), clampf(c.g + n, 0.0, 1.0), clampf(c.b + n, 0.0, 1.0), 1.0))
	return img


# ---------------- Fast Infinite Chunk Data & Villages ----------------

func _world_to_chunk(wx: int, wz: int) -> Vector2i:
	return Vector2i(floori(float(wx) / float(CHUNK_SIZE)), floori(float(wz) / float(CHUNK_SIZE)))


func _local_idx(lx: int, y: int, lz: int) -> int:
	return lx + lz * CHUNK_SIZE + y * CHUNK_SIZE * CHUNK_SIZE


func _get_terrain_height(wx: int, wz: int) -> int:
	return int(clampf(11.0 + noise.get_noise_2d(float(wx), float(wz)) * 9.0, 3.0, float(CHUNK_Y - 12)))


func _chunk_hash(cx: int, cz: int) -> int:
	return absi(int(cx * 73856093) ^ int(cz * 19349663) ^ int(active_seed * 83492791))


func _ensure_chunk_data(key: Vector2i) -> PackedByteArray:
	if chunk_data.has(key):
		return chunk_data[key] as PackedByteArray

	var data := PackedByteArray()
	data.resize(CHUNK_SIZE * CHUNK_SIZE * CHUNK_Y)
	data.fill(Block.AIR)

	var base_x: int = key.x * CHUNK_SIZE
	var base_z: int = key.y * CHUNK_SIZE
	var rng := RandomNumberGenerator.new()
	rng.seed = _chunk_hash(key.x, key.y)

	var min_h: int = 999
	var max_h: int = -999
	var heights := PackedInt32Array()
	heights.resize(CHUNK_SIZE * CHUNK_SIZE)

	for lz in range(CHUNK_SIZE):
		var wz: int = base_z + lz
		for lx in range(CHUNK_SIZE):
			var wx: int = base_x + lx
			var h: int = _get_terrain_height(wx, wz)
			heights[lx + lz * CHUNK_SIZE] = h
			min_h = mini(min_h, h)
			max_h = maxi(max_h, h)
			var top_b: int = Block.SAND if h <= 6 else Block.GRASS
			var mid_b: int = Block.SAND if h <= 6 else Block.DIRT
			for y in range(h + 1):
				data[_local_idx(lx, y, lz)] = top_b if y == h else (mid_b if y >= h - 3 else Block.STONE)

	var is_village: bool = (max_h - min_h <= 4) and min_h > 6 and rng.randf() < 0.16 and (absi(key.x) + absi(key.y) >= 1)
	if is_village:
		village_chunks[key] = true
		var floor_y: int = heights[8 + 8 * CHUNK_SIZE]
		_stamp_village_house(data, 4, floor_y, 4)
		for px in range(6, 10):
			for pz in range(10, 15):
				data[_local_idx(px, heights[px + pz * CHUNK_SIZE], pz)] = Block.COBBLESTONE
		var lamp_y: int = heights[11 + 11 * CHUNK_SIZE]
		for ly in range(1, 4):
			if lamp_y + ly < CHUNK_Y:
				data[_local_idx(11, lamp_y + ly, 11)] = Block.WOOD
		if lamp_y + 4 < CHUNK_Y:
			data[_local_idx(11, lamp_y + 4, 11)] = Block.GLOWSTONE
	else:
		for lz in range(2, CHUNK_SIZE - 2):
			for lx in range(2, CHUNK_SIZE - 2):
				var h: int = heights[lx + lz * CHUNK_SIZE]
				if h > 7 and rng.randf() < 0.022:
					var trunk_h: int = rng.randi_range(4, 5)
					for ty in range(1, trunk_h + 1):
						if h + ty < CHUNK_Y:
							data[_local_idx(lx, h + ty, lz)] = Block.WOOD
					var top_y: int = h + trunk_h
					for ly in range(-1, 2):
						var rad: int = 2 if ly <= 0 else 1
						for dz in range(-rad, rad + 1):
							for dx in range(-rad, rad + 1):
								if dx == 0 and dz == 0 and ly <= 0: continue
								if absi(dx) == 2 and absi(dz) == 2 and ly == 0: continue
								var tx: int = lx + dx; var ty: int = top_y + ly; var tz: int = lz + dz
								if tx >= 0 and tx < CHUNK_SIZE and tz >= 0 and tz < CHUNK_SIZE and ty >= 0 and ty < CHUNK_Y:
									if data[_local_idx(tx, ty, tz)] == Block.AIR:
										data[_local_idx(tx, ty, tz)] = Block.LEAVES

	# Restore edited blocks when a chunk is streamed back in.
	if chunk_overrides.has(key):
		var changes: Dictionary = chunk_overrides[key]
		for local_index in changes.keys():
			data[int(local_index)] = int(changes[local_index])
	chunk_data[key] = data
	return data


func _stamp_village_house(data: PackedByteArray, ox: int, fy: int, oz: int) -> void:
	for dz in range(6):
		for dx in range(7):
			var lx: int = ox + dx; var lz: int = oz + dz
			for y in range(maxi(1, fy - 4), fy + 1):
				data[_local_idx(lx, y, lz)] = Block.COBBLESTONE
			for y in range(fy + 1, mini(CHUNK_Y, fy + 6)):
				data[_local_idx(lx, y, lz)] = Block.AIR
			var on_edge: bool = (dx == 0 or dx == 6 or dz == 0 or dz == 5)
			var is_corner: bool = (dx == 0 or dx == 6) and (dz == 0 or dz == 5)
			var is_door: bool = (dz == 5 and dx == 3)
			if on_edge:
				for y in range(fy + 1, fy + 4):
					if is_door and y <= fy + 2: continue
					data[_local_idx(lx, y, lz)] = Block.WOOD if is_corner else Block.PLANKS
			if (dx == 0 or dx == 6) and (dz == 2 or dz == 3):
				data[_local_idx(lx, fy + 2, lz)] = Block.AIR
			if fy + 4 < CHUNK_Y:
				data[_local_idx(lx, fy + 4, lz)] = Block.BRICK if on_edge else Block.PLANKS
			if dx >= 1 and dx <= 5 and dz >= 1 and dz <= 4 and fy + 5 < CHUNK_Y:
				data[_local_idx(lx, fy + 5, lz)] = Block.BRICK
	if fy + 3 < CHUNK_Y:
		data[_local_idx(ox + 3, fy + 3, oz + 2)] = Block.GLOWSTONE

func _get_block(wx: int, y: int, wz: int) -> int:
	if y < 0 or y >= CHUNK_Y:
		return Block.AIR
	var key: Vector2i = _world_to_chunk(wx, wz)
	if not chunk_data.has(key):
		return Block.AIR
	var data: PackedByteArray = chunk_data[key]
	return data[_local_idx(posmod(wx, CHUNK_SIZE), y, posmod(wz, CHUNK_SIZE))]


func _get_surface_y(wx: int, wz: int) -> int:
	for y in range(CHUNK_Y - 1, -1, -1):
		if _get_block(wx, y, wz) != Block.AIR:
			return y
	return _get_terrain_height(wx, wz)


func _set_block_local(wx: int, y: int, wz: int, block_id: int) -> void:
	if y < 0 or y >= CHUNK_Y:
		return
	var key: Vector2i = _world_to_chunk(wx, wz)
	var data: PackedByteArray = _ensure_chunk_data(key)
	var lx: int = posmod(wx, CHUNK_SIZE)
	var lz: int = posmod(wz, CHUNK_SIZE)
	var block_index: int = _local_idx(lx, y, lz)
	data[block_index] = block_id
	chunk_data[key] = data
	var changes: Dictionary = chunk_overrides.get(key, {})
	changes[block_index] = block_id
	chunk_overrides[key] = changes

	_rebuild_chunk_mesh(key)
	if lx == 0: _rebuild_chunk_if_loaded(key + Vector2i(-1, 0))
	elif lx == CHUNK_SIZE - 1: _rebuild_chunk_if_loaded(key + Vector2i(1, 0))
	if lz == 0: _rebuild_chunk_if_loaded(key + Vector2i(0, -1))
	elif lz == CHUNK_SIZE - 1: _rebuild_chunk_if_loaded(key + Vector2i(0, 1))


func _rebuild_chunk_if_loaded(key: Vector2i) -> void:
	if chunk_meshes.has(key):
		_rebuild_chunk_mesh(key)


# ---------------- Chunk Streaming & Fast Local-Lookup Mesher ----------------

func _update_chunk_streaming(build_center_now: bool = false) -> void:
	var pc: Vector2i = _world_to_chunk(floori(player.global_position.x), floori(player.global_position.z))
	if pc == loaded_center and not build_center_now:
		return
	loaded_center = pc

	var to_remove: Array[Vector2i] = []
	for key in chunk_meshes.keys():
		var k: Vector2i = key
		if absi(k.x - pc.x) > render_distance + 1 or absi(k.y - pc.y) > render_distance + 1:
			to_remove.append(k)
	for key in to_remove:
		(chunk_meshes[key] as Node).queue_free()
		(chunk_bodies[key] as Node).queue_free()
		chunk_meshes.erase(key)
		chunk_shapes.erase(key)
		chunk_bodies.erase(key)
		chunk_data.erase(key)

	# Drop stale chunk builds after a fast move; don't spend time building chunks
	# left behind by an old position.
	var nearby_queue: Array[Vector2i] = []
	for queued_key in chunk_queue:
		if absi(queued_key.x - pc.x) <= render_distance and absi(queued_key.y - pc.y) <= render_distance:
			nearby_queue.append(queued_key)
	chunk_queue = nearby_queue

	var needed: Array[Vector2i] = []
	for dz in range(-render_distance, render_distance + 1):
		for dx in range(-render_distance, render_distance + 1):
			var key := Vector2i(pc.x + dx, pc.y + dz)
			if not chunk_meshes.has(key) and not chunk_queue.has(key):
				needed.append(key)

	needed.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return Vector2(a).distance_squared_to(Vector2(pc)) < Vector2(b).distance_squared_to(Vector2(pc))
	)
	for k in needed:
		chunk_queue.append(k)

	if build_center_now and not chunk_queue.is_empty():
		# Build only the spawn chunk synchronously; stream the rest over frames.
		_create_and_build_chunk(chunk_queue.pop_front())


func _create_and_build_chunk(key: Vector2i) -> void:
	if chunk_meshes.has(key):
		return
	_ensure_chunk_data(key)

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.material_override = voxel_material
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_inst)

	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	body.add_child(shape)
	add_child(body)

	chunk_meshes[key] = mesh_inst
	chunk_bodies[key] = body
	chunk_shapes[key] = shape
	_rebuild_chunk_mesh(key)

	if village_chunks.has(key) and mobs.size() < max_mobs:
		var vx: float = float(key.x * CHUNK_SIZE + 8) + 0.5
		var vz: float = float(key.y * CHUNK_SIZE + 12) + 0.5
		_spawn_mob("villager", Vector3(vx, float(_get_surface_y(int(vx), int(vz)) + 1), vz))


func _get_tile_for_face(block_id: int, dy: int) -> int:
	match block_id:
		Block.GRASS: return Tile.GRASS_TOP if dy == 1 else (Tile.DIRT if dy == -1 else Tile.GRASS_SIDE)
		Block.DIRT: return Tile.DIRT
		Block.STONE: return Tile.STONE
		Block.WOOD: return Tile.WOOD_TOP if dy != 0 else Tile.WOOD_SIDE
		Block.LEAVES: return Tile.LEAVES
		Block.SAND: return Tile.SAND
		Block.PLANKS: return Tile.PLANKS
		Block.COBBLESTONE: return Tile.COBBLESTONE
		Block.BRICK: return Tile.BRICK
		Block.GLOWSTONE: return Tile.GLOWSTONE
	return Tile.STONE


# Fast mesher: checks interior neighbors directly from local PackedByteArray!
func _rebuild_chunk_mesh(key: Vector2i) -> void:
	if not chunk_data.has(key) or not chunk_meshes.has(key):
		return
	var data: PackedByteArray = chunk_data[key]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()

	var start_x: int = key.x * CHUNK_SIZE
	var start_z: int = key.y * CHUNK_SIZE
	var tile_w: float = 1.0 / float(Tile.COUNT)
	var eps: float = 0.001
	var stride_y: int = CHUNK_SIZE * CHUNK_SIZE

	for y in range(CHUNK_Y):
		var y_off: int = y * stride_y
		for lz in range(CHUNK_SIZE):
			var wz: int = start_z + lz
			var z_off: int = lz * CHUNK_SIZE + y_off
			for lx in range(CHUNK_SIZE):
				var b: int = data[lx + z_off]
				if b == Block.AIR:
					continue
				var wx: int = start_x + lx
				var base := Vector3(float(wx), float(y), float(wz))
				for f in FACES:
					var d: Vector3i = f["dir"]
					var nx: int = lx + d.x
					var ny: int = y + d.y
					var nz: int = lz + d.z
					var solid: bool = false
					if ny >= 0 and ny < CHUNK_Y:
						if nx >= 0 and nx < CHUNK_SIZE and nz >= 0 and nz < CHUNK_SIZE:
							solid = data[nx + nz * CHUNK_SIZE + ny * stride_y] != Block.AIR
						else:
							solid = _get_block(wx + d.x, ny, wz + d.z) != Block.AIR
					if solid:
						continue
					var tile: int = _get_tile_for_face(b, d.y)
					var u0: float = float(tile) * tile_w + eps
					var u1: float = float(tile + 1) * tile_w - eps
					var n := Vector3(float(d.x), float(d.y), float(d.z))

					var v0: Vector3 = base + (f["v0"] as Vector3)
					var v1: Vector3 = base + (f["v1"] as Vector3)
					var v2: Vector3 = base + (f["v2"] as Vector3)
					var v3: Vector3 = base + (f["v3"] as Vector3)

					verts.push_back(v0); verts.push_back(v1); verts.push_back(v2)
					verts.push_back(v0); verts.push_back(v2); verts.push_back(v3)
					normals.push_back(n); normals.push_back(n); normals.push_back(n)
					normals.push_back(n); normals.push_back(n); normals.push_back(n)
					uvs.push_back(Vector2(u0, 0.0)); uvs.push_back(Vector2(u1, 0.0)); uvs.push_back(Vector2(u1, 1.0))
					uvs.push_back(Vector2(u0, 0.0)); uvs.push_back(Vector2(u1, 1.0)); uvs.push_back(Vector2(u0, 1.0))

	var mesh_inst: MeshInstance3D = chunk_meshes[key]
	var col_shape: CollisionShape3D = chunk_shapes[key]
	if verts.size() > 0:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh_inst.mesh = mesh
		var concave := ConcavePolygonShape3D.new()
		concave.set_faces(verts)
		col_shape.shape = concave
	else:
		mesh_inst.mesh = null
		col_shape.shape = null


# ---------------- Shared-Material Mobs (Daytime-Safe Zombies!) ----------------

func _make_box_part(size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = _get_cached_mat(color)
	mi.mesh = bm
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if is_mobile else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi


func _make_limb_pivot(pivot_pos: Vector3, size: Vector3, mesh_offset: Vector3, color: Color) -> Node3D:
	var p := Node3D.new()
	p.position = pivot_pos
	p.add_child(_make_box_part(size, mesh_offset, color))
	return p


func _build_humanoid_avatar(shirt_col: Color, pants_col: Color, skin_col: Color, hair_col: Color) -> Dictionary:
	var root := Node3D.new()
	var leg_l: Node3D = _make_limb_pivot(Vector3(-0.14, 0.72, 0.0), Vector3(0.24, 0.72, 0.24), Vector3(0, -0.36, 0), pants_col)
	var leg_r: Node3D = _make_limb_pivot(Vector3(0.14, 0.72, 0.0), Vector3(0.24, 0.72, 0.24), Vector3(0, -0.36, 0), pants_col)
	root.add_child(leg_l); root.add_child(leg_r)
	root.add_child(_make_box_part(Vector3(0.52, 0.68, 0.26), Vector3(0, 1.06, 0), shirt_col))
	var arm_l: Node3D = _make_limb_pivot(Vector3(-0.37, 1.32, 0.0), Vector3(0.20, 0.64, 0.20), Vector3(0, -0.26, 0), shirt_col)
	var arm_r: Node3D = _make_limb_pivot(Vector3(0.37, 1.32, 0.0), Vector3(0.20, 0.64, 0.20), Vector3(0, -0.26, 0), shirt_col)
	root.add_child(arm_l); root.add_child(arm_r)
	root.add_child(_make_box_part(Vector3(0.46, 0.46, 0.46), Vector3(0, 1.63, 0), skin_col))
	root.add_child(_make_box_part(Vector3(0.48, 0.14, 0.48), Vector3(0, 1.82, 0), hair_col))
	root.add_child(_make_box_part(Vector3(0.08, 0.07, 0.04), Vector3(-0.10, 1.64, -0.23), Color(0.1, 0.1, 0.12)))
	root.add_child(_make_box_part(Vector3(0.08, 0.07, 0.04), Vector3(0.10, 1.64, -0.23), Color(0.1, 0.1, 0.12)))
	return {"root": root, "limbs": [leg_l, leg_r, arm_l, arm_r]}


func _spawn_mob(mob_type: String, pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	var limbs: Array[Node3D] = []
	var speed: float = 1.8
	var hp: int = 3

	match mob_type:
		"sheep":
			var wool := Color(0.96, 0.96, 0.93)
			var face := Color(0.22, 0.20, 0.18)
			root.add_child(_make_box_part(Vector3(0.76, 0.56, 1.02), Vector3(0, 0.66, 0), wool))
			root.add_child(_make_box_part(Vector3(0.46, 0.42, 0.50), Vector3(0, 0.84, -0.64), face))
			root.add_child(_make_box_part(Vector3(0.10, 0.08, 0.04), Vector3(-0.13, 0.88, -0.89), Color.WHITE))
			root.add_child(_make_box_part(Vector3(0.10, 0.08, 0.04), Vector3(0.13, 0.88, -0.89), Color.WHITE))
			for lp in [Vector3(-0.22, 0.42, -0.32), Vector3(0.22, 0.42, -0.32), Vector3(-0.22, 0.42, 0.32), Vector3(0.22, 0.42, 0.32)]:
				var l: Node3D = _make_limb_pivot(lp, Vector3(0.16, 0.42, 0.16), Vector3(0, -0.21, 0), face)
				root.add_child(l); limbs.append(l)
			speed = 1.7; hp = 3
		"pig":
			var pink := Color(0.95, 0.64, 0.68)
			var snout := Color(0.90, 0.50, 0.56)
			root.add_child(_make_box_part(Vector3(0.70, 0.54, 0.94), Vector3(0, 0.56, 0), pink))
			root.add_child(_make_box_part(Vector3(0.48, 0.44, 0.48), Vector3(0, 0.68, -0.60), pink))
			root.add_child(_make_box_part(Vector3(0.26, 0.16, 0.12), Vector3(0, 0.62, -0.86), snout))
			root.add_child(_make_box_part(Vector3(0.08, 0.08, 0.04), Vector3(-0.15, 0.74, -0.84), Color(0.1, 0.1, 0.1)))
			root.add_child(_make_box_part(Vector3(0.08, 0.08, 0.04), Vector3(0.15, 0.74, -0.84), Color(0.1, 0.1, 0.1)))
			for lp in [Vector3(-0.22, 0.34, -0.30), Vector3(0.22, 0.34, -0.30), Vector3(-0.22, 0.34, 0.30), Vector3(0.22, 0.34, 0.30)]:
				var l: Node3D = _make_limb_pivot(lp, Vector3(0.16, 0.34, 0.16), Vector3(0, -0.17, 0), snout)
				root.add_child(l); limbs.append(l)
			speed = 1.9; hp = 3
		"villager":
			var built: Dictionary = _build_humanoid_avatar(Color(0.48, 0.30, 0.16), Color(0.32, 0.20, 0.12), Color(0.84, 0.66, 0.52), Color(0.30, 0.18, 0.10))
			root.add_child(built["root"] as Node3D)
			root.add_child(_make_box_part(Vector3(0.14, 0.20, 0.16), Vector3(0, 1.56, -0.28), Color(0.76, 0.56, 0.42)))
			for limb_n in built["limbs"]:
				limbs.append(limb_n as Node3D)
			speed = 1.5; hp = 5
		"zombie":
			var z_skin := Color(0.32, 0.60, 0.26)
			var built_z: Dictionary = _build_humanoid_avatar(Color(0.16, 0.46, 0.64), Color(0.24, 0.28, 0.56), z_skin, Color(0.16, 0.34, 0.15))
			root.add_child(built_z["root"] as Node3D)
			var z_limbs: Array = built_z["limbs"]
			(z_limbs[2] as Node3D).rotation.x = -PI * 0.48
			(z_limbs[3] as Node3D).rotation.x = -PI * 0.48
			limbs.append(z_limbs[0] as Node3D)
			limbs.append(z_limbs[1] as Node3D)
			speed = 2.9; hp = 4

	add_child(root)
	mobs.append({
		"type": mob_type, "node": root, "limbs": limbs, "hp": hp, "speed": speed,
		"dir": Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized(),
		"timer": randf_range(1.0, 4.0), "phase": randf() * TAU,
	})


func _is_night() -> bool:
	return sin(time_of_day * TAU) < 0.0


func _update_mobs(delta: float) -> void:
	var night: bool = _is_night()
	sun_burn_timer -= delta
	var burn_tick: bool = (not night and sun_burn_timer <= 0.0)
	if burn_tick:
		sun_burn_timer = 1.2

	mob_spawn_timer -= delta
	if mob_spawn_timer <= 0.0 and mobs.size() < max_mobs:
		mob_spawn_timer = 3.5
		var angle: float = randf() * TAU
		var dist: float = randf_range(14.0, 26.0)
		var sx: int = int(player.global_position.x + cos(angle) * dist)
		var sz: int = int(player.global_position.z + sin(angle) * dist)
		if chunk_data.has(_world_to_chunk(sx, sz)):
			var sy: int = _get_surface_y(sx, sz)
			if sy > 6:
				# Hostile mobs (zombies) ONLY spawn at night in Survival mode!
				var mtype: String = "sheep"
				if night and game_mode == GameMode.SURVIVAL and randf() < 0.70:
					mtype = "zombie"
				else:
					var passive_pool: Array[String] = ["sheep", "pig"]
					mtype = passive_pool[randi() % passive_pool.size()]
				_spawn_mob(mtype, Vector3(float(sx) + 0.5, float(sy + 1), float(sz) + 0.5))

	var i: int = mobs.size() - 1
	while i >= 0:
		var m: Dictionary = mobs[i]
		var node: Node3D = m["node"]
		var m_type: String = m["type"]

		# Zombies burn in daytime sunlight
		if burn_tick and m_type == "zombie":
			m["hp"] = int(m["hp"]) - 1
			_spawn_break_particles(node.global_position + Vector3(0, 1.0, 0), Color(1.0, 0.45, 0.10), 4)
			if int(m["hp"]) <= 0:
				node.queue_free()
				mobs.remove_at(i)
				i -= 1
				continue

		var to_player: Vector3 = player.global_position - node.global_position
		var flat_dist: float = Vector2(to_player.x, to_player.z).length()
		if flat_dist > 52.0:
			node.queue_free()
			mobs.remove_at(i)
			i -= 1
			continue

		if m_type == "zombie" and game_mode == GameMode.SURVIVAL and flat_dist < 18.0:
			m["dir"] = Vector3(to_player.x, 0, to_player.z).normalized()
			if flat_dist < 1.35 and hurt_cooldown <= 0.0:
				_damage_player(3)
		else:
			m["timer"] = float(m["timer"]) - delta
			if float(m["timer"]) <= 0.0:
				m["timer"] = randf_range(1.5, 4.5)
				m["dir"] = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized()

		var d: Vector3 = m["dir"]
		var spd: float = float(m["speed"])
		var nx: float = node.position.x + d.x * spd * delta
		var nz: float = node.position.z + d.z * spd * delta
		var gy: float = float(_get_surface_y(floori(nx), floori(nz)) + 1)
		if gy <= node.position.y + 1.25:
			node.position.x = nx
			node.position.z = nz
			node.position.y = move_toward(node.position.y, gy, 10.0 * delta)
		if d.length_squared() > 0.01:
			node.rotation.y = atan2(-d.x, -d.z)

		m["phase"] = float(m["phase"]) + delta * spd * 4.5
		var ph: float = float(m["phase"])
		var limbs: Array = m["limbs"]
		for li in range(limbs.size()):
			(limbs[li] as Node3D).rotation.x = sin(ph + float(li) * PI) * 0.45
		i -= 1


func _try_hit_mob() -> bool:
	var cam_pos: Vector3 = camera.global_position
	var cam_fwd: Vector3 = -camera.global_transform.basis.z
	for i in range(mobs.size()):
		var m: Dictionary = mobs[i]
		var node: Node3D = m["node"]
		var center: Vector3 = node.global_position + Vector3(0, 0.85, 0)
		var to_m: Vector3 = center - cam_pos
		if to_m.length() < 4.5 and cam_fwd.dot(to_m.normalized()) > 0.90:
			m["hp"] = int(m["hp"]) - 1
			node.global_position += Vector3(cam_fwd.x, 0.0, cam_fwd.z).normalized() * 0.9
			_spawn_break_particles(center, Color(0.9, 0.25, 0.25), 5)
			if int(m["hp"]) <= 0:
				if (m["type"] as String) != "zombie":
					health = mini(max_health, health + 4)
				node.queue_free()
				mobs.remove_at(i)
				_update_hud_labels()
			return true
	return false


# ---------------- Shared-Mesh Particle Burst ----------------

func _spawn_break_particles(pos: Vector3, color: Color, count: int = 6) -> void:
	if is_mobile:
		count = mini(count, 4)
	var mat: StandardMaterial3D = _get_cached_mat(color)
	for _i in range(count):
		var mi := MeshInstance3D.new()
		mi.mesh = particle_mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = pos
		add_child(mi)
		var vel := Vector3(randf_range(-3.0, 3.0), randf_range(2.2, 5.0), randf_range(-3.0, 3.0))
		particles.append({"node": mi, "vel": vel, "life": 0.42})


func _update_particles(delta: float) -> void:
	var i: int = particles.size() - 1
	while i >= 0:
		var pt: Dictionary = particles[i]
		var life: float = float(pt["life"]) - delta
		var node: Node3D = pt["node"]
		if life <= 0.0:
			node.queue_free()
			particles.remove_at(i)
		else:
			var vel: Vector3 = pt["vel"]
			vel.y -= 15.0 * delta
			node.position += vel * delta
			node.scale = Vector3.ONE * clampf(life * 2.5, 0.1, 1.0)
			pt["vel"] = vel
			pt["life"] = life
		i -= 1


# ---------------- Multiplayer (server-relayed ENet LAN / IP) ----------------

func _network_connected() -> bool:
	return multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _setup_multiplayer_signals() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(func():
		_set_net_status("Connected! Syncing world...")
		sync_timer = 0.0
	)
	multiplayer.connection_failed.connect(func(): _set_net_status("Connection failed"))
	multiplayer.server_disconnected.connect(func():
		_set_net_status("Disconnected")
		_clear_remote_players()
	)


func _host_game() -> void:
	var port: int = int(port_input.text) if port_input.text.is_valid_int() else DEFAULT_PORT
	var peer := ENetMultiplayerPeer.new()
	var err: Error = peer.create_server(port, 8)
	if err == OK:
		multiplayer.multiplayer_peer = peer
		sync_timer = 0.0
		_set_net_status("Hosting on port " + str(port) + " | World seed " + str(active_seed))
	else:
		_set_net_status("Host error: " + str(err))


func _join_game() -> void:
	var ip: String = ip_input.text.strip_edges()
	if ip == "": ip = "127.0.0.1"
	var port: int = int(port_input.text) if port_input.text.is_valid_int() else DEFAULT_PORT
	var peer := ENetMultiplayerPeer.new()
	var err: Error = peer.create_client(ip, port)
	if err == OK:
		multiplayer.multiplayer_peer = peer
		sync_timer = 0.0
		_set_net_status("Joining " + ip + ":" + str(port) + "...")
	else:
		_set_net_status("Join error: " + str(err))


func _set_net_status(msg: String) -> void:
	if net_status_label:
		net_status_label.text = msg


func _on_peer_connected(id: int) -> void:
	if id == multiplayer.get_unique_id():
		return
	_ensure_remote_player(id, player.global_position if player else Vector3.ZERO)
	# Only the server chooses the world seed. Joining clients regenerate from
	# that same seed before any player or block updates are relayed.
	if multiplayer.is_server():
		_rpc_receive_world_seed.rpc_id(id, active_seed)


func _ensure_remote_player(peer_id: int, spawn_position: Vector3 = Vector3.ZERO) -> void:
	if peer_id == multiplayer.get_unique_id() or remote_players.has(peer_id):
		return
	var built: Dictionary = _build_humanoid_avatar(Color(0.16, 0.66, 0.84), Color(0.22, 0.28, 0.54), Color(0.92, 0.76, 0.60), Color(0.28, 0.16, 0.08))
	var avatar: Node3D = built["root"]
	avatar.name = "Peer_" + str(peer_id)
	add_child(avatar)
	avatar.global_position = spawn_position
	remote_players[peer_id] = avatar


func _on_peer_disconnected(id: int) -> void:
	if remote_players.has(id):
		(remote_players[id] as Node).queue_free()
		remote_players.erase(id)
	remote_player_targets.erase(id)


func _clear_remote_players() -> void:
	for peer_id in remote_players.keys():
		(remote_players[peer_id] as Node).queue_free()
	remote_players.clear()
	remote_player_targets.clear()


func _clear_world_for_seed(seed_value: int) -> void:
	if seed_value == active_seed:
		return
	for mesh_node in chunk_meshes.values():
		(mesh_node as Node).queue_free()
	for body_node in chunk_bodies.values():
		(body_node as Node).queue_free()
	for mob in mobs:
		(mob["node"] as Node).queue_free()
	for particle in particles:
		(particle["node"] as Node).queue_free()
	chunk_data.clear()
	chunk_overrides.clear()
	chunk_meshes.clear()
	chunk_shapes.clear()
	chunk_bodies.clear()
	chunk_queue.clear()
	village_chunks.clear()
	mobs.clear()
	particles.clear()
	loaded_center = Vector2i(999999, 999999)
	active_seed = seed_value
	_init_noise()
	# Respawn at the shared world's origin before requesting its center chunk.
	_respawn_player()
	_update_chunk_streaming(true)
	_set_net_status("Connected! Shared world loaded.")


@rpc("authority", "call_remote", "reliable")
func _rpc_receive_world_seed(seed_value: int) -> void:
	if not multiplayer.is_server():
		_clear_world_for_seed(seed_value)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_block_change(wx: int, y: int, wz: int, block_id: int) -> void:
	# Client edits are validated by the server and then applied identically
	# on the host and every connected client.
	if not multiplayer.is_server() or y < 0 or y >= CHUNK_Y or block_id < Block.AIR or block_id > Block.GLOWSTONE:
		return
	_rpc_apply_block_change.rpc(wx, y, wz, block_id)


@rpc("authority", "call_local", "reliable")
func _rpc_apply_block_change(wx: int, y: int, wz: int, block_id: int) -> void:
	_set_block_local(wx, y, wz, block_id)


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _rpc_submit_player_state(pos: Vector3, yaw: float) -> void:
	# Each client sends one compact packet to the server; the server relays it
	# once to all peers instead of every player broadcasting to every other.
	if not multiplayer.is_server():
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 0:
		return
	_rpc_relay_player_state.rpc(sender_id, pos, yaw)


@rpc("authority", "call_local", "unreliable_ordered", 1)
func _rpc_relay_player_state(peer_id: int, pos: Vector3, yaw: float) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	_ensure_remote_player(peer_id, pos)
	remote_player_targets[peer_id] = {"position": pos, "yaw": yaw}


func _update_remote_players(delta: float) -> void:
	var blend: float = clampf(delta * 14.0, 0.0, 1.0)
	for peer_id in remote_player_targets.keys():
		if not remote_players.has(peer_id):
			continue
		var target: Dictionary = remote_player_targets[peer_id]
		var avatar: Node3D = remote_players[peer_id]
		avatar.global_position = avatar.global_position.lerp(target["position"] as Vector3, blend)
		avatar.rotation.y = lerp_angle(avatar.rotation.y, float(target["yaw"]), blend)


func _broadcast_block(pos: Vector3i, block_id: int) -> void:
	if not _network_connected():
		_set_block_local(pos.x, pos.y, pos.z, block_id)
	elif multiplayer.is_server():
		_rpc_apply_block_change.rpc(pos.x, pos.y, pos.z, block_id)
	else:
		_rpc_request_block_change.rpc_id(1, pos.x, pos.y, pos.z, block_id)


# ---------------- Player, Held Block & Highlight ----------------

func _setup_highlight_box() -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var o: float = -0.005; var s: float = 1.005
	var c := [
		Vector3(o, o, o), Vector3(s, o, o), Vector3(s, o, s), Vector3(o, o, s),
		Vector3(o, s, o), Vector3(s, s, o), Vector3(s, s, s), Vector3(o, s, s),
	]
	for e in [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]]:
		im.surface_add_vertex(c[e[0]]); im.surface_add_vertex(c[e[1]])
	im.surface_end()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.05, 0.05, 0.05)
	highlight_box = MeshInstance3D.new()
	highlight_box.mesh = im
	highlight_box.material_override = mat
	highlight_box.visible = false
	add_child(highlight_box)


func _setup_player() -> void:
	player = CharacterBody3D.new()
	add_child(player)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34; cap.height = 1.72
	col.shape = cap
	col.position = Vector3(0, 0.86, 0)
	player.add_child(col)

	head = Node3D.new()
	head.position = Vector3(0, 1.58, 0)
	player.add_child(head)

	camera = Camera3D.new()
	camera.fov = fov_setting
	camera.current = true
	head.add_child(camera)

	raycast = RayCast3D.new()
	raycast.target_position = Vector3(0, 0, -REACH)
	raycast.enabled = true
	camera.add_child(raycast)

	held_pivot = Node3D.new()
	held_pivot.position = Vector3(0.46, -0.36, -0.62)
	camera.add_child(held_pivot)

	held_block_mesh = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.28, 0.28, 0.28)
	held_mat = StandardMaterial3D.new()
	held_mat.albedo_color = SWATCH_COLORS[HOTBAR_BLOCKS[0]]
	held_mat.roughness = 0.88
	bm.material = held_mat
	held_block_mesh.mesh = bm
	held_block_mesh.rotation_degrees = Vector3(12, 32, 0)
	held_pivot.add_child(held_block_mesh)


func _respawn_player() -> void:
	var sy: int = _get_surface_y(0, 0) + 2
	player.global_position = Vector3(0.5, float(sy), 0.5)
	player.velocity = Vector3.ZERO
	health = max_health
	last_floor_y = float(sy)
	is_flying = false
	_update_hud_labels()


func _damage_player(amount: int) -> void:
	if game_mode == GameMode.CREATIVE:
		return
	health -= amount
	hurt_cooldown = 0.75
	if health <= 0:
		_respawn_player()
	_update_hud_labels()


# ---------------- HUD, Hotbar, Settings & Mobile Controls ----------------

func _setup_hud() -> void:
	canvas = CanvasLayer.new()
	add_child(canvas)

	for r in [[16, 2, -8, -1], [2, 16, -1, -8]]:
		var cr := ColorRect.new()
		cr.color = Color(1, 1, 1, 0.85)
		cr.size = Vector2(r[0], r[1])
		cr.anchor_left = 0.5; cr.anchor_right = 0.5
		cr.anchor_top = 0.5; cr.anchor_bottom = 0.5
		cr.offset_left = r[2]; cr.offset_top = r[3]
		cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		canvas.add_child(cr)

	var hud_box := VBoxContainer.new()
	hud_box.position = Vector2(14, 12)
	canvas.add_child(hud_box)

	health_label = Label.new(); hud_box.add_child(health_label)
	mode_label = Label.new(); hud_box.add_child(mode_label)
	time_label = Label.new(); hud_box.add_child(time_label)
	coords_label = Label.new(); hud_box.add_child(coords_label)

	var gear := Button.new()
	gear.text = "⚙ Settings"
	gear.anchor_left = 1.0; gear.anchor_right = 1.0
	gear.offset_left = -126; gear.offset_right = -14
	gear.offset_top = 12; gear.offset_bottom = 52
	gear.focus_mode = Control.FOCUS_NONE
	gear.pressed.connect(_toggle_settings_menu)
	canvas.add_child(gear)

	var bar := HBoxContainer.new()
	bar.anchor_left = 0.5; bar.anchor_right = 0.5
	bar.anchor_top = 1.0; bar.anchor_bottom = 1.0
	bar.offset_left = -280; bar.offset_right = 280
	bar.offset_top = -72; bar.offset_bottom = -14
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_theme_constant_override("separation", 5)
	canvas.add_child(bar)

	slot_borders.clear()
	slot_counts.clear()
	for i in range(HOTBAR_BLOCKS.size()):
		var b_id: int = HOTBAR_BLOCKS[i]
		var slot := Panel.new()
		slot.custom_minimum_size = Vector2(50, 50)
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.1, 0.1, 0.1, 0.72)
		style.border_color = Color(0.45, 0.45, 0.45, 0.8)
		style.set_border_width_all(2)
		style.set_corner_radius_all(5)
		slot.add_theme_stylebox_override("panel", style)

		var idx_cap: int = i
		slot.gui_input.connect(func(ev: InputEvent) -> void:
			if (ev is InputEventScreenTouch and ev.pressed) or (ev is InputEventMouseButton and ev.pressed):
				selected_slot = idx_cap
				_update_hotbar_ui()
		)

		var swatch := ColorRect.new()
		swatch.color = SWATCH_COLORS[b_id]
		swatch.position = Vector2(11, 9)
		swatch.size = Vector2(28, 28)
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(swatch)

		var cnt := Label.new()
		cnt.position = Vector2(22, 29)
		cnt.add_theme_font_size_override("font_size", 11)
		slot.add_child(cnt)

		bar.add_child(slot)
		slot_borders.append(slot)
		slot_counts.append(cnt)

	block_label = Label.new()
	block_label.anchor_left = 0.5; block_label.anchor_right = 0.5
	block_label.anchor_top = 1.0; block_label.anchor_bottom = 1.0
	block_label.offset_left = -120; block_label.offset_right = 120
	block_label.offset_top = -98; block_label.offset_bottom = -74
	block_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	canvas.add_child(block_label)

	_build_settings_panel()
	_build_touch_controls()
	_update_hotbar_ui()
	_update_hud_labels()


func _build_settings_panel() -> void:
	settings_panel = PanelContainer.new()
	settings_panel.anchor_left = 0.5; settings_panel.anchor_right = 0.5
	settings_panel.anchor_top = 0.5; settings_panel.anchor_bottom = 0.5
	settings_panel.offset_left = -185; settings_panel.offset_right = 185
	settings_panel.offset_top = -230; settings_panel.offset_bottom = 230
	settings_panel.visible = false
	canvas.add_child(settings_panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	settings_panel.add_child(v)

	var title := Label.new()
	title.text = "Settings & Multiplayer"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)

	var mode_btn := Button.new()
	mode_btn.text = "Mode: Survival (Click to Switch)"
	mode_btn.pressed.connect(func() -> void:
		game_mode = GameMode.CREATIVE if game_mode == GameMode.SURVIVAL else GameMode.SURVIVAL
		is_flying = false
		if btn_fly_down:
			btn_fly_down.visible = (game_mode == GameMode.CREATIVE)
		mode_btn.text = "Mode: " + ("Survival" if game_mode == GameMode.SURVIVAL else "Creative") + " (Click to Switch)"
		_update_hotbar_ui()
		_update_hud_labels()
	)
	v.add_child(mode_btn)

	var rd_lbl := Label.new(); rd_lbl.text = "Render Distance: " + str(render_distance); v.add_child(rd_lbl)
	var rd_slider := HSlider.new()
	rd_slider.min_value = 2; rd_slider.max_value = 6; rd_slider.step = 1; rd_slider.value = render_distance
	rd_slider.value_changed.connect(func(val: float) -> void:
		render_distance = int(val)
		rd_lbl.text = "Render Distance: " + str(render_distance)
		loaded_center = Vector2i(999999, 999999)
	)
	v.add_child(rd_slider)

	var fov_lbl := Label.new(); fov_lbl.text = "FOV: " + str(int(fov_setting)); v.add_child(fov_lbl)
	var fov_slider := HSlider.new()
	fov_slider.min_value = 60; fov_slider.max_value = 110; fov_slider.value = fov_setting
	fov_slider.value_changed.connect(func(val: float) -> void:
		fov_setting = val; camera.fov = val; fov_lbl.text = "FOV: " + str(int(val))
	)
	v.add_child(fov_slider)

	var sens_lbl := Label.new(); sens_lbl.text = "Look Sensitivity"; v.add_child(sens_lbl)
	var sens_slider := HSlider.new()
	sens_slider.min_value = 0.001; sens_slider.max_value = 0.008; sens_slider.step = 0.0005; sens_slider.value = mouse_sens
	sens_slider.value_changed.connect(func(val: float) -> void: mouse_sens = val)
	v.add_child(sens_slider)

	var touch_btn := CheckButton.new()
	touch_btn.text = "Show Mobile Touch Controls"
	touch_btn.button_pressed = is_mobile
	touch_btn.toggled.connect(func(on: bool) -> void:
		is_mobile = on
		if touch_root:
			touch_root.visible = on
	)
	v.add_child(touch_btn)

	var mp_lbl := Label.new()
	mp_lbl.text = "--- Multiplayer (LAN / IP) ---"
	mp_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(mp_lbl)

	var mp_row := HBoxContainer.new()
	ip_input = LineEdit.new(); ip_input.placeholder_text = "127.0.0.1"; ip_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	port_input = LineEdit.new(); port_input.text = str(DEFAULT_PORT); port_input.custom_minimum_size = Vector2(72, 0)
	mp_row.add_child(ip_input); mp_row.add_child(port_input); v.add_child(mp_row)

	var mp_btns := HBoxContainer.new()
	var host_b := Button.new(); host_b.text = "Host"; host_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL; host_b.pressed.connect(_host_game)
	var join_b := Button.new(); join_b.text = "Join"; join_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL; join_b.pressed.connect(_join_game)
	mp_btns.add_child(host_b); mp_btns.add_child(join_b); v.add_child(mp_btns)

	net_status_label = Label.new(); net_status_label.text = "Offline (Singleplayer)"
	net_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; v.add_child(net_status_label)

	var bottom_row := HBoxContainer.new()
	var resp_b := Button.new(); resp_b.text = "Respawn"; resp_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resp_b.pressed.connect(func(): _respawn_player(); _toggle_settings_menu())
	var resume_b := Button.new(); resume_b.text = "Resume"; resume_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resume_b.pressed.connect(_toggle_settings_menu)
	bottom_row.add_child(resp_b); bottom_row.add_child(resume_b); v.add_child(bottom_row)


func _make_touch_btn(parent: Node, txt: String, ax: float, off: Vector2, sz: Vector2) -> Button:
	var b := Button.new()
	b.text = txt
	b.anchor_left = ax; b.anchor_right = ax
	b.anchor_top = 1.0; b.anchor_bottom = 1.0
	b.offset_left = off.x; b.offset_top = off.y
	b.offset_right = off.x + sz.x; b.offset_bottom = off.y + sz.y
	b.modulate = Color(1, 1, 1, 0.78)
	b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b


func _build_touch_controls() -> void:
	touch_root = Control.new()
	touch_root.anchor_right = 1.0; touch_root.anchor_bottom = 1.0
	touch_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	touch_root.visible = is_mobile
	canvas.add_child(touch_root)

	var s := Vector2(72, 72)
	var up: Button = _make_touch_btn(touch_root, "▲", 0.0, Vector2(96, -246), s)
	var dn: Button = _make_touch_btn(touch_root, "▼", 0.0, Vector2(96, -98), s)
	var lf: Button = _make_touch_btn(touch_root, "◄", 0.0, Vector2(20, -172), s)
	var rt: Button = _make_touch_btn(touch_root, "►", 0.0, Vector2(172, -172), s)
	up.button_down.connect(func(): touch_move.y -= 1.0); up.button_up.connect(func(): touch_move.y += 1.0)
	dn.button_down.connect(func(): touch_move.y += 1.0); dn.button_up.connect(func(): touch_move.y -= 1.0)
	lf.button_down.connect(func(): touch_move.x -= 1.0); lf.button_up.connect(func(): touch_move.x += 1.0)
	rt.button_down.connect(func(): touch_move.x += 1.0); rt.button_up.connect(func(): touch_move.x -= 1.0)

	var run_btn: Button = _make_touch_btn(touch_root, "RUN", 0.0, Vector2(96, -172), s)
	run_btn.button_down.connect(func(): touch_sprint = true); run_btn.button_up.connect(func(): touch_sprint = false)

	var jmp: Button = _make_touch_btn(touch_root, "JUMP", 1.0, Vector2(-108, -176), Vector2(88, 68))
	jmp.button_down.connect(func():
		touch_jump = true
		if game_mode == GameMode.CREATIVE:
			var now: float = Time.get_ticks_msec() * 0.001
			if now - last_space_time < 0.35:
				is_flying = not is_flying
			last_space_time = now
	)
	jmp.button_up.connect(func(): touch_jump = false)

	btn_fly_down = _make_touch_btn(touch_root, "DOWN", 1.0, Vector2(-108, -98), Vector2(88, 64))
	btn_fly_down.visible = (game_mode == GameMode.CREATIVE)
	btn_fly_down.button_down.connect(func(): touch_down = true)
	btn_fly_down.button_up.connect(func(): touch_down = false)

	_make_touch_btn(touch_root, "BREAK", 1.0, Vector2(-208, -176), Vector2(90, 68)).pressed.connect(_break_action)
	_make_touch_btn(touch_root, "PLACE", 1.0, Vector2(-162, -254), Vector2(104, 68)).pressed.connect(_place_action)


func _toggle_settings_menu() -> void:
	menu_open = not menu_open
	settings_panel.visible = menu_open
	_capture_mouse(not menu_open and not is_mobile)


func _update_hotbar_ui() -> void:
	for i in range(slot_borders.size()):
		var style: StyleBoxFlat = slot_borders[i].get_theme_stylebox("panel") as StyleBoxFlat
		style.border_color = Color(1, 1, 1, 1) if i == selected_slot else Color(0.45, 0.45, 0.45, 0.8)
		style.set_border_width_all(3 if i == selected_slot else 2)
		var b_id: int = HOTBAR_BLOCKS[i]
		slot_counts[i].text = "∞" if game_mode == GameMode.CREATIVE else str(inventory.get(b_id, 0))
	var sel_id: int = HOTBAR_BLOCKS[selected_slot]
	block_label.text = BLOCK_NAMES[sel_id]
	if held_mat:
		held_mat.albedo_color = SWATCH_COLORS[sel_id]


func _update_hud_labels() -> void:
	health_label.text = "♥ Creative (Invincible)" if game_mode == GameMode.CREATIVE else ("♥ HP: " + str(health) + " / " + str(max_health))
	mode_label.text = "Mode: " + ("Survival" if game_mode == GameMode.SURVIVAL else "Creative (Double-Jump Fly)")


# ---------------- Input & Main Loops ----------------

func _capture_mouse(capture: bool) -> void:
	is_captured = capture
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode
		if k == KEY_ESCAPE:
			_toggle_settings_menu()
			return
		if menu_open:
			return
		if k == KEY_SPACE and game_mode == GameMode.CREATIVE:
			var now: float = Time.get_ticks_msec() * 0.001
			if now - last_space_time < 0.30:
				is_flying = not is_flying
			last_space_time = now
		elif k == KEY_R:
			_respawn_player()
		elif k >= KEY_1 and k <= KEY_9:
			selected_slot = k - KEY_1
			_update_hotbar_ui()
		elif k == KEY_0:
			selected_slot = 9
			_update_hotbar_ui()

	if menu_open:
		return

	if event is InputEventScreenTouch:
		if event.pressed and look_touch_id == -1:
			look_touch_id = event.index
		elif not event.pressed and event.index == look_touch_id:
			look_touch_id = -1
	elif event is InputEventScreenDrag and event.index == look_touch_id:
		player.rotate_y(-event.relative.x * mouse_sens * 2.2)
		pitch = clampf(pitch - event.relative.y * mouse_sens * 2.2, -PI * 0.49, PI * 0.49)
		head.rotation.x = pitch
	elif not is_mobile and event is InputEventMouseMotion and is_captured:
		player.rotate_y(-event.relative.x * mouse_sens)
		pitch = clampf(pitch - event.relative.y * mouse_sens, -PI * 0.49, PI * 0.49)
		head.rotation.x = pitch
	elif not is_mobile and event is InputEventMouseButton and event.pressed:
		if not is_captured:
			_capture_mouse(true)
			return
		match event.button_index:
			MOUSE_BUTTON_LEFT: _break_action()
			MOUSE_BUTTON_RIGHT: _place_action()
			MOUSE_BUTTON_WHEEL_UP:
				selected_slot = (selected_slot - 1 + HOTBAR_BLOCKS.size()) % HOTBAR_BLOCKS.size()
				_update_hotbar_ui()
			MOUSE_BUTTON_WHEEL_DOWN:
				selected_slot = (selected_slot + 1) % HOTBAR_BLOCKS.size()
				_update_hotbar_ui()


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return

	time_of_day = fmod(time_of_day + delta * day_speed, 1.0)
	var sun_angle: float = time_of_day * TAU
	sun_light.rotation.x = -sun_angle
	var daylight: float = clampf(sin(sun_angle), 0.0, 1.0)
	sun_light.light_energy = 0.14 + daylight * 1.15
	if world_env and world_env.environment:
		world_env.environment.ambient_light_energy = 0.22 + daylight * 0.45

	if water_plane:
		water_plane.position.x = player.global_position.x
		water_plane.position.z = player.global_position.z

	_update_chunk_streaming(false)
	var built: int = 0
	while not chunk_queue.is_empty() and built < chunks_per_frame:
		_create_and_build_chunk(chunk_queue.pop_front())
		built += 1

	time_label.text = "Time: Night" if _is_night() else "Time: Day"
	coords_label.text = "XYZ: %d, %d, %d" % [floori(player.global_position.x), floori(player.global_position.y), floori(player.global_position.z)]
	if hurt_cooldown > 0.0:
		hurt_cooldown -= delta

	var hspeed: float = Vector2(player.velocity.x, player.velocity.z).length()
	if hspeed > 0.5 and player.is_on_floor():
		bob_time += delta * 9.0
	swing_time = maxf(0.0, swing_time - delta * 6.0)
	held_pivot.position = Vector3(0.46 + cos(bob_time) * 0.018, -0.36 + absf(sin(bob_time)) * 0.022, -0.62)
	held_pivot.rotation.x = -sin(swing_time * PI) * 0.75

	_update_mobs(delta)
	_update_particles(delta)

	_update_remote_players(delta)
	if _network_connected():
		sync_timer -= delta
		if sync_timer <= 0.0:
			sync_timer = PLAYER_SYNC_INTERVAL
			if multiplayer.is_server():
				_rpc_relay_player_state.rpc(multiplayer.get_unique_id(), player.global_position, player.rotation.y)
			else:
				_rpc_submit_player_state.rpc_id(1, player.global_position, player.rotation.y)


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or menu_open:
		return

	var input_dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W): input_dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S): input_dir.y += 1.0
	if Input.is_physical_key_pressed(KEY_A): input_dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D): input_dir.x += 1.0
	input_dir = (input_dir + touch_move).clamp(Vector2(-1, -1), Vector2(1, 1))
	var dir: Vector3 = (player.transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	if is_flying and game_mode == GameMode.CREATIVE:
		player.velocity.x = dir.x * FLY_SPEED
		player.velocity.z = dir.z * FLY_SPEED
		var vy: float = 0.0
		if Input.is_physical_key_pressed(KEY_SPACE) or touch_jump: vy += FLY_SPEED
		if Input.is_physical_key_pressed(KEY_CTRL) or touch_down: vy -= FLY_SPEED
		player.velocity.y = vy
	else:
		if not player.is_on_floor():
			player.velocity.y -= GRAVITY * delta
		else:
			var fall_dist: float = last_floor_y - player.global_position.y
			if fall_dist > 4.5 and game_mode == GameMode.SURVIVAL:
				_damage_player(int((fall_dist - 4.0) * 1.8))
			last_floor_y = player.global_position.y
			if Input.is_physical_key_pressed(KEY_SPACE) or touch_jump:
				player.velocity.y = JUMP_VELOCITY

		var sprinting: bool = Input.is_physical_key_pressed(KEY_SHIFT) or touch_sprint
		var speed: float = SPRINT_SPEED if sprinting else MOVE_SPEED
		if dir != Vector3.ZERO:
			player.velocity.x = dir.x * speed
			player.velocity.z = dir.z * speed
		else:
			player.velocity.x = move_toward(player.velocity.x, 0.0, speed * delta * 10.0)
			player.velocity.z = move_toward(player.velocity.z, 0.0, speed * delta * 10.0)

	player.move_and_slide()
	if player.global_position.y < -15.0:
		_respawn_player()
	# Single cached raycast per physics tick
	raycast.force_raycast_update()
	if raycast.is_colliding():
		var hit: Vector3 = raycast.get_collision_point()
		var n: Vector3 = raycast.get_collision_normal()
		cached_target = {"break": Vector3i((hit - n * 0.05).floor()), "place": Vector3i((hit + n * 0.05).floor())}
		highlight_box.visible = true
		highlight_box.position = Vector3(cached_target["break"] as Vector3i)
	else:
		cached_target = {}
		highlight_box.visible = false


func _break_action() -> void:
	swing_time = 1.0
	if _try_hit_mob():
		return
	if cached_target.is_empty():
		return
	var bp: Vector3i = cached_target["break"]
	var old_b: int = _get_block(bp.x, bp.y, bp.z)
	if old_b != Block.AIR:
		_spawn_break_particles(Vector3(bp) + Vector3(0.5, 0.5, 0.5), SWATCH_COLORS.get(old_b, Color.WHITE), 6)
		if game_mode == GameMode.SURVIVAL:
			inventory[old_b] = int(inventory.get(old_b, 0)) + 1
			_update_hotbar_ui()
		_broadcast_block(bp, Block.AIR)


func _place_action() -> void:
	swing_time = 1.0
	if cached_target.is_empty():
		return
	var pp: Vector3i = cached_target["place"]
	if pp.y < 0 or pp.y >= CHUNK_Y:
		return
	var b_id: int = HOTBAR_BLOCKS[selected_slot]
	if game_mode == GameMode.SURVIVAL and int(inventory.get(b_id, 0)) <= 0:
		return
	var p: Vector3 = player.global_position
	var player_aabb := AABB(Vector3(p.x - 0.34, p.y, p.z - 0.34), Vector3(0.68, 1.72, 0.68))
	if AABB(Vector3(pp), Vector3.ONE).intersects(player_aabb):
		return
	if game_mode == GameMode.SURVIVAL:
		inventory[b_id] = int(inventory[b_id]) - 1
		_update_hotbar_ui()
	_broadcast_block(pp, b_id)