# Runs code.py and boot.py on a PC with stand-ins for the CircuitPython
# modules (board, digitalio, usb_hid, adafruit_hid, the screen), pressing
# buttons on a schedule. Catches mistakes the parser tests can't: a wrong
# attribute name, a crash on the way to typing. It can't tell whether a real
# Chromebook reacts as expected - that needs the real stick.
import os
import sys
import types
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
STICK = os.path.join(os.path.dirname(HERE), 'CIRCUITPY')
sys.path.insert(0, STICK)
import enroll_script as es  # noqa: E402


class StopSim(BaseException):
    pass


class Sim:
    """A pretend Pico: a clock, buttons held on a schedule, what got typed."""

    def __init__(self, presses, config, display=False):
        self.t = 0.0
        self.presses = list(presses)       # (button name, at seconds)
        self.held = None
        self.release_at = 0.0
        self.out = []                      # ('press', keys) / ('type', ch)
        self.config = config
        self.display = display
        self.drive_off = False
        self.cdc_off = False
        self.shown = []
        self.led = []                      # values written to the onboard LED

    def sleep(self, s):
        self.t += max(s, 0.001)
        if self.held and self.t >= self.release_at:
            self.held = None
        if not self.held and self.presses and self.t >= self.presses[0][1]:
            self.held = self.presses.pop(0)[0]
            self.release_at = self.t + 0.15
        if not self.presses and not self.held and self.t > 10000:
            raise StopSim()


def modules(sim, button_pins):
    m = {}
    t = types.ModuleType('time')
    t.sleep = sim.sleep
    t.monotonic = lambda: sim.t
    m['time'] = t

    board = types.ModuleType('board')
    for i in range(30):
        setattr(board, 'GP%d' % i, 'GP%d' % i)
    board.LED = 'LED'
    m['board'] = board

    dio = types.ModuleType('digitalio')

    class Direction:
        INPUT = 'in'
        OUTPUT = 'out'

    class Pull:
        UP = 'up'

    class DigitalInOut:
        def __init__(self, p):
            self.pin = p
            self.direction = None
            self.pull = None
            self._v = False

        @property
        def value(self):
            if self.direction == 'in':
                return sim.held is None or button_pins.get(sim.held) != self.pin
            return self._v

        @value.setter
        def value(self, v):
            self._v = v
            if self.pin == 'LED':
                sim.led.append(bool(v))

        def deinit(self):
            pass
    dio.Direction, dio.Pull, dio.DigitalInOut = Direction, Pull, DigitalInOut
    m['digitalio'] = dio

    hid = types.ModuleType('usb_hid')
    hid.devices = []
    m['usb_hid'] = hid

    pkg = types.ModuleType('adafruit_hid')
    pkg.__path__ = []
    kb = types.ModuleType('adafruit_hid.keyboard')
    kc = types.ModuleType('adafruit_hid.keycode')
    lay = types.ModuleType('adafruit_hid.keyboard_layout_us')

    class Keycode:
        pass
    for v in set(es.KEYS.values()):
        setattr(Keycode, v, v)

    class Keyboard:
        def __init__(self, devices):
            self.down = []

        def press(self, *codes):
            self.down = list(codes)

        def release_all(self):
            if self.down:
                sim.out.append(('press', tuple(self.down)))
            self.down = []

    class KeyboardLayoutUS:
        def __init__(self, k):
            pass

        def write(self, ch):
            sim.out.append(('type', ch))
    kb.Keyboard, kc.Keycode, lay.KeyboardLayoutUS = Keyboard, Keycode, KeyboardLayoutUS
    m.update({'adafruit_hid': pkg, 'adafruit_hid.keyboard': kb, 'adafruit_hid.keycode': kc,
              'adafruit_hid.keyboard_layout_us': lay})

    st = types.ModuleType('storage')
    st.disable_usb_drive = lambda: setattr(sim, 'drive_off', True)
    m['storage'] = st
    cdc = types.ModuleType('usb_cdc')
    cdc.disable = lambda: setattr(sim, 'cdc_off', True)
    m['usb_cdc'] = cdc

    # Screen stand-ins.
    class Any:
        def __init__(self, *a, **k):
            self.items = []

        def append(self, x):
            self.items.append(x)
    disp = types.ModuleType('displayio')
    disp.release_displays = lambda: None
    disp.Group = Any
    m['displayio'] = disp
    fw = types.ModuleType('fourwire')
    fw.FourWire = Any
    m['fourwire'] = fw
    bus = types.ModuleType('busio')
    bus.SPI = Any
    m['busio'] = bus
    term = types.ModuleType('terminalio')
    term.FONT = None
    m['terminalio'] = term
    st7789 = types.ModuleType('adafruit_st7789')

    class ST7789(Any):
        root_group = None

        def __init__(self, *a, **k):
            Any.__init__(self)
            sim.screen_args = k
    st7789.ST7789 = ST7789
    m['adafruit_st7789'] = st7789
    dt = types.ModuleType('adafruit_display_text')
    dt.__path__ = []
    lab = types.ModuleType('adafruit_display_text.label')

    class Label:
        def __init__(self, font, text='', **k):
            self._t = text
            self.color = k.get('color')

        @property
        def text(self):
            return self._t

        @text.setter
        def text(self, v):
            self._t = v
            sim.shown.append(v)
    lab.Label = Label
    dt.label = lab
    m['adafruit_display_text'] = dt
    m['adafruit_display_text.label'] = lab
    return m


