using Microsoft.Win32;
using Windows.ApplicationModel;

namespace CameraLightTray.App.Platform;

internal readonly record struct StartupInfo(bool Enabled, bool CanChange, string Description);

internal static class StartupRegistration
{
    internal const string TaskId = "CameraLightTrayStartup";
    internal const string DefaultDescription = "Start quietly in the tray. No administrator prompt.";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValue = "CameraLightTray";

    internal static async Task<StartupInfo> GetAsync() =>
        PackageContext.IsPackaged ? Describe((await StartupTask.GetAsync(TaskId)).State) : new(ReadRunKey(), true, DefaultDescription);

    internal static async Task<StartupInfo> SetAsync(bool enabled)
    {
        if (!PackageContext.IsPackaged)
        {
            WriteRunKey(enabled);
            return new(enabled, true, DefaultDescription);
        }
        var task = await StartupTask.GetAsync(TaskId);
        var state = task.State;
        if (enabled)
        {
            if (state is StartupTaskState.Disabled) state = await task.RequestEnableAsync();
        }
        else if (state is StartupTaskState.Enabled)
        {
            task.Disable();
            state = StartupTaskState.Disabled;
        }
        return Describe(state);
    }

    internal static StartupInfo Describe(StartupTaskState state) => state switch
    {
        StartupTaskState.Enabled => new(true, true, DefaultDescription),
        StartupTaskState.EnabledByPolicy => new(true, false, "Startup is enabled by your organization's policy."),
        StartupTaskState.DisabledByUser => new(false, false, "Turned off in Windows. Re-enable Camera Light Tray in Settings > Apps > Startup."),
        StartupTaskState.DisabledByPolicy => new(false, false, "Startup is disabled by your organization's policy."),
        _ => new(false, true, DefaultDescription)
    };

    private static bool ReadRunKey()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue(RunValue) is string;
    }

    private static void WriteRunKey(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey, true);
        if (enabled) key.SetValue(RunValue, $"\"{Environment.ProcessPath}\" --startup", RegistryValueKind.String);
        else key.DeleteValue(RunValue, false);
    }
}
