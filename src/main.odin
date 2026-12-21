package main

import "core:fmt"
import "core:sync"
import rl "vendor:raylib"

main :: proc() {
	rl.SetConfigFlags({.VSYNC_HINT, .WINDOW_RESIZABLE})
	rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, "Hitottobi")
	if !rl.IsWindowReady() {
		fmt.eprintln("[fatal] Failed to initialize graphics window.")
		fmt.eprintln("        On Raspberry Pi 4B, launch with:")
		fmt.eprintln("        MESA_GL_VERSION_OVERRIDE=3.3 MESA_GLSL_VERSION_OVERRIDE=330 ./hitottobi")
		return
	}
	defer rl.CloseWindow()

	if START_FULLSCREEN {
		toggle_fullscreen()
	}

	rl.SetTargetFPS(60)

	g := init_game_state()
	defer destroy_game_state(&g)

	for !rl.WindowShouldClose() {
		free_all(context.temp_allocator)
		dt := rl.GetFrameTime()

		update_idle_timer(&g, dt)
		update_encounter_timers(&g, dt)
		update_corruption_layer(&g.corruption, dt)
		sync_cd_bridge(&g)

		// Fullscreen toggle: F, F11, or Alt+Enter
		alt_held := rl.IsKeyDown(.LEFT_ALT) || rl.IsKeyDown(.RIGHT_ALT)
		if rl.IsKeyPressed(.F11) || rl.IsKeyPressed(.F) || (alt_held && rl.IsKeyPressed(.ENTER)) {
			toggle_fullscreen()
		}

		// Live animation speed controls: [ slower, ] faster, 0 reset
		if rl.IsKeyPressed(.LEFT_BRACKET) {
			g.anim_speed = max(f32(0.1), g.anim_speed - 0.1)
			fmt.printf("[anim] speed: %.1fx (road %.1f fps, car %.1f fps)\n",
				g.anim_speed, g.bg_road.fps * g.anim_speed, g.bg_car.fps * g.anim_speed)
		}
		if rl.IsKeyPressed(.RIGHT_BRACKET) {
			g.anim_speed = min(f32(5.0), g.anim_speed + 0.1)
			fmt.printf("[anim] speed: %.1fx (road %.1f fps, car %.1f fps)\n",
				g.anim_speed, g.bg_road.fps * g.anim_speed, g.bg_car.fps * g.anim_speed)
		}
		if rl.IsKeyPressed(.ZERO) {
			g.anim_speed = DEFAULT_ANIM_SPEED
			fmt.printf("[anim] speed reset: %.1fx\n", g.anim_speed)
		}

		// Scene toggle shortcut
		if rl.IsKeyPressed(.SPACE) {
			toggle_scene(&g)
		}

		// Test shortcut: trigger one corruption burst immediately
		if rl.IsKeyPressed(.G) {
			trigger_corruption_event(&g.corruption)
		}

		// Update active scene animations & timers
		anim_dt := dt * g.anim_speed
		switch g.scene {
		case .Driving_Forward:
			update_road_prompt(&g, dt)
			update_sprite_anim(&g.bg_road, anim_dt)
		case .Side_Dialogue:
			update_dialogue(&g, dt)
			update_sprite_anim(&g.bg_car, anim_dt)
			if g.has_passenger {
				update_sprite_anim(&g.passenger.anim, anim_dt)
			}
		}

		// Render
		sw := f32(rl.GetScreenWidth())
		sh := f32(rl.GetScreenHeight())
		screen := rl.Rectangle{0, 0, sw, sh}

		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)

		switch g.scene {
		case .Driving_Forward:
			draw_sprite_anim(&g.bg_road, screen)
			draw_corruption_layer(&g.corruption, screen)
			draw_road_prompt_box(&g, sw, sh)
		case .Side_Dialogue:
			draw_sprite_anim(&g.bg_car, screen)
			if g.has_passenger {
				alpha := clamp(g.passenger_alpha, f32(0.0), f32(1.0))
				tint := rl.Color{255, 255, 255, u8(255.0 * alpha)}
				draw_sprite_anim(&g.passenger.anim, screen, tint)
			}
			draw_corruption_layer(&g.corruption, screen)
		}

		switch_btn := draw_switch_scene_button(&g, sw, sh)
		if g.scene == .Side_Dialogue {
			draw_dialogue_ui(&g, sw, sh, switch_btn)
		}
		rl.EndDrawing()
	}
}

