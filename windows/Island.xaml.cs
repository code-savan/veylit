using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace Veylit;

public partial class Island : Window
{
    readonly DispatcherTimer hover = new() { Interval = TimeSpan.FromMilliseconds(100) };
    readonly DispatcherTimer leave = new() { Interval = TimeSpan.FromMilliseconds(320) };
    readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly bool test;
    readonly string folder;
    bool expanded, pinned, privacy, modal, peeking;
    string card = "Player";
    string? notice;
    DateTime noticeUntil, peekUntil, hudUntil;
    int? hudVolume;
    readonly Forms.NotifyIcon tray = new();
    readonly Dictionary<int, Action> shortcuts = new();
    nint handle;
    enum Look { Notch, Glass, Floating }
    record Preferences(Look Style = Look.Notch, bool Hover = true, bool Clock = false);
    Preferences options = new();
    bool Floating => options.Style == Look.Floating;
    string SettingsPath => Path.Combine(folder, "settings.json");
    Brush Mint => (Brush)FindResource("Mint");
    static Visibility VisibleIf(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    [STAThread]
    public static int Main(string[] args)
    {
        bool test = args.Contains("--smoke-test");
        using var instance = new System.Threading.Mutex(true, @"Local\Veylit.Windows" + (test ? ".Test" : ""), out bool first);
        if (!first) return 0;
        var app = new Application();
        return app.Run(new Island(test));
    }

    public Island(bool testing)
    {
        test = testing;
        folder = test ? Path.Combine(Path.GetTempPath(), Path.GetRandomFileName())
                      : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Veylit");
        InitializeComponent();
        try
        {
            if (File.Exists(SettingsPath))
                options = System.Text.Json.JsonSerializer.Deserialize<Preferences>(File.ReadAllText(SettingsPath)) ?? new();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { }
        Center();
        Surface.SizeChanged += (_, _) => Shape();
        foreach (RadioButton tab in Tabs.Children)
            tab.Click += (_, _) => Expand((string)tab.Tag, true);
        hover.Tick += (_, _) => {
            hover.Stop();
            if (Surface.IsMouseOver && !expanded && options.Hover) Expand(DefaultCard(), false);
        };
        leave.Tick += (_, _) => {
            leave.Stop();
            if (!pinned && !Surface.IsMouseOver) Collapse();
        };
        Deactivated += (_, _) => { if (expanded && pinned && !modal) Collapse(); };
        SourceInitialized += (_, _) => {
            handle = new WindowInteropHelper(this).Handle;
            HwndSource.FromHwnd(handle).AddHook(Messages);
            SetupTray();
        };
        Loaded += (_, _) => {
            SetupTools();
            if (!test) SetupMedia();
            Refresh();
            clock.Tick += (_, _) => Refresh();
            clock.Start();
            if (test) Dispatcher.InvokeAsync(RunSmokeTest, DispatcherPriority.ApplicationIdle);
        };
        Closed += (_, _) => {
            foreach (int id in shortcuts.Keys) Native.UnregisterHotKey(handle, id);
            Native.RemoveClipboardFormatListener(handle);
            tray.Visible = false;
            tray.Dispose();
            SaveNote();
            StopMedia();
            SetAwake(false);
            StopShare();
        };
    }

    void Center()
    {
        Left = (SystemParameters.PrimaryScreenWidth - Width) / 2;
        Top = 0;
    }

    // Same virtual notch dimensions and cubic corner control points as IslandShape in Design.swift.
    void Shape()
    {
        double w = Surface.ActualWidth, h = Surface.ActualHeight;
        if (w < 10 || h < 10) return;
        bool glass = Floating || (options.Style == Look.Glass && (expanded || peeking));
        Shell.Fill = glass && !SystemParameters.HighContrast ? (Brush)FindResource("Glass") : Brushes.Black;
        Shell.Stroke = dragTarget ? Brushes.White : glass ? (Brush)FindResource("Rim") : null;
        double radius = expanded ? 32 : peeking ? (Floating ? 26 : 24) : Floating ? 9 : 12;
        if (Floating)
            Shell.Data = new RectangleGeometry(new Rect(0, 0, w, h), radius, radius);
        else
        {
            const double f = 7;
            double r = Math.Min(radius, (h - f) / 1.05);
            double reach = Math.Min(r * 1.18, h - f), c = r * .34;
            Shell.Data = Geometry.Parse(FormattableString.Invariant(
                $"M0,0 Q{f},0 {f},{f} V{h-reach} C{f},{h-c} {f+c},{h} {f+reach},{h} H{w-f-reach} C{w-f-c},{h} {w-f},{h-c} {w-f},{h-reach} V{f} Q{w-f},0 {w},0 Z"));
        }
        Surface.Clip = Shell.Data;
    }

    // A damped spring sampled by WPF. Retarget from the current animated value on interruption.
    sealed class Spring : IEasingFunction
    {
        public double Response { get; init; }
        public double Damping { get; init; }
        public double Ease(double t)
        {
            double phase = 2 * Math.PI * t * .55 / Response;
            double frequency = Math.Sqrt(1 - Damping * Damping);
            return 1 - Math.Exp(-Damping * phase) *
                (Math.Cos(frequency * phase) + Damping / frequency * Math.Sin(frequency * phase));
        }
    }

    bool testMotion;
    void ResizeIsland(double width, double height)
    {
        double inset = Floating ? (expanded || peeking ? 30 : 3) : 0;
        if (Surface.Margin.Top != inset) Surface.Margin = new Thickness(0, inset, 0, 0);
        var spring = expanded || peeking ? new Spring { Response = .36, Damping = .8 }
                                         : new Spring { Response = .30, Damping = .94 };
        void Resize(DependencyProperty property, double target)
        {
            if ((double)Surface.GetAnimationBaseValue(property) == target) return;
            double from = (double)Surface.GetValue(property);
            Surface.SetValue(property, target);
            Surface.BeginAnimation(property, !testMotion && (test || !SystemParameters.ClientAreaAnimation) ? null :
                new DoubleAnimation(from, target, TimeSpan.FromMilliseconds(550)) {
                    EasingFunction = spring, FillBehavior = FillBehavior.Stop
                });
        }
        Resize(WidthProperty, width + (Floating ? 0 : 14));
        Resize(HeightProperty, height);
    }

    void LayoutCard()
    {
        if (!expanded) return;
        int height = privacy ? 92 : card switch {
            "Player" => hasMedia ? 138 : 72,
            "FocusCard" => running || paused || finished ? 104 : 88,
            "Shelf" => shelf.Count == 0 ? 100 : 128,
            "Today" or "DropCard" => 120,
            "Devices" => 100,
            "Help" => 134,
            _ => 164
        };
        Cards.Height = height;
        Header.Height = new GridLength(Floating ? 44 : 36);
        ResizeIsland(500, Header.Height.Value + 10 + height + 18 + (Status.Visibility == Visibility.Visible ? 22 : 0));
    }

    string DefaultCard() => ringing ? "Today" : hasMedia && playing ? "Player" :
        running || paused || finished ? "FocusCard" : card is "Help" or "Devices" or "Note" ? "Player" : card;

    void Expand(string name, bool pin)
    {
        hover.Stop();
        leave.Stop();
        Surface.Visibility = Visibility.Visible;
        bool changed = !expanded || card != name;
        if (!expanded) SetHoverScale(false);
        if (card != name) notice = null;
        expanded = true;
        peeking = false;
        pinned = pin;
        card = name;
        Compact.Visibility = Peek.Visibility = Visibility.Collapsed;
        Expanded.Visibility = Visibility.Visible;
        Tabs.IsEnabled = !privacy;
        foreach (RadioButton tab in Tabs.Children)
            tab.IsChecked = !privacy && (string)tab.Tag == name;
        foreach (FrameworkElement item in Cards.Children)
            item.Visibility = VisibleIf(item.Name == (privacy ? "Private" : name));
        if (changed && !test)
            Cards.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(180)));
        if (pin && !test) Activate();
        if (pin && !privacy)
        {
            if (name == "Note") Editor.Focus();
            if (name == "Clips") Search.Focus();
        }
        if (name == "Shelf") ShowFiles();
        if (name == "Player" && !test) RefreshMedia();
        ShowPlayer();
        RefreshStatus();
        Shape();
    }

