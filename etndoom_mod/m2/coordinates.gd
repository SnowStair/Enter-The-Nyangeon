extends RefCounted
## 规则位置始终来自内核；Godot 只把 Doom (x,y,z) 映射成 (x,z,-y)。

const FRACUNIT := 65536.0
const BAM_TURN := 4294967296.0
const BAM_MASK := 0xffffffff
const A := 1.0 / sqrt(2.0)
const B := 0.5

static func raw_to_world(x: int, y: int, z: int) -> Vector3:
	return Vector3(float(x) / FRACUNIT, float(z) / FRACUNIT, -float(y) / FRACUNIT)

static func world_to_doom(point: Vector3) -> Vector3:
	return Vector3(point.x, -point.z, point.y)

static func world(logical: Vector2, height: float = 0.0) -> Vector3:
	return Vector3(logical.x, height, logical.y)

static func project(point: PackedFloat64Array, origin := PackedFloat64Array([0.0, 0.0])) -> PackedFloat64Array:
	# double 解析参照；不能再次应用到 Camera3D 已投影的画面上。
	return PackedFloat64Array([origin[0] + (point[0] - point[1]) * A, origin[1] + (point[0] + point[1]) * B - point[2] * A])

static func unproject(point: PackedFloat64Array, height: float, origin := PackedFloat64Array([0.0, 0.0])) -> PackedFloat64Array:
	var horizontal := (point[0] - origin[0]) / A
	var vertical := (point[1] - origin[1] + height * A) / B
	return PackedFloat64Array([(horizontal + vertical) * 0.5, (vertical - horizontal) * 0.5, height])

static func radians_to_bam(angle: float) -> int:
	return int(floor(fposmod(angle, TAU) / TAU * BAM_TURN + 0.5)) & BAM_MASK

static func bam_to_radians(angle: int) -> float:
	return float(angle & BAM_MASK) / BAM_TURN * TAU

static func viewport_point_from_rect(point: Vector2, display_rect: Rect2, viewport_size: Vector2) -> Dictionary:
	# point 与 display_rect 必须处于同一 Control 坐标系。rect 只含实际图像，不含黑边/UI。
	# InputEvent.position 已在该 Control/Viewport 坐标系时，不再撤销窗口 stretch。
	if display_rect.size.x <= 0.0 or display_rect.size.y <= 0.0 or viewport_size.x <= 0.0 or viewport_size.y <= 0.0 or not display_rect.has_point(point):
		return {"ok": false}
	return {"ok": true, "point": (point - display_rect.position) / display_rect.size * viewport_size}

static func aim_on_plane(camera: Camera3D, viewport_point: Vector2, raw_x: int, raw_y: int, raw_z: int, deadzone_mu: float = 2.0) -> Dictionary:
	if camera == null or not camera.is_inside_tree() or not viewport_point.is_finite():
		return {"ok": false}
	var viewport_size := camera.get_viewport().get_visible_rect().size
	if not Rect2(Vector2.ZERO, viewport_size).has_point(viewport_point):
		return {"ok": false}
	var ray_origin := camera.project_ray_origin(viewport_point)
	var ray_direction := camera.project_ray_normal(viewport_point)
	if absf(ray_direction.y) < 0.000001:
		return {"ok": false}
	var distance := (float(raw_z) / FRACUNIT - ray_origin.y) / ray_direction.y
	if not is_finite(distance) or distance < 0.0:
		return {"ok": false}
	var target := ray_origin + ray_direction * distance
	return aim_at_world(target, raw_x, raw_y, deadzone_mu)

static func aim_at_world(target: Vector3, raw_x: int, raw_y: int, deadzone_mu: float = 2.0) -> Dictionary:
	# 显示表面只提供朝向点；规则起点及最终命中仍由内核决定。
	if not target.is_finite():
		return {"ok": false}
	var dx := float(target.x) - float(raw_x) / FRACUNIT
	var dy := -float(target.z) - float(raw_y) / FRACUNIT
	if dx * dx + dy * dy <= deadzone_mu * deadzone_mu:
		return {"ok": false}
	return {"ok": true, "world": target, "target_bam": radians_to_bam(atan2(dy, dx))}
