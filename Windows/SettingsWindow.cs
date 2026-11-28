using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal sealed class SettingsWindow : Form
    {
        readonly LocalLibrary library;
        readonly PlexClient plex;
        readonly StreamSources sources;
        readonly CancellationTokenSource lifetime = new CancellationTokenSource();
        readonly ComboBox server = Theme.Combo("Plex server", 310);
        readonly ComboBox movies = Theme.Combo("Plex movie library", 310);
        readonly ComboBox tv = Theme.Combo("Plex TV library", 310);
        readonly Label plexStatus = Theme.Text("");
        readonly ListBox addOns = new ListBox { Width = 495, Height = 90, AccessibleName = "Installed add-ons",
            BackColor = Theme.Surface, ForeColor = Theme.Ink, HorizontalScrollbar = true };
        bool configuringPlex, presetServer;

        internal SettingsWindow(LocalLibrary library, PlexClient plex, StreamSources sources)
        {
            this.library = library; this.plex = plex; this.sources = sources;
            Text = "Settings · iStream";
            Font = Theme.Body;
            BackColor = Theme.Background;
            ForeColor = Theme.Ink;
            Size = new Size(660, 700);
            MinimumSize = new Size(580, 480);
            StartPosition = FormStartPosition.CenterParent;
            var shell = new GlassShell { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 1, Padding = new Padding(9) };
            var form = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoScroll = true, FlowDirection = FlowDirection.TopDown,
                BackColor = Color.Transparent, WrapContents = false, Margin = Padding.Empty, Padding = new Padding(22, 16, 20, 22) };
            form.Controls.Add(Theme.Text("Playback", Theme.Heading));
            var audio = Theme.Combo("Preferred audio language", 260);
            audio.Items.AddRange(AudioPreferences.Choices);
            audio.SelectedItem = AudioPreferences.Choices.FirstOrDefault(item => item.Code == library.Values.Language) ?? AudioPreferences.Choices[0];
            audio.SelectedIndexChanged += delegate { library.Values.Language = ((AudioPreferences)audio.SelectedItem).Code; library.Save(); };
            form.Controls.Add(Theme.Text("Preferred audio language"));
            form.Controls.Add(audio);
            form.Controls.Add(Check("Include streams with unknown audio language", library.Values.IncludeUnknown,
                value => library.Values.IncludeUnknown = value));
            form.Controls.Add(Check("Automatically Play the Highest Quality Source", library.Values.AutoPlayHighestQuality,
                value => library.Values.AutoPlayHighestQuality = value));
            form.Controls.Add(Heading("Movies"));
            form.Controls.Add(Check("Show Movie Categories", library.Values.ShowCategories, value => library.Values.ShowCategories = value));

            form.Controls.Add(Heading("Plex"));
            var link = Theme.Button("Link Plex Account", () => _ = Connect());
            var linkPage = Theme.Button("Open plex.tv/link", () => OpenWeb("https://plex.tv/link"));
            var refresh = Theme.Button("Refresh Servers", () => _ = RefreshPlex());
            var disconnect = Theme.Button("Disconnect", () =>
            {
                if (configuringPlex) return;
                plex.Disconnect();
                server.Items.Clear();
                movies.Items.Clear();
                tv.Items.Clear();
                plexStatus.Text = "Plex account disconnected.";
            });
            var plexButtons = new FlowLayoutPanel { Width = 548, AutoSize = true, WrapContents = true };
            plexButtons.Controls.AddRange(new Control[] { link, linkPage, refresh, disconnect });
            form.Controls.Add(plexButtons);
            plexStatus.MaximumSize = new Size(530, 0);
            plexStatus.ForeColor = Theme.Accent;
            form.Controls.Add(plexStatus);
            form.Controls.Add(Theme.Text("Server"));
            form.Controls.Add(server);
            form.Controls.Add(Theme.Text("Movie library"));
            form.Controls.Add(movies);
            form.Controls.Add(Theme.Text("TV library"));
            form.Controls.Add(tv);
            server.SelectedIndexChanged += async delegate
            {
                if (configuringPlex || presetServer || !(server.SelectedItem is PlexChoice item)) return;
                library.Values.PlexServer = item.Key;
                library.Values.MovieLibrary = library.Values.TelevisionLibrary = null;
                library.Save();
                await PlexAction(() => LoadSections(item.Key));
            };
            movies.SelectedIndexChanged += delegate
            {
                if (configuringPlex) return;
                library.Values.MovieLibrary = (movies.SelectedItem as PlexChoice)?.Key;
                library.Save();
            };
            tv.SelectedIndexChanged += delegate
            {
                if (configuringPlex) return;
                library.Values.TelevisionLibrary = (tv.SelectedItem as PlexChoice)?.Key;
                library.Save();
            };

            form.Controls.Add(Heading("Website sources"));
            foreach (var name in StreamSources.Names)
            {
                form.Controls.Add(Check(name, !library.Values.DisabledSources.Contains(name), value =>
                {
                    if (value) library.Values.DisabledSources.Remove(name);
                    else if (!library.Values.DisabledSources.Contains(name)) library.Values.DisabledSources.Add(name);
                }));
            }
            form.Controls.Add(Heading("Anime sources"));
            var animeSites = new CheckedListBox { Width = 495, Height = 150, CheckOnClick = true, AccessibleName = "Anime sources",
                BackColor = Theme.Surface, ForeColor = Theme.Ink };
            foreach (var site in AnimeCatalog.Sites)
                animeSites.Items.Add(site.name + (site.adapter == null ? " · Browser" : ""), !library.Values.DisabledAnimeSites.Contains(site.id));
            animeSites.ItemCheck += (_, change) =>
            {
                var id = AnimeCatalog.Sites[change.Index].id;
                if (change.NewValue == CheckState.Checked) library.Values.DisabledAnimeSites.Remove(id);
                else if (!library.Values.DisabledAnimeSites.Contains(id)) library.Values.DisabledAnimeSites.Add(id);
                library.Save();
            };
            form.Controls.Add(animeSites);
            form.Controls.Add(Heading("Streaming add-ons"));
            form.Controls.Add(Theme.Text("HTTPS or stremio:// manifest URL"));
            var input = new TextBox { Width = 495, AccessibleName = "Add-on manifest URL", BackColor = Theme.Surface, ForeColor = Theme.Ink };
            var message = Theme.Text("");
            message.MaximumSize = new Size(530, 0);
            var install = Theme.Button("Install Add-on", delegate { });
            install.Click += async delegate
            {
                install.Enabled = false;
                try
                {
                    var manifest = await sources.ValidateAddon(input.Text, lifetime.Token);
                    if (IsDisposed) return;
                    if (!library.Values.Addons.Contains(manifest.AbsoluteUri))
                    {
                        library.Values.Addons.Add(manifest.AbsoluteUri);
                        library.Save();
                        RefreshAddons();
                    }
                    input.Clear();
                    message.Text = "Add-on installed.";
                }
                catch (Exception ex) { if (!IsDisposed) message.Text = ex is ArgumentException ? ex.Message : "The add-on could not be installed."; }
                finally { if (!IsDisposed) install.Enabled = true; }
            };
            form.Controls.Add(input);
            form.Controls.Add(install);
            form.Controls.Add(message);
            form.Controls.Add(addOns);
            form.Controls.Add(Theme.Button("Remove Selected Add-on", () =>
            {
                var selected = addOns.SelectedItem as string;
                if (selected == null) return;
                library.Values.Addons.Remove(selected);
                library.Save();
                RefreshAddons();
            }));
            RefreshAddons();
            form.Controls.Add(Heading("Updates"));
            form.Controls.Add(Theme.Text("iStream " + BuildInfo.Version));
            form.Controls.Add(Theme.Button("View GitHub Releases", () => OpenWeb("https://github.com/Bentley734/iStream/releases")));
            form.Controls.Add(Theme.Button("Done", Close));
            shell.Controls.Add(form, 0, 0);
            Controls.Add(shell);
            Shown += delegate { _ = RefreshPlex(); };
        }

        static Label Heading(string title)
        {
            var label = Theme.Text(title, Theme.Heading);
            label.Margin = new Padding(3, 22, 3, 6);
            return label;
        }

        CheckBox Check(string caption, bool initial, Action<bool> update)
        {
            var check = new CheckBox { Text = caption, AutoSize = true, Checked = initial, ForeColor = Theme.Ink, Margin = new Padding(3, 4, 3, 4) };
            check.CheckedChanged += delegate { update(check.Checked); library.Save(); };
            return check;
        }

        void RefreshAddons()
        {
            addOns.Items.Clear();
            addOns.Items.AddRange(library.Values.Addons.ToArray());
        }

        Task Connect()
        {
            return PlexAction(async () =>
            {
                await plex.Link(code => plexStatus.Text = "Visit plex.tv/link and enter " + code + ".", lifetime.Token);
                await LoadServers();
            });
        }

        Task RefreshPlex() { return PlexAction(LoadServers); }

        async Task PlexAction(Func<Task> action)
        {
            if (configuringPlex) return;
            configuringPlex = true;
            server.Enabled = movies.Enabled = tv.Enabled = false;
            try
            {
                plexStatus.Text = "Connecting to Plex…";
                await action();
            }
            catch (Exception ex)
            {
                if (!IsDisposed) plexStatus.Text = ex is IOException ? ex.Message : "Couldn’t connect to Plex.";
            }
            finally
            {
                configuringPlex = false;
                if (!IsDisposed) server.Enabled = movies.Enabled = tv.Enabled = true;
            }
        }

        async Task LoadServers()
        {
            if (String.IsNullOrEmpty(library.PlexToken)) { plexStatus.Text = "Link your account to select libraries."; return; }
            var values = await plex.RefreshServers(lifetime.Token);
            if (IsDisposed) return;
            presetServer = true;
            try { Fill(server, values, library.Values.PlexServer); }
            finally { presetServer = false; }
            if (server.SelectedItem is PlexChoice selected)
            {
                library.Values.PlexServer = selected.Key;
                library.Save();
                await LoadSections(selected.Key);
            }
            else
            {
                movies.Items.Clear(); tv.Items.Clear();
                plexStatus.Text = "No Plex servers with a secure connection were found.";
            }
        }

        async Task LoadSections(string selected)
        {
            var all = await plex.Sections(selected, lifetime.Token);
            if (IsDisposed) return;
            Fill(movies, all.Where(item => item.Type == "movie").ToArray(), library.Values.MovieLibrary);
            Fill(tv, all.Where(item => item.Type == "show").ToArray(), library.Values.TelevisionLibrary);
            library.Values.MovieLibrary = (movies.SelectedItem as PlexChoice)?.Key;
            library.Values.TelevisionLibrary = (tv.SelectedItem as PlexChoice)?.Key;
            library.Save();
            plexStatus.Text = "Plex connected.";
        }

        static void Fill(ComboBox box, PlexChoice[] choices, string key)
        {
            box.Items.Clear();
            box.Items.AddRange(choices);
            if (choices.Length > 0) box.SelectedItem = choices.FirstOrDefault(choice => choice.Key == key) ?? choices[0];
        }

        static void OpenWeb(string url)
        {
            try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
            catch (Exception) { MessageBox.Show("Open " + url + " in your browser.", "iStream"); }
        }

        protected override void OnFormClosing(FormClosingEventArgs args)
        {
            lifetime.Cancel();
            base.OnFormClosing(args);
        }
    }
}
