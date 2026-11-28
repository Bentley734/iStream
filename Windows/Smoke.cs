using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal static class Smoke
    {
        internal static int Run(string mediaPath)
        {
            var folder = Path.Combine(Path.GetTempPath(), "iStream-test-" + Guid.NewGuid().ToString("N"));
            try
            {
                var library = new LocalLibrary(folder);
                library.Values.AutoPlayHighestQuality = true;
                library.Values.Language = "es";
                library.Save();
                var restored = new LocalLibrary(folder).Values;
                Require(restored.AutoPlayHighestQuality && restored.Language == "es", "settings round trip");
                var hd = new PlaybackSource { Name = "Example", Detail = "1080p", Languages = new[] { "es" } };
                var uhd = new PlaybackSource { Name = "Example", Detail = "4K", Languages = new[] { "en" } };
                var unknown = new PlaybackSource { Name = "Example", Detail = "Auto" };
                Require(VideoQuality.Ordered(new[] { unknown, hd, uhd }).SequenceEqual(new[] { uhd, hd, unknown }), "quality ordering");
                Require(VideoQuality.Ordered(new[] { unknown, hd, uhd }.Where(item => AudioPreferences.Accepts(item, restored))).First() == hd,
                    "autoplay language eligibility");
                using (var form = new MainWindow(library, new Network())) Require(form.Handle != IntPtr.Zero, "main window handle");

                var vlc = NativeVideoRuntime.Load();
                using (var surface = new Panel())
                {
                    var instance = PlayerWindow.CreateInstance(vlc, "--quiet", "--no-interact", "--no-plugins-cache", "--aout=dummy");
                    Require(instance != IntPtr.Zero, "VLC initialization");
                    IntPtr player = IntPtr.Zero;
                    try
                    {
                        player = vlc.Player(instance);
                        Require(player != IntPtr.Zero, "VLC player initialization");
                        if (mediaPath != null) TestPlayback(vlc, instance, player, surface, mediaPath);
                    }
                    finally
                    {
                        if (player != IntPtr.Zero) { vlc.Stop(player); vlc.ReleasePlayer(player); }
                        vlc.ReleaseInstance(instance);
                    }
                }
                Console.WriteLine("PASS: desktop window, persisted settings, source quality, and VLC playback runtime.");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
            finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
        }

        static void TestPlayback(NativeVideoRuntime vlc, IntPtr instance, IntPtr player, Panel surface, string path)
        {
            var pointer = NativeVideoRuntime.Utf8(new Uri(Path.GetFullPath(path)).AbsoluteUri);
            IntPtr media;
            try { media = vlc.Media(instance, pointer); }
            finally { Marshal.FreeHGlobal(pointer); }
            Require(media != IntPtr.Zero, "VLC media creation");
            vlc.SetMedia(player, media);
            vlc.ReleaseMedia(media);
            vlc.Window(player, surface.Handle);
            Require(vlc.Play(player) == 0, "VLC playback start");
            var timer = Stopwatch.StartNew();
            while (timer.Elapsed < TimeSpan.FromSeconds(12) && vlc.Time(player) < 350 && vlc.State(player) != 7)
            {
                Application.DoEvents();
                Thread.Sleep(25);
            }
            Require(vlc.Time(player) >= 350, "VLC decoded and advanced the fixture");
        }

        static void Require(bool condition, string operation)
        {
            if (!condition) throw new InvalidOperationException("Failed: " + operation);
        }
    }
}
