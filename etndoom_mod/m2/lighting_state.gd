extends RefCounted
## 每个世界共用一个像素，供地形与实体读取原生开火档位和显示玩家的水平坐标。

const LIGHTLEVEL_PER_STEP := 16.0
var image: Image
var texture: ImageTexture
var extralight := 0
var player_xz := Vector2.ZERO
var has_player := false
var updates := 0

func _init() -> void:
	image = Image.create(1, 1, false, Image.FORMAT_RGBAF)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	texture = ImageTexture.create_from_image(image)

func set_extralight(value: int) -> void:
	if value == extralight:
		return
	extralight = value
	_upload()

func set_player(position: Vector3) -> void:
	if not position.is_finite():
		return
	var xz := Vector2(position.x, position.z)
	if has_player and xz == player_xz:
		return
	player_xz = xz
	has_player = true
	_upload()

func reset() -> void:
	if extralight == 0 and not has_player:
		return
	extralight = 0
	player_xz = Vector2.ZERO
	has_player = false
	_upload()

func _upload() -> void:
	image.set_pixel(0, 0, Color(float(extralight), player_xz.x, player_xz.y, float(has_player)))
	texture.update(image)
	updates += 1

static func brightness(lightlevel: float, extra: int) -> float:
	# 普通档位与 smooth lighting 均每级增加 16 个 sector lightlevel。
	return clampf((lightlevel + float(extra) * LIGHTLEVEL_PER_STEP) / 255.0, 0.0, 1.0)
