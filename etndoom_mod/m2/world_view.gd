extends Node3D
## 内核 BSP 的纯表现镜像。普通 ceiling 采用剖视；不生成碰撞或玩法节点。

const FRACUNIT := 65536.0
const SUBSECTOR_BIT := 0x80000000
const EPSILON := 0.0001
const READABILITY_STATE := preload("readability_state.gd")
const LIGHTING_STATE := preload("lighting_state.gd")
const WORLD_MATERIAL := preload("readability_world_material.gd")
const MANUAL_DOORS := [1, 26, 27, 28, 31, 32, 33, 34, 117, 118]
const TAGGED_DOORS := [2, 3, 4, 16, 29, 42, 46, 50, 61, 63, 75, 76, 86, 90, 99, 103, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 133, 134, 135, 136, 137]
var bounds := Rect2()
var geometry_points := PackedVector3Array()
var diagnostics: Array = []
var updated_surfaces := 0
var topology: Dictionary = {}
var resource_cache: RefCounted
var current_frame: Dictionary = {}
var _session_epoch := ""
var _world_epoch := ""
var _vertices := PackedVector2Array()
var _floor_polygons: Dictionary = {}
var _floor_nodes: Dictionary = {}
var _wall_nodes: Dictionary = {}
var _sector_sides: Dictionary = {}
var _side_lines: Dictionary = {}
var _side_back: Dictionary = {}
var _texture_sides: Dictionary = {}
var _flat_sectors: Dictionary = {}
var _sector_materials: Dictionary = {}
var _texture_materials: Dictionary = {}
var _sectors := PackedInt64Array()
var _sides := PackedInt64Array()
var _lines := PackedInt64Array()
var _texture_translation := PackedInt64Array()
var _flat_translation := PackedInt64Array()
var height_bounds := Vector2()
var height_changed := false
var readability: RefCounted = READABILITY_STATE.new()
var lighting: RefCounted = LIGHTING_STATE.new()
var door_sectors: Dictionary = {}
var explored_sectors := PackedByteArray()

func set_exploration(seen: PackedByteArray) -> void:
	if seen == explored_sectors:
		return
	explored_sectors = seen.duplicate()
	for sector_id in _floor_nodes:
		_floor_nodes[sector_id].visible = _sector_seen(sector_id)
	for side_id in _wall_nodes:
		for instance in _wall_nodes[side_id].values():
			# 已消失的动态墙不能因发现新区域而重新出现。
			instance.visible = instance.get_meta("has_span", false) and _side_seen(side_id)

func _sector_seen(sector_id: int) -> bool:
	return explored_sectors.is_empty() or (sector_id >= 0 and sector_id < explored_sectors.size() and explored_sectors[sector_id] != 0)

func _side_seen(side_id: int) -> bool:
	if _sector_seen(int(topology.sides[side_id][0])):
		return true
	var line: Array = topology.lines[int(_side_lines[side_id])]
	var other := int(line[5 if _side_back[side_id] else 6])
	return other != 65535 and _sector_seen(int(topology.sides[other][0]))

func set_readability(enabled: bool, player_position: Vector3, toward_camera: Vector3, cutaway: bool = true) -> void:
	readability.set_view(enabled, player_position, toward_camera, cutaway)

func set_lighting_extralight(value: int) -> void:
	lighting.set_extralight(value)

func set_lighting_player(position: Vector3) -> void:
	if current_frame.is_empty() or current_frame.words[int(current_frame.sections.player.word_offset)] == 0:
		lighting.reset()
	else:
		lighting.set_player(position)

