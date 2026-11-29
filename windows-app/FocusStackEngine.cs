using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace LumixG9RAMUnlocker;

public enum StackOutputFormat
{
    Jpeg95,
    TiffLossless
}

public static class FocusStackEngine
{
    public static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".rw2", ".jpg", ".jpeg", ".tif", ".tiff", ".png", ".dng"
    };

    public static List<string> FindLatestOnSdCard(string driveRoot, int maxCount = 20)
    {
        var dcim = Path.Combine(driveRoot, "DCIM");
        if (!Directory.Exists(dcim)) return new List<string>();

        var files = Directory.EnumerateFiles(dcim, "*.*", SearchOption.AllDirectories)
            .Where(f => SupportedExtensions.Contains(Path.GetExtension(f)))
            .Select(f => new FileInfo(f))
            .OrderByDescending(f => f.LastWriteTimeUtc)
            .ToList();

        if (files.Count == 0) return new List<string>();
        var newest = files[0].LastWriteTimeUtc;
        var recent = files.Where(f => (newest - f.LastWriteTimeUtc).TotalSeconds <= 300).Take(maxCount * 2);

        // Deduplicate RAW+JPEG pairs (prefer JPEG on Windows unless only RW2 exists, or prefer RW2 if WIC Raw Extension installed)
        var byStem = new Dictionary<string, FileInfo>(StringComparer.OrdinalIgnoreCase);
        foreach (var fi in recent)
        {
            var stem = Path.Combine(fi.DirectoryName ?? "", Path.GetFileNameWithoutExtension(fi.Name));
            if (!byStem.TryGetValue(stem, out var existing))
            {
                byStem[stem] = fi;
            }
            else if (fi.Extension.Equals(".jpg", StringComparison.OrdinalIgnoreCase) &&
                     existing.Extension.Equals(".rw2", StringComparison.OrdinalIgnoreCase))
            {
                // Keep JPG when paired with RW2 on Windows for guaranteed zero-codec-setup decoding
                byStem[stem] = fi;
            }
        }
        return byStem.Values
            .OrderBy(f => f.Name, StringComparer.OrdinalIgnoreCase)
            .Take(maxCount)
            .Select(f => f.FullName)
            .ToList();
    }

    public static string Merge(
        IReadOnlyList<string> paths,
        StackOutputFormat format,
        Action<double, string>? onProgress = null)
    {
        if (paths.Count < 2)
            throw new InvalidOperationException("Select at least 2 photos to merge.");

        // Decode first image to establish dimensions
        var (width, height, firstBgra) = DecodeBgra32(paths[0], 0, 0);
        int pixelCount = width * height;
        int kRadius = width >= 8000 ? 11 : 7; // 23px for 80MP, 15px for 20MP

        var accR = new float[pixelCount];
        var accG = new float[pixelCount];
        var accB = new float[pixelCount];
        var accW = new float[pixelCount];

        var luma = new float[pixelCount];
        var lap = new float[pixelCount];
        var tmpH = new float[pixelCount];
        var smooth = new float[pixelCount];

        // Build normalized 1D tent kernel
        int kSize = kRadius * 2 + 1;
        var tent = new float[kSize];
        float tentSum = 0;
        for (int k = 0; k < kSize; k++)
        {
            tent[k] = kRadius + 1 - Math.Abs(k - kRadius);
            tentSum += tent[k];
        }
        for (int k = 0; k < kSize; k++) tent[k] /= tentSum;

        for (int i = 0; i < paths.Count; i++)
        {
            onProgress?.Invoke((double)i / (paths.Count + 1),
                $"Blending {i + 1}/{paths.Count}: {Path.GetFileName(paths[i])} ({width}x{height})...");

            byte[] bgra = (i == 0) ? firstBgra : DecodeBgra32(paths[i], width, height).Bgra;

            // 1. Luminance Y = (0.114*B + 0.587*G + 0.299*R) / 255
            Parallel.For(0, height, y =>
            {
                int row = y * width;
                int bIdx = row * 4;
                for (int x = 0; x < width; x++)
                {
                    float b = bgra[bIdx];
                    float g = bgra[bIdx + 1];
                    float r = bgra[bIdx + 2];
                    luma[row + x] = (0.299f * r + 0.587f * g + 0.114f * b) * (1.0f / 255.0f);
                    bIdx += 4;
                }
            });

            // 2. 3x3 Laplacian sharpness |8*c - sum(8 neighbors)|
            Parallel.For(0, height, y =>
            {
                int y0 = Math.Max(0, y - 1) * width;
                int y1 = y * width;
                int y2 = Math.Min(height - 1, y + 1) * width;
                for (int x = 0; x < width; x++)
                {
                    int xm = Math.Max(0, x - 1);
                    int xp = Math.Min(width - 1, x + 1);
                    float c = luma[y1 + x];
                    float v = 8.0f * c
                            - luma[y0 + xm] - luma[y0 + x] - luma[y0 + xp]
                            - luma[y1 + xm]                - luma[y1 + xp]
                            - luma[y2 + xm] - luma[y2 + x] - luma[y2 + xp];
                    lap[y1 + x] = MathF.Abs(v);
                }
            });

            // 3. Separable 1D tent blur (horizontal then vertical) for smooth, halo-free transitions
            Parallel.For(0, height, y =>
            {
                int row = y * width;
                for (int x = 0; x < width; x++)
                {
                    float s = 0;
                    for (int k = -kRadius; k <= kRadius; k++)
                    {
                        int xx = Math.Clamp(x + k, 0, width - 1);
                        s += lap[row + xx] * tent[k + kRadius];
                    }
                    tmpH[row + x] = s;
                }
            });

            Parallel.For(0, height, y =>
            {
                int row = y * width;
                for (int x = 0; x < width; x++)
                {
                    float s = 0;
                    for (int k = -kRadius; k <= kRadius; k++)
                    {
                        int yy = Math.Clamp(y + k, 0, height - 1);
                        s += tmpH[yy * width + x] * tent[k + kRadius];
                    }
                    smooth[row + x] = s;
                }
            });

            // 4. Soft winner-take-most accumulation: w = (smooth + 1e-4)^4
            Parallel.For(0, height, y =>
            {
                int row = y * width;
                int bIdx = row * 4;
                for (int x = 0; x < width; x++)
                {
                    int idx = row + x;
                    float s = smooth[idx] + 1e-4f;
                    float s2 = s * s;
                    float w = s2 * s2;
                    accB[idx] += w * bgra[bIdx];
                    accG[idx] += w * bgra[bIdx + 1];
                    accR[idx] += w * bgra[bIdx + 2];
                    accW[idx] += w;
                    bIdx += 4;
                }
            });
        }

        onProgress?.Invoke(0.94, $"Encoding {width}x{height} image...");
        var outBgra = new byte[pixelCount * 4];
        Parallel.For(0, height, y =>
        {
            int row = y * width;
            int bIdx = row * 4;
            for (int x = 0; x < width; x++)
            {
                int idx = row + x;
                float invW = accW[idx] > 0 ? 1.0f / accW[idx] : 0;
                outBgra[bIdx]     = (byte)Math.Clamp((int)(accB[idx] * invW + 0.5f), 0, 255);
                outBgra[bIdx + 1] = (byte)Math.Clamp((int)(accG[idx] * invW + 0.5f), 0, 255);
                outBgra[bIdx + 2] = (byte)Math.Clamp((int)(accR[idx] * invW + 0.5f), 0, 255);
                outBgra[bIdx + 3] = 255;
                bIdx += 4;
            }
        });

        var bmp = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgra32, null, outBgra, width * 4);
        bmp.Freeze();

        int mp = (int)Math.Round(pixelCount / 1_000_000.0);
        string ext = format == StackOutputFormat.TiffLossless ? "tif" : "jpg";
        string outDir = Path.GetDirectoryName(paths[0]) ?? Environment.GetFolderPath(Environment.SpecialFolder.Desktop);
        string outPath = Path.Combine(outDir, $"G9_FocusStack_{mp}MP_{DateTime.Now:yyyyMMdd_HHmmss}.{ext}");

        BitmapEncoder encoder = format == StackOutputFormat.TiffLossless
            ? new TiffBitmapEncoder { Compression = TiffCompressOption.Lzw }
            : new JpegBitmapEncoder { QualityLevel = 95 };
        encoder.Frames.Add(BitmapFrame.Create(bmp));
        using (var fs = File.Create(outPath))
        {
            encoder.Save(fs);
        }
        return outPath;
    }

    private static (int Width, int Height, byte[] Bgra) DecodeBgra32(string path, int targetW, int targetH)
    {
        using var fs = File.OpenRead(path);
        var decoder = BitmapDecoder.Create(fs, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        BitmapSource frame = decoder.Frames[0];

        if (targetW > 0 && targetH > 0 && (frame.PixelWidth != targetW || frame.PixelHeight != targetH))
        {
            frame = new TransformedBitmap(frame, new ScaleTransform(
                (double)targetW / frame.PixelWidth,
                (double)targetH / frame.PixelHeight));
        }

        if (frame.Format != PixelFormats.Bgra32)
            frame = new FormatConvertedBitmap(frame, PixelFormats.Bgra32, null, 0);

        int w = frame.PixelWidth;
        int h = frame.PixelHeight;
        var buf = new byte[w * h * 4];
        frame.CopyPixels(buf, w * 4, 0);
        return (w, h, buf);
    }
}
