using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// What Chef keeps between tasks. The engine writes the file (`AgentMemory` in ChefCore) and reads it again on every use,
/// so what is removed here is gone at once.
internal static class MemoryFile
{
    public static string FilePath => Path.Combine(SettingsStore.Folder, "memory.json");

    private static JsonObject Read()
    {
        try { return JsonNode.Parse(File.ReadAllText(FilePath)) as JsonObject ?? []; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return []; }
    }

    private static List<string> Texts(string list) => (Read()[list] as JsonArray ?? []).Select(n => (string?)n?["text"] ?? "").Where(t => t.Length > 0).ToList();
    public static List<string> Notes => Texts("notes");
    public static List<string> Tasks => Texts("tasks");

    public static void Remove(string note)
    {
        var all = Read();
        if (all["notes"] is not JsonArray notes) return;
        foreach (var n in notes.Where(n => (string?)n?["text"] == note).ToList()) notes.Remove(n);
        var draft = FilePath + ".new";
        File.WriteAllText(draft, all.ToJsonString());
        File.Move(draft, FilePath, overwrite: true);
    }

    public static void Clear() { try { File.Delete(FilePath); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
}
