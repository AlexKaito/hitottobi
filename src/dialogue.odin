package main

import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

@(private="file")
Twine_Link_JSON :: struct {
	name: string,
	link: string,
	pid:  string,
}

@(private="file")
Twine_Passage_JSON :: struct {
	pid:   string,
	name:  string,
	text:  string,
	links: []Twine_Link_JSON,
}

@(private="file")
Twine_Story_JSON :: struct {
	name:      string,
	startnode: string,
	passages:  []Twine_Passage_JSON,
}

Dialogue_Choice :: struct {
	label:      string,
	target_pid: string,
}

Dialogue_Passage :: struct {
	pid:     string,
	name:    string,
	text:    string,
	choices: [dynamic]Dialogue_Choice,
}

Dialogue_State :: struct {
	loaded:      bool,
	start_pid:   string,
	current_idx: int,
	passages:    [dynamic]Dialogue_Passage,
}

// Removes Twine [[...]] link tags from passage body text and trims leftover blank lines.
@(private="file")
strip_twine_links :: proc(raw: string, allocator := context.allocator) -> string {
	b := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(raw) {
		if i + 1 < len(raw) && raw[i] == '[' && raw[i + 1] == '[' {
			end := strings.index(raw[i + 2:], "]]")
			if end >= 0 {
				i = i + 2 + end + 2
				continue
			}
		}
		strings.write_byte(&b, raw[i])
		i += 1
	}
	cleaned := strings.trim_space(strings.to_string(b))
	return strings.clone(cleaned, allocator)
}

find_passage_index :: proc(d: ^Dialogue_State, pid: string) -> int {
	for p, i in d.passages {
		if p.pid == pid {
			return i
		}
	}
	return -1
}

unload_dialogue :: proc(d: ^Dialogue_State) {
	if !d.loaded && len(d.passages) == 0 {
		return
	}
	delete(d.start_pid)
	for &p in d.passages {
		delete(p.pid)
		delete(p.name)
		delete(p.text)
		for &ch in p.choices {
			delete(ch.label)
			delete(ch.target_pid)
		}
		delete(p.choices)
	}
	delete(d.passages)
	d^ = {}
}

// Tries `primary_path` first (e.g. per-character JSON), then falls back to `fallback_path`.
load_dialogue_story :: proc(d: ^Dialogue_State, primary_path, fallback_path: cstring) -> bool {
	unload_dialogue(d)

	path: cstring = nil
	if primary_path != nil && len(primary_path) > 0 && rl.FileExists(primary_path) {
		path = primary_path
	} else if fallback_path != nil && len(fallback_path) > 0 && rl.FileExists(fallback_path) {
		path = fallback_path
	}

	if path == nil {
		fmt.eprintf("[dialogue] No story JSON found (%s / %s)\n", primary_path, fallback_path)
		return false
	}

	byte_size: c.int
	file_data := rl.LoadFileData(path, &byte_size)
	if file_data == nil || byte_size <= 0 {
		fmt.eprintf("[dialogue] Failed to read %s\n", path)
		return false
	}
	defer rl.UnloadFileData(file_data)

	raw_story: Twine_Story_JSON
	err := json.unmarshal(file_data[:byte_size], &raw_story, allocator = context.temp_allocator)
	if err != nil {
		fmt.eprintf("[dialogue] JSON parse error in %s: %v\n", path, err)
		return false
	}

	d.start_pid = strings.clone(raw_story.startnode)
	d.passages = make([dynamic]Dialogue_Passage, 0, len(raw_story.passages))

	for rp in raw_story.passages {
		p := Dialogue_Passage{
			pid     = strings.clone(rp.pid),
			name    = strings.clone(rp.name),
			text    = strip_twine_links(rp.text),
			choices = make([dynamic]Dialogue_Choice, 0, len(rp.links)),
		}
		for rl_link in rp.links {
			label := len(rl_link.name) > 0 ? rl_link.name : rl_link.link
			append(&p.choices, Dialogue_Choice{
				label      = strings.clone(label),
				target_pid = strings.clone(rl_link.pid),
			})
		}
		append(&d.passages, p)
	}

	d.current_idx = find_passage_index(d, d.start_pid)
	if d.current_idx < 0 && len(d.passages) > 0 {
		d.current_idx = 0
	}
	d.loaded = len(d.passages) > 0

	fmt.printf("[dialogue] Loaded %s (%d passages, start pid=%s)\n", path, len(d.passages), d.start_pid)
	return d.loaded
}

