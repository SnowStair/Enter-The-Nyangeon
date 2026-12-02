extends RefCounted
## 每个俯视世界独占的只读照明状态；开火反馈不遍历世界材质或重建几何。

const LIGHTLEVEL_PER_STEP := 16.0
var image: Image
var texture: ImageTexture
var extralight := 0
var updates := 0

func _init() -> void:
	image = Image.create(1, 1, false, Image.FORMAT_RGBAF)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	texture = ImageTexture.create_from_image(image)

func set_extralight(value: int) -> void:
	if value == extralight:
		return
	extralight = value
	image.set_pixel(0, 0, Color(float(value), 0.0, 0.0, 0.0))
	texture.update(image)
	updates += 1

static func brightness(lightlevel: float, extra: int) -> float:
	# 普通档位与 smooth lighting 均每级增加 16 个 sector lightlevel。
	return clampf((lightlevel + float(extra) * LIGHTLEVEL_PER_STEP) / 255.0, 0.0, 1.0)
