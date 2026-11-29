using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace LumixG9RAMUnlocker;

public static class CubeToVltConverter
{
    public static string SanitizeFileName(string? raw)
    {
        var chars = (raw ?? "CUSTOM01").ToUpperInvariant()
            .Where(c => (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_')
            .Take(8)
            .ToArray();
        var stem = chars.Length > 0 ? new string(chars) : "CUSTOM01";
        return stem + ".VLT";
    }

    public static (string VltText, string Info) Convert(string text, string sourceName, int targetSize = 17)
    {
        int size3D = 0, size1D = 0;
        float[] dMin = { 0f, 0f, 0f }, dMax = { 1f, 1f, 1f };
        var entries = new List<(float R, float G, float B)>(33 * 33 * 33);

        foreach (var raw in text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.StartsWith('#')) continue;
            if (line.StartsWith("TITLE", StringComparison.OrdinalIgnoreCase) ||
                line.StartsWith("LUT_3D_INPUT_RANGE", StringComparison.OrdinalIgnoreCase) ||
                line.StartsWith("LUT_1D_INPUT_RANGE", StringComparison.OrdinalIgnoreCase)) continue;

            var parts = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length >= 2 && parts[0] == "LUT_3D_SIZE" && int.TryParse(parts[1], out var n3)) { size3D = n3; continue; }
            if (parts.Length >= 2 && parts[0] == "LUT_1D_SIZE" && int.TryParse(parts[1], out var n1)) { size1D = n1; continue; }
            if (parts.Length >= 4 && parts[0] == "DOMAIN_MIN" &&
                float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var mn0) &&
                float.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var mn1) &&
                float.TryParse(parts[3], NumberStyles.Float, CultureInfo.InvariantCulture, out var mn2))
            { dMin = new[] { mn0, mn1, mn2 }; continue; }
            if (parts.Length >= 4 && parts[0] == "DOMAIN_MAX" &&
                float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var mx0) &&
                float.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var mx1) &&
                float.TryParse(parts[3], NumberStyles.Float, CultureInfo.InvariantCulture, out var mx2))
            { dMax = new[] { mx0, mx1, mx2 }; continue; }

            if (parts.Length >= 3 &&
                float.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out var r) &&
                float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var g) &&
                float.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var b))
            {
                entries.Add((r, g, b));
            }
        }

        if (entries.Count > 0 && (entries[0].R > 1.5f || entries[0].G > 1.5f || entries[0].B > 1.5f ||
            sourceName.EndsWith(".vlt", StringComparison.OrdinalIgnoreCase)))
        {
            for (int i = 0; i < entries.Count; i++)
                entries[i] = (entries[i].R / 4095f, entries[i].G / 4095f, entries[i].B / 4095f);
        }

        int nOut = targetSize == 9 ? 9 : 17;
        float denom = nOut - 1;
        var sb = new StringBuilder(nOut * nOut * nOut * 14);

        if (size3D == 0 && size1D > 1 && entries.Count >= size1D)
        {
            sb.Append("#Panasonic VLT File\r\n");
            sb.Append($"#Converted from {sourceName} (1D {size1D})\r\n");
            sb.Append($"LUT_3D_SIZE {nOut}\r\n");
            int Sample1D(float v, int ch)
            {
                float pos = Math.Clamp(v * (size1D - 1), 0f, size1D - 1);
                int i0 = (int)pos, i1 = Math.Min(size1D - 1, i0 + 1);
                float t = pos - i0;
                float a = ch == 0 ? entries[i0].R : ch == 1 ? entries[i0].G : entries[i0].B;
                float b = ch == 0 ? entries[i1].R : ch == 1 ? entries[i1].G : entries[i1].B;
                return Math.Clamp((int)MathF.Round((a + (b - a) * t) * 4095f), 0, 4095);
            }
            for (int bi = 0; bi < nOut; bi++)
            {
                int bo = Sample1D(bi / denom, 2);
                for (int gi = 0; gi < nOut; gi++)
                {
                    int go = Sample1D(gi / denom, 1);
                    for (int ri = 0; ri < nOut; ri++)
                    {
                        int ro = Sample1D(ri / denom, 0);
                        sb.Append($"{ro} {go} {bo}\r\n");
                    }
                }
            }
            return (sb.ToString(), $"1D ({size1D}) → {nOut}×{nOut}×{nOut} .VLT");
        }

        if (size3D == 0)
        {
            int root = (int)Math.Round(Math.Cbrt(entries.Count));
            if (root >= 2 && root <= 65 && root * root * root == entries.Count) size3D = root;
        }
        if (size3D < 2 || size3D > 65 || entries.Count < size3D * size3D * size3D)
            throw new InvalidOperationException($"Invalid LUT (size={size3D}, entries={entries.Count}).");

        float sp0 = MathF.Max(1e-5f, dMax[0] - dMin[0]);
        float sp1 = MathF.Max(1e-5f, dMax[1] - dMin[1]);
        float sp2 = MathF.Max(1e-5f, dMax[2] - dMin[2]);
        (float R, float G, float B) At(int r, int g, int b) => entries[r + size3D * (g + size3D * b)];
        static (float R, float G, float B) Lerp((float R, float G, float B) a, (float R, float G, float B) b, float t) =>
            (a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t);

        sb.Append("#Panasonic VLT File\r\n");
        sb.Append($"#Converted from {sourceName} ({size3D}x{size3D}x{size3D})\r\n");
        sb.Append($"LUT_3D_SIZE {nOut}\r\n");
        float maxIdx = size3D - 1;

        for (int bi = 0; bi < nOut; bi++)
        {
            float bf = bi / denom;
            for (int gi = 0; gi < nOut; gi++)
            {
                float gf = gi / denom;
                for (int ri = 0; ri < nOut; ri++)
                {
                    float rf = ri / denom;
                    float x = Math.Clamp(((rf - dMin[0]) / sp0) * maxIdx, 0f, maxIdx);
                    float y = Math.Clamp(((gf - dMin[1]) / sp1) * maxIdx, 0f, maxIdx);
                    float z = Math.Clamp(((bf - dMin[2]) / sp2) * maxIdx, 0f, maxIdx);
                    int x0 = (int)x, x1 = Math.Min(size3D - 1, x0 + 1); float dx = x - x0;
                    int y0 = (int)y, y1 = Math.Min(size3D - 1, y0 + 1); float dy = y - y0;
                    int z0 = (int)z, z1 = Math.Min(size3D - 1, z0 + 1); float dz = z - z0;
                    var c00 = Lerp(At(x0, y0, z0), At(x1, y0, z0), dx);
                    var c10 = Lerp(At(x0, y1, z0), At(x1, y1, z0), dx);
                    var c01 = Lerp(At(x0, y0, z1), At(x1, y0, z1), dx);
                    var c11 = Lerp(At(x0, y1, z1), At(x1, y1, z1), dx);
                    var c = Lerp(Lerp(c00, c10, dy), Lerp(c01, c11, dy), dz);
                    int ro = Math.Clamp((int)MathF.Round(c.R * 4095f), 0, 4095);
                    int go = Math.Clamp((int)MathF.Round(c.G * 4095f), 0, 4095);
                    int bo = Math.Clamp((int)MathF.Round(c.B * 4095f), 0, 4095);
                    sb.Append($"{ro} {go} {bo}\r\n");
                }
            }
        }
        return (sb.ToString(), $"{size3D}×{size3D}×{size3D} → {nOut}×{nOut}×{nOut} .VLT");
    }
}
