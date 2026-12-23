using System.Runtime.InteropServices;

namespace ChefDriver;

/// Mouse and keyboard events, sent the way a real device would.
internal static class InputSender
{
    private static readonly int size = Marshal.SizeOf<Native.INPUT>();

    private static void Send(params Native.INPUT[] inputs)
    {
        if (inputs.Length > 0 && Native.SendInput((uint)inputs.Length, inputs, size) != inputs.Length)
            throw new InvalidOperationException("Windows blocked the input (the app in front may be running as administrator)");
    }

    private static Native.INPUT Mouse(uint flags, int data = 0, int x = 0, int y = 0) => new()
    {
        type = 0, u = new() { mi = new() { dx = x, dy = y, dwFlags = flags, mouseData = unchecked((uint)data), dwExtraInfo = Native.InputTag } },
    };

    private static Native.INPUT Key(ushort vk, ushort scan, uint flags) => new()
    {
        type = 1, u = new() { ki = new() { wVk = vk, wScan = scan, dwFlags = flags, dwExtraInfo = Native.InputTag } },
    };

    public static void MoveTo(int x, int y)
    {
        int left = Native.GetSystemMetrics(76), top = Native.GetSystemMetrics(77), width = Native.GetSystemMetrics(78), height = Native.GetSystemMetrics(79);
        // Absolute coordinates cover the whole desktop as 0…65535; the half pixel keeps the rounding on target.
        var ax = (int)(((x - left) + 0.5) * 65536 / width);
        var ay = (int)(((y - top) + 0.5) * 65536 / height);
        Send(Mouse(0x0001 | 0x8000 | 0x4000, 0, ax, ay));
    }

    private static (uint down, uint up) Button(string button) => button switch { "right" => (0x0008u, 0x0010u), "middle" => (0x0020u, 0x0040u), _ => (0x0002u, 0x0004u) };

    public static async Task Click(int x, int y, string button, int count, IReadOnlyList<ushort> modifiers, CancellationToken cancel)
    {
        MoveTo(x, y);
        await Task.Delay(20, cancel);
        var (down, up) = Button(button);
        Send(modifiers.Select(m => KeyEvent(m, true)).ToArray());
        try
        {
            for (var i = 0; i < Math.Clamp(count, 1, 3); i++)
            {
                Send(Mouse(down));
                await Task.Delay(18, CancellationToken.None);
                Send(Mouse(up));
                if (i + 1 < count) await Task.Delay(40, CancellationToken.None);
            }
        }
        finally { Send(modifiers.Reverse().Select(m => KeyEvent(m, false)).ToArray()); }
    }

    public static async Task Drag(int x1, int y1, int x2, int y2, CancellationToken cancel)
    {
        MoveTo(x1, y1);
        await Task.Delay(40, cancel);
        Send(Mouse(0x0002));
        try
        {
            await Task.Delay(60, cancel);
            var steps = Math.Clamp((int)(Math.Sqrt(Math.Pow(x2 - x1, 2) + Math.Pow(y2 - y1, 2)) / 12), 8, 60);
            for (var i = 1; i <= steps; i++)
            {
                MoveTo(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps);
                await Task.Delay(8, cancel);
            }
            await Task.Delay(60, cancel);
        }
        finally { Send(Mouse(0x0004)); } // never leave the button down
    }

    /// `dy > 0` scrolls down. One wheel notch is three lines.
    public static async Task Scroll(int dx, int dy, CancellationToken cancel)
    {
        async Task Wheel(uint flag, int total)
        {
            while (total != 0)
            {
                var step = Math.Clamp(total, -120, 120);
                Send(Mouse(flag, step));
                total -= step;
                await Task.Delay(8, cancel);
            }
        }
        await Wheel(0x0800, -dy * 40);
        await Wheel(0x1000, dx * 40);
    }

    private static readonly HashSet<ushort> extended = [0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2D, 0x2E, 0x5B, 0x5C];

    private static Native.INPUT KeyEvent(ushort vk, bool down) => Key(vk, 0, (down ? 0u : 2u) | (extended.Contains(vk) ? 1u : 0u));

    public static void Nudge() => Native.SendInput(2, [Key(0xE8, 0, 0), Key(0xE8, 0, 2)], size);

