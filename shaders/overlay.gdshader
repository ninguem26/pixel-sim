shader_type canvas_item;

uniform bool show_grid = false;
uniform bool show_checker = false;
uniform int phase = 0;
uniform vec2 chunk_size = vec2(20.0, 20.0);
uniform vec3 color0 = vec3(1.0, 0.353, 0.353);
uniform vec3 color1 = vec3(0.243, 0.878, 0.478);
uniform vec3 color2 = vec3(0.302, 0.549, 1.0);
uniform vec3 color3 = vec3(1.0, 0.847, 0.290);
uniform sampler2D active_map : hint_default_black, filter_nearest, repeat_disable;

void fragment() {
	ivec2 grid = textureSize(TEXTURE, 0);
	vec4 col = vec4(0.055, 0.067, 0.086, 1.0);
	if (grid.x > 0 && grid.y > 0) {
		ivec2 cell = ivec2(floor(UV * vec2(grid)));
		cell = clamp(cell, ivec2(0), grid - ivec2(1));
		col = texelFetch(TEXTURE, cell, 0);

		ivec2 csize = max(ivec2(chunk_size), ivec2(1));
		ivec2 chunk = cell / csize;
		ivec2 local = cell - chunk * csize;

		if (show_checker) {
			int pc = (chunk.x & 1) | ((chunk.y & 1) << 1);
			vec3 tint = color0;
			if (pc == 1) {
				tint = color1;
			} else if (pc == 2) {
				tint = color2;
			} else if (pc == 3) {
				tint = color3;
			}
			float amount = pc == phase ? 0.62 : 0.14;
			col.rgb = mix(col.rgb, tint, amount);
		}

		if (show_grid) {
			ivec2 map_size = textureSize(active_map, 0);
			ivec2 sample_at = chunk;
			if (map_size.x > 0 && map_size.y > 0) {
				sample_at = clamp(chunk, ivec2(0), map_size - ivec2(1));
			}
			bool border = local.x == 0 || local.y == 0 || local.x == csize.x - 1 || local.y == csize.y - 1;
			float on = texelFetch(active_map, sample_at, 0).r;
			if (on > 0.5) {
				col.rgb = mix(col.rgb, vec3(0.35, 1.0, 0.55), border ? 0.78 : 0.16);
			} else if (border) {
				col.rgb = mix(col.rgb, vec3(0.62, 0.68, 0.78), 0.45);
			}
		}
	}
	COLOR = col;
}
