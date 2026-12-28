// @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
//@ai:role=marking_shader|deps=docs|callers=procedural_textures.gd|risk=2
//@ai:tags=shader,marking,paint,relief,wear,normal

// @AI:INVARIANT geometry stays a flat quad: relief comes from the analytic normal, no extra vertices
shader_type spatial;
render_mode cull_disabled, diffuse_burley;

#include "res://scripts/mesh/texture/road_paint.gdshaderinc"

void fragment() {
	vec3 dpdx = dFdx(world_pos);
	vec3 dpdy = dFdy(world_pos);
	// @AI:WHY band-local uv: x spans 0..1 across the strip, so the shader can round both long edges
	// @AI:INVARIANT UV.x is across, UV.y is metres along; world gradient of x recovers the band width
	float du_dx = dFdx(UV.x);
	float du_dy = dFdy(UV.x);
	float area = dpdx.x * dpdy.z - dpdx.z * dpdy.x;
	float gx = 0.0;
	float gz = 0.0;
	if (abs(area) > 1e-9) {
		gx = (du_dx * dpdy.z - du_dy * dpdx.z) / area;
		gz = (du_dy * dpdx.x - du_dx * dpdy.x) / area;
	}
	float grad_len = length(vec2(gx, gz));
	float band_width = 1.0 / max(grad_len, 1e-6);
	float edge_dist = min(UV.x, 1.0 - UV.x) * band_width;
	float edge = 1.0 - smoothstep(0.0, 0.009, max(edge_dist, 0.0));
	vec3 paint_normal;
	float loss;
	road_paint(edge, UV.x * 0.16, loss, ALBEDO, paint_normal, ROUGHNESS);
	NORMAL = normalize(mat3(VIEW_MATRIX) * paint_normal);
	if (loss > 0.5) { discard; }
	SPECULAR = 0.19;
}
