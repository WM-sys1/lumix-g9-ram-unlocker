using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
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
    private string? _rawLutText;
    private string _rawLutName = "";
    private string? _vlt17Text;
    private readonly string[] _loadedSlots = { "—", "—", "—", "—" };
    private List<string> _recentLutPaths = new();
    private bool _suppressRecentSelect;
    private bool _polling;

    private static string RecentLutCacheDir
    {
        get
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LumixG9RAMUnlocker", "RecentLUTs");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public MainWindow()
    {
        InitializeComponent();
        _service.LogAdded += msg => Dispatcher.Invoke(() =>
        {
            LogBox.AppendText(msg + Environment.NewLine);
            LogBox.ScrollToEnd();
        });

        RefreshDrives();
        ReloadRecentLuts();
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
            UsbStatusText.Text = connected ? "Connected" : "Waiting for USB";
            UsbStatusText.Foreground = new SolidColorBrush(connected ? Color.FromRgb(239, 239, 239) : Color.FromRgb(146, 146, 146));
            UsbDot.Fill = new SolidColorBrush(connected ? Color.FromRgb(52, 199, 89) : Color.FromRgb(106, 106, 106));
            GuideCard.Visibility = connected ? Visibility.Collapsed : Visibility.Visible;
            if (connected && HeroTitle.Text == "Unlock your Lumix DC-G9")
            {
                HeroTitle.Text = "DC-G9 Ready";
                HeroSub.Text = "Click Unlock G9 Now to upload directly to RAM and activate automatically.";
            }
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
        if (ChkLutAll.IsChecked == true) cmds.Add("lut_all on");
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
        cmds.Add(ChkAutomations.IsChecked == true ? "automations on" : "automations off");
        if (ChkWriteLog.IsChecked == true) cmds.Add("log on");
        return cmds;
    }

    private void SetBusy(bool busy)
    {
        BtnAutoRun.IsEnabled = !busy;
        BtnStatus.IsEnabled = !busy;
        BtnSendLutRam.IsEnabled = !busy && _rawLutText != null;
    }

    private void OnRefreshDrivesClick(object sender, RoutedEventArgs e) => RefreshDrives();

    private void OnShowHelpClick(object sender, RoutedEventArgs e)
    {
        MessageBox.Show(
            "Original DC-G9 Service USB Mode (Windows):\n\n" +
            "1. Set Mode Dial to P and Drive Dial to Single.\n" +
            "2. Hold Playback + AF/AE LOCK while switching the camera ON.\n" +
            "3. Plug the USB cable into your PC.\n\n" +
            "One-Time Windows Driver Setup (WinUSB):\n" +
            "• Download Zadig (https://zadig.akeo.ie).\n" +
            "• Options -> List All Devices -> select 'DC-G9' (USB ID 04DA 2370).\n" +
            "• Select 'WinUSB' as the target driver and click Install/Replace Driver.\n\n" +
            "Power the camera OFF anytime to restore 100% stock firmware.",
            "DC-G9 Service Mode & WinUSB Help",
            MessageBoxButton.OK,
            MessageBoxImage.Information);
    }

    private async void OnAutoRunClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        InjectResultText.Text = "";
        SetBusy(true);
        try
        {
            await _service.InjectRamOnlyAsync(BuildCommands());
            HeroTitle.Text = "DC-G9 Unlocked";
            HeroSub.Text = "Unplug USB and start shooting. Press WB in Live View for the 2-Page Magic Menu.";
            UsbDot.Fill = new SolidColorBrush(Color.FromRgb(200, 35, 51));
            UsbStatusText.Text = "Unlocked";
            InjectResultText.Text = "Auto-Activated! Unplug USB and press WB in Live View to open the 2-Page Magic Menu.";
        }
        catch (Exception ex)
        {
            ErrorText.Text = ex.Message;
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async void OnCheckStatusClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        SetBusy(true);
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
            SetBusy(false);
        }
    }

    // --- Custom LUT (.cube / .VLT) + Recent Cache + Direct-to-RAM ---
    private void ReloadRecentLuts()
    {
        _recentLutPaths = Directory.GetFiles(RecentLutCacheDir)
            .Where(p => p.EndsWith(".cube", StringComparison.OrdinalIgnoreCase) || p.EndsWith(".vlt", StringComparison.OrdinalIgnoreCase))
            .OrderByDescending(File.GetLastWriteTimeUtc)
            .Take(8)
            .ToList();
        _suppressRecentSelect = true;
        RecentLutCombo.Items.Clear();
        foreach (var p in _recentLutPaths) RecentLutCombo.Items.Add(Path.GetFileName(p));
        RecentLutPanel.Visibility = _recentLutPaths.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        _suppressRecentSelect = false;
    }

    private void LoadLutFile(string path, bool saveToCache)
    {
        _rawLutText = File.ReadAllText(path);
        _rawLutName = Path.GetFileName(path);
        VltNameBox.Text = Path.GetFileNameWithoutExtension(CubeToVltConverter.SanitizeFileName(Path.GetFileNameWithoutExtension(_rawLutName)));
        var (vlt17, info) = CubeToVltConverter.Convert(_rawLutText, _rawLutName, 17);
        _vlt17Text = vlt17;
        if (saveToCache)
        {
            var dest = Path.Combine(RecentLutCacheDir, _rawLutName);
            if (!string.Equals(Path.GetFullPath(path), Path.GetFullPath(dest), StringComparison.OrdinalIgnoreCase))
                File.Copy(path, dest, overwrite: true);
            File.SetLastWriteTimeUtc(dest, DateTime.UtcNow);
            ReloadRecentLuts();
        }
        LutStatusText.Text = $"Ready (cached): {info}";
        BtnSendLutRam.IsEnabled = true;
        BtnSaveVlt.IsEnabled = true;
        BtnWriteVltSd.IsEnabled = true;
    }

    private void OnPickLutClick(object sender, RoutedEventArgs e)
    {
        ErrorText.Text = "";
        var dlg = new OpenFileDialog
        {
            Title = "Select .cube or .VLT LUT File",
            Filter = "LUT Files|*.cube;*.vlt;*.txt|All Files|*.*"
        };
        if (dlg.ShowDialog() != true) return;
        try
        {
            LoadLutFile(dlg.FileName, saveToCache: true);
        }
        catch (Exception ex)
        {
            _rawLutText = null;
            _vlt17Text = null;
            LutStatusText.Text = "";
            ErrorText.Text = ex.Message;
            BtnSendLutRam.IsEnabled = false;
            BtnSaveVlt.IsEnabled = false;
            BtnWriteVltSd.IsEnabled = false;
        }
    }

    private void OnRecentLutSelected(object sender, SelectionChangedEventArgs e)
    {
        if (_suppressRecentSelect || RecentLutCombo.SelectedIndex < 0 || RecentLutCombo.SelectedIndex >= _recentLutPaths.Count) return;
        try { LoadLutFile(_recentLutPaths[RecentLutCombo.SelectedIndex], saveToCache: false); }
        catch (Exception ex) { ErrorText.Text = ex.Message; }
    }

    private void OnRemoveRecentLutClick(object sender, RoutedEventArgs e)
    {
        if (RecentLutCombo.SelectedIndex < 0 || RecentLutCombo.SelectedIndex >= _recentLutPaths.Count) return;
        try { File.Delete(_recentLutPaths[RecentLutCombo.SelectedIndex]); } catch { }
        ReloadRecentLuts();
    }

    private async void OnSendLutRamClick(object sender, RoutedEventArgs e)
    {
        if (_rawLutText == null) return;
        ErrorText.Text = "";
        InjectResultText.Text = "";
        SetBusy(true);
        try
        {
            int slot = int.TryParse((LutSlotCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString(), out var s) ? Math.Clamp(s, 1, 4) : 1;
            int targetN = ((LutSizeCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() == "17") ? 17 : 9;
            var (vlt, info) = CubeToVltConverter.Convert(_rawLutText, _rawLutName, targetN);
            await _service.SendLutToRamAsync(vlt, slot, BuildCommands());
            _loadedSlots[slot - 1] = Path.GetFileNameWithoutExtension(_rawLutName);
            LutSlotsSummaryText.Text = $"Slots: 1:{_loadedSlots[0]} · 2:{_loadedSlots[1]} · 3:{_loadedSlots[2]} · 4:{_loadedSlots[3]}  (WB → P2 → LUT VIEW MODE)";
            LutStatusText.Text = $"Live in Slot {slot}! ({info})";
            InjectResultText.Text = $"Loaded {_rawLutName} into G9 Slot {slot}! Switch between Slots 1–4 via WB -> Page 2 -> LUT VIEW MODE.";
        }
        catch (Exception ex)
        {
            ErrorText.Text = ex.Message;
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void OnSaveVltClick(object sender, RoutedEventArgs e)
    {
        if (_vlt17Text == null) return;
        var dlg = new SaveFileDialog
        {
            Title = "Save Panasonic .VLT File",
            FileName = CubeToVltConverter.SanitizeFileName(VltNameBox.Text),
            Filter = "Panasonic VLT|*.VLT"
        };
        if (dlg.ShowDialog() == true)
        {
            File.WriteAllText(dlg.FileName, _vlt17Text, Encoding.ASCII);
            LutStatusText.Text = $"Saved {Path.GetFileName(dlg.FileName)}";
        }
    }

    private void OnWriteVltSdClick(object sender, RoutedEventArgs e)
    {
        if (_vlt17Text == null) return;
        ErrorText.Text = "";
        if (DriveCombo.SelectedIndex < 0 || DriveCombo.SelectedIndex >= _drives.Count)
        {
            ErrorText.Text = "Select an SD card in 'SD Card Kit' first.";
            return;
        }
        var fname = CubeToVltConverter.SanitizeFileName(VltNameBox.Text);
        var dest = Path.Combine(_drives[DriveCombo.SelectedIndex].RootDirectory.FullName, fname);
        File.WriteAllText(dest, _vlt17Text, Encoding.ASCII);
        LutStatusText.Text = $"Wrote {fname} to {_drives[DriveCombo.SelectedIndex].Name}";
    }

    // --- Focus Stack Merger ---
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
            ErrorText.Text = "Select a mounted SD card in 'SD Card Kit' first.";
            return;
        }
        _stackFiles = FocusStackEngine.FindLatestOnSdCard(_drives[DriveCombo.SelectedIndex].RootDirectory.FullName);
        SelectedPhotosText.Text = $"{_stackFiles.Count} recent photos found";
        BtnMergeStack.IsEnabled = _stackFiles.Count >= 2;
        BtnRevealOutput.Visibility = Visibility.Collapsed;
        if (_stackFiles.Count < 2)
            ErrorText.Text = "Found fewer than 2 recent photos on SD card. Use 'Choose Photos…' instead.";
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
