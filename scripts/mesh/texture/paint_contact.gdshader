shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;

uniform bool stencil = false;
uniform sampler2D glyph : filter_linear_mipmap_anisotropic, repeat_disable;
const float RADIUS = 0.022;
varying vec3 position_ws;

void vertex() {
	// Keep the shadow beneath the opaque film, above lane tints.
	VERTEX.y -= 0.003;
	if (!stencil) {
		VERTEX.xz += UV2 * RADIUS;
	}
	position_ws = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 dx = dFdx(position_ws);
	vec3 dy = dFdy(position_ws);
	float pixel = max(length(dx), length(dy));
	float fade = 1.0 - smoothstep(0.016, 0.070, pixel);
	float shade;
	if (stencil) {
		// Spread coverage beyond the glyph without shading the rectangular decal.
		vec2 x = dFdx(UV) * (RADIUS / max(length(dx), 0.001));
		vec2 y = dFdy(UV) * (RADIUS / max(length(dy), 0.001));
		shade = texture(glyph, UV + x).a + texture(glyph, UV - x).a
			+ texture(glyph, UV + y).a + texture(glyph, UV - y).a;
		shade = min(shade * 0.6, 1.0);
	} else {
		// Convert barycentric slopes to metres on the road plane.
		vec3 cx = dFdx(COLOR.rgb);
		vec3 cy = dFdy(COLOR.rgb);
		vec3 gx = cx * dy.z - cy * dx.z;
		vec3 gz = cy * dx.x - cx * dy.x;
		float area = abs(dx.x * dy.z - dx.z * dy.x);
		vec3 distances = COLOR.rgb * area / max(sqrt(gx * gx + gz * gz), vec3(1e-12));
		shade = smoothstep(0.0, RADIUS, min(distances.r, min(distances.g, distances.b)));
	}
	ALBEDO = vec3(0.0);
	ALPHA = shade * fade * 0.41;
}
