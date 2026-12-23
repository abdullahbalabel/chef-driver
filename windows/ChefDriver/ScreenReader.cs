using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Interop.UIAutomationClient;

namespace ChefDriver;

/// Reads the front window's controls through UI Automation and names them the way the shared core expects
/// (the Mac's accessibility role names). Password fields are reported without their contents.
internal sealed partial class ScreenReader
{
    // UI Automation ids (UIAutomationClient.h)
    private const int RuntimeId = 30000, Bounds = 30001, ProcessId = 30002, ControlType = 30003, Name = 30005, HasFocus = 30008, Focusable = 30009,
        Enabled = 30010, AutomationId = 30011, ClassName = 30012, HelpText = 30013, IsControl = 30016, IsPassword = 30019, WindowHandle = 30020,
        Offscreen = 30022, Framework = 30024, CanInvoke = 30031, CanValue = 30043, ValueReadOnly = 30046, Selected = 30079, ToggleState = 30086,
        CanToggle = 30041, CanSelect = 30036, AriaRole = 30101, HeadingLevel = 30173, IsDialog = 30174, LocalizedType = 30004;
    private const int MaxElements = 260, MaxTexts = 90, MaxValues = 40;

    private readonly IUIAutomation automation;
    private readonly IUIAutomationCacheRequest walk, shallow, plain;
    private readonly SemaphoreSlim gate = new(1, 1);

    private sealed class Known { public required IUIAutomationElement Element; public string Label = ""; public string Role = ""; public nint Root; public int SeenIn; }
    private readonly Dictionary<string, int> idByRuntime = [];
    private readonly Dictionary<int, Known> byId = [];
    private int nextId = 1, reading;

    public ScreenReader()
    {
        automation = new CUIAutomation8();
        if (automation is IUIAutomation2 timed) { timed.ConnectionTimeout = 1500; timed.TransactionTimeout = 3000; timed.AutoSetFocus = 0; }
        var visible = automation.CreateAndCondition(automation.CreatePropertyCondition(IsControl, true), automation.CreatePropertyCondition(Offscreen, false));
        IUIAutomationCacheRequest Make(TreeScope scope, IUIAutomationCondition? filter)
        {
            var request = automation.CreateCacheRequest();
            foreach (var p in new[] { RuntimeId, Bounds, ProcessId, ControlType, Name, HasFocus, Focusable, Enabled, AutomationId, ClassName, IsPassword, WindowHandle,
                                      Offscreen, Framework, CanInvoke, CanValue, ValueReadOnly, Selected, ToggleState, CanToggle, CanSelect, AriaRole, HeadingLevel, IsDialog, HelpText, LocalizedType }) request.AddProperty(p);
            request.TreeScope = scope;
            if (filter is not null) request.TreeFilter = filter;
            return request;
        }
        walk = Make(TreeScope.TreeScope_Subtree, visible);
        shallow = Make(TreeScope.TreeScope_Element | TreeScope.TreeScope_Children, visible);
        plain = Make(TreeScope.TreeScope_Element, null);
    }

    private sealed class Item
    {
        public required IUIAutomationElement Element;
        public string Role = "", Label = "";
        public string? Subrole, Value, Layer, Dialog;
        public int? ValueLength;
        public Native.RECT Frame;
        public bool Enabled = true, Focused, Selected, Interactive;
        public nint Root;
        public int Order;
    }

    private static T? Get<T>(IUIAutomationElement e, int property) where T : struct
    {
        try { return e.GetCachedPropertyValue(property) is T value ? value : null; } catch (COMException) { return null; }
    }
    private static string Str(IUIAutomationElement e, int property)
    {
        try { return e.GetCachedPropertyValue(property) as string ?? ""; } catch (COMException) { return ""; }
    }
    private static Native.RECT Frame(IUIAutomationElement e)
    {
        try { var r = e.CachedBoundingRectangle; return new() { Left = r.left, Top = r.top, Right = r.right, Bottom = r.bottom }; } catch (COMException) { return default; }
    }
    private static string Key(IUIAutomationElement e, bool cached = true)
    {
        try
        {
            var id = cached ? e.GetCachedPropertyValue(RuntimeId) as int[] : e.GetRuntimeId() as int[];
            return id is null ? "" : string.Join('.', id);
        }
        catch (COMException) { return ""; }
    }
    private static bool IsWeb(string framework) => framework is "Chrome" or "Gecko" or "WebView" or "InternetExplorer" or "Edge";

