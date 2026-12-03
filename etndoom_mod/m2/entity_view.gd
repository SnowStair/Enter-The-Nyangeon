extends Node3D
## 单一原生实体表的纯视觉消费者。此节点不创建碰撞、AI 或 ETN 玩法组件。

const MOMOI := preload("momoi_view.gd")
const COORDINATES := preload("coordinates.gd")
const LIGHTING := preload("lighting_state.gd")
const SPRITE_MATERIAL := preload("sprite_lighting_material.gd")
const ANGLE_MASK := 0xffffffff
const FF_FRAMEMASK := 0x7fff
const FF_FULLBRIGHT := 0x8000
const MF_NOSECTOR := 8
const MF_SHADOW := 0x40000

class EntityRecord extends RefCounted:
	var id := 0
	var node: MeshInstance3D
	var previous := Vector3.ZERO
	var current := Vector3.ZERO
	var previous_angle := 0
	var angle := 0
	var raw_x := 0
	var raw_y := 0
	var raw_z := 0
	var sprite := -1
	var raw_frame := -1
	var flags := -1
	var light := -1
	var extralight := 0
	var seen := -1
	var visual_key := ""
	var patch_key := -1
	var slot := -1
	var sprite_frame: Dictionary = {}
	var last_shade := -1.0
	var moving := false
	var shown := false
	var observation := PackedInt64Array()

var cache: RefCounted
var catalog: Dictionary = {}
var camera: Camera3D
var lighting_texture: Texture2D
var registry: Dictionary = {}
var sprite_directory: Dictionary = {}
var prewarmed: Dictionary = {}
var teleports: Dictionary = {}
var diagnostics: Dictionary = {}
var session_epoch := ""
var world_epoch := ""
var last_tic := -1
var player_id := 0
var momoi: MeshInstance3D
var _player_previous := Vector3.ZERO
var _player_current := Vector3.ZERO
var _ordered: Array[EntityRecord] = []
var _interpolated: Array[EntityRecord] = []
var _serial := 0
var _view_angle := 0
var _billboard_yaw := 0.0
var _quad_cache: Dictionary = {}
var explored_sectors := PackedByteArray()

func set_exploration(seen: PackedByteArray) -> void:
	explored_sectors = seen

func _sync_exploration(record: EntityRecord, sector: int) -> void:
	var allowed := record.id == player_id or explored_sectors.is_empty() or (sector >= 0 and sector < explored_sectors.size() and explored_sectors[sector] != 0)
	var show := allowed and (record.id == player_id or record.shown)
	if record.node.visible != show:
		record.node.visible = show

func build(resource_cache: RefCounted, resource_catalog: Dictionary, view_camera: Camera3D, world_lighting: Texture2D = null) -> Dictionary:
	close()
	cache = resource_cache
	catalog = resource_catalog
	camera = view_camera
	lighting_texture = world_lighting
	_view_angle = camera_view_angle(camera)
	_billboard_yaw = atan2(camera.global_basis.z.x, camera.global_basis.z.z)
	for sprite in catalog.get("sprites", []):
		sprite_directory[int(sprite.id)] = sprite
	if sprite_directory.is_empty():
		return _error("资源目录没有原生 sprite 表")
	momoi = MOMOI.new()
	momoi.name = "MomoiVisual"
	add_child(momoi)
	var prepared: Dictionary = momoi.prepare()
	if not prepared.get("ok", false):
		return prepared
	momoi.visible = false
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return {"ok": true, "momoi": prepared}

func clear_world() -> void:
	for record in registry.values():
		var node: Node = record.node
		if node != momoi:
			node.free()
	registry.clear()
	_ordered.clear()
	_interpolated.clear()
	teleports.clear()
	world_epoch = ""
	last_tic = -1
	player_id = 0
	_player_previous = Vector3.ZERO
	_player_current = Vector3.ZERO
	if is_instance_valid(momoi):
		momoi.visible = false
		momoi.animation_start_tic = 0
		momoi.animation = "idle"
		momoi.dead = false

func close() -> void:
	clear_world()
	explored_sectors.clear()
	if is_instance_valid(momoi):
		momoi.clear()
		momoi.free()
	momoi = null
	cache = null
	catalog = {}
	sprite_directory.clear()
	prewarmed.clear()
	_quad_cache.clear()
	diagnostics.clear()
	session_epoch = ""
	camera = null
	lighting_texture = null

func consume_events(events: Array) -> void:
	for event in events:
		if str(event.get("session_epoch", "")) != session_epoch or str(event.get("world_epoch", "")) != world_epoch:
			continue
		var payload: Dictionary = event.get("payload", {})
		if event.get("type", "") == "entity_teleport":
			teleports[int(payload.get("entity_id", 0))] = true

