extends RefCounted
## 只读内核最终资源目录；不访问 WAD 路径、不重新解释资源覆盖次序。

const MAX_IMAGE_DIMENSION := 4096
const MAX_LUMP_BYTES := 64 * 1024 * 1024
const MAX_CACHE_BYTES := 256 * 1024 * 1024
const BRIGHTMAPS := preload("brightmaps.gd")
var session: RefCounted
var session_epoch := ""
var directory: Dictionary = {}
var palette := PackedByteArray()
var colormap := PackedByteArray()
var cached_bytes := 0
var decoded: Dictionary = {}
var _lump_lengths: Dictionary = {}
var _bright_tables: Dictionary = {}
var _bright_textures: Dictionary = {}
var _bright_flats: Dictionary = {}
var _indexed_patches: Dictionary = {}

func open(source: RefCounted) -> Dictionary:
	close()
	session = source
	session_epoch = str(source.session_epoch)
	directory = source.resources()
	if directory.has("error") or int(directory.get("schema", -1)) != 2 or str(directory.get("session_epoch", "")) != session_epoch:
		return _error("资源目录或会话身份无效")
	_index_directory()
	var result := _read_lump(int(directory.get("palette_lump", -1)))
	if not result.ok:
		return result
	palette = result.data
	if palette.size() < 768 or palette.size() % 768 != 0:
		return _error("PLAYPAL 长度无效")
	result = _read_lump(int(directory.get("colormap_lump", -1)))
	if not result.ok:
		return result
	colormap = result.data
	if colormap.size() < 256 or colormap.size() % 256 != 0:
		return _error("COLORMAP 长度无效")
	return {"ok": true}

func _index_directory() -> void:
	var doom2 := false
	var flat_names := {}
	for lump in directory.get("lumps", []):
		_lump_lengths[int(lump.id)] = int(lump.length)
		var lump_name := str(lump.get("name", "")).to_upper()
		if lump_name == "MAP01" and lump.get("iwad", false):
			doom2 = true
		if lump_name in BRIGHTMAPS.FLAT_NAMES:
			flat_names[int(lump.id)] = lump_name
	# R_FlatNumForName 从最终 flat 命名空间的末尾搜索，重名时只点亮胜出的 flat。
	var winning_flats := {}
	for entry in directory.get("flats", []):
		if flat_names.has(int(entry.lump)):
			winning_flats[flat_names[int(entry.lump)]] = int(entry.id)
	for index in winning_flats.values():
		_bright_flats[index] = true
	var exclusive := BRIGHTMAPS.DOOM2_TEXTURES if doom2 else BRIGHTMAPS.DOOM_TEXTURES
	for entry in directory.get("textures", []):
		var texture_name := str(entry.get("name", "")).to_upper()
		var rule: String = exclusive.get(texture_name, BRIGHTMAPS.COMMON_TEXTURES.get(texture_name, ""))
		if not rule.is_empty():
			_bright_textures[int(entry.id)] = rule
			for definition in entry.patches:
				_indexed_patches[int(definition[2])] = true
	for sprite in directory.get("sprites", []):
		if BRIGHTMAPS.SPRITES.has(int(sprite.id)):
			for frame in sprite.frames:
				for rotation in frame.rotations:
					_indexed_patches[int(rotation.lump)] = true
	for rule in BRIGHTMAPS.INDEX_RANGES:
		var table := PackedByteArray()
		table.resize(256)
		var ranges: Array = BRIGHTMAPS.INDEX_RANGES[rule]
		for i in range(0, ranges.size(), 2):
			for index in range(ranges[i], ranges[i + 1] + 1):
				table[index] = 255
		_bright_tables[rule] = table

func close() -> void:
	decoded.clear()
	directory.clear()
	_lump_lengths.clear()
	_bright_tables.clear()
	_bright_textures.clear()
	_bright_flats.clear()
	_indexed_patches.clear()
	palette = PackedByteArray()
	colormap = PackedByteArray()
	cached_bytes = 0
	session_epoch = ""
	session = null

func _error(message: String) -> Dictionary:
	return {"ok": false, "stage": "resource_cache", "error": message}

func _valid(palette_index: int) -> bool:
	return session != null and session.running and str(session.session_epoch) == session_epoch and palette_index >= 0 and (palette_index + 1) * 768 <= palette.size()

