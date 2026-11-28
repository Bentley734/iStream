using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal static class Smoke
    {
        internal static int Run(string mediaPath, string stream, string download)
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

                var network = new Network();
                var vlc = NativeVideoRuntime.Load();
                var instance = PlayerWindow.CreateInstance(vlc, "--quiet", "--no-interact", "--no-plugins-cache");
                Require(instance != IntPtr.Zero, "VLC initialization");
                vlc.ReleaseInstance(instance);

                if (stream != null)
                    TestPlayback(new PlaybackSource { Url = new Uri(stream), Name = "Network fixture" }, "network stream");
                var title = new Title { Id = "fixture", Name = "Playback fixture", Type = "movie" };
                if (mediaPath != null)
                {
                    var item = new SavedVideo { Title = title, Name = "Offline fixture", File = "Vidéo hors ligne" + Path.GetExtension(mediaPath) };
                    var path = library.VideoPath(item);
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    File.Copy(mediaPath, path);
                    library.Values.Downloads.Add(item);
                    library.Save();
                    TestDownload(new LocalLibrary(folder), "library video with a Unicode filename");
                }
                if (download != null)
                {
                    Task.Run(() => library.Download(title, null, new PlaybackSource { Url = new Uri(download), Name = "HTTPS fixture" },
                        network, CancellationToken.None)).GetAwaiter().GetResult();
                    TestDownload(new LocalLibrary(folder), "video saved by the HTTPS downloader");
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

        static void TestDownload(LocalLibrary library, string operation)
        {
            bool played = false, opening = false;
            using (var window = new MainWindow(library, new Network()))
            using (var timer = new System.Windows.Forms.Timer { Interval = 100 })
            {
                var elapsed = Stopwatch.StartNew();
                timer.Tick += delegate
                {
                    var player = Application.OpenForms.OfType<PlayerWindow>().FirstOrDefault();
                    if (player?.PlaybackAdvanced == true)
                    {
                        played = true;
                        player.Close();
                    }
                    if (elapsed.Elapsed < TimeSpan.FromSeconds(70)) return;
                    if (player != null) player.Close();
                    else if (Application.OpenForms.OfType<Form>().Count() == 1) window.Close();
                };
                window.Shown += delegate
                {
                    if (opening) return;
                    opening = true;
                    window.BeginInvoke(new Action(() =>
                    {
                        var downloads = Descendants(window).OfType<Button>().Single(button => button.AccessibleName == "Downloads");
                        downloads.PerformClick();
                        var row = Descendants(window).OfType<ListBox>().SingleOrDefault(list => list.AccessibleName == "Downloaded videos");
                        if (row?.SelectedItem == null) { window.Close(); return; }
                        var play = Descendants(window).OfType<Button>().Single(button => button.Text == "Play Download");
                        timer.Start();
                        play.PerformClick();
                        timer.Stop();
                        window.Close();
                    }));
                };
                window.ShowDialog();
                Require(played, operation);
            }
            Console.WriteLine("PASS: " + operation);
        }

        static IEnumerable<Control> Descendants(Control parent)
        {
            foreach (Control child in parent.Controls)
            {
                yield return child;
                foreach (var descendant in Descendants(child)) yield return descendant;
            }
        }

        static void TestPlayback(PlaybackSource source, string operation)
        {
            using (var player = new PlayerWindow(source, "iStream · Playback test", "all", 0, (_, completed) => { }))
            using (var timer = new System.Windows.Forms.Timer { Interval = 100 })
            {
                var elapsed = Stopwatch.StartNew();
                timer.Tick += delegate
                {
                    if (!player.PlaybackAdvanced && elapsed.Elapsed < TimeSpan.FromSeconds(70)) return;
                    timer.Stop();
                    player.Close();
                };
                timer.Start();
                player.ShowDialog();
                Require(player.PlaybackAdvanced && !player.Failed, operation);
            }
            Console.WriteLine("PASS: " + operation);
        }

        static void Require(bool condition, string operation)
        {
            if (!condition) throw new InvalidOperationException("Failed: " + operation);
        }
    }
}