    /// Runs `work` on a thread-pool (MTA) thread, one reading at a time.
    private async Task<T> Exclusive<T>(Func<T> work)
    {
        await gate.WaitAsync();
        try { return await Task.Run(work); } finally { gate.Release(); }
    }

    /// The controls of `window` and of the menus and popups on top of it.
    public Task<(JsonArray elements, bool truncated, bool accessible)> Read(nint window, Native.RECT display) => Exclusive(() =>
    {
        reading++;
        var items = new List<Item>();
        var truncated = false;
        var accessible = false;
        foreach (var hwnd in Popups(window).Append(window))
        {
            var isMain = hwnd == window;
            var cls = Native.Class(hwnd);
            var dialog = isMain && (cls == "#32770" || Native.GetWindow(hwnd, 4) != 0);
            var layer = isMain ? dialog ? "dialog" : null : cls == "#32768" ? "menu" : "popover";
            var before = items.Count;
            var root = Load(hwnd, ref truncated);
            if (root is null) continue;
            // A browser builds its page tree when first asked; give it a moment once.
            if (isMain && root.Value.fresh is false && PageIsEmpty(root.Value.element)) { Thread.Sleep(350); root = Load(hwnd, ref truncated) ?? root; }
            Walk(root.Value.element, new Context(layer, null, "", hwnd, hwnd, false, 0), items, display);
            if (dialog) Describe(items, before, Native.Text(hwnd));
            accessible |= items.Count > before;
        }
        var chosen = Choose(items, ref truncated);
        ReadValues(chosen);
        return (ToJson(chosen), truncated, accessible);
    });

    /// Menus, drop-downs and flyouts of the same app that are above its window.
    private static List<nint> Popups(nint window)
    {
        var found = new List<nint>();
        var pid = Native.Pid(window);
        Native.EnumWindows((h, _) =>
        {
            if (h == window) return false; // front to back: everything after is behind it
            if (Native.IsWindowVisible(h) && !Native.IsCloaked(h) && Native.Pid(h) == pid && Native.GetWindowRect(h, out var r) && r.Width > 8 && r.Height > 8
                && !Native.Class(h).Contains("tooltip", StringComparison.OrdinalIgnoreCase) && !Native.Class(h).Contains("Shadow", StringComparison.OrdinalIgnoreCase)) found.Add(h);
            return found.Count < 6;
        }, 0);
        return found;
    }

    /// Whether the app has a menu or drop-down open, which would close when another window comes to the front.
    public static bool HasMenu(nint window) => Popups(window).Any(h => Native.Class(h) is "#32768" or "Xaml_WindowedPopupClass" or "Net UI Tool Window" or "Chrome_WidgetWin_2" || Native.Class(h).Contains("Popup", StringComparison.OrdinalIgnoreCase));

    private (IUIAutomationElement element, bool fresh)? Load(nint hwnd, ref bool truncated)
    {
        try { return (automation.ElementFromHandleBuildCache(hwnd, walk), false); }
        catch (Exception e) when (e is COMException or TimeoutException or InvalidOperationException) { }
        truncated = true; // Too big or too slow in one piece: take what the first levels give.
        try { return (automation.ElementFromHandleBuildCache(hwnd, shallow), true); }
        catch (Exception e) when (e is COMException or TimeoutException or InvalidOperationException) { return null; }
    }

