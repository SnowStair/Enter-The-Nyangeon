extends RefCounted
## SPDX-License-Identifier: GPL-2.0-or-later
## 基于 IsoDoom（joepadmiraal/isodoom）的 FogOfWar.cs 适配；许可文本随包保留。
## 来源：https://github.com/joepadmiraal/isodoom/blob/a61389758d296912eb224e37a7c0d53f4fa3f3a3/src/Render/FogOfWar.cs
## 修改日期：2026-11-29。纯只读 0.2.x 表现帧；独立探索集合，不写 ML_MAPPED；不通过边界自动发现对侧；
## 使用 double 地图坐标、迭代 BSP 与独立存档恢复。不作为攻击、AI 或通行视线。

const FRACUNIT := 65536.0
const COLUMNS := 4096
const COLUMN_MASK := COLUMNS - 1
const SUBSECTOR_BIT := 0x80000000
const ML_MAPPED := 256
const CHECK_COORD := [[3, 0, 2, 1], [3, 0, 2, 0], [3, 1, 2, 0], [0, 0, 0, 0], [2, 0, 2, 1], [0, 0, 0, 0], [3, 1, 3, 0], [0, 0, 0, 0], [2, 0, 3, 1], [2, 1, 3, 1], [2, 1, 3, 0]]

var seen_sectors := PackedByteArray()
var visible_sectors := PackedByteArray()
var revision := 0
var seen_count := 0
var visible_count := 0
var last_usec := 0
var visited_subsectors := 0
var tested_segs := 0
var _vertices := PackedFloat64Array()
var _nodes := PackedFloat64Array()
var _children := PackedInt64Array()
var _segs := PackedInt32Array()
var _subsectors := PackedInt32Array()
var _line_sectors := PackedInt32Array()
var _next := PackedInt32Array()
var _fresh_columns := PackedInt32Array()
var _words := PackedInt64Array()
var _sector_offset := 0
var _sector_stride := 9
var _session_epoch := ""
var _world_epoch := ""
var _view_x := 0.0
var _view_y := 0.0
var _last_raw_x := 0
var _last_raw_y := 0
var _has_update := false
var _ready := false

func clear() -> void:
	seen_sectors.clear()
	visible_sectors.clear()
	_vertices.clear()
	_nodes.clear()
	_children.clear()
	_segs.clear()
	_subsectors.clear()
	_line_sectors.clear()
	_words.clear()
	_next.clear()
	_fresh_columns.clear()
	_session_epoch = ""
	_world_epoch = ""
	_ready = false
	_has_update = false
	revision = 0
	seen_count = 0
	visible_count = 0
	last_usec = 0
	visited_subsectors = 0
	tested_segs = 0

