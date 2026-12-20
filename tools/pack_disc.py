#!/usr/bin/env python3
import os
import wave

SECTOR_SIZE = 2352
MAGIC = b"HITOTTOBI_CD_V1\x00"

SPRITES = [
    ("scene_road", "build/scene_road.raw", 480, 270, 28),
    ("scene_car", "build/scene_car.raw", 480, 270, 28),
    ("lili", "build/lili.raw", 480, 270, 28),
    ("kou", "build/kou.raw", 480, 270, 28),
]


def pad_sector(data: bytes) -> bytes:
    rem = len(data) % SECTOR_SIZE
    return data if rem == 0 else data + b"\x00" * (SECTOR_SIZE - rem)


os.makedirs("build", exist_ok=True)
os.makedirs("data", exist_ok=True)

chunks = [pad_sector(MAGIC)]  # LBA 0: magic header
current_lba = 1
map_lines = ["# name start_lba sector_count byte_size frame_w frame_h frame_count"]

for name, path, fw, fh, frames in SPRITES:
    with open(path, "rb") as f:
        raw = f.read()
    expected = fw * fh * 4 * frames
    if len(raw) != expected:
        raise ValueError(f"{path}: expected {expected} bytes, got {len(raw)}")

    padded = pad_sector(raw)
    sector_count = len(padded) // SECTOR_SIZE
    chunks.append(padded)
    map_lines.append(
        f"{name} {current_lba} {sector_count} {len(raw)} {fw} {fh} {frames}"
    )
    current_lba += sector_count

disc_bytes = b"".join(chunks)

with open("build/disc.bin", "wb") as f:
    f.write(disc_bytes)

with wave.open("build/disc_audio.wav", "wb") as wf:
    wf.setnchannels(2)  # stereo
    wf.setsampwidth(2)  # 16-bit signed little-endian
    wf.setframerate(44100)  # Red Book 44.1 kHz
    wf.writeframes(disc_bytes)

with open("data/disc_map.txt", "w", encoding="utf-8") as f:
    f.write("\n".join(map_lines) + "\n")

duration_sec = len(disc_bytes) / (44100 * 4)
print(
    f"Packed {current_lba} sectors ({len(disc_bytes):,} bytes, {duration_sec:.1f}s audio)"
)
print("Wrote build/disc.bin, build/disc_audio.wav, and data/disc_map.txt")
