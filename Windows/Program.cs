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

        static string Argument(string[] args, int index) => args.Length > index && args[index].Length > 0 ? args[index] : null;

        [STAThread]
        static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (args.Length > 0 && args[0] == "--smoke-test") return Smoke.Run(Argument(args, 1), Argument(args, 2), Argument(args, 3));
            using (var window = new MainWindow(new LocalLibrary(Profile), new Network()))
                Application.Run(window);
            return 0;
        }
    }
}