toggle_fullscreen :: proc() {
	if !rl.IsWindowFullscreen() {
		monitor := rl.GetCurrentMonitor()
		rl.SetWindowSize(rl.GetMonitorWidth(monitor), rl.GetMonitorHeight(monitor))
		rl.ToggleFullscreen()
	} else {
		rl.ToggleFullscreen()
		rl.SetWindowSize(WINDOW_WIDTH, WINDOW_HEIGHT)
	}
}

switch_scene :: proc(g: ^Game_State, next: Scene) {
	g.scene = next
	g.idle_timer = 0

	switch next {
	case .Driving_Forward:
		g.road_prompt_phase = .Hidden
		g.road_prompt_timer = 0
		g.road_prompt_alpha = 0
		reset_sprite_anim(&g.bg_road)
	case .Side_Dialogue:
		reset_sprite_anim(&g.bg_car)
		if g.has_passenger {
			reset_sprite_anim(&g.passenger.anim)
		}
	}
}

toggle_scene :: proc(g: ^Game_State) {
	next := g.scene == .Driving_Forward ? Scene.Side_Dialogue : Scene.Driving_Forward
	switch_scene(g, next)
}

update_road_prompt :: proc(g: ^Game_State, dt: f32) {
	if g.has_passenger {
		g.road_prompt_phase = .Hidden
		g.road_prompt_timer = 0
		g.road_prompt_alpha = 0
		return
	}

	switch g.road_prompt_phase {
	case .Hidden:
		g.road_prompt_alpha = 0
		g.road_prompt_timer += dt
		if g.road_prompt_timer >= ROAD_PROMPT_INTERVAL {
			g.road_prompt_phase = .Fading_In
			g.road_prompt_timer = 0
		}
	case .Fading_In:
		g.road_prompt_alpha = min(f32(1.0), g.road_prompt_alpha + dt / ROAD_PROMPT_FADE)
		if g.road_prompt_alpha >= 1.0 {
			g.road_prompt_phase = .Visible
			g.road_prompt_timer = 0
		}
	case .Visible:
		g.road_prompt_alpha = 1.0
		g.road_prompt_timer += dt
		if g.road_prompt_timer >= ROAD_PROMPT_DURATION {
			g.road_prompt_phase = .Fading_Out
			g.road_prompt_timer = 0
		}
	case .Fading_Out:
		g.road_prompt_alpha = max(f32(0.0), g.road_prompt_alpha - dt / ROAD_PROMPT_FADE)
		if g.road_prompt_alpha <= 0.0 {
			g.road_prompt_phase = .Hidden
			g.road_prompt_timer = 0
		}
	}
}

draw_prompt_choice_button :: proc(
	jf: JP_Font,
	rect: rl.Rectangle,
	label: cstring,
	hovered: bool,
	alpha: f32,
	scale: f32,
) {
	border_thick := max(f32(1.0), scale)
	fill := hovered ? rl.Color{135, 135, 145, u8(210.0 * alpha)} : rl.Color{95, 95, 105, u8(165.0 * alpha)}
	rl.DrawRectangleRec(rect, fill)
	rl.DrawRectangleLinesEx(rect, border_thick, rl.Color{255, 255, 255, u8(85.0 * alpha)})

	font_size := f32(20.0) * scale
	text_spacing := f32(1.0) * scale
	text_size := measure_jp_text(jf, label, font_size, text_spacing)
	text_pos := rl.Vector2{
		rect.x + (rect.width - text_size.x) * 0.5,
		rect.y + (rect.height - text_size.y) * 0.5,
	}
	draw_jp_text(jf, label, text_pos, font_size, rl.Color{255, 255, 255, u8(255.0 * alpha)}, text_spacing)
}

