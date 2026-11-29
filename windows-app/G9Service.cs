using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

namespace LumixG9RAMUnlocker;

public sealed record CameraStatus(string Loader, string Commands, string Script, string Vlog);

public sealed class G9Service
{
    public event Action<string>? LogAdded;

    private static string ResourcePath(string name)
    {
        var path = Path.Combine(AppContext.BaseDirectory, name);
        if (!File.Exists(path))
            throw new FileNotFoundException($"Missing bundled file: {name}. Make sure all helper files are in the same folder as LumixG9RAMUnlocker.exe.");
        return path;
    }

    public List<DriveInfo> GetRemovableDrives()
    {
        return DriveInfo.GetDrives()
            .Where(d => d.DriveType == DriveType.Removable && d.IsReady)
            .OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    public async Task<bool> IsG9ConnectedAsync()
    {
        try
        {
            var (output, _) = await ExecuteAsync("pnputil.exe", "/enum-devices /connected /instanceid \"USB\\VID_04DA&PID_2370*\"");
            return output.Contains("VID_04DA", StringComparison.OrdinalIgnoreCase) &&
                   output.Contains("PID_2370", StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }

    public void WriteCard(DriveInfo drive, IReadOnlyList<string> commands)
    {
        if (!drive.IsReady)
            throw new InvalidOperationException("Selected SD card is no longer ready.");

        var payloadSrc = ResourcePath("PAYLOAD.BIN");
        var modDir = Path.Combine(drive.RootDirectory.FullName, "PRIVATE", "G9_MOD");
        Directory.CreateDirectory(modDir);

        File.Copy(payloadSrc, Path.Combine(modDir, "PAYLOAD.BIN"), overwrite: true);
        var scriptText = string.Join("\n", commands) + "\n";
        File.WriteAllText(Path.Combine(modDir, "SCRIPT.TXT"), scriptText, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));

        Log($"Wrote PAYLOAD.BIN and SCRIPT.TXT to {drive.Name}");
    }

    public async Task InjectAsync()
    {
        var tool = ResourcePath("g9_ram_tool.exe");
        var stub = ResourcePath("g9_loader_stub.bin");

        await RunToolAsync(tool, $"loadbin 0x06a70000 \"{stub}\"");
        var read = await RunToolAsync(tool, "read16 0x0656bc12");
        var val = ParseWord(read, 0x0656bc12u);

        if (val != 0xf104u)
        {
            if (val != 0xb5f0u)
                throw new InvalidOperationException($"Hook address contains 0x{val:x4}; expected 0xb5f0 or 0xf104. Injection stopped for safety.");
            await RunToolAsync(tool, "write16 0x0656bc12 0xb5f0 0xf104 0x0656bc14 0xf5ad 0xb1f5");
        }
        else
        {
            Log("Hook already installed at 0x0656bc12; skipped write16.");
        }
    }

    public async Task<CameraStatus> CheckStatusAsync()
    {
        var tool = ResourcePath("g9_ram_tool.exe");
        var output = await RunToolAsync(tool, "read32 0x06a70f00 0x06a70f04 0x06a70f08 0x06140000");

        var state = ParseWord(output, 0x06a70f00u);
        var counts = ParseWord(output, 0x06a70f04u);
        var script = ParseWord(output, 0x06a70f08u);
        var vlog = ParseWord(output, 0x06140000u);

        var loaderText = state switch
        {
            0x69000007u => "Loader ran cleanly",
            0x69000002u => "No SD card / check lock tab",
            0x69000003u => "PAYLOAD.BIN missing",
            0x69000006u => "CRC mismatch",
            _ => $"Unknown loader state (0x{state:x8})"
        };
        var cmdText = $"{counts >> 16} succeeded, {counts & 0xffffu} failed";
        var scriptText = script == 0x53435250u ? "SCRIPT.TXT executed"
                       : script == 0x4e4f5343u ? "SCRIPT.TXT not found"
                       : $"Unknown script state (0x{script:x8})";
        var vlogText = vlog == 1u ? "V-Log L Active" : $"V-Log L not confirmed (0x{vlog:x8})";

        return new CameraStatus(loaderText, cmdText, scriptText, vlogText);
    }

    private static uint ParseWord(string output, uint address)
    {
        var rx = new Regex(@"0x([0-9a-fA-F]+)\s*=\s*0x([0-9a-fA-F]+)");
        foreach (var line in output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            var m = rx.Match(line);
            if (!m.Success) continue;
            if (uint.TryParse(m.Groups[1].Value, System.Globalization.NumberStyles.HexNumber, null, out var a) &&
                a == address &&
                uint.TryParse(m.Groups[2].Value, System.Globalization.NumberStyles.HexNumber, null, out var v))
            {
                return v;
            }
        }
        throw new InvalidOperationException($"Missing readback for 0x{address:x8}.");
    }

    private async Task<string> RunToolAsync(string toolPath, string args)
    {
        Log($"$ g9_ram_tool.exe {args}");
        var (output, code) = await ExecuteAsync(toolPath, args);
        var trimmed = output.Trim();
        if (!string.IsNullOrEmpty(trimmed)) Log(trimmed);
        if (code != 0)
            throw new InvalidOperationException($"g9_ram_tool.exe exited {code}: {trimmed}");
        return output;
    }

    private static async Task<(string Output, int ExitCode)> ExecuteAsync(string fileName, string arguments)
    {
        using var proc = new Process
        {
            StartInfo = new ProcessStartInfo
            {
                FileName = fileName,
                Arguments = arguments,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true
            }
        };
        proc.Start();
        var stdOutTask = proc.StandardOutput.ReadToEndAsync();
        var stdErrTask = proc.StandardError.ReadToEndAsync();
        await proc.WaitForExitAsync();
        var combined = (await stdOutTask) + "\n" + (await stdErrTask);
        return (combined, proc.ExitCode);
    }

    private void Log(string msg) => LogAdded?.Invoke($"[{DateTime.Now:HH:mm:ss}] {msg}");
}
