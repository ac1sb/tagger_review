# Enrollment stick - CircuitPython firmware for a Raspberry Pi Pico.
#
# Plugged into a Chromebook it is a USB keyboard that does NOTHING until one
# of its buttons is pressed. A press runs that button's steps from enroll.txt
# (by default: Ctrl+Alt+E, which opens enterprise enrollment).
#
# Needs, in CIRCUITPY/lib/ (from the Adafruit CircuitPython library bundle):
#   adafruit_hid/                 always
#   adafruit_st7789.mpy           only with a screen
#   adafruit_display_text/        only with a screen
#
# Status: the screen (if any) says what is happening; the light shows
#   blue = ready, yellow = typing, cyan/blinking = waiting for a button,
#   green = done, red = enroll.txt has a problem (nothing will be typed).

import time
import board
import digitalio
import usb_hid

import enroll_script as es

CONFIG = '/enroll.txt'


def pin(name):
    return getattr(board, name)


# ------------------------------------------------------------------ light
class Light:
    COLOURS = {'off': (0, 0, 0), 'blue': (0, 0, 1), 'yellow': (1, 1, 0), 'cyan': (0, 1, 1),
               'green': (0, 1, 0), 'red': (1, 0, 0)}

    def __init__(self, hw):
        self.low = hw['led_active_low']
        names = hw['led'] if isinstance(hw['led'], tuple) else (hw['led'],)
        self.pins = []
        for n in names:
            try:
                p = digitalio.DigitalInOut(pin(n))
                p.direction = digitalio.Direction.OUTPUT
                self.pins.append(p)
            except Exception:
                pass
        self.colour = 'off'

    def set(self, colour):
        self.colour = colour
        rgb = self.COLOURS.get(colour, (0, 0, 0))
        if len(self.pins) == 3:
            for p, on in zip(self.pins, rgb):
                p.value = (not on) if self.low else bool(on)
        elif self.pins:
            # One plain LED: on for every state except off.
            on = colour != 'off'
            self.pins[0].value = (not on) if self.low else on