draw_dialogue_ui :: proc(g: ^Game_State, sw, sh: f32, switch_btn: rl.Rectangle) {
	if !g.has_passenger || !g.dialogue.loaded {
		return
	}
	if g.dialogue.current_idx < 0 || g.dialogue.current_idx >= len(g.dialogue.passages) {
		return
	}

	passage := &g.dialogue.passages[g.dialogue.current_idx]

	// 1. Character dialogue box at bottom-right (adjustable via DIALOGUE_BOX_* constants)
	box_w := sw * DIALOGUE_BOX_WIDTH_RATIO
	box_h := sh * DIALOGUE_BOX_HEIGHT_RATIO
	box := rl.Rectangle{
		x      = sw - box_w - DIALOGUE_BOX_MARGIN,
		y      = sh - box_h - DIALOGUE_BOX_MARGIN,
		width  = box_w,
		height = box_h,
	}

	rl.DrawRectangleRec(box, rl.Color{80, 80, 88, 165})
	rl.DrawRectangleLinesEx(box, 1, rl.Color{255, 255, 255, 70})

	pad_x: f32 = 18
	pad_y: f32 = 16
	text_bounds := rl.Rectangle{
		x      = box.x + pad_x,
		y      = box.y + pad_y,
		width  = box.width - pad_x * 2,
		height = box.height - pad_y * 2,
	}

	if len(passage.text) > 0 {
		draw_jp_text_wrapped(g.jp_font, passage.text, text_bounds, DIALOGUE_FONT_SIZE, rl.WHITE)
	}

	// 2. Dialogue choice buttons stacked vertically immediately to the right of "look forwards"
	choice_x := switch_btn.x + switch_btn.width + CHOICE_GAP_FROM_SWITCH
	max_choice_w := max(f32(120), box.x - choice_x - 16)

	has_links := len(passage.choices) > 0
	count := has_links ? len(passage.choices) : 1

	// Size all stacked buttons uniformly to fit the widest choice label
	btn_w := CHOICE_MIN_WIDTH
	if has_links {
		for ch in passage.choices {
			c_label := strings.clone_to_cstring(ch.label, context.temp_allocator)
			sz := measure_jp_text(g.jp_font, c_label, CHOICE_FONT_SIZE)
			btn_w = max(btn_w, sz.x + 36)
		}
	} else {
		sz := measure_jp_text(g.jp_font, DIALOGUE_END_BTN_TEXT, CHOICE_FONT_SIZE)
		btn_w = max(btn_w, sz.x + 36)
	}
	btn_w = min(btn_w, max_choice_w)

	total_h := f32(count) * CHOICE_BTN_HEIGHT + f32(max(0, count - 1)) * CHOICE_BTN_GAP
	stack_bottom := switch_btn.y + switch_btn.height
	stack_top := stack_bottom - total_h

	mouse := rl.GetMousePosition()
	clicked := rl.IsMouseButtonPressed(.LEFT)

	if has_links {
		for ch, i in passage.choices {
			rect := rl.Rectangle{
				x      = choice_x,
				y      = stack_top + f32(i) * (CHOICE_BTN_HEIGHT + CHOICE_BTN_GAP),
				width  = btn_w,
				height = CHOICE_BTN_HEIGHT,
			}

			hovered := rl.CheckCollisionPointRec(mouse, rect)
			fill := hovered ? rl.Color{130, 130, 140, 200} : rl.Color{90, 90, 100, 165}
			rl.DrawRectangleRec(rect, fill)
			rl.DrawRectangleLinesEx(rect, 1, rl.Color{255, 255, 255, 70})

			c_label := strings.clone_to_cstring(ch.label, context.temp_allocator)
			text_size := measure_jp_text(g.jp_font, c_label, CHOICE_FONT_SIZE)
			text_pos := rl.Vector2{
				rect.x + (rect.width - text_size.x) * 0.5,
				rect.y + (rect.height - text_size.y) * 0.5,
			}
			draw_jp_text(g.jp_font, c_label, text_pos, CHOICE_FONT_SIZE, rl.WHITE)

			if hovered && clicked {
				next_idx := find_passage_index(&g.dialogue, ch.target_pid)
				if next_idx >= 0 {
					g.dialogue.current_idx = next_idx
				}
				break
			}
		}
	} else {
		// End-of-branch fallback button so there is always a choice next to "look forwards"
		rect := rl.Rectangle{
			x      = choice_x,
			y      = stack_top,
			width  = btn_w,
			height = CHOICE_BTN_HEIGHT,
		}

		hovered := rl.CheckCollisionPointRec(mouse, rect)
		fill := hovered ? rl.Color{130, 130, 140, 200} : rl.Color{90, 90, 100, 165}
		rl.DrawRectangleRec(rect, fill)
		rl.DrawRectangleLinesEx(rect, 1, rl.Color{255, 255, 255, 70})

		text_size := measure_jp_text(g.jp_font, DIALOGUE_END_BTN_TEXT, CHOICE_FONT_SIZE)
		text_pos := rl.Vector2{
			rect.x + (rect.width - text_size.x) * 0.5,
			rect.y + (rect.height - text_size.y) * 0.5,
		}
		draw_jp_text(g.jp_font, DIALOGUE_END_BTN_TEXT, text_pos, CHOICE_FONT_SIZE, rl.WHITE)

		if hovered && clicked {
			drop_off_passenger(g)
			switch_scene(g, .Driving_Forward)
		}
	}
}