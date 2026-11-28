using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal sealed class MainWindow : Form
    {
        enum Screen { Movies, Television, Anime, Watchlist, History, Downloads, Details }
        readonly LocalLibrary library;
        readonly Network network;
        readonly Catalog catalog;
        readonly AnimeCatalog anime;
        readonly PlexClient plex;
        readonly StreamSources sources;
        readonly Panel body = new Panel { Dock = DockStyle.Fill };
        readonly Label heading = Theme.Text("", Theme.Heading);
        readonly Label status = Theme.Text("");
        readonly FlowLayoutPanel toolbar = Theme.Tools();
        readonly TextBox search = new TextBox { AccessibleName = "Search titles", Width = 248, BorderStyle = BorderStyle.FixedSingle,
            BackColor = Theme.Surface, ForeColor = Theme.Ink };
        readonly ComboBox origin = Theme.Combo("Catalog", 125);
        readonly ComboBox category = Theme.Combo("Movie category", 160);
        readonly System.Windows.Forms.Timer debounce = new System.Windows.Forms.Timer { Interval = 330 };
        readonly SemaphoreSlim imageSlots = new SemaphoreSlim(5);
        CancellationTokenSource work = new CancellationTokenSource();
        readonly CancellationTokenSource lifetime = new CancellationTokenSource();
        CancellationTokenSource streams = new CancellationTokenSource();
        Screen screen = Screen.Movies, fromDetails = Screen.Movies;
        readonly Dictionary<Screen, GlassButton> navigation = new Dictionary<Screen, GlassButton>();
        bool updatingToolbar, downloading, playing;
        Title detail;
        Episode episode;
        readonly HashSet<string> playedInDetails = new HashSet<string>();
        ListBox available;
        ComboBox episodes;
        Label streamStatus;
        Button streamPlay, streamDownload;
        int offset, animePage;
        string previousSearch = "";
        Button more;

        internal MainWindow(LocalLibrary library, Network network)
        {
            this.library = library; this.network = network;
            catalog = new Catalog(network); anime = new AnimeCatalog(network); plex = new PlexClient(network, library); sources = new StreamSources(network);
            Text = "iStream";
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            Font = Theme.Body;
            ForeColor = Theme.Ink;
            BackColor = Theme.Background;
            AutoScaleMode = AutoScaleMode.Dpi;
            MinimumSize = new Size(840, 525);
            Size = new Size(1200, 800);
            StartPosition = FormStartPosition.CenterScreen;

            var shell = new GlassShell { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, Padding = new Padding(9) };
            shell.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 226));
            shell.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            var sidebar = new Panel { Dock = DockStyle.Fill, BackColor = Color.Transparent, Margin = new Padding(0, 0, 8, 0) };
            var rail = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false,
                BackColor = Color.Transparent, Padding = new Padding(12, 22, 8, 8), AutoScroll = true };
            var brand = new Panel { Width = 168, Height = 39, Margin = new Padding(8, 0, 0, 18) };
            var name = Theme.Text("iStream", Theme.Brand);
            name.Location = new Point(33, 0);
            brand.Controls.Add(name);
            brand.Paint += (_, args) => Theme.DrawIcon(args.Graphics, NavigationIcon.Brand, new Point(0, 8), Theme.Ink, 24);
            rail.Controls.Add(brand);
            AddNavigation(rail, Screen.Movies, NavigationIcon.Movies, "Movies");
            AddNavigation(rail, Screen.Television, NavigationIcon.Television, "TV Shows");
            AddNavigation(rail, Screen.Anime, NavigationIcon.Anime, "Anime");
            AddNavigation(rail, Screen.Watchlist, NavigationIcon.Watchlist, "Watchlist");
            AddNavigation(rail, Screen.History, NavigationIcon.History, "Continue Watching");
            AddNavigation(rail, Screen.Downloads, NavigationIcon.Downloads, "Downloads");
            EventHandler closeDetails = delegate { if (screen == Screen.Details) Navigate(fromDetails, previousSearch); };
            rail.Click += closeDetails;
            brand.Click += closeDetails;
            name.Click += closeDetails;
            var bottom = new Panel { Dock = DockStyle.Bottom, Height = 65, Padding = new Padding(13, 9, 15, 13),
                BackColor = Color.Transparent };
            var settings = SidebarButton(NavigationIcon.Settings, "Settings", OpenSettings);
            settings.Dock = DockStyle.Fill;
            bottom.Controls.Add(settings);
            sidebar.Controls.Add(rail);
            sidebar.Controls.Add(bottom);

            var page = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4, Margin = Padding.Empty,
                BackColor = Color.Transparent, Padding = new Padding(20, 16, 14, 12) };
            page.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            page.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            page.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            heading.Margin = new Padding(0, 0, 0, 8);
            status.ForeColor = Theme.Muted;
            status.Margin = new Padding(0, 8, 0, 0);
            page.Controls.Add(heading, 0, 0);
            page.Controls.Add(toolbar, 0, 1);
            page.Controls.Add(body, 0, 2);
            page.Controls.Add(status, 0, 3);
            shell.Controls.Add(sidebar, 0, 0);
            shell.Controls.Add(page, 1, 0);
            Controls.Add(shell);

            origin.Items.AddRange(new object[] { "Discover", "Plex Library" });
            origin.SelectedIndex = 0;
            category.Items.AddRange(Catalog.Categories);
            category.SelectedItem = Catalog.Categories.Contains(library.Values.MovieCategory) ? library.Values.MovieCategory : "All Movies";
            origin.SelectedIndexChanged += delegate { if (!updatingToolbar) QueueBrowse(false); };
            category.SelectedIndexChanged += delegate
            {
                if (updatingToolbar || category.SelectedItem == null) return;
                library.Values.MovieCategory = (string)category.SelectedItem;
                library.Save();
                QueueBrowse(false);
            };
            search.TextChanged += delegate { if (!updatingToolbar) QueueBrowse(true); };
            debounce.Tick += async delegate { debounce.Stop(); await LoadBrowse(); };
            Shown += delegate { Navigate(Screen.Movies); };
        }

        static GlassButton SidebarButton(NavigationIcon icon, string text, Action action)
        {
            var button = new GlassButton { Text = text, Icon = icon, AccessibleName = text, UseMnemonic = false,
                Size = new Size(190, 39), TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(10, 0, 10, 0),
                Font = Theme.CardTitle, IsNavigation = true };
            button.Click += delegate { action(); };
            return button;
        }

        void AddNavigation(FlowLayoutPanel rail, Screen destination, NavigationIcon icon, string text)
        {
            var button = SidebarButton(icon, text, () => Navigate(destination));
            navigation.Add(destination, button);
            rail.Controls.Add(button);
        }

        void QueueBrowse(bool wait)
        {
            if (screen != Screen.Movies && screen != Screen.Television && screen != Screen.Anime) return;
            work.Cancel();
            if (wait) debounce.Start();
            else { debounce.Stop(); _ = LoadBrowse(); }
        }

        void Navigate(Screen destination, string restoredSearch = "")
        {
            debounce.Stop();
            streams.Cancel();
            work.Cancel();
            screen = destination;
            status.Text = "";
            foreach (var pair in navigation)
                pair.Value.Selected = pair.Key == screen;

            updatingToolbar = true;
            try
            {
                ClearToolbar();
                search.Text = restoredSearch;
                if (screen == Screen.Movies || screen == Screen.Television || screen == Screen.Anime)
                {
                    heading.Text = navigation[screen].AccessibleName;
                    var searchLabel = Theme.Text("Search", Theme.Small);
                    searchLabel.Margin = new Padding(2, 6, 6, 0);
                    toolbar.Controls.Add(searchLabel);
                    toolbar.Controls.Add(search);
                    if (screen != Screen.Anime)
                    {
                        toolbar.Controls.Add(origin);
                        toolbar.Controls.Add(category);
                    }
                    _ = LoadBrowse();
                }
                else
                {
                    heading.Text = navigation[destination].AccessibleName;
                    if (screen == Screen.Downloads) ShowDownloads();
                    else
                    {
                        ClearBody();
                        var items = screen == Screen.Watchlist ? library.Values.Watchlist.ToArray() :
                            library.Values.History.GroupBy(item => item.Title.Key).Select(records => records.First().Title).ToArray();
                        if (items.Length == 0)
                            ShowEmpty(screen == Screen.Watchlist ? "Your watchlist is empty" : "Nothing to continue yet",
                                screen == Screen.Watchlist ? "Save movies and shows from their details page." : "Partially watched titles appear here.");
                        var token = NewWork();
                        if (items.Length > 0) AddCards(MakeGrid(), items, token);
                    }
                }
            }
            finally { updatingToolbar = false; }
        }

        CancellationToken NewWork()
        {
            work.Cancel();
            work.Dispose();
            work = new CancellationTokenSource();
            return work.Token;
        }

        void ClearToolbar()
        {
            foreach (Control child in toolbar.Controls.Cast<Control>().ToArray())
            {
                toolbar.Controls.Remove(child);
                if (child != search && child != origin && child != category) child.Dispose();
            }
        }

        void ClearBody()
        {
            more = null;
            foreach (Control child in body.Controls.Cast<Control>().ToArray())
            {
                body.Controls.Remove(child);
                child.Dispose();
            }
        }

        async Task LoadBrowse()
        {
            if (screen != Screen.Movies && screen != Screen.Television && screen != Screen.Anime) return;
            var token = NewWork();
            string type = screen == Screen.Movies ? "movie" : "series";
            bool animeCatalog = screen == Screen.Anime;
            bool plexCatalog = !animeCatalog && origin.SelectedIndex == 1;
            string query = search.Text.Trim();
            category.Visible = type == "movie" && !plexCatalog && library.Values.ShowCategories && query.Length == 0;
            string categoryName = category.Visible ? library.Values.MovieCategory : "All Movies";
            ClearBody();
            var content = MakeGrid();
            status.Text = "Loading titles…";
            try
            {
                Title[] items;
                bool hasMore;
                animePage = 1;
                if (animeCatalog) (items, hasMore) = await anime.Browse(query, 1, token);
                else
                {
                    items = plexCatalog ? await plex.Browse(type, query, 0, token)
                        : await catalog.Browse(type, query, categoryName, token);
                    hasMore = plexCatalog && items.Length == 100;
                }
                if (token.IsCancellationRequested) return;
                offset = items.Length;
                AddCards(content, items, token);
                status.Text = "";
                if (items.Length == 0) ShowEmpty("No matching titles", "Try a different search or category.");
                if (hasMore)
                {
                    more = Theme.Button("Load More", () => _ = LoadMore(content, type, query, token));
                    content.Controls.Add(more);
                }
            }
            catch (Exception ex) { if (!token.IsCancellationRequested) status.Text = BrowsingError(ex); }
        }

        async Task LoadMore(FlowLayoutPanel content, string type, string query, CancellationToken token)
        {
            var button = more;
            if (button == null) return;
            button.Enabled = false;
            try
            {
                bool animeCatalog = screen == Screen.Anime;
                Title[] items;
                bool hasMore;
                if (animeCatalog) (items, hasMore) = await anime.Browse(query, animePage + 1, token);
                else
                {
                    items = await plex.Browse(type, query, offset, token);
                    hasMore = items.Length == 100;
                }
                if (token.IsCancellationRequested) return;
                content.Controls.Remove(button);
                offset += items.Length;
                if (animeCatalog) animePage++;
                AddCards(content, items, token);
                if (hasMore) content.Controls.Add(button);
                else { more = null; button.Dispose(); }
            }
            catch (Exception ex) { if (!token.IsCancellationRequested) status.Text = BrowsingError(ex); }
            finally { if (!button.IsDisposed) button.Enabled = true; }
        }

        static string BrowsingError(Exception error)
        {
            return error is IOException ? error.Message : "Couldn’t load titles. Check your connection and retry.";
        }

        FlowLayoutPanel MakeGrid()
        {
            var grid = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = true, AutoScroll = true,
                Padding = new Padding(1, 6, 8, 6) };
            body.Controls.Add(grid);
            return grid;
        }

        void AddCards(FlowLayoutPanel content, IEnumerable<Title> items, CancellationToken token)
        {
            content.SuspendLayout();
            try
            {
                foreach (var item in items)
                {
                    var card = new PosterButton(item, () => _ = OpenDetails(item));
                    content.Controls.Add(card);
                    _ = SetPoster(card, card.SetArt, item, token);
                }
            }
            finally { content.ResumeLayout(); }
        }

        async Task SetPoster(Control owner, Action<Image> display, Title item, CancellationToken token)
        {
            if (String.IsNullOrEmpty(item.Poster)) return;
            Image art = null;
            try
            {
                await imageSlots.WaitAsync(token);
                try
                {
                    var bytes = item.PlexServer == null ? await CatalogPoster(item.Poster, token) : await plex.Poster(item, token);
                    if (bytes == null || bytes.Length > 8 * 1024 * 1024) return;
                    using (var input = new MemoryStream(bytes))
                    using (var decoded = Image.FromStream(input)) art = new Bitmap(decoded);
                }
                finally { imageSlots.Release(); }
                if (owner.IsDisposed || token.IsCancellationRequested) return;
                var poster = art;
                display(poster);
                owner.Disposed += delegate { poster.Dispose(); };
                art = null;
            }
            catch (Exception ex) when (ex is ArgumentException || ex is System.Net.Http.HttpRequestException || ex is OperationCanceledException || ex is IOException) { }
            finally { art?.Dispose(); }
        }

        async Task<byte[]> CatalogPoster(string address, CancellationToken token)
        {
            var bytes = await network.Image(address, token);
            var url = Network.WebUri(address);
            const string smallPoster = "/poster/small/";
            if (url?.Host == "images.metahub.space" && url.AbsolutePath.StartsWith(smallPoster, StringComparison.Ordinal) &&
                bytes?.Length >= 12 && bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P')
            {
                // Cinemeta can return WebP for small posters. GDI+ can read the larger JPEG variant.
                var large = new UriBuilder(url) { Path = "/poster/large/" + url.AbsolutePath.Substring(smallPoster.Length) };
                return await network.Image(large.Uri.AbsoluteUri, token);
            }
            return bytes;
        }

        async Task OpenDetails(Title item)
        {
            if (screen != Screen.Details)
            {
                fromDetails = screen;
                previousSearch = search.Text;
            }
            screen = Screen.Details;
            debounce.Stop();
            streams.Cancel();
            var token = NewWork();
            detail = item;
            episode = null;
            playedInDetails.Clear();
            ClearBody();
            ClearToolbar();
            toolbar.Controls.Add(Theme.Button("Back", () => Navigate(fromDetails, previousSearch)));
            heading.Text = item.Name;
            status.Text = "Loading details…";
            try
            {
                Title resolved;
                try { resolved = item.Anime ? await anime.Details(item, token) : item.PlexServer == null ? await catalog.Details(item, token) : await plex.Details(item, token); }
                catch (Exception) when (!token.IsCancellationRequested && item.Type == "movie") { resolved = item; }
                if (token.IsCancellationRequested) return;
                detail = resolved;
                status.Text = "";
                BuildDetails();
                await LoadStreams();
            }
            catch (Exception ex) { if (!token.IsCancellationRequested) status.Text = BrowsingError(ex); }
        }

        void BuildDetails()
        {
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1 };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 280));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            var info = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false,
                AutoScroll = true, Padding = new Padding(0, 6, 12, 10) };
            var poster = new PictureBox { Width = 146, Height = 206, SizeMode = PictureBoxSizeMode.Zoom,
                Margin = new Padding(3, 0, 3, 10) };
            if (!String.IsNullOrEmpty(detail.Poster))
            {
                info.Controls.Add(poster);
                _ = SetPoster(poster, art => poster.Image = art, detail, work.Token);
            }
            else poster.Dispose();
            var summary = Theme.Text(detail.Summary);
            summary.MaximumSize = new Size(246, 0);
            summary.ForeColor = Theme.Muted;
            var saved = Theme.Button("", delegate { });
            Action setSavedName = () => saved.Text = library.Values.Watchlist.Any(item => item.Key == detail.Key)
                ? "Remove from Watchlist" : "Add to Watchlist";
            setSavedName();
            saved.Click += delegate
            {
                if (library.Values.Watchlist.RemoveAll(item => item.Key == detail.Key) == 0)
                    library.Values.Watchlist.Insert(0, detail);
                library.Save();
                setSavedName();
            };
            info.Controls.Add(saved);
            if (detail.Type == "series")
            {
                info.Controls.Add(Theme.Text("Episode", Theme.CardTitle));
                episodes = Theme.Combo("Episode", 245);
                episodes.Items.AddRange(detail.Episodes ?? Array.Empty<Episode>());
                if (episodes.Items.Count > 0)
                {
                    var last = library.Values.History.FirstOrDefault(item => item.Title.Key == detail.Key)?.Episode;
                    episode = detail.Episodes.FirstOrDefault(item => item.Id == last?.Id) ?? detail.Episodes[0];
                    episodes.SelectedItem = episode;
                }
                episodes.SelectedIndexChanged += async delegate
                {
                    episode = episodes.SelectedItem as Episode;
                    await LoadStreams();
                };
                info.Controls.Add(episodes);
            }
            if (!String.IsNullOrWhiteSpace(detail.Year)) info.Controls.Add(Theme.Text(detail.Year));
            if (!String.IsNullOrWhiteSpace(detail.Summary)) info.Controls.Add(summary);
            var list = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4,
                Padding = new Padding(10, 6, 0, 0) };
            list.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            list.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            list.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            list.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var caption = Theme.Text("Available Streams", Theme.CardTitle);
            streamStatus = Theme.Text("");
            streamStatus.ForeColor = Theme.Muted;
            list.Controls.Add(caption, 0, 0);
            list.Controls.Add(streamStatus, 0, 1);
            available = Theme.List("Available streams");
            available.DoubleClick += delegate { PlayFromList(); };
            available.KeyDown += delegate(object sender, KeyEventArgs args)
            {
                if (args.KeyCode == Keys.Enter) { args.Handled = args.SuppressKeyPress = true; PlayFromList(); }
            };
            available.SelectedIndexChanged += delegate { SetStreamButtons(); };
            list.Controls.Add(available, 0, 2);
            var buttons = Theme.Tools();
            streamPlay = Theme.Button("Play", PlayFromList);
            ((GlassButton)streamPlay).Selected = true;
            streamDownload = Theme.Button("Download", () => _ = DownloadFromList());
            buttons.Controls.AddRange(new Control[] { streamPlay, streamDownload, Theme.Button("Refresh", () => _ = LoadStreams()) });
            if (detail.Anime)
            {
                var browserButton = Theme.Button("Watch in Browser", () => ShowAnimeLinks(buttons));
                browserButton.Enabled = AnimeCatalog.Enabled(library.Values).Any();
                buttons.Controls.Add(browserButton);
            }
            list.Controls.Add(buttons, 0, 3);
            layout.Controls.Add(info, 0, 0);
            layout.Controls.Add(list, 1, 0);
            body.Controls.Add(layout);
        }

        void ShowAnimeLinks(Control anchor)
        {
            var menu = new ContextMenuStrip();
            var title = detail;
            foreach (var site in AnimeCatalog.Enabled(library.Values))
            {
                var url = site.Link(title);
                menu.Items.Add(site.name + (site.query == null ? " · Website" : ""), null, (_, __) =>
                {
                    try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true }); }
                    catch (Exception) { streamStatus.Text = "Couldn’t open your browser."; }
                });
            }
            menu.Closed += (_, __) => menu.Dispose();
            menu.Show(anchor, new Point(0, anchor.Height));
        }

        async Task LoadStreams()
        {
            streams.Cancel();
            streams.Dispose();
            streams = new CancellationTokenSource();
            var token = streams.Token;
            var item = detail;
            var chosenEpisode = episode;
            available.Items.Clear();
            SetStreamButtons();
            if (item.Type == "series" && chosenEpisode == null) { streamStatus.Text = "No episodes are available."; return; }
            streamStatus.Text = "Checking sources…";
            var results = new Dictionary<Uri, PlaybackSource>();
            var requests = (item.Anime ? anime.Streams(item, chosenEpisode, library.Values, token) :
                sources.Requests(item, chosenEpisode, library.Values, token)).ToList();
            if (!item.Anime) requests.Add(StreamSources.Optional(() => plex.Streams(item, chosenEpisode, token), token));
            try
            {
                while (requests.Count != 0)
                {
                    var done = await Task.WhenAny(requests);
                    requests.Remove(done);
                    var batch = await done;
                    if (token.IsCancellationRequested) return;
                    foreach (var stream in batch)
                        if (!results.ContainsKey(stream.Url) && AudioPreferences.Accepts(stream, library.Values)) results.Add(stream.Url, stream);
                    if (batch.Length != 0)
                    {
                        var selected = available.SelectedItem;
                        available.BeginUpdate();
                        available.Items.Clear();
                        available.Items.AddRange(VideoQuality.Ordered(results.Values).ToArray());
                        available.SelectedItem = selected;
                        if (available.SelectedIndex < 0 && available.Items.Count != 0) available.SelectedIndex = 0;
                        available.EndUpdate();
                    }
                }
                if (token.IsCancellationRequested) return;
                streamStatus.Text = available.Items.Count != 0 ? "" : item.Anime
                    ? "No in-app streams match your settings. Try Watch in Browser."
                    : "No available streams match your settings.";
                var key = chosenEpisode?.Id ?? item.Key;
                if (library.Values.AutoPlayHighestQuality && !playing && !playedInDetails.Contains(key) && available.Items.Count != 0)
                    PlaySources(item, chosenEpisode, available.Items.Cast<PlaybackSource>().ToArray(), automatic: true);
            }
            catch (Exception) { if (!token.IsCancellationRequested) streamStatus.Text = "Couldn’t finish checking sources."; }
        }

        void SetStreamButtons()
        {
            if (streamPlay == null || streamPlay.IsDisposed) return;
            var source = available.SelectedItem as PlaybackSource;
            streamPlay.Enabled = source != null;
            streamDownload.Enabled = source != null && source.Downloadable && !downloading;
        }

        void PlayFromList()
        {
            if (available.SelectedItem is PlaybackSource source) Play(detail, episode, source);
        }

        void Play(Title title, Episode chapter, PlaybackSource source)
        {
            PlaySources(title, chapter, new[] { source }, automatic: false);
        }

        void PlaySources(Title title, Episode chapter, PlaybackSource[] sources, bool automatic)
        {
            if (playing || sources.Length == 0) return;
            playing = true;
            playedInDetails.Add(chapter?.Id ?? title.Key);
            try
            {
                foreach (var source in sources)
                {
                    using (var player = new PlayerWindow(source, title.Name + (chapter == null ? "" : " · " + chapter),
                        library.Values.Language, library.Position(title, chapter), (seconds, completed) => library.Record(title, chapter, seconds, completed)))
                    {
                        player.ShowDialog(this);
                        // Closing the player or reaching the end finishes the session.
                        if (!player.Failed) return;
                    }
                    if (IsDisposed || lifetime.IsCancellationRequested) return;
                }
                status.Text = automatic ? "No eligible streams could be played. Choose a different source."
                    : sources[0].Url.IsFile ? "This downloaded video could not be played."
                    : "This stream could not be played. Try another source.";
            }
            catch (Exception ex)
            {
                status.Text = ex is InvalidOperationException ? ex.Message : "The video player couldn’t start.";
            }
            finally { playing = false; }
        }

        async Task DownloadFromList()
        {
            var source = available.SelectedItem as PlaybackSource;
            if (source == null || downloading || !source.Downloadable) return;
            downloading = true;
            SetStreamButtons();
            status.Text = "Downloading " + detail.Name + "…";
            try
            {
                await library.Download(detail, episode, source, network, lifetime.Token);
                if (IsDisposed) return;
                status.Text = "Download saved.";
                if (screen == Screen.Downloads) ShowDownloads();
            }
            catch (Exception) { if (!IsDisposed) status.Text = "The video could not be downloaded."; }
            finally { downloading = false; if (!IsDisposed && screen == Screen.Details) SetStreamButtons(); }
        }

        void ShowEmpty(string title, string description)
        {
            ClearBody();
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 4 };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            var heading = Theme.Text(title, Theme.Heading);
            var note = Theme.Text(description);
            note.ForeColor = Theme.Muted;
            heading.Anchor = note.Anchor = AnchorStyles.None;
            layout.Controls.Add(heading, 0, 1);
            layout.Controls.Add(note, 0, 2);
            body.Controls.Add(layout);
        }

        void ShowDownloads()
        {
            ClearBody();
            ClearToolbar();
            var items = library.Values.Downloads.Where(item => File.Exists(library.VideoPath(item))).ToArray();
            if (items.Length == 0)
            {
                ShowEmpty("No downloads yet", "Download a video to watch it offline.");
                return;
            }

            var list = Theme.List("Downloaded videos");
            list.Items.AddRange(items);
            Action open = () =>
            {
                var item = list.SelectedItem as SavedVideo;
                if (item == null) return;
                var source = library.DownloadedSource(item);
                if (source == null) { ShowDownloads(); return; }
                Play(item.Title, item.Episode, source);
            };
            list.DoubleClick += delegate { open(); };
            list.KeyDown += (_, args) =>
            {
                if (args.KeyCode == Keys.Enter) { args.Handled = args.SuppressKeyPress = true; open(); }
            };
            list.SelectedIndex = 0;
            toolbar.Controls.Add(Theme.Button("Play Download", open));
            toolbar.Controls.Add(Theme.Button("Delete Download", () =>
            {
                var item = list.SelectedItem as SavedVideo;
                if (item == null || MessageBox.Show(this, "Delete this download?", "iStream", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                try
                {
                    File.Delete(library.VideoPath(item));
                    library.Values.Downloads.Remove(item);
                    library.Save();
                    ShowDownloads();
                }
                catch (IOException) { status.Text = "The download could not be deleted."; }
            }));
            body.Controls.Add(list);
        }

        void OpenSettings()
        {
            if (playing) return;
            debounce.Stop();
            streams.Cancel();
            using (var settings = new SettingsWindow(library, plex, sources)) settings.ShowDialog(this);
            Navigate(screen == Screen.Details ? fromDetails : screen);
        }

        protected override void OnFormClosing(FormClosingEventArgs args)
        {
            debounce.Stop();
            work.Cancel();
            streams.Cancel();
            lifetime.Cancel();
            base.OnFormClosing(args);
        }
    }
}
