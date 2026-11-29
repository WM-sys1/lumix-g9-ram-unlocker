using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace LumixG9RAMUnlocker;

public partial class MainWindow : Window
{
    private readonly G9Service _service = new();
    private readonly DispatcherTimer _usbTimer;
    private List<DriveInfo> _drives = new();
    private List<string> _stackFiles = new();
    private string? _lastMergedPath;
    private bool _polling;

    public MainWindow()
    {
        InitializeComponent();
        _service.LogAdded += msg => Dispatcher.Invoke(() =>
        {
            LogBox.AppendText(msg + Environment.NewLine);
            LogBox.ScrollToEnd();
        });

        RefreshDrives();
        _usbTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        _usbTimer.Tick += async (_, _) => await PollUsbAsync();
        _usbTimer.Start();
        _ = PollUsbAsync();
    }

    private void RefreshDrives()
    {
        _drives = _service.GetRemovableDrives();
        DriveCombo.Items.Clear();
        foreach (var d in _drives)
        {
            var label = string.IsNullOrWhiteSpace(d.VolumeLabel) ? "Removable Disk" : d.VolumeLabel;
            DriveCombo.Items.Add($"{d.Name} ({label})");
        }
        if (DriveCombo.Items.Count > 0) DriveCombo.SelectedIndex = 0;
    }

    private async Task PollUsbAsync()
    {
        if (_polling) return;
        _polling = true;
        try
        {
            bool connected = await _service.IsG9ConnectedAsync();
            UsbStatusText.Text = connected
                ? "DC-G9 Connected (Service USB 04DA:2370)"
                : "Waiting for DC-G9 in Service Mode...";
            UsbStatusText.Foreground = new SolidColorBrush(connected ? Color.FromRgb(5, 150, 105) : Color.FromRgb(107, 114, 128));
        }
        finally
        {
            _polling = false;
        }
    }

    private List<string> BuildCommands()
    {
        var cmds = new List<string>();
        if (ChkVlog.IsChecked == true) cmds.Add("vlog on");
        if (ChkNoLimit.IsChecked == true) cmds.Add("nolimit on");
        if (ChkHevcVlog.IsChecked == true) cmds.Add("hevc_vlog on");
        if (ChkAlli4k30.IsChecked == true) cmds.Add("alli_4k30 on");
        if (ChkAlli4k24.IsChecked == true) cmds.Add("alli_4k24 on");
        if (ChkAlliFhd60.IsChecked == true) cmds.Add("alli_fhd60 on");
        if (ChkAlliFhd30.IsChecked == true) cmds.Add("alli_fhd30 on");
        if (ChkAlliFhd24.IsChecked == true) cmds.Add("alli_fhd24 on");

        cmds.Add(ChkHideInMenu.IsChecked == true ? "hide_in_menu on" : "hide_in_menu off");

        var guide = (GuideCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "off";
        var color = (ColorCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "0xffffffe0";
        if (guide != "off")
        {
            cmds.Add($"guide_color {color}");
            cmds.Add($"guide {guide}");
        }
        else
        {
            cmds.Add("guide off");
        }

        if (ChkMagicMenu.IsChecked == true) cmds.Add("magicmenu on");
        if (ChkWriteLog.IsChecked == true) cmds.Add("log on");
        return cmds;
    }

    private void OnRefreshDrivesClick(object sender, RoutedEventArgs e) => RefreshDrives();

    private void OnShowHelpClick(object sender, RoutedEventArgs e)
    {
        MessageBox.Show(
            "Original DC-G9 Service USB Mode (Windows):\n\n" +
            "1. Insert SD card in Slot 1. Set Mode Dial to P and Drive Dial to Single.\n" +
            "2. Hold Playback + AF/AE LOCK while switching the camera ON.\n" +
            "3. Plug the USB cable into your PC.\n\n" +
            "One-Time Windows Driver Setup (WinUSB):\n" +
            "• Download Zadig (https://zadig.akeo.ie).\n" +
            "• Options -> List All Devices -> select 'DC-G9' (USB ID 04DA 2370).\n" +
            "• Select 'WinUSB' as the target driver and click Install/Replace Driver.\n\n" +
            "Power the camera OFF anytime to leave Service Mode and restore stock firmware.",
            "DC-G9 Service Mode & WinUSB Help",
            MessageBoxButton.OK,
            MessageBoxImage.Information);
    }

    private void OnWriteCardClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        CardStatusText.Text = "";
        if (DriveCombo.SelectedIndex < 0 || DriveCombo.SelectedIndex >= _drives.Count)
        {
            ErrorText.Text = "Insert and select a removable SD card first.";
            return;
        }
        try
        {
            _service.WriteCard(_drives[DriveCombo.SelectedIndex], BuildCommands());
            CardStatusText.Text = "SD card ready!";
        }
        catch (Exception ex)
        {
            ErrorText.Text = ex.Message;
        }
    }

    private async void OnInjectClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        InjectResultText.Text = "";
        BtnInject.IsEnabled = false;
        BtnStatus.IsEnabled = false;
        try
        {
            await _service.InjectAsync();
            InjectResultText.Text = "Done! On your G9, open Menu -> Setup -> Activate -> Import Activation Code -> Yes (an error popup is normal). Then press WB in Live View!";
        }
        catch (Exception ex)
        {
            ErrorText.Text = ex.Message;
        }
        finally
        {
            BtnInject.IsEnabled = true;
            BtnStatus.IsEnabled = true;
        }
    }

