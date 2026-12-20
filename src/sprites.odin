package main

import "core:c"
import "core:fmt"
import "core:mem"
import rl "vendor:raylib"

Strip_Layout :: enum {
	Vertical,   // Aseprite "Vertical Strip" (1 column, N rows)
	Horizontal, // Aseprite "Horizontal Strip" (N columns, 1 row)
}

Sprite_Anim :: struct {
	tex:           rl.Texture2D,
	frame_w:       i32,
	frame_h:       i32,
	frame_count:   i32,
	fps:           f32,
	layout:        Strip_Layout,

	current_frame: i32,
	timer:         f32,
	loop:          bool,

	// Uncompressed RGBA8 frame buffer in CPU RAM (uploads 1 frame at a time to stay <= 4096px on Pi 4B)
	raw_bytes:     []u8,
	is_raw:        bool,
}

Character_Sprite :: struct {
	name: string,
	anim: Sprite_Anim,
}

// Tries raw_path first (CD-ready RGBA8), falls back to png_path (Aseprite export).
load_sprite_anim :: proc(
	raw_path, png_path: cstring,
	frame_w, frame_h: i32,
	fps: f32 = 8.0,
	layout: Strip_Layout = .Vertical,
	loop: bool = true,
) -> Sprite_Anim {
	if raw_path != nil && len(raw_path) > 0 && rl.FileExists(raw_path) {
		return load_sprite_anim_raw(raw_path, frame_w, frame_h, fps, loop)
	}
	return load_sprite_anim_png(png_path, frame_w, frame_h, fps, layout, loop)
}

load_sprite_anim_png :: proc(
	path: cstring,
	frame_w, frame_h: i32,
	fps: f32 = 8.0,
	layout: Strip_Layout = .Vertical,
	loop: bool = true,
) -> Sprite_Anim {
	anim := Sprite_Anim{
		frame_w = frame_w,
		frame_h = frame_h,
		fps     = fps,
		layout  = layout,
		loop    = loop,
	}
	if path == nil || len(path) == 0 || !rl.FileExists(path) {
		fmt.eprintf("[assets] missing PNG: %s\n", path)
		return anim
	}

	img := rl.LoadImage(path)
	if img.data == nil {
		fmt.eprintf("[assets] failed to decode PNG: %s\n", path)
		return anim
	}
	defer rl.UnloadImage(img)

	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)

	if anim.frame_w <= 0 { anim.frame_w = i32(img.width) }
	if anim.frame_h <= 0 { anim.frame_h = i32(img.height) }

	switch layout {
	case .Vertical:
		anim.frame_count = max(1, i32(img.height) / anim.frame_h)
	case .Horizontal:
		anim.frame_count = max(1, i32(img.width) / anim.frame_w)
	}

	frame_bytes := int(anim.frame_w) * int(anim.frame_h) * 4
	total_bytes := frame_bytes * int(anim.frame_count)
	anim.raw_bytes = make([]u8, total_bytes)
	anim.is_raw = true

	src_bytes := ([^]u8)(img.data)
	switch layout {
	case .Vertical:
		if i32(img.width) == anim.frame_w {
			mem.copy(raw_data(anim.raw_bytes), src_bytes, total_bytes)
		} else {
			row_bytes := int(anim.frame_w) * 4
			src_stride := int(img.width) * 4
			for f in 0 ..< int(anim.frame_count) {
				dst_frame := f * frame_bytes
				src_y0 := f * int(anim.frame_h)
				for y in 0 ..< int(anim.frame_h) {
					mem.copy(
						&anim.raw_bytes[dst_frame + y * row_bytes],
						&src_bytes[(src_y0 + y) * src_stride],
						row_bytes,
					)
				}
			}
		}
	case .Horizontal:
		row_bytes := int(anim.frame_w) * 4
		src_stride := int(img.width) * 4
		for f in 0 ..< int(anim.frame_count) {
			dst_frame := f * frame_bytes
			src_x_off := f * row_bytes
			for y in 0 ..< int(anim.frame_h) {
				mem.copy(
					&anim.raw_bytes[dst_frame + y * row_bytes],
					&src_bytes[y * src_stride + src_x_off],
					row_bytes,
				)
			}
		}
	}

	frame_img := rl.GenImageColor(c.int(anim.frame_w), c.int(anim.frame_h), rl.BLANK)
	rl.ImageFormat(&frame_img, .UNCOMPRESSED_R8G8B8A8)
	anim.tex = rl.LoadTextureFromImage(frame_img)
	rl.UnloadImage(frame_img)

	if anim.tex.id == 0 {
		delete(anim.raw_bytes)
		anim.raw_bytes = nil
		return anim
	}

	rl.SetTextureFilter(anim.tex, .POINT)
	rl.UpdateTexture(anim.tex, raw_data(anim.raw_bytes))
	return anim
}

