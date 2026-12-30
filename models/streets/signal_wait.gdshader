shader_type spatial;
render_mode cull_back;

uniform sampler2D coating : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D messages : filter_linear_mipmap_anisotropic, repeat_disable;
instance uniform float permission = 0.0;

void fragment() {
	if (UV2.y < 0.0) {
		ALBEDO = vec3(0.009, 0.014, 0.017);
		ROUGHNESS = 0.36;
		vec2 atlas = vec2(UV.x, (UV.y + step(permission, 0.0)) * 0.5);
		float ink = texture(messages, atlas).r;
		vec2 grid = UV * 104.0;
		float fade = smoothstep(0.28, 0.85, length(fwidth(grid)));
		float dot_mask = 1.0 - smoothstep(0.28, 0.50, length(fract(grid) - 0.5));
		vec3 tint = permission > 0.0 ? vec3(0.03, 1.0, 0.19) : vec3(1.0, 0.026, 0.012);
		EMISSION = tint * abs(permission) * ink * mix(0.58 + dot_mask * 1.65, 1.45, fade);
	} else {
		ALBEDO = COLOR.rgb * texture(coating, UV).r;
		ROUGHNESS = UV2.x;
		METALLIC = UV2.y;
	}
}
