# Tests for enroll_script.py, on a PC:  python -m unittest discover enroll-stick/tests
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
STICK = os.path.join(os.path.dirname(HERE), 'CIRCUITPY')
sys.path.insert(0, STICK)
import enroll_script as es  # noqa: E402


class FakeIo:
    def __init__(self):
        self.log = []

    def press(self, keys):
        self.log.append(('press', tuple(keys)))

    def type(self, text, delay):
        self.log.append(('type', text))

    def sleep(self, s):
        pass

    def show(self, text):
        self.log.append(('show', text))

    def wait_button(self, text):
        self.log.append(('wait', text))

    pick = 'A'

    def choose(self, pairs):
        self.log.append(('choose', tuple(pairs)))
        return self.pick


def run(text, name='A', pick='A'):
    cfg = es.parse(text)
    assert not cfg.errors, cfg.errors
    io = FakeIo()
    io.pick = pick
    es.run(cfg.button(name), cfg, io)
    return io.log


PACK2 = '[settings]\nhardware = pimoroni_display_pack_2\n'
NETS = 'CHOOSE WIFI = SVSU-Guest | FES-GUEST | AHS-GUEST\n'


class Autostart(unittest.TestCase):
    def test_off_by_default(self):
        self.assertIsNone(es.autostart(es.parse('[button A]\nPRESS TAB')))

    def test_reads_button_and_seconds(self):
        for s in ('A 30', 'a, 30', ' A  2.5 '):
            cfg = es.parse('[settings]\nautostart = %s\n[button A]\nPRESS TAB' % s)
            self.assertEqual(cfg.errors, [], s)
            self.assertEqual(es.autostart(cfg)[0], 'A')

    def test_bad_values(self):
        for s in ('A', 'B 30', 'A soon', 'A 0', 'A 301', 'A 30 40'):
            e = es.parse('[settings]\nautostart = %s\n[button A]\nPRESS TAB' % s).errors
            self.assertTrue(any('autostart' in x for x in e), (s, e))

    def test_example_values_are_flagged(self):
        cfg = es.parse('[vars]\nEMAIL = your-enroll-account@svsu.org\nWIFI = SVSU-Guest\n[button A]\nTYPE {EMAIL}')
        self.assertEqual(es.placeholders(cfg), ['EMAIL'])


class Choose(unittest.TestCase):
    def test_pick_fills_the_later_steps(self):
        text = PACK2 + '[button B: Wi-Fi]\n' + NETS + 'SHOW Joining {WIFI}\nTYPELN {wifi}\nWAITBUTTON On {WIFI}?'
        log = run(text, 'B', pick='B')
        self.assertEqual(log[0], ('choose', (('A', 'SVSU-Guest'), ('B', 'FES-GUEST'), ('X', 'AHS-GUEST'))))
        self.assertEqual(log[1:], [('show', 'Joining FES-GUEST'), ('type', 'FES-GUEST'), ('press', ('ENTER',)),
                                   ('wait', 'On FES-GUEST?')])
        self.assertEqual(run(text, 'B', pick='X')[2], ('type', 'AHS-GUEST'))

    def test_vars_allowed_in_choices_and_text(self):
        text = PACK2 + '[vars]\nHOME = SVSU\n[button A]\nCHOOSE NET = {HOME}-Guest | Other\nTYPE {NET} via {HOME}'
        self.assertEqual(run(text)[1], ('type', 'SVSU-Guest via SVSU'))

    def test_a_var_value_with_braces_is_typed_as_is(self):
        text = PACK2 + '[vars]\nODD = {WIFI}\n[button A]\n' + NETS + 'TYPE {ODD} {WIFI}'
        self.assertEqual(run(text)[1], ('type', '{WIFI} SVSU-Guest'))

    def test_each_run_asks_again(self):
        cfg = es.parse(PACK2 + '[button A]\n' + NETS + 'TYPE {WIFI}')
        io = FakeIo()
        for p in ('A', 'X'):
            io.pick = p
            es.run(cfg.button('A'), cfg, io)
        self.assertEqual([x[1] for x in io.log if x[0] == 'type'], ['SVSU-Guest', 'AHS-GUEST'])

    def test_shipped_display_pack_setup_offers_the_three_networks(self):
        with open(os.path.join(os.path.dirname(HERE), 'examples', 'display-pack-guided.txt')) as f:
            cfg = es.parse(f.read())
        st = [s for s in cfg.button('B').steps if s.cmd == 'CHOOSE'][0]
        self.assertEqual(st.options, ['SVSU-Guest', 'FES-GUEST', 'AHS-GUEST'])

    def test_errors(self):
        cases = {
            'only 1 buttons': '[button A]\nCHOOSE W = a | b',
            'needs a name and choices': PACK2 + '[button A]\nCHOOSE W',
            'needs a name and choices ': PACK2 + '[button A]\nCHOOSE = a | b',
            'empty choice': PACK2 + '[button A]\nCHOOSE W = a | | b',
            'in [vars] and also picked': PACK2 + '[vars]\nW = x\n[button A]\nCHOOSE W = a | b',
            'no variable {W}': PACK2 + '[button A]\nTYPE {W}\nCHOOSE W = a | b',
            'no variable {W} ': PACK2 + '[button A]\nCHOOSE W = a | b\n[button B]\nTYPE {W}',
            'plain keyboard': PACK2 + '[button A]\nCHOOSE W = café | b',
        }
        for want, text in cases.items():
            e = es.parse(text).errors
            self.assertTrue(any(want.strip() in x for x in e), (want, e))


