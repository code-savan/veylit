using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace Veylit;

public partial class Island
{
    readonly DispatcherTimer save = new() { Interval = TimeSpan.FromMilliseconds(450) };
    bool noteDirty;
    string NotePath => Path.Combine(folder, "note.txt");

    void SetupTools()
    {
        try
        {
            if (File.Exists(NotePath)) Editor.Text = File.ReadAllText(NotePath);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Editor.IsReadOnly = true;
            Editor.Text = "Could not read the saved note. Check access to " + NotePath;
        }
        save.Tick += (_, _) => SaveNote();
        Editor.TextChanged += (_, _) => {
            noteDirty = true;
            RefreshStatus();
            save.Stop();
            save.Start();
        };
        Search.TextChanged += (_, _) => ShowCopies();
        AlarmTime.Text = DateTime.Now.AddMinutes(30).ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);
        Minutes.TextChanged += (_, _) => UpdateFocus();
        UpdateFocus();
    }

    void SaveNote()
    {
        save.Stop();
        if (!noteDirty) return;
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(NotePath + ".tmp", Editor.Text);
            File.Move(NotePath + ".tmp", NotePath, true);
            noteDirty = false;
            RefreshStatus();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Notify("Unable to save the note");
        }
    }

    // Recalculate from the deadline so missed UI ticks and sleep don't extend a session.
    DateTime end;
    TimeSpan duration, remaining;
    bool running, paused, finished;

    void Preset(object sender, RoutedEventArgs e)
    {
        Minutes.Text = (string)((Button)sender).Tag;
        StartFocus(sender, e);
    }

    void Adjust(object sender, RoutedEventArgs e)
    {
        int value = int.TryParse(Minutes.Text, out var n) ? n : 30;
        Minutes.Text = Math.Clamp(value + int.Parse((string)((Button)sender).Tag), 1, 999).ToString();
    }

    bool keepAwake, awake;
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern uint SetThreadExecutionState(uint flags);

    void SetAwake(bool active)
    {
        if (active == awake) return;
        if (test || SetThreadExecutionState(active ? 0x80000003u : 0x80000000u) != 0) awake = active;
        else Notify("Could not change sleep preference");
    }

    void ToggleAwake(object sender, RoutedEventArgs e)
    {
        keepAwake = !keepAwake;
        UpdateFocus();
    }

    static Geometry Ring(double size, double thickness, double progress)
    {
        double radius = (size - thickness) / 2, center = size / 2;
        double angle = Math.Clamp(progress, .001, .99999) * Math.PI * 2;
        var arc = new StreamGeometry();
        using var path = arc.Open();
        path.BeginFigure(new Point(center, thickness / 2), false, false);
        path.ArcTo(new Point(center + radius * Math.Sin(angle), center - radius * Math.Cos(angle)),
            new Size(radius, radius), 0, progress > .5, SweepDirection.Clockwise, true, false);
        return arc;
    }

    void StartFocus(object sender, RoutedEventArgs e)
    {
        UpdateFocus();
        if (running)
        {
            paused = true;
            running = false;
        }
        else
        {
            if (!paused)
            {
                if (!int.TryParse(Minutes.Text, out int min) || min is < 1 or > 999)
                {
                    Notify("Enter 1–999 minutes");
                    return;
                }
                duration = remaining = TimeSpan.FromMinutes(min);
            }
            notice = null;
            RefreshStatus();
            paused = finished = false;
            end = DateTime.UtcNow + remaining;
            running = true;
        }
        UpdateFocus();
    }

    void ResetFocus(object sender, RoutedEventArgs e)
    {
        paused = running = finished = false;
        UpdateFocus();
    }

    void AddMinutes(object sender, RoutedEventArgs e)
    {
        if (!running && !paused) return;
        duration += TimeSpan.FromMinutes(5);
        remaining += TimeSpan.FromMinutes(5);
        end = end.AddMinutes(5);
        UpdateFocus();
    }

    void UpdateFocus()
    {
        if (running)
        {
            remaining = end - DateTime.UtcNow;
            if (remaining <= TimeSpan.Zero)
            {
                remaining = TimeSpan.Zero;
                running = false;
                finished = true;
                if (!test) System.Media.SystemSounds.Asterisk.Play();
                Notify("Focus complete");
            }
        }
        bool active = running || paused;
        SetAwake(running && keepAwake);
        Presets.Visibility = VisibleIf(!active && !finished);
        TimerPanel.Visibility = VisibleIf(active || finished);
        Extend.Visibility = Awake.Visibility = VisibleIf(active);
        Awake.Foreground = keepAwake ? Mint : (Brush)FindResource("Dim");
        FocusTitle.Text = finished ? "Session complete" : running ? "Focusing" : "Paused";
        FocusHint.Text = finished ? "Nice work. Take a short break." :
            running ? $"Ends at {end.ToLocalTime():t}" : $"{Math.Ceiling(remaining.TotalMinutes)} min left";
        Start.Content = running ? "Pause" : paused ? "Resume" : "Again";
        EndFocus.Content = finished ? "Done" : "End";
        if (!active && !finished)
            remaining = TimeSpan.FromMinutes(int.TryParse(Minutes.Text, out int min) ? Math.Clamp(min, 0, 999) : 0);
        int secs = (int)Math.Ceiling(remaining.TotalSeconds);
        Countdown.Text = $"{secs / 60:00}:{secs % 60:00}";
        if (active || finished)
        {
            double progress = finished ? 1 : 1 - remaining / duration;
            TimerArc.Data = Ring(92, 6, progress);
            MiniArc.Data = Ring(14, 2.4, progress);
            TimerArc.Stroke = MiniArc.Stroke = paused ? (Brush)FindResource("Dim") : Mint;
        }
        LayoutCard();
    }

    readonly List<string> shelf = new();

    bool dragTarget;
    void OnDragOver(object sender, DragEventArgs e)
    {
        bool accept = !privacy && e.Data.GetDataPresent(DataFormats.FileDrop) &&
                      (e.AllowedEffects & DragDropEffects.Copy) != 0;
        e.Effects = accept ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
        if (accept != dragTarget) { dragTarget = accept; Shape(); }
    }

    void OnDragLeave(object sender, DragEventArgs e) { dragTarget = false; Shape(); }

    void OnDrop(object sender, DragEventArgs e)
    {
        OnDragOver(sender, e);
        OnDragLeave(sender, e);
        if (e.Effects == DragDropEffects.Copy && e.Data.GetData(DataFormats.FileDrop) is string[] paths)
        {
            if (expanded && card == "DropCard") { Share(paths); return; }
            AddPaths(paths);
            Expand("Shelf", true);
        }
    }

    void AddFiles(object sender, RoutedEventArgs e)
    {
        var picker = new Microsoft.Win32.OpenFileDialog { Multiselect = true };
        modal = true;
        try { if (picker.ShowDialog(this) == true) AddPaths(picker.FileNames); }
        finally { modal = false; }
    }

    void AddPaths(IEnumerable<string> paths)
    {
        foreach (string path in paths)
        {
            if (shelf.Count >= 100) { Notify("Shelf holds up to 100 items"); break; }
            if (!shelf.Contains(path, StringComparer.OrdinalIgnoreCase)) shelf.Add(path);
        }
        ShowFiles();
        RefreshStatus();
    }

    void ClearShelf(object sender, RoutedEventArgs e)
    {
        shelf.Clear();
        ShowFiles();
        RefreshStatus();
    }

    void ShowFiles()
    {
        Files.Children.Clear();
        EmptyShelf.Visibility = VisibleIf(shelf.Count == 0);
        ShelfContents.Visibility = VisibleIf(shelf.Count != 0);
        ShelfHint.Text = $"{shelf.Count} item{(shelf.Count == 1 ? "" : "s")} · drag out to copy";
        LayoutCard();
        foreach (string path in shelf)
        {
            var row = new Grid { Width = 88, Height = 76, VerticalAlignment = VerticalAlignment.Top };
            var remove = new Button {
                Content = "×", ToolTip = "Remove from shelf", Width = 20, Height = 20,
                Padding = new Thickness(0), HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top
            };
            remove.Click += (_, _) => { shelf.Remove(path); ShowFiles(); RefreshStatus(); };
            var tile = new StackPanel();
            tile.Children.Add(new TextBlock {
                Text = Directory.Exists(path) ? "\uE8B7" : "\uE8A5", FontFamily = new FontFamily("Segoe MDL2 Assets"),
                FontSize = 28, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 5)
            });
            tile.Children.Add(new TextBlock { Text = Path.GetFileName(path), TextTrimming = TextTrimming.CharacterEllipsis,
                MaxWidth = 74, FontSize = 11, HorizontalAlignment = HorizontalAlignment.Center });
            var item = new Button {
                Content = tile, Height = 70, Padding = new Thickness(0),
                ToolTip = path + "\nClick to show in Explorer, drag to copy"
            };
            Point start = default;
            item.PreviewMouseLeftButtonDown += (_, e) => start = e.GetPosition(item);
            item.PreviewMouseMove += (_, e) => {
                if (!item.IsMouseCaptured || e.LeftButton != MouseButtonState.Pressed ||
                    (e.GetPosition(item) - start).Length < SystemParameters.MinimumHorizontalDragDistance) return;
                item.ReleaseMouseCapture();
                DragDrop.DoDragDrop(item, new DataObject(DataFormats.FileDrop, new[] { path }), DragDropEffects.Copy);
            };
            item.Click += (_, _) => {
                if (!File.Exists(path) && !Directory.Exists(path)) { Notify("Item no longer available"); return; }
                Process.Start("explorer.exe", $"/select,\"{path}\"");
            };
            row.Children.Add(item);
            row.Children.Add(remove);
            Files.Children.Add(row);
        }
    }

    bool capturing;
    readonly List<string> history = new();

    void ToggleCapture(object sender, RoutedEventArgs e)
    {
        if (capturing)
        {
            Native.RemoveClipboardFormatListener(handle);
            ClearClips(sender, e);
            capturing = false;
        }
        else capturing = Native.AddClipboardFormatListener(handle);
        Capture.Content = capturing ? "Disable" : "Enable";
        ShowCopies();
        RefreshStatus();
    }

    void ReadClipboard()
    {
        if (!capturing || privacy) return;
        try
        {
            var data = Clipboard.GetDataObject();
            if (data == null || data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") ||
                data.GetDataPresent("CanIncludeInClipboardHistory") || data.GetDataPresent("Clipboard Viewer Ignore")) return;
            if (data.GetData(DataFormats.UnicodeText) is string value) Remember(value);
        }
        catch (System.Runtime.InteropServices.COMException) { /* Clipboard is busy. */ }
    }

    void Remember(string value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Length > 16384) return;
        history.Remove(value);
        history.Insert(0, value);
        if (history.Count > 20) history.RemoveAt(20);
        ShowCopies();
    }

    void ShowCopies()
    {
        SearchHint.Visibility = VisibleIf(Search.Text.Length == 0);
        Copies.Children.Clear();
        foreach (string copy in history.Where(value => value.Contains(Search.Text, StringComparison.OrdinalIgnoreCase)))
        {
            var item = new Button {
                Margin = new Thickness(0, 0, 0, 4),
                Content = new TextBlock {
                    Text = copy.ReplaceLineEndings(" "), MaxWidth = 390, TextTrimming = TextTrimming.CharacterEllipsis
                }
            };
            item.Click += (_, _) => {
                try { Clipboard.SetText(copy); Collapse(); }
                catch (System.Runtime.InteropServices.COMException) { Notify("Clipboard busy"); }
            };
            Copies.Children.Add(item);
        }
        ClipHint.Visibility = VisibleIf(Copies.Children.Count == 0);
        ClipHint.Text = !capturing ? "Enable to keep your last 20 text copies in memory." :
            history.Count == 0 ? "Copy some text to see it here." : "No matching copies.";
    }

    void ClearClips(object sender, RoutedEventArgs e)
    {
        history.Clear();
        Search.Clear();
        ShowCopies();
    }
}