    void Collapse()
    {
        hover.Stop();
        leave.Stop();
        SaveNote();
        expanded = pinned = peeking = false;
        notice = null;
        Expanded.Visibility = Visibility.Collapsed;
        RenderCompact();
        Shape();
    }

    void SetHoverScale(bool over)
    {
        if (test || !SystemParameters.ClientAreaAnimation) return;
        double target = over ? 1.06 : 1;
        var animation = new DoubleAnimation(target, TimeSpan.FromMilliseconds(140)) {
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        HoverScale.BeginAnimation(ScaleTransform.ScaleXProperty, animation);
        HoverScale.BeginAnimation(ScaleTransform.ScaleYProperty, animation);
    }

    void OnEnter(object sender, MouseEventArgs e)
    {
        leave.Stop();
        if (!expanded && !peeking) SetHoverScale(true);
        if (!test && !expanded && options.Hover)
        {
            hover.Interval = TimeSpan.FromMilliseconds(peeking ? 50 : 100);
            hover.Start();
        }
    }

    void OnLeave(object sender, MouseEventArgs e)
    {
        hover.Stop();
        SetHoverScale(false);
        if (expanded && !pinned) leave.Start();
    }

    void OnPress(object sender, MouseButtonEventArgs e)
    {
        if (!expanded) { Expand(DefaultCard(), true); e.Handled = true; }
        else if (!pinned && !Pin.IsMouseOver) { pinned = true; Activate(); RefreshStatus(); }
    }

    void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) Collapse();
        if (e.Key == Key.Space && expanded && !privacy && card == "Player" && hasMedia &&
            e.OriginalSource is not System.Windows.Controls.Primitives.ButtonBase)
        {
            e.Handled = true;
            Transport(Play, e);
        }
    }

    void OpenCard(object sender, RoutedEventArgs e)
    {
        string name = (string)((Button)sender).Tag;
        Expand(card == name ? DefaultCard() : name, true);
    }

    void TogglePin(object sender, RoutedEventArgs e)
    {
        pinned = !pinned;
        if (pinned) Activate();
        RefreshStatus();
    }

    void PrivacyClick(object sender, RoutedEventArgs e) => TogglePrivacy();
    void TogglePrivacy()
    {
        privacy = !privacy;
        notice = null;
        peeking = false;
        hudUntil = DateTime.MinValue;
        if (expanded) Expand(card, true);
        RenderCompact();
    }

    void Notify(string message)
    {
        notice = message;
        noticeUntil = DateTime.UtcNow.AddSeconds(3);
        RefreshStatus();
        RenderCompact();
    }

    void RefreshStatus()
    {
        Pin.Foreground = pinned ? Brushes.White : (Brush)FindResource("Dim");
        Pin.Content = pinned ? "\uE840" : "\uE718";
        Pin.ToolTip = pinned ? "Unpin" : "Keep open";
        Status.Text = privacy ? "" : notice ?? (card == "Note" && noteDirty ? "Saving…" : "");
        Status.Visibility = VisibleIf(Status.Text.Length > 0);
        LayoutCard();
    }

    void PeekTrack()
    {
        if (expanded || privacy || Surface.IsMouseOver && !test) return;
        peekUntil = DateTime.UtcNow.AddSeconds(3.2);
        peeking = true;
        RenderCompact();
    }

    void ShowHud(int? volume)
    {
        if (expanded || privacy) return;
        hudVolume = volume;
        hudUntil = DateTime.UtcNow.AddSeconds(1.6);
        RenderCompact();
    }

    void RenderCompact()
    {
        if (expanded) return;
        peeking &= !privacy && hasMedia && DateTime.UtcNow < peekUntil && notice == null;
        Peek.Visibility = VisibleIf(peeking);
        Compact.Visibility = VisibleIf(!peeking);
        if (peeking)
        {
            ResizeIsland(372, Floating ? 60 : 84);
            UpdateWave();
            return;
        }
        int wing = 0;
        bool music = false, timer = false, bar = false;
        Badge.Text = Summary.Text = Detail.Text = "";
        Detail.Foreground = Brushes.White;
        Summary.FontFamily = FontFamily;
        if (privacy)
        {
            Summary.FontFamily = new FontFamily("Segoe MDL2 Assets");
            Summary.Text = "\uED1A";
        }
        else if (ringing) (Badge.Text, Detail.Text, wing) = ("\uE7EC", "Alarm", 42);
        else if (notice != null) (Summary.Text, wing) = (notice, 60);
        else if (DateTime.UtcNow < hudUntil)
        {
            wing = 60;
            if (hudVolume is int level)
            {
                Badge.Text = level <= 0 ? "\uE74F" : "\uE767";
                HudFill.Width = Math.Clamp(level * .34, 0, 34);
                bar = true;
            }
            else (Badge.Text, Detail.Text) = (PowerIcon.Text, battery);
        }
        else if (running || paused || finished)
        {
            timer = true;
            wing = 58;
            Detail.Text = finished ? "Done" : Countdown.Text;
            Detail.Foreground = paused ? (Brush)FindResource("Dim") : Mint;
        }
        else if (hasMedia && playing)
        {
            music = true;
            wing = 36;
            if (Cover.ImageSource == null) Badge.Text = "\uE8D6";
        }
        else if (shelf.Count > 0) (Badge.Text, Detail.Text, wing) = ("\uE8B7", shelf.Count.ToString(), 36);
        else if (options.Clock) Summary.Text = DateTime.Now.ToString("t");
        MiniCover.ImageSource = music ? Cover.ImageSource : null;
        MiniRing.Visibility = VisibleIf(timer);
        HudBar.Visibility = VisibleIf(bar);
        Wave.Visibility = VisibleIf(music);
        Compact.Margin = new Thickness(Floating ? 10 : 17, 0, Floating ? 10 : 17, 0);
        UpdateWave();
        ResizeIsland(180 + 2 * wing, Floating ? 18 : 24);
    }

    string battery = "";
    Forms.PowerLineStatus? lastPower;
    void Refresh()
    {
        if (!expanded && !test)
            Surface.Visibility = Native.FullScreen(handle) ? Visibility.Hidden : Visibility.Visible;
        if (notice != null && DateTime.UtcNow >= noticeUntil) notice = null;
        var power = Forms.SystemInformation.PowerStatus;
        bool hasBattery = power.BatteryChargeStatus != Forms.BatteryChargeStatus.Unknown &&
                          !power.BatteryChargeStatus.HasFlag(Forms.BatteryChargeStatus.NoSystemBattery) &&
                          power.BatteryLifePercent is >= 0 and <= 1;
        battery = hasBattery ? $"{Math.Round(power.BatteryLifePercent * 100)}%" : "";
        bool charging = power.PowerLineStatus == Forms.PowerLineStatus.Online;
        Power.Text = hasBattery ? battery + "  " : "";
        PowerIcon.Text = !hasBattery ? "\uE7F6" : charging ? "\uE945" : "\uE83F";
        PowerIcon.Foreground = charging && hasBattery ? Mint : Brushes.White;
        if (hasBattery && lastPower != null && lastPower != power.PowerLineStatus) ShowHud(null);
        lastPower = power.PowerLineStatus;
        UpdateFocus();
        UpdateToday();
        if (!test) RefreshMedia();
        RefreshStatus();
        RenderCompact();
    }
    void Apply(Preferences value)
    {
        options = value;
        if (expanded) LayoutCard(); else RenderCompact();
        Shape();
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(SettingsPath, System.Text.Json.JsonSerializer.Serialize(options));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { Notify("Could not save settings"); }
    }

    void OpenSettings(object sender, RoutedEventArgs e)
    {
        modal = true;
        var point = ((Button)sender).PointToScreen(new Point(0, 26));
        tray.ContextMenuStrip!.Show((int)point.X, (int)point.Y);
    }

    void Toggle() { if (expanded && pinned) Collapse(); else Expand(DefaultCard(), true); }

    void SetupTray()
    {
        var menu = new Forms.ContextMenuStrip();
        void Entry(string label, Action action, int key)
        {
            var item = menu.Items.Add(label, null, (_, _) => action());
            int id = shortcuts.Count + 1;
            if (test) return;
            if (Native.RegisterHotKey(handle, id, 0x4003, key)) shortcuts.Add(id, action);
            else item.Text += " (shortcut busy)";
        }
        Entry("Open island   Ctrl+Alt+Space", Toggle, 32);
        Entry("Quick note   Ctrl+Alt+N", () => Expand("Note", true), 'N');
        Entry("Clipboard   Ctrl+Alt+V", () => Expand("Clips", true), 'V');
        Entry("Privacy   Ctrl+Alt+P", TogglePrivacy, 'P');
        menu.Items.Add(new Forms.ToolStripSeparator());
        foreach (Look look in Enum.GetValues<Look>())
        {
            var item = new Forms.ToolStripMenuItem(look == Look.Glass ? "Liquid Glass" : look.ToString()) { Tag = look };
            item.Click += (_, _) => Apply(options with { Style = look });
            menu.Items.Add(item);
        }
        menu.Items.Add(new Forms.ToolStripSeparator());
        var hoverItem = new Forms.ToolStripMenuItem("Open on hover") { Checked = options.Hover, CheckOnClick = true };
        hoverItem.Click += (_, _) => Apply(options with { Hover = hoverItem.Checked });
        menu.Items.Add(hoverItem);
        var idle = new Forms.ToolStripMenuItem("Show clock when idle") { Checked = options.Clock, CheckOnClick = true };
        idle.Click += (_, _) => Apply(options with { Clock = idle.Checked });
        menu.Items.Add(idle);
        menu.Opening += (_, _) => {
            foreach (Forms.ToolStripItem item in menu.Items)
                if (item is Forms.ToolStripMenuItem choice && choice.Tag is Look look)
                    choice.Checked = look == options.Style;
        };
        menu.Closed += (_, _) => { modal = false; if (expanded && pinned && !test) Activate(); };
        menu.Items.Add("Quit Veylit", null, (_, _) => Close());
        tray.ContextMenuStrip = menu;
        try { tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!); }
        catch (ArgumentException) { /* Use the standard application icon. */ }
        tray.Icon ??= System.Drawing.SystemIcons.Application;
        tray.Text = "Veylit";
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) Toggle(); };
        tray.Visible = !test;
    }

    nint Messages(nint hwnd, int msg, nint wParam, nint lParam, ref bool handled)
    {
        switch (msg)
        {
            case 0x0312 when shortcuts.TryGetValue((int)wParam, out var action):
                action(); handled = true; break;
            case 0x031D: ReadClipboard(); break;
            case 0x007E: // WM_DISPLAYCHANGE
            case 0x02E0: // WM_DPICHANGED
                Dispatcher.InvokeAsync(Center); break;
        }
        return 0;
    }
}

static class Native
{
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern nint GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool GetWindowRect(nint hwnd, out Rect bounds);
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern int GetClassName(nint hwnd, System.Text.StringBuilder name, int count);

    public static bool FullScreen(nint island)
    {
        nint window = GetForegroundWindow();
        if (window == 0 || window == island || !GetWindowRect(window, out var rect)) return false;
        var display = Forms.Screen.PrimaryScreen;
        if (display == null || rect.Left != 0 || rect.Top != 0 ||
            rect.Right != display.Bounds.Width || rect.Bottom != display.Bounds.Height) return false;
        var name = new System.Text.StringBuilder(256);
        GetClassName(window, name, name.Capacity);
        return name.ToString() is not ("WorkerW" or "Progman" or "Shell_TrayWnd");
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool RegisterHotKey(nint window, int id, int modifiers, int key);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool UnregisterHotKey(nint window, int id);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool AddClipboardFormatListener(nint window);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool RemoveClipboardFormatListener(nint window);
}
