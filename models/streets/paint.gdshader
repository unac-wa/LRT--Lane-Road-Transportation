shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D coating : source_color, filter_linear_mipmap, repeat_enable;

uniform sampler2D lettering : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

// Mesh colour carries the linear finish, alpha masks static LED diffusers.
void fragment() {
	float grain = texture(coating, UV).r;
	ALBEDO = COLOR.rgb * grain;
	ROUGHNESS = clamp(UV2.x + (0.91 - grain) * 0.5, 0.18, 1.0);
	METALLIC = max(UV2.y, 0.0);
	if (UV2.y < 0.0) {
		ALBEDO = texture(lettering, UV).rgb;
	}
	EMISSION = COLOR.rgb * COLOR.a * 1.2;
}
