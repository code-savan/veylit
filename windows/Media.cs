using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media.Imaging;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Windows.Media.Control;
using NAudio.CoreAudioApi;
using Session = Windows.Media.Control.GlobalSystemMediaTransportControlsSession;
using Manager = Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager;

namespace Veylit;

public partial class Island
{
    Manager? manager;
    Session? session;
    MMDeviceEnumerator? devices;
    MMDevice? output;
    bool hasMedia, playing, readingVolume;
    int generation;
    int? lastVolume;

    Brush accent = Brushes.White;
    StackPanel? activeWave;
    bool animated;
    TimeSpan trackStart, length;
    bool readingTime, seeking;
    readonly System.Windows.Threading.DispatcherTimer seekDelay = new() { Interval = TimeSpan.FromMilliseconds(140) };

    void UpdateWave()
    {
        StackPanel? target = privacy || !hasMedia ? null :
            expanded ? (card == "Player" ? PlayerWave : null) : peeking ? PeekWave :
            Wave.Visibility == Visibility.Visible ? Wave : null;
        bool animate = playing && !test && SystemParameters.ClientAreaAnimation;
        if (target == activeWave && animated == animate)
        {
            if (target != null)
                foreach (Border bar in target.Children) bar.Background = accent;
            return;
        }
        if (activeWave != null)
        {
            foreach (Border bar in activeWave.Children) bar.BeginAnimation(HeightProperty, null);
            activeWave.Children.Clear();
        }
        activeWave = target;
        animated = animate;
        if (target == null) return;
        foreach (int height in new[] { 9, 16, 12, 7 })
        {
            double peak = height * (target == Wave ? .75 : 1);
            var bar = new Border {
                Width = target == Wave ? 2 : 3, Height = playing ? peak : 4,
                Margin = new Thickness(1, 0, 1, 0), CornerRadius = new CornerRadius(2),
                VerticalAlignment = VerticalAlignment.Center, Background = accent
            };
            target.Children.Add(bar);
            if (animate)
                bar.BeginAnimation(HeightProperty, new DoubleAnimation(3, peak, TimeSpan.FromMilliseconds(100 + height * 9)) {
                    AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever
                });
        }
    }

    // Sample the small decoded cover once per track. Favor saturated, legible colors.
    static Brush ArtworkColor(BitmapSource image)
    {
        var bitmap = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
        var pixels = new byte[bitmap.PixelWidth * bitmap.PixelHeight * 4];
        bitmap.CopyPixels(pixels, bitmap.PixelWidth * 4, 0);
        int best = 0;
        Color color = Colors.White;
        for (int i = 0; i < pixels.Length; i += 28)
        {
            byte r = pixels[i+2], g = pixels[i+1], b = pixels[i];
            int high = Math.Max(r, Math.Max(g,b)), low = Math.Min(r, Math.Min(g,b));
            int score = (high - low) * high;
            if (pixels[i+3] < 200 || high < 165 || score <= best) continue;
            best = score;
            color = Color.FromRgb(r, g, b);
        }
        return new SolidColorBrush(color);
    }

    void ShowPlayer()
    {
        EmptyPlayer.Visibility = VisibleIf(!hasMedia);
        ActivePlayer.Visibility = VisibleIf(hasMedia);
        UpdateWave();
        LayoutCard();
    }

    static string TimeLabel(TimeSpan value) => value.TotalHours >= 1
        ? $"{(int)value.TotalHours}:{value.Minutes:00}:{value.Seconds:00}" : $"{value.Minutes}:{value.Seconds:00}";

    void ShowPosition()
    {
        var elapsed = length * Timeline.Value;
        Elapsed.Text = length > TimeSpan.Zero ? TimeLabel(elapsed) : "LIVE";
        RemainingTime.Text = length > TimeSpan.Zero ? "−" + TimeLabel(length - elapsed) : "";
        Timeline.Visibility = VisibleIf(length > TimeSpan.Zero);
    }

    async void CommitSeek()
    {
        seekDelay.Stop();
        var current = session;
        if (current == null || !Timeline.IsEnabled || Timeline.IsMouseCaptureWithin) return;
        int request = generation;
        seeking = true;
        try
        {
            var position = trackStart + length * Timeline.Value;
            bool ok = await current.TryChangePlaybackPositionAsync(position.Ticks);
            if (!ok && request == generation) Notify("Seeking unavailable in this player");
        }
        catch (Exception) { if (request == generation) Notify("Media app unavailable"); }
        finally { seeking = false; }
    }

