package main

import "core:c"
import "core:fmt"
import rl "vendor:raylib"

Corruption_Layer :: struct {
	tex:    rl.Texture2D,
	pixels: []u8,
	width:  i32,
	height: i32,
	timer:  f32,
}

init_corruption_layer :: proc(width, height: i32) -> Corruption_Layer {
	layer := Corruption_Layer{
		width  = width,
		height = height,
	}
	if width <= 0 || height <= 0 {
		return layer
	}

	layer.pixels = make([]u8, int(width) * int(height) * 4)

	img := rl.GenImageColor(c.int(width), c.int(height), rl.BLANK)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	layer.tex = rl.LoadTextureFromImage(img)
	rl.UnloadImage(img)

	if layer.tex.id == 0 {
		delete(layer.pixels)
		layer.pixels = nil
		return layer
	}

	rl.SetTextureFilter(layer.tex, .POINT)
	return layer
}

unload_corruption_layer :: proc(layer: ^Corruption_Layer) {
	if layer.tex.id != 0 {
		rl.UnloadTexture(layer.tex)
		layer.tex.id = 0
	}
	if layer.pixels != nil {
		delete(layer.pixels)
		layer.pixels = nil
	}
}

@(private="file")
random_f64 :: proc() -> f64 {
	// 48-bit uniform float in [0, 1) using raylib's already-seeded RNG
	hi := u64(rl.GetRandomValue(0, c.int((1 << 24) - 1)))
	lo := u64(rl.GetRandomValue(0, c.int((1 << 24) - 1)))
	return f64((hi << 24) | lo) / f64(u64(1) << 48)
}

@(private="file")
apply_decay_multiplier :: proc(base_decay: f32) -> f64 {
	lo := min(f64(CORRUPTION_DECAY_MULT_MIN), f64(CORRUPTION_DECAY_MULT_MAX))
	hi := max(f64(CORRUPTION_DECAY_MULT_MIN), f64(CORRUPTION_DECAY_MULT_MAX))
	mult := lo + random_f64() * (hi - lo)
	return clamp(f64(base_decay) * mult, f64(0.0), f64(1.0))
}

@(private="file")
write_random_pixel :: proc(
	layer: ^Corruption_Layer,
	pixel_idx: int,
	shift_color: rl.Color,
	shift_strength: f32,
) {
	off := pixel_idx * 4
	mix := clamp(shift_strength, f32(0.0), f32(1.0))

	if mix <= 0.0 {
		layer.pixels[off + 0] = u8(rl.GetRandomValue(0, 255))
		layer.pixels[off + 1] = u8(rl.GetRandomValue(0, 255))
		layer.pixels[off + 2] = u8(rl.GetRandomValue(0, 255))
		layer.pixels[off + 3] = 255
		return
	}

	inv := f32(1.0) - mix
	base_r := f32(rl.GetRandomValue(0, 255))
	base_g := f32(rl.GetRandomValue(0, 255))
	base_b := f32(rl.GetRandomValue(0, 255))

	layer.pixels[off + 0] = u8(clamp(base_r * inv + f32(shift_color.r) * mix + 0.5, f32(0.0), f32(255.0)))
	layer.pixels[off + 1] = u8(clamp(base_g * inv + f32(shift_color.g) * mix + 0.5, f32(0.0), f32(255.0)))
	layer.pixels[off + 2] = u8(clamp(base_b * inv + f32(shift_color.b) * mix + 0.5, f32(0.0), f32(255.0)))
	layer.pixels[off + 3] = 255
}

@(private="file")
decay_vertical_from :: proc(
	layer: ^Corruption_Layer,
	x, start_y: int,
	v_initial, v_decay: f64,
	shift_color: rl.Color,
	shift_strength: f32,
	corrupted_count: ^int,
	min_y, max_y: ^int,
) {
	width := int(layer.width)
	height := int(layer.height)

	// Downward decay to the bottom edge (keeps decaying on misses, no wrap)
	chance := v_initial
	for y := start_y + 1; y < height; y += 1 {
		if chance <= 0.0 {
			break
		}
		if random_f64() < chance {
			write_random_pixel(layer, y * width + x, shift_color, shift_strength)
			corrupted_count^ += 1
			if y > max_y^ {
				max_y^ = y
			}
		}
		chance *= v_decay
	}

	// Upward decay to the top edge (keeps decaying on misses, no wrap)
	chance = v_initial
	for y := start_y - 1; y >= 0; y -= 1 {
		if chance <= 0.0 {
			break
		}
		if random_f64() < chance {
			write_random_pixel(layer, y * width + x, shift_color, shift_strength)
			corrupted_count^ += 1
			if y < min_y^ {
				min_y^ = y
			}
		}
		chance *= v_decay
	}
}

