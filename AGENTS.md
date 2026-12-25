# Contributor guidance

## Development setup

- Use the .NET SDK selected by `global.json`. The app targets Windows.
- The shared Windows App Runtime 2.x (2.5.1 or later) is needed to launch the
  app; install it using the instructions in the README.
- Native AOT publishing and package validation require Visual Studio C++ build
  tools and Windows SDK 10.0.26100.0 or later. ARM64 packaging also requires
  the ARM64 C++ build tools.

Run the app from the repository root in PowerShell:

```powershell
.\run.ps1
```

Run the synthetic build, tests, and repository tooling checks with:

```powershell
.\tools\verify.ps1 -NativeTests
```

The verification workflow also builds the x64 and ARM64 packages, runs the
native UI smoke test, and launches the package under package identity. The
synthetic checks do not require camera or light hardware. Perform manual
acceptance testing for changes whose behavior depends on real camera drivers,
Windows sensor reports, or physical lights.

## Repository areas

- `src\CameraLightTray.Core` contains testable sensor state, automation,
  persistence, HTTP light control, and mDNS discovery.
- `src\CameraLightTray.App` contains the tray UI and Windows integration.
- `tests` contains the synthetic test harness.
- `packaging` contains the MSIX manifest and package assets.
- `tools` contains build, packaging, verification, and release scripts.

Keep changes focused and preserve the app's normal-user, opt-in automation
model. Do not introduce a service, helper, elevation requirement, or automatic
light control during installation.

## Pull requests and releases

Keep the `Verification` job name in `.github\workflows\verify.yml`; it is a
required check. Keep GitHub Actions pinned to full commit SHAs, with version
comments. Read [docs/RELEASING.md](docs/RELEASING.md) before changing release
or package identity behavior.

Do not commit credentials, local settings, or diagnostic logs. Review any
diagnostic data before sharing it because it may contain private machine,
process, or network details.
