# Asset Tagging Station

Scan the serial barcode on a device box, get a printed label carrying the asset
ID and the serial, and have the pairing recorded — one scan per device, no
spreadsheet locking, nothing to go hunting for afterwards.

Built for a **Brother PT-E550W** driven through Brother's **b-PAC SDK**.

---

## Setup (once)

### 1. Install the b-PAC SDK

Download it from Brother's developer site (search "Brother b-PAC SDK"). It is
free. It registers a COM component that lets scripts drive P-touch templates.

Install **both** the 32-bit and 64-bit versions if offered. If only one
registers, the launchers below cover either case.

### 2. Design the label in P-touch Editor

Make a template sized for your tape (24mm TZe-S251 recommended — the "S" is the
strong adhesive version, which holds far better on textured device plastic).

Place three objects:

| Object | Purpose |
| --- | --- |
| Barcode | Code 128, holds the asset ID |
| Text | The asset ID, human readable |
| Text | The serial, smaller |

P-touch drops an empty text object, so each text box **needs placeholder text**
to survive in the saved template. That's fine — the placeholder is overwritten
at print time. Two things to get right about it:

- **Make it obviously fake.** Use `XXXXX` or `SAMPLE`, not `SVSU-000000`. If a
  value ever fails to substitute, you want the label to look wrong at a glance
  rather than like a real asset ID someone might stick on a device.
- **Make it as wide as your longest real value.** The text box is sized around
  its contents, so a short placeholder can leave the box too small — the real
  value then wraps or auto-shrinks, and font size varies label to label.

#### How the fields get linked

This is the part that isn't obvious, so it's worth being precise about.

There is **no data-source binding** here — you are not connecting the template
to a spreadsheet the way P-touch Editor's own mail-merge does. Instead, every
object on a label can carry an **Object Name**, and at print time the station:

1. opens your `.lbx`
2. looks up each object *by that name*
3. replaces its text with the real asset ID or serial
4. prints one copy

A barcode object works the same way — you set its **text**, and it re-renders
its own bars from whatever you give it. You never draw the barcode yourself.

So the only thing you have to do in P-touch Editor is **name the objects**:
select an object, open its properties, and set the *Object Name* field. Then
tell the station which name means what — which is what the button below does.

Save the template in `templates\Brother\` — for example
`templates\Brother\label-template.lbx`.

### Where design files live

```
asset-tagger\
  templates\
    Brother\   .lbx files from P-touch Editor
    DYMO\      .dymo / .label files from DYMO Connect
```

One folder per maker, so seven labels never end up loose beside the script.
Avery has no folder: an Avery label has no design file — its layout is kept in
`config.json` — so an empty folder would only send someone looking for files
that do not exist.

- **Edit design...** opens its file picker in the folder for the maker
  you chose, so a DYMO file is never picked from among the Brother ones.
- The folders are created on first use, so a fresh copy of the station needs
  no setup.
- A design can still live anywhere — a shared drive, say. The station only
  remembers the path you picked; the folders are where things go by default,
  not a rule.
- **Older configs keep working.** A `config.json` written before these folders
  existed names its design by a bare file name such as `label-template.lbx`. If
  that file is no longer beside the script but one of the same name is in the
  maker's folder, the station uses it rather than reporting it missing, and the
  corrected path is written back the next time the config is saved. A path that
  points anywhere else is left exactly as it is: if it is missing, that is
  what you are told.

### Ready-made: the SVSU 24 mm label

`templates\Brother\SVSU-24mm.lbx` is a finished design for 24 mm TZe tape on
the PT-E550W, 4.000 in long:

```
+--------------------------------------------------------------------+
| PROPERTY OF SVSU              ||||||||||||||||||||||                 |
| 33917                         ||||||||||||||||||||||  asset barcode  |
| ||||||||||||||||||||||||||||||||||||||||||||||  serial barcode       |
| S/N  5CG1234ABC                                                      |
+--------------------------------------------------------------------+
```

- Objects the station fills: `AssetID`, `AssetIDBarcode`, `Serial`,
  `SerialBarcode`. Fixed text: `Header` ("PROPERTY OF SVSU") and `Caption`
  ("S/N"). The caption is deliberately not called `SerialCaption` — see the
  mapping note below.
- Code 128, 2-dot (0.8 pt) narrow bars, with quiet zones left clear in the
  layout. The two barcodes are 1.8 mm apart so a scanner aimed at one does not
  clip the other.
- Text is set to shrink rather than wrap: a 22-character Acer Chromebook serial
  and a 10-character asset ID such as `SVSU-00098` both fit on one line.
- Everything sits inside the PT-E550W's printable area (11.2 pt blank at each
  end of the tape, 18 mm of the 24 mm height).
- It opens and edits normally in P-touch Editor.

To use it: **Labels...** → select or create a label → **Edit design...** →
Brother template file → pick `SVSU-24mm.lbx`. The mapping is guessed correctly
with no changes.

### 2b. Point the station at it

Click **Labels...**, select the label, click **Edit design...** and pick your
`.lbx`.

The station reads the object names out of the file and shows you a dropdown per
role — Asset ID text, Asset ID barcode, Serial text, Serial barcode — with its
best guess already selected. Confirm or change them and click **Use this
template**. It writes `TemplatePath` and the four object names into
`config.json` for you, so there is nothing to hand-edit.

The guess prefers an **exact** name. An object called `Serial` wins over one
called `SerialCaption` wherever each sits in the file; only when no name
matches exactly does it fall back to the first name that contains the word.
Without that, a fixed "S/N" caption named `SerialCaption` could be offered as
the serial field — the serial would print over the caption while the real
serial box kept its placeholder.

Things it tells you:

- **"4 named objects found"** — it could read the template; the dropdowns are
  populated with the real names
- **"No named objects could be read"** — your objects have no names set. Go back
  to P-touch Editor, name them, re-save, and pick the file again
- **"Not in this template: X"** — you typed or kept a name the template doesn't
  contain; printing would fail with that mapping

Leave a row blank if your label has no such object. At least one Asset ID row
must be filled in, or the label would print with no asset ID on it.

The current template is shown at the bottom right of the window, and turns red
if the file is missing.

### 3. Set the serial pattern

Open `config.json` and set `SerialPattern` to match your actual serials. This is
the single most valuable setting in the file: it is what stops you from
assigning an asset ID to a UPC or a part number when you clip the wrong barcode
on a crowded carton.

Examples:

| Serial looks like | Pattern |
| --- | --- |
| `5CG1234ABC` (10 alphanumeric) | `^[A-Z0-9]{10}$` |
| Dell service tag (7 chars) | `^[A-Z0-9]{7}$` |
| Anything 8–15, letters/digits/dashes | `^[A-Za-z0-9\-]{8,15}$` |

Tighter is better. A pattern that rejects a real serial costs you one re-scan; a
pattern that accepts a UPC costs you a corrupted asset record.

#### Per delivery: Serial must contain

`SerialPattern` is site-wide. For one delivery you can be much stricter without
editing anything: type the characters every serial in it shares (`CND` for a
run of HP laptops) into **Serial must contain**, right of the Find box, and
press Enter. Several can be listed, comma-separated (`MPT, CND, QRZ`; the box
tidies the spacing): a serial needs any one of them. A scan that contains none
(case-insensitive, anywhere in the serial) gets a red **WRONG BARCODE**: nothing printed, no ID used. It is
checked after `SerialPattern` and after the asset-tag and student checks, so
scanning a student card or an asset tag still works.

It is saved as `SerialMustContain` in `config.json`, so it survives a restart.
The box is tinted yellow and its caption bold while it's set, as a reminder to
clear it for the next delivery. It is applied on Enter or when the box loses
focus, not on every keystroke. It is skipped by Tab, and the scanner's text goes
to the scan box, so a stray scan only lands in it if it was clicked first; the
yellow box and the status message show what was applied. The Reassign and Replace
dialogs don't use it: those are corrections, often for older devices from
another delivery.

### 4. Configure the scanner

Program your scanner to send **Enter (CR)** as a suffix. Every scan then submits
itself and prints automatically — no keyboard, no mouse, all day.

Use a handheld with a narrow aiming line, not a wide presentation scanner.
You're picking one barcode out of a cluster an inch apart.

### 5. Test, then go live

Run `Self-Test.cmd` to confirm the config and serial pattern load.

`DryRun` defaults to `true`, so the station runs end to end without printing.
In a dry run a box scan goes through every check and then says **DRY RUN**:
nothing prints, nothing is recorded and no asset ID is used, so the boxes you
try it on are not left tagged. (Hand-outs and check-ins are still recorded.)
Scan a few boxes, confirm the right field is being read, then set
`"DryRun": false` in `config.json`. The `-UiTest` self-test records as usual,
in its own sandbox.

**Print one real label and scan it before you run a hundred.** The E550W is
180 dpi, so barcode density matters — if the printed barcode doesn't read
reliably, shorten the asset ID or widen the narrow-bar setting in the template.

### 6. Start menu shortcut (optional)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Install-Shortcut.ps1
```

Adds **Asset Tagging Station** to your Start menu with the station's icon
(`-Desktop` adds one to the desktop too, `-Remove` takes them away). Right-click
it to pin it to the taskbar. It starts the station in 32-bit PowerShell
(`-Use64Bit` for 64-bit), through the classic console host so no console
window is left open. It only changes your own Start menu and desktop, and needs
no admin rights.

The station gives itself its own taskbar identity (`SVSU.AssetTaggingStation`)
and icon (`station.ico`) however it is started, so it no longer shows up under
PowerShell's icon. The shortcut carries the same identity, so a pinned shortcut
and the running window share one taskbar button. Started from `Run-32bit.cmd`
it still gets its own icon; it just won't merge with a pinned shortcut.

---

## Loading your asset IDs

Two ways: generate a sequential run, or import a list you already have.

### Generate a run (auto-increment)

Click **Generate IDs...**, give it a prefix, a starting number, zero-padding and
how many, and it builds the run. Each scan then takes the next one
automatically.

| Prefix | Start | Pad | Result |
| --- | --- | --- | --- |
| *(none)* | 33917 | 0 | `33917`, `33918`, `33919` … |
| `SVSU-` | 98 | 5 | `SVSU-00098`, `SVSU-00099`, `SVSU-00100` … |

It defaults to continuing from wherever your pool currently ends, so clicking it
and accepting the defaults extends the run you're already on. The preview shows
the first few and the last, and warns if any of the IDs are already tagged.

You pick a count up front rather than it running forever — that way the window
can show you the whole pool and tell you how many are left. Generate 10,000 if
you want it effectively unbounded.

Click **Import asset IDs...** in the window. No need to prepare anything first.

**Supported files:** `.csv`, `.tsv`, `.txt`, `.xls`, `.xlsx`, `.xlsm`

Delimiters (comma, tab, semicolon, pipe) are detected automatically. Excel files
are read through Excel itself, **opened read-only** — so this works even if the
workbook is already open in another window. That was the whole original problem
and it does not apply here.

Text files are read in the encoding they were saved in: UTF-8 with or without
a BOM, UTF-16 ("Unicode text") or the PC's ANSI code page, so accented names
in a roster come through. In Excel, a number shown with leading zeros (`00042`
in a column formatted `00000`) is read as it is shown, not as `42`.

Once you pick a file you get a dialog that:

- lists every column in the file
- pre-selects the one that looks like the asset IDs (`AssetID`, `Asset Tag`,
  `Asset Number`, `Tag`, and similar — spacing and case don't matter)
- previews the actual values so you can confirm before committing
- tells you how many are unique, and how many are already tagged
- lets you **add to** the existing pool or **replace** it

If nothing is auto-detected, the dialog says so and waits for you to choose.

Blanks are skipped and duplicates are collapsed automatically. The result is
written to `data\asset_ids.csv` (`AssetIdCsv` in `config.json`), so it persists
across restarts.

> Importing never un-tags anything. Assignments live in `assignments.csv`, and
> an ID that's already been used stays used even if you re-import the list.

---

## Daily use

Run `Run.cmd`.

> If it reports that the b-PAC COM object could not be created, use
> `Run-32bit.cmd` — that means only the 32-bit SDK is registered.

The window lists your whole pool. The next ID up is highlighted in blue. Then,
per device:

1. Scan the serial barcode on the box
2. The serial lands on the next row, the label prints automatically, and the
   row's Status says **Tagged** with a green mark
3. Peel, apply to the **device** (not the box — cardboard gets recycled)
4. Next

The list scrolls itself to keep the next ID in view, and the scan box
re-focuses after every action, so the scanner is the only input device you need
to touch.

### What the colours mean

| Colour | Meaning |
| --- | --- |
| Blue row | Next ID up |
| Mark in the Status column, Hand out and Check in | Assigned green, Available yellow, Not collected red, Broken or Decommissioned black, Not tagged grey (`Update-RowContent`; `Set-StatusColoursForMode` swaps Available's colour by mode) |
| Mark in the Status column, Tag new devices | Tagged green (teal: Spare; violet: Check import or In cart; grey Available: an unused asset ID) |
| Tinted row | Needs a look: red exception, amber Broken, teal Not collected, lavender Check import, grey Decommissioned |
| Green banner | Assigned and printed |
| Amber banner | Already tagged — shows the existing asset ID, prints nothing, consumes nothing |
| Amber banner | Asset tag scanned — a printed asset tag, not a serial: selects that device's row, prints nothing, consumes nothing |
| Red banner | Rejected or print failed — **no asset ID was consumed** |

A failed print never burns an ID. Fix the printer and scan the same box again.

### Finding something in the list

The **Find** box above the list filters it as you type, matching **either the
asset ID or the serial**. So you can answer both "what serial is on
`SVSU-000142`?" and "which asset ID did serial `5CG1234ABC` get?" from the same
box.

- The **#** column keeps each row's position in the full pool, so a filtered
  view still tells you where you are.
- **Enter** applies the filter and hands focus straight back to the scan box.
- **Escape** or **Clear** drops the filter.
- **Jump to next** also clears the filter, since the next ID up may not match it.

> While you're typing in the Find box, the scanner's input goes there too — it
> is just another keyboard. Press Enter when you're done searching and focus
> returns to the scan box. Nothing can be mis-assigned this way; a stray scan
> into the Find box only filters the list.

### Choosing the printer

The **Printer** dropdown at the bottom left lists every installed printer, with
Brother units first. Pick one and it's saved to `config.json` immediately — no
restart, no editing.

- `(use the printer saved in the template)` leaves it to whatever the `.lbx`
  was designed against
- The list refreshes each time you open it, so a printer plugged in after launch
  appears without restarting
- If the configured printer isn't installed, it's still shown in the list and
  the banner says **PRINTER NOT FOUND** rather than silently switching

If you have two PT-E550W units, check the port in Printers & Scanners to tell
which queue is which — they can have near-identical names.

### Printer status and queue

Right of the bottom buttons the window shows the printer's state and how many
jobs are in its Windows queue — **Ready / No labels waiting**, **Printing / 3
labels waiting**, or a red fault such as **OFFLINE**, **Out of tape**, **Cover
open**, **Error**, **Paused** or **NOT INSTALLED**. If labels are waiting and
the count hasn't changed for 90 seconds it turns amber: **not printing?**

- Read from the Windows print spooler (`System.Printing`), never through b-PAC,
  so it's safe to poll mid-print. Checked every 4 s, every 2 s while jobs are
  waiting, every 15 s if Windows is slow to answer.
- Faults come from both the queue status and the jobs themselves (a USB printer
  that's off often only marks the job).
- The count is print jobs, not copies.
- With the Printer list on `(use the printer saved in the template)` it watches
  the first installed PT-E550W / Brother PT / P-touch queue and says
  *(template printer)*; the real printer is only known to b-PAC.
- Click it to open the Windows queue (`printui.dll,PrintUIEntry /o`).

### Choosing the label

The **Label** dropdown beside Printer switches between labels. Two words get
used around here and they are not the same thing:

- A **label** is a whole named setup: how it prints, which design it uses,
  which printer it goes to, how many copies, and which field lands where. The
  dropdown switches between these. Switching label switches its printer too.
  In `config.json` these are the entries in `Templates`, and older notes call
  them *profiles* — same thing.
- A **template** is one file inside a label: the `.lbx` somebody drew in
  P-touch Editor, or the `.dymo` from DYMO Connect. It is the artwork, not the
  setup. An Avery label has no template file at all — its design lives in
  `config.json`.

So two labels can share one template file and print to different printers, and
that is what **Duplicate** is for.

Three engines:

| Engine | Designed in | Template |
|---|---|---|
| `bpac` | P-touch Editor | `.lbx` with named objects |
| `dymo` | DYMO Connect | `.dymo` or `.label` with named objects |
| `avery` | **here**, in config | no file; an entry from `avery-layouts.json` |

**Edit design…** (in the **Labels…** window) opens a chooser listing those engines. Each one says what
it is, what it does to your workflow, and whether it can actually run right
now — a missing b-PAC SDK or a missing `Avery-Engine.ps1` greys the option out
and says so on the card, instead of letting you pick it and fail two dialogs
later. The engine already in use is marked *in use now*. Picking Brother opens
the `.lbx` picker; picking Avery opens the Avery dialog.

If only one engine is usable there is no choice to make, so the chooser is
skipped and you go straight to it.

### The Labels window

Pick here, change there: the **Label** dropdown on the main window only picks
which label prints. Everything about the labels themselves is in one window,
opened by the one **Labels…** button. (There used to be a separate "Set up this
label…" and "Add or remove labels…" beside the dropdown — three ways to touch
labels with no obvious difference between them.)

**Labels…** opens the list of every label the station knows,
showing what each one prints with, which design it uses and which printer it
goes to. The label currently in use is named underneath.

- **Use this one** — switch to the selected label. Same as the dropdown.
- **Edit design…** — change how the selected label prints: engine, design
  file and field mapping, or the Avery layout. The setup flow always works on
  the label in use, so the selected label becomes the one in use first.
- **New label…** — name it, pick how it prints, and it goes straight on to the
  design setup for that engine. The new label becomes the one in use.
- **Duplicate** — copy the selected label under a new name. The quick way to
  get a second label on the same design but a different printer or copy count.
  The copy's Avery layout is independent: editing one does not touch the other.
- **Rename…** — names have to be unique, and renaming the label in use keeps
  `ActiveTemplate` in `config.json` pointing at it.
- **Delete** — removes the setup only; the `.lbx` or `.dymo` file on disk is
  left alone. The last label cannot be deleted, and deleting the one in use
  switches to whichever is left.

Until this existed the only way to get a second Brother or DYMO label was to
hand-edit `Templates` in `config.json` — the setup button overwrote the label
you were already on rather than making a new one.

### Seeing what a label looks like

Selecting a label in **Labels...** shows a picture of it under the
list, so you can tell seven of them apart without opening each design file.

The main window shows the same picture for the label that is active right now,
in the bottom-right corner under its name, and it changes when you pick another
from the **Label** dropdown. It is small, but it is there to tell "the wide
Brother tape" from "the DYMO address label" at a glance, not to be read. Hover
it for a reminder that it is layout only. To make room, both rows of buttons
end short of that corner — the window could not grow taller instead, as it
already nearly fills this station's screen. If the window is
narrowed until the picture would cover a button, it hides itself, and comes
back when the window widens.

**It is the layout only** — no asset ID, no serial, no field mapping. Brother
and DYMO show whatever placeholder text the designer typed; Avery has no design
file, so our own renderer draws it with the words `ASSET` and `SERIAL` standing
in (an Avery element with no value is skipped, so the label would otherwise be
blank).

That limit is what makes it cheap. The picture depends on nothing but the
design file, so it is rendered once and cached in `.preview-cache` beside the
app, keyed on the file's own path, timestamp and size. Redesign a template in
P-touch Editor or DYMO Connect and the key changes, so the picture re-renders
by itself. The folder is trimmed to the newest 60 images.

Each engine draws its own preview, so it cannot drift from what that engine
prints — b-PAC's `GetImageData`, DYMO's `RenderLabel`, our Avery renderer.
Measured here: Brother ~700 ms the first time a label is seen (b-PAC is slow to
open a document), DYMO ~145 ms, Avery instant; a cached one is a ~6 ms file
read. That gap is the whole reason the cache exists.

A cached picture needs neither b-PAC nor DYMO Connect, so the label list stays
browsable on a machine where DYMO Connect is not running. When there is no
picture and none can be made, the box says why — missing design file, service
not running — rather than showing a blank frame.

## DYMO label writers

DYMO Connect registers no COM object and ships no SDK DLL, so this engine does
not work the way the Brother one does. What DYMO Connect *does* install is a
local web service — `DYMO.WebApi.Win.Host.exe`, listening on
`https://127.0.0.1:41951` — which is the same thing DYMO's own browser
integration drives. The station speaks HTTP to it.

Two consequences worth knowing before you troubleshoot:

* **DYMO Connect has to be running.** Not just installed. If it is closed, the
  service is gone and the chooser says so rather than letting you pick an
  engine that cannot print.
* **The port is not fixed.** The service walks up from 41951 looking for a free
  one, and records where it landed in
  `%LOCALAPPDATA%\DYMO\DYMOConnect\DYMOWebApi.Json`. The station reads that
  file first and only falls back to probing 41951–41960, so a service that
  moved is still found.

### Setting one up

Design the label in DYMO Connect and **give each field a name** — the station
finds objects by name, exactly as it does for Brother. Then **Labels… → Edit design…
→ Dymo label**, pick the `.dymo` or `.label`, and map the four slots.

Both of DYMO's file formats are read: the older `DieCutLabel` (`.label`) and
DYMO Connect's own `DesktopLabel` (`.dymo`). Reading the names needs no
service running, since a DYMO label is plain XML — so you can set a profile up
before the hardware arrives.

Printing substitutes your values into *your* file and sends it as-is. Fonts,
sizes, positions and barcode symbology are never regenerated here, only the
text is swapped — so what DYMO Connect shows you is what prints. If an object
named in the mapping is not in the label, the rest still prints and a warning
names the ones that did nothing; if *none* of them match, the print is refused
rather than producing a blank label.

### What is and is not proven

The label XML the station builds was fed to DYMO's own renderer and came back
as a correct PNG — asset ID, Code 128 barcode carrying the same value. So the
file parsing, the substitution and the XML are verified against DYMO's code
rather than against an assumption.

**Labels have now printed**, on a LabelWriter 450 Twin Turbo — once with no
roll set and once with `<TwinTurboRoll>Left</TwinTurboRoll>`, both accepted and
printed. So `PrintLabel` is no longer the one untested call, and the roll
parameter below is confirmed against the service's own validation rather than
against documentation (which is thin here, and disagrees with itself about
whether the value is a word or an integer).

Both settings were checked at the printer, not just in the response: `Left`
came off the left spool and `Right` off the right one. So DYMO's `Left`/`Right`
mean the spools as you face the machine, and the whole chain — file,
substitution, params, roll, paper — is verified end to end.

Worth knowing *why* both were tested rather than one: a schema-valid element
that the printer ignores would look identical in the response to one it obeys.
Testing only `Left` while the left spool was already the default would have
proved nothing. The two prints together rule that out.

Two faults only showed up on a label DYMO Connect itself had saved, and both
are worth knowing about if you hit something similar:

- **A UTF-8 BOM** at the start of the file. `.dymo` is plain XML, but the three
  bytes DYMO writes before the declaration make `LoadXml` reject the whole
  document — it reads as a corrupt label rather than one invisible character.
- **Barcodes were not being substituted.** A `DesktopLabel` barcode keeps its
  value in `Data/DataString`, not in any of the text shapes. Without a rule for
  it, a barcode silently kept whatever was typed at design time: every label
  scannable, every label wrong. Both are fixed, and both now have tests built
  on a real DYMO Connect file rather than a hand-written fixture — the old
  fixture guessed the barcode shape, which is exactly how this got through.

### Twin Turbo rolls

A LabelWriter Twin Turbo holds two rolls, and the point of that is two stocks
at once — asset tags on one, something else on the other. Which roll a label
feeds from is therefore part of **the label**, not of the station: the label is
what knows which stock it was designed for.

Setting up a DYMO label asks for the roll, but only when a two-roll printer is
actually attached — the service reports `IsTwinTurbo`, so there is no guessing
from the model name. The choices are:

| Choice | What it does |
|---|---|
| Let the printer decide | No roll element is sent; DYMO Connect behaves as it would on its own. |
| Left roll / Right roll | Always that roll, even when it runs out. |
| Either, whichever has paper | Switches rolls when one empties. Only sensible if **both** rolls hold the same stock. |

The roll shows beside the file name in **Labels…**, e.g.
`cart.dymo (left)`. It is stored per label as `DymoRoll` in `config.json`.

If the label prints on the wrong-sized stock, check the `LabelName` inside the
`.dymo` file — it names the stock it was designed for (`Address30251`, say),
and DYMO will happily print that design onto whatever is loaded instead.

Switching label is deliberately styled as a warning, and once you have more
than one profile every successful scan names the one it used. A whole batch on
the wrong design is the mistake this feature makes easy, and that banner is
what stands between you and it.

Profiles live in `config.json` under `Templates`, with `ActiveTemplate` naming
the current one. The first save migrates an older flat config into that shape
and keeps a copy as `config.pre-profiles.json`.

## Avery sheet labels

Brother and Dymo take a design you made in their software. Avery has no
designer API, so the layout is built here.

**Sheet labels are batched.** A scan on an Avery profile does *not* print — it
queues the pairing, and the **Print sheet** button puts the batch on paper in
one pass. That is a real workflow change: you no longer label a device the
moment you scan it, so either work in a fixed order or expect to match labels
to devices afterwards.

Anything that doesn't fit on a sheet stays queued for the next one. If you
print a sheet less than half full, it asks first — a laser sheet can't be
safely fed through twice, so the unused labels are spent.

**The queue is kept on disk** (`data\avery-queue.csv`), rewritten after every
change, because each queued label already has its `Assigned` row: losing the
queue would leave devices recorded as tagged with no label. Closing the
station, a crash or a power cut keeps the batch; at the next start a
**LABELS WAITING** banner says how many are still to print. A saved label
whose pairing is no longer in `assignments.csv` is dropped at start-up rather
than printed. If the `Assigned` row can't be saved (the log is open in
Excel), the label just queued is taken off the sheet again and the banner says
**NOT SAVED**: scan the box again. Void last, Untag and a failed Reprint a
label take their label off the sheet the same way. The file is backed up with
the others.

### Starting part-way down a sheet

The button to the left of **Print sheet** shows where the next sheet starts.
Click it and you get the sheet itself, drawn to the real grid for that product:

* Click the **first empty label** on the sheet in your hand. Everything above
  it goes grey — those are treated as already peeled off and get skipped.
* The blue labels are where your queued batch will actually land.
* Arrow keys move the choice (up/down moves a whole row), and the sentence
  underneath says in words what will print and what will be left over.
* **Whole sheet** puts it back to the top.

The button turns **amber** whenever the start is anything but slot 1, because
that is the setting that quietly ruins a sheet if you forget it is on.

Two things reset it back to slot 1, both deliberate:

* **Printing a sheet.** That sheet has now been through the printer, so the
  next one is fresh. A dry run does *not* reset it — nothing reached paper, so
  the part-used sheet is still sitting on your desk.
* **Switching label profile, or changing the Avery product.** A different
  product is a different grid, and "slot 13" would mean somewhere else on it.

It is deliberately *not* saved to `config.json`. A start position that survived
a restart would silently skip labels on the next fresh sheet, which is a much
more expensive mistake than setting it again.

The half-full warning counts the slots still free from your start position
onward, not the whole sheet — labels you skipped because they were already
used are not waste, and warning about them would just train you to click
through the dialog.

### Before the first real run

Dimensions in `avery-layouts.json` are tagged with where they came from.
`avery-spec` matches Avery's published template; `inferred` means it was
derived and has not been confirmed. Either way, calibrate:

```powershell
.\tools\New-AveryCalibration.ps1 -Product 5160 -Printer 'Your LaserJet'
```

Print that on **plain paper** and hold it against a real sheet. The page carries
a 1.000 in and a 100 mm reference line — if those don't measure true, the driver
is scaling the page and no layout will ever line up until you turn off
"Fit to page".

Other commands:

```powershell
.\tools\New-AveryCalibration.ps1 -List
```

```powershell
.\tools\New-AveryCalibration.ps1 -Validate
```

```powershell
.\tools\New-AveryCalibration.ps1 -Product 5366 -Preview
```

### Durability

Paper Avery plus toner is not comparable to laminated TZe tape. For a barcode
that still has to scan in year four on a device that gets handled, use the
Brother. Avery earns its place on boxes, bins, carts and inventory sheets, and
for large formats the 24 mm tape can't reach.

### Designing the label

Avery stock has no vendor design app to borrow, so the layout is edited here.
Open **Labels... → Edit design...**, choose **Avery sheet labels**, then click
**Design label...**.

The canvas shows the label at the size it prints, rendered by the same code
that drives the printer — it is not a lookalike preview. Zoom is literally the
render DPI, so what you see is what the sheet gets.

- **Drag** to move, **grips** to resize, **arrow keys** nudge 0.01in
  (0.1in with Shift).
- **Snap** pulls edges onto the label's edges and midlines, onto other
  elements' edges, and onto a 1/16in grid. Untick it for free positioning.
- **Add text** / **Add barcode** / **Delete**, and **Forward** / **Back** for
  draw order. **Undo** is Ctrl+Z.
- **Sample** sets the asset ID and serial used for the preview, so you can see
  how a long serial behaves before a real one arrives.
- **Reset** returns to the default layout for this label size.

Three things the canvas tells you that the numbers do not:

| Marker | Meaning |
| --- | --- |
| Green bracket under a barcode | What it *actually* occupies. A barcode rarely fills its box. |
| Amber bracket | The module width was squeezed to make it fit. Check the warning strip. |
| Red outline | The element hangs off the label and the printer will clip it. |

The strip along the bottom reports squeezed barcodes, trimmed text, elements
off the edge, and elements overlapping each other. Overlap is the one worth
taking seriously: a barcode printed under other ink looks fine on the sheet
and fails at the help desk.

Small text looks worse on the canvas than it does on paper. That is screen
hinting, not a fault in the layout — do not shrink a font to fix it.

The designer lives in `Avery-Designer.ps1`. If that file is missing the rest of
the Avery engine still works and the button is disabled; the layout is then
editable by hand, as below.

### Tuning the design by hand

A profile with no `Design` array gets a default laid out from the label size.
The designer writes this same array, so the two are interchangeable — add
`Design` to that profile in `config.json` as a list of elements positioned in
inches from the label's own top-left corner:

```json
"Design": [
  { "Type": "Text", "Field": "AssetId", "X": 0.06, "Y": 0.06, "W": 2.5, "H": 0.2,
    "Font": "Segoe UI", "Size": 12, "Bold": true, "Align": "Left" },
  { "Type": "Barcode", "Field": "AssetId", "X": 0.06, "Y": 0.28, "W": 2.5, "H": 0.3,
    "Symbology": "Code128", "Module": 0.010 }
]
```

`Field` is `AssetId`, `Serial` or `Literal` (with `Text`). `Symbology` is
`Code128` or `Code39`. `Module` is the narrow bar width in inches — below about
0.007 most scanners struggle on laser output, and the engine warns if it has to
shrink a barcode to fit its box. Elements are drawn in array order, so a later
one paints over an earlier one.

Changing the Avery product on a profile does not move the design. If the new
stock is smaller, the dialog says the layout now falls outside the label — open
**Design label...** and check it rather than printing a sheet to find out.

### Menu bar and buttons

The window has a menu bar along the top for setup and records, and one row of
buttons along the bottom for what is used while scanning. The window is no
taller than before: everything under the menu moved down by its height, the
list kept its height, and the label preview in the bottom-right corner got that
much shorter. The menu-only actions are still `Button` objects with their own
Click handlers (`New-MenuButton`, never added to the form); each menu item
raises that Click (`Invoke-MenuButton`). Closing the menu puts the cursor back
in the scan box.

| Menu | Items |
| --- | --- |
| File | Import asset IDs... (Ctrl+I), Generate asset IDs..., Import student roster..., Import existing devices..., Add an existing device..., Undo last import..., Open the station folder, Back up now, Exit |
| Reports | Assignment report (Ctrl+P), Check-up report... (Ctrl+K), Check the records..., Student barcode sheets..., Today's hand-outs (live) (Ctrl+H), Export CSV for the asset system (Ctrl+E) |
| Fix | Reprint a label... (Ctrl+R), Void last, Undo last hand-out, Undo last check-in, Void a check-in..., Reassign or untag an asset ID... |
| Setup | Labels... (Ctrl+L), Students... (Ctrl+T), Print a student label with every hand-out, Bulk swap: check old devices in without asking, Bulk return: check devices in without the student |
| Help | Help guide (F1), About... (version, folders, PC) |

The **Manage** button beside the mode buttons works like a fourth mode: its
tabs replace the banner, scan box, list and print controls (see
[Manage](#manage-carts-batch-reports)). A mode button, or Manage again, goes
back to the mode it left.

- **Import asset IDs...** (File) — load or extend the pool from a file.
- **Generate asset IDs...** (File) — build a sequential run from a starting number.
- **Assignment report** (Reports) — printable HTML report of every pairing.
- **Export CSV for the asset system** (Reports) — two-column serial/asset export.
- **Labels...** (Setup) — the list of labels, with a picture of whichever one is
  selected: use, new, duplicate, rename, delete, and **Edit design...** to
  change how a label prints (engine, design, and which named object takes the
  asset ID and which the serial). Writes to `config.json`.
- **Reprint a label...** (also Fix menu, Ctrl+R) — one button for every
  reprint. It used to be two: **Reprint selected** (printed the selected row at
  once, not logged) and **Replace a label...** (scan any serial). It opens the
  Reprint a label window with the selected tagged row's serial filled in; with
  no tagged row selected, this session's last label; otherwise empty. The serial
  is selected, so scanning a different device replaces it. Nothing prints until
  **Print label** is pressed, and every reprint is now logged as a `Reprint`
  row (`replacement label (tagged here)`). A scan or an ALREADY TAGGED or ASSET
  TAG SCANNED re-scan selects that row, so scanning either barcode on an
  existing label, then this, reprints it. The prefilled serial doesn't count as
  typed, so it never asks for the typed-serial confirmation.
  The same reprint is on the list's right-click menu as **Reprint asset tag
  (ID / serial)** - enabled only on a row with a serial assigned. That one
  always prints the row you clicked, and logs a `Reprint` row
  (`reprinted from the list`) to `assignments.csv`.
  Devices tagged before this station existed go through the same window. See
  [Replacement labels](#replacement-labels).
- **Reassign or untag an asset ID...** (Fix menu only) — move any tagged asset
  ID to a different serial, or untag it. Also on the list's right-click menu.
  It is not on the bottom row: asset IDs should not be reused, so it takes a
  deliberate trip to the menu. See
  [Reassigning and untagging](#reassigning-and-untagging).
- **Void last** — undoes the last **tag** of this session
  (`$script:LastTaggedId`, set only by a Tag devices scan): returns the asset
  ID to the front of the pool and frees the serial. Destroy the printed label.
  It refuses (**NOT VOIDED**) if the device was handed out since, and
  **NOTHING TO VOID** if it was reassigned, untagged or voided since. An ID
  that isn't in the pool is untagged but never queued again. Hand-outs and
  check-ins have their own Undo.
- **Jump to next** — scrolls back to the next ID up after you've been browsing.
- **Students...** (Setup) — hand a tagged device out to a student, see who has a
  device, check it in, reprint a student label, import the roster. See
  [Students](#students).
- **Open the station folder** (File) — opens this folder.
- **Back up now** (File) — makes a backup at once, even if nothing changed,
  waits for the off-PC copy and says in the banner where it went.
- **Help** (top right, or **F1** anywhere in the window) — opens `Help.html`,
  the operator's guide: what the station does, tagging, the colours, fixing a
  mistake, Avery sheets, reports, and where things are kept. It is a plain HTML
  file, so edit it in any text editor to suit your site.

On an Avery profile the template caption is replaced by two buttons:

- **Slot N** — where the next sheet starts printing. Click it to pick a start
  position off a drawing of the sheet. Amber means it is not slot 1.
- **Print sheet (n of cap)** — puts the queued batch on paper. While a start
  slot is set it shows just the queued count, since the sheet's full capacity
  is no longer what you have to work with.

The **Batch / PO** box at the top right is written into the Notes column of
every row, which makes reconciling against a purchase order easy later.
**Serial must contain**, right of Find, is the per-delivery serial check; see
[Per delivery: Serial must contain](#per-delivery-serial-must-contain).

---

## Reports and export

The **Reports** menu has **Assignment report**, **Check-up report...**,
**Check the records...** (see [Safeguards](#safeguards)) and **Export CSV for
the asset system**. The assignment report is a printable HTML report written next to `assignments.csv` (in
`reports\`) and opened. It carries a summary — tagged, pool size, remaining,
voided — then every current pairing with its timestamp, operator and batch/PO,
and a separate section listing anything voided. Print it or save it as PDF from
the browser.

**Export CSV** writes a plain two-column file to `exports\` and opens Explorer
with it selected:

```
SerialNumber,AssetNumber
"5CG1234ABC","33917"
```

That's the shape most asset systems want for a bulk import. Both reflect
*current* state — a voided pairing is excluded from the CSV and shown
separately in the report, not silently dropped.

Each run writes a new timestamped file rather than overwriting, so you keep a
history of what you handed over.

## Replacement labels

**Reprint a label...** (bottom row, or Fix > Reprint a label..., Ctrl+R) prints
a label for any device without taking a new ID from the pool. The selected
row's serial is filled in; otherwise scan the serial:

| The station's answer | What happens |
| --- | --- |
| It tagged this serial | Prints its asset ID. Typing a *different* ID is refused. |
| It has never seen it | Asks for the asset ID from the asset system. |
| …and the ID typed is on another device | **Refused** — one asset ID, one device. |
| …and the ID typed is still *unused* in the pool | **Record and print**: the ID is recorded against this serial (an ordinary `Assigned` row) and leaves the pool, or the pool would later hand the same ID to a second device. |
| …and the ID typed is not in the pool at all | Prints. Nothing in the pool changes — normal for devices tagged before the station. |
| A replacement was made for it before | Offers that ID again, with a reminder to check it — it is only what an operator typed last time. |

Every replacement appends a `Reprint` row to `assignments.csv` (Notes say
which case it was, plus the Batch / PO). Replay ignores those rows for
assignments, so they change no pairing; they only feed the "offered again"
memory above and the **Replacement labels** section of the report. As with a
scan, the print comes first and nothing is written if it fails.

Enter after a scan moves to the next box or to the Print button — it never
prints — so a double scan cannot produce two labels. The dialog stays open
after printing, for working through a pile. It deliberately does not change
what **Void last** points at: voiding an ID from outside the pool would push
an ID the station never owned into its list. On an Avery label the
replacement joins the sheet batch instead of wasting a sheet.

## Reassigning and untagging

**Fix > Reassign or untag an asset ID...**, or right-clicking a tagged row and
choosing **Reassign or untag this asset ID...**, fixes a wrong pairing on
*any* row. Void last only reaches the most recent scan. The menu item starts on
the selected row when that row is tagged, so straight after a scan it starts
on the device just done.

Enter the asset ID and the dialog shows its current serial. Scan the correct
one:

| Answer | What happens |
| --- | --- |
| The serial is free | **Reassign**: a `Void` row for the old pairing (Notes `reassigned to NEW`), then an `Assigned` row for the new one (Notes `reassigned from OLD`). The old serial becomes untagged. No ID is taken from the pool. |
| It is already this ID's serial | Nothing to do. |
| It is on another asset ID | **Refused**: one device, one asset ID. Reassign or untag the other ID first. |
| The ID is not tagged, or not in the list | Nothing to change. Scan the device on the main screen instead. |

- **Print a corrected label** is on by default, because the old label carries
  the wrong serial barcode. As with a scan, the print comes first and nothing
  is written if it fails. Untick it to fix the record without a printer. The
  banner then warns that the label on the device still has the old barcode.
- After a reassign the row stays tagged, so selecting it and clicking
  **Reprint a label...** prints the corrected label at any time, which is useful
  when the printer was not connected during the reassign.
- **Untag...** (with a Yes/No confirmation) writes a single `Void` row (Notes
  `untagged`). The ID goes back into the queue at its place in the pool's
  order, and the serial can be scanned again.
- On Avery labels, a pairing still waiting on the unprinted sheet is corrected
  in place (reassign) or taken off the sheet (untag) rather than queued twice.
- Batch / PO is appended to the Notes, as for a scan.

The report lists the old pairing under voided and the new one as current, so
the history of every correction is kept.

## Barcode fit check

A Code 128 barcode's length depends on its data. Digits pack two to a bar
pattern and letters one each, so a real serial such as `CND62044Q3` can come out
nearly twice as long as a `12345678` sample in P-touch. A design can look fine
and still print a barcode that is cut off at the end of the tape or runs into
the other barcode. Either way it won't scan.

So after filling the label and **before** `StartPrint`, the station asks b-PAC
where each barcode actually ended up and checks it against the printable area
in the design's `label.xml` (paper size minus margins; for 24 mm TZe on the
PT-E550W that is x 11.2-278.8 pt along a 290 pt label, y 8.4-59.6 pt). It
refuses the print when a barcode would:

- start before or run past the end of the printable area;
- stick out of the top or bottom of the printable tape;
- come within 10 narrow bars (the Code 128 quiet zone) of the other barcode,
  when the two share a row.

The banner says `Not printed - this label would not scan`, names the barcode,
its value and length, and by how much it misses. As with any failed print, no
asset ID is used and nothing is logged. An auto-length label has no end to run
past, and a design whose `label.xml` can't be read is not checked rather than
guessed at. It applies to Brother labels; DYMO and Avery lay out differently.

Found by it on the first run: the original `asset_svsu.lbx` put the asset
barcode's left edge at 218.6 pt for a 6-digit sample. The 5-digit `33917` encodes
wider and would have ended at 282.6 pt, 1.3 mm past the printable end.

## Safeguards

**One station at a time.** At start-up the station opens `station.lock`
(beside the logs) and holds it, write-locked, until it closes. A second copy,
on this PC or on another PC using the same folder over a network share (SMB),
cannot open the file and stops with "The station is already open on PC (user, opened time)",
bringing the open window to the front when it is on this PC. Windows releases
the file when the process ends, including a crash, so the lock is never left
behind. `-UiTest` skips it. A folder where the lock file cannot be created for
another reason (read-only) does not stop the station.

**Keep `data\` out of synced folders.** Google Drive, OneDrive and Dropbox do
not pass file locks between PCs, so two stations sharing a synced `data\`
folder would both start and hand out the same asset IDs, and the sync app
would make conflicting copies of `assignments.csv`. Keep the records on the
station's own disk (the default) or a network share; only `BackupFolder`
belongs in Drive. The station warns at start-up when `data\` is inside My
Drive, Google Drive, OneDrive or Dropbox. As a backstop it then also keeps a
`station.alive` file in `data\` (PC, user, time; rewritten every minute and
removed on close), and another PC that finds a fresh one (under 3 minutes
old) is refused. That only works once the sync app has copied the file
across, so it is no substitute for local records.

**Record check.** `Get-RecordProblems` replays `assignments.csv` and
`issues.csv` read-only (opened with sharing, parsed with TextFieldParser so
the field count of each line is kept) and reports:

* a line that cannot be parsed, or with a different number of columns than
  the header; an unknown Status/Action; a time that is not a date;
* an Assigned row for an ID that is still assigned (no Void between), an
  Assigned row with no ID or serial;
* a Void for an ID that was not assigned at that point (the Assigned row is
  missing) or that names a different serial;
* now: a serial on more than one asset ID; tagged IDs not in the asset ID
  list (one summary line);
* an Issued row for a device still out; a Returned row for a device that was
  not out; now: a student with more than one device; a device out but not
  tagged.

At start-up any problem not yet reviewed raises **CHECK THE RECORDS** with a
**Show problems** button (only if the banner is not already showing an
error). **Mark all reviewed** appends the problems' keys
(`file|row|text`) to `records-reviewed.txt`; they stop raising the banner and
show as *reviewed* in the check-up report. Nothing ever edits a log.

**Typed serials.** The scan box and the serial boxes in Reprint a label and
Reassign record the time of each key. If the median gap between keys is over
`TypedKeyGapMs` (default 45 ms; scanners send a key every few ms, people take
80 ms or more), or Backspace was used, the serial counts as typed. A typed
serial that is new to the station must be typed a second time (from the
device) before anything prints or is saved; if the two differ nothing
happens. Pasted text and text put in by the program count as scanned. Turn
it off with `"ConfirmTypedSerials": false`.

**Reasons.** Void last, Untag and Exception: check in ask for a reason
(required, at least 3 characters; common ones offered). `Read-Reason` has no
default button, and text that came in at scanner speed (4+ keys, no Backspace,
median gap under `TypedKeyGapMs`) is cleared instead of saved, by Enter or OK.

**Yes/No questions.** `Read-SwapAnswer` (the swap, another student's device,
Hand back, bulk swap's label question) is its own window, not a MessageBox:
the cursor sits in the read-only question, the buttons have no letter keys and
can't be reached with Tab, there is no default button, and keys or scans are
thrown away with a note. Yes is a mouse click; No is a click or Esc. In Hand
out, a swap asks about the new device's current holder **before** checking the
student's own device in, so a No to either question changes nothing.

**Printer check.** `Assert-PrinterReady` (`07-Printing.ps1`) runs before every
Brother print, asset or student label: it asks `Get-PrinterState` (the
printer status line's check) and throws when Windows reports a fault (out of
tape, cover open, offline, error, paused...). Nothing prints and no ID is used.
Jobs already queued are not a reason to refuse (fast scanning queues a few);
the status line shows them and says "not printing?" when the count stalls. If Windows
can't be asked, or the printer isn't found, it is left to b-PAC. `PrintOut`
and `EndPrint` results are checked too (`Test-BpacOk`: only an explicit False
fails). It is written into
Notes: `voided: <reason> - <batch>`, `untagged: <reason> - <batch>`, and
`EXCEPTION: ...; reason: <reason>; <batch>`.

**Roster import checks.** `Get-RosterImportPlan` works out the import without
writing anything, and the operator confirms it (Yes/No; No is the default
when there are warnings). It reports blank IDs, IDs that fail
`StudentIdPattern` (default `^[A-Za-z0-9][A-Za-z0-9._-]{2,24}$`; these are
skipped), repeated IDs and whether their names differ (the first is kept),
students with no name, IDs that are also asset IDs, and students who hold a
device now but are missing from the new list (their devices stay out).

**Check-up report** (Reports > Check-up report..., on demand). Pick a date
range (local dates, inclusive; default today). It writes
`reports\checkup-report-<time>.html`: devices out now with days out and
whether the student is on the roster; open exceptions; partly imported
devices still to sort out (`Get-OpenImportFollowUps`); devices Not collected
after a bulk swap, with the student from their last `Returned` row and the
roster grade and homeroom; devices out to
students not on the roster; and record problems. For the chosen dates it also
lists exceptions recorded, reprints, and voids/untags. It changes nothing.

## Errors and locked files

If something goes wrong in the middle of an action, the station no longer shows
the .NET "Unhandled exception" box. It shows a red **SOMETHING WENT WRONG**
banner and appends the details (time, message, script line and stack) to
`errors.log` beside `assignments.csv`.

Writes to `assignments.csv` and `issues.csv` retry for about 3 seconds if the
file is locked (Excel, a sync client, a backup copy), then fail with a plain
message and save nothing. Each action is saved before the station changes its
own state:

* **Tagging** - the Assigned row is written before the asset ID is used up. If
  the write fails the banner says **LABEL PRINTED BUT NOT SAVED**; throw that
  label away and scan again, and the same asset ID prints.
* **Reassign** - the Void and Assigned rows are written together in one write,
  so a pairing is never half-changed. If the corrected label printed but the
  save failed, the window says so; click Reassign again with printing unticked.
* **Replacement label** - the Assigned row (for an unused pool ID) and the
  Reprint row are written together, before the ID leaves the list. On an
  Avery sheet, a label queued for a save that failed is taken off the sheet.
* **Untag** - the Void row is written first. If it can't be saved, nothing
  changes, not even the hand-out. If the device was handed out and only its
  check-in can't be saved, the banner says so: check it in by hand.

Files the station rewrites whole - `config.json`, `asset_ids.csv`,
`students.csv`, `carts.csv`, `avery-queue.csv` and the saved copy of Google's
list - are written to a `.tmp` file first and then swapped in, so a crash or a
full disk never leaves one half-written.

If the station can't start at all (a broken `config.json`, a missing file in
`lib\`), it says why in a message box. `Run.cmd` hides its console window, so
it no longer waits on an invisible "Press any key".

## Duplicate protection

Scanning a serial that is already tagged shows an amber **ALREADY TAGGED**
banner naming the existing asset ID, and **nothing is printed and no asset ID is
consumed**. It works whether the scanner sends the bare serial or a prefixed
form like `S/N: 5CG1234ABC`.

**Box QR codes.** HP boxes carry a QR code holding a GS1 Digital Link, e.g.
`https://hpsmart.com/QRC/I0B/01/00199251611490/21/CND6201G0W?240=...`. The
serial is the part after `/21/` (GS1 application identifier 21), and that is
what the station uses; the GTIN after `/01/` is ignored. The plain element
string form `(01)00199251611490(21)CND6201G0W(240)...` is read the same way. A
link without `/21/` is left as it is and refused by `SerialPattern`. Because the
QR code only ever yields the serial, it is the safest barcode on an HP box to
scan.

### Asset tags scanned as serials

An asset ID such as `33917` also matches `SerialPattern`, so before the guard
a printed asset tag scanned at the station was taken for a new device and got
the next asset ID. Now every scan is first compared with the station's own asset
IDs (the pool and anything tagged, case-insensitive), before any other check:

- **on a device**: amber **ASSET TAG SCANNED** naming the serial it is on; that
  row is selected, so **Reprint a label...** makes a new copy. Either barcode on
  a label therefore leads to its record.
- **still in the pool**: red **ASSET TAG, NOT A SERIAL**.
- Neither prints, writes to the log, or consumes an ID.

The serial boxes in **Reassign** and **Reprint a label** refuse an asset ID
the same way. The trade-off: a real serial that exactly equals one of your asset
IDs would be read as the asset tag, everywhere. To tag such a device, take that
ID out of the asset ID list (it can't be used on two things anyway) and scan
again.

This is checked automatically by `-UiTest`, which scans a serial, re-scans it
both ways, scans a tagged and an unused asset ID, and asserts the queue length
and next ID are unchanged.

## Students

Which student has which device. Kept apart from `assignments.csv`: handing a
device out or taking it back never touches the asset ID / serial record.

**Scan modes.** Three buttons at the top left choose what a scan does, so bulk
work needs no clicks per scan and the station never has to guess:

| Mode | Scan box | A scan of... | Does |
| --- | --- | --- | --- |
| **Tag devices** | white | a new serial | Tags and prints (as always) |
| | | a tagged device (asset tag or serial) | Shows it; banner buttons **Student label** + **Check in...** if a student has it, else **Hand out...** |
| | | a student card | **STUDENT CARD** warning, nothing done |
| **Hand out** | blue | a student card | Holds that student |
| | | a card of a student who has a device | **ALREADY HAS A DEVICE**: held for a swap; banner buttons for that device |
| | | a different device, held student has one | Yes/No: check theirs in and hand out this one (`returned: swapped for 33950`) |
| | | a tagged device, student held | Hands it out (**HANDED OUT**); the hold ends |
| | | a tagged device, nobody held | **SCAN THE STUDENT FIRST**, with the banner buttons |
| | | a new box / anything untagged | **NOT A TAGGED DEVICE** / **NOT TAGGED YET**: refused, nothing printed, still holding |
| **Check in** | purple | a device a student has | Holds the device (**RETURNING 33917**); the holder is not named |
| | | then a student card / typed ID or name | The holder: checked in (**CHECKED IN**, "Verified: ..."). Anyone else: **WRONG STUDENT**, nothing changed, still holding, banner buttons **Exception: check in** / **Cancel** |
| | | then something not in the roster | **STUDENT NOT FOUND** / **NO SUCH STUDENT**, with the same two buttons |
| | | a student card with no device held | **SCAN THE DEVICE FIRST** |
| | | a device nobody has | **NOT CHECKED OUT**, nothing changed |

Devices can be scanned or typed by asset tag or serial in every mode. The held
device is let go after `StudentHoldSeconds` (**CHECK-IN EXPIRED**) or on
**Esc**.

**Exceptions.** **Exception: check in** writes a `Returned` row whose Notes is
`EXCEPTION: returned by <who>; checked out to <name> (<id>)` (plus the batch /
PO). Any asset whose latest `Returned` row is an exception is flagged
(`$script:FlaggedAssets`, rebuilt from `issues.csv` at start-up): its row is
red and bold, Issued to shows the note, Find matches it, and Hand out's next
free device skips it. The flag clears when the device is handed out again.
Every other way in - the **Check in...** banner button, the right-click
**Check in (verify the student)...** and **Check in...** in Students... -
calls `Start-VerifiedCheckIn`: it switches to Check in mode with that device
held, so the student is verified (or an exception recorded) the same way.
Only **Untag**, **Void last** (an untouched tag, so never a device a student
has) and Hand out's swap prompt check in without a student.

**Spare, broken, decommissioned.** A checked-in device is a **Spare** by
default: any tagged device whose latest `issues.csv` row is `Returned`
(`$script:ReturnedAssets`). The Status column says Spare, Find matches
`spare`, and the counters show `Spares: N`. The **CHECKED IN** banner (and an
**EXCEPTION** check-in) offers **Broken...** and **Decommission...**; the same
are on the row's right-click menu and in the device window, with **Back in
service as a spare...** to undo. Each asks for a note (`Read-Reason`) and
appends a row to `data\device-status.csv`:

| Column | |
| --- | --- |
| `AssetID`, `Serial` | The device. A status only applies while that asset ID is on that serial |
| `Status` | `Broken`, `Decommissioned`, `NotCollected` (bulk swap), or `Spare` (back in service / collected) |
| `TimestampUtc`, `Operator`, `Notes` | As above |

The last row per device wins (`$script:ConditionByAsset`). Broken rows are
amber, decommissioned grey; Issued to shows `Broken: <note>`. An out-of-service
device is refused by `Get-IssuePlan` (`out-of-service`, checked before the
student, so it's never offered as a swap either), skipped as the next free
device, and counted as **Out of service** in the counters and the assignment
report. Only a device nobody has can be marked. The file is backed up with the
others. **Export CSV** is unchanged.

`NotCollected` is kept in `$script:ConditionByAsset` too (`$script:ConditionStatuses`;
`$script:OutOfService` is still just Broken and Decommissioned), so it is never
a spare or the next free device and `Get-IssuePlan` refuses it. It shows as
*Not collected* (`Get-ConditionLabel`) on a teal row and is counted
separately as **Not collected** in the counters and the assignment report.
`Test-NotCollected` tests for it. Setting `Spare` on it reports **COLLECTED**.

The mode is not saved: the station always starts in **Hand out**
(`$script:StartMode`; the UI self-tests set Tag), so it can never wake up
checking devices in and tagging is a deliberate choice. Switching mode drops a
held student.

**Tag new devices** is the quieter button at the far right of the top row
(`$script:ModeButtons` still lists Tag first). Its list is new devices only
(`Get-ListIds`): the pool in its order, without the outside IDs (older-list
devices) and without tagged devices whose serial is in the saved Google list
(`Get-EnrolledSerials`, re-read only when `google-devices.csv` changes).
Hand out and Check in list everything, as before. `Set-ScanMode` rebuilds the
list when it switches to or from Tag; leaving Manage rebuilds it too, so a
fresh Refresh from Google takes enrolled devices off at once. Import existing
devices and Add an existing device switch Tag to Hand out (quietly) so the
devices just added are listed; scanning old-list serials and labels in Tag
still links them as before.

The top rows show only what fits the mode (`Update-TopRowBoxes`): Serial must
contain in Tag; School, **Student label** and Bulk swap in Hand out; Bulk return
in Check in; **OUs...** and **Update Google** in Hand out and Check in; Batch /
PO in all three; none of them in Manage. The Student label
box is the saved `PrintStudentLabel` setting (the Setup menu item, synced by
`Set-StudentLabelPrinting`), so it is never amber. In Tag the idle banner is a
plain **Ready**.

**Typing a student.** In Hand out the scan box also takes a typed student ID
or the start of a name. As you type, roster entries drop down (WinForms
autocomplete, `Suggest` mode only, never `Append`, so a fast scanner's text is
never extended): each student appears as `Jane Doe (100234)`, once for each
later name as `Doe, Jane (100234)`, and as `100234  Jane Doe`, so first name,
last name and ID all match from the start. On Enter, `Resolve-StudentText`
takes the ID out of a picked suggestion, or matches the start of a first or
last name (case-insensitive, at least 2 letters). One fit holds that student;
several give **WHICH STUDENT?** with the text left in the box; none gives
**NO SUCH STUDENT**. Text containing a digit is never matched by name, so
asset tags and serials can't be mistaken for one. Check in suggests the same
names, for the student returning a device. Tag devices has no suggestions.

**One device per student**, everywhere (scan box, Students..., right-click):
`Get-IssuePlan` returns `has-device` when the student has any device, checked
before `held`. In the scan box and the Students window that becomes a swap:
`Invoke-HandOutDevice` (and the Students window's **Swap...** button) asks
(`Read-SwapAnswer`, title "Student already has a device"), checks their
device(s) in with the note `returned: swapped for <new>`, then re-plans - so a
new device that another student holds still asks its own question. The
Students window's student box suggests names like the scan box
(`Get-StudentSuggestions`) and resolves typed names with `Resolve-StudentText`.

**Next free device.** In Hand out the list's blue row (bold, and selected) is
the first device in list order that is tagged and not handed out, instead of
the next asset ID; the banner names it ("Next free device: 33930") on entering
Hand out and after each hand-out, and **Jump to next** goes to it. It moves on
as devices go out and come back.

If another student has the scanned device: a Yes/No prompt
(default No) to check it in from them and hand it to the held student; the log
gets a Returned row then an Issued row. The hold also ends on **Esc** or after
`StudentHoldSeconds` (default 120). A scan after it ran out does nothing and
says **STUDENT HOLD EXPIRED**, because the device in hand is probably not that
student's.

Order of checks in Tag devices: asset tag → student ID → unknown student →
`SerialPattern` → Serial must contain → already tagged → new tag.

*Unknown student*: a card for a student the roster lacks would otherwise pass
`SerialPattern` (six digits do) and be **tagged as a device**. So at import the
station learns the roster's ID shape: when at least 90% of IDs (and at least
5) are digits of one length, a scan of exactly that shape that is not in the
roster and not a known serial gets a red **UNKNOWN STUDENT**: nothing printed,
no ID used. A scan containing the Serial must contain characters is exempt, so
a delivery whose serials happen to look like student IDs can still be tagged. A student ID
that is also an asset ID therefore scans as the asset tag. The roster import
lists any such clashes; hand out to those students through **Students...**.

**Students...** hands out by typed or scanned student ID plus asset tag or
serial, shows who has a device (device only) or what a student has (student
only), starts a verified check-in (**Check in...** closes it and hands over to
Check in mode), and reprints the student label (**Student label**). The list's
right-click menu has **Hand out to a student...**, **Check in (verify the
student)...** and **Print student label**. In this window a device another student has
must be checked in first. **Untag** and **Void last** check the device in first.

**Device window.** Double-clicking a tagged row (or right-click → **Device
and its students...**) opens `Show-DeviceDialog`: the record (serial, tagged
time), who has it now, and `Get-DeviceHistory` - one row per hand-out from
`issues.csv`, newest first, with handed-out and checked-in times in local time
(`Format-LocalTime`), the operator's notes, and exceptions in red. If the
device is free, **Hand out to** takes a student ID or name start with the
same suggestions as the scan box; `Invoke-DeviceHandOut` previews (`-WhatIf`)
on every keystroke and hands out through `Get-IssuePlan` / `Invoke-Issue`, so
one-device-per-student applies. If it is out, **Check in...** goes to the
verified check-in and **Student label** reprints.

The mode buttons ignore a click on the mode already selected: WinForms raises
Click when a RadioButton gets focus without the mouse (the window coming back
to the front), which used to re-enter the mode and drop a held student.

**Roster.** **Import roster...** reads CSV or Excel. It guesses the columns
(`Student ID`/`Student Number`/`ID`…, and either a full-name column or
`First Name` + `Last Name`), shows them for confirmation with a preview of the
first row, and writes `students.csv` (`StudentID,Name,Grade,Homeroom,Email`),
replacing the old roster. Grade, homeroom and email are optional columns
(guessed from `Grade`, `Homeroom Teacher`, `Email` and the like); an older
two-column `students.csv` still loads. They are held in `$script:RosterInfo`
(`Get-StudentInfo`, `Format-StudentInfo`, `Get-GradeSortKey`: IT, PK3/EE3,
PK4/EE4, K, 1-12) and shown in the Hand out banners and the Students window.
Repeated IDs keep the first; rows without an ID are skipped. Before
writing, it shows what it found and asks to confirm (see
[Safeguards](#safeguards)).

**Sync students from Google** (File menu, `Invoke-GoogleStudentSync`) is the
other way to fill `students.csv`. `Get-GoogleStudentList` lists users under
each school's top OU in `schools.csv` (`users.list`,
`query=orgUnitPath='<top>'`, which includes sub-OUs; paged by 500). A user is
a student when the email is `<student ID>@<student domain>` and it isn't
suspended; the ID is the part before `@`. By default a student ID here is
digits only, so staff accounts in a student OU are left out; a district with
IDs like `S12345` sets `GoogleStudentIdPattern` in `config.json` (e.g.
`^S\\d+$`). `Get-GoogleStudentSyncPlan` turns
them into rows (Grade from the OU via `schools.csv`, else the OU name, e.g.
`9th Grade` -> `9`; Homeroom carried over from the current list) and runs them
through `Get-RosterImportPlan -OuColumn OU`, so the file gains an `OU` column
and the same checks are shown (`Get-RosterPlanNotes`, shared with the roster
import). Saving is `Save-Roster`. A list with an `OU` column sets
`$script:RosterFromGoogle` and `RosterInfo[id].Ou`.

The sync never touches `issues.csv`: who has a device only changes through a
tech's hand-out or check-in. A holder missing from Google is listed and keeps
the device.

**Student barcode sheets** (Reports menu, `Export-StudentSheets`). Writes
`reports\student-sheets-<time>.html`: per homeroom (youngest grade first) or
per grade or one list (`Get-StudentSheetGroups`), sorted by last name, filtered
by grade, by homeroom (`-Homerooms`) and by everyone / without a device / with
a device. `-Layout List`: each row has a tick box, name, grade, a Code 128
barcode of the student ID as inline SVG sized in inches (`Get-BarcodeSvg`,
0.015 in modules, 10-module quiet zones, using `Get-Code128Modules` from the
Avery engine), the device the student has, and a blank for the new asset ID.
`-Layout Cards`: a CSS grid of 2.5 x 1.25 in cut-apart cards, three across
(24 to a letter page), with name, grade and homeroom, barcode and ID. Print at
100%; the browser's Save as PDF makes a PDF. The window
(`Show-StudentSheetsDialog`, `-Test` for the self-test) has Select all /
Unselect all under the Grades and Homerooms lists; the homerooms list is
rebuilt from the grades ticked, and remembers ones unticked.

**Bulk swap** (Setup menu or the *Bulk swap* box beside Find, `$script:BulkSwap`, never saved). In Hand out, a
student who already has a device gets the scanned one without the
`Read-SwapAnswer` question: their old device gets a `Returned` row noted
`returned on the record: replaced by <new> in a bulk hand-out (old device not
collected yet)` and a `device-status.csv` row `NotCollected` noted
`from <name> (<id>), replaced by <new>` - not a Spare. The blue STUDENT banner
replaces ALREADY HAS A DEVICE and the prompt shows `BULK SWAP ON`. A device
held by another student still asks. A normal swap also checks in by record,
not by scanning the old device; only Check in compares the device with its
student. Turning bulk swap on also opens the live hand-out list.

**Bulk boxes.** `chkBulkSwap` and `chkBulkReturn` (`New-BulkBox`, `16-Menus.ps1`)
sit right of Find (`lblMatch` is narrower to make room). `AutoCheck` is off:
a click flips the menu item, whose `CheckedChanged` does the work, and
`Sync-BulkBox` keeps the box ticked and amber while on.

**Today's hand-outs (live)** (Reports menu, Ctrl+H; `Show-LiveHandOuts`,
`15-StudentWindows.ps1`). A modeless, TopMost window docked top-right
(`$script:LiveForm`, *Keep on top* box) that lists every `Issued` row from
today's local date, newest first, so the top row matches the student label
that just printed: #, time, student, grade, homeroom, asset ID, serial,
Label, Replaced, Now. `Get-TodayHandOuts` (`04-Devices.ps1`) rebuilds it from
`issues.csv`: Replaced comes from `Returned` notes `replaced by <new> in a bulk
hand-out` / `returned: swapped for <new>`; Now is `has it`, `checked in`, or
`UNDONE` (note `hand-out undone*`). Label (`printed` / `DRY RUN` / `FAILED` /
`reprinted`) is only known for this session (`$script:LabelLog`, set by
`Invoke-Issue` and `Invoke-StudentLabelReprint`). `Invoke-Issue`,
`Invoke-Return` and reprints call `Update-LiveHandOuts`. Right-click: *Print
this student label again*. Clicking it hands focus back to the scan box.

**Bulk return** (Setup menu or the *Bulk return* box, `$script:BulkReturn`, never saved). Turning it on
switches to Check in; the prompt shows `BULK RETURN`, and
`Invoke-CheckInScan` hands every scan to `Invoke-BulkReturnScan`, which needs
no student: NotCollected -> `Set-DeviceCondition Spare` noted `collected in
bulk return` (**COLLECTED**); still issued -> `Invoke-Return` noted `bulk
return: student not scanned`, unless it was issued today (local date), which is
refused (**HANDED OUT TODAY**) as probably a new device in the wrong pile;
anything else changes nothing. Both successes offer Broken... /
Decommission.... `$script:BulkReturnCount` counts the session's check-ins for
the banners.

**Undo a hand-out** (`Get-HandOutUndo`, `Invoke-UndoHandOut` in
`04-Devices.ps1`; `Show-HandOutActions`, `Invoke-HandOutUndoAction`,
`Invoke-UndoLastHandOut` in `12-Scanning.ps1`). Only a device that is out now,
and not if its Issued row is an import's (Undo last import does those). It
writes a Returned row (`hand-out undone[: <reason>]`), then reverses what the
hand-out did, found from issues.csv: the student's devices whose last row is a
Returned noted `returned: swapped for <asset>` or `...replaced by <asset> in a
bulk hand-out...` are handed back (a NotCollected one gets a Spare row `swap
undone` first; Issued rows noted `swap undone`), and if the row before its
Issued is a Returned noted `handed to <name> (<id>)` the device goes back to
that student when they have no other device. Banner **Undo** after HANDED OUT
in Hand out (`$script:HandOutUndoStack` for **Fix > Undo last hand-out**), and
*Undo this hand-out...* (asks a reason) on the device window's history
right-click for the current holder.

**Hand back** (`Get-HandBackPlan`, `Invoke-HandBack` in `04-Devices.ps1`;
device window history right-click, `$syncHistMenu`). Gives a device back to a
student in its history: refused while it is out, Broken/Decommissioned, Not
collected from someone else, or the student is off the roster. Checks in
whatever the student has now (`returned: <asset> handed back instead`), clears
NotCollected with a Spare row `handed back to <name> (<id>)` when it is from
that student, then `Invoke-Issue` noted `handed back` (student label per
`PrintStudentLabel`). Asks first (`Read-SwapAnswer`).

**Undo / void a check-in** (`Get-ReturnUndo`, `Invoke-UndoReturn` in
`04-Devices.ps1`; `Invoke-ReturnUndoAction`, `Request-VoidReturn`,
`Invoke-UndoLastReturn` in `12-Scanning.ps1`). Logs stay add-only, so a
check-in is undone by writing the opposite row: an `Issued` row back to the
student from the last `Returned` row (notes `check-in undone: <reason>; it was
checked in <time>`), or, for a NotCollected device collected (last two
`device-status.csv` rows NotCollected then Spare, newer than its last issues
row), a `NotCollected` row with the original note. Only the device's last
check-in, and refused (`Why`) when it is out again, the student has another
device, it is in a condition since, or the Returned row came from Undo last
import. `Show-ReturnActions -Just` (every check-in path) puts **Undo** first
on the banner and pushes the asset on `$script:ReturnUndoStack` for **Fix >
Undo last check-in**; without `-Just` (NOT CHECKED OUT / ALREADY IN) it offers
**Void check-in...** when possible, which asks a reason (`Read-Reason`). Also on
the row's right-click menu (*Void its last check-in...*) and **Fix > Void a
check-in...** (selected row). The banner holds up to three buttons
(`Set-BannerActions` packs three tighter). The record check sees an ordinary
Returned -> Issued pair.

**Student label.** With *Print a student label when handing out* ticked (in
Students..., or **Setup > Print a student label with every hand-out**; both go
through `Set-StudentLabelPrinting`, saved as `PrintStudentLabel`), each
hand-out - Hand out mode, bulk swap, the Students and device windows, Hand
back - also prints (the Hand out prompt shows `LABELS PRINT` on its second
line). Turning on bulk swap while it is off asks whether to turn it on
(`Read-SwapAnswer`). It prints
`StudentLabelTemplate`, by default `templates\Brother\student-label.lbx`:
2.25 in (57 mm) long, everything centred: the name in bold (made smaller to
fit, never cropped), the student ID as a Code 128 barcode (bare value), and
the number (`1000234`) underneath. No asset ID. A barcode's width depends on its data,
so `Set-BarcodeCentred` re-centres `StudentIDBarcode` under `StudentName` at
print time. Scanning that barcode in Hand out or Check in works like their
card. Objects the station fills, if the
design has them: `StudentName`, `StudentID` (the bare number), `AssetID`
(as `Asset …`), and `StudentIDBarcode` / `AssetIDBarcode` (bare values).
Brother only, on the active label's printer. A student label that fails to
print doesn't undo the hand-out; the banner turns amber and says so. Reprint
it any time from the banner button, the right-click menu or Students...

**Reports.** The report has an *Issued to* column, a *With students* count, and
a *Handed out and checked in* history, newest first. **Export CSV** is unchanged:
two columns, serial and asset number.

**Privacy.** `issues.csv` holds student names and IDs, and it is backed up like
`assignments.csv`, including to `BackupFolder`. So is the roster
(`students.csv`; see [Backups](#backups)). If that is a personal Google Drive,
check that your district allows student records there; a district shared drive
is the safer home. `google-signin.dat` is never backed up.

### Schools: staging, location and OU

In Tag new devices, **Stage for school** (`$cboSchool`, under Batch / PO,
shown only in Tag by `Update-TopRowBoxes`) is the school the devices being
tagged are going to. Pick a school or type any text, then Enter; the cursor
goes back to the scan box. It is saved as `StageSchool` in `config.json`
(`Set-StageSchool`). Hand out and Check in have no School box.

Each new tag with a school picked writes a row to `data\device-staging.csv`
(`Set-DeviceStaging`, called from the tagging path in `14-Tagging.ps1`):
`AssetID,Serial,School,TimestampUtc,Operator`. The last row per device wins; a
blank School unstages it. Right-click > **Stage for school...** on the list
(`Invoke-StageDevices`, `Show-StagePicker`) stages or unstages the selected
devices. `Initialize-Staging` reads the file into `$script:StagedByAsset`.

- `Test-StagingCurrent`: staged, and no `device-places.csv` row since (the
  staging's timestamp is newer than the last place's).
- `Get-DeviceSchool`: the staged school while current; else the last place's
  school (or location); else the staged school; else ''.

`schools.csv`, beside the script (`SchoolsCsv` in `config.json`), lists the
schools and their Google Admin OUs, one row per OU:

```
School,Grade,OU
Fisher Elementary,,/Users and Groups/Students/Fisher Elementary
Fisher Elementary,2,/Users and Groups/Students/Fisher Elementary/2nd. Grade
```

A blank Grade is the school's top-level OU, where spares go. Grades are
compared by `ConvertTo-GradeKey`, so `02`, `2`, `2nd` and `Grade 2` are the
same grade, and `K`, `KG` and `Kindergarten` are K. The shipped file has every
school with student OUs in Google Workspace - AMHS, Bennington, Fisher, MAUHS,
MAUMS, Molly Stark, Monument, Pownal, Shaftsbury and Woodford - taken from a
Google Admin device export (Dec 2026). Grade rows are the `Grade K` and
`<n>th. Grade` OUs that had devices in that export; MAUHS (carts and racks) and
MAUMS (teams, not grades) have their top-level OU only, and programs (After
School, EarlyEd, On Point) are left out. An OU with no devices in the export
isn't in it. The test suites use only the AMHS and Fisher rows. Once the station is linked to Google, the full OU list can come
from the Admin SDK (`orgunits.list`) instead. An OU that doesn't start with `/`
is skipped, and Hand out's banner says which row.

Every `Issued` and `Returned` row in `issues.csv` also writes a row to
`data\device-places.csv` (`Add-IssueRow` -> `Add-PlaceRow`):
`AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator`.

- **Issued:** Location is the device's school (`Get-DeviceSchool`, passed to
  `Get-HandOutPlace`); with none, the school whose top-level or grade OU holds
  the student's Google account OU (`Find-SchoolByOu`). OU is the student's
  Google account OU when the list was synced from Google
  (`RosterInfo[id].Ou`); the banner turns amber (`Warn`) when that OU isn't
  under the device's school's top OU (`Test-OuUnder`), or there is no school.
  Otherwise the OU is the student's grade OU at that school from
  `schools.csv`. No school, a location that isn't in `schools.csv`, or a grade
  with no OU: the OU is blank, and the banner turns amber and says why. The
  hand-out itself goes ahead.
- **Returned:** StudentID blank; the school the device was last handed out at
  (or, with none recorded, its staged school), with its top-level OU
  (`Get-ReturnPlace`). Undoing a check-in goes back to that school's grade OU.

Nothing is sent by itself. The last row per device is what its Google record
should say (location, OU, and the student ID as the annotated user); Update
Google (below) sends it, one device at a time. It holds student IDs but no names. With
no `schools.csv` and no school for the device, none of this shows.

## Google Admin (look-up and Update Google)

**Setup > Google Admin (look up or update a Chromebook)...**, or right-click a row >
**Look up in Google Admin...**, finds a Chromebook in Google Admin by serial
(or by asset tag, through the station's own serial for it) and shows its
status, model, OU, asset ID, location, user, enrollment and last sync. A
device tagged here gets its asset ID compared with the station's.

The scopes are `openid email`, `admin.directory.device.chromeos`,
`admin.directory.user.readonly` and `admin.directory.orgunit`, used only by
`New-GoogleOrgUnit` (New OU... in the cart window) to add a new, empty OU;
nothing changes a user, a group, or an OU that exists. A sign-in without the
OU scope still works and says "sign in again to create OUs". A
sign-in saved with fewer scopes still looks up; Update Google and the student
look-ups say to sign in again (`Test-GoogleCanWrite`,
`Test-GoogleCanReadUsers` check the saved scope).

**Students' accounts:** `Get-GoogleStudent` reads `users/<id>@<domain>`
(`projection=basic`, fields `primaryEmail,name(fullName),orgUnitPath,suspended`);
the domain is `StudentEmailDomain` in `config.json`, else the signed-in
account's. Only the student ID goes to Google. Results are kept for the
session (`$script:GoogleStudentCache`); a 404 means no account.
`Get-StudentAccountOu` uses it, falling back to the synced list's OU.

**Sign-in** (`17-Google.ps1`) is OAuth for installed apps with PKCE:

1. The client file is `GoogleClientFile` in `config.json`, or else the first
   `data\client_secret*.json`. It must be a *Desktop app* client (a *web*
   client is refused with a message). It is read when needed, never copied,
   shown or logged.
2. Sign in opens the default browser on Google's sign-in page. The redirect
   comes back to a `TcpListener` on `127.0.0.1` at a random port, open only for
   that sign-in (5 minutes, Cancel stops it). The `state` must match.
3. The code is exchanged for tokens (`code_verifier` included). The refresh
   token is saved to `data\google-signin.dat`, encrypted with
   `ConvertFrom-SecureString` (DPAPI, this Windows user on this PC). The access
   token stays in memory and is refreshed when it runs out. An `invalid_grant`
   on refresh deletes the saved sign-in and asks for a new one.
4. Sign out revokes the refresh token at Google and deletes the file.

`google-signin.dat` is not in the backups: a copy would be useless elsewhere,
and the account can always sign in again.

**Look-up:** `GET .../customer/my_customer/devices/chromeos` with
`query=id:<serial>` (the Admin console's serial search), then the serial as
plain text if that finds nothing; only exact serial matches are shown. A 403
means the account lacks a Chrome device admin role or the app isn't trusted
(Security > API controls).

**Update Google** (one device, after a look-up of a device tagged here, and
only one Chromebook with that serial): `Get-GoogleUpdatePlan` builds one row
per field from the station's records, shown in a checked list beside
Google's current value:

| Field | Station value | Ticked |
|---|---|---|
| Asset ID | the station's asset ID | yes, unless Google has a different one |
| Location | last `device-places.csv` row's Location | yes |
| User | the holder in `issues.csv` (`$script:IssuedByAsset`, imported hand-outs included); blank (clear) if checked in | yes |
| OU | handed out: the student's Google account OU (`Get-StudentAccountOu`), else the row's OU; checked in: the row's OU (school top) | yes |

The User always comes from the station's own hand-outs, never from Google. A
`device-places.csv` row is only used when it agrees with `issues.csv`
(handed out or not), and not for a device that isn't handed out and was
staged since (`Test-StagingCurrent`). With no usable row, the location is the
staged school, ticked (for a hand-out with no school recorded, the note says
so), and a device not handed out also offers that school's top OU, ticked.
Clearing Google's user is offered unticked. Rows equal to Google
(case-sensitive) are grey and can't be ticked.

**Send to Google** (`Invoke-GoogleUpdate`): asset ID, location and user in one
`PATCH .../devices/chromeos/<deviceId>` (JSON); then, only if that worked, the
OU with `POST .../devices/chromeos/moveDevicesToOu?orgUnitPath=...` and
`{"deviceIds":[...]}`. It then reads the device back by its ID
(`Get-GoogleDeviceById`, `GET .../devices/chromeos/<deviceId>`) and checks
each field sent; a field that didn't stick is reported. Not through the
device search: that lags a few minutes behind a change, so it reported
changes that had worked as not made. The search is only the fallback. Each field goes to
`data\google-changes.csv`
(`TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator`),
which is backed up. A 403 means the admin role doesn't cover that OU, or the
sign-in is read-only.

Every request goes through `Invoke-GoogleRequest`; the `Google` test suite
replaces it, and its pretend browser answers the real loopback listener, so
the tests never reach Google.

## Manage (carts, batch actions, reports)

The **Manage** button in the top row (and right-click > **Manage this
device...**) switches the main window to Manage (`20-Manage.ps1`): day-to-day
Chromebook work, kept apart from tagging and labels. `New-ManageWindow` builds
the tabs once; `Initialize-ManageHost` moves them into `$pnlManage`, which
covers everything under the top row while `$script:ManageOn` is set
(`Enter-ManageMode` / `Exit-ManageMode`). The tagging boxes in the top row are
hidden meanwhile. `Reset-Input` puts the cursor in the open tab's box rather
than the hidden scan box, and only a real mouse click on a mode button leaves
Manage (a RadioButton raises Click when it merely gets focus). Four tabs:

- **Device**: the station's record beside Google's for one device, with
  Update Google..., Put in cart... / Take out of cart, Disable, Re-enable,
  Deprovision..., Wipe users and Reboot. A serial the station never tagged can
  still be disabled, re-enabled, deprovisioned, wiped or rebooted.
- **Carts**: the carts and their slots; New / Edit / Delete (the OU is a
  drop-down of the school's OUs, `New-OuCombo` / `Set-OuComboItems`, and can
  still be typed); scan devices in
  (next empty slot, or a chosen one; scanning `CART-<id>` picks the cart);
  Take out; Audit; Print labels.
- **Batch**: a scanned list (repeats dropped) and one action: Update Google,
  Move to an OU, Disable, Re-enable, Deprovision, Wipe users, Reboot, Put in a
  cart, Take out of carts. One result line per device: DONE, FAILED or SKIPPED.
- **Reports**: a copy of the Chromebook list, and reports from it; Export CSV
  and Send to Batch list.

Every question goes through `Confirm-ManageAction`, `Read-DeprovisionChoice`
and `Read-ManageCart`, which the `Manage` test suite replaces. Deprovision
needs a reason and the word `DEPROVISION` typed out; it can also mark the
devices Decommissioned at the station (not ones a student has).

### Carts (`18-Carts.ps1`)

| File | |
| --- | --- |
| `data\carts.csv` | `CartID,School,Name,OU,Slots`. The cart's barcode is `CART-<CartID>`. A blank OU means the school's top-level OU. |

The Carts tab lays itself out for its size (`Set-CartsLayout`, on the tab
page's Resize): two half-width columns, lists about half the height, never
smaller than the original 860 x 520 layout.

Putting a device in a cart (Carts tab, Device tab, `Invoke-CartBatch`) calls
`Invoke-CartGoogleSync` when Update Google is ticked: `Invoke-StationGoogleSync
-Kind Cart` sends the whole plan (`Get-GoogleCartPlan`: location, slot label
or student ID, cart OU). Failures go on the retry list; `Get-GoogleRetryKind`
gives a device in a cart `Cart`, so the retry sends the cart place too.

| `data\cart-log.csv` | `TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes`. Add-only; `Action` is `In` or `Out`, and the last row per device says where it is. |

Both are backed up. A device in a cart:

- is not a spare (`Test-SpareDevice`); the list shows **In cart** and the
  slot label (`<Cart name> #<slot>`);
- can still be handed out; checking it in puts it back in its cart
  (`Get-ReturnPlace` returns the cart's place, so `device-places.csv` records it);
- gets from Update Google (`Get-GoogleCartPlan`): location
  `<School> - <Cart name>`; user the slot label, or the student ID when it is
  handed out; OU the cart's, else the student's account OU when handed out,
  else the school's top-level OU.

`Get-CartAudit` compares scanned devices with the cart: present, missing (by
slot), in another cart, in no cart, not tagged. It changes nothing.
`Export-CartLabels` writes `data\reports\cart-<id>-labels-<stamp>.html`: the
cart barcode (`Get-BarcodeSvg`) and one label per slot.

### Google fleet calls (`19-Fleet.ps1`)

Each change reads the device from Google first (`Find-GoogleDevice`), never
the copy, and writes a row to `google-changes.csv` (`Field` `Status` or `OU`).

- **Disable / Re-enable / Deprovision** (`Invoke-GoogleStatusChange`):
  `POST .../customer/my_customer/devices/chromeos:batchChangeStatus` with
  `deviceIds` (50 at a time), `changeChromeOsDeviceStatusAction`
  (`CHANGE_CHROME_OS_DEVICE_STATUS_ACTION_DISABLE`, `_REENABLE`,
  `_DEPROVISION`) and, for deprovision, `deprovisionReason`
  (`DEPROVISION_REASON_RETIRING_DEVICE`, `_SAME_MODEL_REPLACEMENT`,
  `_DIFFERENT_MODEL_REPLACEMENT`, `_REPAIR_CENTER`, `_UPGRADE_TRANSFER`,
  `_NOT_REQUIRED`). Each device's result comes back in
  `changeChromeOsDeviceStatusResults`. Devices already in that state, or not in
  Google, are skipped before anything is sent. The old
  `chromeosdevices.action` call is deprecated and not used.
- **Wipe users / Reboot** (`Invoke-GoogleDeviceCommand`,
  `$script:GoogleDeviceCommands`): one
  `POST .../customer/my_customer/devices/chromeos/<deviceId>:issueCommand` per
  device with `{"commandType":"WIPE_USERS"}` or `"REBOOT"`; active devices
  only. Google queues it until the Chromebook is next online. The returned
  `commandId` goes in `google-changes.csv` (`Field` `Command`, `After` the
  command, `Result` `sent (command <id>)`). On the Device tab a look-up adds
  the last command this station sent and its state
  (`Get-GoogleLastCommand`: `GET .../chromeos/<deviceId>/commands/<id>`,
  `state` and `commandResult`). The sign-in's
  `admin.directory.device.chromeos` scope covers both. Remote powerwash is
  left out on purpose: a device not set to re-enroll falls out of management.
- **Move** (`Invoke-GoogleBulkMove`): `moveDevicesToOu`, 50 at a time.
- **Update Google for a list** (`Invoke-GoogleBulkUpdate`): `Get-GoogleUpdatePlan`
  per device, sending only the rows it ticks itself.
- **Carts for a list** (`Invoke-CartBatch`): station records only.

All of it needs the device-write scope the station already asks for; no new
scope.

**The copy of the Chromebook list** (`Update-GoogleDeviceCache`) reads
`devices/chromeos?projection=FULL&maxResults=300&includeChildOrgunits=true`
for each school's top-level OU and each cart OU (`Get-FleetOus`, nested ones
dropped; `orgUnitPath` without the leading `/`), paging with `pageToken`, and
asks only for `deviceId, serialNumber, status, model, orgUnitPath,
annotatedAssetId, annotatedLocation, annotatedUser, lastSync,
lastEnrollmentTime, osVersion, autoUpdateThrough, recentUsers(type,email)`.
No IP addresses, notes or usage. `recentUsers` becomes one `LastUser` column
(`Get-GoogleLastUser`: the first email, or "(personal account)"). It is saved
as `data\google-devices.csv` (its age is the file's time), not backed up, and
used for reports and the list's Google columns. `Set-GoogleCacheDevice` keeps
a row's `LastUser` when the device it writes came from a look-up without it.

**Reports** (`Get-FleetReport`, `$script:FleetReports`): `NotSynced` (N days),
`EndOfUpdates` (within N months), `NeedsUpdate` (what Update Google would
change; student OUs from the synced list only, so no call per student),
`NeedsAttention` (active devices in developer mode, with an update waiting
for a restart, past their last update, or not synced in N days; reads
`bootMode` and `osUpdateStatus.state`, which Google already reports, so no OU
setting changes), `NotTagged`, `NotInGoogle`, `Status` (disabled or deprovisioned, or
decommissioned/broken here but active in Google), `Carts`.
`Export-FleetReport` writes `data\exports\chromebooks-<report>-<stamp>.csv`.

## Existing devices (old list)

**File > Import existing devices...** (`Invoke-ImportOldList`) brings in a list
kept before the station - a Google Sheet downloaded as CSV, or Excel. A CSV is
read field by field (`Read-OldListFile`), so blank or repeated headings load as
`Column5`, `Name (2)`. Columns are guessed (`Find-OldListColumns`; Google
Admin's `serialNumber` / `annotatedAssetId` / `annotatedUser` included) and
confirmed. `Get-OldListPlan` changes nothing; its summary is shown with
**Import** / **Copy** / **Cancel**.

| Row has | Result |
| --- | --- |
| asset ID + serial | `Assigned` row, note `imported from <file> (row n) [import yyyyMMdd-HHmmss]`; the student gets an `Issued` row with the same note |
| serial only | `data\old-list.csv`. First Tag scan: **ON THE OLD LIST**, hold 120 s; scan again = normal tag; **It has a label...** = link to the typed asset ID (`old list: existing label typed in`), no print |
| asset ID only | `data\old-list.csv`, kept off the queue. Scan the label: **NOW SCAN ITS SERIAL**; the next scan links (`old list: serial scanned for its existing label`), no print |

Students are matched by roster ID, an email's first part as an ID, then by
name (`Doe, Jane`, `Jane Doe`, `jane.doe`; one match only). A repeated row
keeps the first; rows that disagree (one serial, two asset IDs) are all left
out. A device listed for two students is loaded with no hand-out. One device
per student applies. Rows already in the station count as "already" - running
the same file twice adds nothing. **A row whose asset ID is in the station's own
pool (`asset_ids.csv`, used or not) is skipped** - the pool is for new devices,
so an import never takes an ID from it or moves Next ID. Linking never sets
`LastAssetId`, so Void last can't push an outside ID into the pool.

**Add an existing device** (File menu, `Show-AddExistingDeviceDialog` in
`13-OldListWindows.ps1`; `Get-ExistingDevicePlan` and `Add-ExistingDevice` in
`03-OldList.ps1`). One device that already has an asset tag, without a file:
asset ID, serial and an optional student. It runs `Get-OldListPlan` on a
single synthetic row and `Invoke-OldListImport` with Source `hand entry <id>`,
so the records are those of an import (Assigned row `imported from hand entry
<id> (row 2) [import <id>]`, an Issued row if handed out, an imports.csv row)
and Undo last import takes it back. Unlike a file import it refuses instead of
half-loading: skipped rows, an unknown student or one who already has a
device stop it, so it never leaves a follow-up. The station's own unused IDs
are refused (Fix > Reprint a label... records those). Never prints. A typed
serial goes through `Confirm-TypedSerial`.

**Undo last import** (File menu, `Invoke-UndoLastImport`). Each import gets an
ID and a row in `data\imports.csv`
(`ImportId,Action,TimestampUtc,Operator,Source,Tagged,HandedOut,Waiting,Notes`,
add-only, backed up). `Get-LastImport` is the newest `Imported` row without an
`Undone` row. `Get-UndoImportPlan` (reads only) finds that import's `Assigned`
rows by the `[import ID]` mark and keeps any device that changed afterwards: a
later Assigned/Void for it, an `issues.csv` row at or after the import time that
isn't the import's own, or a `device-status.csv` row since. Its `old-list.csv`
entries (same Source and ImportedUtc) are removed only if still waiting.
`Invoke-UndoImport` backs up, then appends `Returned` rows (for the import's
hand-outs still out), `Void` rows (note `import undone [import ID]`), and
`undone: <ID>` rows in `old-list.csv`, which `Initialize-OldList` treats as
cancelling that entry; then an `Undone` row in `imports.csv`. Undo again to step
back one more import.

**Partly imported devices.** `Get-OldListPlan` gives each entry a `Problem`
(off the roster, listed for two students, student already has a device, or
waiting for a scan) and `NeedsHandOut`. The import writes those entries to
`data\import-followups.csv`
(`ImportId,Row,AssetID,Serial,StudentText,Kind,NeedsHandOut,Problem,Source,TimestampUtc`,
add-only, backed up; Kind `hand-out` or `link`). `Get-OpenImportFollowUps`
works out which still need a look: not if the import was undone, the device is
handed out, out of service, or untagged, or (for `link` with NeedsHandOut `no`)
linked. The check-up report lists them under *Partly imported - still to sort
out*, with a red card. In the list (`Get-DeviceFollowUp`, from the entries
`Initialize-ImportFollowUps` reads at load) they are lavender rows with status
**Check import** and `Import: <why>` in Issued to; an asset ID still waiting
for its serial shows the student the old list has it with first
(`Get-OldStudentText`: `Name (ID) - Import: <why>`, or `'<text>' (not on the
roster)`), and the search box matches that student. The student is looked up on
the roster again when the device is linked (`Get-OldStudent`), so one added to
the roster after the import is still handed the device. They are skipped as the next
free device and counted as **Check import** in the counters.

The list shows the pool, then outside IDs sorted (`Get-ListIds`): status
**Old list** (imported pairing), **Needs serial**, or **Check import** for an
imported device still to sort out (which includes every imported asset ID still
waiting for its serial). The counter adds
`Old list: N (+M waiting)`. **Export CSV** leaves out live pairings whose note
starts `imported from` (the asset system has them); `Count`/`Imported` in its
result. The record check doesn't flag imported or linked IDs as outside the
asset list. `old-list.csv` (`AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc`)
is add-only and backed up; whether an entry still waits is worked out from
`assignments.csv`.

## Workspace devices and Google on hand-out (`21-Workspace.ps1`)

Hand out and Check in work on Chromebooks already enrolled in Google Workspace,
not only on devices tagged or imported here.

- **The list.** `Get-ListOus` is the OUs picked with the button beside Find
  (`$btnOus`, saved as `DistributionOus` in `config.json`;
  `Set-DistributionOus` calls `Update-WorkspaceList`). `Get-ListIds` keeps
  only the station's own rows in those OUs (`Get-SchoolListFilter`,
  `Select-ListedStationRows`: a device not handed out whose staging is current
  by its staged school's top-level OU, whatever Google says; else the
  device's OU in the copy, else its last `PlaceByAsset` OU or school, else its
  staged school's top-level OU; a device none of these knows is kept, an
  asset ID with no device isn't; no filtering while Find has text), then
  appends
  `Get-WorkspaceListIds`: the Chromebooks of those OUs (children included,
  `Test-OuUnder`) in the saved copy `data\google-devices.csv` that the station
  doesn't have, plus any whose serial or asset ID contains the Find text (four
  characters or more). A row's ID is Google's asset ID, or the serial when
  Google has none or the ID is taken; `$script:WorkspaceRows` maps it to the
  record. `Update-RowContent`, `Set-RowStyle` and `Test-RowMatch` hand those
  rows to `Update-WorkspaceRow` / `Get-WorkspaceRowText`
  (`Test-ListedWorkspaceRow`). Google's
  `annotatedUser` is never shown or read into the station. The copy is indexed
  once per change (`Get-WorkspaceIndex`); `Set-GoogleCacheDevice` puts a live
  answer into it and keeps the file's date (the age of the last full read).
- **A scan.** A value that isn't a station device goes to
  `Invoke-WorkspaceScan`: `Find-WorkspaceDevice` looks in the copy, then
  (signed in) in Google (`Find-GoogleDevice`, then `Find-GoogleDeviceByAsset`,
  query `asset_id:`), whatever the OU. A hand-out then adds it
  (`Add-WorkspaceDevice`: an `Assigned` row noted `from Google Workspace (<OU>)`)
  and carries on in `Invoke-HandOutDevice`. Check in adds it as available.
- **Safeguards** (`Get-WorkspaceCheck`; `Get-StationDeviceCheck` for station
  devices, re-checked live when signed in): only `ACTIVE`; Google's asset ID
  must equal the station's, appear on one Chromebook only, and - for a device
  the station doesn't know - exist and not be one of the station's IDs;
  outside the listed OUs needs a Yes (`Read-SwapAnswer`). Refusals are logged
  in `data\google-exceptions.csv`.
- **Update Google** (`UpdateGoogleOnHandOut`, default on; the `Update Google`
  box and Setup menu item). After a hand-out, `Invoke-GoogleAfterScan` calls
  `Invoke-StationGoogleSync`, which reads the device live and sends the rows
  `Get-GoogleUpdatePlan` ticks (asset ID, location, user = student ID, OU)
  through `Invoke-GoogleUpdate`. A check-in (verified, exception, bulk return)
  sends only the cleared user (and a missing asset ID). A swapped-out device is
  not cleared until it is scanned in. A failure never undoes the hand-out: a
  `pending` row goes in `data\google-pending.csv` (`done` when it is sent later;
  the last row per device wins, `Get-GooglePending`).
- **Needs reconciling** (`Reconcile` in `$script:FleetReports`,
  `Get-ReconcileRows`): no asset ID in Google, asset IDs that disagree, scan
  refusals not in the copy, and the retry list. `Retry Google updates`
  (`Invoke-GooglePendingRetry`) resends with the station's current state.
- **Background retry** (`GoogleRetryMinutes`, default 5; 0 = off).
  `$script:GoogleRetryTimer` (16-Menus.ps1) ticks once a minute and calls
  `Invoke-GoogleRetryTick`: when the interval is up and `Test-StationIdle`
  (no scan for 60 s, no held student or device, empty scan box, no other
  window open), `Invoke-GooglePendingAutoRetry` takes up to 3 pending devices,
  least recently tried first. At start-up `Initialize-Ui` sets
  `$script:GoogleRetryStartupDue` and makes the first tick 5 s away: that go
  skips the interval and takes up to `$script:GoogleRetryStartupMax` (20).
  Each is looked up read-only (`Find-GoogleDevice`);
  only a device Google has (exactly one match) goes through
  `Invoke-StationGoogleSync -Found`, so a not-yet-enrolled device writes no
  rows. Needs `UpdateGoogleOnHandOut`, a sign-in with write scope, and Google
  reachable; unlike the manual retry it leaves `GoogleDownUntil` alone. A
  device Google refuses waits an hour (`$script:GoogleRetryNext`). The banner
  shows **GOOGLE CAUGHT UP** (idle colour, no sound) only if it was idle.

The `-UiTest` sandbox starts with `UpdateGoogleOnHandOut` off and no OUs; the
`Workspace` suite turns them on with Google replaced.

### Rows built once

`Build-PoolView -Reuse` (Find, leaving Manage) shows rows already built
(`$script:RowCache`), keyed on the mode, the picked OUs, whether Find has text,
and the write times of the files that decide which devices are listed
(`Get-RowCacheSig`). Every other change to a row must go through
`Update-RowContent`, which updates every copy of the row (`Get-RowItems`: the
one shown, and those kept for the list with and without Find text, so
clearing Find never shows an old one) and drops the row's Find text
(`$script:HayCache`). A plain `Build-PoolView` starts afresh; after a scan,
reassign, untag or label replacement with Find text, `Build-PoolView -KeepHay`
keeps the Find text of every row the change didn't touch, except Google rows.
`Get-NextFreeDevice` walks `$script:ListIds`, the list as last built.

### Sorting the list

A click on a column header sorts by it and a second click reverses it
(`Set-PoolSort`, `$script:PoolSort`). The comparer is C#
(`AssetTagger.ListSorter` in 08b-Theme.ps1, so 7,000 rows sort fast): it
reads numbers, the station's time formats (words first, so "Sent ..." and
"Waiting since ..." group), blanks last, and ties keep the # order.
`Build-PoolView` removes the sorter while it adds rows and sorts once at the
end. A ListView sorts only once it has a window handle, so the tests create
the handle first.

### The list's Google columns

In Hand out and Check in, `Update-PoolColumns` (10-MainWindow.ps1, called by
`Set-ScanMode`) renames column 4 from `Tagged (UTC)` to `Google updated` and
opens columns 6 and 7, `Last sign-in (Google)` and `Last sync (Google)`
(width 0 in Tag). `Update-RowContent` fills them:

- `Get-GoogleUpdatedText`: `Waiting since <time>` when on the retry list
  (`Get-GooglePending`, now cached on the file's time and length), else
  `Sent|Matched <time>` from `Get-GoogleSentIndex` - the last `sent*` or
  `matched` row per asset ID in `google-changes.csv`, kept current by
  `Write-GoogleChange`. `Invoke-StationGoogleSync` writes a `Match` /
  `matched` row when Google already matched. Times by `Format-ShortTime`.
- `Get-GoogleCopyCells (Get-GoogleCopyBySerial <serial>)`: `LastUser` and
  `LastSync` from the saved copy (`Get-WorkspaceIndex`, now checked with
  `[IO.File]` calls since it runs per row). Workspace rows use their own copy
  record. Issued to stays the station's record.
- Rows are refreshed after each sync (`Update-GoogleRows`).

## Recycle Chromebooks (`22-Recycle.ps1`)

File > Recycle Chromebooks... (`Show-RecycleWindow`, `-Test` for the suite).

- **Look-up**: each scanned or pasted value goes through `Resolve-ManageTarget`
  and `Get-RecycleRow`: `Get-LiveGoogleDevice` (search by serial; for a value
  the station didn't tag, then by Google's asset ID with
  `Find-GoogleDeviceByAsset`, after which the target carries the device's
  serial and asset ID - Batch gets the same), then
  `Get-GoogleRecycleDetail` (by device ID, `projection=FULL`, fields `notes,
  recentUsers, activeTimeRanges`): last user = first `recentUsers` email
  ("(personal account)" for an unmanaged one), last used = latest
  `activeTimeRanges.date`. Shown only, never written to a file. Rows Google
  doesn't have are red and can't be ticked (`ItemCheck`).
- **Recycle** (`Invoke-RecycleDevices -Action Disable|Deprovision -Reason
  -Comment -Decommission`): `Invoke-GoogleStatusChange`, then for every device
  now in the target state (done, or skipped as already there)
  `Add-GoogleRecycleNote`: reads `notes` fresh, `Join-GoogleNotes` adds
  `Get-RecycleNoteLine` ("yyyy-MM-dd Recycled (deprovisioned, <reason>):
  <comment>") on a new line, oldest lines dropped past 500 characters, PATCH
  `notes`; a `Notes` row in `google-changes.csv`. Then
  `Set-DecommissionedAfterDeprovision -Note` (skips handed-out devices). A
  comment is required. Never issues a command, so nothing is wiped.
- **Questions**: Disable uses `Confirm-ManageAction`; Deprovision uses
  `Read-TypedConfirm` (type DEPROVISION). The reason defaults to "Replaced by
  the same model". The `Recycle` suite replaces both and Google.

## Folder layout

```
asset-tagger\
  Run-32bit.cmd, Run.cmd, Self-Test.cmd   launchers
  Demo.cmd                                the station on the demo records (see Demo)
  demo\data\  made-up records for the demo; the only data in git
  Scan-And-Print.ps1                      the station: start-up, then loads lib\station\
  config.json, Help.html, README.md
  schools.csv                             schools and their Google Admin OUs (Stage for school)
  station.ico                             the window and shortcut icon
  data\       asset_ids.csv, assignments.csv, students.csv, issues.csv, old-list.csv,
              device-status.csv, imports.csv, import-followups.csv, device-places.csv,
              device-staging.csv,
              client_secret_*.json (Google), google-signin.dat (encrypted), google-changes.csv,
              carts.csv, cart-log.csv, google-devices.csv (Manage),
              google-pending.csv, google-exceptions.csv (Workspace devices),
              avery-queue.csv (Avery labels waiting for a sheet),
              records-reviewed.txt, errors.log, station.lock,
              backups\, reports\, exports\
  lib\        Avery-Engine.ps1, Dymo-Engine.ps1, Avery-Designer.ps1,
              Label-Preview.ps1, avery-layouts.json (dot-sourced by the station)
  lib\station\  the station's own code, in parts (see Code layout)
  tools\      List-TemplateObjects.ps1, New-AveryCalibration.ps1,
              Install-Shortcut.ps1, New-DemoData.ps1, Start-Demo.ps1 (run by hand)
  templates\  Brother\, DYMO\ design files
  enroll-stick\  a Raspberry Pi Pico that presses Ctrl+Alt+E to enroll Chromebooks;
                its own README.md (not part of the station)
  archive\    old config.json copies and test leftovers; nothing reads them
```

The record paths come from `config.json` (`AssetIdCsv`, `AssignmentsCsv`,
`StudentsCsv`, `IssuesCsv`, all `data\...` by default). Everything kept beside
the log - `backups\`, `reports\`, `exports\`, `errors.log`, `station.lock`,
`records-reviewed.txt` - follows `AssignmentsCsv`'s folder. If a configured
record file is missing but one of the same name is in the station folder or in
`data\`, that one is used, so an older `config.json` can never make the
station start an empty log beside the real one. `lib\` scripts and the tools
resolve station paths from the folder above their own. `.preview-cache\` (label
pictures) stays in the station folder.

## Demo

`Demo.cmd` (or `tools\Start-Demo.ps1`) opens the station on made-up records
in `demo\data\`, the only records kept in git: 15 students, asset IDs
`DEMO1001`-`DEMO1030` (25 tagged, 5 free) and a month of history from
2 November 2026. It includes a voided tag, a reprint, hand-outs, a swap for a
broken device that is later repaired, a check-in, a decommissioned device, and
a bulk swap whose old device comes back in a bulk return. Every name, student
ID and serial (`DMX...`) is invented.

`Start-Demo.ps1` copies `demo\data\` to `%TEMP%\asset-tagger-demo\` (wiping
the last demo), writes a config there based on the station's own (for the label
designs) with the records pointed at the copy, `DryRun` on,
`PrintStudentLabel` off and no `BackupFolder`, then starts
`Scan-And-Print.ps1 -ConfigPath` on it. The station's `data\` and
`config.json` are never touched. `-PrepareOnly` sets up the copy and returns
the config path without opening the window.

`tools\New-DemoData.ps1` writes `demo\data\` from scratch, with the same
content every time. Change the story there and run it again, rather than
editing the CSVs. `tests\ui\Demo.ps1` checks the records load cleanly and say
what the script says they do. `.gitignore` ignores every `data\` folder except
`demo\data\`.

## Tests

`tests\Run-Tests.ps1` runs every suite against a temporary copy of the
station in `%TEMP%` and deletes it afterwards; it never touches the station's
own files and never prints. Run it before putting a change on the station:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
```

`-Only BulkBox,PreDeploy` runs some suites; `-Keep` leaves the copy (it holds
student data); `-DataFrom <folder>` copies records from elsewhere (for a git
worktree, which has no `data\`). The UI suites need the station's real-shaped
records (old list, imports, free IDs), so they don't run on `demo\data\`;
`tests\ui\Demo.ps1` checks the demo records on their own. `tests\regression\` holds stand-alone
scripts; `tests\ui\` holds scripts dot-sourced into `Scan-And-Print.ps1
-UiTest` through `ASSET_TAGGER_UITEST_EXTRA`. Exit code 0 means everything
passed.

## Code layout

`Scan-And-Print.ps1` holds the parameters, the start-up steps and the test and
command-line modes. Everything else is in `lib\station\`, in numbered parts
that it dot-sources in order, so they share its variables exactly as one file
would:

| Part | What is in it |
|---|---|
| `01-Config.ps1` | Settings, file locations, the `-UiTest` sandbox, design-file folders, label profiles |
| `02-Records.ps1` | Reading and writing the logs and the pool; the record check |
| `03-OldList.ps1` | Importing existing devices, partly-imported follow-ups, Undo last import |
| `04-Devices.ps1` | Replacement labels, reassigning, students (hand out, check in), device condition, schools and device places |
| `05-Backup.ps1` | Local and off-machine backups |
| `06-AssetImport.ps1` | Reading asset-ID lists (CSV, TSV, XLS, XLSX) |
| `07-Printing.ps1` | b-PAC (Brother), DYMO and Avery printing; the barcode fit check |
| `08-WindowBase.ps1` | WinForms set-up, app icon, crash banner, the station lock function |
| `08b-Theme.ps1` | The look of every window: palette, Bahnschrift for the banner, IDs and counters, rounded buttons and panels, the list drawing with status marks. Falls back to the plain look if it can't compile |
| `09-Dialogs.ps1` | Typed serials, record check windows, check-up report |
| `10-MainWindow.ps1` | The main window and the device list |
| `11-LabelSetup.ps1` | Asset-ID import and generate windows, templates, printers, label manager |
| `12-Scanning.ps1` | Scan modes, banner buttons, hand-out and check-in scans, old-list link scans |
| `13-OldListWindows.ps1` | The existing-devices import windows |
| `14-Tagging.ps1` | Tagging scans, reprints, replacement labels, the reassign window |
| `15-StudentWindows.ps1` | Roster import, Students window, device window |
| `16-Menus.ps1` | Help, backup status, print status, start-up, the menu bar |
| `17-Google.ps1` | Google Admin: sign-in, the Chromebook look-up window, Update Google for one device, students' accounts and Sync students from Google |
| `18-Carts.ps1` | Chromebook carts: carts, slots, the cart log, audits, slot labels |
| `19-Fleet.ps1` | Google in bulk: disable, re-enable, deprovision, wipe users, reboot, move, Update Google for a list; the copy of the Chromebook list and its reports |
| `20-Manage.ps1` | Manage (Device, Carts, Batch, Reports), shown in the main window as a fourth mode, and the Manage button (opens on `$script:LastHandledId`, set by `Invoke-Issue` / `Invoke-Return`, when it changed since Manage was last open) |
| `21-Workspace.ps1` | Chromebooks from Google Workspace in Hand out and Check in (OUs..., safeguards), Update Google on each hand-out and check-in, the retry list, Needs reconciling |
| `22-Recycle.ps1` | File > Recycle Chromebooks...: look up a scanned pile in Google (last user, last used, last sync), disable or deprovision the ticked ones with a note in Google, mark them Decommissioned |

Rules for editing:

- **Code that runs for every row of the list stays cheap.** Hand out and Check
  in can list thousands of devices, in 32-bit Windows PowerShell. In those
  paths (`Get-ListIds`, `Build-PoolView`, `Update-RowContent`, `Set-RowStyle`,
  `Get-WorkspaceListIds`, `Get-WorkspaceIndex` and what they call): test that
  a function exists with `${function:Name}`, not `Get-Command`; make objects
  with `[Type]::new()`, not `New-Object`; check files with `[IO.File]`, not
  `Test-Path`/`Get-Item`; look things up in hashtables, not with
  `Where-Object` over a whole list; and work out anything the same for every
  row once (`$script:GoogleRowCtx`, the per-OU memo in
  `Get-WorkspaceListIds` and `Select-ListedStationRows`). On the station's
  records these brought starting in Hand out from about 20 s to about 3.5 s.
  Also: guard a per-row function call with the `ContainsKey` that decides it
  (most rows skip it), copy a `$script:` table to a local before a loop, and
  don't `@()` an array you only read (it copies it).
- **The same goes for what runs after every scan** (`Update-Counters`,
  `Get-DeviceServiceCounts`, `Get-OldListWaitingCount`, the student box). A
  table's key as stored comes from `Get-StoredKey`; caches of a table are kept
  until it changes (`Get-TableVersion`); `issues.csv` is read with
  `Read-LogRows`, which parses only rows added since the last read.
- **Anything that must stop the whole script stays in `Scan-And-Print.ps1`.**
  A top-level `return` in a dot-sourced part only leaves that part, and the
  station would carry on. The headless modes, the 32-bit relaunch, the
  station-lock check, the start-up data load and the `-UiTest` and
  `-ImportExisting` blocks are kept there for that reason.
- In a part, `$PSScriptRoot` is `lib\station`. Use `$script:AppRoot` (the
  station folder) and `$script:AppScript` (`Scan-And-Print.ps1`) instead.
- The order matters: a part can use functions and controls from the parts
  before it at load time, and from any part inside a function that runs later.
- Tests that lift functions out of the source read `Scan-And-Print.ps1` and
  every `lib\station\*.ps1`, joined in name order.

## The data

`assignments.csv` is the system of record. It is **append-only** — nothing is
ever rewritten in place, and current state is rebuilt by replaying the file at
startup. Pull the power mid-run and you lose nothing but the label in the
cutter.

| Column | |
| --- | --- |
| `AssetID` | |
| `Serial` | |
| `Status` | `Assigned`, `Void`, or `Reprint` (a replacement label; changes no pairing) |
| `TimestampUtc` | |
| `Operator` | Windows username |
| `Notes` | Whatever was in the Batch / PO box, after any note the station adds (`voided: <reason>`, `reassigned from <serial>`, `imported from <file>`...) |

To get this back into your spreadsheet, import it when you're done. A void
or a reassign adds rows for the same ID rather than changing the old ones, so
an ID can have several `Assigned` rows over time. For the live picture, use
**Export CSV**, which is current state only, or take the *last* `Assigned` or
`Void` row per asset ID.

`issues.csv` works the same way for students:

| Column | |
| --- | --- |
| `AssetID`, `Serial` | The device |
| `StudentID`, `StudentName` | Written into every row, so the history reads after a student leaves the roster |
| `Action` | `Issued` (handed out) or `Returned` (checked in) |
| `TimestampUtc`, `Operator`, `Notes` | As above |

**Back this file up before you recycle any boxes.** Once the cartons are gone,
this file is the only link between your asset IDs and the serials, since the
serial isn't printed on the devices themselves. The station does this itself;
see [Backups](#backups).

## Backups

The station copies every record it keeps into a timestamped folder
(`yyyyMMdd-HHmmss`): `assignments.csv`, `issues.csv`, `asset_ids.csv`,
`students.csv` (the roster), `old-list.csv`, `device-status.csv`,
`imports.csv`, `import-followups.csv`, `device-places.csv`, `device-staging.csv`, `schools.csv`, `google-changes.csv`,
`google-pending.csv`, `google-exceptions.csv`, `carts.csv`, `cart-log.csv`,
`avery-queue.csv` and `config.json` (`Get-BackupFiles` in `05-Backup.ps1`).

- **when it starts**, **every `BackupEveryMinutes`** (default 10) while it is
  open, and **when it closes**;
- only if one of the record files (all of the above except `config.json`)
  changed since the last copy, compared by hash, so restarting the station
  does not pile up identical copies;
- **File > Back up now** makes a copy anyway, waits for the off-PC copy and
  reports where it went in the banner;
- always to `backups\` beside `assignments.csv`;
- and, when `BackupFolder` is set, also to `<BackupFolder>\<computer name>\`.
  Point it at a folder that leaves the machine: Google Drive for desktop,
  OneDrive, or a share. With Google Drive in **mirror** mode (this station),
  My Drive is a real local folder that Drive keeps synced:
  `%USERPROFILE%\My Drive\asset-tagger-backups`. In **streaming** mode it is
  `G:\My Drive\asset-tagger-backups`.
  Environment variables work (`%USERPROFILE%\...`). The computer-name subfolder
  keeps stations apart if there is ever more than one.

Each place keeps the newest `BackupKeep` (default 30) copies **plus the last
copy of each day** for `BackupKeepDays` (default 90; `0` turns the daily
history off). Folders with other names are never touched.

```json
"BackupFolder": "%USERPROFILE%\\My Drive\\asset-tagger-backups",
"BackupKeep": 30,
"BackupKeepDays": 90,
"BackupEveryMinutes": 10
```

The roster is in the backups because exporting it again from the student
system in the middle of a hand-out is slow. That puts student names in
`backups\` and in the Drive folder, so keep that Drive folder private to the
people who run the station.

**Sync app check.** In mirror mode the folder is always on the local disk, so
the copy succeeds even when the Drive app is closed, and would then sit there
unsent. So when `BackupFolder` is under `My Drive` / `Google Drive` (or
`OneDrive`), the station looks once a minute for the `GoogleDriveFS` (or
`OneDrive`) process. If it is not running, the backup line turns amber:
`NOT SYNCING: Google Drive is not running`. This checks that the app runs, not
that it is signed in or caught up; open its tray icon now and then to see
that it says it is synced.

The off-machine copy runs in the background, so a slow or missing share never
holds up a scan. If the folder can't be reached, the copy is **not** written
anywhere else. If, say, Google Drive isn't running in streaming mode, `G:`
doesn't exist, and a fallback onto the local disk would only hide that.
`BackupFolder` itself is created if needed, but whatever holds it
(`G:\My Drive`, the share) must be there. The text right of the counters shows
`Backed up 14:22 - off-PC 14:22`, turns amber with `off-PC copy FAILED` when it
isn't working (hover for the reason), and the copy is retried at every check
until it succeeds. Closing the station waits up to 15 seconds for a last
off-machine copy.

**Restoring:** close the station. Pick the backup folder from just *before*
the problem (in `data\backups\`, or in `<BackupFolder>\<old PC name>\` if the
PC died). Copy all its `.csv` files together into `data\`, replacing the ones
there; they refer to each other, so don't mix files from different copies.
Copy `config.json` into the station folder only if the settings were lost too.
Start the station. Anything done after that backup has to be done again.

---

## Diagnostics

Run these from PowerShell in this folder when something's off:

```powershell
.\Scan-And-Print.ps1 -SelfTest
```

```powershell
.\Scan-And-Print.ps1 -TestImport "C:\path\to\your\list.xlsx"
```

`-TestImport` reads a file and reports the columns it found, which one it would
auto-select, and the first few values — useful for checking a spreadsheet
without opening the window.

```powershell
.\Scan-And-Print.ps1 -TestTemplate "C:\path\to\label-template.lbx"
```

`-TestTemplate` lists the named objects in a template, shows how the station
would map them, and reports each barcode's protocol, narrow bar width, bar
height and **whether it will fit** in the space to its right. It reads through
b-PAC if the SDK is installed, and otherwise reads the `.lbx` directly (it is a
zip holding `label.xml`), so it works on a machine with no SDK. A template still
open in P-touch Editor is handled — it reads a copy.

Add `-SampleSerial "YOURSERIAL"` to size the serial barcode against a realistic
value instead of the default placeholder.

The width figures are symbology arithmetic, not a render. They catch a barcode
that is plainly too wide; they are not a substitute for one test print.

```powershell
.\Scan-And-Print.ps1 -UiTest
```

`-UiTest` builds the whole window, populates it and simulates a scan without
ever displaying it. It always works on a **throwaway copy** of the asset pool,
the assignments log and `config.json`, in a temp folder it names on its first
line, with DryRun forced on — so it is safe to run on the live station. It
used not to be: earlier runs wrote their `UITEST...` scans into the real log
and used up six real asset IDs (since voided, with the note "self-test row").
Design files are only read, so they are used where they are.

It also runs every scan mode against a made-up two-student roster (hand out,
same student, swap declined and accepted, check in, expired hold, a box QR
code). Set `ASSET_TAGGER_UITEST_SHOTS` to a folder to have it save
screenshots of the window in each mode there.

It also checks the window itself: that no two controls overlap at the normal
size, that every button caption fits, and that the label picture steps aside
rather than cover a button when the window is narrowed.

---

## Troubleshooting

**"Could not create the b-PAC COM object"**
The SDK isn't installed, or it's registered for the other bitness. Try
`Run-32bit.cmd`.

**"The template has no object named 'AssetID'"**
The objects in your `.lbx` aren't named, or are named differently. Open
**Labels... > Edit design...** and pick the template again: it reads the names
in the file and lets you map each one. `tools\List-TemplateObjects.ps1` (or
`Scan-And-Print.ps1 -TestTemplate`) lists them from the command line.

**`Run.cmd` does nothing — no window, no error (fixed 2026-12-04)**
If b-PAC is registered only for 32-bit, `Run.cmd` starts in 64-bit, finds it
cannot load b-PAC, and relaunches itself in 32-bit. That relaunch used to pass
`-WindowStyle Hidden` as a `Start-Process` switch, which writes the hidden
show-state into the new process's `STARTUPINFO` — and Windows applies it to
the **first top-level window the process creates**, which is the station's main
form. The app ran correctly and completely invisibly, leaving one orphaned
process behind per attempt. `Run-32bit.cmd` was unaffected, because passing
`-WindowStyle Hidden` on PowerShell's own command line only hides its console.

If you were hitting this, check Task Manager for leftover invisible
`powershell.exe` instances and end them. The fix passes the switch as a
PowerShell argument instead, so keep it that way.

**"b-PAC StartPrint failed"**
Printer offline, cover open, out of tape, or the name in `PrinterName` doesn't
match Windows. Check the exact name in Printers & Scanners, or clear
`PrinterName` to `""` to use the template's own saved printer.

**"This looks like an Excel file, but Excel is not available"**
No Excel on this machine. Save the sheet as CSV and import that instead.

**Scans land as a jumble, or two scans merge into one**
The scanner's suffix isn't set to Enter, or inter-character delay is too low.
Re-run the scanner's configuration barcodes.

**Every scan is rejected**
`SerialPattern` is too tight. Run `Self-Test.cmd` to see how a sample scan is
parsed after prefix stripping.

**How prefixes are stripped (`StripPrefixes`)**
At most one prefix comes off a scan, the longest that matches. It comes off
when something separates it from the serial: its own last character
(`S/N:`, `SN:`), or a space, colon, `#` or `.` after it (`SN 5CG1234ABC`). A
prefix run straight into the serial (`SN5CG1234ABC`) only comes off when the
whole value fails `SerialPattern` and what is left matches it, since
`SNX12345` may be a real serial that starts with SN. With the loose default
pattern such a value is kept as it is; set a tighter `SerialPattern` if your
scanner sends the prefix with no separator.

**Excel IDs import as `1.00101E+05`**
They shouldn't — numeric cells are converted to plain integers on import. If you
see this, the IDs are stored as text with stray formatting; check the preview in
the import dialog before committing.