class ShippedConfig(unittest.TestCase):
    def test_default_enroll_txt_is_valid(self):
        with open(os.path.join(STICK, 'enroll.txt')) as f:
            cfg = es.parse(f.read())
        self.assertEqual(cfg.errors, [])
        self.assertEqual(es.hardware(cfg)['buttons'], [('A', 'GP15')])
        log = []
        io = FakeIo()
        es.run(cfg.button('A'), cfg, io)
        log = io.log
        self.assertEqual(log[0], ('press', ('CONTROL', 'ALT', 'E')))

    def test_examples_are_valid(self):
        d = os.path.join(os.path.dirname(HERE), 'examples')
        for n in sorted(os.listdir(d)):
            with open(os.path.join(d, n)) as f:
                cfg = es.parse(f.read())
            self.assertEqual(cfg.errors, [], n)


class Steps(unittest.TestCase):
    def test_press_chord_and_plus(self):
        log = run('[button A]\nPRESS ctrl+alt+e\nPRESS ENTER')
        self.assertEqual(log, [('press', ('CONTROL', 'ALT', 'E')), ('press', ('ENTER',))])

    def test_repeat(self):
        log = run('[button A]\nREPEAT 3 TAB')
        self.assertEqual(log, [('press', ('TAB',))] * 3)

    def test_type_vars_and_typeln(self):
        log = run('[vars]\nwifi = Open Net\n[button A]\nTYPELN {WIFI}!')
        self.assertEqual(log, [('type', 'Open Net!'), ('press', ('ENTER',))])

    def test_wait_show_waitbutton(self):
        log = run('[vars]\nW = X\n[button A]\nWAIT 0.5\nSHOW hi {w}\nWAITBUTTON go')
        self.assertEqual(log, [('show', 'hi X'), ('wait', 'go')])

    def test_comments_blank_lines_crlf(self):
        log = run('# note\r\n\r\n[button A: Go]\r\n  # inner\r\nPRESS TAB\r\n')
        self.assertEqual(log, [('press', ('TAB',))])

    def test_label(self):
        cfg = es.parse('[button A: Enroll it]\nPRESS TAB')
        self.assertEqual(cfg.button('A').label, 'Enroll it')


