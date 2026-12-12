# Code review: Asset Tagging Station (`asset-tagger-main/`)

Reviewed: commit `ea4c071` ("Add files via upload"), 99 files, about 33.5k lines.

## How this was reviewed

- **Read closely:** `Scan-And-Print.ps1`, `lib/station/01-Config`, `02-Records`, `04-Devices` (replacement labels, reassign, untag, students, schools), `05-Backup`, `06-AssetImport`, `07-Printing`, `08-WindowBase` (station lock), `14-Tagging` (the scan → print → record path), the sign-in and update parts of `17-Google`, `lib/Avery-Engine.ps1` (the sheet queue), the trust setup in `lib/Dymo-Engine.ps1`, the `.cmd` launchers, `tools/Start-Demo.ps1`, and all of `enroll-stick/`.
- **Pattern searches only:** the rest of the UI modules (`09`–`13`, `15`, `16`, `18`–`22`), `03-OldList`, the Avery designer and the label preview. These got searches for specific risky patterns, not a line-by-line read.
- **Documentation:** the station's `README.md` (all 2,263 lines) and the first part of the enroll-stick README. Findings were checked against what the README says the app should do. Where the README already documents a behaviour as intended, the finding was downgraded or reworded. Where the README makes a promise the code doesn't keep, that is noted. `Help.html` was not read.
- **Tests:** the enroll-stick Python tests pass (`pytest`: 60 passed). The PowerShell suites (`tests/Run-Tests.ps1`) need Windows, WinForms and b-PAC, so they were **not run**. Every PowerShell finding below comes from reading the code. The fixes since then were checked by running the logic parts of the regression tests (`AveryQueueTest`, `SerialPrefixTest`, `RecordSafetyTest`, and the non-UI parts of `StudentTest` and `AssetTagTest`) under PowerShell 7 on Linux. The UI suites and anything that needs WinForms, Excel or a printer still need a Windows run.
- **Final pass:** every change made since the first review was re-read. So were the paths that run after every scan, for every row of the list, or on every keystroke: list building, the counter line, the student box, and the reads of `issues.csv`. Each speed-up was compared with the old code on a 10,000-device data set (see Speed). That pass found #20 and #21.

Overall the code is careful. It is defensive and well commented, and the main design is sound: an append-only log that is replayed at startup, printing before recording, a lock for a single station, a test sandbox, and PKCE + DPAPI for Google sign-in. Most findings are edge cases in error paths, where the in-memory state, the log and the physical labels can drift apart.

Severity: **High** means it can put a wrong or duplicate asset ID on a device, or lose a record. **Medium** means wrong behaviour in a realistic situation. **Low** means minor issues or hardening.

---

## Bugs

### High

**1. Avery: a failed log write leaves the label in the sheet queue, so the same asset ID gets printed for two devices.**
`lib/station/14-Tagging.ps1` (`Invoke-TagScan`, the try/catch around `Add-AssignmentRow`).
For an Avery label profile, `Invoke-PrintLabel` doesn't print. It adds `{AssetId, Serial}` to `$script:AveryQueue`. If `Add-AssignmentRow` then fails (for example, `assignments.csv` is open in Excel), the banner says "Throw away the label, then scan again" and returns. But:
- the queued item stays in `AveryQueue`;
- `Queue[0]` is still the same asset ID, so the next scan queues that ID **again** with another serial.
**Status: fixed.** On a failed save the queued label is now taken off the sheet (`14-Tagging.ps1`). Void last, which had the same problem (it put the ID back at the front of the pool and left its label queued), now does the same. Covered by `tests/regression/AveryQueueTest.ps1`.

The next sheet then prints the same asset ID on two labels, and only one of them is recorded.
*Fix:* in the catch, when the profile is Avery, remove the item just queued (`$script:AveryQueue.Remove(...)`). Better still, for Avery, write the log row first and queue the label second.

