#!/usr/bin/env python3

import glob
import importlib
import logging
import math
import os
import re
import select
import signal
import subprocess
import sys
import time
from fcntl import F_SETFL, fcntl
from time import sleep
from typing import Optional

import libevdev.const
from libevdev import EV_ABS, EV_KEY, EV_SYN, Device, InputEvent

logging.basicConfig()
log = logging.getLogger('Pad')
log.setLevel(os.environ.get('LOG', 'INFO'))

model = 'm433ia'
if len(sys.argv) > 1:
    model = sys.argv[1]

model_layout = importlib.import_module('numpad_layouts.' + model)

touchpad: Optional[str] = None
keyboard: Optional[str] = None
device_id: Optional[str] = None

# Allow up to 40 retries (4.0s) polling every 0.1s during boot
tries = max(getattr(model_layout, 'try_times', 40), 40)
try_sleep = getattr(model_layout, 'try_sleep', 0.1)

while tries > 0:
    keyboard_detected = 0
    touchpad_detected = 0

    with open('/proc/bus/input/devices', 'r') as f:
        lines = f.readlines()
        for line in lines:
            if touchpad_detected == 0 and ("Name=\"ASUE" in line or "Name=\"ELAN" in line) and "Touchpad" in line:
                touchpad_detected = 1

            if touchpad_detected == 1:
                if "S: " in line:
                    device_id = re.sub(r".*i2c-(\d+)/.*$", r'\1', line).strip()

                if "H: " in line:
                    touchpad = line.split("event")[1].split(" ")[0]
                    touchpad_detected = 2

            if keyboard_detected == 0 and ("AT Translated Set 2 keyboard" in line or "Asus Keyboard" in line):
                keyboard_detected = 1

            if keyboard_detected == 1 and "H: " in line:
                keyboard = line.split("event")[1].split(" ")[0]
                keyboard_detected = 2

            if keyboard_detected == 2 and touchpad_detected == 2:
                break

    if keyboard_detected != 2 or touchpad_detected != 2:
        tries -= 1
        if tries == 0:
            log.error("Cannot detect keyboard/touchpad")
            sys.exit(1)
        sleep(try_sleep)
    else:
        break

fd_t = open('/dev/input/event' + touchpad, 'rb')
fcntl(fd_t, F_SETFL, os.O_NONBLOCK)
d_t = Device(fd_t)

fd_k = open('/dev/input/event' + keyboard, 'rb')
fcntl(fd_k, F_SETFL, os.O_NONBLOCK)
d_k = Device(fd_k)

ai = d_t.absinfo[EV_ABS.ABS_X]
(minx, maxx) = (ai.minimum, ai.maximum)
ai = d_t.absinfo[EV_ABS.ABS_Y]
(miny, maxy) = (ai.minimum, ai.maximum)

percentage_key = EV_KEY.KEY_5
calculator_key = EV_KEY.KEY_CALC

dev = Device()
dev.name = "Asus Touchpad/Numpad"
dev.enable(EV_KEY.KEY_LEFTSHIFT)
dev.enable(EV_KEY.KEY_NUMLOCK)
dev.enable(calculator_key)

for col in model_layout.keys:
    for key in col:
        dev.enable(key)

udev = dev.create_uinput_device()

BRIGHT_VAL = [hex(val) for val in [31, 24, 1]]

def activate_numlock(brightness, send_key=True):
    cmd = f"i2ctransfer -f -y {device_id} w13@0x15 0x05 0x00 0x3d 0x03 0x06 0x00 0x07 0x00 0x0d 0x14 0x03 {BRIGHT_VAL[brightness]} 0xad"
    if send_key:
        udev.send_events([
            InputEvent(EV_KEY.KEY_NUMLOCK, 1),
            InputEvent(EV_SYN.SYN_REPORT, 0),
            InputEvent(EV_KEY.KEY_NUMLOCK, 0),
            InputEvent(EV_SYN.SYN_REPORT, 0)
        ])
    d_t.grab()
    subprocess.call(cmd, shell=True)