    private static IEnumerable<IUIAutomationElement> Children(IUIAutomationElement e)
    {
        IUIAutomationElementArray? array;
        try { array = e.GetCachedChildren(); } catch (Exception x) when (x is COMException or InvalidOperationException) { yield break; }
        if (array is null) yield break;
        for (var i = 0; i < array.Length; i++) yield return array.GetElement(i);
    }

    private static bool PageIsEmpty(IUIAutomationElement root)
    {
        var queue = new Queue<IUIAutomationElement>([root]);
        for (var n = 0; n < 400 && queue.TryDequeue(out var e); n++)
        {
            var children = Children(e).ToList();
            if (Get<int>(e, ControlType) == 50030 && IsWeb(Str(e, Framework))) return children.Count == 0;
            children.ForEach(queue.Enqueue);
        }
        return false;
    }

    private readonly record struct Context(string? Layer, string? Dialog, string OwnerLabel, nint Root, nint Window, bool InWeb, int Depth);

    private void Walk(IUIAutomationElement e, Context c, List<Item> items, Native.RECT display)
    {
        if (c.Depth > 90 || items.Count > 4000) return;
        var type = Get<int>(e, ControlType) ?? 0;
        var framework = Str(e, Framework);
        var web = c.InWeb || (type == 50030 && IsWeb(framework));
        // A control in a window of its own (a flyout listed under its owner) is hit-tested against that window.
        if (c.Depth > 0 && Get<int>(e, WindowHandle) is { } handle and not 0 && Native.GetAncestor(handle, Native.GA_ROOT) is var owner and not 0) c = c with { Root = owner };
        var layer = type == 50009 && c.Layer is null ? "menu" : c.Layer;
        var isDialog = c.Depth > 0 && Get<bool>(e, IsDialog) == true || Str(e, AriaRole) is "dialog" or "alertdialog";
        if (isDialog) layer = "dialog";
        var start = items.Count;
        var name = Clean(Str(e, Name));
        var secure = Get<bool>(e, IsPassword) == true;
        var made = secure ? Describe(e, 50004, name, framework, web) : Describe(e, type, name, framework, web);
        var ownerLabel = c.OwnerLabel;
        if (made is { } item && Clip(ref item.Frame, display))
        {
            // The caption inside a button repeats the button's own name.
            var repeats = item.Role is "AXStaticText" or "AXImage" && item.Label.Length > 0 && c.OwnerLabel.Contains(item.Label, StringComparison.OrdinalIgnoreCase);
            if (!repeats)
            {
                item.Layer = layer;
                item.Dialog = c.Dialog;
                item.Root = c.Root;
                item.Order = items.Count;
                items.Add(item);
                if (item.Interactive && item.Label.Length > 0) ownerLabel = item.Label;
            }
        }
        if (secure) return; // nothing from inside a password field
        var next = c with { Layer = layer, OwnerLabel = ownerLabel, InWeb = web, Depth = c.Depth + 1 };
        foreach (var child in Children(e)) Walk(child, next, items, display);
        if (made is { Label.Length: 0, Interactive: true } unnamed && items.Contains(unnamed))
            // An unnamed row or button is named by the text inside it.
            unnamed.Label = Shorten(string.Join(' ', items.Skip(unnamed.Order + 1).Where(i => i.Role == "AXStaticText").Select(i => i.Label).Take(6)), 120);
        if (isDialog) Describe(items, start, name);
    }

    private static void Describe(List<Item> items, int from, string title)
    {
        var parts = new List<string>();
        foreach (var text in new[] { title }.Concat(items.Skip(from).Where(i => i.Role is "AXStaticText" or "AXHeading").Select(i => i.Label)))
            if (text.Length > 0 && !parts.Contains(text, StringComparer.OrdinalIgnoreCase)) { parts.Add(text); if (parts.Sum(p => p.Length) > 200) break; }
        var description = Shorten(string.Join(' ', parts), 200);
        if (description.Length > 0) foreach (var item in items.Skip(from)) item.Dialog ??= description;
    }

