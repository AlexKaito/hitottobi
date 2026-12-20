package main

import "core:c"
import "core:fmt"
import "core:sync"
import rl "vendor:raylib"

WINDOW_WIDTH              :: 1280
WINDOW_HEIGHT             :: 720
START_FULLSCREEN          :: false // Set to true to launch directly into fullscreen
IDLE_TIMEOUT              :: 75.0  // Seconds before resetting to the road for the next visitor

// Single-frame dimensions of your Aseprite strips
FRAME_W                   :: 480
FRAME_H                   :: 270

// Animation speeds (frames per second — edit these directly, or tweak live with [ and ])
ROAD_ANIM_FPS             :: f32(10.0)
CAR_ANIM_FPS              :: f32(10.0)
LILI_ANIM_FPS             :: f32(10.0)
KOU_ANIM_FPS              :: f32(10.0)
DEFAULT_ANIM_SPEED        :: f32(1.0) // Global speed multiplier (0.5 = half speed, 2.0 = double speed)

// Per-scene switch button labels (bottom-left)
BTN_TEXT_ROAD             :: "look to right"
BTN_TEXT_CAR              :: "look forwards"

// Road hitchhiker prompt box settings (bottom-right)
ROAD_PROMPT_TEXT          :: "There is someone with their thumb up...do you want to pick them up?"
PROMPT_BTN_YES            :: "Yes"
PROMPT_BTN_NO             :: "No"
ROAD_PROMPT_INTERVAL      :: f32(5.0) // Wait time before fading in
ROAD_PROMPT_DURATION      :: f32(20.0) // Time fully visible before auto-fading out
ROAD_PROMPT_FADE          :: f32(1.0)  // Fade-in / fade-out duration in seconds

// Character dialogue box & choice button layout (adjustable)
DEFAULT_STORY_PATH        :: "assets_raw/story.json"
DIALOGUE_BOX_WIDTH_RATIO  :: f32(0.40) // 40% of background width
DIALOGUE_BOX_HEIGHT_RATIO :: f32(0.25) // 25% (a quarter) of background height
DIALOGUE_BOX_MARGIN       :: f32(24.0)
DIALOGUE_FONT_SIZE        :: f32(20.0)
CHOICE_BTN_HEIGHT         :: f32(46.0)
CHOICE_BTN_GAP            :: f32(10.0)
CHOICE_GAP_FROM_SWITCH    :: f32(14.0)
CHOICE_MIN_WIDTH          :: f32(160.0)
CHOICE_FONT_SIZE          :: f32(20.0)
DIALOGUE_END_BTN_TEXT     :: "Drop off"

PORTRAIT_W                :: 512
PORTRAIT_H                :: 512
DIALOGUE_BUF_SIZE         :: 512

Scene :: enum {
	Driving_Forward,
	Side_Dialogue,
}

Prompt_Phase :: enum {
	Hidden,
	Fading_In,
	Visible,
	Fading_Out,
}

Character_Def :: struct {
	name:       string,
	raw_path:   cstring,
	png_path:   cstring,
	story_path: cstring,
	frame_w:    i32,
	frame_h:    i32,
	fps:        f32,
}

CHARACTER_DEFS := [?]Character_Def{
	{
		name       = "リリ",
		raw_path   = "build/lili.raw",
		png_path   = "assets_raw/sprites/lili.png",
		story_path = "assets_raw/story_lili.json",
		frame_w    = FRAME_W,
		frame_h    = FRAME_H,
		fps        = LILI_ANIM_FPS,
	},
	{
		name       = "コウ",
		raw_path   = "build/kou.raw",
		png_path   = "assets_raw/sprites/kou.png",
		story_path = "assets_raw/story_kou.json",
		frame_w    = FRAME_W,
		frame_h    = FRAME_H,
		fps        = KOU_ANIM_FPS,
	},
}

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
	scene:             Scene,
	current_passage:   u32,
	unlocked_flags:    bit_set[0..<64; u64],
	total_rides:       u32,
	idle_timer:        f32,
	anim_speed:        f32,

	// Road prompt fade state
	road_prompt_phase: Prompt_Phase,
	road_prompt_timer: f32,
	road_prompt_alpha: f32,

	portrait_tex:      rl.Texture2D,
	bridge:            CD_Asset_Bridge,

	// Scene backgrounds & currently picked-up passenger (unloaded at startup)
	bg_road:           Sprite_Anim,
	bg_car:            Sprite_Anim,
	passenger:         Character_Sprite,
	has_passenger:     bool,
	dialogue:          Dialogue_State,

	// Japanese-capable UI / dialogue font
	jp_font:           JP_Font,
}

