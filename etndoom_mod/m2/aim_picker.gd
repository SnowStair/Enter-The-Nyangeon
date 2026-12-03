extends RefCounted
## 只读显示射线拾取：不创建物理体，也不把拾取结果当成原生命中判定。

const EPSILON := 0.0001
const SPRITE_MATERIAL := preload("sprite_lighting_material.gd")
var _world_id := 0
var _epoch := ""
var _child_count := -1
var _observed_world: WeakRef
var _tree_dirty := true
var _tree: Dictionary = {}
var _images: Dictionary = {}
var _cached_resources: RefCounted
var last_statistics: Dictionary = {}

func clear() -> void:
	if _observed_world != null:
		var observed := _observed_world.get_ref() as Node3D
		if observed != null and observed.child_order_changed.is_connected(_invalidate_tree):
			observed.child_order_changed.disconnect(_invalidate_tree)
	_observed_world = null
	_tree_dirty = true
	_tree = {}
	_images.clear()
	_cached_resources = null
	_world_id = 0
	_epoch = ""
	_child_count = -1
	last_statistics = {}

func pick(camera: Camera3D, viewport_point: Vector2, world: Node3D, entities: Node3D) -> Dictionary:
	if camera == null or world == null or entities == null or not viewport_point.is_finite():
		return {"ok": false}
	if not Rect2(Vector2.ZERO, Vector2(camera.get_viewport().size)).has_point(viewport_point):
		return {"ok": false}
	var started := Time.get_ticks_usec()
	_ensure_tree(world)
	var origin := camera.project_ray_origin(viewport_point)
	var direction := camera.project_ray_normal(viewport_point).normalized()
	var best: Dictionary = {"ok": false, "distance": camera.far}
	last_statistics = {"surfaces": 0, "entities": 0, "mesh_builds": 0, "usec": 0}
	if not _tree.is_empty() and world.is_visible_in_tree():
		var pending: Array[Dictionary] = [_tree]
		while not pending.is_empty():
			var branch: Dictionary = pending.pop_back()
			if _xz_distance(origin, direction, branch.minimum, branch.maximum, float(best.distance)) < 0.0:
				continue
			if branch.has("surfaces"):
				for surface in branch.surfaces:
					var hit := _surface_hit(surface, origin, direction, float(best.distance), world)
					if hit.get("ok", false): best = hit
			else:
				var left: Dictionary = branch.left
				var right: Dictionary = branch.right
				var dl := _xz_distance(origin, direction, left.minimum, left.maximum, float(best.distance))
				var dr := _xz_distance(origin, direction, right.minimum, right.maximum, float(best.distance))
				if dl >= 0.0 and dr >= 0.0:
					pending.append(right if dl < dr else left)
					pending.append(left if dl < dr else right)
				elif dl >= 0.0: pending.append(left)
				elif dr >= 0.0: pending.append(right)
	if entities.is_visible_in_tree():
		for record in entities.registry.values():
			if int(record.id) == int(entities.player_id): continue
			if not is_instance_valid(record.node): continue
			var node: MeshInstance3D = record.node
			if not node.is_visible_in_tree() or node.mesh == null: continue
			last_statistics.entities += 1
			var hit := _entity_hit(record, origin, direction, float(best.distance))
			if hit.get("ok", false): best = hit
	last_statistics.usec = Time.get_ticks_usec() - started
	return best

func _invalidate_tree() -> void:
	_tree_dirty = true

func prepare(world: Node3D) -> void:
	# 装图阶段完成静态索引，避免首次移动鼠标承担全图建树成本。
	_ensure_tree(world)

