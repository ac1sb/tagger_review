# Enrollment stick - runs once at plug-in, before code.py.
#
# With hide_drive = yes in enroll.txt, the CIRCUITPY drive and the serial
# console are switched off unless button A is held while plugging in. Then
# someone who plugs the stick into a computer can't just open enroll.txt.
# To edit it: hold A, plug in, let go once the drive appears.
#
# This stops casual reading only: anyone with the stick and the right tools
# can still read its memory. Never put an account on it that can do more
# than enroll devices.

import time
import board
import digitalio
import storage
import usb_cdc

import enroll_script as es

try:
    with open('/enroll.txt') as f:
        cfg = es.parse(f.read())
    hide = cfg.setting_bool('hide_drive') and not cfg.errors
    pin_name = es.hardware(cfg)['buttons'][0][1]
except Exception:
    hide = False          # no readable config: keep the drive so it can be fixed

if hide:
    btn = digitalio.DigitalInOut(getattr(board, pin_name))
    btn.direction = digitalio.Direction.INPUT
    btn.pull = digitalio.Pull.UP
    time.sleep(0.05)
    held = not btn.value
    btn.deinit()
    if not held:
        storage.disable_usb_drive()
        usb_cdc.disable()
