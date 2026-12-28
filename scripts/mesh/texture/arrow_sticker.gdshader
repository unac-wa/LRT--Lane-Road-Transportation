// @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
//@ai:role=arrow_sticker_shader|deps=marking.gdshader|callers=procedural_textures.gd|risk=2
//@ai:tags=shader,arrow,sticker,relief,bevel,shadow,paint

// @AI:INVARIANT one flat textured quad: relief comes from the analytic normal of the alpha silhouette
shader_type spatial;
render_mode cull_disabled, diffuse_burley, depth_draw_opaque;

// @AI:VAR paint film: white glyph texture tinted down to asphalt marking level
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
#include "res://scripts/mesh/texture/road_paint.gdshaderinc"

// Measure the silhouette on both sides of the pixel, including cropped texture edges.
float mask_at(vec2 uv) {
	float a = texture(albedo_texture, uv).a;
	return any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0))) ? 0.0 : a;
}

void fragment() {
	vec2 dx = dFdx(world_pos.xz);
	vec2 dy = dFdy(world_pos.xz);
	float area = dx.x * dy.y - dx.y * dy.x;
	mat2 uv_grad = mat2(dFdx(UV), dFdy(UV)) * mat2(vec2(dy.y, -dx.y), vec2(-dy.x, dx.x));
	uv_grad *= sign(area) / max(abs(area), 1e-10);
	float pixel = max(length(dx), length(dy));
	float fade = 1.0 - smoothstep(0.023, 0.11, pixel);
	float radius = clamp(pixel * 1.4, 0.012, 0.036);
	vec2 x = uv_grad[0] * radius;
	vec2 z = uv_grad[1] * radius;
	vec2 slope = vec2(mask_at(UV - x) - mask_at(UV + x), mask_at(UV - z) - mask_at(UV + z));
	float edge = min(length(slope), 1.0) * fade;
	float width = 1.0 / max(length(vec2(uv_grad[0].x, uv_grad[1].x)), 0.01);
	float loss;
	vec3 paint_normal;
	road_paint(edge, UV.x * width, loss, ALBEDO, paint_normal, ROUGHNESS);
	// The rounded shoulder catches light while the exposed side stays darker.
	paint_normal = normalize(paint_normal + vec3(slope.x, 0.0, slope.y) * fade * 0.78);
	NORMAL = normalize(mat3(VIEW_MATRIX) * paint_normal);
	ALPHA = texture(albedo_texture, UV).a * (1.0 - loss);
	ALPHA_SCISSOR_THRESHOLD = 0.42;
	SPECULAR = 0.24;
}
