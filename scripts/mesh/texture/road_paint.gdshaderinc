// Same aggregate, paint thickness and ageing for ribbons and stencil masks.
uniform sampler2D pavement : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(0.72, 0.73, 0.70, 1.0);
uniform float wear_amount : hint_range(0.0, 1.0) = 0.32;

varying vec3 world_pos;
varying vec3 world_normal;

// @AI:WHY sin-free hash: sin() loses precision at large world coordinates and bands
float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}


void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}


void road_paint(float edge, float across, out float loss, out vec3 color, out vec3 paint_normal, out float rough) {
	vec3 dx = dFdx(world_pos);
	vec3 dy = dFdy(world_pos);
	float pixel = max(length(dx), length(dy));
	float detail = 1.0 - smoothstep(0.025, 0.14, pixel);
	vec2 pos = world_pos.xz;
	// Asphalt uses a four-metre tile. Keep the same phase across ribbon seams.
	vec3 stone = texture(pavement, pos * 0.25).rgb;
	float grit = clamp(dot(stone, vec3(0.21, 0.72, 0.07)) * 3.2, 0.0, 1.0);
	// Longitudinal scuffs follow the lane, with broken ends rather than continuous stripes.
	float grain = (grit - 0.5) * detail;
	float worn_area = value_noise(pos * 1.6 + 7.2);
	float flecks = value_noise(pos * 19.0 + 0.32 * worn_area);
	float fine = 1.0 - smoothstep(0.009, 0.052, pixel);
	float streak = value_noise(vec2(across * 46.0 + flecks * 0.44, worn_area * 5.0));
	float flake = smoothstep(0.55, 0.87, value_noise(pos * 9.0 + flecks * 0.5));
	float rub = smoothstep(0.42, 0.88, streak) * fine;
	float rim = edge * detail;
	float wear = wear_amount * (worn_area * 0.72 + rub * 0.39 + flake * fine * 0.47 + rim * 0.34);
	float damage = wear + wear_amount * ((flecks - 0.5) * fine - grain);
	float chips = smoothstep(0.46, 0.72, damage) * detail;
	loss = smoothstep(0.66, 0.78, damage) * fine;
	vec3 pigment = albedo_color.rgb * (0.99 + grain * 0.18 - wear * 0.38 - rim * 0.22);
	color = mix(pigment, stone * 0.48, chips * 0.94);
	rough = clamp(0.56 + wear * 0.32 + chips * 0.16, 0.0, 0.96);

	// Millimetre-scale paint film, with the asphalt relief showing through.
	float height = grain * 0.0012 - rim * 0.003 - chips * 0.0024;
	vec3 n = normalize(world_normal);
	vec3 r1 = cross(dy, n);
	vec3 r2 = cross(n, dx);
	float det = dot(dx, r1);
	vec3 grad = dFdx(height) * r1 + dFdy(height) * r2;
	vec3 bumped = normalize(n - sign(det) * grad / max(abs(det), 1e-10));
	paint_normal = bumped;
}