    // Capture the whole rail so a drag can start anywhere, including away from the tiny thumb.
    static void EnableScrubbing(Slider slider)
    {
        void Move(System.Windows.Input.MouseEventArgs e)
        {
            if (slider.ActualWidth > 0)
                slider.Value = Math.Clamp(e.GetPosition(slider).X / slider.ActualWidth, 0, 1) * slider.Maximum;
        }
        slider.PreviewMouseLeftButtonDown += (_, e) => {
            slider.Focus();
            if (!slider.CaptureMouse()) return;
            Move(e);
            e.Handled = true;
        };
        slider.PreviewMouseMove += (_, e) => { if (slider.IsMouseCaptured) Move(e); };
        slider.PreviewMouseLeftButtonUp += (_, e) => {
            if (!slider.IsMouseCaptured) return;
            Move(e);
            slider.ReleaseMouseCapture();
            e.Handled = true;
        };
    }

    async void SetupMedia()
    {
        EnableScrubbing(Timeline);
        EnableScrubbing(Volume);
        seekDelay.Tick += (_, _) => CommitSeek();
        Timeline.ValueChanged += (_, _) => {
            if (readingTime || !Timeline.IsEnabled) return;
            ShowPosition();
            seekDelay.Stop();
            seekDelay.Start();
        };
        Timeline.LostMouseCapture += (_, _) => {
            seekDelay.Stop();
            seekDelay.Start();
        };
        Volume.ValueChanged += (_, _) => {
            if (readingVolume || output == null) return;
            try
            {
                var endpoint = output.AudioEndpointVolume;
                endpoint.MasterVolumeLevelScalar = (float)(Volume.Value / 100);
                if (endpoint.Mute) endpoint.Mute = false;
                Volume.ToolTip = $"{Volume.Value:0}%";
            }
            catch (Exception) { DisconnectAudio(); }
        };
        try
        {
            manager = await Manager.RequestAsync();
            manager.CurrentSessionChanged += SessionChanged;
            Connect();
        }
        catch (Exception) { PlayerHint.Text = "Windows media sessions are unavailable."; }
    }

    void SessionChanged(Manager sender, CurrentSessionChangedEventArgs e) => Dispatcher.InvokeAsync(Connect);
    void MetadataChanged(Session sender, MediaPropertiesChangedEventArgs e) => Dispatcher.InvokeAsync(ReadTrack);

    void Connect()
    {
        try
        {
            if (session != null) session.MediaPropertiesChanged -= MetadataChanged;
            session = manager?.GetCurrentSession();
            if (session != null) session.MediaPropertiesChanged += MetadataChanged;
        }
        catch (Exception) { session = null; }
        ReadTrack();
    }

    async void ReadTrack()
    {
        seekDelay.Stop();
        int request = ++generation;
        Session? current = session;
        try
        {
            var info = current == null ? null : await current.TryGetMediaPropertiesAsync();
            if (generation != request) return;
            string previous = Track.Text;
            hasMedia = !string.IsNullOrWhiteSpace(info?.Title);
            Track.Text = hasMedia ? info!.Title.ReplaceLineEndings(" ") : "Nothing playing";
            Artist.Text = hasMedia ? (string.IsNullOrEmpty(info!.Artist) ? info.AlbumTitle : info.Artist).ReplaceLineEndings(" ")
                                   : "Start music or video in a Windows media app.";
            if (hasMedia && !string.IsNullOrEmpty(info!.AlbumTitle) && Artist.Text != info.AlbumTitle && Track.Text != info.AlbumTitle)
                Artist.Text += "  ·  " + info.AlbumTitle.ReplaceLineEndings(" ");
            Cover.ImageSource = null;
            accent = Brushes.White;
            RefreshMedia();
            ShowPlayer();
            if (hasMedia && previous != Track.Text && playing) PeekTrack();
            else RenderCompact();
            if (info?.Thumbnail == null) return;
            using var stream = await info.Thumbnail.OpenReadAsync();
            if (generation != request || stream.Size is 0 or > 10000000) return;
            using var input = stream.AsStreamForRead();
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 160;
            image.DecodePixelHeight = 160;
            image.StreamSource = input;
            image.EndInit();
            image.Freeze();
            Cover.ImageSource = image;
            accent = ArtworkColor(image);
            UpdateWave();
            RenderCompact();
        }
        catch (Exception) { /* Some players omit thumbnails or close during a read. */ }
    }