static func door_sectors_from_map(map_data: Dictionary) -> Dictionary:
	# 固定首次导出中的 special/tag；一次性动作清除 special 后仍保留门的显示边界。
	var result: Dictionary = {}
	var tags: Dictionary = {}
	for line in map_data.lines:
		var special := int(line[3])
		if int(line[5]) != 65535 and int(line[6]) != 65535:
			for side_id in [int(line[5]), int(line[6])]:
				var sector_id := int(map_data.sides[side_id][0])
				var sector: Array = map_data.sectors[sector_id]
				# 读档可能已清除一次性 special；闭合的双面 sector 保守视作门。
				if int(sector[1]) <= int(sector[0]):
					result[sector_id] = true
		if special in MANUAL_DOORS:
			var back := int(line[6])
			if back != 65535 and back >= 0 and back < map_data.sides.size():
				result[int(map_data.sides[back][0])] = true
		elif special in TAGGED_DOORS and int(line[4]) != 0:
			tags[int(line[4])] = true
	for sector_id in map_data.sectors.size():
		var sector: Array = map_data.sectors[sector_id]
		if int(sector[5]) in [10, 14] or tags.has(int(sector[6])):
			result[sector_id] = true
	return result

func _error(message: String) -> Dictionary:
	return {"ok": false, "stage": "world_view", "error": "E%dM%d: %s" % [int(topology.get("episode", 0)), int(topology.get("map", 0)), message]}

func clear_world() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	_floor_nodes.clear()
	_wall_nodes.clear()
	_floor_polygons.clear()
	_sector_sides.clear()
	_side_lines.clear()
	_side_back.clear()
	_texture_sides.clear()
	_flat_sectors.clear()
	_sector_materials.clear()
	_texture_materials.clear()
	_sectors = PackedInt64Array()
	_sides = PackedInt64Array()
	_lines = PackedInt64Array()
	_texture_translation = PackedInt64Array()
	_flat_translation = PackedInt64Array()
	_vertices = PackedVector2Array()
	geometry_points = PackedVector3Array()
	topology = {}
	current_frame = {}
	resource_cache = null
	diagnostics.clear()
	_session_epoch = ""
	_world_epoch = ""
	height_changed = false
	door_sectors.clear()
	explored_sectors.clear()
	set_readability(false, Vector3.ZERO, Vector3.ZERO)
	lighting.reset()

func build(map_data: Dictionary, frame: Dictionary, cache: RefCounted) -> Dictionary:
	clear_world()
	topology = map_data
	resource_cache = cache
	_session_epoch = str(map_data.get("session_epoch", ""))
	_world_epoch = str(map_data.get("world_epoch", ""))
	if not map_data.get("world_valid", false) or not frame.get("world_valid", false):
		visible = false
		return {"ok": true, "world_valid": false}
	if int(map_data.get("schema", -1)) != 2 or str(cache.session_epoch) != _session_epoch:
		return _error("地图 schema 或资源会话身份无效")
	for key in ["vertices", "lines", "sides", "sectors", "segs", "subsectors", "nodes"]:
		if not map_data.get(key) is Array:
			return _error("地图缺少数组 " + key)
	for v in topology.vertices:
		_vertices.append(Vector2(float(v[0]) / FRACUNIT, float(v[1]) / FRACUNIT))
	if _vertices.size() < 3:
		return _error("地图少于三个顶点")
	bounds = Rect2(_vertices[0], Vector2.ZERO)
	for v in _vertices:
		bounds = bounds.expand(v)
	for i in topology.sectors.size():
		_sector_sides[i] = []
		_floor_polygons[i] = []
		_sector_materials[i] = {}
	for i in topology.lines.size():
		var line: Array = topology.lines[i]
		if not _index(int(line[0]), _vertices.size()) or not _index(int(line[1]), _vertices.size()):
			return _error("line %d 顶点越界" % i)
		for back in 2:
			var side_id := int(line[5 + back])
			if side_id == 65535:
				continue
			if not _index(side_id, topology.sides.size()):
				return _error("line %d sidedef 越界" % i)
			if _side_lines.has(side_id):
				return _error("sidedef %d 被多个 line 复用，当前消费者未支持" % side_id)
			var sector := int(topology.sides[side_id][0])
			if not _index(sector, topology.sectors.size()):
				return _error("sidedef %d sector 越界" % side_id)
			_side_lines[side_id] = i
			_side_back[side_id] = back == 1
			_sector_sides[sector].append(side_id)
			var other_id := int(line[6 - back])
			if other_id != 65535:
				if not _index(other_id, topology.sides.size()):
					return _error("line %d 对侧 sidedef 越界" % i)
				var other_sector := int(topology.sides[other_id][0])
				if not _sector_sides.has(other_sector):
					return _error("line %d 对侧 sector 越界" % i)
				if other_sector != sector:
					_sector_sides[other_sector].append(side_id)
	door_sectors = door_sectors_from_map(topology)
	var result := _build_floor_polygons()
	if not result.ok:
		return result
	return apply_frame(frame)

