# Enrollment stick - reads enroll.txt and runs its steps.
#
# No CircuitPython modules are imported here, so this same file runs on a PC
# for the tests (tests/test_enroll_script.py) and for checking a config before
# it goes on the stick (python enroll_script.py path/to/enroll.txt).
#
# enroll.txt is plain text, in sections:
#
#   [settings]          hardware, buttons, delays, hide_drive  (key = value)
#   [vars]              names used as {NAME} in the steps        (key = value)
#   [button A: Enroll]  the steps a button runs, one per line
#
# See README.md for every command and key name.

VERSION = '1.0'

# Hardware the firmware knows. Pin names are CircuitPython's (board.GP15...).
PROFILES = {
    # A bare Pico (or Pico W / Pico 2) with push buttons wired from a pin to
    # GND. The onboard LED shows the state.
    'pico': {
        'buttons': [('A', 'GP15')],
        'display': None,
        'led': 'LED',
        'led_active_low': False,
    },
    # Pimoroni Pico Display Pack: 1.14" 240x135 screen, buttons A B X Y and an
    # RGB LED, on the back of a Pico H. No wiring.
    'pimoroni_display_pack': {
        'buttons': [('A', 'GP12'), ('B', 'GP13'), ('X', 'GP14'), ('Y', 'GP15')],
        'display': {'driver': 'st7789', 'width': 240, 'height': 135, 'rowstart': 40, 'colstart': 53,
                    'rotation': 270, 'sck': 'GP18', 'mosi': 'GP19', 'dc': 'GP16', 'cs': 'GP17', 'backlight': 'GP20',
                    'title_scale': 2, 'body_scale': 2, 'body_y': 46, 'body_lines': 4},
        'led': ('GP6', 'GP7', 'GP8'),
        'led_active_low': True,
    },
    # Pimoroni Pico Display Pack 2.0: the same pins as the 1.14" pack, with a
    # 2.0" 320x240 screen (no offsets). Pins from Pimoroni's pico_display_2
    # library; screen settings from Adafruit's ST7789 example for this pack.
    'pimoroni_display_pack_2': {
        'buttons': [('A', 'GP12'), ('B', 'GP13'), ('X', 'GP14'), ('Y', 'GP15')],
        'display': {'driver': 'st7789', 'width': 320, 'height': 240, 'rowstart': 0, 'colstart': 0,
                    'rotation': 270, 'sck': 'GP18', 'mosi': 'GP19', 'dc': 'GP16', 'cs': 'GP17', 'backlight': 'GP20',
                    'title_scale': 3, 'body_scale': 2, 'body_y': 70, 'body_lines': 6},
        'led': ('GP6', 'GP7', 'GP8'),
        'led_active_low': True,
    },
}

SETTINGS = {
    'hardware': 'pico',
    'buttons': '',            # e.g. "A:GP15, B:GP14" - replaces the profile's buttons
    'hide_drive': 'no',       # yes: the CIRCUITPY drive only shows while button A is held at plug-in
    'type_delay': '0.02',     # seconds between typed characters
    'step_delay': '0.3',      # seconds after every step
    'rotation': '',           # screen rotation override (0, 90, 180, 270)
    'autostart': '',          # e.g. "A 30": run button A by itself 30 s after power-up
}
MAX_AUTOSTART = 300

# Key names in PRESS / REPEAT -> adafruit_hid Keycode attribute names.
KEYS = {
    'CTRL': 'CONTROL', 'CONTROL': 'CONTROL', 'ALT': 'ALT', 'SHIFT': 'SHIFT',
    'GUI': 'GUI', 'SEARCH': 'GUI', 'LAUNCHER': 'GUI', 'WINDOWS': 'GUI', 'COMMAND': 'GUI',
    'ENTER': 'ENTER', 'RETURN': 'ENTER', 'TAB': 'TAB', 'ESC': 'ESCAPE', 'ESCAPE': 'ESCAPE',
    'SPACE': 'SPACEBAR', 'BACKSPACE': 'BACKSPACE', 'DELETE': 'DELETE',
    'UP': 'UP_ARROW', 'DOWN': 'DOWN_ARROW', 'LEFT': 'LEFT_ARROW', 'RIGHT': 'RIGHT_ARROW',
    'HOME': 'HOME', 'END': 'END', 'PAGEUP': 'PAGE_UP', 'PAGEDOWN': 'PAGE_DOWN',
}
for _c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ':
    KEYS[_c] = _c
