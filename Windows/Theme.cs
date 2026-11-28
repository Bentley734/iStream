using System;
using System.Drawing;
using System.Windows.Forms;

namespace IStream.Windows
{
    internal static class Theme
    {
        internal static readonly Color Background = Color.FromArgb(17, 23, 38);
        internal static readonly Color Surface = Color.FromArgb(29, 40, 57);
        internal static readonly Color Ink = Color.FromArgb(245, 247, 250);
        internal static readonly Color Muted = Color.FromArgb(177, 190, 205);
        internal static readonly Color Accent = Color.FromArgb(105, 220, 205);
        internal static readonly Font Body = new Font("Segoe UI", 10);
        internal static readonly Font Heading = new Font("Segoe UI", 22, FontStyle.Bold);
        internal static readonly Font CardTitle = new Font("Segoe UI", 10, FontStyle.Bold);

        internal static Button Button(string text, Action action)
        {
            var button = new Button { Text = text, AutoSize = true, MinimumSize = new Size(0, 32), FlatStyle = FlatStyle.Flat,
                BackColor = Surface, ForeColor = Ink, Cursor = Cursors.Hand, Padding = new Padding(7, 1, 7, 1) };
            button.FlatAppearance.BorderColor = Color.FromArgb(67, 90, 112);
            button.FlatAppearance.MouseOverBackColor = Color.FromArgb(44, 73, 89);
            button.Click += delegate { action(); };
            return button;
        }

        internal static Label Text(string text, Font font = null)
        {
            return new Label { Text = text, AutoSize = true, ForeColor = Ink, Font = font ?? Body, UseMnemonic = false };
        }

        internal static ComboBox Combo(string name, int width = 180)
        {
            return new ComboBox { AccessibleName = name, Width = width, DropDownStyle = ComboBoxStyle.DropDownList,
                BackColor = Surface, ForeColor = Ink, FlatStyle = FlatStyle.Flat };
        }

        internal static FlowLayoutPanel Tools()
        {
            return new FlowLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Dock = DockStyle.Top,
                WrapContents = true, Margin = Padding.Empty, Padding = new Padding(0, 4, 0, 4) };
        }
    }
}
