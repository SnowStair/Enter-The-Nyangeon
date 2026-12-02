extends RefCounted

const MAGIC := 0x3246504d
const SCHEMA := 2
const HEADER_BYTES := 320
const MAX_BYTES := 64 * 1024 * 1024
const SECTION_NAMES := ["player", "entities", "sectors", "sides", "lines", "texture_translation", "flat_translation", "flow"]
const SECTION_STRIDES := [384, 192, 72, 40, 24, 8, 8, 128]

static func _error(message: String) -> Dictionary:
	return {"ok": false, "stage": "presentation_layout", "error": message}

static func validate_capabilities(info: Dictionary) -> Dictionary:
	if int(info.get("schema", -1)) != SCHEMA or int(info.get("abi", -1)) != 2:
		return _error("表现协议或核心 ABI 不匹配")
	if info.get("byte_order", "") != "little" or int(info.get("word_bytes", 0)) != 8 or int(info.get("header_bytes", 0)) != HEADER_BYTES:
		return _error("表现布局的字节序、字宽或头长度不匹配")
	if int(info.get("max_bytes", 0)) != MAX_BYTES or int(info.get("magic", 0)) != MAGIC:
		return _error("表现布局的容量或 magic 不匹配")
	var sections = info.get("sections", [])
	if not sections is Array or sections.size() != SECTION_NAMES.size():
		return _error("表现 section 数量不匹配")
	for i in SECTION_NAMES.size():
		var section = sections[i]
		if not section is Dictionary or section.get("name", "") != SECTION_NAMES[i] or int(section.get("header_index", -1)) != 18 + i * 2 or int(section.get("stride_bytes", 0)) != SECTION_STRIDES[i]:
			return _error("表现 section 布局不匹配：" + SECTION_NAMES[i])
	if int(info.get("demo_schema", 0)) != 1 or info.get("demo_modes", []) != ["playdemo", "timedemo"]:
		return _error("demo 能力版本不匹配")
	var player_fields = info.get("player_fields", {})
	var lighting = info.get("lighting", {})
	if not player_fields is Dictionary or int(player_fields.get("extralight", -1)) != 41 or int(player_fields.get("effective_extralight", -1)) != 42:
		return _error("玩家照明字段布局不匹配")
	if not lighting is Dictionary or int(lighting.get("lightlevel_per_step", 0)) != 16 or lighting.get("effective_extralight", "") != "weapon_flash_gated_plus_accessibility":
		return _error("原生照明能力不匹配")
	return {"ok": true}

static func decode(data: PackedByteArray) -> Dictionary:
	if data.size() < HEADER_BYTES or data.size() > MAX_BYTES or data.size() % 8 != 0:
		return _error("表现帧长度超界或未按 8 字节对齐")
	# 此包限定 Windows x64 / little-endian；一次转为精确整数数组，逐实体不创建字典。
	var words := data.to_int64_array()
	if words[0] != MAGIC or words[1] != SCHEMA or words[2] != data.size() or words[3] != HEADER_BYTES:
		return _error("表现帧 magic、版本或总长度不符")
	if words[4] < 0 or words[5] < 0 or words[7] not in [0, 1] or words[10] not in [0, 1] or words[11] not in [0, 1]:
		return _error("表现帧身份或布尔值无效")
	if words[17] != 0:
		return _error("表现帧保留字段必须为零")
	for i in range(35, 40):
		if words[i] != 0:
			return _error("表现帧保留字段必须为零")
	var cursor := HEADER_BYTES
	var sections: Dictionary = {}
	for i in SECTION_NAMES.size():
		var offset := words[18 + i * 2]
		var count := words[19 + i * 2]
		var stride: int = SECTION_STRIDES[i]
		if offset != cursor or count < 0 or count > (data.size() - cursor) / stride:
			return _error("表现帧 section 偏移或数量越界：" + SECTION_NAMES[i])
		if i in [0, 7] and count != 1:
			return _error("player/flow section 必须恰好一条")
		sections[SECTION_NAMES[i]] = {"word_offset": offset / 8, "count": count, "stride_words": stride / 8}
		cursor += count * stride
	if cursor != data.size():
		return _error("表现帧存在未声明的尾部字节")
	var player_offset: int = sections.player.word_offset
	for i in range(43, 48):
		if words[player_offset + i] != 0:
			return _error("玩家保留字段必须为零")
	var extralight: int = words[player_offset + 41]
	var effective_extralight: int = words[player_offset + 42]
	if (words[7] == 0 or words[player_offset] == 0) and (extralight != 0 or effective_extralight != 0):
		return _error("无有效玩家时照明字段必须为零")
	return {"ok": true, "data": data, "words": words, "sections": sections, "core_world_epoch": str(words[4]), "tic": words[5], "leveltime": words[6], "world_valid": bool(words[7]), "gamestate": words[8], "host_paused": bool(words[11]), "episode": words[12], "map": words[13], "palette_index": words[34], "extralight": extralight, "effective_extralight": effective_extralight}
