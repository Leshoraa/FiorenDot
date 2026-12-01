#!/usr/bin/env python3
"""
WaybarCava2.sh — Audio visualizer with MPRIS state synchronization for Waybar.

Matches the hide/show behavior of custom/title:
- Hidden when no music is playing or paused directly in the media player app.
- Shown when music is playing.
- Shown (flat bars) when paused via Waybar manual pause (/tmp/waybar_manual_pause).
"""

import os
import sys
import time
import json
import signal
import atexit
import tempfile
import threading
import subprocess

BARS = "▁▂▃▄▅▆▇█"
TRANS = str.maketrans({
    '0': '▁', '1': '▂', '2': '▃', '3': '▄',
    '4': '▅', '5': '▆', '6': '▇', '7': '█',
    ';': ''
})
FLAT_BARS = "▁" * 10
MANUAL_PAUSE_FILE = "/tmp/waybar_manual_pause"

running = True
state_lock = threading.Lock()
current_status = "Stopped"
status_changed = threading.Event()
is_fullscreen = False

_hypr_sock_cache = None

def get_hypr_socket(name=".socket.sock"):
    global _hypr_sock_cache
    if name == ".socket.sock" and _hypr_sock_cache and os.path.exists(_hypr_sock_cache):
        return _hypr_sock_cache
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig:
        run_dir = f"/run/user/{os.getuid()}/hypr"
        if os.path.exists(run_dir):
            entries = os.listdir(run_dir)
            if entries:
                sig = entries[0]
    if sig:
        candidate = f"/run/user/{os.getuid()}/hypr/{sig}/{name}"
        if os.path.exists(candidate):
            if name == ".socket.sock":
                _hypr_sock_cache = candidate
            return candidate
    return None

def check_fullscreen():
    sock_path = get_hypr_socket(".socket.sock")
    if sock_path:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.settimeout(0.2)
                s.connect(sock_path)
                s.sendall(b"j/activewindow")
                chunks = []
                while True:
                    chunk = s.recv(4096)
                    if not chunk:
                        break
                    chunks.append(chunk)
                raw = b"".join(chunks).decode("utf-8", errors="ignore").strip()
                if raw:
                    data = json.loads(raw)
                    return bool(data.get("fullscreen", 0) > 0 or data.get("fullscreenClient", 0) > 0)
        except Exception:
            pass
    return False