**2. Avery: queued labels exist only in memory. Closing or crashing loses them, while the log says the devices are tagged.**
`lib/Avery-Engine.ps1` (`$script:AveryQueue`), `lib/station/16-Menus.ps1:753` (`FormClosing`).
The `Assigned` row is written when a serial is *queued*, not when the sheet prints. If the station is closed, crashes or loses power before **Print sheet**, the queue is lost. `assignments.csv` then says those asset IDs are on devices that never got a label, and nothing tells the operator. `FormClosing` doesn't warn about a non-empty queue.
The README says sheet labels are batched and that labels must then be matched to devices ("Sheet labels are batched"). It doesn't say queued labels are lost on close. Its data section also promises "Pull the power mid-run and you lose nothing but the label in the cutter", which isn't true for an Avery batch.
*Fix:* persist the queue (for example `data\avery-queue.csv`, rewritten on each change and reloaded at startup). At minimum, warn and cancel the close when `Get-AveryQueueCount -gt 0`. Also list queued but unprinted IDs in the record check.
**Status: fixed.** The queue is saved to `data\avery-queue.csv` after every change (temporary file, then swapped in), loaded at start-up with a **LABELS WAITING** banner, and backed up. A saved label whose pairing is no longer recorded is dropped at load. Covered by `tests/regression/AveryQueueTest.ps1`.

**3. Prefix stripping can cut the front off real serial numbers.**
`lib/station/05-Backup.ps1`, `Get-CleanSerial`.
Every entry in `StripPrefixes` is applied in turn, and the list includes the bare `SN` and `S/N`:
- a serial that really starts with `SN` (for example `SNX12345`) becomes `X12345`;
- `S/N: SN12345` loses both prefixes and becomes `12345`.
**Status: fixed.** At most one prefix (the longest) comes off; a prefix run straight into the serial only comes off when the full value fails `SerialPattern` and the rest matches it. README updated. Covered by `tests/regression/SerialPrefixTest.ps1`.

The shortened value still passes `SerialPattern`, so the wrong serial is printed and recorded. Nothing looks wrong.
*Fix:* strip at most **one** prefix, the longest that matches. Only strip a bare `SN` or `S/N` when a separator follows it (`:`, space, `#`) or when what's left still matches the pattern *and* the full value doesn't. Add a regression test for a serial beginning with `SN`.

### Medium

**4. Replacement labels and untag change memory before the log write succeeds, and use two separate writes.**
- `04-Devices.ps1`, `Invoke-LabelReplacement` (action `record`): the ID is removed from `Queue` and `AssignedById` / `AssignedBySerial` are set *before* `Add-AssignmentRow`. If the write throws (file locked), the window shows the device as tagged but the log doesn't have it; after a restart the ID is back in the pool even though a label is on a device. The `Assigned` and `Reprint` rows are also two writes, not one `Add-LogLines` call, so a failure between them leaves half a record. `Invoke-Reassign` already does this properly: one write, then update memory.
- `04-Devices.ps1`, `Invoke-Untag`: the Avery queue item is removed and the student is checked in (`Invoke-Return` writes `issues.csv`) *before* the `Void` row is written. If the `Void` write fails, the student is checked in, the label is off the sheet, and the device is still tagged.
**Status: fixed.** `Invoke-LabelReplacement` writes both rows in one call before changing state. `Invoke-Untag` writes the `Void` first, then checks the student in; if only the check-in can't be saved, the device is still untagged and the banner says to check it in by hand. README updated. Covered by `tests/regression/RecordSafetyTest.ps1`.

The README section "Errors and locked files" promises "Each action is saved before the station changes its own state". Tagging and reassign keep that promise; these two paths don't.
*Fix:* follow the `Invoke-TagScan` / `Invoke-Reassign` order everywhere: print, write every log row in one `Add-LogLines` call, then update memory and the UI.

