# Camera Light Tray

Camera Light Tray is a Windows tray app for manually controlling Elgato lights
and optionally turning selected lights on while apps use a camera, then
restoring the light states it changed. Automation is opt-in.

<img width="311" height="531" alt="Camera Light Tray settings" src="https://github.com/user-attachments/assets/d93a5fa8-80f6-4592-88fe-745740b8c860" />

## Install

Releases are distributed through
[GitHub Releases](https://github.com/DamianEdwards/camera-light-tray/releases).
Windows 11 (build 22621 or later) is supported on x64 and ARM64.

1. **Prerequisite:** Install the Microsoft-signed **Windows App Runtime 2.x**,
   version **2.5.1 or later**, once. The app requires the shared runtime; it is
   not included in the download.

   ```powershell
   winget install Microsoft.WindowsAppRuntime.2
   ```

   Or use the [Windows App SDK downloads](https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads).
   WinApp SDK 1.x is not sufficient.
2. Download `CameraLightTray-<version>.msixbundle` from the
   [latest release](https://github.com/DamianEdwards/camera-light-tray/releases/latest)
   and open it. Windows selects the matching architecture.
3. Start **Camera Light Tray** from the Start menu.

To verify a release, install the [GitHub CLI](https://cli.github.com/) and run:

```powershell
gh release verify v<version> --repo DamianEdwards/camera-light-tray
gh release verify-asset v<version> .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
gh attestation verify .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
```

To update, open a newer `.msixbundle`; the app does not update itself. To
uninstall, use **Settings > Apps > Installed apps**. Uninstalling removes the
app's settings and logs; the Windows App Runtime may remain installed.

## First run

1. Click the tray icon, then the gear to open settings. In **Lights**, choose
   the network interface connected to your lights and click **Discover lights**.
2. Check **Auto** for each light you want to automate, then turn on
   **Enable automation** in **Automation**. By default, any app using a
   monitored camera can trigger your lights. To limit this, choose
   **Only specific apps** in **Apps** and select the apps you want.

## Contributing

Issues and pull requests are welcome. For development setup, build and test
commands, and repository-specific contributor guidance, see
[AGENTS.md](AGENTS.md). The pull request and `main` checks run the synthetic
test suite, package validation, and UI smoke tests. Those checks do not exercise
physical cameras or lights, so changes affecting hardware behavior may also
need manual acceptance testing.

For release-maintainer procedures, see [docs/RELEASING.md](docs/RELEASING.md).
Please do not publish diagnostic logs or local settings without reviewing them:
they can contain private machine, process, or network details.
