// The parts of the stage 1 probe that PowerShell is too slow or too awkward for.
// Compiled by Windows PowerShell 5.1, so this is C# 5.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace Whisperstone
{
    // Reads what addon/Whisperstone/Strip.lua paints. Format in Codec.lua.
    public static class Strip
    {
        public const int Cell = 4, PerRow = 200, Rows = 12;

        // The payload, null if there is no strip, or "!reason" if it was damaged.
        public static string Decode(Bitmap image)
        {
            BitmapData data = image.LockBits(new Rectangle(0, 0, image.Width, image.Height),
                ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var row = new byte[data.Stride];
            var bytes = new List<byte>();
            int need = 6, held = 0, bits = 0;
            try
            {
                for (int r = 0; r < Rows && bytes.Count < need; r++)
                {
                    int y = r * Cell + Cell / 2;
                    if (y >= image.Height) break;
                    Marshal.Copy(new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), row, 0, row.Length);
                    for (int c = 0; c < PerRow && bytes.Count < need; c++)
                    {
                        int x = (c * Cell + Cell / 2) * 4; // B, G, R, A
                        if (x + 2 >= image.Width * 4) break;
                        int value = (row[x + 2] >= 128 ? 4 : 0) + (row[x + 1] >= 128 ? 2 : 0) + (row[x] >= 128 ? 1 : 0);
                        held = (held << 3) | value;
                        bits += 3;
                        if (bits < 8) continue;
                        bits -= 8;
                        bytes.Add((byte)(held >> bits));
                        held &= (1 << bits) - 1;
                        if (bytes.Count == 2 && (bytes[0] != 0xC7 || bytes[1] != 0x1A)) return null;
                        if (bytes.Count == 6)
                        {
                            need = 8 + bytes[4] * 256 + bytes[5];
                            if (need > PerRow * Rows * 3 / 8) return "!length";
                        }
                    }
                }
            }
            finally { image.UnlockBits(data); }
            if (bytes.Count < need) return "!short";
            byte[] all = bytes.ToArray();
            int sum = Fletcher(all, 2, need - 2);
            if (all[need - 2] != sum / 256 || all[need - 1] != sum % 256) return "!checksum";
            return Encoding.UTF8.GetString(all, 6, need - 8);
        }

        public static int Fletcher(byte[] bytes, int from, int to)
        {
            int a = 0, b = 0;
            for (int i = from; i < to; i++) { a = (a + bytes[i]) % 255; b = (b + a) % 255; }
            return a * 256 + b;
        }
    }

    public static class Game
    {
        [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
        [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr window, ref Point point);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint kind);
        [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
        [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, Input[] inputs, int size);

        // INPUT with its union laid out for 64-bit Windows, which is all the game runs on.
        [StructLayout(LayoutKind.Explicit, Size = 40)]
        struct Input
        {
            [FieldOffset(0)] public uint Type;
            [FieldOffset(8)] public ushort Key;
            [FieldOffset(10)] public ushort Scan;
            [FieldOffset(12)] public uint Flags;
        }

        // Only the corner with the strip in it is ever captured.
        public static Bitmap Corner(IntPtr window)
        {
            if (IsIconic(window)) return null;
            var at = new Point();
            if (!ClientToScreen(window, ref at)) return null;
            var image = new Bitmap(Strip.PerRow * Strip.Cell, Strip.Rows * Strip.Cell, PixelFormat.Format32bppArgb);
            try
            {
                using (Graphics g = Graphics.FromImage(image)) g.CopyFromScreen(at.X, at.Y, 0, 0, image.Size);
                return image;
            }
            catch { image.Dispose(); return null; }
        }

        public static bool InFront(IntPtr window) { return GetForegroundWindow() == window; }

        // A held key would change what our keys mean. Gamepad codes are left out.
        public static bool KeyHeld()
        {
            for (int key = 0x08; key < 0xFF; key++)
            {
                if (key >= 0xC3 && key <= 0xDA) continue;
                if ((GetAsyncKeyState(key) & 0x8000) != 0) return true;
            }
            return false;
        }

        // All downs, then all ups, in one call: no other input can land in between.
        public static bool Press(int[] keys)
        {
            var inputs = new Input[keys.Length * 2];
            for (int i = 0; i < keys.Length; i++)
            {
                inputs[i] = Make(keys[i], 0);
                inputs[inputs.Length - 1 - i] = Make(keys[i], 2);
            }
            return SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(Input))) == inputs.Length;
        }

        static Input Make(int key, uint flags)
        {
            return new Input { Type = 1, Key = (ushort)key, Scan = (ushort)MapVirtualKey((uint)key, 0), Flags = flags };
        }
    }
}