func _ensure_tree(world: Node3D) -> void:
	var epoch := str(world.get("_session_epoch")) + ":" + str(world.get("_world_epoch"))
	if not _tree_dirty and _world_id == world.get_instance_id() and epoch == _epoch and _child_count == world.get_child_count():
		return
	clear()
	_observed_world = weakref(world)
	world.child_order_changed.connect(_invalidate_tree)
	_tree_dirty = false
	_world_id = world.get_instance_id()
	_epoch = epoch
	_child_count = world.get_child_count()
	_cached_resources = world.resource_cache
	if _cached_resources != null:
		for resource in _cached_resources.decoded.values():
			if resource.has("image") and resource.has("texture"):
				_images[resource.texture.get_instance_id()] = {"texture": resource.texture, "image": resource.image}
	var surfaces: Array = []
	for node in world.get_children():
		if not node is MeshInstance3D: continue
		# world_epoch 内地图XZ拓扑不变；升降平台仅移动Y，墙重建仅改变高度。
		# 子节点增删仍需重建，即使替换前后的节点总数相同。
		var box: AABB
		if node.mesh != null:
			box = node.global_transform * node.mesh.get_aabb()
		else:
			# 尚未形成可见span的节点也保留席位，之后赋mesh不依赖子节点数改变。
			# 此时没有局部几何可求包围盒，使用固定地图范围作为保守上界。
			var map_bounds: Rect2 = world.bounds
			box = world.global_transform * AABB(Vector3(map_bounds.position.x, 0.0, -map_bounds.end.y),
				Vector3(map_bounds.size.x, 0.0, map_bounds.size.y))
		var minimum := Vector2(box.position.x, box.position.z)
		var maximum := Vector2(box.end.x, box.end.z)
		surfaces.append({"node": node, "minimum": minimum, "maximum": maximum,
			"center": (minimum + maximum) * 0.5, "mesh": null, "triangles": null})
	if not surfaces.is_empty(): _tree = _build_branch(surfaces)

func _build_branch(surfaces: Array) -> Dictionary:
	var minimum: Vector2 = surfaces[0].minimum
	var maximum: Vector2 = surfaces[0].maximum
	for surface in surfaces:
		minimum = minimum.min(surface.minimum)
		maximum = maximum.max(surface.maximum)
	var result := {"minimum": minimum, "maximum": maximum}
	if surfaces.size() <= 8:
		result.surfaces = surfaces
	else:
		var axis := 0 if maximum.x - minimum.x >= maximum.y - minimum.y else 1
		surfaces.sort_custom(func(a: Dictionary, b: Dictionary): return a.center[axis] < b.center[axis])
		var middle := surfaces.size() / 2
		result.left = _build_branch(surfaces.slice(0, middle))
		result.right = _build_branch(surfaces.slice(middle))
	return result

static func _xz_distance(origin: Vector3, direction: Vector3, minimum: Vector2, maximum: Vector2, limit: float) -> float:
	var lower := 0.0
	var upper := limit
	for axis in 2:
		var value := origin.x if axis == 0 else origin.z
		var step := direction.x if axis == 0 else direction.z
		if absf(step) <= EPSILON:
			if value < minimum[axis] - EPSILON or value > maximum[axis] + EPSILON: return -1.0
		else:
			var a: float = (minimum[axis] - EPSILON - value) / step
			var b: float = (maximum[axis] + EPSILON - value) / step
			lower = maxf(lower, minf(a, b))
			upper = minf(upper, maxf(a, b))
			if upper < lower: return -1.0
	return lower

func _surface_hit(surface: Dictionary, origin: Vector3, direction: Vector3, limit: float, world: Node3D) -> Dictionary:
	if not is_instance_valid(surface.node): return {"ok": false}
	var node: MeshInstance3D = surface.node
	if not node.is_visible_in_tree() or node.mesh == null: return {"ok": false}
	if _xz_distance(origin, direction, surface.minimum, surface.maximum, limit) < 0.0: return {"ok": false}
	last_statistics.surfaces += 1
	var inverse := node.global_transform.affine_inverse()
	var local_origin := inverse * origin
	var local_direction := inverse.basis * direction
	if node.mesh.get_aabb().grow(EPSILON).intersects_ray(local_origin, local_direction) == null:
		return {"ok": false}
	if surface.mesh != node.mesh:
		surface.mesh = node.mesh
		surface.triangles = node.mesh.generate_triangle_mesh()
		surface.arrays = node.mesh.surface_get_arrays(0)
		last_statistics.mesh_builds += 1
	var collision: Dictionary = surface.triangles.intersect_ray(local_origin, local_direction)
	if collision.is_empty(): return {"ok": false}
	var local_point: Vector3 = collision.position
	var position: Vector3 = node.global_transform * local_point
	var distance := (position - origin).dot(direction)
	if distance < 0.0 or distance >= limit: return {"ok": false}
	var presentation: Dictionary = node.get_meta("presentation", {})
	if presentation.is_empty():
		# 原地面是向上单面；射线从下方命中的背面不接受。
		if direction.y >= -EPSILON: return {"ok": false}
		return {"ok": true, "world": position, "kind": "floor", "distance": distance}
	var arrays: Array = surface.arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var data: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var material: ShaderMaterial = node.material_override
	var normal := (node.global_basis.inverse().transposed() * normals[0]).normalized()
	# Godot按顺时针判正面，不能把为剖切提供的NORMAL方向当成背剔除依据。
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var face_front := -(vertices[indices[1]] - vertices[indices[0]]).cross(vertices[indices[2]] - vertices[indices[0]])
	if not bool(material.get_shader_parameter("two_faces")) and face_front.dot(local_direction) >= 0.0:
		return {"ok": false}
	if cutaway_hides(position, normal, int(round(data[0].y)), world.readability):
		return {"ok": false}
	var edge := vertices[1] - vertices[0]
	var horizontal := (local_point - vertices[0]).dot(edge) / edge.length_squared()
	var vertical := (local_point.y - vertices[0].y) / (vertices[2].y - vertices[0].y)
	var uv := Vector2(lerpf(uvs[0].x, uvs[1].x, horizontal), lerpf(uvs[0].y, uvs[2].y, vertical))
	if not _opaque(material.albedo_texture, uv, true): return {"ok": false}
	return {"ok": true, "world": position, "kind": "wall", "distance": distance,
		"line": presentation.get("line", -1), "side": presentation.get("side", -1)}

