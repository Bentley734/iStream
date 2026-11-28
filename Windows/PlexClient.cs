using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using static IStream.Windows.Network;

namespace IStream.Windows
{
    internal sealed class PlexChoice
    {
        internal readonly string Key, Name, Type;
        internal PlexChoice(string key, string name, string type = null) { Key = key; Name = name; Type = type; }
        public override string ToString() { return Name; }
    }

    internal sealed class PlexClient
    {
        sealed class Server
        {
            internal PlexChoice Choice;
            internal string Token;
            internal Uri[] Roots;
            internal Uri LastRoot;
        }

        readonly Network network;
        readonly LocalLibrary library;
        Dictionary<string, Server> servers = new Dictionary<string, Server>();

        internal PlexClient(Network network, LocalLibrary library) { this.network = network; this.library = library; }

        Dictionary<string, string> Headers(string token = null)
        {
            var headers = new Dictionary<string, string> {
                { "X-Plex-Client-Identifier", library.Values.PlexClient.ToString("N") },
                { "X-Plex-Product", "iStream" }, { "X-Plex-Version", BuildInfo.Version },
                { "X-Plex-Platform", "Windows" }, { "X-Plex-Device-Name", "iStream for Windows" }
            };
            if (!String.IsNullOrEmpty(token)) headers["X-Plex-Token"] = token;
            return headers;
        }

        internal async Task Link(Action<string> displayCode, CancellationToken ct)
        {
            var pin = await network.Document("https://plex.tv/api/v2/pins?strong=false", ct, Headers(), post: true);
            int pinId = Number(pin, "id");
            string code = Text(pin, "code");
            if (pinId <= 0 || code.Length == 0) throw new IOException("Plex did not return a link code.");
            displayCode(code);
            var deadline = DateTime.UtcNow.AddSeconds(Math.Max(5, Number(pin, "expiresIn")));
            while (DateTime.UtcNow < deadline)
            {
                await Task.Delay(TimeSpan.FromSeconds(3), ct);
                var result = await network.Document("https://plex.tv/api/v2/pins/" + pinId, ct, Headers());
                string token = Text(result, "authToken");
                if (Number(result, "id") != pinId || token.Length == 0) continue;
                ct.ThrowIfCancellationRequested();
                library.PlexToken = token;
                servers.Clear();
                return;
            }
            throw new IOException("The Plex link code expired.");
        }

        internal void Disconnect()
        {
            library.PlexToken = null;
            library.Values.PlexServer = library.Values.MovieLibrary = library.Values.TelevisionLibrary = null;
            library.Save();
            servers.Clear();
        }

        internal async Task<PlexChoice[]> RefreshServers(CancellationToken ct)
        {
            string token = library.PlexToken;
            if (String.IsNullOrEmpty(token)) return Array.Empty<PlexChoice>();
            var response = await network.Json(new Uri("https://clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1"),
                                                ct, Headers(token));
            var found = new Dictionary<string, Server>();
            foreach (var row in Rows(response))
            {
                string key = Text(row, "clientIdentifier"), access = Text(row, "accessToken");
                if (key.Length == 0 || access.Length == 0 || !Text(row, "provides").Split(',').Contains("server")) continue;
                var roots = Rows(row, "connections").OrderByDescending(item => Text(item, "local").Equals("true", StringComparison.OrdinalIgnoreCase))
                    .Select(item => WebUri(Text(item, "uri"))).Where(uri => uri != null && uri.Scheme == "https").Distinct().ToArray();
                if (roots.Length != 0) found[key] = new Server { Choice = new PlexChoice(key, Text(row, "name")), Token = access, Roots = roots };
            }
            ct.ThrowIfCancellationRequested();
            servers = found;
            return found.Values.Select(server => server.Choice).OrderBy(choice => choice.Name).ToArray();
        }

        async Task<Server> GetServer(string key, CancellationToken ct)
        {
            if (String.IsNullOrEmpty(key)) throw new IOException("Choose a Plex server in Settings.");
            Server server;
            if (!servers.TryGetValue(key, out server))
            {
                await RefreshServers(ct);
                if (!servers.TryGetValue(key, out server)) throw new IOException("The selected Plex server is unavailable.");
            }
            return server;
        }

        async Task<IDictionary<string, object>> Container(Server server, string path, CancellationToken ct)
        {
            var roots = server.LastRoot == null ? server.Roots : new[] { server.LastRoot }.Concat(server.Roots).Distinct();
            foreach (var root in roots)
            {
                try
                {
                    var address = new Uri(root, path);
                    if (address.Scheme != "https" || address.Authority != root.Authority) continue;
                    var doc = await network.Document(address.AbsoluteUri, ct, Headers(server.Token));
                    server.LastRoot = root;
                    return Object(doc, "MediaContainer");
                }
                catch (Exception ex) when (!ct.IsCancellationRequested &&
                    (ex is OperationCanceledException || ex is System.Net.Http.HttpRequestException || ex is IOException)) { }
            }
            ct.ThrowIfCancellationRequested();
            throw new IOException("The Plex server could not be reached over HTTPS.");
        }

        internal async Task<PlexChoice[]> Sections(string serverId, CancellationToken ct)
        {
            var server = await GetServer(serverId, ct);
            var response = await Container(server, "/library/sections", ct);
            return Rows(response, "Directory").Select(row => new PlexChoice(Text(row, "key"), Text(row, "title"), Text(row, "type")))
                .Where(item => item.Key.Length != 0 && (item.Type == "movie" || item.Type == "show")).ToArray();
        }

