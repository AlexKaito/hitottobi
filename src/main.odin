package main

import "core:fmt"
import "core:sync"
import rl "vendor:raylib"

main :: proc() {
	// Add .FULLSCREEN_MODE when deploying to the Raspberry Pi kiosk
	rl.SetConfigFlags({.VSYNC_HINT})
	rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, "Hitchhiker")
	defer rl.CloseWindow()

	rl.SetTargetFPS(60)

	g := init_game_state()
	defer destroy_game_state(&g)

	for !rl.WindowShouldClose() {
		free_all(context.temp_allocator)
		dt := rl.GetFrameTime()

		update_idle_timer(&g, dt)
		sync_cd_bridge(&g)

		// Dev shortcut to toggle scenes quickly
		if rl.IsKeyPressed(.SPACE) {
			switch_scene(&g, g.scene == .Driving_Forward ? .Side_Dialogue : .Driving_Forward)
		}

		// Update active scene
		switch g.scene {
		case .Driving_Forward:
			g.road_scroll += 240.0 * dt
		case .Side_Dialogue:
			g.parallax_offset += 180.0 * dt
		}

		// Render
		rl.BeginDrawing()
		rl.ClearBackground(rl.Color{10, 12, 18, 255})

		switch g.scene {
		case .Driving_Forward:
			draw_scene_road_stub(&g)
		case .Side_Dialogue:
			draw_scene_car_stub(&g)
		}

		draw_debug_hud(&g)
		rl.EndDrawing()
	}
}

switch_scene :: proc(g: ^Game_State, next: Scene) {
	g.scene = next
	g.idle_timer = 0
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

// Temporary clickable UI until we build scene_road.odin
draw_scene_road_stub :: proc(g: ^Game_State) {
	rl.DrawText("SCENE 1: DRIVING FORWARD", 40, 40, 28, rl.RAYWHITE)

	// Simple moving center dashes to confirm loop timing
	offset := i32(g.road_scroll) % 120
	for y := i32(360) + offset; y < WINDOW_HEIGHT; y += 120 {
		rl.DrawRectangle(WINDOW_WIDTH/2 - 6, y, 12, 50, rl.GOLD)
	}

	// Clickable hitchhiker placeholder button
	btn := rl.Rectangle{860, 320, 260, 70}
	hovered := rl.CheckCollisionPointRec(rl.GetMousePosition(), btn)
	rl.DrawRectangleRec(btn, hovered ? rl.DARKGREEN : rl.Color{40, 70, 50, 255})
	rl.DrawRectangleLinesEx(btn, 2, rl.RAYWHITE)
	rl.DrawText("Pick Up Hitchhiker", i32(btn.x) + 28, i32(btn.y) + 24, 20, rl.RAYWHITE)

	if hovered && rl.IsMouseButtonPressed(.LEFT) {
		g.total_rides += 1
		switch_scene(g, .Side_Dialogue)
	}
}

// Temporary clickable UI until we build scene_car.odin
draw_scene_car_stub :: proc(g: ^Game_State) {
	rl.DrawText("SCENE 2: PASSENGER SIDE VIEW", 40, 40, 28, rl.RAYWHITE)

	// Placeholder moving parallax window
	window_rect := rl.Rectangle{80, 110, 1120, 320}
	rl.DrawRectangleRec(window_rect, rl.Color{20, 25, 40, 255})
	post_x := i32(window_rect.x + window_rect.width) - (i32(g.parallax_offset) % 300)
	for x := post_x; x > i32(window_rect.x); x -= 300 {
		rl.DrawRectangle(x, i32(window_rect.y) + 40, 10, 280, rl.Color{60, 70, 95, 255})
	}
	rl.DrawRectangleLinesEx(window_rect, 3, rl.GRAY)

	// Draw the raw GPU portrait texture (will show CD glitches later)
	rl.DrawTextureEx(g.portrait_tex, {140, 130}, 0, 0.55, rl.WHITE)

	// Clickable drop-off button
	btn := rl.Rectangle{940, 580, 260, 70}
	hovered := rl.CheckCollisionPointRec(rl.GetMousePosition(), btn)
	rl.DrawRectangleRec(btn, hovered ? rl.MAROON : rl.Color{80, 35, 40, 255})
	rl.DrawRectangleLinesEx(btn, 2, rl.RAYWHITE)
	rl.DrawText("Drop Off / Back to Road", i32(btn.x) + 14, i32(btn.y) + 24, 18, rl.RAYWHITE)

	if hovered && rl.IsMouseButtonPressed(.LEFT) {
		switch_scene(g, .Driving_Forward)
	}
}

draw_debug_hud :: proc(g: ^Game_State) {
	hud := fmt.ctprintf(
		"Scene: %v | Rides: %d | Idle: %.1fs / %.0fs | [SPACE] toggle",
		g.scene, g.total_rides, g.idle_timer, IDLE_TIMEOUT,
	)
	rl.DrawText(hud, 20, WINDOW_HEIGHT - 32, 18, rl.GRAY)
}