extends MeshInstance3D
## 只读取本体的美术资源，不实例化 Player / Stats / 碰撞或信号组件。

const PLAYER_PATH := "res://scenes/player/momoi/momoi.tscn"
const HEIGHT := 56.0
const MIN_READABLE_LIGHT := 128.0 / 255.0
const LIGHTING := preload("lighting_state.gd")
var frames: SpriteFrames
var halo_texture: Texture2D
var halo_transform := Transform2D.IDENTITY
var textures: Dictionary = {}
var frame_info: Dictionary = {}
var material := StandardMaterial3D.new()
var current_key := ""
var animation := "idle"
var animation_start_tic := 0
var flip_h := false
var dead := false
var readability_enabled := false
var sector_light := 1.0
var extralight := 0

func prepare() -> Dictionary:
	var packed := load(PLAYER_PATH) as PackedScene
	if packed == null:
		return {"ok": false, "error": "无法读取 Momoi 美术场景"}
	var state := packed.get_state()
	var properties: Dictionary = {}
	for index in state.get_node_count():
		var path := str(state.get_node_path(index)).trim_prefix("./")
		var values: Dictionary = {}
		for property_index in state.get_node_property_count(index):
			values[str(state.get_node_property_name(index, property_index))] = state.get_node_property_value(index, property_index)
		properties[path] = values
	var body: Dictionary = properties.get("Graphics/AnimatedSprite2D", {})
	var halo: Dictionary = properties.get("Graphics/Halo", {})
	var root: Dictionary = properties.get("Graphics/AnimatedSprite2D/HaloRoot", {})
	frames = body.get("sprite_frames") as SpriteFrames
	halo_texture = halo.get("texture") as Texture2D
	if frames == null or halo_texture == null or not root.has("position"):
		return {"ok": false, "error": "Momoi 场景缺少 SpriteFrames / HaloRoot / Halo"}
	halo_transform = Transform2D(float(halo.get("rotation", 0.0)), halo.get("scale", Vector2.ONE), float(halo.get("skew", 0.0)), root.position)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.cull_mode = BaseMaterial3D.CULL_BACK
	material_override = material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# 每个动画帧与翻转只合成一次；暂停和 35 Hz 热路径均不解码本体图像。
	for anim in ["idle", "run"]:
		if not frames.has_animation(anim) or frames.get_animation_speed(anim) <= 0.0:
			return {"ok": false, "error": "Momoi 缺少可用动画：" + anim}
		for index in frames.get_frame_count(anim):
			for mirrored in [false, true]:
				var result := _prepare_frame(anim, index, mirrored)
				if not result.get("ok", false):
					return result
	return {"ok": true, "body_height": HEIGHT, "frames": textures.size(), "death_art": false}

func sync(tic: int, moving: bool, is_dead: bool, screen_facing: float, light: float = 1.0, extra: int = 0) -> void:
	if absf(screen_facing) > 0.05:
		flip_h = screen_facing < 0.0
	var next := "run" if moving and not is_dead else "idle"
	if next != animation or is_dead != dead:
		animation = next
		animation_start_tic = tic
	dead = is_dead
	sector_light = clampf(light, 0.0, 1.0)
	extralight = extra
	var index := 0 if dead else frame_at_tic(animation, maxi(tic - animation_start_tic, 0))
	var key := "%s:%d:%s" % [animation, index, flip_h]
	if key != current_key:
		current_key = key
		material.albedo_texture = textures[key]
		mesh = frame_info[key].quad
	# 没有专用死亡素材：固定 idle 并灰化，状态提示由流程界面承担。
	_update_shade()

func set_readability_enabled(value: bool) -> void:
	readability_enabled = value
	_update_shade()

func _update_shade() -> void:
	var shade := LIGHTING.brightness(sector_light * 255.0, extralight)
	if readability_enabled:
		shade = maxf(shade, MIN_READABLE_LIGHT)
	material.albedo_color = Color(0.45, 0.45, 0.45) if dead else Color(shade, shade, shade)

func frame_at_tic(anim: String, elapsed_tics: int) -> int:
	var count := frames.get_frame_count(anim)
	var total := 0.0
	for index in count:
		total += frames.get_frame_duration(anim, index)
	var phase := fposmod(float(elapsed_tics) * frames.get_animation_speed(anim) / 35.0, total)
	for index in count:
		phase -= frames.get_frame_duration(anim, index)
		if phase < 0.0:
			return index
	return count - 1

func _prepare_frame(anim: String, index: int, mirrored: bool) -> Dictionary:
	var source := frames.get_frame_texture(anim, index)
	var original := source.get_image()
	if original == null or original.is_empty():
		return {"ok": false, "error": "Momoi 动画帧没有可读取图像"}
	var body := visible_rect(original)
	if body.size.y <= 0:
		return {"ok": false, "error": "Momoi 动画帧没有 alpha >= 0.5 主体"}
	var units := HEIGHT / float(body.size.y)
	var halo := halo_texture.get_image()
	var transform := halo_transform
	transform.origin += Vector2(original.get_size()) * 0.5
	var half := Vector2(halo.get_size()) * 0.5
	var bounds := Rect2(Vector2.ZERO, Vector2(original.get_size()))
	for corner in [-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]:
		bounds = bounds.expand(transform * corner)
	var start := Vector2i(bounds.position.floor())
	var end := Vector2i(bounds.end.ceil())
	var composite := Image.create(end.x - start.x, end.y - start.y, false, Image.FORMAT_RGBA8)
	composite.fill(Color.TRANSPARENT)
	var inverse := transform.affine_inverse()
	for y in composite.get_height():
		for x in composite.get_width():
			var sample := Vector2i((inverse * (Vector2(start) + Vector2(x + 0.5, y + 0.5)) + half).floor())
			if sample.x >= 0 and sample.y >= 0 and sample.x < halo.get_width() and sample.y < halo.get_height():
				composite.set_pixel(x, y, halo.get_pixelv(sample))
	composite.blend_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), -start)
	var used := composite.get_used_rect()
	var image := composite.get_region(used)
	var origin := start + used.position
	var left := (origin.x - (body.position.x + body.size.x * 0.5)) * units
	var bottom := (body.end.y - origin.y - used.size.y) * units
	var size := Vector2(used.size) * units
	if mirrored:
		image.flip_x()
		left = -left - size.x
	var key := "%s:%d:%s" % [anim, index, mirrored]
	textures[key] = ImageTexture.create_from_image(image)
	var rect := Rect2(Vector2(left, bottom), size)
	var quad := QuadMesh.new()
	quad.size = rect.size
	quad.center_offset = Vector3(rect.get_center().x, rect.get_center().y, 0.0)
	frame_info[key] = {"quad_rect": rect, "quad": quad, "body_trim": body, "units_per_pixel": units, "body_height": body.size.y * units}
	return {"ok": true}

static func visible_rect(image: Image) -> Rect2i:
	var minimum := image.get_size()
	var maximum := Vector2i.ZERO
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a >= 0.5:
				minimum = minimum.min(Vector2i(x, y))
				maximum = maximum.max(Vector2i(x + 1, y + 1))
	return Rect2i(minimum, maximum - minimum) if maximum.y > minimum.y else Rect2i()

func clear() -> void:
	mesh = null
	material.albedo_texture = null
	textures.clear()
	frame_info.clear()
	frames = null
	halo_texture = null