class Errors(unittest.TestCase):
    def errs(self, text):
        return es.parse(text).errors

    def test_unknown_var_is_an_error_not_typed(self):
        e = self.errs('[button A]\nTYPE {NOPE}')
        self.assertTrue(any('{NOPE}' in x for x in e), e)

    def test_unknown_key_and_command(self):
        e = self.errs('[button A]\nPRESS CTRL BANANA\nJUMP 3')
        self.assertTrue(any('BANANA' in x for x in e) and any('JUMP' in x for x in e), e)

    def test_line_numbers(self):
        e = self.errs('[button A]\nPRESS TAB\nWAIT soon')
        self.assertTrue(e and e[0].startswith('line 3:'), e)

    def test_button_not_on_board(self):
        e = self.errs('[button X]\nPRESS TAB')
        self.assertTrue(any('no button X' in x for x in e), e)

    def test_display_pack_has_four(self):
        cfg = es.parse('[settings]\nhardware = pimoroni_display_pack\n[button X]\nPRESS TAB\n[button Y]\nPRESS TAB')
        self.assertEqual(cfg.errors, [])
        self.assertEqual([b for b, _ in es.hardware(cfg)['buttons']], ['A', 'B', 'X', 'Y'])

    def test_display_pack_2(self):
        cfg = es.parse('[settings]\nhardware = pimoroni_display_pack_2\n[button Y]\nPRESS ESC')
        self.assertEqual(cfg.errors, [])
        hw = es.hardware(cfg)
        self.assertEqual(hw['buttons'], [('A', 'GP12'), ('B', 'GP13'), ('X', 'GP14'), ('Y', 'GP15')])
        self.assertEqual((hw['display']['width'], hw['display']['height']), (320, 240))
        self.assertEqual(hw['led'], ('GP6', 'GP7', 'GP8'))

    def test_custom_buttons(self):
        cfg = es.parse('[settings]\nbuttons = A:GP15, B:gp14\n[button B]\nPRESS TAB')
        self.assertEqual(cfg.errors, [])
        self.assertEqual(es.hardware(cfg)['buttons'], [('A', 'GP15'), ('B', 'GP14')])
        self.assertTrue(self.errs('[settings]\nbuttons = A-GP15\n[button A]\nPRESS TAB'))
        self.assertTrue(self.errs('[settings]\nbuttons = A:GP40\n[button A]\nPRESS TAB'))

    def test_bad_settings(self):
        self.assertTrue(self.errs('[settings]\nhardware = toaster\n[button A]\nPRESS TAB'))
        self.assertTrue(self.errs('[settings]\nstep_delay = slow\n[button A]\nPRESS TAB'))
        self.assertTrue(self.errs('[settings]\ncolour = red\n[button A]\nPRESS TAB'))
        self.assertTrue(self.errs('[settings]\nrotation = 45\n[button A]\nPRESS TAB'))

    def test_empty_and_duplicate_buttons(self):
        self.assertTrue(self.errs(''))
        self.assertTrue(self.errs('[button A]'))
        e = self.errs('[button A]\nPRESS TAB\n[button A]\nPRESS TAB')
        self.assertTrue(any('already' in x for x in e), e)

    def test_non_keyboard_characters(self):
        e = self.errs('[button A]\nTYPE café')
        self.assertTrue(any('plain keyboard' in x for x in e), e)

    def test_line_outside_section(self):
        self.assertTrue(self.errs('PRESS TAB\n[button A]\nPRESS TAB'))

    def test_limits(self):
        self.assertTrue(self.errs('[button A]\nREPEAT 99 TAB'))
        self.assertTrue(self.errs('[button A]\nWAIT 9999'))
        self.assertTrue(self.errs('[button A]\nREPEAT TAB'))


class Helpers(unittest.TestCase):
    def test_wrap(self):
        self.assertEqual(es.wrap('Enrollment screen: sign in now', 12), ['Enrollment', 'screen: sign', 'in now'])
        self.assertEqual(es.wrap('abcdefghijklmno', 5), ['abcde', 'fghij', 'klmno'])

    def test_secret_warning(self):
        cfg = es.parse('[vars]\nPASSWORD = x\nEMAIL = y\n[button A]\nTYPE {EMAIL}')
        self.assertEqual(es.secrets_typed(cfg), ['PASSWORD'])

    def test_rotation_override(self):
        cfg = es.parse('[settings]\nhardware = pimoroni_display_pack\nrotation = 90\n[button A]\nPRESS TAB')
        self.assertEqual(es.hardware(cfg)['display']['rotation'], 90)


if __name__ == '__main__':
    unittest.main()