init_game_state :: proc() -> Game_State {
	g := Game_State{
		scene      = .Driving_Forward,
		anim_speed = DEFAULT_ANIM_SPEED,
	}

	g.bridge.portrait_rgba = make([]u8, PORTRAIT_W * PORTRAIT_H * 4)

	blank_img := rl.GenImageColor(PORTRAIT_W, PORTRAIT_H, rl.Color{35, 35, 45, 255})
	g.portrait_tex = rl.LoadTextureFromImage(blank_img)
	rl.UnloadImage(blank_img)

	load_game_assets(&g)

	ui_glyphs := fmt.tprintf(
		"%s %s %s %s %s %s シーン切替 道路 車内 リリ コウ",
		BTN_TEXT_ROAD, BTN_TEXT_CAR, PROMPT_BTN_YES, PROMPT_BTN_NO,
		DIALOGUE_END_BTN_TEXT, ROAD_PROMPT_TEXT,
	)
	g.jp_font = load_jp_font(28, ui_glyphs)

	return g
}

destroy_game_state :: proc(g: ^Game_State) {
	unload_jp_font(&g.jp_font)
	unload_game_assets(g)
	rl.UnloadTexture(g.portrait_tex)
	delete(g.bridge.portrait_rgba)
}

load_game_assets :: proc(g: ^Game_State) {
	// Only backgrounds load on startup; characters load when picked up
	g.bg_road = load_sprite_anim(
		"build/scene_road.raw",
		"assets_raw/sprites/scene_road.png",
		FRAME_W, FRAME_H, fps = ROAD_ANIM_FPS, layout = .Vertical,
	)
	g.bg_car = load_sprite_anim(
		"build/scene_car.raw",
		"assets_raw/sprites/scene_car.png",
		FRAME_W, FRAME_H, fps = CAR_ANIM_FPS, layout = .Vertical,
	)
}

drop_off_passenger :: proc(g: ^Game_State) {
	if g.has_passenger {
		unload_sprite_anim(&g.passenger.anim)
		g.has_passenger = false
	}
	unload_dialogue(&g.dialogue)
}

// Unloads any previous passenger and loads Lili or Kou with a 50/50 chance
pickup_random_character :: proc(g: ^Game_State) {
	if len(CHARACTER_DEFS) == 0 {
		return
	}

	drop_off_passenger(g)

	idx := int(rl.GetRandomValue(0, c.int(len(CHARACTER_DEFS) - 1)))
	def := CHARACTER_DEFS[idx]

	g.passenger = Character_Sprite{
		name = def.name,
		anim = load_sprite_anim(
			def.raw_path,
			def.png_path,
			def.frame_w,
			def.frame_h,
			fps    = def.fps,
			layout = .Vertical,
		),
	}
	g.has_passenger = g.passenger.anim.tex.id != 0
	if g.has_passenger {
		load_dialogue_story(&g.dialogue, def.story_path, DEFAULT_STORY_PATH)
	}
	fmt.printf("[pickup] Loaded passenger: %s\n", def.name)
}

unload_game_assets :: proc(g: ^Game_State) {
	unload_sprite_anim(&g.bg_road)
	unload_sprite_anim(&g.bg_car)
	drop_off_passenger(g)
}