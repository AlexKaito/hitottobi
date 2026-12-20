package main

import "core:c"
import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import rl "vendor:raylib"

JP_Font :: struct {
	font:   rl.Font,
	loaded: bool,
}

@(private="file")
add_unique_rune :: proc(list: ^[dynamic]rune, seen: ^map[rune]struct{}, r: rune) {
	if r < 0x20 {
		return
	}
	if _, ok := seen[r]; !ok {
		seen[r] = {}
		append(list, r)
	}
}

@(private="file")
add_runes_from_file :: proc(list: ^[dynamic]rune, seen: ^map[rune]struct{}, path: cstring) {
	if path == nil || len(path) == 0 || !rl.FileExists(path) {
		return
	}
	byte_size: c.int
	data := rl.LoadFileData(path, &byte_size)
	if data == nil || byte_size <= 0 {
		return
	}
	defer rl.UnloadFileData(data)

	text := string(data[:byte_size])
	for r in text {
		add_unique_rune(list, seen, r)
	}
}

load_jp_font :: proc(font_size: i32, extra_text: string = "") -> JP_Font {
	candidates := [?]cstring{
		"assets_raw/fonts/jp.ttf",
		"assets_raw/fonts/jp.otf",
		"/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf",
		"/usr/share/fonts/truetype/vlgothic/VL-Gothic-Regular.ttf",
		"/usr/share/fonts/truetype/noto/NotoSansJP-Regular.ttf",
		"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
	}

	chosen: cstring = nil
	for path in candidates {
		if rl.FileExists(path) {
			chosen = path
			break
		}
	}

	if chosen == nil {
		fmt.eprintln("[font] No Japanese font found. Install one on Pi with:")
		fmt.eprintln("       sudo apt install fonts-ipafont-gothic")
		fmt.eprintln("       or place a .ttf file at assets_raw/fonts/jp.ttf")
		return JP_Font{font = rl.GetFontDefault(), loaded = false}
	}

	codepoints := make([dynamic]rune, 0, 1024)
	defer delete(codepoints)
	seen := make(map[rune]struct{}, 1024)
	defer delete(seen)

	for r in rune(0x0020) ..= rune(0x007E) { add_unique_rune(&codepoints, &seen, r) }
	for r in rune(0x3000) ..= rune(0x303F) { add_unique_rune(&codepoints, &seen, r) }
	for r in rune(0x3040) ..= rune(0x309F) { add_unique_rune(&codepoints, &seen, r) }
	for r in rune(0x30A0) ..= rune(0x30FF) { add_unique_rune(&codepoints, &seen, r) }
	for r in rune(0xFF01) ..= rune(0xFF60) { add_unique_rune(&codepoints, &seen, r) }

	for r in extra_text {
		add_unique_rune(&codepoints, &seen, r)
	}
	add_runes_from_file(&codepoints, &seen, "assets_raw/jp_chars.txt")

	// Automatically scan every character's JSON story file for Kanji & symbols
	for def in CHARACTER_DEFS {
		add_runes_from_file(&codepoints, &seen, def.story_path)
		add_runes_from_file(&codepoints, &seen, def.fallback_story_path)
	}

	font := rl.LoadFontEx(
		chosen,
		c.int(font_size),
		raw_data(codepoints),
		c.int(len(codepoints)),
	)
	if font.texture.id == 0 {
		fmt.eprintf("[font] Failed to load %s, falling back to default font\n", chosen)
		return JP_Font{font = rl.GetFontDefault(), loaded = false}
	}

	rl.SetTextureFilter(font.texture, .BILINEAR)
	fmt.printf("[font] Loaded %s (%d glyphs)\n", chosen, len(codepoints))
	return JP_Font{font = font, loaded = true}
}

unload_jp_font :: proc(jf: ^JP_Font) {
	if jf.loaded && jf.font.texture.id != 0 {
		rl.UnloadFont(jf.font)
		jf.loaded = false
	}
}

draw_jp_text :: proc(
	jf: JP_Font,
	text: cstring,
	pos: rl.Vector2,
	font_size: f32,
	color: rl.Color,
	spacing: f32 = 1.0,
) {
	rl.DrawTextEx(jf.font, text, pos, font_size, spacing, color)
}

measure_jp_text :: proc(
	jf: JP_Font,
	text: cstring,
	font_size: f32,
	spacing: f32 = 1.0,
) -> rl.Vector2 {
	return rl.MeasureTextEx(jf.font, text, font_size, spacing)
}

// Word-wraps English by spaces and Japanese character-by-character inside `bounds`.
draw_jp_text_wrapped :: proc(
	jf: JP_Font,
	text: string,
	bounds: rl.Rectangle,
	font_size: f32,
	color: rl.Color,
	spacing: f32 = 1.0,
	line_spacing: f32 = 6.0,
) {
	if len(text) == 0 || bounds.width <= 0 {
		return
	}

	y := bounds.y
	line_h := font_size + line_spacing

	paragraphs := strings.split(text, "\n", context.temp_allocator)
	for para in paragraphs {
		tokens := make([dynamic]string, 0, 32, context.temp_allocator)
		i := 0
		for i < len(para) {
			r, size := utf8.decode_rune_in_string(para[i:])
			if r == ' ' || r == '\t' {
				append(&tokens, " ")
				i += size
			} else if r < 0x80 {
				start := i
				i += size
				for i < len(para) {
					nr, nsize := utf8.decode_rune_in_string(para[i:])
					if nr == ' ' || nr == '\t' || nr >= 0x80 {
						break
					}
					i += nsize
				}
				append(&tokens, para[start:i])
			} else {
				append(&tokens, para[i : i+size])
				i += size
			}
		}

		line := strings.builder_make(context.temp_allocator)
		for tok in tokens {
			cur := strings.to_string(line)
			if len(cur) == 0 && tok == " " {
				continue
			}

			candidate := fmt.ctprintf("%s%s", cur, tok)
			if len(cur) > 0 && measure_jp_text(jf, candidate, font_size, spacing).x > bounds.width {
				if y + font_size <= bounds.y + bounds.height {
					draw_jp_text(
						jf,
						strings.clone_to_cstring(cur, context.temp_allocator),
						{bounds.x, y},
						font_size,
						color,
						spacing,
					)
				}
				y += line_h
				strings.builder_reset(&line)
				if tok != " " {
					strings.write_string(&line, tok)
				}
			} else {
				strings.write_string(&line, tok)
			}
		}

		rem := strings.to_string(line)
		if len(rem) > 0 && y + font_size <= bounds.y + bounds.height {
			draw_jp_text(
				jf,
				strings.clone_to_cstring(rem, context.temp_allocator),
				{bounds.x, y},
				font_size,
				color,
				spacing,
			)
			y += line_h
		} else if len(para) == 0 {
			y += line_h
		}
	}
}