    public static ushort Modifier(string name) => name switch
    {
        "command" => 0x5B, "shift" => 0x10, "option" => 0x12, "control" => 0x11, _ => throw new InvalidOperationException($"unknown modifier {name}"),
    };

    /// The engine's key names → virtual key codes.
    public static ushort? KeyCode(string name)
    {
        if (name.Length == 1)
        {
            var c = name[0];
            if (c is >= 'a' and <= 'z') return char.ToUpperInvariant(c);
            if (c is >= '0' and <= '9') return c;
            // Punctuation moves with the keyboard layout; fall back to its US position.
            var scan = Native.VkKeyScan(c);
            if (scan != -1 && (scan >> 8) == 0) return (ushort)(scan & 0xFF);
            return c switch
            {
                '=' => 0xBB, '-' => 0xBD, '[' => 0xDB, ']' => 0xDD, '\\' => 0xDC, ';' => 0xBA, '\'' => 0xDE, ',' => 0xBC, '.' => 0xBE, '/' => 0xBF, '`' => 0xC0, _ => null,
            };
        }
        if (name[0] == 'f' && int.TryParse(name[1..], out var n) && n is >= 1 and <= 24) return (ushort)(0x6F + n);
        return name switch
        {
            "return" or "keypadenter" => 0x0D, "tab" => 0x09, "space" => 0x20, "delete" => 0x08, "forwarddelete" => 0x2E, "escape" => 0x1B, "capslock" => 0x14,
            "home" => 0x24, "end" => 0x23, "pageup" => 0x21, "pagedown" => 0x22, "left" => 0x25, "up" => 0x26, "right" => 0x27, "down" => 0x28,
            "volumeup" => 0xAF, "volumedown" => 0xAE, "mute" => 0xAD, "help" => 0x2F, _ => null,
        };
    }

    public static async Task Press(IReadOnlyList<string> modifiers, string key, int repeat, CancellationToken cancel)
    {
        var vk = KeyCode(key) ?? throw new InvalidOperationException($"unknown key \"{key}\"");
        var held = modifiers.Where(m => m != "function").Select(Modifier).ToList();
        for (var i = 0; i < Math.Clamp(repeat, 1, 100); i++)
        {
            cancel.ThrowIfCancellationRequested();
            var events = held.Select(m => KeyEvent(m, true)).Append(KeyEvent(vk, true)).Append(KeyEvent(vk, false))
                .Concat(Enumerable.Reverse(held).Select(m => KeyEvent(m, false)));
            Send(events.ToArray());
            await Task.Delay(18, cancel);
        }
    }

    /// Windows 11's Notepad loses characters that come quickly: it writes the last one in place of those before it. Its text box takes
    /// the whole text at once, at the cursor and as one step that can be undone.
    internal static bool Insert(nint box, string text)
    {
        if (box == 0 || text.Length == 0 || Native.Class(box) != "RichEditD2DPT") return false;
        // It may still write it later: typing it as well would write it twice.
        if (Native.SendMessageTimeout(box, 0xC2, 1, text.Replace("\r\n", "\r").Replace('\n', '\r'), 2, 5000, out _) == 0) throw new InvalidOperationException("Notepad isn't answering; look at what it says before typing again");
        return true;
    }

    /// Types text as characters, whatever the keyboard layout. New lines press Return and tabs press Tab.
    public static async Task Type(string text, CancellationToken cancel)
    {
        if (Insert(Native.Focused(), text)) return;
        var batch = new List<Native.INPUT>();
        async Task Flush()
        {
            if (batch.Count == 0) return;
            Send(batch.ToArray());
            batch.Clear();
            await Task.Delay(12, cancel);
        }
        foreach (var c in text.Replace("\r\n", "\n").Replace('\r', '\n'))
        {
            if (c is '\n' or '\t')
            {
                await Flush();
                await Press([], c == '\n' ? "return" : "tab", 1, cancel);
                continue;
            }
            batch.Add(Key(0, c, 4));
            batch.Add(Key(0, c, 4 | 2));
            if (batch.Count >= 24 && !char.IsHighSurrogate(c)) await Flush();
        }
        await Flush();
    }
}