func apply_frame(frame: Dictionary) -> Dictionary:
	if cache == null or not is_instance_valid(momoi):
		return _error("实体视图尚未配置")
	var new_session := str(frame.get("session_epoch", ""))
	var new_world := str(frame.get("world_epoch", ""))
	if not session_epoch.is_empty() and new_session != session_epoch:
		return _error("实体视图收到不同会话的表现帧；须重建资源缓存")
	session_epoch = new_session
	if new_world != world_epoch:
		clear_world()
		world_epoch = new_world
	if not frame.get("world_valid", false):
		clear_world()
		world_epoch = new_world
		return {"ok": true, "count": 0}
	var tic := int(frame.tic)
	if tic < last_tic:
		return _error("实体视图拒绝同世界内倒退的 tic")
	var words: PackedInt64Array = frame.words
	var section: Dictionary = frame.sections.entities
	var sectors: Dictionary = frame.sections.sectors
	var player_offset := int(frame.sections.player.word_offset)
	player_id = words[player_offset]
	var continuous := tic == last_tic + 1
	var repeated := tic == last_tic
	var count := int(section.count)
	var base := int(section.word_offset)
	var stride := int(section.stride_words)
	var sector_base := int(sectors.word_offset)
	var sector_stride := int(sectors.stride_words)
	var sector_count := int(sectors.count)
	var extralight := int(frame.get("effective_extralight", 0))
	_serial += 1
	_interpolated.clear()
	_ordered.resize(count)
	for index in int(section.count):
		var offset := base + index * stride
		var id := words[offset]
		var record: EntityRecord = _ordered[index]
		if record == null or record.id != id:
			record = registry.get(id)
		var created := record == null
		var node_changed := created
		if id <= 0 or (not created and record.seen == _serial):
			return _error("表现帧含无效或重复实体 ID：" + str(id))
		var observation := words.slice(offset + 5, offset + 22)
		var light := 255
		var sector := words[offset + 20]
		if sector >= 0 and sector < sector_count:
			light = clampi(words[sector_base + sector * sector_stride + 2], 0, 255)
		# 批量整数数组在引擎侧比较；跳过不参与显示的 state/tics 计时字段。
		# 仍逐 ID 验证整张表，变化的运动/帧/flag/sector 不会被摘要碰撞漏掉。
		if not created and id != player_id and (continuous or repeated) and not record.moving and record.previous_angle == record.angle and record.observation == observation and light == record.light and extralight == record.extralight and not teleports.has(id):
			record.seen = _serial
			_ordered[index] = record
			_sync_exploration(record, sector)
			continue
		var raw_x := words[offset + 5]
		var raw_y := words[offset + 6]
		var raw_z := words[offset + 7]
		var angle := words[offset + 11] & ANGLE_MASK
		var sprite := words[offset + 16]
		var raw_frame := words[offset + 17]
		var flags := words[offset + 18] & (MF_NOSECTOR | MF_SHADOW)
		if created:
			record = EntityRecord.new()
			record.id = id
			record.node = momoi if id == player_id else _create_sprite(id)
			record.current = COORDINATES.raw_to_world(raw_x, raw_y, raw_z)
			record.previous = record.current
			record.angle = angle
			record.previous_angle = angle
			registry[id] = record
		elif id != player_id and record.node == momoi:
			# 原生重生可保留旧玩家尸体；旧 ID 恢复为目录驱动 sprite。
			record.node = _create_sprite(id)
			record.visual_key = ""
			record.patch_key = -1
			record.sprite = -1
			record.last_shade = -1.0
			record.flags = -1
			record.slot = -1
			node_changed = true
		elif id == player_id and record.node != momoi:
			(record.node as Node).free()
			record.node = momoi
			node_changed = true
		record.seen = _serial
		record.observation = observation
		_ordered[index] = record
		var changed_position := created or raw_x != record.raw_x or raw_y != record.raw_y or raw_z != record.raw_z
		var changed_angle := angle != record.angle
		var was_turning := record.previous_angle != record.angle
		if not repeated or created:
			var reset := node_changed or not continuous or words[offset + 21] == 0 or teleports.has(id)
			record.previous = record.current
			if changed_position:
				record.current = COORDINATES.raw_to_world(raw_x, raw_y, raw_z)
			if reset:
				record.previous = record.current
			record.previous_angle = angle if reset else record.angle
			record.angle = angle
			if reset or (record.moving and not changed_position):
				record.node.position = record.current
			record.moving = changed_position and not reset
			record.raw_x = raw_x
			record.raw_y = raw_y
			record.raw_z = raw_z
		if record.previous != record.current or record.previous_angle != record.angle:
			_interpolated.append(record)
		if id == player_id:
			_player_previous = record.previous
			_player_current = record.current
			var radians := float(angle) / 4294967296.0 * TAU
			var facing := Vector3(cos(radians), 0.0, -sin(radians)).dot(camera.global_basis.x)
			var moved: bool = record.previous.distance_squared_to(record.current) > 0.000001
			momoi.sync(tic, moved or words[offset + 8] != 0 or words[offset + 9] != 0, words[player_offset + 1] <= 0 or words[player_offset + 6] == 1, facing, float(light) / 255.0, extralight)
			momoi.visible = true
			momoi.rotation.y = _billboard_yaw
		else:
			if sprite != record.sprite or raw_frame != record.raw_frame or flags != record.flags or light != record.light or extralight != record.extralight:
				var visual := _update_sprite(record, words, offset, light, _view_angle, extralight)
				if not visual.get("ok", false):
					return visual
			elif (changed_angle or was_turning) and record.previous_angle == record.angle and record.shown:
				_select_rotation(record, _view_angle, angle)
		_sync_exploration(record, sector)
	if registry.size() != count:
		for id in registry.keys():
			var retired: EntityRecord = registry[id]
			if retired.seen != _serial:
				if retired.node == momoi:
					momoi.visible = registry.has(player_id)
				else:
					retired.node.free()
				registry.erase(id)
	teleports.clear()
	last_tic = tic
	# 每 tic 只接受状态；显示边界统一 interpolate，避免每帧补多 tic 时重复提交全表。
	return {"ok": true, "count": registry.size(), "diagnostics": diagnostics.keys()}