    /// Null for plain containers.
    private static Item? Describe(IUIAutomationElement e, int type, string name, string framework, bool web)
    {
        var focused = Get<bool>(e, HasFocus) == true;
        var invokable = Get<bool>(e, CanInvoke) == true;
        string? role = null, subrole = null, value = null;
        var interactive = true;
        switch (type)
        {
            case 50000 or 50031:
                role = "AXButton";
                if (Get<bool>(e, CanToggle) == true) (role, value) = (Str(e, LocalizedType).Contains("switch") ? "AXSwitch" : "AXCheckBox", Toggle(e));
                if (!web && Str(e, AutomationId) is var id) subrole = id switch { "Close" => "AXCloseButton", "Minimize" or "Minimize-Restore" => "AXMinimizeButton", "Maximize" or "Maximize-Restore" => "AXZoomButton", _ => null };
                break;
            case 50002: (role, value) = ("AXCheckBox", Toggle(e)); break;
            case 50013: (role, value) = ("AXRadioButton", Get<bool>(e, Selected) == true ? "1" : "0"); break;
            case 50003: role = Get<bool>(e, CanValue) == true && Get<bool>(e, ValueReadOnly) == false ? "AXComboBox" : "AXPopUpButton"; break;
            case 50004:
                role = "AXTextField";
                if (Get<bool>(e, IsPassword) == true) subrole = "AXSecureTextField";
                else if (Str(e, AriaRole) == "searchbox") subrole = "AXSearchField";
                else if (Frame(e).Height > 90) role = "AXTextArea";
                break;
            case 50030: (role, interactive) = web ? ("AXWebArea", focused) : ("AXTextArea", true); break;
            case 50005: role = "AXLink"; break;
            case 50007 or 50029: role = "AXRow"; break;
            case 50024: role = "AXOutlineRow"; break;
            case 50011: role = "AXMenuItem"; break;
            case 50019: (role, subrole) = ("AXRadioButton", "AXTabButton"); break;
            case 50015: role = "AXSlider"; break;
            case 50016: role = "AXIncrementor"; break;
            case 50035: role = "AXButton"; break;
            case 50020: (role, interactive) = (IsHeading(e) ? "AXHeading" : "AXStaticText", false); if (name.Length == 0) return null; break;
            case 50006: if (name.Length == 0) return null; (role, interactive) = ("AXImage", invokable); break;
            case 50017 or 50012: if (name.Length == 0) return null; (role, interactive) = ("AXStaticText", false); break;
            default:
                if (IsHeading(e) && name.Length > 0) { (role, interactive) = ("AXHeading", false); break; }
                if (invokable && name.Length > 0) { role = "AXButton"; break; }
                if (focused && type is not (50032 or 50033)) { role = "AXGroup"; break; }
                return null;
        }
        if (name.Length == 0 && interactive) name = Shorten(Clean(Str(e, HelpText)), 120);
        return new Item
        {
            Element = e, Role = role, Subrole = subrole, Label = Shorten(name, 300), Value = value, Frame = Frame(e), Interactive = interactive, Focused = focused,
            Enabled = Get<bool>(e, Enabled) ?? true, Selected = role != "AXRadioButton" || subrole is not null ? Get<bool>(e, Selected) == true : false,
        };
    }

    private static bool IsHeading(IUIAutomationElement e) => Get<int>(e, HeadingLevel) is > 80050 and <= 80059 || Str(e, AriaRole) == "heading";
    private static string? Toggle(IUIAutomationElement e) => Get<int>(e, ToggleState) switch { 0 => "0", 1 => "1", 2 => "2", _ => null };

    private static bool Clip(ref Native.RECT r, Native.RECT d)
    {
        r = new() { Left = Math.Max(r.Left, d.Left), Top = Math.Max(r.Top, d.Top), Right = Math.Min(r.Right, d.Right), Bottom = Math.Min(r.Bottom, d.Bottom) };
        return r.Width >= 3 && r.Height >= 3;
    }