static func cutaway_hides(position: Vector3, normal: Vector3, flags: int, state: RefCounted) -> bool:
	if state == null or not state.enabled or not state.cutaway or (flags & 1) != 0: return false
	var player: Vector3 = state.player_position
	var toward: Vector3 = state.toward_camera
	if position.y <= player.y + 32.0: return false
	var anchor := player + Vector3(0, 28, 0)
	var delta := position - anchor
	var along := delta.dot(toward)
	var facing := normal.dot(toward)
	if along <= 0.0 or absf(facing) <= 0.0001 or normal.dot(anchor - position) * signf(facing) > -1.0:
		return false
	return (delta - toward * along).length_squared() < 6400.0

func _entity_hit(record: RefCounted, origin: Vector3, direction: Vector3, limit: float) -> Dictionary:
	var node: MeshInstance3D = record.node
	var quad := node.mesh as QuadMesh
	if quad == null: return {"ok": false}
	var inverse := node.global_transform.affine_inverse()
	var start := inverse * origin
	var ray := inverse.basis * direction
	# 实体保持单面竖直billboard；先过平面再检查透明图元边界。
	if ray.z >= -EPSILON: return {"ok": false}
	var distance := (quad.center_offset.z - start.z) / ray.z
	if distance < 0.0 or distance >= limit: return {"ok": false}
	var point := start + ray * distance
	var corner := Vector2(quad.center_offset.x, quad.center_offset.y) - quad.size * 0.5
	var fraction := (Vector2(point.x, point.y) - corner) / quad.size
	if fraction.x < 0.0 or fraction.x >= 1.0 or fraction.y < 0.0 or fraction.y >= 1.0: return {"ok": false}
	var material := node.material_override
	var uv := Vector2(fraction.x, 1.0 - fraction.y)
	if material is SPRITE_MATERIAL:
		if material.mirrored:
			uv.x = 1.0 - uv.x
	elif material is StandardMaterial3D:
		uv = uv * Vector2(material.uv1_scale.x, material.uv1_scale.y) + Vector2(material.uv1_offset.x, material.uv1_offset.y)
	else:
		return {"ok": false}
	if not _opaque(material.albedo_texture, uv, false): return {"ok": false}
	return {"ok": true, "world": node.global_transform * point, "kind": "entity", "entity_id": int(record.id), "distance": distance}

func _opaque(texture: Texture2D, uv: Vector2, repeat_uv: bool) -> bool:
	if texture == null: return false
	var key := texture.get_instance_id()
	if not _images.has(key):
		# 新动画资源通常已在CPU缓存；只在新纹理首次被拾取时查找，不逐tic读GPU。
		if _cached_resources != null:
			for resource in _cached_resources.decoded.values():
				if resource.get("texture") == texture:
					_images[key] = {"texture": texture, "image": resource.image}
					break
		if not _images.has(key): _images[key] = {"texture": texture, "image": texture.get_image()}
	var image: Image = _images[key].image
	if image == null or image.is_empty(): return false
	if repeat_uv: uv = Vector2(fposmod(uv.x, 1.0), fposmod(uv.y, 1.0))
	var x := clampi(int(floor(uv.x * image.get_width())), 0, image.get_width() - 1)
	var y := clampi(int(floor(uv.y * image.get_height())), 0, image.get_height() - 1)
	return image.get_pixel(x, y).a >= 0.5
