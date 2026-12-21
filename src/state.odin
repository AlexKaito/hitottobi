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
DEFAULT_ANIM_SPEED        :: f32(0.5) // Global speed multiplier (0.5 = half speed, 2.0 = double speed)

// Per-scene switch button labels (bottom-left)
BTN_TEXT_ROAD             :: "右をみる"
BTN_TEXT_CAR              :: "前をみる"

// Road hitchhiker prompt box settings (bottom-right)
ROAD_PROMPT_TEXT          :: "親指をあげている人がいる 乗せますか？"
PROMPT_BTN_YES            :: "はい"
PROMPT_BTN_NO             :: "いいえ"
ROAD_PROMPT_INTERVAL      :: f32(5.0)  // Wait time before fading in
ROAD_PROMPT_DURATION      :: f32(20.0) // Time fully visible before auto-fading out
ROAD_PROMPT_FADE          :: f32(1.0)  // Fade-in / fade-out duration in seconds

// Character dialogue box & choice button layout (adjustable)
DEFAULT_STORY_PATH        :: "assets_raw/story.json"
DIALOGUE_BOX_WIDTH_RATIO  :: f32(0.50) // 50% of background width
DIALOGUE_BOX_HEIGHT_RATIO :: f32(0.25) // 25% (a quarter) of background height
DIALOGUE_BOX_MARGIN       :: f32(24.0)
DIALOGUE_FONT_SIZE        :: f32(20.0)
CHOICE_BTN_HEIGHT         :: f32(46.0)
CHOICE_BTN_GAP            :: f32(10.0)
CHOICE_GAP_FROM_SWITCH    :: f32(14.0)
CHOICE_MIN_WIDTH          :: f32(160.0)
CHOICE_FONT_SIZE          :: f32(20.0)

// Leaf-node arrival & drop-off sequence settings (adjustable)
ARRIVAL_BTN_TEXT          :: "着きました"
ARRIVAL_THANK_YOU_TEXT    :: "ありがとう"
LEAF_TEXT_HOLD            :: f32(2.5) // Seconds to show non-empty leaf dialogue before fading out
DIALOGUE_FADE_TIME        :: f32(1.0) // Fade duration for dialogue box and arrival button
THANK_YOU_HOLD_TIME       :: f32(2.5) // Seconds to show "thank you" before fading the character out
PASSENGER_FADE_TIME       :: f32(1.5) // Seconds for the character sprite & box to fade away

// Repeat-encounter greeting settings
REPEAT_GREETING_TEXT      :: "あれ、さっきの人"
REPEAT_GREETING_HOLD      :: f32(2.5)   // Seconds to show greeting before starting dialogue (or click box to skip)
ENCOUNTER_RESET_TIME      :: f32(120.0) // Seconds before a character's encounter counter resets

// Simulated pixel-corruption overlay settings
CORRUPTION_INTERVAL       :: f32(100.0) // Seconds between events (600.0 = 10 minutes)
CORRUPTION_SPREAD_INITIAL :: f32(0.99)   // Chance the next pixel is also chosen (0.5 = 50%)
CORRUPTION_SPREAD_DECAY   :: f32(0.995)   // Multiplier per step (0.5 = 1/2, halves each step)

CORRUPTION_VERTICAL_INITIAL :: f32(0.5) // Vertical chance for the pixel directly below (0.5 = 50%)
CORRUPTION_VERTICAL_DECAY   :: f32(0.5) // Vertical multiplier per row downward (0.5 = 1/2)

// Big corruption burst settings
CORRUPTION_BIG_CHANCE         :: f32(0.20) // Chance an event is a big corruption (0.20 = 20%)
CORRUPTION_BIG_H_INITIAL      :: f32(0.90) // Horizontal chance for neighbor pixels (0.9 = 90%)
CORRUPTION_BIG_H_DECAY        :: f32(0.90) // Horizontal multiplier per pixel outward
CORRUPTION_BIG_V_INITIAL      :: f32(0.99) // Vertical chance for pixel directly below (0.99 = 99%)
CORRUPTION_BIG_V_DECAY        :: f32(0.99) // Vertical multiplier per row downward
CORRUPTION_BIG_SHIFT_COLOR    := rl.Color{255, 0, 0, 255} // Target color to shift toward (red)
CORRUPTION_BIG_SHIFT_STRENGTH :: f32(0.4) // 0.0 = pure random RGB, 1.0 = solid target color

// Random per-event multiplier applied to horizontal and vertical decay rates
CORRUPTION_DECAY_MULT_MIN :: f32(0.50) // Lower bound for decay multiplier
CORRUPTION_DECAY_MULT_MAX :: f32(1.05) // Upper bound (final decay rate is clamped to [0.0, 1.0])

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
	name:                string,
	raw_path:            cstring,
	png_path:            cstring,
	story_path:          cstring,
	fallback_story_path: cstring,
	frame_w:             i32,
	frame_h:             i32,
	fps:                 f32,
}