    /// Layers first, then the focused control and everything clickable, then texts, up to the limits; reading order is kept.
    private static List<Item> Choose(List<Item> items, ref bool truncated)
    {
        var unique = new List<Item>();
        var seen = new HashSet<string>();
        foreach (var item in items) if (Key(item.Element) is var key && (key.Length == 0 || seen.Add(key))) unique.Add(item);
        if (unique.Count <= MaxElements && unique.Count(i => !i.Interactive) <= MaxTexts) return unique;
        var kept = unique.Where(i => i.Interactive || i.Focused).OrderBy(i => i.Layer is null ? 1 : 0).ThenBy(i => i.Focused ? 0 : 1).Take(MaxElements - 30).ToList();
        kept.AddRange(unique.Where(i => !i.Interactive && !i.Focused).OrderBy(i => i.Layer is null ? 1 : 0).ThenBy(i => i.Role == "AXHeading" ? 0 : 1)
            .Take(Math.Min(MaxTexts, MaxElements - kept.Count)));
        if (kept.Count < unique.Count) truncated = true;
        var keep = kept.ToHashSet();
        return unique.Where(keep.Contains).ToList();
    }

    /// Text field contents, read one by one so a password field is never asked for its value.
    private static void ReadValues(List<Item> items)
    {
        var clock = Stopwatch.StartNew();
        var left = MaxValues;
        foreach (var item in items.Where(i => i.Subrole != "AXSecureTextField" && i.Role is "AXTextField" or "AXTextArea" or "AXComboBox" or "AXPopUpButton" or "AXSlider").OrderBy(i => i.Focused ? 0 : 1))
        {
            if (item.Subrole == "AXSecureTextField") continue;
            if (left-- == 0 || clock.ElapsedMilliseconds > 500) break;
            var text = TextOf(item.Element, 2000);
            if (text is null) continue;
            item.ValueLength = text.Length;
            item.Value = Shorten(text, 400);
        }
    }

    private static string? TextOf(IUIAutomationElement e, int limit)
    {
        try
        {
            if (e.GetCurrentPattern(10002) is IUIAutomationValuePattern { } value) return value.CurrentValue;
            if (e.GetCurrentPattern(10014) is IUIAutomationTextPattern { } text) return text.DocumentRange.GetText(limit);
        }
        catch (Exception x) when (x is COMException or InvalidOperationException or UnauthorizedAccessException) { }
        return null;
    }

    private JsonArray ToJson(List<Item> items)
    {
        var array = new JsonArray();
        foreach (var item in items)
        {
            var key = Key(item.Element);
            if (key.Length == 0 || !idByRuntime.TryGetValue(key, out var id))
            {
                id = nextId++;
                if (key.Length > 0) idByRuntime[key] = id;
            }
            byId[id] = new Known { Element = item.Element, Label = item.Label, Role = item.Role, Root = item.Root, SeenIn = reading };
            array.Add(Json(item, id));
        }
        if (byId.Count > 3000) // forget what hasn't been on screen for a while
            foreach (var old in byId.Where(p => p.Value.SeenIn < reading - 3).Select(p => p.Key).ToList())
            {
                byId.Remove(old);
                foreach (var key in idByRuntime.Where(p => p.Value == old).Select(p => p.Key).ToList()) idByRuntime.Remove(key);
            }
        return array;
    }

    private static JsonArray Box(Native.RECT r) => [r.Left, r.Top, r.Width, r.Height];

    private static JsonObject Json(Item item, int? id)
    {
        var o = new JsonObject { ["role"] = item.Role, ["label"] = item.Label, ["frame"] = Box(item.Frame), ["enabled"] = item.Enabled, ["focused"] = item.Focused, ["selected"] = item.Selected };
        if (id is { } n) o["id"] = n;
        if (item.Subrole is { } s) o["subrole"] = s;
        if (item.Value is { } v) o["value"] = v;
        if (item.ValueLength is { } l) o["valueLength"] = l;
        if (item.Layer is { } y) o["layer"] = y;
        if (item.Dialog is { } d) o["dialog"] = d;
        return o;
    }

