package main

import "core:sync"
import rl "vendor:raylib"

WINDOW_WIDTH      :: 1280
WINDOW_HEIGHT     :: 720
IDLE_TIMEOUT      :: 75.0 // Seconds before resetting to the road for the next visitor

// Single-frame dimensions of your Aseprite strips (adjust if scene_car/characters differ)
FRAME_W           :: 480
FRAME_H           :: 270
ANIM_FPS          :: 10.0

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
	portrait_rgba:   []u8,
	portrait_dirty:  bool,
	dialogue_buf:    [DIALOGUE_BUF_SIZE]u8,
	dialogue_len:    int,
	dialogue_dirty:  bool,
	drive_stalled:   bool,
	read_error_rate: f32,
	should_quit:     bool,
}

Game_State :: struct {
	scene:            Scene,
	current_passage:  u32,
	unlocked_flags:   bit_set[0..<64; u64],
	total_rides:      u32,
	idle_timer:       f32,

	portrait_tex:     rl.Texture2D,
	bridge:           CD_Asset_Bridge,

	// Scene backgrounds & character overlay layers
	bg_road:          Sprite_Anim,
	bg_car:           Sprite_Anim,
	characters:       [dynamic]Character_Sprite,
	active_character: int,

	// Japanese-capable UI / dialogue font
	jp_font:          JP_Font,
}

// Call AFTER rl.InitWindow() so the OpenGL context exists for texture creation
init_game_state :: proc() -> Game_State {
	g := Game_State{
		scene = .Driving_Forward,
	}

	g.bridge.portrait_rgba = make([]u8, PORTRAIT_W * PORTRAIT_H * 4)

	blank_img := rl.GenImageColor(PORTRAIT_W, PORTRAIT_H, rl.Color{35, 35, 45, 255})
	g.portrait_tex = rl.LoadTextureFromImage(blank_img)
	rl.UnloadImage(blank_img)

	load_game_assets(&g)

	// Add any Kanji used directly in your UI code to the string below
	g.jp_font = load_jp_font(28, "シーン切替 道路 車内 リリ コウ")

	return g
}

destroy_game_state :: proc(g: ^Game_State) {
	unload_jp_font(&g.jp_font)
	unload_game_assets(g)
	rl.UnloadTexture(g.portrait_tex)
	delete(g.bridge.portrait_rgba)
}

load_game_assets :: proc(g: ^Game_State) {
	g.bg_road = load_sprite_anim(
		"build/scene_road.raw",
		"assets_raw/sprites/scene_road.png",
		FRAME_W, FRAME_H, fps = ANIM_FPS, layout = .Vertical,
	)
	g.bg_car = load_sprite_anim(
		"build/scene_car.raw",
		"assets_raw/sprites/scene_car.png",
		FRAME_W, FRAME_H, fps = ANIM_FPS, layout = .Vertical,
	)

	// Character animations drawn as full-canvas layers on top of scene_car.png
	append(&g.characters, Character_Sprite{
		name = "リリ",
		anim = load_sprite_anim(
			"build/lili.raw",
			"assets_raw/sprites/lili.png",
			FRAME_W, FRAME_H, fps = ANIM_FPS, layout = .Vertical,
		),
	})
	append(&g.characters, Character_Sprite{
		name = "コウ",
		anim = load_sprite_anim(
			"build/kou.raw",
			"assets_raw/sprites/kou.png",
			FRAME_W, FRAME_H, fps = ANIM_FPS, layout = .Vertical,
		),
	})
}

unload_game_assets :: proc(g: ^Game_State) {
	unload_sprite_anim(&g.bg_road)
	unload_sprite_anim(&g.bg_car)
	for &ch in g.characters {
		unload_sprite_anim(&ch.anim)
	}
	delete(g.characters)
}