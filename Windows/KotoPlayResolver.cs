using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace IStream.Windows
{
    internal sealed class KotoPlayResolver
    {
        const string Koto = "https://kotoplay.to/";
        const string MegaPlay = "https://megaplay.buzz/";
        readonly Network network;

        internal KotoPlayResolver(Network network) { this.network = network; }

        internal async Task<PlaybackSource[]> Streams(AnimeSite site, Title title, Episode episode, CancellationToken token)
        {
            int number = episode?.Number ?? 1;
            if (!Int32.TryParse(title.Id, out int id) || id <= 0 || number <= 0) return new PlaybackSource[0];
            string slug = null;
            foreach (var name in new[] { title.Name, title.AnimeSearchTitle }.Where(n => !String.IsNullOrWhiteSpace(n)).Distinct())
            {
                var suggestions = await network.Document(Koto + "data/suggest?q=" + Network.Escape(name), token);
                var match = Network.Rows(suggestions, "anime").FirstOrDefault(row => Network.Number(row, "ani_id") == id);
                if (match != null && !String.IsNullOrEmpty(slug = Network.Text(match, "slug"))) break;
            }
            if (String.IsNullOrEmpty(slug)) return new PlaybackSource[0];

            var catalog = await network.Document(Koto + "data/anime?slug=" + Network.Escape(slug), token);
            var anime = Network.Rows(catalog, "anime").FirstOrDefault(row =>
                Network.Number(row, "ani_id") == id && Network.Text(row, "slug") == slug);
            if (anime == null) return new PlaybackSource[0];
            var chapter = Network.Rows(anime, "chapters").FirstOrDefault(row => Network.Number(row, "chapter_number") == number);
            if (chapter == null || Network.Number(chapter, "id") <= 0) return new PlaybackSource[0];
            int chapterId = Network.Number(chapter, "id");
            var response = await network.Document(Koto + "data/servers?chapter=" + chapterId, token);
            if (Network.Number(response, "chapter_id") != chapterId) return new PlaybackSource[0];
            var servers = Network.Object(response, "servers");

            var requests = new List<Task<PlaybackSource[]>>();
            foreach (var mode in new[] { "sub", "dub" })
            {
                var embed = Network.Rows(servers, mode).Select(row => Network.WebUri(Network.Text(row, "link")))
                    .FirstOrDefault(url => IsEmbed(url, mode));
                if (embed == null) continue;
                var language = mode == "dub" ? "en" : title.AnimeOriginalLanguage;
                requests.Add(StreamSources.Optional(() => Resolve(site, embed, language, token), token));
            }
            return (await Task.WhenAll(requests)).SelectMany(result => result).ToArray();
        }

        async Task<PlaybackSource[]> Resolve(AnimeSite site, Uri embed, string language, CancellationToken token)
        {
            var playerId = PlayerId(await network.Page(embed.AbsoluteUri, token, new Uri(Koto)));
            if (playerId == null) return new PlaybackSource[0];
            var headers = new Dictionary<string, string> { ["X-Requested-With"] = "XMLHttpRequest", ["Referer"] = embed.AbsoluteUri };
            var response = await network.Document(MegaPlay + "stream/getSourcesNew?id=" + playerId, token, headers);
            var url = Network.WebUri(SourceAddress(response));
            if (url == null || url.Scheme != "https" || !url.AbsolutePath.EndsWith(".m3u8", StringComparison.OrdinalIgnoreCase))
                return new PlaybackSource[0];

            var playlist = await network.Page(url.AbsoluteUri, token, new Uri(MegaPlay), readPrefix: true);
            if (!playlist.StartsWith("#EXTM3U", StringComparison.Ordinal)) return new PlaybackSource[0];
            var height = Regex.Matches(playlist, @"^#EXT-X-STREAM-INF:[^\r\n]*\bRESOLUTION=\d+x(\d+)", RegexOptions.Multiline)
                .Cast<Match>().Select(match => Int32.TryParse(match.Groups[1].Value, out int value) ? value : 0).DefaultIfEmpty(0).Max();
            return new[] { new PlaybackSource
            {
                Name = site.name, Detail = (height > 0 ? height + "p" : "HLS") + " · MegaPlay",
                Url = url, Referer = MegaPlay, Languages = language == null ? new string[0] : new[] { language }
            } };
        }

        static bool IsEmbed(Uri url, string mode)
        {
            return url != null && url.Scheme == "https" && url.Host == "megaplay.buzz" &&
                url.IsDefaultPort && url.Query.Length == 0 && url.Fragment.Length == 0 &&
                url.AbsolutePath.EndsWith("/" + mode, StringComparison.Ordinal) &&
                (url.AbsolutePath.StartsWith("/stream/s-2/", StringComparison.Ordinal) ||
                 url.AbsolutePath.StartsWith("/stream/mal/", StringComparison.Ordinal));
        }

        internal static string PlayerId(string html)
        {
            var player = Regex.Match(html, @"<div\b[^>]*\bid=[""']megaplay-player[""'][^>]*>", RegexOptions.IgnoreCase);
            var id = Regex.Match(player.Value, @"\bdata-id=[""']([0-9]{1,12})[""']", RegexOptions.IgnoreCase);
            return id.Success ? id.Groups[1].Value : null;
        }

        internal static string SourceAddress(IDictionary<string, object> payload)
        {
            var address = Network.Text(payload, "file");
            if (address.Length != 0) return address;
            var source = Network.Rows(payload, "sources").FirstOrDefault();
            if (source != null && (address = Network.Text(source, "file")).Length != 0) return address;
            var encoded = Network.Text(payload, "enc");
            if (encoded.Length == 0 || encoded.Length > 8192) return null;
            try
            {
                var base64 = encoded.Replace('-', '+').Replace('_', '/');
                var cipher = Convert.FromBase64String(base64.PadRight((base64.Length + 3) / 4 * 4, '='));
                // MegaPlay's public web player wraps its JSON response in AES-CBC.
                using (var aes = Aes.Create())
                {
                    var key = new byte[32];
                    Encoding.UTF8.GetBytes("i?LMTAx0Q6,:}50U").CopyTo(key, 0);
                    aes.Key = key;
                    aes.IV = Encoding.UTF8.GetBytes("W0;27ToaUpl_P%'c");
                    using (var decryptor = aes.CreateDecryptor())
                    {
                        var plain = Encoding.UTF8.GetString(decryptor.TransformFinalBlock(cipher, 0, cipher.Length));
                        var data = new JavaScriptSerializer().DeserializeObject(plain) as IDictionary<string, object>;
                        return data == null ? null : Network.Text(data, "file");
                    }
                }
            }
            catch (CryptographicException) { return null; }
            catch (FormatException) { return null; }
            catch (ArgumentException) { return null; }
            catch (InvalidOperationException) { return null; }
        }
    }
}