trigger_corruption_event :: proc(layer: ^Corruption_Layer, upload: bool = true) -> int {
	if layer.tex.id == 0 || len(layer.pixels) == 0 {
		return 0
	}

	width := int(layer.width)
	height := int(layer.height)
	total_pixels := width * height
	if total_pixels <= 0 {
		return 0
	}

	is_big := random_f64() < f64(CORRUPTION_BIG_CHANCE)

	h_initial := is_big ? f64(CORRUPTION_BIG_H_INITIAL) : f64(CORRUPTION_SPREAD_INITIAL)
	h_decay   := apply_decay_multiplier(is_big ? CORRUPTION_BIG_H_DECAY : CORRUPTION_SPREAD_DECAY)
	v_initial := is_big ? f64(CORRUPTION_BIG_V_INITIAL) : f64(CORRUPTION_VERTICAL_INITIAL)
	v_decay   := apply_decay_multiplier(is_big ? CORRUPTION_BIG_V_DECAY : CORRUPTION_VERTICAL_DECAY)
	shift_col := is_big ? CORRUPTION_BIG_SHIFT_COLOR    : rl.Color{0, 0, 0, 0}
	shift_str := is_big ? CORRUPTION_BIG_SHIFT_STRENGTH : f32(0.0)

	idx := int(rl.GetRandomValue(0, c.int(total_pixels - 1)))
	start_x := idx % width
	start_y := idx / width
	row_start := start_y * width

	corrupted_count := 0
	min_x := start_x
	max_x := start_x
	min_y := start_y
	max_y := start_y

	// Seed pixel + upward & downward decay
	write_random_pixel(layer, idx, shift_col, shift_str)
	corrupted_count += 1
	decay_vertical_from(
		layer, start_x, start_y, v_initial, v_decay,
		shift_col, shift_str, &corrupted_count, &min_y, &max_y,
	)

	// Rightward decay to the right edge (keeps decaying on misses, no row wrap)
	chance := h_initial
	for x := start_x + 1; x < width; x += 1 {
		if chance <= 0.0 {
			break
		}
		if random_f64() < chance {
			write_random_pixel(layer, row_start + x, shift_col, shift_str)
			corrupted_count += 1
			if x > max_x {
				max_x = x
			}
			decay_vertical_from(
				layer, x, start_y, v_initial, v_decay,
				shift_col, shift_str, &corrupted_count, &min_y, &max_y,
			)
		}
		chance *= h_decay
	}

	// Leftward decay to the left edge (keeps decaying on misses, no row wrap)
	chance = h_initial
	for x := start_x - 1; x >= 0; x -= 1 {
		if chance <= 0.0 {
			break
		}
		if random_f64() < chance {
			write_random_pixel(layer, row_start + x, shift_col, shift_str)
			corrupted_count += 1
			if x < min_x {
				min_x = x
			}
			decay_vertical_from(
				layer, x, start_y, v_initial, v_decay,
				shift_col, shift_str, &corrupted_count, &min_y, &max_y,
			)
		}
		chance *= h_decay
	}

	if upload {
		rl.UpdateTexture(layer.tex, raw_data(layer.pixels))
	}

	kind: string = is_big ? "BIG" : "normal"
	fmt.printf(
		"[corruption:%s] seed=(%d, %d), x=[%d..%d], y=[%d..%d], h_decay=%.3f, v_decay=%.3f, corrupted=%d pixel(s)\n",
		kind, start_x, start_y, min_x, max_x, min_y, max_y, h_decay, v_decay, corrupted_count,
	)
	return corrupted_count
}

update_corruption_layer :: proc(layer: ^Corruption_Layer, dt: f32) {
	if layer.tex.id == 0 || CORRUPTION_INTERVAL <= 0.0 {
		return
	}

	triggered := false
	layer.timer += dt
	for layer.timer >= CORRUPTION_INTERVAL {
		layer.timer -= CORRUPTION_INTERVAL
		trigger_corruption_event(layer, upload = false)
		triggered = true
	}

	if triggered {
		rl.UpdateTexture(layer.tex, raw_data(layer.pixels))
	}
}

draw_corruption_layer :: proc(layer: ^Corruption_Layer, dest: rl.Rectangle) {
	if layer.tex.id == 0 {
		return
	}
	src := rl.Rectangle{0, 0, f32(layer.width), f32(layer.height)}
	rl.DrawTexturePro(layer.tex, src, dest, {0, 0}, 0, rl.WHITE)
}