iStream 0.2.11 development preview

A native Streamer replacement built with iPlex components.
Targets macOS 14+, Windows with .NET Framework 4.8+, iOS/iPadOS 17+, and tvOS 17+.

What's included:
- 7Movies: Titan and Atlas streaming lanes.
- Rive: Citadel, PrimeVids, Riven, and Rift streaming lanes.
- NOVA, Cineruv, Moonflix and Vumeto native movie/episode adapters.
- Cinejoy via Cineruv plays natively on macOS, iOS and tvOS. It has its own
  toggle in Sources and uses the Cinejoy feed returned by Cineruv.
- Flicx plays movies and individual TV episodes through its dedicated HLS
  server. The source uses IMDb identifiers to match titles.
- Cno Beta and Q62 play directly in the app. Q62 matches TMDB identifiers
  and supplies audio-language tags when available.
- Watch in browser links for nine starred FMHY sites on macOS and iOS.
- Anime has its own AniList catalog, episode picker, and source settings.
  KotoPlay, AnimeX, AniLight and AniMoTVSlash play directly when compatible videos are available.
  KotoPlay, AnimeX and AniLight offer original-language and English dub streams where available.
  Watch in Browser on
  macOS, iPhone, iPad, and Windows lists 70 sites in FMHY order. Apple TV
  shows playable in-app streams.
- Configured Stremio manifest installation for direct HTTP(S) add-ons.
- Plex PIN account linking, server discovery, and separate Movies and TV
  library selection. Original files play through VLC; no transcode fallback.
- Discover/Plex Library catalog switch, movie/TV search, episode selection,
  paginated Plex browsing, watchlist, continue watching, seek and resume.
- The iPlex Liquid Glass surface, hover and page-transition components;
  matching desktop sidebar/panels, fixed-width poster grid, static detail
  artwork, and animated gradient backgrounds. On older OS versions,
  material surfaces replace OS 26+ native Liquid Glass.
- Ocean, Sunset, Evergreen and Midnight palettes, named custom palettes,
  custom colors, glass tint/transparency, gradient dimming, motion/speed,
  and accessibility preferences. Animation pauses when inactive.
- Audio-language filter and optional inclusion of unknown audio language.
  The player includes audio-track and embedded-subtitle selectors.
- The Mac full-screen player shares the regular transport controls and fills
  the screen by default. Fit Video restores the full picture.
- Clicking a sidebar row or blank sidebar space closes the current
  title details. Clicking the active row keeps you in that section.
- Download compatible direct video files from the stream list. Downloads
  stores the files on this device and supports offline playback, cancellation,
  and deletion. Mac, iPhone, and iPad can also save a copy to another location.
- Settings includes Check for Updates. Mac downloads the GitHub release,
  verifies its SHA-256 digest and app signature, and restarts to install
  with a rollback if the new app cannot open. iOS and tvOS show the release
  for manual signing and installation.
- Apple TV includes three app icons under Settings → App Icon.
- Classics and the Internet Archive provider have been removed.

Getting started:
Use Movies, TV Shows, or Anime, open a title, select an episode if applicable,
then choose a stream. Website adapters are enabled by default. Sources
appear progressively, with no more than three website adapters queued
at once. Sources can be enabled/disabled independently.

Plex:
Open Sources -> Plex -> Link Plex Account. Enter the displayed code at
https://plex.tv/link on your phone/computer. Once connected, choose a
server and assign a movie library and a TV library. Each picker only
lists libraries of its correct type. Use the Plex Library catalog switch
to browse them. Discover titles also look for exact TMDB/IMDb matches in
the selected Plex libraries. PMS HTTPS connections are required.
Plex tokens use a separate iStream Keychain service; iPlex credentials
are not imported. Direct playback excludes split-file versions.
Plex linking and playback logic were tested with API fixtures; a real
account/server was not available for live validation in this session.

Language:
Choose Audio language on a title or in Sources -> Stream language.
When a language is selected, only sources tagged with that audio language
appear, unless Include unknown audio language is enabled. Multi-audio
streams can match more than one language. Subtitle-language metadata is
not used as audio evidence. Tags are supplied by the provider and may be
incomplete; actual track selection is available inside the player.

