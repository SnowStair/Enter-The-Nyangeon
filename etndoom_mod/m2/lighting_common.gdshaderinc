// 坐标为 Godot 世界 XZ，1 单位对应 1 个 Doom 地图单位。
float distance_light_factor(vec2 world_xz, vec4 light_state) {
	if (light_state.a < 0.5) {
		return 1.0;
	}
	float distance_mu = distance(world_xz, light_state.gb);
	return mix(1.0, 0.75, smoothstep(80.0, 800.0, distance_mu));
}

float light_to_render_space(float shade, bool output_is_srgb) {
	if (output_is_srgb) {
		return shade;
	}
	return shade <= 0.04045 ? shade / 12.92 : pow((shade + 0.055) / 1.055, 2.4);
}
