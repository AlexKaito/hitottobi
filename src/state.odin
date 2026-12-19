package main

import "core:sync"
import rl "vendor:raylib"

WINDOW_WIDTH      :: 1280
WINDOW_HEIGHT     :: 720
IDLE_TIMEOUT      :: 75.0 // Seconds before resetting to the road for the next visitor

PORTRAIT_W        :: 512
PORTRAIT_H        :: 512
DIALOGUE_BUF_SIZE :: 512

Scene :: enum {
	Driving_Forward,
	Side_Dialogue,
}

// Thread-safe bridge between the background CD reader and the raylib main thread
CD_Asset_Bridge :: struct {
	mutex:           sync.Mutex,
	portrait_rgba:   []u8, // Raw uncompressed RGBA8 pixels (PORTRAIT_W * PORTRAIT_H * 4)
	portrait_dirty:  bool,
	dialogue_buf:    [DIALOGUE_BUF_SIZE]u8,
	dialogue_len:    int,
	dialogue_dirty:  bool,
	drive_stalled:   bool,
	read_error_rate: f32,
	should_quit:     bool,
}

Game_State :: struct {
	scene:              Scene,
	current_passage:    u32,
	unlocked_flags:     bit_set[0..<64; u64], // Persisted to SD card across the 4 hours
	total_rides:        u32,

	// Motion & timers
	parallax_offset:    f32,
	road_scroll:        f32,
	idle_timer:         f32,

	// Scene 1 state
	hitchhiker_present: bool,

	// Pre-allocated GPU texture updated directly from raw CD bytes
	portrait_tex:       rl.Texture2D,

	bridge:             CD_Asset_Bridge,
}

// Call AFTER rl.InitWindow() so the OpenGL context exists for texture creation
init_game_state :: proc() -> Game_State {
	g := Game_State{
		scene              = .Driving_Forward,
		hitchhiker_present = true, // Enabled initially so you can test switching right away
	}

	// Allocate raw CPU buffer for streaming portrait pixels from CD
	g.bridge.portrait_rgba = make([]u8, PORTRAIT_W * PORTRAIT_H * 4)

	// Create a blank RGBA8 texture on the GPU to receive raw rl.UpdateTexture() uploads
	blank_img := rl.GenImageColor(PORTRAIT_W, PORTRAIT_H, rl.Color{35, 35, 45, 255})
	g.portrait_tex = rl.LoadTextureFromImage(blank_img)
	rl.UnloadImage(blank_img)

	return g
}

destroy_game_state :: proc(g: ^Game_State) {
	rl.UnloadTexture(g.portrait_tex)
	delete(g.bridge.portrait_rgba)
}