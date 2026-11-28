using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace IStream.Windows
{
    internal sealed class NativeVideoRuntime
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr LoadLibraryEx(string path, IntPtr reserved, uint flags);
        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, ExactSpelling = true)]
        static extern IntPtr GetProcAddress(IntPtr module, string name);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr GetModuleHandle(string name);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate IntPtr New(int count, IntPtr args);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate void Release(IntPtr item);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate IntPtr CreatePlayer(IntPtr instance);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate IntPtr CreateMedia(IntPtr instance, IntPtr url);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate void SetPointer(IntPtr player, IntPtr value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate int IntValue(IntPtr player);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate long LongValue(IntPtr player);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate int SetInt(IntPtr player, int value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate void SetLong(IntPtr player, long value);

        internal readonly New Create;
        internal readonly Release ReleaseInstance, ReleasePlayer, ReleaseMedia, Pause, Stop;
        internal readonly CreatePlayer Player;
        readonly CreateMedia openLocation, openPath;
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        delegate int SetVariable(IntPtr item, IntPtr name, int type, long value);
        readonly SetVariable setVariable;
        internal readonly bool IsWine;
        internal readonly SetPointer SetMedia, Window, AddOption, Crop;
        internal readonly IntValue Play, State, Seekable, HasVideoOutput, Subtitle, Audio;
        internal readonly SetInt SetSubtitle, SetAudio;
        readonly CreatePlayer subtitleDescriptions, audioDescriptions;
        readonly Release releaseDescriptions;

        [StructLayout(LayoutKind.Sequential)]
        struct TrackDescription
        {
            internal int Id;
            internal IntPtr Name, Next;
        }

        internal sealed class Track
        {
            internal readonly int Id;
            readonly string name;
            internal Track(int id, string name) { Id = id; this.name = name; }
            public override string ToString() { return name; }
        }
        internal readonly LongValue Time, Length;
        internal readonly SetLong Seek;
        static NativeVideoRuntime shared;

        internal static NativeVideoRuntime Load()
        {
            if (shared == null) shared = new NativeVideoRuntime();
            return shared;
        }

        NativeVideoRuntime()
        {
            string architecture = Environment.GetEnvironmentVariable("PROCESSOR_ARCHITECTURE");
            string arch = IntPtr.Size == 4 ? "x86" :
                String.Equals(architecture, "ARM64", StringComparison.OrdinalIgnoreCase) ? "arm64" : "x64";
            string root = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Runtime", arch);
            if (!File.Exists(Path.Combine(root, "libvlc.dll")))
                throw new InvalidOperationException("Extract the entire iStream ZIP, including the Runtime folder.");
            Environment.SetEnvironmentVariable("VLC_PLUGIN_PATH", Path.Combine(root, "plugins"));
            // Search the DLL's own directory and Windows system directories for native dependencies.
            var module = LoadLibraryEx(Path.Combine(root, "libvlc.dll"), IntPtr.Zero, 0x0100 | 0x0800);
            if (module == IntPtr.Zero) throw new InvalidOperationException("Couldn’t load the native video engine.");
            Create = Bind<New>(module, "libvlc_new");
            ReleaseInstance = Bind<Release>(module, "libvlc_release");
            Player = Bind<CreatePlayer>(module, "libvlc_media_player_new");
            ReleasePlayer = Bind<Release>(module, "libvlc_media_player_release");
            openLocation = Bind<CreateMedia>(module, "libvlc_media_new_location");
            openPath = Bind<CreateMedia>(module, "libvlc_media_new_path");
            var core = LoadLibraryEx(Path.Combine(root, "libvlccore.dll"), IntPtr.Zero, 0x0100 | 0x0800);
            if (core == IntPtr.Zero) throw new InvalidOperationException("Couldn’t load the native video engine.");
            setVariable = Bind<SetVariable>(core, "var_SetChecked");
            IsWine = GetProcAddress(GetModuleHandle("ntdll.dll"), "wine_get_version") != IntPtr.Zero;
            ReleaseMedia = Bind<Release>(module, "libvlc_media_release");
            SetMedia = Bind<SetPointer>(module, "libvlc_media_player_set_media");
            Window = Bind<SetPointer>(module, "libvlc_media_player_set_hwnd");
            Play = Bind<IntValue>(module, "libvlc_media_player_play");
            Pause = Bind<Release>(module, "libvlc_media_player_pause");
            Stop = Bind<Release>(module, "libvlc_media_player_stop");
            State = Bind<IntValue>(module, "libvlc_media_player_get_state");
            Seekable = Bind<IntValue>(module, "libvlc_media_player_is_seekable");
            HasVideoOutput = Bind<IntValue>(module, "libvlc_media_player_has_vout");
            Time = Bind<LongValue>(module, "libvlc_media_player_get_time");
            Length = Bind<LongValue>(module, "libvlc_media_player_get_length");
            Seek = Bind<SetLong>(module, "libvlc_media_player_set_time");
            Subtitle = Bind<IntValue>(module, "libvlc_video_get_spu");
            SetSubtitle = Bind<SetInt>(module, "libvlc_video_set_spu");
            Audio = Bind<IntValue>(module, "libvlc_audio_get_track");
            SetAudio = Bind<SetInt>(module, "libvlc_audio_set_track");
            AddOption = Bind<SetPointer>(module, "libvlc_media_add_option");
            Crop = Bind<SetPointer>(module, "libvlc_video_set_crop_geometry");
            audioDescriptions = Bind<CreatePlayer>(module, "libvlc_audio_get_track_description");
            subtitleDescriptions = Bind<CreatePlayer>(module, "libvlc_video_get_spu_description");
            releaseDescriptions = Bind<Release>(module, "libvlc_track_description_list_release");
        }

        internal List<Track> Tracks(IntPtr player, bool audio)
        {
            var tracks = new List<Track>();
            var first = (audio ? audioDescriptions : subtitleDescriptions)(player);
            try
            {
                var cursor = first;
                for (int index = 0; cursor != IntPtr.Zero && index < 256; index++)
                {
                    var row = Marshal.PtrToStructure<TrackDescription>(cursor);
                    if (row.Id >= 0)
                    {
                        string name = ReadUtf8(row.Name);
                        tracks.Add(new Track(row.Id, name.Length == 0 ? "Track " + (index + 1) : name));
                    }
                    cursor = row.Next;
                }
            }
            finally { if (first != IntPtr.Zero) releaseDescriptions(first); }
            return tracks;
        }

        static string ReadUtf8(IntPtr address)
        {
            if (address == IntPtr.Zero) return "";
            int length = 0;
            while (length < 4096 && Marshal.ReadByte(address, length) != 0) length++;
            var bytes = new byte[length];
            Marshal.Copy(address, bytes, 0, length);
            return Encoding.UTF8.GetString(bytes);
        }

        static T Bind<T>(IntPtr module, string name) where T : class
        {
            var symbol = GetProcAddress(module, name);
            if (symbol == IntPtr.Zero) throw new EntryPointNotFoundException(name);
            return (T)(object)Marshal.GetDelegateForFunctionPointer(symbol, typeof(T));
        }

        internal IntPtr OpenMedia(IntPtr instance, Uri url)
        {
            var pointer = Utf8(url.IsFile ? url.LocalPath : url.AbsoluteUri);
            try { return (url.IsFile ? openPath : openLocation)(instance, pointer); }
            finally { Marshal.FreeHGlobal(pointer); }
        }

        internal void UseCompatibleVideoOutput(IntPtr player)
        {
            // VLC 3.0.24 resets these player variables when set_hwnd attaches the video surface.
            SetPlayerOption(player, "avcodec-hw", "none");
            SetPlayerOption(player, "vout", "direct3d9,wingdi");
        }

        void SetPlayerOption(IntPtr player, string name, string value)
        {
            var key = Utf8(name);
            var text = Utf8(value);
            try
            {
                // vlc_value_t is an eight-byte union. VLC copies the UTF-8 string before returning.
                if (setVariable(player, key, 0x0040, text.ToInt64()) != 0)
                    throw new InvalidOperationException("Couldn’t configure the native video engine.");
            }
            finally { Marshal.FreeHGlobal(text); Marshal.FreeHGlobal(key); }
        }

        internal void Option(IntPtr media, string value)
        {
            IntPtr pointer = Utf8(value);
            try { AddOption(media, pointer); }
            finally { Marshal.FreeHGlobal(pointer); }
        }

        internal static IntPtr Utf8(string value)
        {
            var bytes = Encoding.UTF8.GetBytes(value + "\0");
            var address = Marshal.AllocHGlobal(bytes.Length);
            Marshal.Copy(bytes, 0, address, bytes.Length);
            return address;
        }
    }
}