func _create_sprite(id: int) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = "Mobj_" + str(id)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	node.rotation.y = _billboard_yaw
	node.material_override = SPRITE_MATERIAL.new(lighting_texture)
	add_child(node)
	return node

func _update_sprite(record: EntityRecord, words: PackedInt64Array, offset: int, light: int, view_angle: int, extralight: int = 0) -> Dictionary:
	var sprite := words[offset + 16]
	var raw_frame := words[offset + 17]
	var frame_index := raw_frame & FF_FRAMEMASK
	var flags := words[offset + 18]
	var changed_frame := sprite != record.sprite or raw_frame != record.raw_frame
	var material := record.node.material_override as SPRITE_MATERIAL
	if sprite != record.sprite:
		# 同一 lump 可以供多个 sprite 复用，其局部发光规则取决于 sprite 身份。
		record.patch_key = -1
	if changed_frame:
		material.set_shader_parameter("fullbright", (raw_frame & FF_FULLBRIGHT) != 0)
	if (flags & MF_SHADOW) != (record.flags & MF_SHADOW) or record.flags == -1:
		material.set_shader_parameter("shadow", (flags & MF_SHADOW) != 0)
	record.sprite = sprite
	record.raw_frame = raw_frame
	record.flags = flags & (MF_NOSECTOR | MF_SHADOW)
	record.light = light
	record.extralight = extralight
	var node: MeshInstance3D = record.node
	# NOSECTOR 的 mobj 不参与原生 sector sprite 绘制；保留注册身份但隐藏。
	if (flags & MF_NOSECTOR) != 0:
		node.visible = false
		record.shown = false
		return {"ok": true}
	if not sprite_directory.has(sprite) or frame_index >= sprite_directory[sprite].frames.size():
		return _error("非法 sprite/frame：id=%d type=%d state=%d sprite=%d frame=%d" % [words[offset], words[offset + 2], words[offset + 3], sprite, raw_frame])
	var frame: Dictionary = sprite_directory[sprite].frames[frame_index]
	if int(frame.rotate) == -1:
		node.visible = false
		record.shown = false
		diagnostics["原生 rotate=-1 帧按内核隐藏"] = true
		return {"ok": true}
	if int(frame.rotate) not in [0, 1, 2]:
		return _error("不支持的 sprite rotate：" + str(frame.rotate))
	if not prewarmed.has(sprite):
		var warm := _prewarm_sprite(sprite)
		if not warm.get("ok", false):
			return warm
	if changed_frame:
		record.slot = -1
	record.sprite_frame = frame
	var selected := _select_rotation(record, view_angle, int(record.angle))
	if not selected.get("ok", false):
		return selected
	var shade := 1.0 if (raw_frame & FF_FULLBRIGHT) != 0 else LIGHTING.brightness(light, extralight)
	if (flags & MF_SHADOW) != 0:
		# 模拟低可见度轮廓，不声称精确复刻原生屏幕空间 fuzz。
		shade *= 0.35
		diagnostics["MF_SHADOW 使用暗色轮廓近似，非原生 fuzz"] = true
	if shade != record.last_shade:
		material.albedo_color = Color(shade, shade, shade)
		record.last_shade = shade
	if not record.shown:
		node.visible = true
		record.shown = true
	return {"ok": true}