func _index(value: int, count: int) -> bool:
	return value >= 0 and value < count

static func _world(point: Vector2, height: float) -> Vector3:
	return Vector3(point.x, height, -point.y)

static func clip_half_plane(polygon: PackedVector2Array, origin: Vector2, direction: Vector2) -> PackedVector2Array:
	# 保留有向边右侧，与 Doom child 0 / seg frontsector 一致。
	var result := PackedVector2Array()
	if polygon.is_empty():
		return result
	var previous := polygon[-1]
	var previous_distance := direction.cross(previous - origin)
	for point in polygon:
		var distance := direction.cross(point - origin)
		if (distance <= 0.0) != (previous_distance <= 0.0):
			result.append(previous.lerp(point, previous_distance / (previous_distance - distance)))
		if distance <= 0.0:
			result.append(point)
		previous = point
		previous_distance = distance
	var clean := PackedVector2Array()
	for point in result:
		if clean.is_empty() or point.distance_squared_to(clean[-1]) > EPSILON * EPSILON:
			clean.append(point)
	if clean.size() > 1 and clean[0].distance_squared_to(clean[-1]) <= EPSILON * EPSILON:
		clean.resize(clean.size() - 1)
	return clean

func _build_floor_polygons() -> Dictionary:
	# 裁切全程 double；Godot Vector2 在大坐标的 float32 误差会制造假薄片。
	var rectangle := PackedFloat64Array([bounds.position.x, bounds.position.y, bounds.end.x, bounds.position.y, bounds.end.x, bounds.end.y, bounds.position.x, bounds.end.y])
	var nodes: Array = topology.nodes
	var subsectors: Array = topology.subsectors
	var queue: Array = [{"child": nodes.size() - 1 if not nodes.is_empty() else SUBSECTOR_BIT, "polygon": rectangle}]
	var visited: Dictionary = {}
	var visited_subsectors := 0
	while not queue.is_empty():
		var work: Dictionary = queue.pop_back()
		var child := int(work.child)
		var polygon: PackedFloat64Array = work.polygon
		if visited.has(child):
			return _error("BSP child %d 重复引用或成环" % child)
		visited[child] = true
		if (child & SUBSECTOR_BIT) != 0:
			var sub_id := child & 0x7fffffff
			if not _index(sub_id, subsectors.size()):
				return _error("BSP subsector %d 越界" % sub_id)
			visited_subsectors += 1
			var sub: Array = subsectors[sub_id]
			var sector := int(sub[0])
			var start := int(sub[1])
			var count := int(sub[2])
			if not _floor_polygons.has(sector) or start < 0 or count < 1 or start + count > topology.segs.size():
				return _error("subsector %d 的 sector/seg 范围无效" % sub_id)
			for seg_id in range(start, start + count):
				var seg: Array = topology.segs[seg_id]
				if not _index(int(seg[0]), _vertices.size()) or not _index(int(seg[1]), _vertices.size()):
					return _error("seg %d 顶点越界" % seg_id)
				var va: Array = topology.vertices[int(seg[0])]
				var vb: Array = topology.vertices[int(seg[1])]
				var ax := float(va[0]) / FRACUNIT
				var ay := float(va[1]) / FRACUNIT
				var dx := float(vb[0]) / FRACUNIT - ax
				var dy := float(vb[1]) / FRACUNIT - ay
				if dx * dx + dy * dy > EPSILON * EPSILON:
					polygon = _clip64(polygon, ax, ay, dx, dy)
			var area := 0.0
			for i in range(2, polygon.size() - 2, 2):
				# 使用局部原点，避免大坐标叉积相减把零面积叶放大成假薄片。
				area += (polygon[i] - polygon[0]) * (polygon[i + 3] - polygon[1]) - (polygon[i + 1] - polygon[1]) * (polygon[i + 2] - polygon[0])
			if polygon.size() < 6 or absf(area) <= EPSILON:
				# 原版节点也可含单 seg、共线/空 BSP 叶；无面积叶不产生地面。
				diagnostics.append({"kind": "zero_area_subsector", "subsector": sub_id, "sector": sector})
				continue
			var points := PackedVector2Array()
			for i in range(0, polygon.size(), 2):
				points.append(Vector2(polygon[i], polygon[i + 1]))
			_floor_polygons[sector].append({"subsector": sub_id, "polygon": points})
		else:
			if not _index(child, nodes.size()):
				return _error("BSP node %d 越界" % child)
			var node: Array = nodes[child]
			var dx := float(node[2]) / FRACUNIT
			var dy := float(node[3]) / FRACUNIT
			if dx == 0.0 and dy == 0.0:
				return _error("BSP node %d 零长度分割线" % child)
			for side in 2:
				var sign_value := 1.0 if side == 0 else -1.0
				queue.append({"child": int(node[4 + side]), "polygon": _clip64(polygon, float(node[0]) / FRACUNIT, float(node[1]) / FRACUNIT, dx * sign_value, dy * sign_value)})
	if visited_subsectors != subsectors.size():
		return _error("BSP 存在未引用 subsector")
	return {"ok": true, "subsectors": visited_subsectors}