def run_file(name, sim, button_pins):
    saved = {k: sys.modules.get(k) for k in list(modules(sim, button_pins))}
    sys.modules.update(modules(sim, button_pins))
    real_open = open

    def fake_open(path, *a, **k):
        if path == '/enroll.txt':
            if sim.config is None:
                raise OSError('missing')
            import io
            return io.StringIO(sim.config)
        return real_open(path, *a, **k)
    src = real_open(os.path.join(STICK, name)).read()
    g = {'__name__': '__main__', 'open': fake_open}
    try:
        exec(compile(src, name, 'exec'), g)
    except StopSim:
        pass
    finally:
        for k, v in saved.items():
            if v is None:
                sys.modules.pop(k, None)
            else:
                sys.modules[k] = v


def typed(sim):
    out, word = [], ''
    for kind, v in sim.out:
        if kind == 'type':
            word += v
        else:
            if word:
                out.append(word)
                word = ''
            out.append('+'.join(v))
    if word:
        out.append(word)
    return out


PICO = {'A': 'GP15'}
PACK = {'A': 'GP12', 'B': 'GP13', 'X': 'GP14', 'Y': 'GP15'}


class Firmware(unittest.TestCase):
    def test_nothing_typed_without_a_press(self):
        sim = Sim([], open(os.path.join(STICK, 'enroll.txt')).read())
        run_file('code.py', sim, PICO)
        self.assertEqual(sim.out, [])

    def test_shipped_config_button_a_sends_ctrl_alt_e(self):
        sim = Sim([('A', 1.0)], open(os.path.join(STICK, 'enroll.txt')).read())
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['CONTROL+ALT+E'])

    def test_twice_is_two_runs(self):
        sim = Sim([('A', 1.0), ('A', 5.0)], '[button A]\nPRESS CTRL ALT E')
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['CONTROL+ALT+E', 'CONTROL+ALT+E'])

    def test_waitbutton_holds_until_pressed(self):
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'full-enrollment.txt')).read()
        # Pressed once: Ctrl+Alt+E only; the account waits for the next press.
        sim = Sim([('A', 1.0)], cfg)
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['CONTROL+ALT+E'])
        sim = Sim([('A', 1.0), ('A', 4.0), ('A', 8.0), ('A', 12.0)], cfg)
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['CONTROL+ALT+E', 'enroll@yourschool.org', 'ENTER', 'change-me', 'ENTER', 'ENTER'])

    def test_display_pack_buttons_and_screen(self):
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'display-pack-guided.txt')).read()
        # Y = Next; X = Enroll, which waits for a press before typing the account.
        sim = Sim([('Y', 1.0), ('X', 3.0), ('B', 6.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), ['ENTER', 'CONTROL+ALT+E', 'your-enroll-account@svsu.org', 'ENTER'])
        self.assertTrue(any('Ready' in s for s in sim.shown), sim.shown)
        self.assertTrue(any('Done' in s for s in sim.shown), sim.shown)
        # The example is set up for the 2.0" pack: full 320x240, no offsets.
        a = sim.screen_args
        self.assertEqual((a['width'], a['height'], a['rowstart'], a['colstart'], a['rotation']), (320, 240, 0, 0, 270))

    def test_start_button_runs_the_whole_chain(self):
        # A: Enter on the welcome screen, pick B (FES-GUEST) as the network,
        # then a press at each "ready?" stop.
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'display-pack-guided.txt')).read()
        sim = Sim([('A', 1.0), ('B', 3.0), ('Y', 12.0), ('Y', 16.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), ['ENTER'] + ['TAB'] * 4 +
                         ['ENTER', 'FES-GUEST', 'ENTER', 'CONTROL+ALT+E', 'your-enroll-account@svsu.org', 'ENTER'])
        self.assertTrue(any('2-step' in s for s in sim.shown), sim.shown)

    def test_chain_stops_at_each_ready_check(self):
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'display-pack-guided.txt')).read()
        sim = Sim([('A', 1.0), ('X', 3.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), ['ENTER'] + ['TAB'] * 4 + ['ENTER', 'AHS-GUEST', 'ENTER'])

    def test_autostart_runs_after_the_countdown(self):
        cfg = '[settings]\nautostart = A 20\n[button A]\nPRESS ENTER'
        sim = Sim([], cfg)
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['ENTER'])

    def test_autostart_is_cancelled_by_a_press(self):
        cfg = '[settings]\nautostart = A 20\n[button A]\nPRESS ENTER'
        sim = Sim([('A', 5.0)], cfg)                       # cancels; isn't a run
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), [])
        sim = Sim([('A', 5.0), ('A', 30.0)], cfg)          # a later press runs as usual
        run_file('code.py', sim, PICO)
        self.assertEqual(typed(sim), ['ENTER'])

    def test_autostart_counts_down_on_screen(self):
        cfg = '[settings]\nhardware = pimoroni_display_pack_2\nautostart = A 3\n[button A: Start]\nPRESS ENTER'
        sim = Sim([], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual([s for s in sim.shown if s.startswith('Start in')], ['Start in 3s', 'Start in 2s', 'Start in 1s'])

    def test_powerwash_buttons(self):
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'powerwash.txt')).read()
        # A: nothing until the first press goes on; then Ctrl+Alt+Shift+R, a stop, Enter.
        sim = Sim([('A', 1.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), [])
        sim = Sim([('A', 1.0), ('Y', 3.0), ('Y', 6.0), ('B', 20.0), ('Y', 22.0), ('Y', 25.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), ['CONTROL+ALT+SHIFT+R', 'ENTER', 'ENTER', 'ENTER'])

    def test_display_pack_picks_a_network(self):
        # B joins Wi-Fi: the screen lists the networks; Y isn't one, so it's
        # ignored, then X picks AHS-GUEST.
        cfg = open(os.path.join(os.path.dirname(HERE), 'examples', 'display-pack-guided.txt')).read()
        sim = Sim([('B', 1.0), ('Y', 3.0), ('X', 5.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        self.assertEqual(typed(sim), ['TAB'] * 4 + ['ENTER', 'AHS-GUEST', 'ENTER'])
        self.assertIn('A: SVSU-Guest\nB: FES-GUEST\nX: AHS-GUEST', sim.shown)
        self.assertIn('Joining AHS-GUEST', sim.shown)

    def test_small_display_pack_keeps_its_offsets(self):
        cfg = '[settings]\nhardware = pimoroni_display_pack\n[button A]\nSHOW ' + 'word ' * 40
        sim = Sim([('A', 1.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        a = sim.screen_args
        self.assertEqual((a['width'], a['height'], a['rowstart'], a['colstart']), (240, 135, 40, 53))
        long = [s for s in sim.shown if s.startswith('word')][0].split('\n')
        self.assertEqual(len(long), 4)                       # 4 lines fit on the small screen
        self.assertTrue(all(len(x) <= 19 for x in long), long)

    def test_big_display_pack_fits_more_text(self):
        cfg = '[settings]\nhardware = pimoroni_display_pack_2\n[button A]\nSHOW ' + 'word ' * 40
        sim = Sim([('A', 1.0)], cfg, display=True)
        run_file('code.py', sim, PACK)
        long = [s for s in sim.shown if s.startswith('word')][0].split('\n')
        self.assertEqual(len(long), 6)
        self.assertTrue(all(len(x) <= 25 for x in long), long)
        self.assertTrue(any(len(x) > 19 for x in long), long)

    def test_a_button_with_no_steps_does_nothing(self):
        cfg = '[settings]\nbuttons = A:GP15, B:GP14\n[button A]\nPRESS TAB'
        sim = Sim([('B', 1.0)], cfg)
        run_file('code.py', sim, {'A': 'GP15', 'B': 'GP14'})
        self.assertEqual(sim.out, [])

    def test_bad_config_types_nothing(self):
        sim = Sim([('A', 1.0)], '[button A]\nTYPE {MISSING}')
        run_file('code.py', sim, PICO)
        self.assertEqual(sim.out, [])
        sim = Sim([('A', 1.0)], None)
        run_file('code.py', sim, PICO)
        self.assertEqual(sim.out, [])

    def test_bad_config_flashes_the_plain_led(self):
        # Steady on is "ready", so a problem must look different.
        def flips(sim):
            return sum(1 for a, b in zip(sim.led, sim.led[1:]) if a != b)
        for config in ('[button A]\nTYPE {MISSING}', None):
            sim = Sim([], config)
            run_file('code.py', sim, PICO)
            self.assertGreater(flips(sim), 100)
        ok = Sim([('A', 1.0)], '[button A]\nPRESS CTRL ALT E')
        run_file('code.py', ok, PICO)
        self.assertLess(flips(ok), 5)
        self.assertTrue(ok.led[-1])


class Boot(unittest.TestCase):
    def test_drive_stays_by_default(self):
        sim = Sim([], open(os.path.join(STICK, 'enroll.txt')).read())
        run_file('boot.py', sim, PICO)
        self.assertFalse(sim.drive_off)

    def test_hidden_unless_a_is_held(self):
        cfg = '[settings]\nhide_drive = yes\n[button A]\nPRESS TAB'
        sim = Sim([], cfg)
        run_file('boot.py', sim, PICO)
        self.assertTrue(sim.drive_off and sim.cdc_off)
        sim = Sim([], cfg)
        sim.held, sim.release_at = 'A', 99
        run_file('boot.py', sim, PICO)
        self.assertFalse(sim.drive_off)

    def test_a_mistake_in_the_file_still_hides_it(self):
        # It may hold a password; holding A still brings the drive back.
        cfg = '[settings]\nhide_drive = yes\n[button A]\nTYPE {X}'
        sim = Sim([], cfg)
        run_file('boot.py', sim, PICO)
        self.assertTrue(sim.drive_off)
        sim = Sim([], cfg)
        sim.held, sim.release_at = 'A', 99
        run_file('boot.py', sim, PICO)
        self.assertFalse(sim.drive_off)

    def test_no_button_a_keeps_the_drive(self):
        sim = Sim([], '[settings]\nhide_drive = yes\nbuttons = A:NOPIN\n[button A]\nPRESS TAB')
        run_file('boot.py', sim, PICO)
        self.assertFalse(sim.drive_off)


if __name__ == '__main__':
    unittest.main()
