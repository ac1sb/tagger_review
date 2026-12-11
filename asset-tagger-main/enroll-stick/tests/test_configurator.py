# configurator.html writes enroll.txt with its own JavaScript. These tests run
# that code under Node and hand what it writes to enroll_script.py - the
# parser the stick itself uses - so the two can't drift apart unnoticed.
# Skipped when Node isn't installed.
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, 'CIRCUITPY'))
import enroll_script as es  # noqa: E402

NODE = shutil.which('node')


def core_js():
    html = open(os.path.join(ROOT, 'configurator.html'), encoding='utf-8').read()
    return re.search(r'<script id="core">(.*?)</script>', html, re.S).group(1)


def node(job):
    """job: {'texts': {name: enroll.txt text}} -> {name: {'out': text, 'check': [...]}}"""
    with tempfile.TemporaryDirectory() as d:
        js = os.path.join(d, 'run.js')
        with open(js, 'w', encoding='utf-8') as f:
            f.write(core_js() + '\n'
                    'var job = ' + json.dumps(job) + ';\nvar out = {};\n'
                    'for (var k in job.texts) { var m = Core.parse(job.texts[k]); '
                    'out[k] = {out: Core.generate(m), check: Core.check(m)}; }\n'
                    'for (var k in Core.TEMPLATES) { var m = Core.parse(Core.TEMPLATES[k]); '
                    'out["template:" + k] = {out: Core.generate(m), check: Core.check(m), src: Core.TEMPLATES[k]}; }\n'
                    'process.stdout.write(JSON.stringify(out));\n')
        r = subprocess.run([NODE, js], capture_output=True, text=True, timeout=60)
        if r.returncode:
            raise AssertionError(r.stderr)
        return json.loads(r.stdout)


def steps(cfg):
    return [(b.name, b.label, [(s.cmd, tuple(s.keys), s.text, s.seconds, s.count, s.parts, s.options) for s in b.steps])
            for b in cfg.buttons]


@unittest.skipUnless(NODE, 'node is not installed')
class Configurator(unittest.TestCase):
    def setUp(self):
        texts = {}
        for n in os.listdir(os.path.join(ROOT, 'examples')):
            texts[n] = open(os.path.join(ROOT, 'examples', n)).read()
        texts['enroll.txt'] = open(os.path.join(ROOT, 'CIRCUITPY', 'enroll.txt')).read()
        self.texts = texts
        self.res = node({'texts': texts})

    def test_round_trip_keeps_every_step(self):
        for name, r in self.res.items():
            src = r.get('src', self.texts.get(name))
            a, b = es.parse(src), es.parse(r['out'])
            self.assertEqual(b.errors, [], name)
            self.assertEqual(steps(a), steps(b), name)
            self.assertEqual(a.vars, b.vars, name)
            self.assertEqual(es.hardware(a), es.hardware(b), name)
            self.assertEqual(a.setting_bool('hide_drive'), b.setting_bool('hide_drive'), name)
            self.assertEqual(es.autostart(a), es.autostart(b), name)

    def test_autostart_round_trip_and_warning(self):
        text = '[settings]\nautostart = A 30\n[button A]\nPRESS ENTER'
        r = node({'texts': {'x': text}})['x']
        self.assertEqual(es.autostart(es.parse(r['out'])), ('A', 30.0))
        self.assertTrue(any(lvl == 'warn' and 'by itself' in t for lvl, t in r['check']), r['check'])

    def test_example_email_warning(self):
        r = self.res['display-pack-guided.txt']['check']
        self.assertTrue(any('example value' in t for lvl, t in r), r)

    def test_templates_match_the_example_files(self):
        for key, fname in (('guided', 'display-pack-guided.txt'), ('powerwash', 'powerwash.txt')):
            a = es.parse(self.res['template:' + key]['src'])
            b = es.parse(open(os.path.join(ROOT, 'examples', fname)).read())
            self.assertEqual(a.errors, [], key)
            self.assertEqual(steps(a), steps(b), key)

    def test_its_check_agrees_on_good_files(self):
        for name, r in self.res.items():
            bad = [t for lvl, t in r['check'] if lvl == 'bad']
            self.assertEqual(bad, [], name)

    def test_its_check_catches_what_the_stick_refuses(self):
        cases = {
            'var': '[button A]\nTYPE {NOPE}',
            'key': '[button A]\nPRESS CTRL BANANA',
            'cmd': '[button A]\nJUMP',
            'repeat': '[button A]\nREPEAT 99 TAB',
            'wait': '[button A]\nWAIT soon',
            'board': '[button X]\nPRESS TAB',
            'pins': '[settings]\nbuttons = A-GP15\n[button A]\nPRESS TAB',
            'empty': '',
            'char': '[button A]\nTYPE café',
            'choose-too-many': '[button A]\nCHOOSE W = a | b',
            'choose-no-choices': '[button A]\nCHOOSE W',
            'choose-empty': '[settings]\nhardware = pimoroni_display_pack_2\n[button A]\nCHOOSE W = a | | b',
            'choose-and-var': '[settings]\nhardware = pimoroni_display_pack_2\n[vars]\nW = x\n[button A]\nCHOOSE W = a | b',
            'choose-too-late': '[settings]\nhardware = pimoroni_display_pack_2\n[button A]\nTYPE {W}\nCHOOSE W = a | b',
            'choose-other-button': '[settings]\nhardware = pimoroni_display_pack_2\n[button A]\nCHOOSE W = a | b\n[button B]\nTYPE {W}',
        }
        res = node({'texts': cases})
        for k, text in cases.items():
            self.assertTrue(es.parse(text).errors, 'stick accepts ' + k)
            self.assertTrue([t for lvl, t in res[k]['check'] if lvl == 'bad'], 'configurator accepts ' + k)

    def test_password_warning(self):
        # hide_drive is on in the example: only the "lock it away" note.
        res = self.res['full-enrollment.txt']['check']
        self.assertTrue(any('Lock it away' in t for lvl, t in res), res)
        res = node({'texts': {'x': '[vars]\nPASSWORD = x\n[button A]\nTYPE {PASSWORD}'}})['x']['check']
        self.assertTrue(any('looks like a secret' in t for lvl, t in res), res)


if __name__ == '__main__':
    unittest.main()
