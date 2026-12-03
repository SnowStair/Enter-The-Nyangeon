shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

#include "lighting_common.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D brightmap : hint_default_black, filter_nearest_mipmap, repeat_enable;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform sampler2D view_state : filter_nearest, repeat_disable;
uniform sampler2D lighting_state : hint_default_black, filter_nearest, repeat_disable;
uniform float sector_light = 1.0;
uniform bool is_wall = false;
uniform bool two_faces = false;
uniform bool has_lighting_state = false;
uniform bool has_brightmap = false;

// 墙面静态数据随顶点提交，不占用宿主有限的 per-instance uniform 缓冲。
// UV2.x 为墙顶世界高度，UV2.y 的 bit 0/1 分别是门保护/高差边线。
varying vec3 world_position;
varying vec3 world_normal;
varying vec2 wall_data;
varying flat float wall_contrast;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	wall_data = UV2;
	// 南北墙的法线平行 X，东西墙的法线平行 Z。正反面沿同一轴取值。
	wall_contrast = 8.0 * (NORMAL.x * NORMAL.x - NORMAL.z * NORMAL.z) / 255.0;
}

void fragment() {
	if (!two_faces && !FRONT_FACING) {
		discard;
	}
	vec4 texel = texture(albedo_texture, UV);
	if (texel.a * albedo_tint.a < 0.5) {
		discard;
	}
	vec3 color = texel.rgb;
	vec4 player = texelFetch(view_state, ivec2(0, 0), 0);
	if (is_wall && player.a > 0.5) {
		int flags = int(round(wall_data.y));
		bool protect_door = (flags & 1) != 0;
		bool show_height_edge = (flags & 2) != 0;
		vec3 plane_normal = normalize(world_normal);
		vec4 camera_state = texelFetch(view_state, ivec2(1, 0), 0);
		vec3 toward_camera = camera_state.xyz;
		vec3 anchor = player.xyz + vec3(0.0, 28.0, 0.0);
		vec3 delta = world_position - anchor;
		float along_view = dot(delta, toward_camera);
		vec3 radial = delta - toward_camera * along_view;
		float plane_side = dot(plane_normal, anchor - world_position);
		float plane_facing = dot(plane_normal, toward_camera);
		// 仅移除玩家前方、脚底 32mu 以上的局部墙片；门与墙脚仍提供阻挡提示。
		// 先把平面法线定向到相机；玩家须在墙后至少 1mu，避免贴墙/近切线闪烁。
		bool plane_in_front = abs(plane_facing) > 0.0001 && plane_side * sign(plane_facing) <= -1.0;
		if (camera_state.a > 0.5 && !protect_door && plane_in_front && along_view > 0.0
				&& world_position.y > player.y + 32.0 && dot(radial, radial) < 6400.0) {
			discard;
		}
		// 高于普通 24mu 台阶的 lower 墙顶，保持随原 sector 灯光明暗变化。
		float below_top = wall_data.x - world_position.y;
		if (show_height_edge && below_top >= 0.0 && below_top < 3.0) {
			color = mix(color, vec3(1.0), 0.45);
		} else if (show_height_edge && below_top >= 3.0 && below_top < 4.0) {
			color *= 0.45;
		}
	}
	vec3 tint = albedo_tint.rgb;
	vec4 light_state = has_lighting_state ? texelFetch(lighting_state, ivec2(0, 0), 0) : vec4(0.0);
	if (light_state.r != 0.0 || light_state.a > 0.5) {
		float shade = sector_light + light_state.r * (16.0 / 255.0);
		if (is_wall && light_state.a > 0.5) {
			// 极暗处逐渐减小墙向差值，全黑区域不凭墙向产生亮度。
			shade += wall_contrast * clamp(shade * (255.0 / 32.0), 0.0, 1.0);
		}
		shade = clamp(shade, 0.0, 1.0) * distance_light_factor(world_position.xz, light_state);
		tint = vec3(light_to_render_space(shade, OUTPUT_IS_SRGB));
	}
	ALBEDO = color * tint;
	if (has_brightmap) {
		ALBEDO = mix(ALBEDO, texel.rgb, texture(brightmap, UV).r);
	}
}
