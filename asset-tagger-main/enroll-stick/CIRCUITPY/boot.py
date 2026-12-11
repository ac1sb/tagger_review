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

# hide_drive = yes hides the drive even when enroll.txt has a mistake
# elsewhere: the file may hold a password, and holding A still brings the
# drive back to fix it. Only when the file can't be read at all, or button A
# can't be found, is the drive left showing, since A couldn't bring it back.
try:
    with open('/enroll.txt') as f:
        cfg = es.parse(f.read())
    hide = cfg.setting_bool('hide_drive')
    pin_name = es.hardware(cfg)['buttons'][0][1]
except Exception:
    hide = False          # no readable config: keep the drive so it can be fixed

held = True
if hide:
    try:
        btn = digitalio.DigitalInOut(getattr(board, pin_name))
        btn.direction = digitalio.Direction.INPUT
        btn.pull = digitalio.Pull.UP
        time.sleep(0.05)
        held = not btn.value
        btn.deinit()
    except Exception:
        held = True       # no button A on that pin: keep the drive
    if not held:
        storage.disable_usb_drive()
        usb_cdc.disable()
