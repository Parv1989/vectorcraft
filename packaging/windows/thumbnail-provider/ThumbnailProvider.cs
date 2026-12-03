using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace VectorCraft.ThumbnailProvider
{
    [ComVisible(true)]
    [Guid("B824B49D-22AC-4161-AC8A-9916E8FA3F7F")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IInitializeWithStream
    {
        void Initialize(IStream stream, uint mode);
    }

    [ComVisible(true)]
    [Guid("E357FCCD-A995-4576-B01F-234630154E96")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IThumbnailProvider
    {
        void GetThumbnail(uint edge, out IntPtr bitmap, out WtsAlphaType alphaType);
    }

    public enum WtsAlphaType : uint { Unknown = 0, RGB = 1, ARGB = 2 }

    [ComVisible(true)]
    [Guid("A3B1B4A0-3E5D-4D95-9D2E-81E12A67C402")]
    [ClassInterface(ClassInterfaceType.None)]
    public sealed class ThumbnailProvider : IInitializeWithStream, IThumbnailProvider
    {
        private const long MaxDocumentBytes = 512L * 1024L * 1024L;
        private string _documentPath;

        public void Initialize(IStream stream, uint mode)
        {
            if (stream == null) throw new ArgumentNullException("stream");
            System.Runtime.InteropServices.ComTypes.STATSTG stat;
            stream.Stat(out stat, 1);
            long size = stat.cbSize;
            if (size <= 0 || size > MaxDocumentBytes)
                throw new COMException("VectorCraft document size is outside the thumbnail limit.", unchecked((int)0x800700DF));

            string path = Path.Combine(Path.GetTempPath(), "VectorCraftThumb-" + Guid.NewGuid().ToString("N") + ".vectorcraft");
            try
            {
                using (FileStream output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    long remaining = size;
                    while (remaining > 0)
                    {
                        int requested = (int)Math.Min(64 * 1024, remaining);
                        byte[] chunk = new byte[requested];
                        IntPtr readCount = Marshal.AllocHGlobal(sizeof(int));
                        try
                        {
                            stream.Read(chunk, requested, readCount);
                            int read = Marshal.ReadInt32(readCount);
                            if (read <= 0) throw new EndOfStreamException("The document stream ended early.");
                            output.Write(chunk, 0, read);
                            remaining -= read;
                        }
                        finally { Marshal.FreeHGlobal(readCount); }
                    }
                }
                _documentPath = path;
            }
            catch
            {
                TryDelete(path);
                throw;
            }
        }

        public void GetThumbnail(uint edge, out IntPtr bitmap, out WtsAlphaType alphaType)
        {
            bitmap = IntPtr.Zero;
            alphaType = WtsAlphaType.Unknown;
            string source = _documentPath;
            if (source == null || edge == 0 || edge > 2048)
                throw new COMException("The thumbnail request is invalid.", unchecked((int)0x80070057));

            string cli = Path.Combine(Path.GetDirectoryName(typeof(ThumbnailProvider).Assembly.Location) ?? "", "vectorcraft-cli.exe");
            if (!File.Exists(cli))
                throw new COMException("VectorCraft CLI is missing beside the thumbnail provider.", unchecked((int)0x80070002));

            string png = Path.Combine(Path.GetTempPath(), "VectorCraftThumb-" + Guid.NewGuid().ToString("N") + ".png");
            try
            {
                ProcessStartInfo start = new ProcessStartInfo
                {
                    FileName = cli,
                    Arguments = "run --in " + Quote(source) + " --export " + Quote(png) + " --scale 0.25",
                    WorkingDirectory = Path.GetDirectoryName(cli) ?? Environment.CurrentDirectory,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                };

                Process process = Process.Start(start);
                if (process == null) throw new InvalidOperationException("Could not start VectorCraft CLI.");
                using (process)
                {
                    process.OutputDataReceived += (sender, args) => { };
                    process.ErrorDataReceived += (sender, args) => { };
                    process.BeginOutputReadLine();
                    process.BeginErrorReadLine();
                    if (!process.WaitForExit(30000))
                    {
                        try { process.Kill(); } catch { }
                        throw new TimeoutException("VectorCraft thumbnail rendering timed out.");
                    }
                    if (process.ExitCode != 0 || !File.Exists(png))
                        throw new InvalidOperationException("VectorCraft could not render this document thumbnail.");
                }

                using (Bitmap sourceBitmap = new Bitmap(png))
                using (Bitmap result = new Bitmap((int)edge, (int)edge, PixelFormat.Format32bppArgb))
                using (Graphics graphics = Graphics.FromImage(result))
                {
                    graphics.Clear(Color.Transparent);
                    graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    graphics.SmoothingMode = SmoothingMode.HighQuality;
                    double scale = Math.Min((double)edge / sourceBitmap.Width, (double)edge / sourceBitmap.Height);
                    int width = Math.Max(1, (int)Math.Round(sourceBitmap.Width * scale));
                    int height = Math.Max(1, (int)Math.Round(sourceBitmap.Height * scale));
                    int x = ((int)edge - width) / 2;
                    int y = ((int)edge - height) / 2;
                    graphics.DrawImage(sourceBitmap, new Rectangle(x, y, width, height));
                    bitmap = result.GetHbitmap(Color.Transparent);
                    alphaType = WtsAlphaType.ARGB;
                }
            }
            finally
            {
                TryDelete(png);
                if (source != null) TryDelete(source);
                _documentPath = null;
            }
        }

        private static string Quote(string value)
        {
            return "\"" + value + "\"";
        }

        private static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}