func _read_lump(index: int) -> Dictionary:
	if session == null or not session.running or str(session.session_epoch) != session_epoch:
		return _error("资源缓存属于已关闭或旧会话")
	var length := int(_lump_lengths.get(index, -1))
	if length < 0 or length > MAX_LUMP_BYTES:
		return _error("lump %d 长度/索引超界" % index)
	var handle: Dictionary = session.resource_handle(index)
	if handle.has("error"):
		return handle
	var bytes := PackedByteArray()
	while bytes.size() < length:
		var chunk: Dictionary = session.read_resource(handle, bytes.size(), mini(length - bytes.size(), 1048576))
		if not chunk.get("ok", false):
			return chunk
		bytes.append_array(chunk.data)
	return {"ok": true, "data": bytes}

func _color(bytes: PackedByteArray, pixel: int, index: int, palette_index: int) -> void:
	var p := palette_index * 768 + index * 3
	bytes[pixel] = palette[p]
	bytes[pixel + 1] = palette[p + 1]
	bytes[pixel + 2] = palette[p + 2]
	bytes[pixel + 3] = 255

func _make_mask(indices: PackedByteArray, width: int, height: int, rule: String) -> Image:
	var table: PackedByteArray = _bright_tables[rule]
	var pixels := PackedByteArray()
	pixels.resize(width * height)
	for i in pixels.size():
		pixels[i] = table[indices[i]]
	if not pixels.has(255):
		return null
	return Image.create_from_data(width, height, false, Image.FORMAT_R8, pixels)

func _store(key: String, image: Image, metadata: Dictionary = {}, mask: Image = null) -> Dictionary:
	# Image 与 GPU 副本（含 mipmap）均纳入保守有界预算。
	var bytes_per_pixel := 12 + int(metadata.has("index_image")) + (3 if mask != null else 0)
	var cost := image.get_width() * image.get_height() * bytes_per_pixel
	if cached_bytes + cost > MAX_CACHE_BYTES:
		return _error("解码资源超过 256 MiB 缓存预算")
	image.generate_mipmaps()
	var result := {"ok": true, "image": image, "texture": ImageTexture.create_from_image(image), "width": image.get_width(), "height": image.get_height(), "left_offset": 0, "top_offset": 0}
	result.merge(metadata, true)
	result["brightmap"] = null
	if mask != null:
		mask.generate_mipmaps()
		result.brightmap = ImageTexture.create_from_image(mask)
	decoded[key] = result
	cached_bytes += cost
	return result

func flat(index: int, palette_index: int = 0) -> Dictionary:
	if not _valid(palette_index):
		return _error("flat 调色板或会话无效")
	var key := "flat:%d:%d" % [index, palette_index]
	if decoded.has(key):
		return decoded[key]
	var flats: Array = directory.get("flats", [])
	if index < 0 or index >= flats.size() or not flats[index].get("decodable", false):
		return _error("flat %d 不是可解码资源" % index)
	var result := _read_lump(int(flats[index].lump))
	if not result.ok:
		return result
	var source: PackedByteArray = result.data
	if source.size() < 4096:
		return _error("flat %d 数据截断" % index)
	var pixels := PackedByteArray()
	pixels.resize(4096 * 4)
	for i in 4096:
		_color(pixels, i * 4, source[i], palette_index)
	var mask: Image
	if _bright_flats.has(index):
		mask = _make_mask(source, 64, 64, "notgrayorbrown")
	return _store(key, Image.create_from_data(64, 64, false, Image.FORMAT_RGBA8, pixels), {}, mask)