    private static string Clean(string s) => s.Length == 0 ? s : string.Join(' ', s.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
    private static string Shorten(string s, int max) => s.Length <= max ? s : s[..(max - 1)] + "…";

    // Live checks

    /// Fresh properties of one element, described the same way as in `Read`.
    private Item? Refresh(IUIAutomationElement element, bool labelFromChildren = false)
    {
        try
        {
            var e = element.BuildUpdatedCache(plain);
            var type = Get<int>(e, ControlType) ?? 0;
            var framework = Str(e, Framework);
            var secure = Get<bool>(e, IsPassword) == true;
            var name = Clean(Str(e, Name));
            var item = Describe(e, secure ? 50004 : type, name, framework, IsWeb(framework))
                ?? new Item { Element = e, Role = "AXGroup", Label = Shorten(name, 300), Frame = Frame(e), Enabled = Get<bool>(e, Enabled) ?? true, Focused = Get<bool>(e, HasFocus) == true };
            return item;
        }
        catch (Exception x) when (x is COMException or InvalidOperationException) { return null; }
    }

    public Task<JsonObject> Resolve(int id, Func<Native.RECT, Native.RECT> displayOf) => Exclusive(() =>
    {
        if (!byId.TryGetValue(id, out var known) || Refresh(known.Element) is not { } live) return new JsonObject { ["found"] = false };
        var full = live.Frame;
        var frame = live.Frame;
        if (Get<bool>(live.Element, Offscreen) == true || !Clip(ref frame, displayOf(full))) return new JsonObject { ["found"] = false, ["offscreen"] = full.Width > 0 };
        int x = (frame.Left + frame.Right) / 2, y = (frame.Top + frame.Bottom) / 2;
        var o = new JsonObject { ["found"] = true, ["point"] = new JsonArray(x, y), ["frame"] = Box(full), ["role"] = live.Role, ["enabled"] = live.Enabled };
        // A name that came from the texts inside can't be compared with the element's own (empty) name.
        if (live.Label.Length > 0 || known.Label.Length == 0) o["label"] = live.Label;
        var top = Native.GetAncestor(Native.WindowFromPoint(new() { X = x, Y = y }), Native.GA_ROOT);
        if (top != 0 && known.Root != 0 && top != known.Root && Native.Pid(top) != Environment.ProcessId)
        {
            o["coveredBy"] = Native.Text(top) is { Length: > 0 } title ? title : Apps.Of(top).Name;
            o["coveredByOther"] = Native.Pid(top) != Native.Pid(known.Root);
        }
        return o;
    });

    /// Presses the element without the mouse. False when it has no such action.
    public async Task<bool> Invoke(int id)
    {
        if (!byId.TryGetValue(id, out var known)) return false;
        Action? act = await Exclusive<Action?>(() =>
        {
            try
            {
                var e = known.Element;
                if (known.Role is "AXTextField" or "AXTextArea" or "AXComboBox" or "AXSlider" or "AXIncrementor" or "AXWebArea") return null;
                if (known.Role != "AXRow" && e.GetCurrentPattern(10000) is IUIAutomationInvokePattern invoke) return invoke.Invoke;
                if (e.GetCurrentPattern(10015) is IUIAutomationTogglePattern toggle) return toggle.Toggle;
                if (e.GetCurrentPattern(10010) is IUIAutomationSelectionItemPattern select && known.Role == "AXRadioButton") return select.Select;
                if (known.Role is "AXPopUpButton" or "AXMenuItem" && e.GetCurrentPattern(10005) is IUIAutomationExpandCollapsePattern expand)
                    return expand.CurrentExpandCollapseState == ExpandCollapseState.ExpandCollapseState_Expanded ? expand.Collapse : expand.Expand;
            }
            catch (Exception x) when (x is COMException or InvalidOperationException) { }
            return null;
        });
        if (act is null) return false;
        // A button that opens a modal dialog may not return until it closes; don't wait for it.
        var press = Task.Run(act);
        if (await Task.WhenAny(press, Task.Delay(800)) != press) { _ = press.ContinueWith(t => t.Exception, TaskScheduler.Default); return true; }
        if (press.IsFaulted) return false;
        return true;
    }

    public Task<bool> Focus(int id) => Exclusive(() =>
    {
        if (!byId.TryGetValue(id, out var known)) return false;
        try { known.Element.SetFocus(); return true; } catch (Exception x) when (x is COMException or InvalidOperationException) { return false; }
    });

    private IUIAutomationElement? Focused()
    {
        try { return automation.GetFocusedElementBuildCache(plain); } catch (Exception x) when (x is COMException or InvalidOperationException) { return null; }
    }

    private IEnumerable<IUIAutomationElement> Ancestors(IUIAutomationElement e)
    {
        var walker = automation.ControlViewWalker;
        var current = e;
        for (var i = 0; i < 40; i++)
        {
            try { current = walker.GetParentElementBuildCache(current, plain); } catch (Exception x) when (x is COMException or InvalidOperationException) { yield break; }
            if (current is null) yield break;
            yield return current;
        }
    }

    /// The control that gets the keys, whether it is a password field, and how it relates to `element`.
    public Task<JsonObject> FocusedField(int? element) => Exclusive(() =>
    {
        if (Focused() is not { } focused) return new JsonObject();
        var type = Get<int>(focused, ControlType) ?? 0;
        var described = Refresh(focused);
        var o = new JsonObject { ["role"] = described?.Role ?? "AXGroup", ["token"] = Key(focused), ["pid"] = Get<int>(focused, ProcessId) ?? 0 };
        var ancestors = Ancestors(focused).ToList();
        var page = ancestors.Prepend(focused).Any(a => Get<int>(a, ControlType) == 50030 && IsWeb(Str(a, Framework)));
        o["inWebArea"] = page;
        // A window or bare pane that holds the focus hides what is really being typed into.
        var opaque = type is 50032 or 50033 or 50025 or 50026 or 0 && Get<bool>(focused, IsPassword) != true && focused.GetCurrentPattern(10014) is null && focused.GetCurrentPattern(10002) is null;
        // Excel's grid and sheet tabs tell nothing about themselves; its password boxes are ordinary fields that do.
        if (opaque && Get<int>(focused, ProcessId) is { } owner and not 0 && Apps.OfProcess(owner).Bundle == "win.excel") opaque = false;
        if (!opaque) o["secure"] = Get<bool>(focused, IsPassword) == true;
        if (element is { } id && byId.TryGetValue(id, out var target))
        {
            var key = Key(target.Element, cached: false);
            var relation = key.Length == 0 ? null : Key(focused) == key ? "same" : ancestors.Any(a => Key(a) == key) ? "inside" : "different";
            if (relation == "different" && Ancestors(target.Element).Any(a => Key(a) == Key(focused))) relation = "around";
            if (relation is not null) o["relation"] = relation;
        }
        return o;
    });

    /// Whether the window may be asking for a password: a sign-in window by its program or title, or one that shows a
    /// password field. For a focus that tells nothing about itself.
    public Task<bool> AsksForPassword(nint window) => Exclusive(() =>
    {
        if (window == 0) return false;
        if (SignsIn(Apps.Of(window).Bundle, Native.Text(window))) return true;
        try
        {
            var field = automation.CreateAndCondition(automation.CreatePropertyCondition(IsPassword, true), automation.CreatePropertyCondition(Offscreen, false));
            return automation.ElementFromHandle(window)?.FindFirst(TreeScope.TreeScope_Descendants, field) is not null;
        }
        catch (Exception x) when (x is COMException or InvalidOperationException or TimeoutException) { return true; } // can't tell: ask
    });

    /// Windows' own password box, a password manager, a screen of another computer (nothing on it can be read), or a
    /// title about signing in.
    internal static bool SignsIn(string bundle, string title) =>
        bundle is "win.credentialuibroker" or "win.logonui" or "win.consent" or "win.mstsc" or "win.msrdc" or "win.vmconnect" or "win.virtualboxvm"
            or "win.vmware" or "win.vmplayer" or "win.vncviewer" or "win.tvnviewer" or "win.anydesk" or "win.teamviewer" or "win.rustdesk"
            or "win.1password" or "win.bitwarden" or "win.keepass" or "win.keepassxc"
        || SignInTitle().IsMatch(title);

    [System.Text.RegularExpressions.GeneratedRegex(@"\b(sign|log)[ -]?(in|on)\b|\bpass(word|code|phrase)\b|\bunlock\b|تسجيل (ال)?دخول|كلم[ةه] (ال)?(مرور|سر)|(ال)?رقم (ال)?سري|باسورد", System.Text.RegularExpressions.RegexOptions.IgnoreCase)]
    private static partial System.Text.RegularExpressions.Regex SignInTitle();

    /// What Return or Space would press: the focused control, the dialog's default button and the dialog's text.
    public Task<JsonObject> KeyTarget(nint window) => Exclusive(() =>
    {
        var o = new JsonObject();
        IUIAutomationElement? container = null;
        if (Focused() is { } focused)
        {
            if (Refresh(focused) is { } item)
            {
                if (item.Label.Length == 0 && item.Interactive && item.Subrole != "AXSecureTextField") item.Label = TextInside(focused, 120);
                o["focused"] = Json(item, null);
            }
            container = Ancestors(focused).FirstOrDefault(a => Get<bool>(a, IsDialog) == true || Str(a, AriaRole) is "dialog" or "alertdialog");
        }
        var isDialog = Native.Class(window) == "#32770" || Native.GetWindow(window, 4) != 0;
        if (Native.Class(window) == "#32770" && Native.SendMessageTimeout(window, 0x400, 0, 0, 2, 200, out var answer) != 0 && (answer >> 16 & 0xFFFF) == 0x534B)
        {
            var button = Native.GetDlgItem(window, (int)(answer & 0xFFFF));
            if (button != 0) try { if (Refresh(automation.ElementFromHandle(button)) is { } item) o["defaultButton"] = Json(item, null); } catch (COMException) { }
        }
        try { if (container is null && isDialog) container = automation.ElementFromHandle(window); } catch (COMException) { }
        if (container is not null)
        {
            string title;
            try { title = Clean(container.CurrentName ?? ""); } catch (COMException) { title = ""; }
            var text = Shorten((title + " " + TextInside(container, 200)).Trim(), 260);
            if (text.Length > 0) o["containerText"] = text;
        }
        return o;
    });

    /// The names of what is selected in the list that has the focus (files in File Explorer or on the desktop).
    public Task<JsonArray> SelectedNames() => Exclusive(() =>
    {
        var names = new JsonArray();
        try
        {
            if (Focused() is not { } focused) return names;
            var list = new[] { focused }.Concat(Ancestors(focused)).Take(8).Select(e => e.GetCurrentPattern(10001) as IUIAutomationSelectionPattern).FirstOrDefault(p => p is not null);
            if (list?.GetCurrentSelection() is not { } chosen) return names;
            for (var i = 0; i < Math.Min(chosen.Length, 200); i++) names.Add(Clean(chosen.GetElement(i).CurrentName ?? ""));
        }
        catch (COMException) { }
        return names;
    });

    private string TextInside(IUIAutomationElement e, int limit)
    {
        try
        {
            var texts = e.FindAllBuildCache(TreeScope.TreeScope_Descendants, automation.CreatePropertyCondition(ControlType, 50020), plain);
            var parts = new List<string>();
            for (var i = 0; i < Math.Min(texts.Length, 30) && parts.Sum(p => p.Length) < limit; i++) if (Clean(Str(texts.GetElement(i), Name)) is { Length: > 0 } t && !parts.Contains(t)) parts.Add(t);
            return Shorten(string.Join(' ', parts), limit);
        }
        catch (Exception x) when (x is COMException or InvalidOperationException) { return ""; }
    }
}
