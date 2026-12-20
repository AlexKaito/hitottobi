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

Dialogue_End_Phase :: enum {
	Normal,             // Regular dialogue with choices
	Repeat_Greeting,    // Encountered >1 time within reset window; shows "あれ、さっきの人" first
	Leaf_Hold,          // Reached leaf node with text; showing final text briefly
	Leaf_Fade_Out,      // Fading out the dialogue text box
	Waiting_Arrival,    // Text box hidden; "we have arrived" button visible
	Thank_You_Fade_In,  // Clicked "we have arrived"; character box fading in with "thank you"
	Thank_You_Hold,     // "thank you" box fully visible
	Passenger_Fade_Out, // "thank you" box and character sprite fade out -> empty car
}

Dialogue_State :: struct {
	loaded:           bool,
	start_pid:        string,
	current_idx:      int,
	passages:         [dynamic]Dialogue_Passage,

	end_phase:        Dialogue_End_Phase,
	phase_timer:      f32,
	box_alpha:        f32,
	arrive_btn_alpha: f32,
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

@(private="file")
enter_current_passage :: proc(d: ^Dialogue_State) {
	if !d.loaded || d.current_idx < 0 || d.current_idx >= len(d.passages) {
		return
	}

	passage := &d.passages[d.current_idx]
	d.phase_timer = 0.0
	d.arrive_btn_alpha = 0.0

	if len(passage.choices) == 0 {
		// Reached a leaf node: show final text briefly if present, then fade the box out
		d.box_alpha = 1.0
		if len(passage.text) > 0 && LEAF_TEXT_HOLD > 0.0 {
			d.end_phase = .Leaf_Hold
		} else {
			d.end_phase = .Leaf_Fade_Out
		}
	} else {
		d.end_phase = .Normal
		d.box_alpha = 1.0
	}
}

start_repeat_greeting :: proc(d: ^Dialogue_State) {
	d.end_phase = .Repeat_Greeting
	d.phase_timer = 0.0
	d.box_alpha = 1.0
	d.arrive_btn_alpha = 0.0
}

@(private="file")
finish_repeat_greeting :: proc(d: ^Dialogue_State) {
	if d.loaded {
		enter_current_passage(d)
	} else {
		// Character has no story JSON yet: fade out greeting and show "着きました"
		d.end_phase = .Leaf_Fade_Out
		d.phase_timer = 0.0
	}
}

unload_dialogue :: proc(d: ^Dialogue_State) {
	if !d.loaded && len(d.passages) == 0 {
		d^ = {}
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
		fmt.eprintf("[dialogue] No story JSON found at %s (skipping dialogue)\n", primary_path)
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
	enter_current_passage(d)

	fmt.printf("[dialogue] Loaded %s (%d passages, start pid=%s)\n", path, len(d.passages), d.start_pid)
	return d.loaded
}

update_dialogue :: proc(g: ^Game_State, dt: f32) {
	if !g.has_passenger {
		return
	}

	d := &g.dialogue
	fade_step := DIALOGUE_FADE_TIME > 0.0 ? dt / DIALOGUE_FADE_TIME : f32(1.0)
	passenger_step := PASSENGER_FADE_TIME > 0.0 ? dt / PASSENGER_FADE_TIME : f32(1.0)

	switch d.end_phase {
	case .Normal:
		d.box_alpha = 1.0
		d.arrive_btn_alpha = 0.0
		g.passenger_alpha = 1.0

	case .Repeat_Greeting:
		d.box_alpha = 1.0
		d.arrive_btn_alpha = 0.0
		g.passenger_alpha = 1.0
		d.phase_timer += dt
		if d.phase_timer >= REPEAT_GREETING_HOLD {
			finish_repeat_greeting(d)
		}

	case .Leaf_Hold:
		d.box_alpha = 1.0
		d.phase_timer += dt
		if d.phase_timer >= LEAF_TEXT_HOLD {
			d.end_phase = .Leaf_Fade_Out
			d.phase_timer = 0.0
		}

	case .Leaf_Fade_Out:
		d.box_alpha = max(f32(0.0), d.box_alpha - fade_step)
		if d.box_alpha <= 0.0 {
			d.end_phase = .Waiting_Arrival
			d.phase_timer = 0.0
		}

	case .Waiting_Arrival:
		d.box_alpha = 0.0
		d.arrive_btn_alpha = min(f32(1.0), d.arrive_btn_alpha + fade_step)

	case .Thank_You_Fade_In:
		d.arrive_btn_alpha = max(f32(0.0), d.arrive_btn_alpha - fade_step)
		d.box_alpha = min(f32(1.0), d.box_alpha + fade_step)
		if d.box_alpha >= 1.0 {
			d.end_phase = .Thank_You_Hold
			d.phase_timer = 0.0
		}

	case .Thank_You_Hold:
		d.arrive_btn_alpha = 0.0
		d.box_alpha = 1.0
		d.phase_timer += dt
		if d.phase_timer >= THANK_YOU_HOLD_TIME {
			d.end_phase = .Passenger_Fade_Out
			d.phase_timer = 0.0
		}

	case .Passenger_Fade_Out:
		d.box_alpha = max(f32(0.0), d.box_alpha - passenger_step)
		g.passenger_alpha = max(f32(0.0), g.passenger_alpha - passenger_step)
		if g.passenger_alpha <= 0.0 {
			drop_off_passenger(g)
		}
	}
}

draw_dialogue_ui :: proc(g: ^Game_State, sw, sh: f32, switch_btn: rl.Rectangle) {
	if !g.has_passenger {
		return
	}

	d := &g.dialogue
	s := ui_scale(sw, sh)

	// Shared scaled metrics (matches 1280x720 1:1, scales proportionally on fullscreen)
	box_margin := DIALOGUE_BOX_MARGIN * s
	pad_x := f32(18.0) * s
	pad_y := f32(16.0) * s
	border_thick := max(f32(1.0), s)
	dlg_font_size := DIALOGUE_FONT_SIZE * s
	choice_font_size := CHOICE_FONT_SIZE * s
	text_spacing := f32(1.0) * s
	line_spacing := f32(6.0) * s

	// 1. Character dialogue box at bottom-right (adjustable via DIALOGUE_BOX_* constants)
	box_w := sw * DIALOGUE_BOX_WIDTH_RATIO
	box_h := sh * DIALOGUE_BOX_HEIGHT_RATIO
	box := rl.Rectangle{
		x      = sw - box_w - box_margin,
		y      = sh - box_h - box_margin,
		width  = box_w,
		height = box_h,
	}

	passage: ^Dialogue_Passage = nil
	if d.loaded && d.current_idx >= 0 && d.current_idx < len(d.passages) {
		passage = &d.passages[d.current_idx]
	}

	show_repeat_greeting := d.end_phase == .Repeat_Greeting
	show_thank_you := d.end_phase == .Thank_You_Fade_In ||
	                  d.end_phase == .Thank_You_Hold ||
	                  d.end_phase == .Passenger_Fade_Out

	mouse := rl.GetMousePosition()
	clicked := rl.IsMouseButtonPressed(.LEFT)

	box_alpha := clamp(d.box_alpha, f32(0.0), f32(1.0))
	if box_alpha > 0.001 && (show_repeat_greeting || show_thank_you || passage != nil) {
		rl.DrawRectangleRec(box, rl.Color{80, 80, 88, u8(165.0 * box_alpha)})
		rl.DrawRectangleLinesEx(box, border_thick, rl.Color{255, 255, 255, u8(70.0 * box_alpha)})

		text_bounds := rl.Rectangle{
			x      = box.x + pad_x,
			y      = box.y + pad_y,
			width  = box.width - pad_x * 2,
			height = box.height - pad_y * 2,
		}

		display_text: string
		if show_repeat_greeting {
			display_text = REPEAT_GREETING_TEXT
		} else if show_thank_you {
			display_text = ARRIVAL_THANK_YOU_TEXT
		} else if passage != nil {
			display_text = passage.text
		}

		if len(display_text) > 0 {
			text_col := rl.Color{255, 255, 255, u8(255.0 * box_alpha)}
			draw_jp_text_wrapped(
				g.jp_font,
				display_text,
				text_bounds,
				dlg_font_size,
				text_col,
				text_spacing,
				line_spacing,
			)
		}

		if show_repeat_greeting && d.phase_timer > 0.15 && clicked && rl.CheckCollisionPointRec(mouse, box) {
			finish_repeat_greeting(d)
			clicked = false
		}
	}

	// 2. Choice buttons or "we have arrived" button stacked immediately to the right of "look forwards"
	choice_gap := CHOICE_GAP_FROM_SWITCH * s
	choice_btn_h := CHOICE_BTN_HEIGHT * s
	choice_btn_gap := CHOICE_BTN_GAP * s
	choice_min_w := CHOICE_MIN_WIDTH * s
	choice_pad_x := f32(36.0) * s

	choice_x := switch_btn.x + switch_btn.width + choice_gap
	max_choice_w := max(f32(120.0) * s, box.x - choice_x - f32(16.0) * s)
	stack_bottom := switch_btn.y + switch_btn.height

	if d.end_phase == .Normal && passage != nil && len(passage.choices) > 0 {
		count := len(passage.choices)
		btn_w := choice_min_w
		for ch in passage.choices {
			c_label := strings.clone_to_cstring(ch.label, context.temp_allocator)
			sz := measure_jp_text(g.jp_font, c_label, choice_font_size, text_spacing)
			btn_w = max(btn_w, sz.x + choice_pad_x)
		}
		btn_w = min(btn_w, max_choice_w)

		total_h := f32(count) * choice_btn_h + f32(max(0, count - 1)) * choice_btn_gap
		stack_top := stack_bottom - total_h

		for ch, i in passage.choices {
			rect := rl.Rectangle{
				x      = choice_x,
				y      = stack_top + f32(i) * (choice_btn_h + choice_btn_gap),
				width  = btn_w,
				height = choice_btn_h,
			}

			hovered := rl.CheckCollisionPointRec(mouse, rect)
			fill := hovered ? rl.Color{130, 130, 140, 200} : rl.Color{90, 90, 100, 165}
			rl.DrawRectangleRec(rect, fill)
			rl.DrawRectangleLinesEx(rect, border_thick, rl.Color{255, 255, 255, 70})

			c_label := strings.clone_to_cstring(ch.label, context.temp_allocator)
			text_size := measure_jp_text(g.jp_font, c_label, choice_font_size, text_spacing)
			text_pos := rl.Vector2{
				rect.x + (rect.width - text_size.x) * 0.5,
				rect.y + (rect.height - text_size.y) * 0.5,
			}
			draw_jp_text(g.jp_font, c_label, text_pos, choice_font_size, rl.WHITE, text_spacing)

			if hovered && clicked {
				next_idx := find_passage_index(d, ch.target_pid)
				if next_idx >= 0 {
					d.current_idx = next_idx
					enter_current_passage(d)
				}
				break
			}
		}
	} else {
		// Show fading "we have arrived" button once the leaf dialogue box has faded away
		btn_alpha := clamp(d.arrive_btn_alpha, f32(0.0), f32(1.0))
		if btn_alpha > 0.001 {
			sz := measure_jp_text(g.jp_font, ARRIVAL_BTN_TEXT, choice_font_size, text_spacing)
			btn_w := min(max(choice_min_w, sz.x + choice_pad_x), max_choice_w)

			rect := rl.Rectangle{
				x      = choice_x,
				y      = stack_bottom - choice_btn_h,
				width  = btn_w,
				height = choice_btn_h,
			}

			interactive := d.end_phase == .Waiting_Arrival && btn_alpha > 0.25
			hovered := interactive && rl.CheckCollisionPointRec(mouse, rect)
			fill := hovered ? rl.Color{130, 130, 140, u8(200.0 * btn_alpha)} : rl.Color{90, 90, 100, u8(165.0 * btn_alpha)}

			rl.DrawRectangleRec(rect, fill)
			rl.DrawRectangleLinesEx(rect, border_thick, rl.Color{255, 255, 255, u8(70.0 * btn_alpha)})

			text_pos := rl.Vector2{
				rect.x + (rect.width - sz.x) * 0.5,
				rect.y + (rect.height - sz.y) * 0.5,
			}
			draw_jp_text(
				g.jp_font,
				ARRIVAL_BTN_TEXT,
				text_pos,
				choice_font_size,
				rl.Color{255, 255, 255, u8(255.0 * btn_alpha)},
				text_spacing,
			)

			if interactive && hovered && clicked {
				d.end_phase = .Thank_You_Fade_In
				d.phase_timer = 0.0
			}
		}
	}
}