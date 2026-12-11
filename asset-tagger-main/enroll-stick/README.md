# Enrollment stick

A Raspberry Pi Pico that acts as a USB keyboard for enrolling Chromebooks.
Plug it into a Chromebook on the welcome screen and press its button. It
types **Ctrl+Alt+E**, which opens enterprise enrollment. Then a person signs in
with the enrollment account as usual.

It types nothing until a button is pressed. What each button does is set in
one text file, `enroll.txt`, so the same stick can:

- press Ctrl+Alt+E and type the enrollment account's address (the default);
- join the building's open Wi-Fi network, picked from a list on the screen;
- run the whole thing from the welcome screen on one button, stopping for a
  press at each screen so nothing is typed too early;
- reset (Powerwash) used Chromebooks;
- type the password too (see [Security](#security) and
  [2-step verification](#2-step-verification)).

The stick never types the password or the 2-step code unless you set it up to
type the password; you do those on the Chromebook.

`configurator.html` is an editor page for `enroll.txt`. Open it in Chrome or
Edge; it needs no internet.

**Status:** the parser and firmware are covered by tests on a PC (see
[Tests](#tests)), but this hasn't been tried on real hardware or a Chromebook
yet. Before using it on a cart of devices, try every button on one Chromebook.
The Display Pack pins come from Pimoroni's own code for both packs, and the
screen settings from Adafruit's examples for each pack, but neither has been
checked on a board here yet.

## Parts

Either set will work. The same firmware runs on both.

| | Plain Pico (cheapest) | Pico + screen |
|---|---|---|
| Board | Raspberry Pi Pico, Pico W, or Pico 2 | **Pico H** (headers already soldered) |
| Button | One 6 or 12 mm tactile push button and 2 jumper wires per button | Built in: A, B, X, Y |
| Screen | None; the onboard LED shows the state | Pimoroni **Pico Display Pack 2.0** (2.0", 320x240) or the original **Pico Display Pack** (1.14", 240x135). Both plug onto the back of the Pico H. |
| Case | Any small Pico case with a hole for the button | Optional: one that leaves the screen and buttons open, or 3D-print one |

**Which Pico:** the Raspberry Pi Foundation's own boards are named Pico, Pico H,
Pico W, Pico WH, Pico 2, Pico 2 W. **H** means the headers are already soldered
on (needed for the Display Pack unless you solder them yourself), and **W** means it
has Wi-Fi, which this project doesn't use. Any of them works with the matching
CircuitPython download. "Pico Plus 2" is a different board made by Pimoroni,
not a Raspberry Pi model: it should work (pin names match), but it hasn't been
tried here, needs its own CircuitPython download, and usually comes without
headers.

You also need:

- a micro-USB **data** cable (some cables only charge; with one of those, nothing shows up on the PC);
- a USB-C adapter or a USB-C to micro-USB cable if the Chromebooks only have USB-C.

## Wiring (plain Pico only)

Wire each button from its pin to any GND pin. No resistor is needed; the
firmware turns on the Pico's internal pull-up.

| Button | Pico pin | Physical pin |
|---|---|---|
| A (Enroll) | GP15 | 20 |
| GND | GND | 18 (or 23, 28, 38) |

To add more buttons, wire them to other free GP pins and list them in
`enroll.txt`, for example `buttons = A:GP15, B:GP14`.

The Display Packs need no wiring: plug the pack onto the back of the Pico H,
with the USB end matching the outline printed on the pack. Then set
`hardware` in `enroll.txt` to `pimoroni_display_pack_2` (2.0") or
`pimoroni_display_pack` (1.14").

## Installing

### 1. CircuitPython

1. Download the CircuitPython `.uf2` for your board from circuitpython.org
   (search "Raspberry Pi Pico", "Pico W" or "Pico 2"). Use the latest stable
   version.
2. Hold the **BOOTSEL** button on the Pico while plugging it into a PC. A drive
   called **RPI-RP2** appears.
3. Copy the `.uf2` onto it. The Pico restarts and a drive called
   **CIRCUITPY** appears.

### 2. Libraries

Download the **Adafruit CircuitPython Library Bundle** whose version number
matches your CircuitPython (for example 9.x). Unzip it, then copy from its
`lib\` folder into `CIRCUITPY\lib\`:

| Copy | When |
|---|---|
| `adafruit_hid\` (the folder) | always |
| `adafruit_st7789.mpy` | Display Pack only |
| `adafruit_display_text\` (the folder) | Display Pack only |

### 3. The stick's files

Copy everything in this folder's `CIRCUITPY\` folder onto the CIRCUITPY drive,
next to `lib\`:

```
CIRCUITPY\
  boot.py            hides the drive if hide_drive = yes
  code.py            the firmware
  enroll_script.py   reads enroll.txt
  enroll.txt         your setup
  lib\               the libraries from step 2
```

Replace `code.py` if CircuitPython already put one there.

### 4. Set it up

Edit `enroll.txt` on the CIRCUITPY drive, either in Notepad or by using
`configurator.html` (Save, then choose the CIRCUITPY drive). Put the enroll-only
account's address in `EMAIL =` (the editor and the PC check warn while it
still says `your-enroll-account@svsu.org`). The default file joins `SVSU-Guest` in its
(switched-off) Wi-Fi step; change `WIFI =` for another building. The Display
Pack setup asks which network instead (see
[Joining the open Wi-Fi](#joining-the-open-wi-fi)). When the file is saved, the
stick restarts with the new setup.

Pick a ready-made setup from `examples\` (or **Start from** in the editor):

| File | What it does |
|---|---|
| `examples\ctrl-alt-e-only.txt` | Plain Pico, one button: Ctrl+Alt+E and nothing else. |
| `examples\display-pack-guided.txt` | **For the Display Pack 2.0** (one line to change for the 1.14"). A: the whole run (see [Using it](#using-it)). B: join Wi-Fi. X: Ctrl+Alt+E and the account. Y: Enter. |
| `examples\powerwash.txt` | Display Pack. Resets used Chromebooks: see [Resetting used Chromebooks](#resetting-used-chromebooks-powerwash). |
| `examples\full-enrollment.txt` | Types the enrollment account and password, waiting for a press between screens. Read [Security](#security) first. |

Copy one onto the stick as `enroll.txt`.

### 5. Check it

The light (or the screen) shows what the stick is doing:

| Light | Meaning |
|---|---|
| Blue | Ready: waiting for a button |
| Yellow | Typing |
| Cyan, blinking | Waiting: press any button to go on (`WAITBUTTON`), or pick from the list on the screen (`CHOOSE`) |
| Green | Done. Press again for the next Chromebook. |
| Red | `enroll.txt` has a problem. Nothing will be typed. |

A plain Pico has one green LED, so it shows less:

| LED | Meaning |
|---|---|
| Steady on | Ready, typing or done |
| Slow blink | Waiting: press the button to go on |
| Fast flashing | `enroll.txt` has a problem. Nothing will be typed. |

To see what the problem is, open the file in the editor, or run
`python enroll_script.py enroll.txt` (see [Tests](#tests)).

## Using it

With the Display Pack setup (`examples\display-pack-guided.txt`):

1. Power on the Chromebook and wait for the welcome screen. Don't sign in.
2. Plug in the stick and press **A (Start)**. It presses Get started.
3. When the network screen shows, the stick lists the guest networks: press
   the button for your building. It joins that network.
4. When the Chromebook is online and past any update or terms screen, press any
   button: it opens enrollment (Ctrl+Alt+E).
5. When the enrollment sign-in shows, press any button: it types the account's
   address and Enter.
6. You type the password and do the 2-step check on the Chromebook. If an
   **Asset ID** box appears, scan the asset label (see
   [Asset ID at enrollment](#asset-id-at-enrollment)).
7. When "Enterprise enrollment complete" appears, unplug and move on.

If the stick types too early (a step landed before its screen), unplug it, do
that screen by hand, and use B (Wi-Fi), X (enroll) or Y (Enter) for the rest.
Unplugging always stops it.

With the plain-Pico default: press the button on the welcome screen for
Ctrl+Alt+E; the LED blinks; press again when the sign-in box shows, and it
types the account.

Ctrl+Alt+E only works before anyone has signed in to the Chromebook. If it was
already used, Powerwash it first (see below).

### Starting without a press

`autostart = A 30` runs button A by itself 30 seconds after the stick gets
power, so you can plug it in, power on the Chromebook and walk to the next one.
The screen counts down, and any button during the countdown cancels it (the
press doesn't run anything). It happens once per power-up.

It's off in the examples because it also fires on any other computer the stick
is plugged into, including yours while you edit `enroll.txt` (with the Display
Pack setup, it would press Enter there). Hold a button while plugging into your
own PC, or turn it on only on the stick you use at the cart. Only use it on a
button whose first step is harmless if it lands early: in the Display Pack
setup, A's first step is Enter on the welcome screen, and the next step waits
for you.

## Asset ID at enrollment

Google Admin can ask for an **asset ID and location** at the end of each
enrollment: turn on **Asset identifier during enrollment** for the
enrollment account's organizational unit (Devices > Chrome > Settings > Users &
browsers). When the box appears, scan the asset label with a USB barcode
scanner plugged into the Chromebook (a scanner types like a keyboard), or type
it. The asset ID then goes straight into the device's Google Admin record.

The Asset Tagging Station's planned Google link would then check that ID
against its own records instead of writing it.

## 2-step verification

The enrollment sign-in is an ordinary Google sign-in, so if the account has
2-step verification, the Chromebook asks for it on every enrollment. The stick
can't do that part, and shouldn't: a code generator or a stored code on the
stick would be the same as no second step at all. The choices are your Google
admin's:

- **Keep 2-step, use a security key.** Register a USB security key on the
  enroll-only account and tap it at each Chromebook. That's faster than a phone
  prompt. Try it on one Chromebook first.
- **Keep 2-step, use phone prompts.** Works, but means a tap on a phone for
  every device.
- **An exception for the enroll-only account only.** Admins can leave one
  account out of 2-step enforcement (for example in its own organizational
  unit or group), with a long password, no other services or rights, and
  sign-ins watched in the audit log. This is the common school setup for a
  device-enrollment account, but it's a security trade-off for the admin to
  decide, not something to work around.

Backup codes aren't a fix: there are 10 at a time and each works once.

## enroll.txt reference

Plain text, in three kinds of sections. Lines starting with `#` are notes.

```
[settings]
hardware = pico
buttons = A:GP15

[vars]
WIFI = SVSU-Guest

[button A: Enroll]
PRESS CTRL ALT E
SHOW Sign in with the enrollment account
```

### [settings]

| Setting | Default | What it does |
|---|---|---|
| `hardware` | `pico` | `pico` (your own buttons, onboard LED), `pimoroni_display_pack_2` (Display Pack 2.0) or `pimoroni_display_pack` (Display Pack 1.14") |
| `buttons` | `A:GP15` | Pico only: name and pin of each button, comma between. The Display Packs' A, B, X, Y are built in. |
| `hide_drive` | `no` | `yes` hides the CIRCUITPY drive unless the first button (A) is held while plugging in. See [Security](#security). |
| `type_delay` | `0.02` | Seconds between typed characters. Raise it (to 0.05) if characters go missing. |
| `step_delay` | `0.3` | Seconds after every step, so the Chromebook keeps up |
| `rotation` | | Display Pack only: turn the screen (0, 90, 180, 270) |
| `autostart` | | e.g. `A 30`: run button A by itself 30 seconds after power-up. See [Starting without a press](#starting-without-a-press). |

### [vars]

`NAME = value` lines. Use them in steps as `{NAME}`. A name the file doesn't
define (here or by an earlier `CHOOSE` in the same button) is an error, so a
typo is never typed into a Chromebook.

### [button X: Label]

One section per button; the label shows on the screen. Steps run top to bottom:

| Step | Example | What it does |
|---|---|---|
| `PRESS keys` | `PRESS CTRL ALT E` | Holds the keys together, then lets go |
| `REPEAT n key` | `REPEAT 4 TAB` | Presses a key n times (1 to 50) |
| `TYPE text` | `TYPE {WIFI}` | Types the text |
| `TYPELN text` | `TYPELN {EMAIL}` | Types the text, then Enter |
| `WAIT seconds` | `WAIT 1.5` | Waits (0 to 600) |
| `WAITBUTTON message` | `WAITBUTTON Password screen showing?` | Shows the message and waits for any button |
| `SHOW message` | `SHOW Joining {WIFI}` | Shows the message on the screen |
| `CHOOSE NAME = a \| b \| c` | `CHOOSE WIFI = SVSU-Guest \| FES-GUEST \| AHS-GUEST` | Lists the choices on the screen against the board's buttons in order (A, B, X, Y) and waits for one. The later steps of **this button** can use the pick as `{NAME}`. Asks again on every press. No more choices than the board has buttons. |

**Key names:** `CTRL`, `ALT`, `SHIFT`, `SEARCH` (the launcher key; also `GUI`),
`ENTER`, `TAB`, `ESC`, `SPACE`, `BACKSPACE`, `DELETE`, `UP`, `DOWN`, `LEFT`,
`RIGHT`, `HOME`, `END`, `PAGEUP`, `PAGEDOWN`, `A` to `Z`, `0` to `9`, `F1` to
`F12`. `PRESS CTRL+ALT+E` also works.

Only plain keyboard characters (US layout) can be typed: no accents, emoji, or
tabs inside `TYPE`.

## Joining the open Wi-Fi

The Chromebook's network screen has no keyboard shortcut, so the stick has to
Tab to "Add other Wi-Fi network". How many Tabs that takes can differ between
ChromeOS versions, so count it once:

1. On one Chromebook at the network screen, press Tab by hand and count the
   presses until the **Add other Wi-Fi** entry (or **Join other**) is highlighted.
2. Put that count in the `REPEAT ... TAB` line of the Wi-Fi step.
3. Uncomment the Wi-Fi lines in `enroll.txt` (remove the `#` in front), or use
   the Display Pack example, whose button B does it.
4. Try it on that Chromebook. If it lands in the wrong place, press Esc and
   adjust the count.

**Which network:** the buildings have different open networks:
`SVSU-Guest`, `FES-GUEST` and `AHS-GUEST`. On the Display Pack setup, button B
lists them on the screen (A: SVSU-Guest, B: FES-GUEST, X: AHS-GUEST); press the
one for the building you're in, and it types that name. The plain-Pico file has
one button, so it has a fixed `WIFI =` to change per building. Network names are
case-sensitive: type them exactly as they appear on a Chromebook's list.

The stick can't find the network by itself: it's only a keyboard, it can't see
the Chromebook's screen, and the Pico H has no Wi-Fi to look around with.

**Guest networks with a sign-in page:** if a network shows a "click to accept"
page before it lets devices online, enrollment usually fails on it, because the
setup screens can't show that page. Try one Chromebook first; if it gets stuck,
enroll on a network without that page.

If the Chromebooks join the network on their own (it's saved in the device
policy, or it's the only open network), skip this step.

## Resetting used Chromebooks (Powerwash)

`examples\powerwash.txt` resets Chromebooks that were used before, so they can
be enrolled. **It erases the Chromebook**, so every step waits for a press
and says what it's about to do; unplug to stop. Not tried yet: test it on one
device first.

1. On the sign-in screen, press **A**, then a button at each prompt: it presses
   Ctrl+Alt+Shift+R, then Restart.
2. The Chromebook restarts (the stick may restart with it). When the Powerwash
   screen shows, press **B**, then a button at each prompt: Powerwash, then
   Confirm.

A Chromebook still enrolled in your Google Admin re-enrolls itself after a
Powerwash once it's online, so it doesn't need Ctrl+Alt+E again. Some managed
Chromebooks block the shortcut: wipe those from Google Admin instead.

## Security

Ctrl+Alt+E on its own is harmless: it opens a screen that still needs a
sign-in. If `enroll.txt` holds an account and password, treat the stick like
that password:

- **Use an account that can only enroll devices.** In the Google Admin
  console, give it a custom role with only "Enroll" device rights, and nothing
  else (no mail, no Drive, no admin rights).
- **Set `hide_drive = yes`.** Plugged into any computer, the stick then shows
  no drive and no serial console, so `enroll.txt` can't be opened by double-
  clicking. To edit it, hold **A** while plugging it in and let go once the
  drive appears. `boot.py` only checks this at power-on: unplug and plug back
  in after changing the setting. The drive stays hidden even if `enroll.txt`
  has a mistake elsewhere; hold **A** to get it back and fix it.
- **Lock it away** when it's not in use, and change the password if it goes
  missing. Someone with the stick and the right tools can still read its
  memory; hiding the drive only stops casual reading.
- **Never commit a real password.** The examples use `change-me`.

The editor warns when a variable looks like a password and the drive isn't
hidden.

## Tests

From this folder, with Python 3 (and Node, for the editor's checks):

```
python -W ignore -m unittest discover -s tests
```

- `test_enroll_script.py`: parsing, every command and error message.
- `test_firmware.py`: runs `code.py` and `boot.py` on the PC with stand-in
  CircuitPython modules: what gets typed for each button, the red light on a
  bad file, the hidden drive.
- `test_configurator.py`: runs the editor's own code under Node and checks that
  what it saves reads back the same in `enroll_script.py`. Skipped if Node isn't
  installed.

To check one file before copying it to the stick:

```
python CIRCUITPY\enroll_script.py examples\full-enrollment.txt
```

It prints `OK` and the buttons, or each problem with its line number.

## Files

```
enroll-stick\
  CIRCUITPY\        copy onto the stick (plus lib\ from the Adafruit bundle)
    boot.py, code.py, enroll_script.py, enroll.txt
  examples\         ready-made enroll.txt files
  configurator.html the editor
  tests\            PC tests
```
