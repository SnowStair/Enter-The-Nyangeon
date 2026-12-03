extends ShaderMaterial

const SPRITE_SHADER := preload("sprite_lighting.gdshader")

var albedo_texture: Texture2D:
	set(value):
		albedo_texture = value
		set_shader_parameter("albedo_texture", value)
var albedo_color := Color.WHITE:
	set(value):
		albedo_color = value
		set_shader_parameter("base_shade", value.r)
var brightmap: Texture2D:
	set(value):
		brightmap = value
		set_shader_parameter("brightmap", value)
		set_shader_parameter("has_brightmap", value != null)
var mirrored := false:
	set(value):
		mirrored = value
		set_shader_parameter("mirrored", value)

func _init(lighting_texture: Texture2D = null) -> void:
	shader = SPRITE_SHADER
	set_shader_parameter("lighting_state", lighting_texture)
	set_shader_parameter("has_lighting_state", lighting_texture != null)