# ------------------------------------------------------------------ screen
class Screen:
    """The text on the display, or nothing when the board has none."""

    def __init__(self, hw):
        self.ok = False
        self.width = 19
        d = hw['display']
        if not d:
            return
        try:
            import displayio
            import terminalio
            import busio
            import adafruit_st7789
            from adafruit_display_text import label
            try:
                from fourwire import FourWire
            except ImportError:
                FourWire = displayio.FourWire
            displayio.release_displays()
            spi = busio.SPI(clock=pin(d['sck']), MOSI=pin(d['mosi']))
            bus = FourWire(spi, command=pin(d['dc']), chip_select=pin(d['cs']))
            self.display = adafruit_st7789.ST7789(
                bus, width=d['width'], height=d['height'], rowstart=d['rowstart'],
                colstart=d['colstart'], rotation=d['rotation'], backlight_pin=pin(d['backlight']))
            # The built-in font is 6 pixels wide per character before scaling.
            ts = d.get('title_scale', 2)
            bs = d.get('body_scale', 2)
            group = displayio.Group()
            self.title = label.Label(terminalio.FONT, text='', scale=ts, color=0xFFFFFF, x=6, y=7 * ts)
            self.body = label.Label(terminalio.FONT, text='', scale=bs, color=0xC8C8C8, x=6,
                                    y=d.get('body_y', 46), line_spacing=1.0)
            group.append(self.title)
            group.append(self.body)
            try:
                self.display.root_group = group
            except AttributeError:
                self.display.show(group)
            self.title_width = max(8, d['width'] // (6 * ts) - 1)
            self.width = max(10, d['width'] // (6 * bs) - 1)
            self.lines = d.get('body_lines', 4)
            self.ok = True
        except Exception as e:
            print('screen not started:', e)

    COLOURS = {'blue': 0x4DA3FF, 'yellow': 0xFFD23F, 'cyan': 0x3FE0E0, 'green': 0x4CD964, 'red': 0xFF5050}

    def show(self, title, body='', colour='blue'):
        print('[%s] %s' % (title, body))
        if not self.ok:
            return
        self.title.text = title[:self.title_width]
        self.title.color = self.COLOURS.get(colour, 0xFFFFFF)
        self.body.text = '\n'.join(es.wrap(body, self.width)[:self.lines])


# ------------------------------------------------------------------ buttons
class Buttons:
    def __init__(self, hw):
        self.pins = []
        for name, p in hw['buttons']:
            io = digitalio.DigitalInOut(pin(p))
            io.direction = digitalio.Direction.INPUT
            io.pull = digitalio.Pull.UP          # pressed = connected to GND
            self.pins.append((name, io))

    def pressed(self):
        for name, io in self.pins:
            if not io.value:
                return name
        return None

    def wait_release(self):
        while self.pressed():
            time.sleep(0.01)
        time.sleep(0.05)                         # debounce

    def wait_press(self, blink=None):
        t = 0
        while True:
            n = self.pressed()
            if n:
                time.sleep(0.03)
                if self.pressed() == n:
                    self.wait_release()
                    return n
            time.sleep(0.02)
            t += 1
            if blink and t % 25 == 0:
                blink()


# ------------------------------------------------------------------ keyboard
class Keys:
    def __init__(self):
        from adafruit_hid.keyboard import Keyboard
        from adafruit_hid.keycode import Keycode
        from adafruit_hid.keyboard_layout_us import KeyboardLayoutUS
        self.Keycode = Keycode
        # The host can take a moment to accept a new keyboard.
        for _ in range(9):
            try:
                self.kbd = Keyboard(usb_hid.devices)
                break
            except OSError:
                time.sleep(1)
        else:
            self.kbd = Keyboard(usb_hid.devices)   # last try: an error now is reported
        self.layout = KeyboardLayoutUS(self.kbd)

    def press(self, keys):
        codes = [getattr(self.Keycode, k) for k in keys]
        try:
            self.kbd.press(*codes)
            time.sleep(0.05)
        finally:
            # Never leave Ctrl or Alt held down, even if the press failed.
            self.kbd.release_all()

    def type(self, text, delay):
        for ch in text:
            self.layout.write(ch)
            if delay:
                time.sleep(delay)


# ------------------------------------------------------------------ main
class Stick:
    """The io object es.run() drives."""

    def __init__(self, keys, screen, light, buttons):
        self.keys, self.screen, self.light, self.buttons = keys, screen, light, buttons
        self.label = ''

    def press(self, keys):
        self.keys.press(keys)

    def type(self, text, delay):
        self.keys.type(text, delay)

    def sleep(self, s):
        time.sleep(s)

    def show(self, text):
        self.screen.show(self.label, text, 'yellow')

    def _wait(self, title, text, allowed=None):
        # Blinks cyan until a button (one of allowed, if given) is pressed.
        self.light.set('cyan')
        self.screen.show(title, text, 'cyan')
        state = {'on': True}

        def blink():
            state['on'] = not state['on']
            self.light.set('cyan' if state['on'] else 'off')
        while True:
            name = self.buttons.wait_press(blink)
            if allowed is None or name in allowed:
                break
        self.light.set('yellow')
        return name

    def wait_button(self, text):
        self._wait('Waiting', text)
        self.screen.show(self.label, 'Typing...', 'yellow')

    def choose(self, pairs):
        # CHOOSE: list "A: SVSU-Guest" etc. and wait for one of those buttons.
        name = self._wait(self.label or 'Pick one', '\n'.join('%s: %s' % p for p in pairs),
                          [n for n, _ in pairs])
        self.screen.show(self.label, dict(pairs)[name], 'yellow')
        return name


def fail(screen, light, lines):
    # A config problem: say so and never type anything.
    light.set('red')
    screen.show('Fix enroll.txt', ' '.join(lines[:2]), 'red')
    for line in lines:
        print('enroll.txt:', line)
    # A single plain LED can't show red, so it flashes fast instead (steady
    # on means ready).
    single = len(light.pins) == 1
    while True:
        if single:
            light.set('off')
            time.sleep(0.15)
            light.set('red')
        time.sleep(0.15 if single else 1)


def main():
    try:
        with open(CONFIG) as f:
            cfg = es.parse(f.read())
    except OSError:
        cfg = es.parse('')
        cfg.errors.insert(0, 'enroll.txt is missing')
    hw = es.hardware(cfg)
    light = Light(hw)
    screen = Screen(hw)
    if cfg.errors:
        fail(screen, light, cfg.errors)
    buttons = Buttons(hw)
    keys = Keys()
    stick = Stick(keys, screen, light, buttons)
    menu = '  '.join('%s: %s' % (b.name, b.label) for b in cfg.buttons)
    runs = 0
    light.set('blue')
    screen.show('Ready', menu, 'blue')
    name = countdown(cfg, screen, light, buttons, menu)
    while True:
        if name is None:
            name = buttons.wait_press()
        b = cfg.button(name)
        name = None
        if b is None:
            continue
        stick.label = b.label
        light.set('yellow')
        screen.show(b.label, 'Typing...', 'yellow')
        try:
            es.run(b, cfg, stick)
            runs += 1
            light.set('green')
            screen.show('Done: ' + b.label, 'Runs this session: %d   %s' % (runs, menu), 'green')
        except Exception as e:
            try:
                keys.kbd.release_all()
            except Exception:
                pass      # USB gone mid-run: nothing to release, keep going
            light.set('red')
            screen.show('Stopped', str(e), 'red')


def countdown(cfg, screen, light, buttons, menu):
    # autostart = A 30: once, after power-up, run A when the time is up unless
    # a button is pressed first (which only cancels). Returns the button to
    # run, or None.
    auto = es.autostart(cfg)
    if not auto:
        return None
    name, secs = auto
    label = cfg.button(name).label
    end = time.monotonic() + secs
    shown = -1
    while True:
        left = end - time.monotonic()
        if left <= 0:
            return name
        whole = int(left)
        if whole < left:
            whole += 1                       # seconds left, rounded up
        if whole != shown:
            shown = whole
            light.set('cyan' if shown % 2 else 'blue')
            screen.show('%s in %ds' % (label, shown), 'Starts by itself. Press any button to cancel.', 'cyan')
        if buttons.pressed():
            buttons.wait_release()
            light.set('blue')
            screen.show('Ready', 'Autostart cancelled.  ' + menu, 'blue')
            return None
        time.sleep(0.05)


main()