Playback:
Available Streams shows the highest reported quality first. Streams with
unreported quality appear at the bottom. Settings → Playback has an opt-in
setting to play the highest quality result automatically after checking
sources. If a source fails, autoplay tries the next ranked source. The
audio-language filter applies before quality sorting.
The player selects the preferred audio track if the video offers it.
Subtitles start off when audio matches that language. With All Languages
selected, English is the subtitle preference. Other audio languages use
an available subtitle track in the preferred language. Manual choices
take precedence for the current playback.

Windows:
Extract the entire Windows ZIP and open iStream.exe. Keep Runtime beside
the executable. It includes x86, x64, and ARM64 VideoLAN libraries. Native
ARM64 requires .NET Framework 4.8.1. Settings links to GitHub Releases
for manual updates.

Build:
1. Install Xcode and XcodeGen (brew install xcodegen).
2. Run ./build.sh all, or ./build.sh macOS / iOS / tvOS.
   VideoLAN dependencies are pinned and SHA-256 verified on download.
3. Output is in dist/. macOS is a universal, locally ad-hoc signed app.
   iOS/tvOS IPAs are unsigned: sign with your Apple identity before device
   installation, or configure signing in iStream.xcodeproj and run.
   There is no Developer ID notarization or App Store distribution setup.

To build Windows, run python3 Windows/build.py --compiler <csc.exe or
csc.dll> --references <.NET Framework 4.8 reference assemblies directory>.
For csc.dll, the script calls dotnet (or DOTNET_HOST_PATH). The script
downloads and verifies the pinned VideoLAN package if needed. Output goes
to dist/. On Windows, run iStream.exe --smoke-test [path to a local video]
to check app initialization, settings, quality ordering, and VLC.

Tests (from this directory):
for test in ProviderSmoke WebsiteSmoke PreferencesSmoke PlexSmoke AggregationSmoke DownloadAndUpdateSmoke; do
  xcrun swiftc -parse-as-library Core/*.swift Tests/$test.swift -o /tmp/istream-$test
  /tmp/istream-$test
done
Use --live with ProviderSmoke or WebsiteSmoke for network validation.

Limitations:
Website availability varies independently of iStream. Live smoke checks
verify source resolution and accessible HLS playlists for sample movies
and episodes; they do not guarantee every title or variant will play.
The source audit in
Resources/SourceSupport.json separates implemented sources from sites
reviewed but not integrated. Websites requiring browser verification or
unsupported signed/encrypted playback flows are not counted as adapters.
Downloads support direct HTTPS video files. HLS and DASH playlists are
streamed. Apple TV stores downloads in the system cache and can reclaim
that storage. Downloads run while the app is active.
No torrent engine, DRM, external subtitle loading, cross-device sync,
Plex transcode fallback, or automatic next episode.
Physical iPhone/Apple TV playback has not been verified in this session.

Storage:
Watchlist, history, appearance, source, language and library preferences
are local to this app. Configured add-on URLs can contain credentials in
their path and must be treated as private. Website grants, signed media
links and Plex playback tokens are not persisted in history or watchlist.
Movie/TV metadata uses Cinemeta; enabled providers receive title IDs for
stream lookup. Plex credentials are sent only to Plex and its discovered
server connections. No iPlex settings/library data are modified.

See Resources/iPlex-PROVENANCE.txt and Resources/VideoLAN-*.txt.

iStream Legacy:
The separate iStream-iOS-Legacy target uses SwiftUI controls available on
iOS/iPadOS 14 and shares the catalog, streaming, Plex, and download code.
It has its own bundle identifier and can install beside the modern app.
Run ./build-legacy.sh to create the unsigned sideloading IPA in dist/.
Sign the IPA before installing it. The toolchain may warn that its supported
deployment targets begin at iOS 15. The legacy build retains iOS 14 API
availability checks and verifies that the package declares iOS 14.0.