CHARACTER_DEFS := [?]Character_Def{
	{
		name                = "リリ",
		raw_path            = "build/lili.raw",
		png_path            = "assets_raw/sprites/lili.png",
		story_path          = "assets_raw/lili.json",
		fallback_story_path = DEFAULT_STORY_PATH, // Still works with story.json until you rename it to lili.json
		frame_w             = FRAME_W,
		frame_h             = FRAME_H,
		fps                 = LILI_ANIM_FPS,
	},
	{
		name                = "コウ",
		raw_path            = "build/kou.raw",
		png_path            = "assets_raw/sprites/kou.png",
		story_path          = "assets_raw/kou.json",
		fallback_story_path = nil,
		frame_w             = FRAME_W,
		frame_h             = FRAME_H,
		fps                 = KOU_ANIM_FPS,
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
	scene:              Scene,
	current_passage:    u32,
	unlocked_flags:     bit_set[0..<64; u64],
	total_rides:        u32,
	idle_timer:         f32,
	anim_speed:         f32,

	// Road prompt fade state
	road_prompt_phase:  Prompt_Phase,
	road_prompt_timer:  f32,
	road_prompt_alpha:  f32,

	portrait_tex:       rl.Texture2D,
	bridge:             CD_Asset_Bridge,

	// Scene backgrounds & currently picked-up passenger (unloaded at startup)
	bg_road:            Sprite_Anim,
	bg_car:             Sprite_Anim,
	passenger:          Character_Sprite,
	has_passenger:      bool,
	passenger_alpha:    f32,
	last_character_idx: int,
	encounter_counts:   [len(CHARACTER_DEFS)]int,
	encounter_timers:   [len(CHARACTER_DEFS)]f32,
	dialogue:           Dialogue_State,

	// Japanese-capable UI / dialogue font
	jp_font:            JP_Font,
	// Simulated background corruption layer (shared across scenes, drawn under UI)
	corruption:         Corruption_Layer,
}

ui_scale :: proc(sw, sh: f32) -> f32 {
	return max(f32(0.5), min(sw / f32(WINDOW_WIDTH), sh / f32(WINDOW_HEIGHT)))
}

init_game_state :: proc() -> Game_State {
	g := Game_State{
		scene              = .Driving_Forward,
		anim_speed         = DEFAULT_ANIM_SPEED,
		last_character_idx = -1,
		
	}

	g.bridge.portrait_rgba = make([]u8, PORTRAIT_W * PORTRAIT_H * 4)

	blank_img := rl.GenImageColor(PORTRAIT_W, PORTRAIT_H, rl.Color{35, 35, 45, 255})
	g.portrait_tex = rl.LoadTextureFromImage(blank_img)
	rl.UnloadImage(blank_img)

	load_game_assets(&g)

	ui_glyphs := fmt.tprintf(
		"%s %s %s %s %s %s %s %s シーン切替 道路 車内 リリ コウ",
		BTN_TEXT_ROAD, BTN_TEXT_CAR, PROMPT_BTN_YES, PROMPT_BTN_NO,
		ARRIVAL_BTN_TEXT, ARRIVAL_THANK_YOU_TEXT, ROAD_PROMPT_TEXT, REPEAT_GREETING_TEXT,
	)
	g.jp_font = load_jp_font(48, ui_glyphs)

	// inside init_game_state:
	g.corruption = init_corruption_layer(FRAME_W, FRAME_H)

	return g
}

destroy_game_state :: proc(g: ^Game_State) {
	unload_jp_font(&g.jp_font)
	unload_game_assets(g)
	rl.UnloadTexture(g.portrait_tex)
	delete(g.bridge.portrait_rgba)
	// inside destroy_game_state:
	unload_corruption_layer(&g.corruption)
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
	g.passenger_alpha = 0.0
	unload_dialogue(&g.dialogue)
}

// Picks a random character while guaranteeing the same character never appears twice in a row
pickup_random_character :: proc(g: ^Game_State) {
	if len(CHARACTER_DEFS) == 0 {
		return
	}

	drop_off_passenger(g)

	idx := 0
	if len(CHARACTER_DEFS) > 1 {
		if g.last_character_idx >= 0 && g.last_character_idx < len(CHARACTER_DEFS) {
			r := int(rl.GetRandomValue(0, c.int(len(CHARACTER_DEFS) - 2)))
			idx = r >= g.last_character_idx ? r + 1 : r
		} else {
			idx = int(rl.GetRandomValue(0, c.int(len(CHARACTER_DEFS) - 1)))
		}
	}
	g.last_character_idx = idx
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
		g.passenger_alpha = 1.0
		g.encounter_counts[idx] += 1
		g.encounter_timers[idx] = 0.0
		count := g.encounter_counts[idx]

		story_ok := load_dialogue_story(&g.dialogue, def.story_path, def.fallback_story_path)
		if count > 1 {
			start_repeat_greeting(&g.dialogue)
		} else if !story_ok {
			// Character has no story file yet: show "we have arrived" directly
			g.dialogue.end_phase = .Waiting_Arrival
			g.dialogue.box_alpha = 0.0
			g.dialogue.arrive_btn_alpha = 1.0
		}
		fmt.printf("[pickup] Loaded passenger: %s (encounters: %d)\n", def.name, count)
	}
}

update_encounter_timers :: proc(g: ^Game_State, dt: f32) {
	for i in 0 ..< len(CHARACTER_DEFS) {
		if g.encounter_counts[i] == 0 {
			continue
		}
		if g.has_passenger && g.last_character_idx == i {
			g.encounter_timers[i] = 0.0
			continue
		}
		g.encounter_timers[i] += dt
		if g.encounter_timers[i] >= ENCOUNTER_RESET_TIME {
			g.encounter_counts[i] = 0
			g.encounter_timers[i] = 0.0
			fmt.printf(
				"[encounter] Reset counter for %s (%.0fs elapsed)\n",
				CHARACTER_DEFS[i].name,
				ENCOUNTER_RESET_TIME,
			)
		}
	}
}

unload_game_assets :: proc(g: ^Game_State) {
	unload_sprite_anim(&g.bg_road)
	unload_sprite_anim(&g.bg_car)
	drop_off_passenger(g)
}