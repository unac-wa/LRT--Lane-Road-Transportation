shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;

// One opaque cutout covers both the lit lens and the middle display.
uniform float sim_seconds = 0.0;
instance uniform float deadline = -1.0;
instance uniform float turn = 0.0;
instance uniform float band = 0.0;
const int DIGITS[10] = {63, 6, 91, 79, 102, 109, 125, 7, 127, 111};

float segment(vec2 p) {
	p = abs(p);
	return max(p.y - 0.008, p.x + p.y * 0.65 - 0.041);
}

float numeral(vec2 p, int n) {
	int bits = DIGITS[n];
	float y = abs(p.y);
	int h = y < 0.042 ? 64 : (p.y > 0.0 ? 1 : 8);
	int v = p.x > 0.0 ? (p.y > 0.0 ? 2 : 4) : (p.y > 0.0 ? 32 : 16);
	float horizontal = segment(vec2(p.x, y - (h == 64 ? 0.0 : 0.084)));
	float vertical = segment(vec2(y - 0.042, abs(p.x) - 0.043));
	return min((bits & h) != 0 ? horizontal : 1.0, (bits & v) != 0 ? vertical : 1.0);
}

void fragment() {
	vec2 p = vec2(UV.x - 0.5, 0.5 - UV.y) * vec2(0.24, 0.24 + abs(band) * 0.27);
	p.y -= band * 0.135;
	float pixel = fwidth(p.x) + fwidth(p.y);
	float edge = length(p) - 0.110;
	if (abs(p.y) < 0.135 && turn != 0.0) {
		float x = p.x * turn;
		float y = abs(p.y);
		float shaft = max(max(-0.094 - x, x - 0.059), y - 0.019);
		float tip = max(abs(x + y - 0.074) * 0.707 - 0.019, y - 0.083);
		edge = min(shaft, tip);
	} else if (abs(p.y) >= 0.135 && band != 0.0 && pixel < 0.085) {
		float left = deadline - sim_seconds;
		if (left > 0.0 && left <= 99.0) {
			int seconds = int(ceil(left));
			vec2 q = vec2(abs(p.x) - 0.059, p.y + band * 0.27);
			if (p.x < 0.0) { q.x = -q.x; }
			edge = numeral(q, p.x < 0.0 ? seconds / 10 : seconds % 10);
		}
	}
	if (edge > 0.009) { discard; }
	// Fade the LED lattice before it aliases at driving distance.
	vec2 cell = fract(p / 0.008) - 0.5;
	float dots = 1.0 - smoothstep(0.24, 0.51, length(cell));
	float leds = mix(0.32 + 0.95 * dots, 1.0, smoothstep(0.003, 0.011, pixel));
	float intensity = 1.0 - smoothstep(-0.003, 0.003, edge);
	float scatter = 0.28 * (1.0 - smoothstep(0.0, 0.009, edge));
	vec3 color = band > 0.0 ? vec3(1.0, 0.044, 0.009)
		: (band < 0.0 ? vec3(0.004, 1.0, 0.40) : vec3(1.0, 0.50, 0.006));
	ALBEDO = vec3(0.006, 0.009, 0.014) + color * (leds * intensity * 1.30 + scatter);
}