    void RefreshMedia()
    {
        try
        {
            var playback = session?.GetPlaybackInfo();
            playing = playback?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            if (PlayGlyph.Tag is not bool shown || playing != shown)
            {
                PlayGlyph.Tag = playing;
                PlayGlyph.Data = Geometry.Parse(playing ? "M0,0 H6 V20 H0 Z M13,0 H19 V20 H13 Z" : "M0,0 L18,11 L0,22 Z");
                UpdateWave();
            }
            if (expanded && card == "Player" && !Timeline.IsMouseCaptureWithin && !seekDelay.IsEnabled && !seeking)
            {
                var time = session?.GetTimelineProperties();
                trackStart = time?.StartTime ?? TimeSpan.Zero;
                length = time != null && time.EndTime > trackStart ? time.EndTime - trackStart : TimeSpan.Zero;
                Timeline.IsEnabled = length > TimeSpan.Zero && playback?.Controls.IsPlaybackPositionEnabled == true;
                double delta = playing && time != null && time.LastUpdatedTime.Year > 1970
                    ? (DateTimeOffset.UtcNow - time.LastUpdatedTime).TotalSeconds * (playback?.PlaybackRate ?? 1) : 0;
                readingTime = true;
                Timeline.Value = length == TimeSpan.Zero ? 0 :
                    Math.Clamp(((time!.Position - trackStart).TotalSeconds + delta) / length.TotalSeconds, 0, 1);
                ShowPosition();
            }
        }
        catch (Exception) { Timeline.IsEnabled = false; }
        finally { readingTime = false; }
        ReadVolume();
    }

    async void Transport(object sender, RoutedEventArgs e)
    {
        var current = session;
        if (current == null) { Notify("Start playback in a media app"); return; }
        try
        {
            bool ok = (string)((Button)sender).Tag switch {
                "Previous" => await current.TrySkipPreviousAsync(),
                "Next" => await current.TrySkipNextAsync(),
                _ => await current.TryTogglePlayPauseAsync()
            };
            if (!ok) Notify("Unavailable in this player");
            RefreshMedia();
        }
        catch (Exception) { Notify("Media app unavailable"); Connect(); }
    }

    void ReadVolume()
    {
        readingVolume = true;
        try
        {
            devices ??= new MMDeviceEnumerator();
            var active = devices.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            if (output == null || active.ID != output.ID)
            {
                output?.Dispose();
                output = active;
                OutputName.Text = active.FriendlyName;
                lastVolume = null;
            }
            else active.Dispose();
            var endpoint = output.AudioEndpointVolume;
            int level = (int)Math.Round(endpoint.MasterVolumeLevelScalar * 100);
            int current = endpoint.Mute ? -1 : level;
            Volume.IsEnabled = Mute.IsEnabled = true;
            if (!Volume.IsMouseCaptureWithin) Volume.Value = level;
            Volume.ToolTip = $"{level}%";
            Mute.Content = endpoint.Mute ? "\uE74F" : "\uE767";
            if (lastVolume != null && lastVolume != current && !expanded)
                ShowHud(current);
            lastVolume = current;
        }
        catch (Exception) { DisconnectAudio(); }
        finally { readingVolume = false; }
    }

    void ToggleMute(object sender, RoutedEventArgs e)
    {
        try
        {
            if (output == null) return;
            var endpoint = output.AudioEndpointVolume;
            endpoint.Mute = !endpoint.Mute;
            ReadVolume();
        }
        catch (Exception) { DisconnectAudio(); }
    }

    void DisconnectAudio()
    {
        output?.Dispose();
        output = null;
        Volume.IsEnabled = Mute.IsEnabled = false;
        OutputName.Text = "No default output";
    }

    void StopMedia()
    {
        if (manager != null) manager.CurrentSessionChanged -= SessionChanged;
        if (session != null) session.MediaPropertiesChanged -= MetadataChanged;
        output?.Dispose();
        devices?.Dispose();
    }
}