def deactivate_numlock(send_key=True):
    cmd = f"i2ctransfer -f -y {device_id} w13@0x15 0x05 0x00 0x3d 0x03 0x06 0x00 0x07 0x00 0x0d 0x14 0x03 0x00 0xad"
    if send_key:
        udev.send_events([
            InputEvent(EV_KEY.KEY_NUMLOCK, 1),
            InputEvent(EV_SYN.SYN_REPORT, 0),
            InputEvent(EV_KEY.KEY_NUMLOCK, 0),
            InputEvent(EV_SYN.SYN_REPORT, 0)
        ])
    d_t.ungrab()
    subprocess.call(cmd, shell=True)

def active_hypr_sockets():
    return set(glob.glob('/run/user/*/hypr/*/.socket.sock'))

pending_signal: Optional[str] = None

def _on_sigusr1(_signum, _frame):
    global pending_signal
    pending_signal = 'off'

def _on_sigusr2(_signum, _frame):
    global pending_signal
    pending_signal = 'on'

signal.signal(signal.SIGUSR1, _on_sigusr1)
signal.signal(signal.SIGUSR2, _on_sigusr2)

# Activate numlock immediately for greetd/tuigreet login, then auto-close
# once a new Hyprland session socket appears after login.
brightness = 2
numlock = True
activate_numlock(brightness, send_key=False)

known_hypr_sockets = active_hypr_sockets()
last_hypr_check = time.monotonic()

x = 0
y = 0
button_pressed = None

while True:
    if pending_signal is not None:
        action = pending_signal
        pending_signal = None
        if action == 'off' and numlock:
            numlock = False
            button_pressed = None
            deactivate_numlock(send_key=False)
        elif action == 'on' and not numlock:
            numlock = True
            activate_numlock(brightness, send_key=False)

    now = time.monotonic()
    if now - last_hypr_check >= 0.25:
        last_hypr_check = now
        cur_sockets = active_hypr_sockets()
        if cur_sockets - known_hypr_sockets:
            known_hypr_sockets = cur_sockets
            if numlock:
                numlock = False
                button_pressed = None
                deactivate_numlock(send_key=False)
        elif cur_sockets != known_hypr_sockets:
            known_hypr_sockets = cur_sockets

    try:
        r, _, _ = select.select([fd_t], [], [], 0.05)
        if not r:
            continue
    except (select.error, OSError):
        sleep(0.05)
        continue

    try:
        events = list(d_t.events())
    except libevdev.device.EventsDroppedException:
        try:
            events = list(d_t.sync())
        except Exception:
            events = []
    except Exception as err:
        log.warning(f"Error reading events: {err}")
        events = []

    for e in events:

        if not (
            e.matches(EV_ABS.ABS_MT_POSITION_X)
            or e.matches(EV_ABS.ABS_MT_POSITION_Y)
            or e.matches(EV_KEY.BTN_TOOL_FINGER)
        ):
            continue

        if e.matches(EV_ABS.ABS_MT_POSITION_X):
            x = e.value
            continue

        if e.matches(EV_ABS.ABS_MT_POSITION_Y):
            y = e.value
            continue

        if e.value == 1 and not button_pressed:

            if (x > 0.95 * maxx) and (y < 0.09 * maxy):
                numlock = not numlock
                if numlock:
                    activate_numlock(brightness, send_key=True)
                else:
                    deactivate_numlock(send_key=True)
                continue

            if not numlock:
                continue

            col = math.floor(model_layout.cols * x / (maxx + 1))
            row = math.floor((model_layout.rows * y / maxy) - model_layout.top_offset)

            if row < 0:
                continue

            try:
                button_pressed = model_layout.keys[row][col]
            except Exception:
                continue

            events_to_send = [InputEvent(button_pressed, 1), InputEvent(EV_SYN.SYN_REPORT, 0)]
            try:
                udev.send_events(events_to_send)
            except Exception:
                pass

        elif e.value == 0 and button_pressed:
            try:
                udev.send_events([InputEvent(button_pressed, 0), InputEvent(EV_SYN.SYN_REPORT, 0)])
            except Exception:
                pass
            button_pressed = None
