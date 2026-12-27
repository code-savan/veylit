using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using WinRT.Interop;

namespace Veylit;

public partial class Island
{
    DateTime? alarm;
    bool ringing;
    void SetAlarm(object sender, RoutedEventArgs e)
    {
        if (alarm != null || ringing)
        {
            alarm = null;
            ringing = false;
        }
        else
        {
            if (!DateTime.TryParseExact(AlarmTime.Text, "HH:mm", CultureInfo.InvariantCulture, DateTimeStyles.None, out var target))
            {
                Notify("Use a time like 15:30");
                return;
            }
            alarm = target <= DateTime.Now ? target.AddDays(1) : target;
        }
        UpdateToday();
    }

    void UpdateToday()
    {
        var now = DateTime.Now;
        if (alarm <= now)
        {
            alarm = null;
            ringing = true;
            if (!test) System.Media.SystemSounds.Exclamation.Play();
        }
        TodayDate.Text = now.ToString("dddd, MMMM d");
        TodayTime.Text = now.ToString("t");
        AlarmButton.Content = ringing ? "Stop" : alarm != null ? "Cancel" : "Set alarm";
        AlarmTime.Visibility = VisibleIf(!ringing && alarm == null);
        AlarmTitle.Text = ringing ? "Alarm ringing" : alarm != null ? $"Alarm at {alarm:t}" : "Alarm";
        AlarmHint.Text = ringing ? "Press Stop to dismiss." : alarm != null ? $"{alarm:dddd} · Keep Veylit running." :
            "Use 24-hour time. Keep Veylit running.";
    }

    void SystemSettings(object sender, RoutedEventArgs e)
    {
        try { Process.Start(new ProcessStartInfo((string)((Button)sender).Tag) { UseShellExecute = true }); }
        catch (Exception) { Notify("Windows Settings is unavailable"); }
    }

    void ChooseShare(object sender, RoutedEventArgs e)
    {
        var picker = new Microsoft.Win32.OpenFileDialog { Multiselect = true };
        modal = true;
        try { if (picker.ShowDialog(this) == true) Share(picker.FileNames); }
        finally { modal = false; }
    }

    DataTransferManager? shareManager;
    List<StorageFile>? pendingFiles;
    void ShareShelf(object sender, RoutedEventArgs e) => Share(shelf.ToArray());

    async void Share(string[] paths)
    {
        try
        {
            var files = new List<StorageFile>();
            foreach (var path in paths)
            {
                if (!System.IO.File.Exists(path)) { Notify("Choose available files only"); return; }
                files.Add(await StorageFile.GetFileFromPathAsync(path));
            }
            if (privacy || !expanded || files.Count == 0) return;
            if (shareManager == null)
            {
                shareManager = DataTransferManagerInterop.GetForWindow(handle);
                shareManager.DataRequested += OnShare;
            }
            pendingFiles = files;
            DataTransferManagerInterop.ShowShareUIForWindow(handle);
        }
        catch (Exception) { pendingFiles = null; Notify("Unable to open Windows Share"); }
    }

    void OnShare(DataTransferManager sender, DataRequestedEventArgs e)
    {
        var files = pendingFiles;
        pendingFiles = null;
        if (files == null || privacy) { e.Request.FailWithDisplayText("Select files in Veylit first."); return; }
        e.Request.Data.Properties.Title = files.Count == 1 ? files[0].Name : $"{files.Count} files";
        e.Request.Data.SetStorageItems(files, true);
    }

    void StopShare()
    {
        if (shareManager != null) shareManager.DataRequested -= OnShare;
    }
}