func _clip64(polygon: PackedFloat64Array, ox: float, oy: float, dx: float, dy: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if polygon.is_empty():
		return out
	var px := polygon[-2]
	var py := polygon[-1]
	var pd := dx * (py - oy) - dy * (px - ox)
	for i in range(0, polygon.size(), 2):
		var x := polygon[i]
		var y := polygon[i + 1]
		var distance := dx * (y - oy) - dy * (x - ox)
		if (distance <= 0.0) != (pd <= 0.0):
			var t := pd / (pd - distance)
			_append64(out, px + (x - px) * t, py + (y - py) * t)
		if distance <= 0.0:
			_append64(out, x, y)
		px = x
		py = y
		pd = distance
	if out.size() > 2 and absf(out[0] - out[-2]) < EPSILON and absf(out[1] - out[-1]) < EPSILON:
		out.resize(out.size() - 2)
	return out

func _append64(polygon: PackedFloat64Array, x: float, y: float) -> void:
	if polygon.is_empty() or absf(polygon[-2] - x) >= EPSILON or absf(polygon[-1] - y) >= EPSILON:
		polygon.append(x)
		polygon.append(y)

func _row(frame: Dictionary, name: String, index: int) -> PackedInt64Array:
	var section: Dictionary = frame.sections[name]
	var offset := int(section.word_offset) + index * int(section.stride_words)
	var words: PackedInt64Array = frame.words
	return words.slice(offset, offset + int(section.stride_words))

func _translated(frame: Dictionary, name: String, index: int) -> int:
	var section: Dictionary = frame.sections[name]
	if index < 0 or index >= int(section.count):
		return -1
	return int(frame.words[int(section.word_offset) + index])

func _section(frame: Dictionary, name: String) -> PackedInt64Array:
	if frame.is_empty():
		return PackedInt64Array()
	var section: Dictionary = frame.sections[name]
	var start := int(section.word_offset)
	var words: PackedInt64Array = frame.words
	return words.slice(start, start + int(section.count) * int(section.stride_words))

func _changed_rows(a: PackedInt64Array, b: PackedInt64Array, stride: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	if a == b:
		return result
	# 稀疏滚动 side / ML_MAPPED 变化先以 native PackedArray 比较跳过64行块。
	# 不为每个 sector/side 构造行字典或 slice。
	var block_size := stride * 64
	for block in range(0, a.size(), block_size):
		var end := mini(block + block_size, a.size())
		if a.slice(block, end) == b.slice(block, end):
			continue
		for row in range(block, end, stride):
			for field in stride:
				if a[row + field] != b[row + field]:
					result.append(row / stride)
					break
	return result

func _depend(table: Dictionary, resource: int, consumer: int) -> void:
	if not table.has(resource):
		table[resource] = {}
	table[resource][consumer] = true

func apply_frame(frame: Dictionary) -> Dictionary:
	updated_surfaces = 0
	height_changed = false
	if str(frame.get("session_epoch", "")) != _session_epoch or str(frame.get("world_epoch", "")) != _world_epoch:
		return _error("表现帧属于不同地图/会话代次")
	if not frame.get("world_valid", false):
		visible = false
		current_frame = {}
		lighting.reset()
		return {"ok": true, "world_valid": false}
	for key in ["sectors", "sides", "lines"]:
		if int(frame.sections[key].count) != topology[key].size():
			return _error("表现帧 " + key + " 数量与拓扑不符")
	var dirty_floors: Dictionary = {}
	var dirty_sides: Dictionary = {}
	var dirty_lights := PackedInt32Array()
	var first := current_frame.is_empty()
	var sectors := _section(frame, "sectors")
	var sides := _section(frame, "sides")
	var lines := _section(frame, "lines")
	var textures := _section(frame, "texture_translation")
	var flats := _section(frame, "flat_translation")
	if first:
		height_changed = true
		for sector_id in topology.sectors.size():
			dirty_floors[sector_id] = true
		for side_id in _side_lines:
			dirty_sides[side_id] = true
	else:
		if textures.size() != _texture_translation.size() or flats.size() != _flat_translation.size():
			return _error("同世界动画映射数量变化")
		for sector_id in _changed_rows(sectors, _sectors, 9):
			var offset := sector_id * 9
			var moved := sectors[offset] != _sectors[offset] or sectors[offset + 1] != _sectors[offset + 1]
			if moved:
				height_changed = true
				dirty_floors[sector_id] = true
			if sectors[offset + 3] != _sectors[offset + 3]:
				dirty_floors[sector_id] = true
			if moved or sectors[offset + 4] != _sectors[offset + 4]:
				for side_id in _sector_sides[sector_id]:
					dirty_sides[side_id] = true
			if sectors[offset + 2] != _sectors[offset + 2]:
				dirty_lights.append(sector_id)
		for side_id in _changed_rows(sides, _sides, 5):
			if _side_lines.has(side_id):
				dirty_sides[side_id] = true
		for i in _changed_rows(lines, _lines, 3):
			# ML_MAPPED 等观察位不影响 mesh；只消费真实 UV pegging 位。
			if (lines[i * 3] & 24) != (_lines[i * 3] & 24):
				for side_id in [int(topology.lines[i][5]), int(topology.lines[i][6])]:
					if side_id != 65535:
						dirty_sides[side_id] = true
		for i in _changed_rows(textures, _texture_translation, 1):
			if not _texture_sides.has(i):
				continue
			var old_size: Dictionary = resource_cache.directory.textures[_texture_translation[i]]
			var new_size: Dictionary = resource_cache.directory.textures[textures[i]]
			if old_size.width == new_size.width and old_size.height == new_size.height:
				# 动画尺寸不变时仅切共享材质，墙顶点、UV、裁切均保持原义。
				if _texture_materials.has(i):
					var decoded: Dictionary = resource_cache.texture(textures[i])
					if not decoded.get("ok", false):
						return decoded
					for material in _texture_materials[i]:
						material.set_surface(decoded)
						updated_surfaces += 1
			else:
				for consumer in _texture_sides[i]:
					dirty_sides[consumer] = true
		for i in _changed_rows(flats, _flat_translation, 1):
			if not _flat_sectors.has(i):
				continue
			var decoded: Dictionary = resource_cache.flat(flats[i])
			if not decoded.get("ok", false):
				return decoded
			for consumer in _flat_sectors[i]:
				if sectors[int(consumer) * 9 + 3] == i and _floor_nodes.has(consumer):
					_floor_nodes[consumer].material_override.set_surface(decoded)
					updated_surfaces += 1
	_sectors = sectors
	_sides = sides
	_lines = lines
	_texture_translation = textures
	_flat_translation = flats
	current_frame = frame
	if height_changed:
		# 灯光变化不重算包围盒；八个角点包含当前墙顶高度，动态更新不累积。
		height_bounds = Vector2(float(sectors[0]), float(sectors[1])) / FRACUNIT
		for i in topology.sectors.size():
			height_bounds.x = minf(height_bounds.x, float(sectors[i * 9]) / FRACUNIT)
			height_bounds.y = maxf(height_bounds.y, float(sectors[i * 9 + 1]) / FRACUNIT)
		geometry_points.clear()
		for x in [bounds.position.x, bounds.end.x]:
			for y in [bounds.position.y, bounds.end.y]:
				for z in [height_bounds.x, height_bounds.y]:
					geometry_points.append(_world(Vector2(x, y), z))
	# 光照是 sector 自身材质状态，邻接侧墙属于另一sector，不随之变暗。
	for sector_id in dirty_lights:
		var shade := clampf(float(sectors[sector_id * 9 + 2]) / 255.0, 0.0, 1.0)
		var color := Color(shade, shade, shade)
		for material in _sector_materials[sector_id].values():
			material.albedo_color = color
			updated_surfaces += 1
	for sector_id in dirty_floors:
		var result := _update_floor(sector_id)
		if not result.ok:
			return result
	for side_id in dirty_sides:
		var result := _update_side(side_id)
		if not result.ok:
			return result
	visible = true
	return {"ok": true, "updated_surfaces": updated_surfaces, "floor_sectors": _floor_nodes.size(), "wall_sides": _wall_nodes.size(), "diagnostics": diagnostics}

func _material(decoded: Dictionary, light: int, sector_id: int, logical_texture: int = -1, two_faces: bool = false) -> ShaderMaterial:
	var key := "floor" if logical_texture < 0 else "%d:%d" % [logical_texture, int(two_faces)]
	var sector_materials: Dictionary = _sector_materials[sector_id]
	if sector_materials.has(key):
		var existing: ShaderMaterial = sector_materials[key]
		existing.set_surface(decoded)
		return existing
	var material := WORLD_MATERIAL.new(readability.texture, logical_texture >= 0, two_faces, lighting.texture)
	material.set_surface(decoded)
	var shade := clampf(float(light) / 255.0, 0.0, 1.0)
	material.albedo_color = Color(shade, shade, shade)
	sector_materials[key] = material
	if logical_texture >= 0:
		if not _texture_materials.has(logical_texture):
			_texture_materials[logical_texture] = []
		_texture_materials[logical_texture].append(material)
	return material

func _set_mesh(instance: MeshInstance3D, points: PackedVector3Array, uv: PackedVector2Array, indices: PackedInt32Array, material: Material, wall_normal: Vector3 = Vector3.ZERO, wall_data: Vector2 = Vector2.ZERO) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	if wall_normal != Vector3.ZERO:
		# 静态墙属性随四顶点上传，避免大图耗尽宿主的 instance uniform 容量。
		var normals := PackedVector3Array()
		normals.resize(points.size())
		normals.fill(wall_normal)
		var data := PackedVector2Array()
		data.resize(points.size())
		data.fill(wall_data)
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV2] = data
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	updated_surfaces += 1

func _update_floor(sector_id: int) -> Dictionary:
	var sector_offset := sector_id * 9
	var floorpic := _sectors[sector_offset + 3]
	_depend(_flat_sectors, floorpic, sector_id)
	var flat_id := _flat_translation[floorpic]
	var resource: Dictionary = resource_cache.flat(flat_id)
	if not resource.get("ok", false):
		return _error("sector %d: %s" % [sector_id, resource.get("error", "flat 解码失败")])
	var instance: MeshInstance3D = _floor_nodes.get(sector_id)
	if instance != null:
		# 平面拓扑在 world_epoch 内不变；高度只移动节点，灯光/动画只改材质。
		instance.visible = _sector_seen(sector_id)
		instance.position.y = float(_sectors[sector_offset]) / FRACUNIT
		instance.material_override = _material(resource, _sectors[sector_offset + 2], sector_id)
		updated_surfaces += 1
		return {"ok": true}
	var points := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for item in _floor_polygons[sector_id]:
		var polygon: PackedVector2Array = item.polygon
		# 半平面交始终为凸多边形；扇形三角化避免通用 ear clipping
		# 在大坐标、很小有效三角上发生浮点面积抵消。
		var triangles := PackedInt32Array()
		for i in range(1, polygon.size() - 1):
			if absf((polygon[i] - polygon[0]).cross(polygon[i + 1] - polygon[0])) > EPSILON:
				triangles.append_array(PackedInt32Array([0, i, i + 1]))
		if triangles.is_empty():
			return _error("subsector %d 三角化失败" % int(item.subsector))
		var base := points.size()
		for p in polygon:
			points.append(_world(p, 0.0))
			uv.append(Vector2(p.x, -p.y) / 64.0)
		for i in range(0, triangles.size(), 3):
			var a := base + triangles[i]
			var b := base + triangles[i + 1]
			var c := base + triangles[i + 2]
			if (points[b] - points[a]).cross(points[c] - points[a]).y > 0:
				indices.append_array(PackedInt32Array([a, c, b]))
			else:
				indices.append_array(PackedInt32Array([a, b, c]))
	if points.is_empty():
		return {"ok": true}
	if instance == null:
		instance = MeshInstance3D.new()
		instance.name = "Floor_%d" % sector_id
		add_child(instance)
		_floor_nodes[sector_id] = instance
	instance.position.y = float(_sectors[sector_offset]) / FRACUNIT
	_set_mesh(instance, points, uv, indices, _material(resource, _sectors[sector_offset + 2], sector_id))
	instance.visible = _sector_seen(sector_id)
	return {"ok": true}

func _update_side(side_id: int) -> Dictionary:
	var line_id := int(_side_lines[side_id])
	var line: Array = topology.lines[line_id]
	var back := bool(_side_back[side_id])
	var sector_id := int(topology.sides[side_id][0])
	var sector := sector_id * 9
	var side := side_id * 5
	for field in range(2, 5):
		_depend(_texture_sides, _sides[side + field], side_id)
	var other_id := int(line[5 if back else 6])
	var protects_door := door_sectors.has(sector_id) or (other_id != 65535 and door_sectors.has(int(topology.sides[other_id][0])))
	var front_floor := float(_sectors[sector]) / FRACUNIT
	var front_ceiling := float(_sectors[sector + 1]) / FRACUNIT
	var a := _vertices[int(line[1 if back else 0])]
	var b := _vertices[int(line[0 if back else 1])]
	var flags := _lines[line_id * 3]
	var specs: Array = []
	var has_height_edge := false
	if other_id == 65535:
		if _sides[side + 4] != 0:
			specs.append({"kind": "middle", "texture": _sides[side + 4], "bottom": front_floor, "top": front_ceiling, "anchor": front_floor if flags & 16 else front_ceiling, "add_height": (flags & 16) != 0})
	else:
		var other := int(topology.sides[other_id][0]) * 9
		var other_floor := float(_sectors[other]) / FRACUNIT
		var other_ceiling := float(_sectors[other + 1]) / FRACUNIT
		has_height_edge = other_floor - front_floor > 24.0 and other_floor <= front_ceiling
		var both_sky: bool = _sectors[sector + 4] == current_frame.words[15] and _sectors[other + 4] == current_frame.words[15]
		var wall_top := other_ceiling if both_sky else front_ceiling
		if other_ceiling < wall_top and _sides[side + 2] != 0:
			specs.append({"kind": "upper", "texture": _sides[side + 2], "bottom": maxf(other_ceiling, front_floor), "top": wall_top, "anchor": wall_top if flags & 8 else other_ceiling, "add_height": (flags & 8) == 0})
		if other_floor > front_floor and _sides[side + 3] != 0:
			specs.append({"kind": "lower", "texture": _sides[side + 3], "bottom": front_floor, "top": minf(other_floor, front_ceiling), "anchor": wall_top if flags & 16 else other_floor, "add_height": false})
		if _sides[side + 4] != 0:
			var bottom := maxf(front_floor, other_floor)
			var top := minf(front_ceiling, other_ceiling)
			specs.append({"kind": "masked", "texture": _sides[side + 4], "bottom": bottom, "top": top, "anchor": bottom if flags & 16 else top, "add_height": (flags & 16) != 0})
	var nodes: Dictionary = _wall_nodes.get(side_id, {})
	for instance in nodes.values():
		instance.visible = false
		instance.set_meta("has_span", false)
	for spec in specs:
		if spec.top <= spec.bottom or a.distance_squared_to(b) <= EPSILON * EPSILON:
			continue
		var texture_id := _texture_translation[int(spec.texture)]
		var resource: Dictionary = resource_cache.texture(texture_id)
		if not resource.get("ok", false):
			return _error("line %d / side %d: %s" % [line_id, side_id, resource.get("error", "texture 解码失败")])
		var width := float(resource.width)
		var height := float(resource.height)
		# 普通墙 pegging 使用原始纹理逻辑高度；masked 使用已翻译纹理。
		var anchor_height := height if spec.kind == "masked" else float(resource_cache.directory.textures[int(spec.texture)].height)
		var anchor := float(spec.anchor) + (anchor_height if spec.add_height else 0.0) + float(_sides[side + 1]) / FRACUNIT
		var bottom := float(spec.bottom)
		var top := float(spec.top)
		if spec.kind == "masked":
			bottom = maxf(bottom, anchor - height)
			top = minf(top, anchor)
		if top <= bottom:
			continue
		var u0 := float(_sides[side]) / FRACUNIT / width
		var u1 := u0 + a.distance_to(b) / width
		var v0 := (anchor - bottom) / height
		var v1 := (anchor - top) / height
		var instance: MeshInstance3D = nodes.get(spec.kind)
		# upper 包括已消耗 special 的门体/门楣，始终保留，避免把关门显示为通路。
		var presentation_flags := int(protects_door or spec.kind == "upper") | (2 if spec.kind == "lower" and has_height_edge else 0)
		var geometry_key := PackedFloat64Array([bottom, top, anchor, width, height, float(_sides[side]), float(presentation_flags)])
		if instance == null:
			instance = MeshInstance3D.new()
			instance.name = "Wall_%d_%d_%s" % [line_id, side_id, spec.kind]
			add_child(instance)
			nodes[spec.kind] = instance
		instance.set_meta("has_span", true)
		instance.visible = _side_seen(side_id)
		var normal := Vector3(-(b.y - a.y), 0.0, -(b.x - a.x)).normalized()
		var material := _material(resource, _sectors[sector + 2], sector_id, int(spec.texture), other_id == 65535)
		if instance.get_meta("geometry_key", PackedFloat64Array()) != geometry_key:
			_set_mesh(instance, PackedVector3Array([_world(a, bottom), _world(b, bottom), _world(b, top), _world(a, top)]), PackedVector2Array([Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1)]), PackedInt32Array([0, 2, 1, 0, 3, 2]), material, normal, Vector2(top, float(presentation_flags)))
			instance.set_meta("geometry_key", geometry_key)
		else:
			instance.material_override = material
			updated_surfaces += 1
		# 动画实际纹理可由当前 translation[logical_texture] 取得，避免缓存旧映射。
		instance.set_meta("presentation", {"line": line_id, "side": side_id, "kind": spec.kind, "bottom": bottom, "top": top, "anchor": anchor, "logical_texture": int(spec.texture)})
	_wall_nodes[side_id] = nodes
	return {"ok": true}
