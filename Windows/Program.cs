using System;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("iStream")]
[assembly: AssemblyProduct("iStream")]

namespace IStream.Windows
{
    internal static class Program
    {
        internal static readonly string Profile = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "iStream");

        [STAThread]
        static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (args.Length > 0 && args[0] == "--smoke-test") return Smoke.Run(args.Length > 1 ? args[1] : null);
            using (var window = new MainWindow(new LocalLibrary(Profile), new Network()))
                Application.Run(window);
            return 0;
        }
    }
}