**5. The launchers hide the console, so a startup error leaves an invisible process waiting forever.**
`Run.cmd`, `Run-32bit.cmd`, `Demo.cmd`.
**Status: fixed.** `Scan-And-Print.ps1` has a script-level `trap` that shows any error that ends the script in a message box (not for `-SelfTest`, `-TestImport`, `-TestTemplate`, `-ImportExisting` or `-UiTest`, which print to the console). The launchers no longer `pause`.
`powershell -WindowStyle Hidden` hides the console window that `cmd` shares. If the script exits with an error, the `echo` and `pause` that follow run in that hidden window: the user sees nothing and a `cmd.exe` stays waiting for a key that can never be pressed.
This happens on any error before WinForms loads. One realistic example: `config.json` half-written or broken by a hand edit, because `ConvertFrom-Json` in `01-Config.ps1:78` throws with `$ErrorActionPreference = 'Stop'`.
*Fix:* drop the `pause` in the hidden launchers and show the error from PowerShell instead (wrap `01-Config` loading in try/catch and show a `MessageBox`), or launch with `-WindowStyle Minimized`. See also #7.

**6. The Excel import loses leading zeros from numeric asset IDs.**
`06-AssetImport.ps1`, `Format-CellValue` / `Read-ExcelFile`.
**Status: fixed.** Each column's `NumberFormat` is read once (cell by cell only in a column with mixed formats) and applied to whole numbers when it is a digit format such as `00000` or `"SV-"0000`. Covered by `RecordSafetyTest.ps1` (the formatting; the COM read needs Excel).
`Value2` returns numbers as `double`, which is turned into `[long]`. A sheet holding `000123` as a number formatted `000000` is imported as `123`. That doesn't match the physical tags or the asset system. The README's troubleshooting section says turning numeric cells into plain integers is deliberate (so IDs don't import as `1.00101E+05`). That reasoning holds, but it doesn't consider zero-padded IDs, and the README's own example run (`SVSU-00098`) shows padding is in use at this site.
*Fix:* read `Range.Text` (the displayed value) for numeric cells, or read `Value2` and the `NumberFormat` and pad when the format is all zeros. At least warn when imported IDs have different lengths.

**7. Files that are rewritten in place aren't written atomically.**
`Save-Config` (`01-Config.ps1:270`), `Save-Pool` (`06:126`), `Save-Roster` (`04:1623`), `Save-Carts` (`18:76`), the Google device cache (`19:419`, `21:109`).
**Status: fixed.** New `Write-TextFileAtomic` (`02-Records.ps1`): writes `<file>.tmp`, swaps it in with `File.Replace` (copy-over fallback where a share can't swap), retries for about 3 seconds on a lock, still UTF-8 with a BOM. Used by all of the above and by the Google sign-in file.
`Set-Content` truncates the file and then writes it. A crash, power loss or sync-client lock part-way through leaves a truncated file. For `config.json` that stops the station starting (see #5). For `asset_ids.csv` it shrinks the pool. Backups help, but only if someone notices.
*Fix:* add a helper that writes to `<file>.tmp` and then calls `[IO.File]::Replace(tmp, file, file.bak)`, or `Move-Item -Force` when the file doesn't exist yet. Use it for every whole-file rewrite.

**8. The DYMO certificate callback is a PowerShell scriptblock, installed for the whole process.**
`lib/Dymo-Engine.ps1:63`, `Initialize-DymoTrust`.
**Status: fixed.** The callback is a compiled C# class (`AssetTagger.LoopbackTrust`) that asks any earlier callback first and otherwise accepts a bad certificate only on loopback. TLS 1.2 is added with `-bor`, and only when .NET isn't choosing the protocol itself (`SystemDefault`).
- .NET can call `ServerCertificateValidationCallback` on a thread with no PowerShell runspace. That gives "There is no Runspace available to run scripts in this thread", a known cause of intermittent HTTPS failures. Once DYMO has been used, every HTTPS request in the process goes through this callback, including the Google API calls.
- It also *replaces* `SecurityProtocol` with exactly `Tls12 | Tls11`, which turns off anything else (TLS 1.3 included) for Google too.

*Fix:* add a small C# callback with `Add-Type` (accept only when `RequestUri.IsLoopback`). Better, set it per request on the `HttpWebRequest` (`.ServerCertificateValidationCallback`), and leave `SecurityProtocol` alone or add to it with `-bor`, as `Enable-Tls12` already does.

**9. Imported CSV files are probably read with the wrong encoding.**
`06-AssetImport.ps1`, `Read-TabularFile`, and the roster import.
**Status: fixed** for external imports. New `Read-TextFileAuto` (`02-Records.ps1`): a BOM decides, else strict UTF-8, else the ANSI code page. `Read-TabularFile` (assets, roster) and `Read-CsvRecords` (the old list, record checks) use it. The station's own files keep `Import-Csv`, since they are always written with a BOM. Covered by `RecordSafetyTest.ps1`.
The station's own files are written with a BOM, so they read back correctly. Exports from a student system or asset system are often UTF-8 with no BOM. Windows PowerShell 5.1's `Import-Csv` and `Get-Content` then likely read them in the ANSI code page, so names like *José* turn into mojibake in `students.csv`, on labels and in Google `annotatedUser` / location text. None of the 37 `Import-Csv` calls sets `-Encoding`.
*Fix:* detect the encoding (check for a BOM, try strict UTF-8 and fall back to ANSI if it fails) and pass `-Encoding` explicitly, at least for external imports. Add a test with a UTF-8 roster that has no BOM.

### Low

**10. The station lock doesn't work across PCs on a synced folder.**
`08-WindowBase.ps1`, `Lock-Station`; README "Safeguards".
**Status: fixed as far as a synced folder allows.** The README limits the lock claim to SMB shares and says to keep `data\` out of synced folders. At start-up a **RECORDS IN A SYNCED FOLDER** banner warns when `data\` is in Google Drive, OneDrive or Dropbox (`Get-SyncedFolderName`). In that case the station also keeps `data\station.alive` (PC, user, UTC time; rewritten every minute, removed on close), and `Lock-Station` refuses to start when another PC's file is under 3 minutes old. This only works once the sync app has copied the file across, so two PCs opened within a minute of each other can still both start. A file stamped more than 3 minutes in the future (a PC with a wrong clock) counts as stale, so a crash on that PC can't keep the others out for hours, and the refusal says to try again in 3 minutes if the station isn't really open there.
The README and the code comment both say a second copy "on another PC pointed at the same folder" is refused. That holds for an SMB share, but **not** for Google Drive, OneDrive or Dropbox: sync clients don't carry over open file handles. Two PCs whose `data\` lives in a synced folder can both start, hand out the same asset IDs, and make the sync client create conflicting copies of `assignments.csv`.
This is Low, not Medium, because the README's setup keeps `data\` on local disk and only the *backups* go to Drive. It only bites if someone puts the whole station folder in Drive to share it between PCs, which the "another PC" wording invites.
*Fix:* say in the README and Help that the records must be on local disk or an SMB share, never a synced folder. Also warn at startup if `AssignPath` is inside My Drive or OneDrive; the path checks in `Get-SyncClientProblem` already do this matching.

**11. Sync students from Google only accepts all-digit student IDs.**
**Status: fixed.** New setting `GoogleStudentIdPattern` (default `^\d+$`, so nothing changes unless it is set). Digits-only stays the default because staff accounts in a student OU would match the looser roster pattern. The sync's confirmation message now says why accounts were left out and names the setting. README updated.
`17-Google.ps1` (the users sync loop): `if ($a.Id -notmatch '^\d+$' ...) { $other++; continue }`.
The README documents this as the rule ("a user is a student when the email is `<digits>@<student domain>`"), so it is intended, not a bug. It is still inconsistent with `StudentIdPattern`, which the roster import uses and which allows letters, `.`, `_` and `-`. A district with IDs like `S12345` would get an empty roster from Google, with every student counted as "not a student", while a file import of the same roster works.
*Fix:* filter with `$cfg.StudentIdPattern` (or a separate setting), or at least say in the sync's confirmation message why accounts were left out.

**12. An unguarded `Substring(0, 10)` can crash the Replace a label dialog.**
**Status: fixed.** Length is checked first. Covered by `RecordSafetyTest.ps1`.
`04-Devices.ps1:57`: `"$($script:AssignedAt[$known])".Substring(0, 10)` throws if the log row's timestamp is empty or short (for example a hand-edited row). Every other call site checks `.Length -ge 10` first. Do the same here.

**13. Timestamps are formatted with the current culture.**
**Status: fixed.** All 20 calls now pass `InvariantCulture`. Times only shown on screen are still in the PC's own format, which is intended. Covered by `RecordSafetyTest.ps1` (a culture with `.` as the time separator).
There are 18 places that call `[DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')` with no culture. In .NET custom formats, `:` is the *culture's* time separator, so on a PC whose culture uses another separator the log gets timestamps the record check (which parses with InvariantCulture) reports as "not a date".
*Fix:* add a `Get-UtcStamp` helper that passes `[CultureInfo]::InvariantCulture` and use it everywhere.

**14. Replaying a `Void` row clears the serial index by the row's serial.**
**Status: fixed.** A `Void` removes only serial index entries that point at its own ID: the row's serial, and the serial the ID was actually on. An `Assigned` row with no `Void` before it also drops the ID's previous serial from the index. Covered by `RecordSafetyTest.ps1`.
`02-Records.ps1`, `Initialize-Data`, `'Void'` branch: `AssignedBySerial.Remove($r.Serial)`. If that serial has since been paired with another asset ID (a log edited by hand, or an `Assigned` with no `Void` before it), that other pairing's index is lost.
*Fix:* only remove when `AssignedBySerial[$r.Serial] -eq $r.AssetID`.

**15. Excel COM objects aren't fully released.**
**Status: fixed** along with #6.
`Read-ExcelFile` releases `$excel` but not `$wb`, `$ws` or `$used`, so `EXCEL.EXE` can stay running in the background after an import. Release each object in reverse order, then call `[GC]::Collect(); [GC]::WaitForPendingFinalizers()`.

**16. `-TestTemplate` measures against the active profile's object names, not the template being tested.**
**Status: fixed.** The configured name is used only when the tested template has it; otherwise the serial barcode is found with `Find-ObjectByRole` on the template's own names. Not run here: it needs Windows.
`Scan-And-Print.ps1` (`$b.Name -eq "$($cfg.SerialBarcodeObjectName)"`). When the tested `.lbx` uses different names, the serial barcode is sized with the asset-ID sample. Use `Find-ObjectByRole` on the tested template's own names.

**17. `Invoke-TagScan` doesn't stop a scan while a hand-typed serial is being confirmed.**
**Status: fixed.** The flag is now cleared in a `finally` around `Invoke-Scan`.
This is a UX note, not a confirmed bug: `Confirm-TypedSerial` is modal, so it's fine as written. But `$script:LastEntryTyped` is a module-level flag set in the KeyDown handler and cleared after `Invoke-Scan`. If an exception escapes `Invoke-Scan`, the flag stays `$true` and the next *scanned* serial is treated as typed. Clear it in a `finally`.

### Enroll stick (`enroll-stick/`)

**18. `boot.py` shows the drive whenever `enroll.txt` has any error, even with `hide_drive = yes`.**
**Status: fixed.** With `hide_drive = yes` the drive is hidden even when the file has mistakes; holding A still brings it back. The drive is left showing only when the file can't be read at all or button A's pin doesn't exist, since A couldn't bring it back then. Tests updated (61 pass). The stick's README says so.
`hide = cfg.setting_bool('hide_drive') and not cfg.errors`. A typo anywhere in a file that also holds a password makes the drive, and the password, readable by anyone who plugs the stick in. That is deliberate ("so it can be fixed"), but it's the wrong default for the case `hide_drive` exists for. Button A held at plug-in already lets the owner fix the file.
*Fix:* hide whenever `hide_drive` is on, whatever the errors are. Also consider forcing it on when `es.secrets_typed(cfg)` finds anything.

**19. A failed step can leave modifier keys held down.**
**Status: fixed.** `Keys.press` releases in a `finally`, and the `release_all` in `main()`'s `except` has its own `try`.
In `code.py`, `main()` calls `keys.kbd.release_all()` in the `except`. If that also raises (USB detached mid-run), the loop dies. Wrap it in its own `try`. `Keys.press` should also release in a `finally`.

---

### Found in the final review

**20. Clearing Find could show a row as it was before a hand-out.** The list keeps two copies of each row it has built, one for the list with Find text and one without, so Find and clearing it don't rebuild everything. `Update-RowContent` updated only one of them. Hand out or check in a device while Find had text (or after using Find), then clear Find: the other copy came back with the old status and colour. `issues.csv` isn't one of the files whose change makes the list rebuild, so nothing else caught it. The blue next-device row had the same problem.
**Status: fixed.** `Get-RowItems` returns every copy of a row; `Update-RowContent` and the pointer updates change them all. `tests/ui/TagNew.ps1` checks both copies (Windows only).

**21. A wrong clock could keep the other PCs out after a crash** (`station.alive`, see #10). A PC whose clock ran ahead wrote heartbeats stamped in the future; if the station crashed there, the file looked fresh until the other PCs' clocks caught up.
**Status: fixed** (see #10). Covered by `RecordSafetyTest.ps1`.

## Where the README and the code disagree

**Status: fixed in the README**, apart from the last point (the operator/developer split), which is a bigger job. The README also now covers the new behaviour: the Avery queue file, the synced-folder warning, encodings and Excel leading zeros, and the start-up error box.

Found while reading the README against the code. None of these is a bug in the code by itself, but each one will mislead whoever reads the README next.

- **Is the roster backed up?** The Students "Privacy" paragraph says "The roster itself is deliberately not backed up". The Backups section says it is ("The roster is in the backups because..."), and the code (`Get-BackupFiles`) does back up `students.csv`. The Privacy paragraph is the out-of-date one. That matters, because it's the paragraph someone checking where student names end up would read.
- **What the backups hold.** The Backups section's list leaves out `carts.csv`, `cart-log.csv`, `google-pending.csv` and `google-exceptions.csv`, which `Get-BackupFiles` copies too.
- **Where the asset ID pool is saved.** "Loading your asset IDs" says the list "is written to `asset_ids.csv` in this folder". It's in `data\` (`AssetIdCsv` is `data\asset_ids.csv`), as the Folder layout section says.
- **Promises the code doesn't keep in every path.** "Each action is saved before the station changes its own state" (see #4) and "Pull the power mid-run and you lose nothing but the label in the cutter" (see #2, Avery).
- **The station lock across PCs** (see #10): the README promises more than a lock file can do on a synced folder.
- **Troubleshooting "The template has no object named 'AssetID'"** says to run `List-TemplateObjects.ps1` and edit `config.json`. The rest of the README (and the app) now does this through **Labels... > Edit design...**, which reads the names and writes the config. Point the troubleshooting entry there.
- **The README is also a developer guide.** Much of it (function names, `$script:` variables, file-by-file internals) is written for whoever maintains the code, mixed in with operator instructions. That's useful, but it makes the operator parts hard to find. Splitting it into an operator guide and a developer guide would help (see Improvements).

## Speed

Measured with a 10,000-ID pool, 6,000 tagged, 3,500 out with students, 2,000 waiting on the old list and a 5,000-student roster (PowerShell 7 on Linux, same data before and after; Windows PowerShell 5.1 is slower, so the gains there are larger). "Before" is the code as uploaded, except the first three rows, which compare with the first round of fixes.

| What | Before | After |
|---|---|---|
| Is a scanned value one of the pool's IDs? (`Get-AssetIdMatch`, every scan) | ~7 ms, a walk over every ID | under 1 ms |
| Loading the pool at start-up (`Initialize-Data`) | ~180 ms | ~40 ms |
| A tagged ID's stored spelling (`Find-TaggedAssetId`) | 0.5-2 ms, a walk over every key | 0.15-0.7 ms |
| Counter line after a scan or hand-out (`Update-Counters`) | 160-220 ms | ~15 ms |
| Typing a name in a student box (`Resolve-StudentText`, per keystroke) | ~240 ms | 5-7 ms |
| Opening a student box (`Get-StudentSuggestions`) | ~260 ms | ~15 ms (kept until the roster changes) |
| A student's devices (`Get-StudentDevices`, every hand-out and check-in) | 14-43 ms | 0.6-2 ms |
| Reading `issues.csv` again (right-click, banner, Live hand-outs, history), 20,000 rows | ~200 ms every time | ~10 ms (only new rows are parsed) |
| Building the list, 10,000 rows | 1.5 s | 0.8-0.95 s |
| Showing it again (`Build-PoolView -Reuse`, Find cleared, leaving Manage) | 150 ms | 8 ms |
| Each Find keystroke (two rebuilds) | 250 ms | 22 ms |
| A scan while Find has text | 940 ms | 70 ms |
| Which devices to list (`Get-ListIds`), Hand out / Check in with OUs picked | 830-910 ms | 110-125 ms |
| `Get-ListIds`, Tag devices with a saved Google list | 61 ms | 11 ms |

**Done:**
- A pool index (`Get-PoolLookup` / `Get-PoolIndex` / `Get-PoolSpelling` in `02-Records.ps1`), rebuilt whenever `$script:Pool` is replaced. It replaces the linear scans and `$script:Pool | Where-Object` in `Get-AssetIdMatch`, `Get-ReplacementPlan`, `Get-ReassignPlan`, `Invoke-LabelReplacement`, Void last, the old-list link (`12-Scanning.ps1`) and the old-list import plan (`03-OldList.ps1`). That plan called `Get-AssetIdMatch` once per row, so importing N rows against a pool of M IDs was N x M.
- `Invoke-Untag` called `[Array]::IndexOf` on the pool once per queued ID (quadratic). It now uses the index.
- **Stored key spellings** (`Get-StoredKey`): `Find-TaggedAssetId`, `Get-AssetIdMatch`, `Find-Student` and the old-list link no longer walk every key of a table to find how it spells a typed ID. A map of the keys is kept until the table changes. A Hashtable counts its own changes in a private field (`Get-TableVersion`), which is what tells the map apart from a stale one. The first lookup after a change still walks, as before, so a scan (change, then one lookup) never costs more than it did. If the field can't be read, every lookup walks as before.
- **The counter line**: spares, not collected and out of service come from `Get-DeviceServiceCounts`, which looks only at devices with a condition entry or a check-in instead of calling two functions for every tagged device. The pool's tagged count is kept until the pairings change, and the old-list waiting count is a plain loop. The report's cards use the same counts.
- **The student box**: every way a name can be typed is worked out once per roster (`Get-StudentNameForms`, sorted), and each keystroke binary-searches it. The suggestion list is kept until the roster (or who has a device) changes.
- **`issues.csv`**: read through `Read-LogRows`, which keeps the rows already parsed and parses only those added since. They are used only while the file still starts with exactly the bytes they came from (a hash), so a log restored from a backup or edited by hand is read afresh. A row still being written is read each time, never kept.
- **The list**:
  - `Get-ListIds` uses plain loops. The OU filter runs as one loop (`Select-ListedStationRows`, replacing `Test-StationRowListed`), checking each OU against the picked ones only once.
  - `Build-PoolView` tests Find text inline.
  - It makes each row in one call and fills new rows without looking them up again.
  - After a scan, reassign, untag, Void last, old-list link or label replacement while Find has text, `Build-PoolView -KeepHay` keeps the text Find searches for every row the change didn't touch. That rebuild used to work out the text for all 10,000 rows again.
  - `Update-RowContent` and `Get-RowHay` skip the condition, spare and Google-row calls for rows those can't apply to.

The regression tests' function lists include the new helpers, and `RecordSafetyTest.ps1` section 7 checks that each speed-up gives the old answers (59 pass). Each change was also compared with the old code on the test data above: every list row's cells, colours and font in all three modes (36,009 rows), `Get-ListIds` in every mode, 425 name queries, the suggestion lists and the counts. All are identical.

## Improvements

**Data integrity**
- Put all log writes behind one function that takes every row a change needs and writes them in one go. Several callers still build two or three separate writes (see #4).
- Add a startup check that `asset_ids.csv`, `assignments.csv` and `issues.csv` parse, and show a clear message pointing at the newest backup when one doesn't. Today a damaged CSV ends in a generic "Startup failed".
- `Add-LogLines` retries `Add-Content` after *any* error. If a write fails part-way (disk full, a sync client cutting in), the retry can append the same rows twice. Before retrying, compare the file length with its length before the attempt.

**Repository hygiene**
- **The README says there is a `.gitignore`, but this upload has none.** The README's Demo section says "`.gitignore` ignores every `data\` folder except `demo\data\`". It, and the `archive\` folder the README lists, are missing here, probably because a GitHub web upload leaves out dotfiles. Restore it, and make sure it also covers `backups/`, `exports/`, `reports/`, `.preview-cache/`, `client_secret*.json`, `google-signin.dat`, `station.lock`, `errors.log` and `config.pre-profiles.json`. Until then, nothing stops a later upload of the station folder from pushing real student records or the Google client secret.
- `config.json` in the repo is this station's live config (printer `Brother PT-E550W AHS`, `SerialMustContain: "CND"`, `DryRun: false`, a Drive backup path). The README treats it as the station's own file, so committing it is a reasonable choice for a single-site repo. Note, though, that the README says "`DryRun` defaults to `true`": that's true of the code's defaults, not of the committed file, so anyone setting up a second station from this repo starts out live, with "CND" as the required serial characters. A `config.example.json` with the README's defaults would make a second station safe to set up.
- `schools.csv` holds the district's real OU paths. The README says that's deliberate ("The shipped file has every school with student OUs"), so it's fine for an internal repo; just keep it in mind if the repo is ever shared outside the district.

**Testing and CI**
- The PowerShell suites can only run on Windows. A GitHub Actions `windows-latest` job could run `tests\Run-Tests.ps1` (the UI suites already run headless through `-UiTest`). Stub b-PAC, which DryRun already avoids, and add `pytest enroll-stick/tests` to the same workflow.
- ~~Add regression tests for #1 (Avery plus a locked log), #3 (an `SN…` serial), #6 (zero-padded Excel IDs) and #9 (UTF-8 roster with no BOM).~~ Done: `AveryQueueTest.ps1`, `SerialPrefixTest.ps1`, `RecordSafetyTest.ps1`.
- Add PSScriptAnalyzer (`Invoke-ScriptAnalyzer -Recurse`) to CI. It would also flag the 58 empty `catch { }` blocks. Most look intentional, but those in write paths should at least log.

**Structure and maintainability**
- `$cfg` mirrors the active profile and is kept in step by `Sync-ProfileToConfig` / `Sync-ConfigToProfile`. That works, but any new per-profile field has to be added in four places (`$defaults`, `PerProfileKeys`, both Sync functions). Reading `$script:ActiveProfile` directly in the printing code would remove the mirror.
- The station parts are dot-sourced into one shared scope, and they share hundreds of `$script:` variables (and UI controls such as `$txtScan` and `$form`) by name. A short table at the top of `Scan-And-Print.ps1` of which module owns which state would help.
- `Get-CleanSerial` and `New-SequenceIds` live in `05-Backup.ps1`. Move them to `02-Records.ps1`, or a new serial-handling part, where someone would look for them.
- `README.md` is 2,263 lines and `Help.html` 1,394. Splitting the README into "setup", "operating" and "IT / data files", and linking `Help.html` for operators, would make both easier to keep correct.

**Security**
- The Google pieces are well done: PKCE, a `state` check, a loopback-only listener, a DPAPI-protected refresh token kept out of backups, and revocation on sign-out. Two small additions:
  - check the `aud` / `iss` fields in `Get-JwtEmail` even though the email is only displayed;
  - in `Wait-GoogleRedirect`, check the request path, not just the presence of `code` / `error`, so a stray local request can't end the wait.
- `Start-Demo.ps1` copies the station config but doesn't set `UpdateGoogleOnHandOut = $false` or clear `DistributionOus`. The demo can't reach Google today only because the sign-in file sits next to the (temporary) data. Turn them off explicitly, as `-UiTest` already does.