func build(map_data: Dictionary) -> Dictionary:
	clear()
	for key in ["vertices", "lines", "sides", "sectors", "segs", "subsectors", "nodes"]:
		if not map_data.get(key) is Array:
			return _error("地图缺少数组 " + key)
	if not map_data.get("world_valid", false) or int(map_data.get("schema", -1)) != 2:
		return _error("需要有效 schema 2 地图")
	var sector_count: int = map_data.sectors.size()
	if sector_count == 0 or map_data.subsectors.is_empty():
		return _error("地图没有 sector/subsector")
	_session_epoch = str(map_data.get("session_epoch", ""))
	_world_epoch = str(map_data.get("world_epoch", ""))
	seen_sectors.resize(sector_count)
	visible_sectors.resize(sector_count)
	seen_sectors.fill(0)
	visible_sectors.fill(0)
	for vertex in map_data.vertices:
		if not vertex is Array or vertex.size() < 2:
			return _error("无效顶点记录")
		_vertices.append(float(vertex[0]) / FRACUNIT)
		_vertices.append(float(vertex[1]) / FRACUNIT)
	for seg in map_data.segs:
		if not seg is Array or seg.size() < 6:
			return _error("无效 seg 记录")
		if not _valid_index(int(seg[0]), map_data.vertices.size()) or not _valid_index(int(seg[1]), map_data.vertices.size()) or not _valid_index(int(seg[4]), sector_count) or (int(seg[5]) != -1 and not _valid_index(int(seg[5]), sector_count)):
			return _error("seg 顶点/sector 越界")
		_segs.append_array(PackedInt32Array([int(seg[0]), int(seg[1]), int(seg[4]), int(seg[5])]))
	for sub in map_data.subsectors:
		if not sub is Array or sub.size() < 3 or not _valid_index(int(sub[0]), sector_count) or int(sub[1]) < 0 or int(sub[2]) < 0 or int(sub[1]) + int(sub[2]) > map_data.segs.size():
			return _error("subsector 范围无效")
		_subsectors.append_array(PackedInt32Array([int(sub[0]), int(sub[1]), int(sub[2])]))
	for node in map_data.nodes:
		if not node is Array or node.size() < 7 or not node[6] is Array or node[6].size() != 8:
			return _error("无效 BSP node 记录")
		if int(node[2]) == 0 and int(node[3]) == 0:
			return _error("BSP 分割线长度为零")
		for i in 4:
			_nodes.append(float(node[i]) / FRACUNIT)
		for value in node[6]:
			_nodes.append(float(value) / FRACUNIT)
		_children.append(int(node[4]))
		_children.append(int(node[5]))
	for line in map_data.lines:
		if not line is Array or line.size() < 7:
			return _error("无效 linedef 记录")
		for side in [int(line[5]), int(line[6])]:
			if side == 65535:
				_line_sectors.append(-1)
			elif not _valid_index(side, map_data.sides.size()) or map_data.sides[side].is_empty() or not _valid_index(int(map_data.sides[side][0]), sector_count):
				return _error("linedef/sidedef sector 越界")
			else:
				_line_sectors.append(int(map_data.sides[side][0]))
	# 预先拒绝越界、环和重复叶；运行遍历因此有严格地图规模上界。
	var queue: Array[int] = [_root()]
	var visited: Dictionary = {}
	var leaves := 0
	while not queue.is_empty():
		var child: int = queue.pop_back()
		if visited.has(child):
			return _error("BSP 重复引用或成环")
		visited[child] = true
		if (child & SUBSECTOR_BIT) != 0:
			if not _valid_index(child & 0x7fffffff, map_data.subsectors.size()):
				return _error("BSP subsector 越界")
			leaves += 1
		elif not _valid_index(child, map_data.nodes.size()):
			return _error("BSP node 越界")
		else:
			queue.append(_children[child * 2])
			queue.append(_children[child * 2 + 1])
	if leaves != map_data.subsectors.size():
		return _error("BSP 存在未引用 subsector")
	_fresh_columns.resize(COLUMNS + 1)
	for column in COLUMNS + 1:
		_fresh_columns[column] = column
	_ready = true
	return {"ok": true, "sectors": sector_count, "subsectors": leaves}

func update(frame: Dictionary, heights_changed: bool = false) -> Dictionary:
	if not _ready:
		return _error("探索图尚未构建")
	if not frame.get("world_valid", false):
		return _result(false, true)
	if (not _session_epoch.is_empty() and str(frame.get("session_epoch", "")) != _session_epoch) or (not _world_epoch.is_empty() and str(frame.get("world_epoch", "")) != _world_epoch):
		return _error("探索状态收到不同会话/世界代次")
	var sections: Dictionary = frame.get("sections", {})
	if not frame.get("words") is PackedInt64Array or not sections.has("player") or not sections.has("sectors"):
		return _error("表现帧缺少 player/sectors")
	_words = frame.words
	var player_offset := int(sections.player.word_offset)
	_sector_offset = int(sections.sectors.word_offset)
	_sector_stride = int(sections.sectors.stride_words)
	if player_offset < 0 or player_offset + 13 > _words.size() or _sector_offset < 0 or _sector_stride < 2 or int(sections.sectors.count) != seen_sectors.size() or _sector_offset + seen_sectors.size() * _sector_stride > _words.size():
		_words = PackedInt64Array()
		return _error("表现帧 player/sectors 越界")
	var raw_x := _words[player_offset + 10]
	var raw_y := _words[player_offset + 11]
	if _has_update and raw_x == _last_raw_x and raw_y == _last_raw_y and not heights_changed:
		_words = PackedInt64Array()
		return _result(false, true)
	var started := Time.get_ticks_usec()
	_last_raw_x = raw_x
	_last_raw_y = raw_y
	_view_x = float(raw_x) / FRACUNIT
	_view_y = float(raw_y) / FRACUNIT
	_next = _fresh_columns.duplicate()
	visible_sectors.fill(0)
	visited_subsectors = 0
	tested_segs = 0
	# 负数工作项代表远侧 bbox 检查，检查必须在近侧遮挡列提交之后执行。
	var stack: Array[int] = [_root()]
	while not stack.is_empty():
		var child: int = stack.pop_back()
		if child < 0:
			var index := -child - 1
			if _check_bbox(index >> 1, index & 1):
				stack.append(_children[index])
		elif (child & SUBSECTOR_BIT) != 0:
			_visit_subsector(child & 0x7fffffff)
		else:
			var side := _point_side(child)
			stack.append(-(child * 2 + (side ^ 1)) - 1)
			stack.append(_children[child * 2 + side])
	# 原生实体的 sector 可用时优先采用；否则用同一 BSP 查玩家叶。
	var own_sector := _player_sector(frame, player_offset)
	visible_sectors[own_sector] = 1
	var changed := false
	visible_count = 0
	for sector in seen_sectors.size():
		if visible_sectors[sector] != 0:
			visible_count += 1
			if seen_sectors[sector] == 0:
				seen_sectors[sector] = 1
				seen_count += 1
				changed = true
	if changed:
		revision += 1
	_has_update = true
	_words = PackedInt64Array()
	last_usec = Time.get_ticks_usec() - started
	return _result(changed, false)

