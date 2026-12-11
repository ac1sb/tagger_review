# Part of the Asset Tagging Station - dot-sourced by Scan-And-Print.ps1, in order.
# The look of every window: colours, type, rounded buttons and panels, and
# the lists. Not run on its own.
#
#   Graphite  #1E2328  text, Tag devices, main buttons
#   Slate     #5A6470  secondary text
#   Mist      #E9EDF1  the main window behind everything
#   Rule      #CDD3DA  borders and dividers
#   White               panels, buttons, dialogs
#   Signals   green #17733F, amber #A86A00, red #B3261E,
#             cobalt #1F5FBF (Hand out), violet #6B3FC9 (Check in)
#
# Bahnschrift (DIN 1451, the face of industrial labels; it ships with Windows)
# sets the banner, asset IDs and counters, so a scan result reads like a tag.
# Everything else is Segoe UI.
#
# Buttons keep their own BackColor and ForeColor as the fill and text, so code
# that colours a button (the mode buttons, the banner buttons) still works;
# the painter only rounds and shades them.

$script:ThemeReady = $false
try {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.CompilerServices;
using System.Windows.Forms;

namespace AssetTagger {
public static class Skin {
    public static Color Ink = Color.FromArgb(30, 35, 40);
    public static Color Slate = Color.FromArgb(90, 100, 112);
    public static Color Mist = Color.FromArgb(233, 237, 241);
    public static Color Rule = Color.FromArgb(205, 211, 218);
    public static Color Accent = Color.FromArgb(31, 95, 191);
    public static int Radius = 8;

    class State { public bool Hot; public bool Down; }
    static ConditionalWeakTable<Control, State> states = new ConditionalWeakTable<Control, State>();

    public static GraphicsPath Round(RectangleF r, float rad) {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Max(1f, Math.Min(rad * 2, Math.Min(r.Width, r.Height)));
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
    public static Color Mix(Color a, Color b, float t) {
        return Color.FromArgb((int)(a.R + (b.R - a.R) * t), (int)(a.G + (b.G - a.G) * t), (int)(a.B + (b.B - a.B) * t));
    }
    public static bool IsLight(Color c) { return (c.R * 299 + c.G * 587 + c.B * 114) / 1000 > 190; }
    public static Color Behind(Control c) {
        Control p = c.Parent;
        while (p != null && p.BackColor.A < 255) p = p.Parent;
        return p == null ? SystemColors.Control : p.BackColor;
    }

    // ---- buttons (Button, and RadioButton/CheckBox drawn as buttons)
    public static void Button(ButtonBase b) {
        State s;
        if (states.TryGetValue(b, out s)) { b.Invalidate(); return; }
        s = new State();
        states.Add(b, s);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 0;
        b.MouseEnter += delegate { s.Hot = true; b.Invalidate(); };
        b.MouseLeave += delegate { s.Hot = false; s.Down = false; b.Invalidate(); };
        b.MouseDown += delegate { s.Down = true; b.Invalidate(); };
        b.MouseUp += delegate { s.Down = false; b.Invalidate(); };
        b.EnabledChanged += delegate { b.Invalidate(); };
        b.GotFocus += delegate { b.Invalidate(); };
        b.LostFocus += delegate { b.Invalidate(); };
        b.Paint += PaintButton;
        b.Invalidate();
    }
    static void PaintButton(object sender, PaintEventArgs e) {
        ButtonBase b = (ButtonBase)sender;
        State s; states.TryGetValue(b, out s);
        Graphics g = e.Graphics;
        g.Clear(Behind(b));
        g.SmoothingMode = SmoothingMode.AntiAlias;
        Color fill = b.BackColor;
        if (fill.A < 255 || fill == SystemColors.Control) fill = Color.White;
        bool light = IsLight(fill);
        Color text = b.ForeColor;
        bool hot = s != null && s.Hot, down = s != null && s.Down;
        if (!b.Enabled) {
            fill = light ? Color.FromArgb(243, 245, 247) : Mix(fill, Color.White, 0.55f);
            text = Color.FromArgb(150, 157, 166);
        } else if (down) fill = light ? Mix(fill, Ink, 0.12f) : Mix(fill, Color.Black, 0.25f);
        else if (hot) fill = light ? Mix(fill, Ink, 0.06f) : Mix(fill, Color.Black, 0.14f);
        Color border = light ? (b.Enabled ? Color.FromArgb(178, 187, 197) : Rule) : Mix(fill, Color.Black, 0.18f);
        RectangleF r = new RectangleF(0.5f, 0.5f, b.Width - 1.5f, b.Height - 1.5f);
        using (GraphicsPath p = Round(r, Radius)) {
            using (SolidBrush br = new SolidBrush(fill)) g.FillPath(br, p);
            using (Pen pen = new Pen(border)) g.DrawPath(pen, p);
        }
        if (b.Focused && b.Enabled && b.TabStop) {
            RectangleF f = new RectangleF(2.5f, 2.5f, b.Width - 5.5f, b.Height - 5.5f);
            using (GraphicsPath p = Round(f, Math.Max(2, Radius - 2)))
            using (Pen pen = new Pen(light ? Accent : Color.White, 1.5f)) g.DrawPath(pen, p);
        }
        g.SmoothingMode = SmoothingMode.None;
        TextFormatFlags tf = TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter |
                             TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.HidePrefix;
        Rectangle tr = new Rectangle(6, 0, b.Width - 12, b.Height - 1);
        TextRenderer.DrawText(g, b.Text, b.Font, tr, text, tf);
    }

    // ---- panels with rounded corners: the corners take the colour behind
    // (or the colour given, where the parent paints a band of its own).
    public static void RoundCorners(Control c, int radius) { RoundCorners(c, radius, Color.Empty); }
    public static void RoundCorners(Control c, int radius, Color behind) {
        c.Paint += delegate(object sender, PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (GraphicsPath gp = new GraphicsPath(FillMode.Alternate)) {
                gp.AddRectangle(new RectangleF(-1, -1, c.Width + 2, c.Height + 2));
                using (GraphicsPath r = Round(new RectangleF(0, 0, c.Width - 0.5f, c.Height - 0.5f), radius)) gp.AddPath(r, false);
                using (SolidBrush br = new SolidBrush(behind.IsEmpty ? Behind(c) : behind)) g.FillPath(br, gp);
            }
        };
        c.Resize += delegate { c.Invalidate(); };
    }

    // ---- lists: a plain header with a dark rule under it, taller rows,
    // a hairline between rows, and a coloured mark before known statuses.
    public static Dictionary<string, Color> StatusColours = new Dictionary<string, Color>(StringComparer.OrdinalIgnoreCase);
    class ListInfo { public int StatusColumn = -1; public int IdColumn = -1; public Font IdFont; }
    static ConditionalWeakTable<ListView, ListInfo> lists = new ConditionalWeakTable<ListView, ListInfo>();

    public static void List(ListView lv, int rowHeight, int statusColumn, int idColumn, Font idFont) {
        ListInfo li;
        if (lists.TryGetValue(lv, out li)) { li.StatusColumn = statusColumn; li.IdColumn = idColumn; li.IdFont = idFont; lv.Invalidate(); return; }
        li = new ListInfo { StatusColumn = statusColumn, IdColumn = idColumn, IdFont = idFont };
        lists.Add(lv, li);
        try { typeof(Control).GetProperty("DoubleBuffered", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance).SetValue(lv, true, null); } catch { }
        lv.GridLines = false;
        if (lv.SmallImageList == null && rowHeight > 0) {
            ImageList il = new ImageList();
            il.ImageSize = new Size(1, rowHeight);
            lv.SmallImageList = il;
        }
        if (lv.CheckBoxes || lv.View != View.Details) return;   // checkboxes: Windows draws those rows
        lv.OwnerDraw = true;
        lv.DrawColumnHeader += delegate(object sender, DrawListViewColumnHeaderEventArgs e) {
            Graphics g = e.Graphics;
            using (SolidBrush br = new SolidBrush(Color.White)) g.FillRectangle(br, e.Bounds);
            using (Pen pen = new Pen(Ink, 1.5f)) g.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
            using (Font f = new Font(lv.Font, FontStyle.Bold)) {
                Rectangle r = new Rectangle(e.Bounds.X + 6, e.Bounds.Y, e.Bounds.Width - 10, e.Bounds.Height - 2);
                ListSorter srt = lv.ListViewItemSorter as ListSorter;
                string head = e.Header.Text;
                if (srt != null && srt.Column == e.ColumnIndex) head += srt.Desc ? "  \u25BC" : "  \u25B2";
                TextRenderer.DrawText(g, head, f, r, Slate, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            }
        };
        lv.DrawItem += delegate(object sender, DrawListViewItemEventArgs e) { e.DrawDefault = false; };
        lv.DrawSubItem += delegate(object sender, DrawListViewSubItemEventArgs e) {
            Graphics g = e.Graphics;
            ListViewItem it = e.Item;
            bool sel = it.Selected;
            Color bg = sel ? Color.FromArgb(207, 223, 246) : it.BackColor;
            if (bg.A < 255) bg = Color.White;
            using (SolidBrush br = new SolidBrush(bg)) g.FillRectangle(br, e.Bounds);
            using (Pen pen = new Pen(Color.FromArgb(234, 237, 241))) g.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
            if (sel && e.ColumnIndex == 0) using (SolidBrush br = new SolidBrush(Accent)) g.FillRectangle(br, e.Bounds.Left, e.Bounds.Top, 3, e.Bounds.Height - 1);
            string text = e.SubItem.Text;
            Font font = (e.ColumnIndex == li.IdColumn && li.IdFont != null) ? li.IdFont : (it.Font ?? lv.Font);
            if (e.ColumnIndex == li.IdColumn && li.IdFont != null && it.Font != null && it.Font.Bold) font = new Font(li.IdFont, FontStyle.Bold);
            int x = e.Bounds.X + 6;
            Color mark;
            if (e.ColumnIndex == li.StatusColumn && text.Length > 0 && StatusColours.TryGetValue(text, out mark)) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                int sz = 8, y = e.Bounds.Y + (e.Bounds.Height - sz) / 2;
                using (GraphicsPath p = Round(new RectangleF(x, y, sz, sz), 2)) using (SolidBrush br = new SolidBrush(mark)) g.FillPath(br, p);
                g.SmoothingMode = SmoothingMode.None;
                x += sz + 6;
            }
            Rectangle r = new Rectangle(x, e.Bounds.Y, Math.Max(0, e.Bounds.Right - x - 4), e.Bounds.Height - 1);
            Color fg = it.ForeColor;
            if (fg.A < 255 || fg == SystemColors.WindowText) fg = Ink;
            TextRenderer.DrawText(g, text, font, r, fg, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            if (!ReferenceEquals(font, li.IdFont) && !ReferenceEquals(font, it.Font) && !ReferenceEquals(font, lv.Font)) font.Dispose();
        };
        lv.Invalidate();
    }
}
// Click a column header to sort by it; click again to reverse. Numbers sort
// as numbers, times as times ("Sent Dec 11 9:42 AM": the words, then the
// time), blanks always last. Keys are worked out once per item per sort.
public class ListSorter : System.Collections.IComparer {
    public int Column; public bool Desc;
    class Key { public bool Blank; public bool IsNum; public double Num; public string Pre; public bool IsTime; public DateTime Time; public string Text; }
    Dictionary<ListViewItem, Key> cache = new Dictionary<ListViewItem, Key>();
    static System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;
    public ListSorter(int column, bool desc) { Column = column; Desc = desc; }

    public static ListSorter Apply(ListView lv, int column, bool desc) {
        ListSorter s = new ListSorter(column, desc);
        lv.ListViewItemSorter = s;
        lv.Invalidate();
        return s;
    }

    static Key Make(string t) {
        Key k = new Key();
        t = (t ?? "").Trim();
        k.Text = t;
        if (t.Length == 0 || t == "-") { k.Blank = true; return k; }
        double n;
        if (double.TryParse(t, System.Globalization.NumberStyles.Float, Inv, out n)) { k.IsNum = true; k.Num = n; return k; }
        if (t.IndexOf(':') >= 0 || t.IndexOf('-') > 0) {
            int i = 0;
            while (i >= 0 && i < t.Length) {
                DateTime d;
                if (ParseTime(t.Substring(i), out d)) {
                    k.IsTime = true; k.Time = d; k.Pre = t.Substring(0, i).Trim(); return k;
                }
                int sp = t.IndexOf(' ', i);
                i = sp < 0 ? -1 : sp + 1;
            }
        }
        return k;
    }

    // The station's own time formats (Format-ShortTime and the Tagged column);
    // a short date with no year is this year.
    static string[] Formats = { "MMM d h:mm tt", "yyyy-MM-dd h:mm tt", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy-MM-ddTHH:mm:ssZ", "yyyy-MM-ddTHH:mm:ss.fffZ" };
    static bool ParseTime(string t, out DateTime d) {
        return DateTime.TryParseExact(t.Trim(), Formats, Inv, System.Globalization.DateTimeStyles.AllowWhiteSpaces, out d);
    }

    Key Get(ListViewItem it) {
        Key k;
        if (!cache.TryGetValue(it, out k)) {
            k = Make(Column < it.SubItems.Count ? it.SubItems[Column].Text : "");
            cache[it] = k;
        }
        return k;
    }

    public int Compare(object x, object y) {
        ListViewItem a = (ListViewItem)x, b = (ListViewItem)y;
        Key ka = Get(a), kb = Get(b);
        if (ka.Blank || kb.Blank) {
            if (ka.Blank && kb.Blank) return Tie(a, b);
            return ka.Blank ? 1 : -1;
        }
        int c;
        if (ka.IsNum && kb.IsNum) c = ka.Num.CompareTo(kb.Num);
        else if (ka.IsTime && kb.IsTime) {
            c = string.Compare(ka.Pre, kb.Pre, StringComparison.OrdinalIgnoreCase);
            if (c == 0) c = ka.Time.CompareTo(kb.Time);
        }
        else if (ka.IsNum != kb.IsNum) c = ka.IsNum ? -1 : 1;
        else c = string.Compare(ka.Text, kb.Text, StringComparison.OrdinalIgnoreCase);
        if (c == 0) return Tie(a, b);
        return Desc ? -c : c;
    }

    // Equal values keep the list's own order (the # column).
    static int Tie(ListViewItem a, ListViewItem b) {
        double na, nb;
        if (double.TryParse(a.Text, System.Globalization.NumberStyles.Float, Inv, out na) && double.TryParse(b.Text, System.Globalization.NumberStyles.Float, Inv, out nb)) return na.CompareTo(nb);
        return string.CompareOrdinal(a.Text, b.Text);
    }
}
}
'@
    $script:ThemeReady = $true
} catch {
    # No compiler (very locked-down PC): the station still works, in the plain look.
    $script:ThemeReady = $false
}

# Colours, for PowerShell code.
$script:Theme = @{
    Ink    = [System.Drawing.Color]::FromArgb(30, 35, 40)
    Slate  = [System.Drawing.Color]::FromArgb(90, 100, 112)
    Mist   = [System.Drawing.Color]::FromArgb(233, 237, 241)
    Rule   = [System.Drawing.Color]::FromArgb(205, 211, 218)
    White  = [System.Drawing.Color]::White
    Green  = [System.Drawing.Color]::FromArgb(23, 115, 63)
    Amber  = [System.Drawing.Color]::FromArgb(168, 106, 0)
    Red    = [System.Drawing.Color]::FromArgb(179, 38, 30)
    Cobalt = [System.Drawing.Color]::FromArgb(31, 95, 191)
    Violet = [System.Drawing.Color]::FromArgb(107, 63, 201)
    Teal   = [System.Drawing.Color]::FromArgb(14, 116, 128)
    Yellow = [System.Drawing.Color]::FromArgb(230, 172, 0)
}

function New-ThemeFont([string]$Family, [single]$Size, [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular, [string]$Fallback = 'Segoe UI') {
    # Bahnschrift ships with Windows 10 and 11; anything older falls back.
    $f = New-Object System.Drawing.Font($Family, $Size, $Style)
    if ($f.Name -ne $Family) { $f.Dispose(); $f = New-Object System.Drawing.Font($Fallback, $Size, $Style) }
    return $f
}
$script:FontTag      = New-ThemeFont 'Bahnschrift SemiBold' 22 -Fallback 'Segoe UI Semibold'
$script:FontId       = New-ThemeFont 'Bahnschrift' 10
$script:FontCount    = New-ThemeFont 'Bahnschrift' 10.5
$script:FontSemibold = New-ThemeFont 'Segoe UI Semibold' 9

if ($script:ThemeReady) {
    $sc = [AssetTagger.Skin]::StatusColours
    $sc['Tagged'] = $script:Theme.Green; $sc['Spare'] = $script:Theme.Teal; $sc['In cart'] = $script:Theme.Violet
    $sc['Available'] = $script:Theme.Rule; $sc['Old list'] = $script:Theme.Slate; $sc['Needs serial'] = $script:Theme.Amber
    $sc['Check import'] = $script:Theme.Violet
    # Hand out and Check in: Assigned green, Available yellow, Broken and
    # Decommissioned black, Not collected (a student hasn't returned it) red.
    $sc['Assigned'] = $script:Theme.Green; $sc['Not tagged'] = $script:Theme.Rule
    $sc['Broken'] = $script:Theme.Ink; $sc['Decommissioned'] = $script:Theme.Ink
    $sc['Not collected'] = $script:Theme.Red
    # Google's device states, in Manage's lists.
    $sc['ACTIVE'] = $script:Theme.Green; $sc['DISABLED'] = $script:Theme.Red; $sc['DEPROVISIONED'] = $script:Theme.Slate
}

function Set-StatusColoursForMode([string]$Mode) {
    # 'Available' is an unused asset ID in Tag new devices (grey), and a device
    # ready to hand out in Hand out and Check in (yellow).
    if (-not $script:ThemeReady) { return }
    [AssetTagger.Skin]::StatusColours['Available'] = if ($Mode -in 'HandOut', 'CheckIn') { $script:Theme.Yellow } else { $script:Theme.Rule }
}

# Buttons that are the main action of their window (besides each window's
# AcceptButton): filled graphite. Danger buttons: filled red.
$script:ThemePrimary = @('btnSend', 'btnFind', 'btnBatchRun', 'btnReportShow', 'btnSave', 'btnLookup', 'btnCartPut')
$script:ThemeDanger = @('btnDeprovisionOk', 'btnRecycleDeprovision')

function Set-ButtonLook($b, [string]$Kind = '') {
    # Kind: primary, danger, or '' (white). Then rounded.
    if (-not $script:ThemeReady) { return }
    switch ($Kind) {
        'primary' { $b.BackColor = $script:Theme.Ink; $b.ForeColor = [System.Drawing.Color]::White }
        'danger'  { $b.BackColor = $script:Theme.Red; $b.ForeColor = [System.Drawing.Color]::White }
        default {
            $p = $b.Parent
            if ($b.BackColor -eq [System.Drawing.SystemColors]::Control -or ($p -and $b.BackColor -eq $p.BackColor)) { $b.BackColor = [System.Drawing.Color]::White }
            if ($b.ForeColor -eq [System.Drawing.SystemColors]::ControlText) { $b.ForeColor = $script:Theme.Ink }
        }
    }
    [AssetTagger.Skin]::Button($b)
}

function Set-StationTheme($Root) {
    # Walks a window and gives every control the station's look. Safe to run
    # twice. Lists with their own drawing (the main list) are left alone.
    if (-not $script:ThemeReady -or -not $Root) { return }
    $accept = if ($Root -is [System.Windows.Forms.Form]) { $Root.AcceptButton } else { $null }
    if ($Root.BackColor -eq [System.Drawing.SystemColors]::Control) { $Root.BackColor = [System.Drawing.Color]::White }
    $stack = New-Object System.Collections.Stack
    foreach ($c in $Root.Controls) { $stack.Push($c) }
    while ($stack.Count) {
        $c = $stack.Pop()
        foreach ($k in $c.Controls) { $stack.Push($k) }
        if ($c -is [System.Windows.Forms.Button]) {
            $kind = if ($script:ThemeDanger -contains $c.Name) { 'danger' } elseif ($accept -and [object]::ReferenceEquals($c, $accept)) { 'primary' } elseif ($script:ThemePrimary -contains $c.Name) { 'primary' } else { '' }
            Set-ButtonLook $c $kind
        } elseif (($c -is [System.Windows.Forms.RadioButton] -or $c -is [System.Windows.Forms.CheckBox]) -and $c.Appearance -eq 'Button') {
            Set-ButtonLook $c
        } elseif ($c -is [System.Windows.Forms.Label] -or $c -is [System.Windows.Forms.CheckBox] -or $c -is [System.Windows.Forms.RadioButton] -or $c -is [System.Windows.Forms.GroupBox]) {
            if ($c.ForeColor -eq [System.Drawing.SystemColors]::ControlText) { $c.ForeColor = $script:Theme.Ink }
        } elseif ($c -is [System.Windows.Forms.TextBoxBase] -and $c.ReadOnly -and $c.BackColor -eq [System.Drawing.SystemColors]::Control) {
            # Read-only text (lookups, reports): a light page, not grey.
            $c.BackColor = [System.Drawing.Color]::FromArgb(248, 249, 251)
        } elseif ($c -is [System.Windows.Forms.ListView]) {
            if (-not $c.OwnerDraw) { [AssetTagger.Skin]::List($c, 24, -1, -1, $null) }
        }
    }
}

function Register-StationForm($Form) {
    # Every window calls this once it is made: the look is applied as it
    # loads, when all its controls are in place.
    if (-not $Form) { return }
    $Form.Add_Load({ try { Set-StationTheme $this } catch { } })
}