        internal async Task<Title[]> Browse(string type, string query, int offset, CancellationToken ct)
        {
            string libraryId = type == "series" ? library.Values.TelevisionLibrary : library.Values.MovieLibrary;
            if (String.IsNullOrEmpty(libraryId)) throw new IOException("Choose the Plex " + (type == "series" ? "TV" : "movie") + " library in Settings.");
            var server = await GetServer(library.Values.PlexServer, ct);
            var response = await Container(server, "/library/sections/" + Escape(libraryId) +
                "/all?includeGuids=1&sort=titleSort%3Aasc&X-Plex-Container-Start=" + offset + "&X-Plex-Container-Size=100" +
                (String.IsNullOrWhiteSpace(query) ? "" : "&title=" + Escape(query.Trim())), ct);
            return Rows(response, "Metadata").Select(row => ReadTitle(row, server.Choice.Key)).Where(item => item != null && item.Type == type).ToArray();
        }

        internal async Task<Title> Details(Title title, CancellationToken ct)
        {
            var server = await GetServer(title.PlexServer, ct);
            string path = "/library/metadata/" + Escape(title.Id);
            var response = await Container(server, path + "?includeGuids=1", ct);
            var row = Rows(response, "Metadata").FirstOrDefault();
            var result = row == null ? null : ReadTitle(row, server.Choice.Key);
            if (result == null) throw new IOException("The Plex title is unavailable.");
            if (result.Type == "series")
            {
                var episodes = await Container(server, path + "/allLeaves", ct);
                result.Episodes = Rows(episodes, "Metadata").Select(item => new Episode {
                    Id = Text(item, "ratingKey"), Name = Text(item, "title"), Season = Number(item, "parentIndex"),
                    Number = Number(item, "index")
                }).Where(episode => episode.Id.Length > 0).OrderBy(episode => episode.Season == 0 ? Int32.MaxValue : episode.Season)
                    .ThenBy(episode => episode.Number).ToArray();
            }
            return result;
        }

        internal async Task<PlaybackSource[]> Streams(Title title, Episode episode, CancellationToken ct)
        {
            if (title.Type == "series" && episode == null) return Array.Empty<PlaybackSource>();
            if (title.PlexServer == null)
            {
                if (String.IsNullOrEmpty(library.Values.PlexServer) ||
                    String.IsNullOrEmpty(title.Type == "series" ? library.Values.TelevisionLibrary : library.Values.MovieLibrary))
                    return Array.Empty<PlaybackSource>();
                var candidates = await Browse(title.Type, title.Name, 0, ct);
                var match = candidates.FirstOrDefault(item => (title.Imdb ?? "").Length != 0 && item.Imdb == title.Imdb ||
                    (title.Tmdb ?? "").Length != 0 && item.Tmdb == title.Tmdb);
                if (match == null) return Array.Empty<PlaybackSource>();
                if (episode != null)
                {
                    int season = episode.Season, number = episode.Number;
                    var detail = await Details(match, ct);
                    episode = detail.Episodes.FirstOrDefault(item => item.Season == season && item.Number == number);
                    if (episode == null) return Array.Empty<PlaybackSource>();
                }
                title = match;
            }
            var server = await GetServer(title.PlexServer, ct);
            var response = await Container(server, "/library/metadata/" + Escape(episode == null ? title.Id : episode.Id), ct);
            var result = new List<PlaybackSource>();
            foreach (var media in Rows(response, "Metadata").SelectMany(item => Rows(item, "Media")))
            {
                var parts = Rows(media, "Part").ToArray();
                if (parts.Length != 1) continue;
                string path = Text(parts[0], "key");
                if (!path.StartsWith("/library/parts/", StringComparison.Ordinal) || path.Contains("?") || path.Contains("#")) continue;
                string resolution = Text(media, "videoResolution");
                if (Int32.TryParse(resolution, out _)) resolution += "p";
                result.Add(new PlaybackSource {
                    Name = "Plex", Detail = resolution.Length == 0 ? "Original" : resolution,
                    Url = new Uri(server.LastRoot, path + "?X-Plex-Token=" + Escape(server.Token)),
                    FileExtension = "." + Text(media, "container"),
                    Languages = Rows(parts[0], "Stream").Where(track => Number(track, "streamType") == 2)
                        .SelectMany(track => AudioPreferences.Codes(Text(track, "languageCode") + " " + Text(track, "language")))
                        .Distinct().ToArray()
                });
            }
            return result.ToArray();
        }

        internal async Task<byte[]> Poster(Title title, CancellationToken ct)
        {
            if (String.IsNullOrEmpty(title.Poster) || !title.Poster.StartsWith("/library/metadata/", StringComparison.Ordinal) ||
                title.Poster.Contains("?") || title.Poster.Contains("#")) return null;
            var server = await GetServer(title.PlexServer, ct);
            if (server.LastRoot == null) return null;
            return await network.Image(new Uri(server.LastRoot, title.Poster).AbsoluteUri, ct, Headers(server.Token));
        }

        static Title ReadTitle(IDictionary<string, object> row, string server)
        {
            string id = Text(row, "ratingKey"), kind = Text(row, "type");
            if (String.IsNullOrEmpty(id) || (kind != "movie" && kind != "show")) return null;
            var guids = Rows(row, "Guid").Select(item => Text(item, "id")).ToArray();
            return new Title { Id = id, Type = kind == "show" ? "series" : "movie", Name = Text(row, "title"),
                Year = Text(row, "year"), Summary = Text(row, "summary"), Poster = Text(row, "thumb"), PlexServer = server,
                Imdb = guids.FirstOrDefault(value => value.StartsWith("imdb://", StringComparison.Ordinal))?.Substring(7),
                Tmdb = guids.FirstOrDefault(value => value.StartsWith("tmdb://", StringComparison.Ordinal))?.Substring(7),
                Episodes = Array.Empty<Episode>() };
        }
    }
}
