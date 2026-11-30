extends RefCounted
## 每个俯视视图独占的两像素状态。材质共享纹理引用，移动不遍历墙面材质。

var image: Image
var texture: ImageTexture
var enabled := false
var cutaway := false
var player_position := Vector3.ZERO
var toward_camera := Vector3.ZERO
var updates := 0

func _init() -> void:
	image = Image.create(2, 1, false, Image.FORMAT_RGBAF)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	texture = ImageTexture.create_from_image(image)

func set_view(active: bool, player: Vector3, camera_direction: Vector3, allow_cutaway: bool = true) -> void:
	var direction := camera_direction.normalized() if camera_direction.is_finite() else Vector3.ZERO
	active = active and player.is_finite() and direction.length_squared() > 0.5
	allow_cutaway = active and allow_cutaway
	if not active:
		player = Vector3.ZERO
		direction = Vector3.ZERO
	if active == enabled and allow_cutaway == cutaway and player == player_position and direction == toward_camera:
		return
	enabled = active
	cutaway = allow_cutaway
	player_position = player
	toward_camera = direction
	image.set_pixel(0, 0, Color(player.x, player.y, player.z, 1.0 if active else 0.0))
	image.set_pixel(1, 0, Color(direction.x, direction.y, direction.z, 1.0 if cutaway else 0.0))
	texture.update(image)
	updates += 1
