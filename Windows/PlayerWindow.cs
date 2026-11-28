using System;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal sealed class PlayerWindow : Form
    {
        readonly PlaybackSource source;
        readonly string language;
        readonly double resume;
        readonly Action<double, bool> commit;
        readonly NativeVideoRuntime vlc;
        readonly VideoWindowPresentation presentation;
        readonly Panel surface = new Panel { Dock = DockStyle.Fill, BackColor = Color.Black };
        readonly FlowLayoutPanel controls = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 68, Padding = new Padding(10, 8, 8, 2) };
        readonly TrackBar timeline = new TrackBar { Maximum = 1000, Width = 190, TickStyle = TickStyle.None, Enabled = false };
        readonly Label time = new Label { AutoSize = true, Padding = new Padding(4, 7, 4, 0) };
        readonly ComboBox audio = new ComboBox { AccessibleName = "Audio tracks", DropDownStyle = ComboBoxStyle.DropDownList, Width = 168, Visible = false };
        readonly ComboBox subtitles = new ComboBox { AccessibleName = "Subtitles", DropDownStyle = ComboBoxStyle.DropDownList, Width = 168, Visible = false };
        readonly Button play, fill;
        readonly Timer poll = new Timer { Interval = 250 };
        IntPtr instance, player;
        long position, duration;
        bool scrubbing, ready, startedVideo, ended, resuming, audioChosen, subtitleChosen, filling;
        internal bool Failed { get; private set; }
        DateTime deadline, reportAt;

        internal PlayerWindow(PlaybackSource source, string title, string language, double resume, Action<double, bool> commit)
        {
            this.source = source; this.language = language; this.resume = resume; this.commit = commit;
            vlc = NativeVideoRuntime.Load();
            presentation = new VideoWindowPresentation(this);
            Text = title;
            Size = new Size(1160, 730);
            MinimumSize = new Size(800, 480);
            StartPosition = FormStartPosition.CenterParent;
            BackColor = Theme.Background;
            ForeColor = Theme.Ink;
            Font = Theme.Body;
            controls.BackColor = Theme.Surface;
            play = Theme.Button("Pause", Toggle);
            fill = Theme.Button("Fill Screen", () => { filling = !filling; ApplyCrop(); });
            controls.Controls.AddRange(new Control[] {
                Theme.Button("−10 s", () => Seek(position - 10000)), play, Theme.Button("+10 s", () => Seek(position + 10000)),
                timeline, time, Theme.Button("Fullscreen", () => SetMode(presentation.Mode == VideoWindowMode.Fullscreen ?
                    VideoWindowMode.Inline : VideoWindowMode.Fullscreen)), fill,
                Theme.Button("Picture in Picture", () => SetMode(VideoWindowMode.Floating)), audio, subtitles
            });
            Controls.Add(surface);
            Controls.Add(controls);
            audio.SelectionChangeCommitted += delegate
            {
                var track = audio.SelectedItem as NativeVideoRuntime.Track;
                if (track == null || player == IntPtr.Zero) return;
                audioChosen = true;
                vlc.SetAudio(player, track.Id);
            };
            subtitles.SelectionChangeCommitted += delegate
            {
                var track = subtitles.SelectedItem as NativeVideoRuntime.Track;
                if (track != null && player != IntPtr.Zero)
                {
                    subtitleChosen = true;
                    vlc.SetSubtitle(player, track.Id);
                }
            };
            timeline.MouseDown += delegate { scrubbing = true; };
            timeline.MouseUp += delegate { scrubbing = false; Seek(duration * timeline.Value / timeline.Maximum); };
            timeline.KeyUp += delegate { Seek(duration * timeline.Value / timeline.Maximum); };
            timeline.AccessibleName = "Playback position";
            surface.Resize += delegate { if (filling) ApplyCrop(); };
            poll.Tick += delegate { Tick(); };
            Shown += delegate { Start(); };
        }

        internal static IntPtr CreateInstance(NativeVideoRuntime vlc, params string[] flags)
        {
            var values = Array.ConvertAll(flags, NativeVideoRuntime.Utf8);
            IntPtr arguments = Marshal.AllocHGlobal(values.Length * IntPtr.Size);
            try
            {
                Marshal.Copy(values, 0, arguments, values.Length);
                return vlc.Create(values.Length, arguments);
            }
            finally
            {
                Marshal.FreeHGlobal(arguments);
                foreach (var pointer in values) Marshal.FreeHGlobal(pointer);
            }
        }

        void Start()
        {
            try
            {
                instance = CreateInstance(vlc, "--quiet", "--no-interact", "--no-plugins-cache", "--no-video-title-show");
                if (instance == IntPtr.Zero) throw new InvalidOperationException();
                player = vlc.Player(instance);
                if (player == IntPtr.Zero) throw new InvalidOperationException();
                var pointer = NativeVideoRuntime.Utf8(source.Url.AbsoluteUri);
                IntPtr media;
                try { media = vlc.Media(instance, pointer); }
                finally { Marshal.FreeHGlobal(pointer); }
                if (media == IntPtr.Zero) throw new InvalidOperationException();
                try
                {
                    if (language != "all") vlc.Option(media, ":audio-language=" + language);
                    if (Network.WebUri(source.Referer) != null) vlc.Option(media, ":http-referrer=" + source.Referer);
                    vlc.SetMedia(player, media);
                }
                finally { vlc.ReleaseMedia(media); }
                vlc.Window(player, surface.Handle);
                if (vlc.Play(player) != 0) throw new InvalidOperationException();
                deadline = DateTime.UtcNow.AddSeconds(30);
                reportAt = DateTime.UtcNow.AddSeconds(5);
                poll.Start();
            }
            catch (Exception) { Fail(); }
        }

        void Tick()
        {
            int state = vlc.State(player);
            ready = ready || state == 3 || state == 4;
            long now = vlc.Time(player);
            if (now >= 0) position = now;
            startedVideo = startedVideo || vlc.HasVideoOutput(player) != 0 && (state == 3 || now > 0);
            if (state == 7 || (!startedVideo && (state == 6 || DateTime.UtcNow >= deadline))) { Fail(); return; }
            duration = Math.Max(0L, vlc.Length(player));
            timeline.Enabled = duration > 0 && vlc.Seekable(player) != 0;
            if (!resuming && ready && timeline.Enabled)
            {
                resuming = true;
                if (resume >= 5 && resume * 1000 < duration) Seek((long)(resume * 1000));
            }
            if (startedVideo && state != 6)
            {
                UpdateTracks();
                if (DateTime.UtcNow >= reportAt)
                {
                    reportAt = DateTime.UtcNow.AddSeconds(5);
                    if (resuming || resume < 5) commit(position / 1000.0, false);
                }
            }
            if (ready && state == 6 && !ended)
            {
                ended = true;
                commit(0, true);
            }
            if (!scrubbing && duration > 0) timeline.Value = (int)Math.Min(timeline.Maximum, Math.Max(0, position) * timeline.Maximum / duration);
            time.Text = ready ? Format(position) + " / " + Format(duration) : "Opening video…";
            play.Text = state == 3 ? "Pause" : "Play";
        }

        void UpdateTracks()
        {
            var tracks = vlc.Tracks(player, true);
            var current = vlc.Audio(player);
            if (!audioChosen && language != "all" && tracks.Count > 1)
            {
                var matches = tracks.Where(track => AudioPreferences.TrackLanguage(track.ToString()) == language).ToArray();
                if (matches.Any(track => track.Id == current)) audioChosen = true;
                else if (matches.Length > 0 && vlc.SetAudio(player, matches[0].Id) == 0) current = vlc.Audio(player);
            }
            UpdateChoice(audio, tracks, current, tracks.Count > 1);
            var captions = vlc.Tracks(player, false);
            if (!subtitleChosen)
            {
                string preferred = language == "all" ? "en" : language;
                var playing = tracks.FirstOrDefault(track => track.Id == current);
                string spoken = AudioPreferences.TrackLanguage(playing?.ToString()) ??
                    (tracks.Count <= 1 && source.Languages.Length == 1 ? source.Languages[0] : null);
                var translated = spoken == null || spoken == preferred ? null :
                    captions.FirstOrDefault(track => AudioPreferences.TrackLanguage(track.ToString()) == preferred);
                int desired = translated?.Id ?? -1;
                if (vlc.Subtitle(player) != desired) vlc.SetSubtitle(player, desired);
            }
            if (captions.Count > 0) captions.Insert(0, new NativeVideoRuntime.Track(-1, "Subtitles Off"));
            UpdateChoice(subtitles, captions, vlc.Subtitle(player), captions.Count > 0);
        }

        static void UpdateChoice(ComboBox box, System.Collections.Generic.List<NativeVideoRuntime.Track> tracks, int selected, bool visible)
        {
            if (box.DroppedDown) return;
            box.Visible = visible;
            if (!box.Items.Cast<NativeVideoRuntime.Track>().Select(track => track.Id + ":" + track)
                    .SequenceEqual(tracks.Select(track => track.Id + ":" + track)))
            {
                box.Items.Clear();
                box.Items.AddRange(tracks.ToArray());
            }
            int index = tracks.FindIndex(track => track.Id == selected);
            if (box.SelectedIndex != index) box.SelectedIndex = index;
        }

        void Fail()
        {
            Failed = true;
            poll.Stop();
            Close();
        }

        void Seek(long target) { if (timeline.Enabled) vlc.Seek(player, Math.Max(0, Math.Min(duration, target))); }

        void Toggle()
        {
            if (!ready) return;
            if (vlc.State(player) == 3) vlc.Pause(player);
            else
            {
                if (ended) { ended = false; resuming = true; }
                vlc.Play(player);
            }
        }

        static string Format(long milliseconds)
        {
            var value = TimeSpan.FromMilliseconds(Math.Max(0, milliseconds));
            return value.TotalHours >= 1 ? value.ToString(@"h\:mm\:ss") : value.ToString(@"m\:ss");
        }

        void ApplyCrop()
        {
            fill.Text = filling ? "Fit Video" : "Fill Screen";
            if (player == IntPtr.Zero || surface.Height <= 0 || surface.Width <= 0) return;
            var value = filling ? NativeVideoRuntime.Utf8(surface.Width + ":" + surface.Height) : IntPtr.Zero;
            try { vlc.Crop(player, value); }
            finally { if (value != IntPtr.Zero) Marshal.FreeHGlobal(value); }
        }

        void SetMode(VideoWindowMode mode)
        {
            presentation.SetMode(mode);
            controls.Visible = mode != VideoWindowMode.Floating;
            if (filling) ApplyCrop();
        }

        protected override void WndProc(ref Message message)
        {
            if (presentation != null && presentation.HandleSystemCommand(message, () => SetMode(VideoWindowMode.Inline))) return;
            base.WndProc(ref message);
        }

        protected override bool ProcessCmdKey(ref Message message, Keys keys)
        {
            if (keys == Keys.F11 || (keys == Keys.Escape && presentation.Mode != VideoWindowMode.Inline))
            {
                SetMode(presentation.Mode == VideoWindowMode.Inline ? VideoWindowMode.Fullscreen : VideoWindowMode.Inline);
                return true;
            }
            return base.ProcessCmdKey(ref message, keys);
        }

        protected override void OnFormClosed(FormClosedEventArgs args)
        {
            if (startedVideo && !ended && (resuming || resume < 5)) commit(position / 1000.0, false);
            base.OnFormClosed(args);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                poll.Dispose();
                if (player != IntPtr.Zero) { vlc.Stop(player); vlc.ReleasePlayer(player); player = IntPtr.Zero; }
                if (instance != IntPtr.Zero) { vlc.ReleaseInstance(instance); instance = IntPtr.Zero; }
            }
            base.Dispose(disposing);
        }
    }
}