func patch(lump: int, palette_index: int = 0, sprite_id: int = -1) -> Dictionary:
	if not _valid(palette_index):
		return _error("patch 调色板或会话无效")
	var key := "patch:%d:%d" % [lump, palette_index]
	if BRIGHTMAPS.SPRITES.has(sprite_id):
		return _sprite_patch(lump, palette_index, BRIGHTMAPS.SPRITES[sprite_id])
	if decoded.has(key):
		return decoded[key]
	var result := _read_lump(lump)
	if not result.ok:
		return result
	var bytes: PackedByteArray = result.data
	if bytes.size() < 8:
		return _error("patch %d 头截断" % lump)
	var width := bytes.decode_s16(0)
	var height := bytes.decode_s16(2)
	if width <= 0 or height <= 0 or width > MAX_IMAGE_DIMENSION or height > MAX_IMAGE_DIMENSION or 8 + width * 4 > bytes.size():
		return _error("patch %d 尺寸或列目录无效" % lump)
	var pixels := PackedByteArray()
	pixels.resize(width * height * 4)
	var indices := PackedByteArray()
	if _indexed_patches.has(lump):
		indices.resize(width * height)
	# 未出现 post 的像素为透明黑；palette index 0 是正常不透明颜色。
	for x in width:
		var cursor := bytes.decode_u32(8 + x * 4)
		if cursor < 8 + width * 4:
			return _error("patch %d 列偏移落在头部" % lump)
		var previous_top := -1
		while true:
			if cursor >= bytes.size():
				return _error("patch %d 列缺少终止标记" % lump)
			var top := int(bytes[cursor])
			if top == 255:
				break
			if cursor + 4 > bytes.size():
				return _error("patch %d post 头截断" % lump)
			var count := int(bytes[cursor + 1])
			if cursor + count + 4 > bytes.size():
				return _error("patch %d post 像素截断" % lump)
			# Crispy 的 tall-patch 规则：不递增的 topdelta 相对上一 post。
			if top <= previous_top:
				top += previous_top
			previous_top = top
			for y in count:
				if top + y < height:
					var pos := (top + y) * width + x
					var color_index := int(bytes[cursor + 3 + y])
					_color(pixels, pos * 4, color_index, palette_index)
					if not indices.is_empty():
						indices[pos] = color_index
			cursor += count + 4
	var metadata := {"left_offset": bytes.decode_s16(4), "top_offset": bytes.decode_s16(6)}
	if not indices.is_empty():
		metadata["index_image"] = Image.create_from_data(width, height, false, Image.FORMAT_R8, indices)
	return _store(key, Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, pixels), metadata)

func _sprite_patch(lump: int, palette_index: int, rule: String) -> Dictionary:
	var key := "sprite:%d:%d:%s" % [lump, palette_index, rule]
	if decoded.has(key):
		return decoded[key]
	var base := patch(lump, palette_index)
	if not base.ok:
		return base
	if not base.has("index_image"):
		return _error("sprite brightmap 与 patch 目录不匹配")
	# 同一 lump 可以由多种逻辑 sprite 使用，它们共享原色、偏移和索引图。
	var result := base.duplicate()
	var indices: Image = base.index_image
	var mask := _make_mask(indices.get_data(), indices.get_width(), indices.get_height(), rule)
	if mask != null:
		var cost := mask.get_width() * mask.get_height() * 3
		if cached_bytes + cost > MAX_CACHE_BYTES:
			return _error("解码资源超过 256 MiB 缓存预算")
		mask.generate_mipmaps()
		result.brightmap = ImageTexture.create_from_image(mask)
		cached_bytes += cost
	decoded[key] = result
	return result

func texture(index: int, palette_index: int = 0) -> Dictionary:
	if not _valid(palette_index):
		return _error("texture 调色板或会话无效")
	var key := "texture:%d:%d" % [index, palette_index]
	if decoded.has(key):
		return decoded[key]
	var textures: Array = directory.get("textures", [])
	if index < 0 or index >= textures.size():
		return _error("texture %d 索引越界" % index)
	var info: Dictionary = textures[index]
	var width := int(info.width)
	var height := int(info.height)
	if width <= 0 or height <= 0 or width > MAX_IMAGE_DIMENSION or height > MAX_IMAGE_DIMENSION:
		return _error("texture %d 尺寸超界" % index)
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var indices: Image
	if _bright_textures.has(index):
		indices = Image.create(width, height, false, Image.FORMAT_R8)
	for definition in info.patches:
		var decoded_patch := patch(int(definition[2]), palette_index)
		if not decoded_patch.ok:
			return decoded_patch
		var patch_image: Image = decoded_patch.image
		# sprite 偏移不参与墙纹理组合；负 origin 由 Image 的裁切语义处理。
		var rect := Rect2i(Vector2i.ZERO, patch_image.get_size())
		var offset := Vector2i(int(definition[0]), int(definition[1]))
		image.blend_rect(patch_image, rect, offset)
		if indices != null:
			# 透明 post 留下底层索引；不发光的不透明 post 同样覆盖下层的发光像素。
			indices.blit_rect_mask(decoded_patch.index_image, patch_image, rect, offset)
	var mask: Image
	if indices != null:
		mask = _make_mask(indices.get_data(), width, height, _bright_textures[index])
	return _store(key, image, {}, mask)
