using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Veylit;

public partial class Island
{
    // Exercise the published WPF executable on Windows without using personal data.
    async void RunSmokeTest()
    {
        try
        {
            clock.Stop();
            void Check(bool value, string message)
            {
                if (!value) throw new InvalidOperationException(message);
            }
            void Snapshot(string name)
            {
                UpdateLayout();
                var bitmap = new RenderTargetBitmap(580, 340, 96, 96, PixelFormats.Pbgra32);
                bitmap.Render(this);
                var png = new PngBitmapEncoder();
                png.Frames.Add(BitmapFrame.Create(bitmap));
                using var file = File.Create(name + ".png");
                png.Save(file);
            }

            // Let WPF run a real interrupted transition before taking deterministic snapshots.
            testMotion = true;
            Expand("Player", true);
            await System.Threading.Tasks.Task.Delay(100);
            Collapse();
            await System.Threading.Tasks.Task.Delay(750);
            testMotion = false;
            ++generation;
            hasMedia = false;
            Cover.ImageSource = null;
            notice = null;
            Collapse();
            Snapshot("Compact");
            Check(Surface.ActualWidth == 194 && Surface.ActualHeight == 24 && Summary.Text == "", "Idle dimensions");
            Check(tray.Icon != null && tray.ContextMenuStrip != null, "Tray setup");
            _ = Native.FullScreen(handle);
            hasMedia = playing = true;
            Track.Text = "Golden Hour";
            Artist.Text = "June Harbor  ·  Long Weekend";
            var cover = new DrawingGroup();
            using (var dc = cover.Open())
            {
                dc.DrawRectangle(new LinearGradientBrush(Colors.Orange, Colors.Crimson, 45), null, new Rect(0, 0, 60, 60));
                dc.DrawEllipse(Brushes.MistyRose, null, new Point(36, 25), 10, 10);
            }
            Cover.ImageSource = new DrawingImage(cover);
            accent = Brushes.Orange;
            RenderCompact();
            Check(Wave.IsVisible && Wave.Children.Count == 4, "Playback animation");
            Snapshot("Music");
            PeekTrack();
            Snapshot("Peek");
            Check(Peek.IsVisible && Surface.ActualHeight == 84, "Track peek");
            peekUntil = DateTime.MinValue;
            RenderCompact();
            Check(!Peek.IsVisible && Wave.IsVisible, "Track peek expiry");
            Expand("Player", true);
            length = TimeSpan.FromSeconds(213);
            Timeline.Value = 87.0 / 213;
            ShowPosition();
            Volume.Value = 65;
            PlayGlyph.Data = Geometry.Parse("M0,0 H6 V20 H0 Z M13,0 H19 V20 H13 Z");
            Snapshot("NowPlaying");
            Check(Surface.ActualWidth == 514 && Surface.ActualHeight == 202, "Player dimensions");
            Check(Elapsed.Text == "1:27" && RemainingTime.Text == "−2:06", "Timeline");
            Check(Tabs.ActualWidth + DevicesButton.ActualWidth + 120 < Expanded.Width, "Header overflow");
            hasMedia = playing = false;
            Cover.ImageSource = null;
            Collapse();
            ShowHud(60);
            Snapshot("Volume");
            Check(HudBar.IsVisible && Math.Abs(HudFill.Width - 20.4) < .001, "Volume HUD");
            hudUntil = DateTime.MinValue;
            foreach (RadioButton tab in Tabs.Children)
            {
                tab.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                Check(expanded && card == (string)tab.Tag && ((FrameworkElement)FindName(card)).IsVisible, "Tab failed");
                if (card == "Today")
                {
                    SetAlarm(this, new RoutedEventArgs());
                    Check(alarm > DateTime.Now, "Alarm not scheduled");
                    alarm = DateTime.Now.AddSeconds(-1);
                    UpdateToday();
                    Check(ringing && DefaultCard() == "Today", "Alarm missing");
                    SetAlarm(this, new RoutedEventArgs());
                    Check(!ringing && alarm == null, "Alarm not dismissed");
                }
                if (card == "Clips")
                {
                    for (int i = 0; i < 23; i++) Remember("Sample " + i);
                    Remember("Sample 20");
                    Search.Text = "SAMPLE 20";
                    Check(Copies.Children.Count == 1, "Clipboard search");
                    Search.Clear();
                    Check(history.Count == 20 && history[0] == "Sample 20", "Clipboard bounds");
                }
                if (card == "Shelf")
                {
                    Snapshot("EmptyShelf");
                    AddPaths(new[] { "report.pdf", "Report.pdf", "Photo.jpg" });
                    Check(shelf.Count == 2, "Duplicate shelf entry");
                }
                Snapshot(card);
            }
            Expand("Devices", true);
            Snapshot("Devices");
            Expand("Help", true);
            Snapshot("Help");
            Expand("FocusCard", true);
            var click = new RoutedEventArgs(Button.ClickEvent);
            Minutes.Text = "0";
            StartFocus(this, click);
            Check(!running, "Zero duration accepted");
            Preset(new Button { Tag = "15" }, click);
            ToggleAwake(this, click);
            Check(awake && running && !Status.IsVisible, "Focus preset");
            end = DateTime.UtcNow.AddMinutes(9);
            UpdateFocus();
            Snapshot("Timer");
            Collapse();
            Check(MiniRing.IsVisible && Detail.Text == Countdown.Text, "Compact timer");
            Snapshot("MiniTimer");
            Expand("FocusCard", true);
            StartFocus(this, click);
            Check(!awake && paused && !running, "Pause");
            AddMinutes(this, click);
            Check(duration.TotalMinutes == 20 && remaining.TotalMinutes > 13, "Extend");
            StartFocus(this, click);
            Check(running && !paused, "Resume");
            end = DateTime.UtcNow.AddSeconds(-1);
            UpdateFocus();
            Check(finished && !running, "Completion");
            ResetFocus(this, click);
            Check(!finished && Countdown.Text == "15:00", "Reset");
            notice = null;
            Expand("Note", true);
            Editor.Text = "Remember the milk";
            SaveNote();
            Check(File.ReadAllText(NotePath) == Editor.Text, "Note did not save");
            Snapshot("Note");
            TogglePrivacy();
            Check(!Editor.IsVisible && Private.IsVisible, "Private content visible");
            Snapshot("Private");
            Collapse();
            Check(Summary.Text == "\uED1A" && Compact.IsVisible, "Compact privacy");
            TogglePrivacy();
            Apply(options with { Style = Look.Floating });
            Snapshot("Floating");
            Check(Surface.ActualHeight == 18 && Surface.Margin.Top == 3, "Floating position");
            Expand("FocusCard", true);
            Snapshot("FloatingOpen");
            Apply(options with { Style = Look.Glass });
            Snapshot("Glass");
            Check(Shell.Fill is LinearGradientBrush && File.Exists(SettingsPath), "Glass settings");
            File.Delete(SettingsPath);
            File.Delete(NotePath);
            Directory.Delete(folder);
            Application.Current.Shutdown(0);
        }
        catch (Exception ex)
        {
            File.WriteAllText("smoke-error.txt", ex.ToString());
            Application.Current.Shutdown(1);
        }
    }
}
