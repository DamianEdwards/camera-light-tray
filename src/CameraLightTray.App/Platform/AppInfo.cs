using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace CameraLightTray.App.Platform;

// What this build is. The SDK stamps "<version>+<source commit>" on the assembly.
internal sealed record AppInfo(string InformationalVersion, string Version, string? Commit)
{
    internal const string RepositoryUrl = "https://github.com/DamianEdwards/camera-light-tray";

    internal static AppInfo Current { get; } = Parse(
        typeof(AppInfo).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion);

    internal static string Runtime =>
        $"{RuntimeInformation.FrameworkDescription} · {RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant()}" +
        (RuntimeFeature.IsDynamicCodeSupported ? "" : " · Native AOT");

    internal static AppInfo Parse(string? informationalVersion)
    {
        string full = informationalVersion?.Trim() ?? "";
        int separator = full.IndexOf('+');
        string version = (separator < 0 ? full : full[..separator]).Trim();
        string metadata = separator < 0 ? "" : full[(separator + 1)..].Trim();
        // Only a source commit identifies the build; other build metadata is not shown.
        string? commit = metadata.Length >= 7 && metadata.All(Uri.IsHexDigit) ? metadata[..7].ToLowerInvariant() : null;
        return new(full, version.Length == 0 ? "Unknown" : version, commit);
    }
}
