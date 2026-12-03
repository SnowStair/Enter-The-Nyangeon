shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

#include "lighting_common.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_nearest, repeat_disable;
uniform sampler2D brightmap : hint_default_black, filter_nearest, repeat_disable;
uniform sampler2D lighting_state : hint_default_black, filter_nearest, repeat_disable;
uniform float base_shade = 1.0;
uniform bool has_lighting_state = false;
uniform bool has_brightmap = false;
uniform bool fullbright = false;
uniform bool shadow = false;
uniform bool mirrored = false;

varying float shade;

void vertex() {
	if (mirrored) {
		UV.x = 1.0 - UV.x;
	}
	// 同一 sprite 使用脚底的水平距离，转动 billboard 不会让其左右两侧亮度不同。
	shade = base_shade;
	if (has_lighting_state && !fullbright) {
		vec4 state = texelFetch(lighting_state, ivec2(0, 0), 0);
		shade *= distance_light_factor(MODEL_MATRIX[3].xz, state);
	}
}

void fragment() {
	vec4 pixel = texture(albedo_texture, UV);
	if (pixel.a < 0.5) {
		discard;
	}
	float lit = light_to_render_space(shade, OUTPUT_IS_SRGB);
	if (has_brightmap && !shadow && !fullbright) {
		lit = mix(lit, 1.0, texture(brightmap, UV).r);
	}
	ALBEDO = pixel.rgb * lit;
}
