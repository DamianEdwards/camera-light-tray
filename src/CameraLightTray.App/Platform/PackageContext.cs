using System.ComponentModel;
using System.Runtime.InteropServices;
using Windows.Storage;

namespace CameraLightTray.App.Platform;

internal static partial class PackageContext
{
    private const int ErrorInsufficientBuffer = 122;
    private const int AppModelErrorNoPackage = 15700;

    internal static bool IsPackaged { get; } = DetectPackage();

    // The package's own LocalState, so data is explicit and removed with the package.
    internal static string DataDirectory => Path.Combine(ApplicationData.Current.LocalFolder.Path, "Data");

    // Includes the version, architecture and publisher hash of the installed package.
    internal static string FullName => Windows.ApplicationModel.Package.Current.Id.FullName;

    private static bool DetectPackage()
    {
        uint length = 0;
        int result = GetCurrentPackageFullName(ref length, 0);
        return result switch
        {
            ErrorInsufficientBuffer => true,
            AppModelErrorNoPackage => false,
            _ => throw new Win32Exception(result, "Could not determine the application's package identity.")
        };
    }

    [LibraryImport("kernel32.dll")]
    private static partial int GetCurrentPackageFullName(ref uint packageFullNameLength, nint packageFullName);
}
