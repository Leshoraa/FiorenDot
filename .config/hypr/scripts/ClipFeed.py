#!/usr/bin/env python3
import os
import sys
import signal
import subprocess

signal.signal(signal.SIGPIPE, signal.SIG_DFL)

CACHE_DIR = os.path.expanduser("~/.cache/cliphist_thumbs")
os.makedirs(CACHE_DIR, exist_ok=True)
WALLPAPER_LINK = os.path.expanduser("~/.config/rofi/.current_wallpaper")
WALLPAPER_THUMB = os.path.join(CACHE_DIR, "wallpaper_16x10.png")
WALLPAPER_SRC = os.path.join(CACHE_DIR, "wallpaper_16x10.source")

THUMB_W = 360
THUMB_H = 225
RADIUS = 12


def _magick_16x10_rounded(input_path_or_dash, output_path, raw_bytes=None):
    """Create a 16:10 (360x225) rounded-corner PNG via ImageMagick."""
    cmd = [
        "magick", input_path_or_dash,
        "-gravity", "center",
        "-crop", "16:10", "+repage",
        "-resize", f"{THUMB_W}x{THUMB_H}^",
        "-extent", f"{THUMB_W}x{THUMB_H}",
        "-alpha", "set",
        "(", "+clone", "-alpha", "extract",
        "-draw", f"fill black polygon 0,0 0,{RADIUS} {RADIUS},0 fill white circle {RADIUS},{RADIUS} {RADIUS},0",
        "(", "+clone", "-flip", ")", "-compose", "Multiply", "-composite",
        "(", "+clone", "-flop", ")", "-compose", "Multiply", "-composite",
        ")",
        "-alpha", "off", "-compose", "CopyOpacity", "-composite",
        output_path,
    ]
    if raw_bytes is not None:
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE)
        p.communicate(input=raw_bytes, timeout=1.5)
    else:
        subprocess.run(cmd, check=False, timeout=1.5)


def ensure_wallpaper_thumb():
    if not os.path.exists(WALLPAPER_LINK):
        return ""
    try:
        real_wp = os.path.realpath(WALLPAPER_LINK)
        saved_wp = ""
        if os.path.exists(WALLPAPER_SRC):
            with open(WALLPAPER_SRC, "r", encoding="utf-8", errors="ignore") as f:
                saved_wp = f.read().strip()
        if os.path.exists(WALLPAPER_THUMB) and saved_wp == real_wp:
            return WALLPAPER_THUMB
        _magick_16x10_rounded(real_wp, WALLPAPER_THUMB)
        if os.path.exists(WALLPAPER_THUMB):
            with open(WALLPAPER_SRC, "w", encoding="utf-8") as f:
                f.write(real_wp)
            return WALLPAPER_THUMB
    except Exception:
        pass
    return ""


def make_thumb(item_id):
    thumb_path = f"{CACHE_DIR}/{item_id}_16x10.png"
    if os.path.exists(thumb_path):
        return thumb_path
    try:
        p_decode = subprocess.Popen(["cliphist", "decode"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        raw_data, _ = p_decode.communicate(input=f"{item_id}\t".encode("utf-8"), timeout=0.5)
        if raw_data:
            _magick_16x10_rounded("-", thumb_path, raw_bytes=raw_data)
            if os.path.exists(thumb_path):
                return thumb_path
    except Exception:
        pass
    return None


def main():
    try:
        raw_entries = subprocess.check_output(["cliphist", "list"], timeout=1.0).decode("utf-8", errors="ignore").splitlines()
    except Exception:
        sys.exit(0)

    if not raw_entries:
        sys.exit(0)

    wallpaper_thumb = ensure_wallpaper_thumb()

    # 1. Ensure the active initial entry (index 0) has a thumbnail ready if it's an image
    top_line = raw_entries[0]
    if "[[ binary data" in top_line:
        parts = top_line.split("\t", 1)
        if parts:
            item_id = parts[0].strip()
            if not os.path.exists(f"{CACHE_DIR}/{item_id}_16x10.png"):
                make_thumb(item_id)

    # 2. Build output lines with icon metadata instantly
    output_lines = []
    missing_ids = []
    for idx, line in enumerate(raw_entries):
        if not line:
            continue
        parts = line.split("\t", 1)
        item_id = parts[0].strip()
        content = parts[1] if len(parts) > 1 else ""
        is_image = "[[ binary data" in content

        if is_image:
            thumb_path = f"{CACHE_DIR}/{item_id}_16x10.png"
            output_lines.append(f"{line}\0icon\x1f{thumb_path}")
            if idx < 15 and not os.path.exists(thumb_path):
                missing_ids.append(item_id)
        else:
            output_lines.append(f"{line}\0icon\x1f{wallpaper_thumb}")

    # 3. Output to Rofi immediately so the window pops up with ZERO delay
    try:
        sys.stdout.write("\n".join(output_lines) + "\n")
        sys.stdout.flush()
        sys.stdout.close()
    except BrokenPipeError:
        sys.exit(0)

    # 4. Background fork to generate any missing recent thumbnails without blocking Rofi
    if missing_ids:
        try:
            pid = os.fork()
            if pid == 0:
                for mid in missing_ids:
                    make_thumb(mid)
                os._exit(0)
        except Exception:
            pass


if __name__ == "__main__":
    main()
