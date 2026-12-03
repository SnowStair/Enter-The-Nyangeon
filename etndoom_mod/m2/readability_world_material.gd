extends ShaderMaterial
## 每次切换解码帧，同时绑定该帧的颜色与局部发光遮罩。

const WORLD_SHADER := preload("world_readability.gdshader")

var albedo_texture: Texture2D:
	set(value):
		albedo_texture = value
		set_shader_parameter("albedo_texture", value)
var brightmap: Texture2D:
	set(value):
		brightmap = value
		set_shader_parameter("brightmap", value)
		set_shader_parameter("has_brightmap", value != null)
var albedo_color := Color.WHITE:
	set(value):
		albedo_color = value
		set_shader_parameter("albedo_tint", value)
		set_shader_parameter("sector_light", value.r)

func set_surface(decoded: Dictionary) -> void:
	if albedo_texture != decoded.texture:
		albedo_texture = decoded.texture
	var mask: Texture2D = decoded.get("brightmap")
	if brightmap != mask:
		brightmap = mask

func _init(state_texture: Texture2D = null, wall: bool = false, two_faces: bool = false, lighting_texture: Texture2D = null) -> void:
	shader = WORLD_SHADER
	set_shader_parameter("view_state", state_texture)
	set_shader_parameter("lighting_state", lighting_texture)
	set_shader_parameter("has_lighting_state", lighting_texture != null)
	set_shader_parameter("is_wall", wall)
	set_shader_parameter("two_faces", two_faces)