func is_seen(sector: int) -> bool:
	return _valid_index(sector, seen_sectors.size()) and seen_sectors[sector] != 0

func restore_seen(value: PackedByteArray) -> bool:
	if not _ready or value.size() != seen_sectors.size():
		return false
	for state in value:
		if state > 1:
			return false
	if value != seen_sectors:
		seen_sectors = value.duplicate()
		seen_count = 0
		for state in seen_sectors:
			seen_count += int(state)
		revision += 1
	visible_sectors.fill(0)
	visible_count = 0
	_has_update = false
	return true

func seed_mapped(frame: Dictionary) -> Dictionary:
	# 仅供没有探索 sidecar 的旧存档回退。正常探索从不消费/改写原生 mapped 位。
	if not _ready or not frame.get("words") is PackedInt64Array or not frame.get("sections", {}).has("lines"):
		return _error("旧档发现回退缺少 lines")
	if not frame.get("world_valid", false) or (not _session_epoch.is_empty() and str(frame.get("session_epoch", "")) != _session_epoch) or (not _world_epoch.is_empty() and str(frame.get("world_epoch", "")) != _world_epoch):
		return _error("旧档发现回退收到无效或不同会话/世界代次")
	var section: Dictionary = frame.sections.lines
	var words: PackedInt64Array = frame.words
	var base := int(section.word_offset)
	var stride := int(section.stride_words)
	var count := int(section.count)
	if count * 2 != _line_sectors.size() or base < 0 or stride < 1 or base + count * stride > words.size():
		return _error("旧档 lines 范围不匹配")
	var changed := false
	for line in count:
		if (words[base + line * stride] & ML_MAPPED) == 0:
			continue
		for side in 2:
			var sector := _line_sectors[line * 2 + side]
			if sector >= 0 and seen_sectors[sector] == 0:
				seen_sectors[sector] = 1
				seen_count += 1
				changed = true
	if changed:
		revision += 1
	_has_update = false
	return _result(changed, false)

func _root() -> int:
	return (_children.size() >> 1) - 1 if not _children.is_empty() else SUBSECTOR_BIT

func _point_side(node: int) -> int:
	var offset := node * 12
	var x := _nodes[offset]
	var y := _nodes[offset + 1]
	var dx := _nodes[offset + 2]
	var dy := _nodes[offset + 3]
	if dx == 0.0:
		return int(dy > 0.0) if _view_x <= x else int(dy < 0.0)
	if dy == 0.0:
		return int(dx < 0.0) if _view_y <= y else int(dx > 0.0)
	return int(dx * (_view_y - y) >= dy * (_view_x - x))

