package main

import "core:sync"
import rl "vendor:raylib"

main :: proc() {
	// Add .FULLSCREEN_MODE when deploying to the Raspberry Pi kiosk
	rl.SetConfigFlags({.VSYNC_HINT})
	rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, "Hitottobi")
	defer rl.CloseWindow()

	rl.SetTargetFPS(60)

	g := init_game_state()
	defer destroy_game_state(&g)

	for !rl.WindowShouldClose() {
		free_all(context.temp_allocator)
		dt := rl.GetFrameTime()

		update_idle_timer(&g, dt)
		sync_cd_bridge(&g)

		// Optional keyboard shortcuts
		if rl.IsKeyPressed(.SPACE) {
			toggle_scene(&g)
		}
		if rl.IsKeyPressed(.TAB) && len(g.characters) > 0 {
			g.active_character = (g.active_character + 1) % len(g.characters)
			if ch := active_character(&g); ch != nil {
				reset_sprite_anim(&ch.anim)
			}
		}

		// Update active scene animations
		switch g.scene {
		case .Driving_Forward:
			update_sprite_anim(&g.bg_road, dt)
		case .Side_Dialogue:
			update_sprite_anim(&g.bg_car, dt)
			if ch := active_character(&g); ch != nil {
				update_sprite_anim(&ch.anim, dt)
			}
		}

		// Render
		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)

		screen := rl.Rectangle{0, 0, WINDOW_WIDTH, WINDOW_HEIGHT}
		switch g.scene {
		case .Driving_Forward:
			draw_sprite_anim(&g.bg_road, screen)
		case .Side_Dialogue:
			draw_sprite_anim(&g.bg_car, screen)
			if ch := active_character(&g); ch != nil {
				draw_sprite_anim(&ch.anim, screen)
			}
		}

		draw_switch_scene_button(&g)
		rl.EndDrawing()
	}
}

active_character :: proc(g: ^Game_State) -> ^Character_Sprite {
	if len(g.characters) == 0 {
		return nil
	}
	return &g.characters[g.active_character % len(g.characters)]
}

switch_scene :: proc(g: ^Game_State, next: Scene) {
	if g.scene == .Side_Dialogue && next == .Driving_Forward && len(g.characters) > 0 {
		g.active_character = (g.active_character + 1) % len(g.characters)
	}

	g.scene = next
	g.idle_timer = 0

	// Keep layered animations in sync when entering a scene
	switch next {
	case .Driving_Forward:
		reset_sprite_anim(&g.bg_road)
	case .Side_Dialogue:
		reset_sprite_anim(&g.bg_car)
		if ch := active_character(g); ch != nil {
			reset_sprite_anim(&ch.anim)
		}
	}
}

toggle_scene :: proc(g: ^Game_State) {
	next := g.scene == .Driving_Forward ? Scene.Side_Dialogue : Scene.Driving_Forward
	switch_scene(g, next)
}

draw_switch_scene_button :: proc(g: ^Game_State) {
	btn := rl.Rectangle{
		x      = WINDOW_WIDTH - 220,
		y      = WINDOW_HEIGHT - 68,
		width  = 196,
		height = 46,
	}
	hovered := rl.CheckCollisionPointRec(rl.GetMousePosition(), btn)

	// Translucent grey fill
	fill := hovered ? rl.Color{120, 120, 128, 190} : rl.Color{80, 80, 88, 145}
	rl.DrawRectangleRec(btn, fill)

	// Change this label to "シーン切替" any time to test Japanese directly
	label: cstring = "Switch Scenes"
	font_size: f32 = 22
	text_size := measure_jp_text(g.jp_font, label, font_size)
	text_pos := rl.Vector2{
		btn.x + (btn.width - text_size.x) * 0.5,
		btn.y + (btn.height - text_size.y) * 0.5,
	}
	draw_jp_text(g.jp_font, label, text_pos, font_size, rl.WHITE)

	if hovered && rl.IsMouseButtonPressed(.LEFT) {
		toggle_scene(g)
	}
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

// Non-blocking pull from the background CD thread (ready for cd_reader.odin)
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