for _i, _w in enumerate(('ZERO', 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE')):
    KEYS[str(_i)] = _w
for _i in range(1, 13):
    KEYS['F%d' % _i] = 'F%d' % _i

COMMANDS = ('PRESS', 'REPEAT', 'TYPE', 'TYPELN', 'WAIT', 'WAITBUTTON', 'SHOW', 'CHOOSE')
MAX_WAIT = 600


NAME_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_'


class Step:
    def __init__(self, line, cmd, keys=None, text='', seconds=0.0, count=1, parts=None, name='', options=None):
        self.line = line
        self.cmd = cmd
        self.keys = keys or []
        self.text = text          # for show: a picked {NAME} stays as {NAME}
        self.seconds = seconds
        self.count = count
        # The text to use when it runs: strings, and ('pick', NAME) for a
        # value an earlier CHOOSE in the same button picks.
        self.parts = parts if parts is not None else [text]
        self.name = name          # CHOOSE: the name it sets
        self.options = options or []


class Button:
    def __init__(self, name, label, line):
        self.name = name
        self.label = label
        self.line = line
        self.steps = []
        self.picked = []          # names set by CHOOSE so far (while reading)


class Config:
    def __init__(self):
        self.settings = dict(SETTINGS)
        self.vars = {}
        self.buttons = []      # Button, in file order
        self.errors = []       # "line N: what is wrong"

    def setting_bool(self, key):
        return str(self.settings.get(key, '')).strip().lower() in ('yes', 'true', 'on', '1')

    def setting_float(self, key):
        try:
            return float(self.settings.get(key, '0'))
        except ValueError:
            return 0.0

    def button(self, name):
        for b in self.buttons:
            if b.name == name:
                return b
        return None


def _err(cfg, line, msg):
    cfg.errors.append('line %d: %s' % (line, msg))


def _subst(cfg, line, text, picked=()):
    # {NAME} -> the value from [vars]. An unknown name is an error, so a typo
    # never gets typed into a Chromebook. A name in picked (set by an earlier
    # CHOOSE in the same button) is filled in when the step runs.
    # Returns (text to show, parts to run).
    shown = ''
    cur = ''
    parts = []
    i = 0
    while i < len(text):
        c = text[i]
        if c == '{':
            j = text.find('}', i + 1)
            if j < 0:
                _err(cfg, line, 'a "{" with no "}" after it')
                shown += text[i:]
                cur += text[i:]
                break
            name = text[i + 1:j].strip().upper()
            if name in picked:
                parts.append(cur)
                parts.append(('pick', name))
                cur = ''
                shown += '{%s}' % name
            elif name in cfg.vars:
                cur += cfg.vars[name]
                shown += cfg.vars[name]
            else:
                _err(cfg, line, 'no variable {%s} in [vars]' % name)
            i = j + 1
        else:
            cur += c
            shown += c
            i += 1
    parts.append(cur)
    return shown, [p for p in parts if p != '']


def _keys(cfg, line, words):
    keys = []
    for w in words:
        k = KEYS.get(w.upper())
        if k is None:
            _err(cfg, line, 'unknown key "%s"' % w)
        else:
            keys.append(k)
    return keys


def _typeable(cfg, line, text):
    for ch in text:
        if ord(ch) < 32 or ord(ch) > 126:
            _err(cfg, line, 'only plain keyboard characters can be typed (found %r)' % ch)
            return False
    return True


def _choose(cfg, line, rest, button):
    # CHOOSE WIFI = SVSU-Guest | FES-GUEST | AHS-GUEST
    name, eq, opts = rest.partition('=')
    name = name.strip().upper()
    if not eq or not name or not opts.strip() or [ch for ch in name if ch not in NAME_CHARS]:
        _err(cfg, line, 'CHOOSE needs a name and choices, e.g. CHOOSE WIFI = Net-1 | Net-2')
        return None
    options = []
    for o in opts.split('|'):
        o = _subst(cfg, line, o.strip())[0]
        if not o:
            _err(cfg, line, 'CHOOSE has an empty choice (two | with nothing between?)')
        elif _typeable(cfg, line, o):
            options.append(o)
    if name not in button.picked:
        button.picked.append(name)
    return Step(line, 'CHOOSE', text=name, name=name, options=options)


def _step(cfg, line, raw, button):
    parts = raw.split(None, 1)
    cmd = parts[0].upper()
    rest = parts[1] if len(parts) > 1 else ''
    if cmd not in COMMANDS:
        _err(cfg, line, 'unknown command "%s"' % parts[0])
        return None
    if cmd == 'PRESS':
        words = rest.replace('+', ' ').split()
        if not words:
            _err(cfg, line, 'PRESS needs at least one key')
            return None
        return Step(line, cmd, keys=_keys(cfg, line, words))
    if cmd == 'REPEAT':
        words = rest.replace('+', ' ').split()
        if len(words) < 2 or not words[0].isdigit():
            _err(cfg, line, 'REPEAT needs a count and a key, e.g. REPEAT 3 TAB')
            return None
        n = int(words[0])
        if n < 1 or n > 50:
            _err(cfg, line, 'REPEAT count must be 1 to 50')
        return Step(line, cmd, keys=_keys(cfg, line, words[1:]), count=n)
    if cmd in ('TYPE', 'TYPELN'):
        text, run_parts = _subst(cfg, line, rest, button.picked)
        if not run_parts and cmd == 'TYPE':
            _err(cfg, line, 'TYPE has nothing to type')
        _typeable(cfg, line, text)
        return Step(line, cmd, text=text, parts=run_parts)
    if cmd == 'CHOOSE':
        return _choose(cfg, line, rest, button)
    if cmd == 'WAIT':
        try:
            s = float(rest)
        except ValueError:
            _err(cfg, line, 'WAIT needs seconds, e.g. WAIT 2 or WAIT 0.5')
            return None
        if s < 0 or s > MAX_WAIT:
            _err(cfg, line, 'WAIT must be 0 to %d seconds' % MAX_WAIT)
        return Step(line, cmd, seconds=s)
    # WAITBUTTON, SHOW: a message, variables allowed.
    text, run_parts = _subst(cfg, line, rest, button.picked)
    return Step(line, cmd, text=text, parts=run_parts)


def parse(text):
    """enroll.txt -> Config. Problems go in cfg.errors; never raises."""
    cfg = Config()
    section = None
    current = None
    seen = {}
    for n, raw in enumerate(text.replace('\r\n', '\n').replace('\r', '\n').split('\n'), 1):
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        if line.startswith('[') and line.endswith(']'):
            head = line[1:-1].strip()
            low = head.lower()
            current = None
            if low in ('settings', 'vars'):
                section = low
            elif low.startswith('button'):
                section = 'button'
                rest = head[6:].strip()
                name, _, label = rest.partition(':')
                name = name.strip().upper()
                label = label.strip() or ('Button ' + name)
                if not name:
                    _err(cfg, n, 'a button section needs a name, e.g. [button A: Enroll]')
                    section = None
                    continue
                if name in seen:
                    _err(cfg, n, 'button %s already has a section (line %d)' % (name, seen[name]))
                seen[name] = n
                current = Button(name, label, n)
                cfg.buttons.append(current)
            else:
                _err(cfg, n, 'unknown section [%s]' % head)
                section = None
            continue
        if section in ('settings', 'vars'):
            key, eq, value = line.partition('=')
            key = key.strip()
            value = value.strip()
            if not eq or not key:
                _err(cfg, n, 'expected name = value')
                continue
            if section == 'settings':
                k = key.lower()
                if k not in SETTINGS:
                    _err(cfg, n, 'unknown setting "%s"' % key)
                    continue
                cfg.settings[k] = value
            else:
                cfg.vars[key.upper()] = value
            continue
        if section == 'button' and current is not None:
            st = _step(cfg, n, line, current)
            if st is not None:
                current.steps.append(st)
            continue
        _err(cfg, n, 'this line is not inside a [settings], [vars] or [button] section')
    _check(cfg)
    return cfg


def hardware(cfg):
    """The board's pins: the profile, with any [settings] overrides."""
    name = str(cfg.settings.get('hardware', 'pico')).strip().lower()
    prof = PROFILES.get(name, PROFILES['pico'])
    hw = {'name': name, 'buttons': list(prof['buttons']), 'display': prof['display'],
          'led': prof['led'], 'led_active_low': prof['led_active_low']}
    custom = str(cfg.settings.get('buttons', '')).strip()
    if custom:
        hw['buttons'] = []
        for part in custom.split(','):
            bname, _, pin = part.partition(':')
            hw['buttons'].append((bname.strip().upper(), pin.strip().upper()))
    rot = str(cfg.settings.get('rotation', '')).strip()
    if hw['display'] and rot:
        d = dict(hw['display'])
        d['rotation'] = int(rot)
        hw['display'] = d
    return hw


def _check(cfg):
    name = str(cfg.settings.get('hardware', '')).strip().lower()
    if name not in PROFILES:
        cfg.errors.append('settings: hardware must be one of %s' % ', '.join(sorted(PROFILES)))
    for key in ('type_delay', 'step_delay'):
        try:
            v = float(cfg.settings[key])
            if v < 0 or v > 5:
                cfg.errors.append('settings: %s must be 0 to 5 seconds' % key)
        except ValueError:
            cfg.errors.append('settings: %s must be a number of seconds' % key)
    rot = str(cfg.settings.get('rotation', '')).strip()
    if rot and rot not in ('0', '90', '180', '270'):
        cfg.errors.append('settings: rotation must be 0, 90, 180 or 270')
    custom = str(cfg.settings.get('buttons', '')).strip()
    if custom:
        for part in custom.split(','):
            bname, colon, pin = part.partition(':')
            pin = pin.strip().upper()
            if not colon or not bname.strip() or not (pin.startswith('GP') and pin[2:].isdigit() and int(pin[2:]) <= 29):
                cfg.errors.append('settings: buttons must look like "A:GP15, B:GP14" (got "%s")' % part.strip())
    if cfg.errors:
        return
    hw = hardware(cfg)
    names = [b for b, _ in hw['buttons']]
    for b in cfg.buttons:
        if b.name not in names:
            _err(cfg, b.line, 'this board has no button %s (it has %s)' % (b.name, ', '.join(names)))
        if not b.steps:
            _err(cfg, b.line, 'button %s has no steps' % b.name)
        for st in b.steps:
            if st.cmd != 'CHOOSE':
                continue
            if len(st.options) > len(names):
                _err(cfg, st.line, 'CHOOSE has %d choices but this board has only %d buttons'
                     % (len(st.options), len(names)))
            if st.name in cfg.vars:
                _err(cfg, st.line, '{%s} is in [vars] and also picked by CHOOSE: remove one' % st.name)
    if not cfg.buttons:
        cfg.errors.append('no [button ...] sections: the stick would do nothing')
    auto = str(cfg.settings.get('autostart', '')).strip()
    if auto:
        words = auto.replace(',', ' ').split()
        ok = len(words) == 2 and cfg.button(words[0].upper()) is not None
        try:
            secs = float(words[1]) if len(words) == 2 else -1
        except ValueError:
            secs = -1
        if not ok or secs < 1 or secs > MAX_AUTOSTART:
            cfg.errors.append('settings: autostart must be a button with steps and 1 to %d seconds, e.g. "A 30" (got "%s")'
                              % (MAX_AUTOSTART, auto))


def autostart(cfg):
    """(button name, seconds) from the autostart setting, or None when off."""
    auto = str(cfg.settings.get('autostart', '')).strip()
    if not auto or cfg.errors:
        return None
    name, secs = auto.replace(',', ' ').split()
    return name.upper(), float(secs)


def placeholders(cfg):
    """Variables still holding an example value (your-...) - for warnings."""
    return [k for k, v in cfg.vars.items() if 'your-' in v.lower()]


def secrets_typed(cfg):
    """Variables whose name suggests a secret (PASSWORD, PIN...) - for warnings."""
    out = []
    for k in cfg.vars:
        if 'PASS' in k or 'PIN' in k or 'SECRET' in k:
            out.append(k)
    return out


def wrap(text, width):
    """Splits text into lines of at most width characters, at spaces."""
    lines = []
    for para in str(text).split('\n'):
        line = ''
        for word in para.split(' '):
            while len(word) > width:
                if line:
                    lines.append(line)
                    line = ''
                lines.append(word[:width])
                word = word[width:]
            if not line:
                line = word
            elif len(line) + 1 + len(word) <= width:
                line += ' ' + word
            else:
                lines.append(line)
                line = word
        lines.append(line)
    return lines


def run(button, cfg, io):
    """Runs a button's steps. io: press(keys), type(text, delay), sleep(s),
    show(text), wait_button(text), choose([(button, choice)...]) -> button."""
    step_delay = cfg.setting_float('step_delay')
    type_delay = cfg.setting_float('type_delay')
    names = [n for n, _ in hardware(cfg)['buttons']]
    picked = {}                     # CHOOSE results, for this run only

    def fill(st):
        return ''.join(p if isinstance(p, str) else picked[p[1]] for p in st.parts)

    for st in button.steps:
        if st.cmd == 'PRESS':
            io.press(st.keys)
        elif st.cmd == 'REPEAT':
            for _ in range(st.count):
                io.press(st.keys)
                io.sleep(step_delay)
        elif st.cmd == 'TYPE':
            io.type(fill(st), type_delay)
        elif st.cmd == 'TYPELN':
            io.type(fill(st), type_delay)
            io.press(['ENTER'])
        elif st.cmd == 'WAIT':
            io.sleep(st.seconds)
        elif st.cmd == 'WAITBUTTON':
            io.wait_button(fill(st) or 'Press a button to go on')
        elif st.cmd == 'SHOW':
            io.show(fill(st))
        elif st.cmd == 'CHOOSE':
            pairs = list(zip(names, st.options))
            got = io.choose(pairs)
            picked[st.name] = dict(pairs)[got]
        io.sleep(step_delay)


if __name__ == '__main__':
    # On a PC: python enroll_script.py enroll.txt  -> checks it, lists the steps.
    import sys
    path = sys.argv[1] if len(sys.argv) > 1 else 'enroll.txt'
    with open(path) as f:
        c = parse(f.read())
    if c.errors:
        print('NOT OK - %d problem(s):' % len(c.errors))
        for e in c.errors:
            print('  ' + e)
        sys.exit(1)
    hw = hardware(c)
    print('OK - %s, buttons %s' % (hw['name'], ', '.join('%s on %s' % b for b in hw['buttons'])))
    for b in c.buttons:
        print('  %s: %s (%d steps)' % (b.name, b.label, len(b.steps)))
    for k in secrets_typed(c):
        print('  WARNING: {%s} looks like a secret. Set hide_drive = yes and use an enroll-only account.' % k)
    for k in placeholders(c):
        print('  WARNING: {%s} is still the example value (%s). Put in the real one.' % (k, c.vars[k]))
    a = autostart(c)
    if a:
        print('  NOTE: button %s runs by itself %g s after the stick powers up, on ANY computer.' % a)