def get_playerctl_status():
    try:
        res = subprocess.run(
            ["playerctl", "status"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=1
        )
        if res.returncode == 0:
            return res.stdout.strip()
    except Exception:
        pass
    return "Stopped"

def player_monitor():
    global current_status, running
    while running:
        try:
            proc = subprocess.Popen(
                ["playerctl", "-a", "metadata", "--format", "{{status}}", "-F"],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True
            )
            while running:
                line = proc.stdout.readline()
                if not line:
                    break
                st = line.strip()
                if st:
                    with state_lock:
                        if current_status != st:
                            current_status = st
                            status_changed.set()
            try:
                proc.terminate()
                proc.wait(timeout=0.2)
            except Exception:
                pass
        except Exception:
            pass
        
        if running:
            with state_lock:
                new_st = get_playerctl_status()
                if current_status != new_st:
                    current_status = new_st
                    status_changed.set()
            time.sleep(2)

def hypr_event_monitor():
    """Event-driven fullscreen tracker via Hyprland .socket2.sock (zero polling)."""
    global running, is_fullscreen
    while running:
        sock2 = get_hypr_socket(".socket2.sock")
        if not sock2:
            time.sleep(2)
            continue
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.connect(sock2)
                s.settimeout(2.0)
                buf = ""
                while running:
                    try:
                        chunk = s.recv(4096)
                        if not chunk:
                            break
                        buf += chunk.decode("utf-8", errors="ignore")
                        while "\n" in buf:
                            line, buf = buf.split("\n", 1)
                            if line.startswith(("fullscreen>>", "activewindowv2>>", "workspace>>", "focusedmon>>")):
                                cur_fs = check_fullscreen()
                                with state_lock:
                                    if is_fullscreen != cur_fs:
                                        is_fullscreen = cur_fs
                                        status_changed.set()
                    except socket.timeout:
                        continue
        except Exception:
            time.sleep(2)

def periodic_verifier():
    global current_status, running, is_fullscreen
    last_manual = os.path.exists(MANUAL_PAUSE_FILE)
    last_fs = check_fullscreen()
    with state_lock:
        is_fullscreen = last_fs
    t_hypr = threading.Thread(target=hypr_event_monitor, daemon=True)
    t_hypr.start()
    while running:
        time.sleep(5)
        cur_manual = os.path.exists(MANUAL_PAUSE_FILE)
        if cur_manual != last_manual:
            last_manual = cur_manual
            status_changed.set()

def main():
    global running, current_status
    
    # Single-instance guard
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
    pidfile = os.path.join(runtime_dir, "waybar-cava2.pid")
    if os.path.exists(pidfile):
        try:
            with open(pidfile, "r") as f:
                oldpid = int(f.read().strip())
            os.kill(oldpid, signal.SIGTERM)
            time.sleep(0.1)
        except Exception:
            pass
    try:
        with open(pidfile, "w") as f:
            f.write(str(os.getpid()))
    except Exception:
        pass

    # Unique temp cava config (PipeWire native + low idle sleep)
    tmp_conf = tempfile.NamedTemporaryFile(mode="w", prefix="waybar-cava2-", suffix=".conf", delete=False)
    conf_path = tmp_conf.name
    tmp_conf.write("""[general]
framerate = 20
bars = 10
sleep_timer = 2

[input]
method = pipewire
source = auto

[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 7
""")
    tmp_conf.close()

    cava_proc = None

    def cleanup():
        nonlocal cava_proc
        try:
            if cava_proc:
                cava_proc.terminate()
                cava_proc.wait(timeout=0.2)
        except Exception:
            try:
                cava_proc.kill()
            except Exception:
                pass
        try:
            os.remove(conf_path)
        except Exception:
            pass
        try:
            os.remove(pidfile)
        except Exception:
            pass

    atexit.register(cleanup)

    def sig_handler(signum, frame):
        global running
        running = False
        cleanup()
        sys.exit(0)

    try:
        signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    except Exception:
        pass

    signal.signal(signal.SIGINT, sig_handler)
    signal.signal(signal.SIGTERM, sig_handler)

    # Initial status
    with state_lock:
        current_status = get_playerctl_status()

    t1 = threading.Thread(target=player_monitor, daemon=True)
    t1.start()
    t2 = threading.Thread(target=periodic_verifier, daemon=True)
    t2.start()

    last_mode = None  # "playing", "paused", "hidden", "fullscreen"

    while running:
        with state_lock:
            st = current_status
            fs = is_fullscreen

        manual_pause = os.path.exists(MANUAL_PAUSE_FILE)

        if fs:
            # Fullscreen window active -> Waybar is hidden, pause cava to save CPU & battery
            if last_mode != "fullscreen":
                if cava_proc and cava_proc.poll() is None:
                    cava_proc.terminate()
                    cava_proc.wait(timeout=0.1)
                    cava_proc = None
                try:
                    sys.stdout.write('{"text":""}\n')
                    sys.stdout.flush()
                except BrokenPipeError:
                    cleanup()
                    sys.exit(0)
                last_mode = "fullscreen"

            status_changed.wait(timeout=0.5)
            status_changed.clear()

        elif st == "Playing":
            if last_mode != "playing":
                if cava_proc is None or cava_proc.poll() is not None:
                    cava_proc = subprocess.Popen(
                        ["cava", "-p", conf_path],
                        stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL,
                        text=True,
                        bufsize=1
                    )
                last_mode = "playing"

            try:
                line = cava_proc.stdout.readline()
                if not line:
                    time.sleep(0.02)
                    continue
                bars = line.translate(TRANS).strip()
                if bars:
                    sys.stdout.write(f'{{"text":"{bars}","class":"Playing"}}\n')
                    sys.stdout.flush()
            except BrokenPipeError:
                cleanup()
                sys.exit(0)

        elif st == "Paused" and manual_pause:
            if last_mode != "paused":
                if cava_proc and cava_proc.poll() is None:
                    cava_proc.terminate()
                    cava_proc.wait(timeout=0.1)
                    cava_proc = None
                try:
                    sys.stdout.write(f'{{"text":"{FLAT_BARS}","class":"Paused"}}\n')
                    sys.stdout.flush()
                except BrokenPipeError:
                    cleanup()
                    sys.exit(0)
                last_mode = "paused"

            status_changed.wait(timeout=0.5)
            status_changed.clear()

        else:
            # Hidden (Paused directly in app, Stopped, No player)
            if last_mode != "hidden":
                if cava_proc and cava_proc.poll() is None:
                    cava_proc.terminate()
                    cava_proc.wait(timeout=0.1)
                    cava_proc = None
                try:
                    sys.stdout.write('{"text":""}\n')
                    sys.stdout.flush()
                except BrokenPipeError:
                    cleanup()
                    sys.exit(0)
                last_mode = "hidden"

            status_changed.wait(timeout=0.5)
            status_changed.clear()

if __name__ == "__main__":
    main()
