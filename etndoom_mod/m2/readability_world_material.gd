extends ShaderMaterial
## 保留世界增量更新使用的两个属性，不改变纹理动画与 sector 灯光热路径。

const WORLD_SHADER := preload("world_readability.gdshader")

var albedo_texture: Texture2D:
	set(value):
		albedo_texture = value
		set_shader_parameter("albedo_texture", value)
var albedo_color := Color.WHITE:
	set(value):
		albedo_color = value
		set_shader_parameter("albedo_tint", value)
		set_shader_parameter("sector_light", value.r)

func _init(state_texture: Texture2D = null, wall: bool = false, two_faces: bool = false, lighting_texture: Texture2D = null) -> void:
	shader = WORLD_SHADER
	set_shader_parameter("view_state", state_texture)
	set_shader_parameter("lighting_state", lighting_texture)
	set_shader_parameter("is_wall", wall)
	set_shader_parameter("two_faces", two_faces)
