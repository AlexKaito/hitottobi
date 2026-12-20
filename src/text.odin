package main

import "core:c"
import "core:fmt"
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
	if !rl.FileExists(path) {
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

// Loads a Japanese-capable font, baking ASCII + Hiragana + Katakana + punctuation
// + any Kanji present in extra_text, assets_raw/jp_chars.txt, or assets_raw/story.json.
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

	// ASCII
	for r in rune(0x0020) ..= rune(0x007E) { add_unique_rune(&codepoints, &seen, r) }
	// CJK punctuation (。、「」！？ etc.)
	for r in rune(0x3000) ..= rune(0x303F) { add_unique_rune(&codepoints, &seen, r) }
	// Hiragana
	for r in rune(0x3040) ..= rune(0x309F) { add_unique_rune(&codepoints, &seen, r) }
	// Katakana
	for r in rune(0x30A0) ..= rune(0x30FF) { add_unique_rune(&codepoints, &seen, r) }
	// Fullwidth ASCII & punctuation
	for r in rune(0xFF01) ..= rune(0xFF60) { add_unique_rune(&codepoints, &seen, r) }

	// Any Kanji/symbols in UI labels or dialogue files
	for r in extra_text {
		add_unique_rune(&codepoints, &seen, r)
	}
	add_runes_from_file(&codepoints, &seen, "assets_raw/jp_chars.txt")
	add_runes_from_file(&codepoints, &seen, "assets_raw/story.json")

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