load_sprite_anim_raw :: proc(
	path: cstring,
	frame_w, frame_h: i32,
	fps: f32 = 8.0,
	loop: bool = true,
) -> Sprite_Anim {
	anim := Sprite_Anim{
		frame_w = frame_w,
		frame_h = frame_h,
		fps     = fps,
		loop    = loop,
		is_raw  = true,
	}
	if frame_w <= 0 || frame_h <= 0 || !rl.FileExists(path) {
		return anim
	}

	byte_size: c.int
	data := rl.LoadFileData(path, &byte_size)
	frame_bytes := frame_w * frame_h * 4
	if data == nil || i32(byte_size) < frame_bytes {
		if data != nil { rl.UnloadFileData(data) }
		return anim
	}
	defer rl.UnloadFileData(data)

	anim.raw_bytes = make([]u8, int(byte_size))
	mem.copy(raw_data(anim.raw_bytes), data, int(byte_size))
	anim.frame_count = i32(byte_size) / frame_bytes

	img := rl.GenImageColor(c.int(frame_w), c.int(frame_h), rl.BLANK)
	rl.ImageFormat(&img, .UNCOMPRESSED_R8G8B8A8)
	anim.tex = rl.LoadTextureFromImage(img)
	rl.UnloadImage(img)

	if anim.tex.id == 0 {
		delete(anim.raw_bytes)
		anim.raw_bytes = nil
		return anim
	}

	rl.SetTextureFilter(anim.tex, .POINT)
	rl.UpdateTexture(anim.tex, raw_data(anim.raw_bytes))
	return anim
}

reset_sprite_anim :: proc(anim: ^Sprite_Anim) {
	anim.current_frame = 0
	anim.timer = 0
	if anim.is_raw && anim.tex.id != 0 && len(anim.raw_bytes) > 0 {
		rl.UpdateTexture(anim.tex, raw_data(anim.raw_bytes))
	}
}

update_sprite_anim :: proc(anim: ^Sprite_Anim, dt: f32) {
	if anim.tex.id == 0 || anim.frame_count <= 1 || anim.fps <= 0 {
		return
	}

	prev_frame := anim.current_frame
	anim.timer += dt
	frame_dur := 1.0 / anim.fps

	for anim.timer >= frame_dur {
		anim.timer -= frame_dur
		if anim.current_frame + 1 < anim.frame_count {
			anim.current_frame += 1
		} else if anim.loop {
			anim.current_frame = 0
		}
	}

	if anim.is_raw && anim.current_frame != prev_frame && len(anim.raw_bytes) > 0 {
		frame_bytes := int(anim.frame_w) * int(anim.frame_h) * 4
		offset := int(anim.current_frame) * frame_bytes
		if offset + frame_bytes <= len(anim.raw_bytes) {
			rl.UpdateTexture(anim.tex, &anim.raw_bytes[offset])
		}
	}
}

draw_sprite_anim :: proc(
	anim: ^Sprite_Anim,
	dest: rl.Rectangle,
	tint: rl.Color = rl.WHITE,
) -> bool {
	if anim.tex.id == 0 {
		return false
	}

	src: rl.Rectangle
	if anim.is_raw {
		src = {0, 0, f32(anim.frame_w), f32(anim.frame_h)}
	} else {
		switch anim.layout {
		case .Vertical:
			src = {0, f32(anim.current_frame * anim.frame_h), f32(anim.frame_w), f32(anim.frame_h)}
		case .Horizontal:
			src = {f32(anim.current_frame * anim.frame_w), 0, f32(anim.frame_w), f32(anim.frame_h)}
		}
	}

	rl.DrawTexturePro(anim.tex, src, dest, {0, 0}, 0, tint)
	return true
}

unload_sprite_anim :: proc(anim: ^Sprite_Anim) {
	if anim.tex.id != 0 {
		rl.UnloadTexture(anim.tex)
		anim.tex.id = 0
	}
	if anim.raw_bytes != nil {
		delete(anim.raw_bytes)
		anim.raw_bytes = nil
	}
}