func _select_rotation(record: EntityRecord, view_angle: int, angle: int) -> Dictionary:
	var frame: Dictionary = record.sprite_frame
	var slot := rotation_slot(view_angle, angle, int(frame.rotate))
	if slot == record.slot:
		return {"ok": true}
	if slot >= frame.rotations.size():
		return _error("sprite rotation 目录长度不足")
	var rotation: Dictionary = frame.rotations[slot]
	var mirrored := bool(rotation.flip)
	var key := int(rotation.lump) * 2 + int(mirrored)
	var node: MeshInstance3D = record.node
	var material := node.material_override as SPRITE_MATERIAL
	if record.patch_key != key:
		var patch: Dictionary = cache.patch(int(rotation.lump), 0, record.sprite)
		if not patch.get("ok", false):
			return patch
		var quad: QuadMesh = _quad_cache.get(key)
		if quad == null:
			quad = QuadMesh.new()
			quad.size = Vector2(patch.width, patch.height)
			var left := float(patch.left_offset - patch.width) if mirrored else -float(patch.left_offset)
			quad.center_offset = Vector3(left + float(patch.width) * 0.5, float(patch.top_offset) - float(patch.height) * 0.5, 0.0)
			_quad_cache[key] = quad
		node.mesh = quad
		material.albedo_texture = patch.texture
		material.brightmap = patch.get("brightmap")
		material.mirrored = mirrored
		record.visual_key = "%d:%s" % [rotation.lump, mirrored]
		record.patch_key = key
	record.slot = slot
	return {"ok": true}

func _prewarm_sprite(sprite: int) -> Dictionary:
	if prewarmed.has(sprite):
		return {"ok": true}
	for frame in sprite_directory[sprite].frames:
		if int(frame.rotate) == -1:
			continue
		for rotation in frame.rotations:
			var result: Dictionary = cache.patch(int(rotation.lump), 0, sprite)
			if not result.get("ok", false):
				return result
	prewarmed[sprite] = true
	return {"ok": true}

func interpolate(alpha: float) -> void:
	if camera == null:
		return
	var blend := clampf(alpha, 0.0, 1.0)
	var facing := atan2(camera.global_basis.z.x, camera.global_basis.z.z)
	var view_angle := camera_view_angle(camera)
	if view_angle != _view_angle:
		_view_angle = view_angle
		_billboard_yaw = facing
		for record: EntityRecord in _ordered:
			record.node.rotation.y = facing
			if record.node != momoi and record.shown:
				record.slot = -1
				_select_rotation(record, view_angle, record.angle)
	for record in _interpolated:
		var node: Node3D = record.node
		node.position = (record.previous as Vector3).lerp(record.current, blend)
		if node != momoi and record.shown and record.previous_angle != record.angle:
			var delta_angle := ((int(record.angle) - int(record.previous_angle) + 0x80000000) & ANGLE_MASK) - 0x80000000
			var angle := (int(record.previous_angle) + int(round(float(delta_angle) * blend))) & ANGLE_MASK
			var selected := _select_rotation(record, view_angle, angle)
			if not selected.get("ok", false):
				diagnostics[str(selected.get("error", "sprite 选择失败"))] = true

func player_position(alpha: float = 1.0) -> Vector3:
	return _player_previous.lerp(_player_current, clampf(alpha, 0.0, 1.0))

func reset_interpolation() -> void:
	for record in _interpolated:
		record.previous = record.current
		record.previous_angle = record.angle
		record.node.position = record.current
		if record.node != momoi and record.shown:
			_select_rotation(record, _view_angle, record.angle)
	_interpolated.clear()
	_player_previous = _player_current

static func camera_view_angle(view_camera: Camera3D) -> int:
	# R_ProjectSprite 的 ang 是观察者→实体；正交相机用恒定观察射线。
	var ray := -view_camera.global_basis.z
	return int(round(fposmod(atan2(-ray.z, ray.x), TAU) / TAU * 4294967296.0)) & ANGLE_MASK

static func rotation_slot(view_angle: int, entity_angle: int, rotate: int) -> int:
	if rotate == 0:
		return 0
	if rotate == 2:
		var relative := (view_angle - entity_angle + 0x08000000 * 17) & ANGLE_MASK
		return (relative >> 29) + ((relative >> 25) & 8)
	return ((view_angle - entity_angle + 0x10000000 * 9) & ANGLE_MASK) >> 29

static func _error(message: String) -> Dictionary:
	return {"ok": false, "stage": "entity_view", "error": message}