    private async void OnCheckStatusClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        BtnInject.IsEnabled = false;
        BtnStatus.IsEnabled = false;
        try
        {
            var st = await _service.CheckStatusAsync();
            CameraStatusText.Text = $"Loader:   {st.Loader}\nCommands: {st.Commands}\nScript:   {st.Script}\nV-Log L:  {st.Vlog}";
        }
        catch (Exception ex)
        {
            ErrorText.Text = ex.Message;
        }
        finally
        {
            BtnInject.IsEnabled = true;
            BtnStatus.IsEnabled = true;
        }
    }

    private void OnPickPhotosClick(object sender, RoutedEventArgs e)
    {
        var dlg = new OpenFileDialog
        {
            Title = "Select Focus Stack Photos (20MP / 80MP JPEG, TIFF, or RW2)",
            Multiselect = true,
            Filter = "Photos|*.jpg;*.jpeg;*.tif;*.tiff;*.png;*.rw2;*.dng|All Files|*.*"
        };
        if (dlg.ShowDialog() != true) return;
        _stackFiles = dlg.FileNames.OrderBy(f => Path.GetFileName(f), StringComparer.OrdinalIgnoreCase).ToList();
        SelectedPhotosText.Text = $"{_stackFiles.Count} photos selected";
        BtnMergeStack.IsEnabled = _stackFiles.Count >= 2;
        BtnRevealOutput.Visibility = Visibility.Collapsed;
        ErrorText.Text = _stackFiles.Count < 2 ? "Select at least 2 photos to merge." : "";
    }

    private void OnGrabSdPhotosClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        if (DriveCombo.SelectedIndex < 0 || DriveCombo.SelectedIndex >= _drives.Count)
        {
            ErrorText.Text = "Select a mounted SD card in Section 1 first.";
            return;
        }
        _stackFiles = FocusStackEngine.FindLatestOnSdCard(_drives[DriveCombo.SelectedIndex].RootDirectory.FullName);
        SelectedPhotosText.Text = $"{_stackFiles.Count} recent photos found";
        BtnMergeStack.IsEnabled = _stackFiles.Count >= 2;
        BtnRevealOutput.Visibility = Visibility.Collapsed;
        if (_stackFiles.Count < 2)
            ErrorText.Text = "Found fewer than 2 recent photos on SD card. Use 'Choose Photos...' to select manually.";
    }

    private async void OnMergeStackClick(object sender, RoutedEventArgs e)
    {
        if (_stackFiles.Count < 2) return;
        ErrorText.Text = "";
        BtnMergeStack.IsEnabled = false;
        BtnPickPhotos.IsEnabled = false;
        BtnGrabSd.IsEnabled = false;
        BtnRevealOutput.Visibility = Visibility.Collapsed;
        MergeProgress.Visibility = Visibility.Visible;
        MergeProgress.Value = 0.02;
        MergeStatusText.Text = $"Starting merge of {_stackFiles.Count} frames...";

        var files = _stackFiles.ToList();
        var fmt = ((StackFormatCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() == "tif")
            ? StackOutputFormat.TiffLossless
            : StackOutputFormat.Jpeg95;

        try
        {
            var outPath = await Task.Run(() => FocusStackEngine.Merge(files, fmt, (frac, msg) =>
            {
                Dispatcher.Invoke(() =>
                {
                    MergeProgress.Value = frac;
                    MergeStatusText.Text = msg;
                });
            }));
            _lastMergedPath = outPath;
            MergeProgress.Value = 1.0;
            MergeStatusText.Text = $"Saved: {Path.GetFileName(outPath)}";
            BtnRevealOutput.Visibility = Visibility.Visible;
        }
        catch (Exception ex)
        {
            ErrorText.Text = "Focus stack merge failed: " + ex.Message;
            MergeStatusText.Text = "";
        }
        finally
        {
            BtnMergeStack.IsEnabled = _stackFiles.Count >= 2;
            BtnPickPhotos.IsEnabled = true;
            BtnGrabSd.IsEnabled = true;
        }
    }

    private void OnRevealOutputClick(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrEmpty(_lastMergedPath) && File.Exists(_lastMergedPath))
            Process.Start("explorer.exe", $"/select,\"{_lastMergedPath}\"");
    }
}