draw_road_prompt_box :: proc(g: ^Game_State, sw, sh: f32) {
	if g.has_passenger {
		return
	}

	alpha := clamp(g.road_prompt_alpha, f32(0.0), f32(1.0))
	if alpha <= 0.001 {
		return
	}

	s := ui_scale(sw, sh)

	margin := f32(24.0) * s
	box_w := sw / 3.0
	box_h := sh / 4.0
	box := rl.Rectangle{
		x      = sw - box_w - margin,
		y      = sh - box_h - margin,
		width  = box_w,
		height = box_h,
	}

	bg_col := rl.Color{80, 80, 88, u8(145.0 * alpha)}
	rl.DrawRectangleRec(box, bg_col)

	pad_x := f32(18.0) * s
	pad_y := f32(16.0) * s
	btn_h := f32(40.0) * s
	btn_gap := f32(12.0) * s
	btn_text_gap := f32(10.0) * s
	font_size := f32(22.0) * s
	text_spacing := f32(1.0) * s
	line_spacing := f32(6.0) * s

	text_bounds := rl.Rectangle{
		x      = box.x + pad_x,
		y      = box.y + pad_y,
		width  = box.width - pad_x * 2,
		height = max(f32(32.0) * s, box.height - pad_y * 2 - btn_h - btn_text_gap),
	}

	text_col := rl.Color{255, 255, 255, u8(255.0 * alpha)}
	draw_jp_text_wrapped(
		g.jp_font,
		ROAD_PROMPT_TEXT,
		text_bounds,
		font_size,
		text_col,
		text_spacing,
		line_spacing,
	)

	// Yes / No buttons inside the bottom of the textbox
	btn_w := (box.width - pad_x * 2 - btn_gap) * 0.5
	btn_y := box.y + box.height - pad_y - btn_h

	yes_btn := rl.Rectangle{box.x + pad_x, btn_y, btn_w, btn_h}
	no_btn  := rl.Rectangle{box.x + pad_x + btn_w + btn_gap, btn_y, btn_w, btn_h}

	interactive := (g.road_prompt_phase == .Fading_In || g.road_prompt_phase == .Visible) && alpha > 0.25
	mouse := rl.GetMousePosition()
	yes_hover := interactive && rl.CheckCollisionPointRec(mouse, yes_btn)
	no_hover  := interactive && rl.CheckCollisionPointRec(mouse, no_btn)

	draw_prompt_choice_button(g.jp_font, yes_btn, PROMPT_BTN_YES, yes_hover, alpha, s)
	draw_prompt_choice_button(g.jp_font, no_btn, PROMPT_BTN_NO, no_hover, alpha, s)

	if interactive && rl.IsMouseButtonPressed(.LEFT) {
		if yes_hover {
			g.total_rides += 1
			pickup_random_character(g)
			switch_scene(g, .Side_Dialogue)
		} else if no_hover {
			g.road_prompt_phase = .Fading_Out
			g.road_prompt_timer = 0
		}
	}
}

draw_switch_scene_button :: proc(g: ^Game_State, sw, sh: f32) -> rl.Rectangle {
	s := ui_scale(sw, sh)

	label: cstring = g.scene == .Driving_Forward ? BTN_TEXT_ROAD : BTN_TEXT_CAR
	font_size := f32(22.0) * s
	text_spacing := f32(1.0) * s
	text_size := measure_jp_text(g.jp_font, label, font_size, text_spacing)

	margin := f32(24.0) * s
	btn_w := max(f32(196.0) * s, text_size.x + f32(36.0) * s)
	btn_h := f32(46.0) * s
	border_thick := max(f32(1.0), s)
	btn := rl.Rectangle{
		x      = margin,
		y      = sh - margin - btn_h,
		width  = btn_w,
		height = btn_h,
	}

	hovered := rl.CheckCollisionPointRec(rl.GetMousePosition(), btn)
	fill := hovered ? rl.Color{130, 130, 140, 200} : rl.Color{90, 90, 100, 165}
	rl.DrawRectangleRec(btn, fill)
	rl.DrawRectangleLinesEx(btn, border_thick, rl.Color{255, 255, 255, 70})

	text_pos := rl.Vector2{
		btn.x + (btn.width - text_size.x) * 0.5,
		btn.y + (btn.height - text_size.y) * 0.5,
	}
	draw_jp_text(g.jp_font, label, text_pos, font_size, rl.WHITE, text_spacing)

	if hovered && rl.IsMouseButtonPressed(.LEFT) {
		toggle_scene(g)
	}
	return btn
}

update_idle_timer :: proc(g: ^Game_State, dt: f32) {
	mouse_moved := rl.GetMouseDelta() != {0, 0}
	clicked := rl.IsMouseButtonPressed(.LEFT) || rl.IsMouseButtonPressed(.RIGHT)
	key_pressed := rl.GetKeyPressed() != .KEY_NULL

	if mouse_moved || clicked || key_pressed {
		g.idle_timer = 0
		return
	}

	g.idle_timer += dt
	if g.scene == .Side_Dialogue && g.idle_timer >= IDLE_TIMEOUT {
		switch_scene(g, .Driving_Forward)
	}
}

sync_cd_bridge :: proc(g: ^Game_State) {
	if !sync.mutex_try_lock(&g.bridge.mutex) {
		return
	}
	defer sync.mutex_unlock(&g.bridge.mutex)

	if g.bridge.portrait_dirty {
		rl.UpdateTexture(g.portrait_tex, raw_data(g.bridge.portrait_rgba))
		g.bridge.portrait_dirty = false
	}
}