func _player_sector(frame: Dictionary, player_offset: int) -> int:
	var entities: Dictionary = frame.sections.get("entities", {})
	if not entities.is_empty():
		var base := int(entities.word_offset)
		var stride := int(entities.stride_words)
		var count := int(entities.count)
		if base >= 0 and stride > 20 and base + count * stride <= _words.size():
			for index in count:
				var offset := base + index * stride
				if _words[offset] == _words[player_offset] and _valid_index(_words[offset + 20], seen_sectors.size()):
					return _words[offset + 20]
	var child := _root()
	while (child & SUBSECTOR_BIT) == 0:
		child = _children[child * 2 + _point_side(child)]
	return _subsectors[(child & 0x7fffffff) * 3]

func _visit_subsector(subsector: int) -> void:
	visited_subsectors += 1
	var base := subsector * 3
	var end := _subsectors[base + 1] + _subsectors[base + 2]
	for seg in range(_subsectors[base + 1], end):
		if _add_line(seg):
			visible_sectors[_subsectors[base]] = 1

func _angle(x: float, y: float) -> float:
	return fposmod(atan2(y - _view_y, x - _view_x), TAU)

func _column(angle: float) -> int:
	return int(floor(angle * float(COLUMNS) / TAU + 0.5)) & COLUMN_MASK

func _add_line(seg: int) -> bool:
	tested_segs += 1
	var offset := seg * 4
	var a := _segs[offset] * 2
	var b := _segs[offset + 1] * 2
	var angle_a := _angle(_vertices[a], _vertices[a + 1])
	var angle_b := _angle(_vertices[b], _vertices[b + 1])
	if fposmod(angle_a - angle_b, TAU) >= PI:
		return false
	var first := _column(angle_b)
	var count := (_column(angle_a) - first) & COLUMN_MASK
	if count == 0:
		return false
	var front := _sector_offset + _segs[offset + 2] * _sector_stride
	var back_sector := _segs[offset + 3]
	var solid := back_sector < 0
	if not solid:
		var back := _sector_offset + back_sector * _sector_stride
		solid = mini(_words[front + 1], _words[back + 1]) <= maxi(_words[front], _words[back])
	return _clip(first, count, solid)

func _check_bbox(node: int, side: int) -> bool:
	var base := node * 12 + 4 + side * 4
	var box_x := 0 if _view_x <= _nodes[base + 2] else (1 if _view_x < _nodes[base + 3] else 2)
	var box_y := 0 if _view_y >= _nodes[base] else (1 if _view_y > _nodes[base + 1] else 2)
	var position := (box_y << 2) + box_x
	if position == 5:
		return true
	var corners: Array = CHECK_COORD[position]
	var a := _angle(_nodes[base + int(corners[0])], _nodes[base + int(corners[1])])
	var b := _angle(_nodes[base + int(corners[2])], _nodes[base + int(corners[3])])
	if fposmod(a - b, TAU) >= PI:
		return true
	var first := _column(b)
	var count := (_column(a) - first) & COLUMN_MASK
	return count > 0 and _clip(first, count, false)

func _clip(first: int, count: int, solid: bool) -> bool:
	var end := first + count
	if end <= COLUMNS:
		return _clip_range(first, end, solid)
	# 两段都要处理，不能让逻辑短路跳过跨零角度后的阻挡提交。
	var a := _clip_range(first, COLUMNS, solid)
	var b := _clip_range(0, end - COLUMNS, solid)
	return a or b

func _clip_range(first: int, end: int, solid: bool) -> bool:
	var column := _find(first)
	if column >= end:
		return false
	if solid:
		while column < end:
			_next[column] = column + 1
			column = _find(column + 1)
	return true

func _find(column: int) -> int:
	while _next[column] != column:
		_next[column] = _next[_next[column]]
		column = _next[column]
	return column

func _result(changed: bool, skipped: bool) -> Dictionary:
	return {"ok": true, "changed": changed, "skipped": skipped, "revision": revision, "seen_count": seen_count, "visible_count": visible_count, "usec": 0 if skipped else last_usec, "visited_subsectors": visited_subsectors, "tested_segs": tested_segs}

static func _valid_index(value: int, count: int) -> bool:
	return value >= 0 and value < count

static func _error(message: String) -> Dictionary:
	return {"ok": false, "stage": "exploration", "error": message}
