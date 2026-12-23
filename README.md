# Camera Light Tray

A Windows tray app: turn selected Elgato lights on when **any app uses a
camera** (or only the apps you choose), then restore the states this app
changed. Written in C#
targeting **.NET 11**, with **Microsoft UI Reactor / WinUI 3**, published as a
signed **Windows x64 and ARM64 Native AOT** MSIX bundle. The Windows App SDK is a
**shared framework dependency** (the Windows App Runtime), not bundled with the
app. No .NET runtime installation is needed.

<img width="311" height="531" alt="image" src="https://github.com/user-attachments/assets/d93a5fa8-80f6-4592-88fe-745740b8c860" />

This is not yet a production camera-activity detector. Read the limitations
below before using it unattended. Automation, login startup and newly discovered
lights are all opt-in; automation changes no light until you turn it on.
Background monitoring uses camera
activity metadata only and needs **no elevation or installed helper**.
An explicit local camera preview is available for verification; it never
records images, audio or video. The app sends no telemetry.

## Install

Releases are published as [GitHub Releases](https://github.com/DamianEdwards/camera-light-tray/releases)
only; there is no Microsoft Store listing. Windows 11 (build 22621 or later),
x64 or ARM64, is supported.

1. Install the Microsoft-signed **Windows App Runtime 2.x**, version **2.5.1 or
   later**, once. The framework identity is `Microsoft.WindowsAppRuntime.2`:

   ```powershell
   winget install Microsoft.WindowsAppRuntime.2
   ```

   Or see [Windows App SDK downloads](https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads).
   WinApp SDK 1.x is not sufficient. The runtime is not bundled with the app.
2. Download `CameraLightTray-<version>.msixbundle` from the
   [latest release](https://github.com/DamianEdwards/camera-light-tray/releases/latest)
   and open it. Windows installs the right architecture. If step 1 was skipped,
   installation fails because the framework dependency is missing. Preview
   releases are marked as such and are never "latest".
3. Start **Camera Light Tray** from the Start menu and run it as yourself,
   **not as administrator**. The tray flyout shows the current camera and
   automation state. Open the cog for full settings; detailed monitor health is
   under Diagnostics.

Every release asset is signed or attested by this repository's release
workflow, and each release is immutable once published:

| Asset | Purpose |
|---|---|
| `CameraLightTray-<version>.msixbundle` | Signed x64 + ARM64 app package |
| `CameraLightTray-<version>-symbols.zip` | Native symbols (PDBs) for crash analysis; not needed to run |
| `SHA256SUMS` | SHA-256 of the other assets |
| `release.json` | Version, source commit, workflow run and signing identity |

To verify a download, use the [GitHub CLI](https://cli.github.com/):

```powershell
gh release verify v<version> --repo DamianEdwards/camera-light-tray
gh release verify-asset v<version> .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
gh attestation verify .\CameraLightTray-<version>.msixbundle --repo DamianEdwards/camera-light-tray
```

To update, open the newer `.msixbundle`; settings are kept. The app does not
update itself. To uninstall, use **Settings > Apps > Installed apps**; this also
removes the app's settings and logs. The Windows App Runtime can stay installed.

Earlier spike builds were portable ZIPs that could register an optional
LocalService helper. That helper no longer exists. If you installed it, remove
the leftovers from an elevated PowerShell:

```powershell
sc.exe stop CameraLightTrayMonitor
sc.exe delete CameraLightTrayMonitor
Remove-Item "$env:ProgramFiles\CameraLightTray" -Recurse -Force
```

Settings from the portable build (`%LOCALAPPDATA%\CameraLightTray`) are not
migrated into the packaged app.

## What works in the spike

- Normal-user tray UI with friendly app names, an **Any app** default or per-app
  selections, and camera
  status; saved choices survive process restarts. Packaged apps use package
  family plus executable identity, desktop apps use full executable paths.
- Windows Media Foundation **Sensor Activity Monitor** reports identify
  streaming processes and their actual camera devices, including an already
  active Windows Camera session. Select all cameras or a subset. Activity
  aggregates across the apps that can trigger (any app by default) and the
  selected cameras; activation debounce defaults
  to 500ms and leave grace to 2500ms.
- Sensor subscriptions, process identities and camera inventory have independent
  workers. A process-owner query failure makes attribution unknown and retries
  after two seconds without stopping the native camera subscription or losing
  reports received in the meantime. Slow camera enumeration cannot stall process
  identities. Actual native failures and resume require fresh observations.
- Empty or partial notifications are not a camera-off signal: a reported camera
  keeps its state until Windows reports it again, and updates for another
  camera do not erase existing activity. Windows lists only cameras that have a
  client, but a subscription's first callback can be incomplete, so a monitored
  camera is unknown until callbacks have settled for two seconds; one still
  unreported then has no client and counts as idle. Background verification
  starts a replacement after a minute while the primary keeps handling
  start/stop events. Only a complete, safely attributed baseline can be
  promoted, and never while the primary attributes a stream to a camera the
  replacement has not reported; cutover is atomic, rejects older
  transitions/retired callbacks and preserves debounce/grace continuity.
  Replacement warm-up/failure does not create a scheduled monitoring gap.
  Unknown continues to hold owned lights.
- A compact **Studio tray flyout** with original product illustrations, distinct
  on/off/unknown states, independent Auto switches, power controls, brightness
  and color-temperature sliders. A cog opens the full settings window.
  The flyout anchors to the tray icon, stays within the monitor work area,
  and dismisses on Escape or loss of activation. Tray selection opens it in
  the foreground, toggles an active popup off, or brings a stranded background
  popup forward rather than mistaking visibility for foreground activation.
- **General / Appearance** selects **System**, **Light** or **Dark** for both
  the flyout and settings. System is the default for new and existing
  preferences and follows Windows app-color changes without restarting.
  The popup sizes to its content instead of leaving a fixed empty band.
- Separate Automation, Apps, Cameras, Lights, General, Diagnostics and About
  settings. **Apps** defaults to **Any app**: there is nothing to select, and
  any app using a monitored camera triggers your lights. **Only specific apps**
  limits triggers to the apps you pick. Its suggestions
  prioritize saved selections, active clients, installed packages declaring
  webcam capability, and known communications apps such as Teams and Signal.
  Search or show all running processes for other apps. Suggestions are not
  proof of permission, and never select an app automatically. Switching modes
  keeps your saved selection. A configuration saved before Any app existed
  keeps filtering to the apps it had selected.
- **About** shows the app version, source commit, package identity (when
  installed), runtime and links to GitHub Releases and issues. The app does not
  update itself; download newer versions from GitHub Releases.
- Settings use fixed-width content constraints and centered row controls.
  Everyday controls are visible sections, not expanding regions; technical
  monitor, connection and identity details live in Diagnostics.
  The navigation subtree is cached independently of background state updates,
  so monitoring/readback refreshes do not reset native hover states.
- Explicit shared-read-only local preview, with camera selection and physical
  light-state readback. The preview selector and automation camera filter are
  independent. Preview is under Cameras and stops on leaving that page,
  closing the settings window, or exit.
- Explicit LAN-interface selection, mDNS `_elg._tcp.local` discovery, read-only
  connection diagnostics and manual IPv4 configuration for port 9123.
  Discovery joins the standard IPv4 multicast group on UDP 5353 using the
  selected interface; it does not depend on devices honoring unicast-response
  requests to an ephemeral port. Results and errors appear beside discovery.
- Classic HTTP Elgato Key Light / Key Light Air control. Brightness and color
  temperature are preserved. TLS-advertising models are visibly unsupported.
- Light requests run independently with bounded concurrency and timeouts.
  Healthy states are checked at most once per second; failures back off
  from two to thirty seconds. Release or endpoint changes bypass the previous
  retry delay. Separate readbacks keep one offline device from hiding another.
  Failed reachability triggers read-only rediscovery at most every thirty
  seconds on the explicitly selected interface. Stable discovered identities
  update DHCP endpoints without losing original-state ownership.
- Camera monitoring, optional app details/icons, reachability checks and
  lighting control have separate workers. A stalled shell thumbnail or one
  malformed light response cannot permanently stop automation. Ownership
  writes remain serialized and journaled before physical changes.
- Previous-state restoration, persistent crash-recovery intent, external-change
  ownership relinquishment, pause, manual-on and manual-off/release.
  Disabling automation, or choosing Only specific apps with none selected,
  releases owned changes even while the sensor is unavailable.
- Manual power/brightness/temperature edits serialize with automation and
  preserve fields you did not change. The light enters a per-light manual
  override, so automatic activation will not fight your edit. **Resume auto**
  explicitly returns control; completing an automatic activation also ends
  the override. Manual edits are not rolled back when a call ends. Failed or
  lost acknowledgments retain recovery intent, and displayed confirmed edits
  require matching device readback. Temperature controls use Kelvin, converted
  to the classic firmware's 143–344 mired range.
- Slider edits coalesce for 250ms and run in the background without an applying
  message or popup layout changes. Keyboard adjustments retain focus; replacing
  an in-flight edit does not mark the light unreachable. Product-panel tint and
  intensity follow confirmed light readbacks, not pending slider requests.

## First run

After [installing](#install) and starting the app:

1. In **Apps**, leave **Any app** selected (the default), or choose **Only
   specific apps** and select apps such as Windows Camera, Teams or Signal.
   In **Cameras**, choose All cameras or select specific trigger cameras.
   The built-in preview always triggers. With Only specific apps, other apps
   must be selected, and no selection does **not** enable every app.
   Any app also covers apps that open a camera briefly in the background; the
   activation debounce ignores blips shorter than 500ms, and Only specific apps
   avoids the rest.
   In **Lights**, choose your physical LAN interface, discover lights, test
   connections (read only), and select the lights to automate.
2. In **Automation** (or the tray flyout), explicitly enable automation. Open a
   camera in a trigger app: the selected lights should turn on after debounce
   and restore their previous state after capture stops plus leave grace.

For a visible verification, use **Cameras / Local camera preview**, choose the same camera,
and press **Start preview**. The built-in preview automatically triggers selected
lights when automation is enabled and the preview camera is monitored; there is
no need to select `CameraLightTray.exe` under Apps, even with Only specific apps. This uses actual sensor reports
for the currently running process, independent of its executable path. Moving
the app or running it from source does not require reselecting its preview.
Other desktop app identities still include their full executable path.
Camera access must be allowed in Windows privacy settings. A failed or
unavailable camera reports an explicit preview error; it never starts recording.

If monitoring or networking fails temporarily, leave the app running: the
status explains the failure and recovery is automatic. No reinstall
or elevation is required. A selected camera that is unavailable remains
unknown. A camera no app is using is idle even if Windows has never reported
it. Manually entered IP addresses
are fixed endpoints; use mDNS discovery for automatic DHCP endpoint updates.

Click the tray icon for quick light controls; the cog opens full settings.
Clicking the icon again hides the active popup. Activating another window
hides it automatically; a tray click that itself transfers focus does not
immediately reopen the popup it just dismissed.
To launch directly into settings from a development or published payload
build, use `CameraLightTray.exe --settings`.
Unknown/unreachable power is never depicted as off, and stale readings disable
physical controls. Newly discovered lights remain opted out until selected.
Closing the settings window hides it; right-click the tray icon to pause/resume or exit.
Only one copy runs at a time. Launching the app again (from Start, a shortcut,
or the executable) brings the running copy forward instead: settings if they
are open, otherwise the light controls. `--settings` opens settings in the
running copy, and a sign-in launch never starts a second one.
Windows can refuse to give a launch focus, for example when a background
program starts the app. The light controls then can't stay open, so the
launch opens settings instead (possibly behind your current window, with a
flashing taskbar button) rather than showing nothing.
**Start at login** is off by default. In the installed app it is a Windows
startup task, so it also appears under **Settings > Apps > Startup**. If you turn
it off there, or policy disables it, the setting explains that and cannot
override it. Unpackaged development builds
use the current user's Run registration instead. Login launches the UI hidden
and never invokes UAC.

### Local diagnostic logs

The UI writes local `ILogger` diagnostic files under its storage folder:
`logs\camera-light-tray-yyyy-MM-dd-0001.log` inside the installed app's
`%LOCALAPPDATA%\Packages\DamianEdwards.CameraLightTray_<hash>\LocalState\Data`
(or `%LOCALAPPDATA%\CameraLightTray` for an unpackaged development build).
With `--data-dir`, logs go under that directory's `logs` subfolder instead.
Uninstalling the app removes its package folder, including the logs.

Logs are UTF-8 text with UTC timestamps, severity, category, process/thread IDs,
operation scopes, structured fields and exception details. Files roll at **UTC
midnight** or **5 MiB**, whichever comes first. At most **20 files / 100 MiB**
are retained, with a **14-day age limit**; cleanup runs when opening/rotating a
log. Restarts append rather than overwrite. Only this provider's named files
are removed. Records larger than 64 KiB are explicitly marked as truncated.

Logging uses a bounded background queue, not disk writes on the UI or native
camera callback thread. Normal shutdown drains the queue. A full queue or
failed file write surfaces a diagnostic warning in the UI; loss counts and
write recovery are recorded once writing succeeds. A forced kill/power loss
can lose queued entries.

The logs cover startup/shutdown, settings changes, preview, discovery and
connection errors, sensor report changes/retries/one-minute renewal, process
catalog and slow camera-enumeration timing, lighting decisions, manual changes,
write acknowledgments/readback changes and ownership/restoration. Unchanged
polls are not logged. Sensor heartbeat summaries are recorded every 30 seconds.
Activity transitions include a reason such as `healthy-idle`, `sensor-unhealthy`,
`snapshot-unavailable` or `snapshot-stale`, along with snapshot/callback/catalog
ages, source epoch and the current monitoring operation. This distinguishes
a four-second freshness timeout from a genuine sensor-health change.
Tray logs also record icon selection, popup visibility/foreground state,
focus-loss dismissal, denied foreground activation and the settings fallback.

Verification logs identify the primary and candidate generations, warm-up,
atomic handover, retirement and failed replacements. An incomplete replacement
times out after 30 seconds and retries after 30 seconds without stopping the
primary. Quiet callbacks alone do not mean failure: the API has no documented
periodic heartbeat. If neither full direct reports nor a successful independent
verification confirms baselines for five minutes, confidence becomes unknown
rather than claiming health indefinitely. Fresh, safely attributed positive
activity may still activate lights while another camera's baseline is uncertain.
Process identities expire after four seconds; camera inventory expires after
15 seconds or immediately on a reported query failure. These outages do not
retire subscriptions. Resume discards pre-sleep subscriptions and in-flight
identity/inventory results.

Logs stay local and are **not uploaded**. Camera/device/interface identities are
represented by stable short hashes; process IDs, friendly light names and
exception messages may still contain private machine or network details.
Review/redact logs before sharing, and do not attach them to a public issue
without checking their contents.

### Why an MSIX with a shared runtime?

The MSIX gives a signed, per-user install with clean uninstall, a Windows
startup task and a stable package identity, without an elevated installer. The
Windows App Runtime is a separate Microsoft-serviced framework package that the
bundle depends on (`PackageDependency` `Microsoft.WindowsAppRuntime.2`,
minimum 2.5.1), which keeps the bundle small and lets Windows service the
runtime. Native AOT removes the need for a .NET runtime. Releases are GitHub
Releases only; no Store submission workflow is provided.

## Development and isolated worktrees

Use the SDK in `global.json` (currently a .NET 11 prerelease), Visual Studio
C++ x64 build tools, and Windows SDK 10.0.26100.0 or later for Native AOT.
The shared Windows App Runtime prerequisite is needed to launch the UI,
not for the pure-core tests.

For everyday use, run the root script from PowerShell:

```powershell
.\run.ps1                      # Build and launch using dotnet run (Release)
.\run.ps1 -NoBuild             # dotnet run --no-build; requires an existing Release build
.\run.ps1 -Published           # Publish Native AOT, then launch the published executable
.\run.ps1 -Published -NoBuild  # Launch the existing published executable without dotnet/build/restore
```

The script works in Windows PowerShell 5.1 and PowerShell 7, including when
called from another directory. It checks Windows x64, the SDK selected by
`global.json` when needed, and the shared Windows App Runtime registration.
Publishing also checks Visual Studio C++ x64 tools and the Windows SDK. It
does not install prerequisites, elevate or enable automation.
Normal launches use your saved preferences. An existing app using the default
storage folder is detected by its exclusive instance lock and is left running.

The repo enables .NET's artifacts layout through `UseArtifactsOutput` in
`Directory.Build.props`. The app's Release x64 build is under
`artifacts\bin\CameraLightTray.App\release_win-x64`, and publish output is under
`artifacts\publish\CameraLightTray.App\release_win-x64`. Intermediate files are
under `artifacts\obj\<project>`. `run.ps1` uses the SDK's default publish location
without an output override, preserving the executable path across updates.
`-Published -NoBuild` needs only the OS
and shared Windows App Runtime, not the .NET SDK or C++ tools. Both `-NoBuild`
modes fail if their required output is missing; they never fall back to building.
Development mode stays attached to `dotnet run` until the app exits; published
mode returns after starting the executable. Exit through the tray menu before
rebuilding an already running app. The built-in preview triggers automatically
from either location.

For isolated or synthetic runs and verification, use the underlying commands:

```powershell
.\tools\verify.ps1 -NativeTests
dotnet run --project src\CameraLightTray.App -c Release -- --isolated --data-dir .\artifacts\dev-data
dotnet run --project src\CameraLightTray.App -c Release -- --isolated --demo --data-dir .\artifacts\demo-data
.\tools\package.ps1 -Version 0.1.13
.\tools\smoke.ps1 -Executable .\artifacts\payload\win-x64\CameraLightTray.exe
```

`tools\package.ps1` publishes x64 and ARM64 Native AOT payloads (ARM64 needs the
Visual Studio ARM64 C++ build tools; use `-Architecture x64` to skip it), builds
a per-architecture MSIX, bundles them into `artifacts\release\CameraLightTray-<version>.msixbundle`,
writes `CameraLightTray-<version>-symbols.zip` beside it and validates the
result with `tools\test-package.ps1`. Local bundles use the development identity
`CameraLightTray.Development` and are **unsigned**, so they cannot be installed
as-is; the release workflow supplies the real identity and signs. To exercise
package identity locally, turn on Developer Mode, install the shared runtime
(see [Install](#install)), unpack the x64 `.msix` with `makeappx unpack` and run
`.\tools\smoke-test-package.ps1 -Layout <unpacked folder>`. Package icons are
generated by `npm ci && npm run generate` in `tools`.

On a Windows 11 desktop, the native test executable also supports a real,
normal-user metadata-only recovery check:

```powershell
.\artifacts\native-tests\CameraLightTray.Tests.exe --sensor-recovery-check .\artifacts\sensor-recovery-result.txt
Get-Content .\artifacts\sensor-recovery-result.txt
```

It injects a transient process-owner lookup error after native monitor start,
then requires automatic disposal/recreation and two fresh healthy sensor and
own-process identity snapshots. It does not open a camera, change a light,
install a helper, or request elevation. Windows Server is not a supported
platform for the sensor API, so this check is separate from hosted CI.

The built-in preview is a runtime-only trigger: it does not add an executable
path to saved app selections or enable automation. Main automation/pause settings,
trigger-camera filters, selected lights, debounce, leave grace, and conservative
unknown-state handling still apply. Another app instance is not implicitly enabled
merely because it uses the same name or executable path.

`--isolated` requires a separate data directory, disables login
registration, and starts automation off even if that directory previously
enabled it. It uses normal-user sensor metadata; use `--demo` for
fully synthetic camera/light behavior with **no** camera access,
network discovery or physical light writes. Demo and smoke modes also require
an explicit data directory. Use a different directory per worktree; a file
lock prevents concurrent instances from sharing one directory.

The unattended smoke run opens a non-activating native Reactor window, invokes
real native controls against synthetic camera/lights, checks activation and
restoration, exercises the Studio flyout, manual sliders/power and settings cog,
exports synthetic client-area screenshots, and exits. Demo flyouts remain visible
when deactivated to support background inspection; normal flyouts dismiss.
It never changes startup or contacts hardware. Under package identity it also
checks package-local data, the disabled startup task and package enumeration.
`tools\get-windows-app-runtime.ps1` only inspects the resolved runtime
package; it does not install it. CI registers that Microsoft-signed shared
framework **only on its disposable hosted runner** before the UI smoke.

Build and publish sequentially (their intermediate directories are shared).
Packaging recreates `artifacts\payload`, `artifacts\symbols`, `artifacts\msix`
and `artifacts\release` on every run. Do not build from or modify a reference checkout.

Native light artwork is original SVG, not downloaded product photography.
The classic Key Light uses a wide panel, ball mount and desk clamp; the original
Key Light Air uses a square panel and weighted base. Unknown product metadata
uses neutral generic artwork. Saved product names survive custom display names.
The checked-in `.ico` files provide multiple sizes for caption, taskbar and
light/dark system-tray themes. `node tools\generate-light-art.mjs` regenerates
the on/off/unknown variants from the original SVG source shapes.

## Camera source and honest uncertainty

The active UI source is
[`MFCreateSensorActivityMonitor`](https://learn.microsoft.com/windows/win32/api/mfidl/nf-mfidl-mfcreatesensoractivitymonitor)
and `IMFSensorActivitiesReportCallback`. Windows supplies current sensor reports,
device symbolic links, streaming flags, client PIDs and report times. Each
successful per-camera report replaces that camera's previous state; a partial
notification does not clear other cameras. Windows omits cameras without a
client rather than reporting them idle, and the first callback of a
subscription can omit even a streaming camera, so cameras it has not reported
count as idle only after two seconds of callbacks. State is not reconstructed
from guessed start/stop events or stale registry values. Process identities
are scoped to the current Windows user/session and checked against creation
time to reject PID reuse. Already-streaming clients can be identified at
startup. Native callbacks update state immediately; periodic process/device
refreshes and UI snapshots do not require continuous camera-frame events.

Local verification covered a Logitech Brio with Windows Camera and the app's
shared preview, and two classic Elgato lights on a routed LAN with source-bound
HTTP. It does not certify every driver, virtual camera, direct-driver capture
path or app combination. Only capture activity represented by Windows' sensor
monitor is supported; test the actual combination before relying on automation.

The registry webcam ConsentStore is **not a live sensor** and is not read as
one. Stale registry values never become an inactive state.

Safeguards:

- The normal-user sensor begins unknown until a valid report arrives. Errors,
  unavailable selected cameras, unattributable streaming clients, PID/time
  mismatches, resume and stale/missing snapshots hold demand rather than
  treating uncertainty as camera-off. Positively identified other-user/session
  clients are excluded. Inaccessible unrelated idle processes do not poison
  the source; an unresolved streaming client relevant to this session does.
- The app holds its last automation demand on unhealthy/missing sensor data.
- A fresh healthy snapshot with no matching running process can establish
  absence. Any active trigger app (every app in Any app mode, otherwise any
  selected app) requests light-on; any trigger app in an unknown state blocks
  automatic release. Changing the mode or selection is a normal-user preference.
- Pause, disabling automation, explicit manual-off/release, and exit are user
  overrides that attempt to restore **only owned** previous states even when
  sensor state is unknown.
- Light ownership is best-effort, not a device-side transaction: the API has no
  compare-and-swap. We re-read before restoring and relinquish ownership after
  any differing on/brightness/temperature value. An external edit to precisely
  the same values cannot be detected. Recovery intent is saved before writes;
  failed restoration remains available for a later attempt.
- No VPN settings/routes are changed. Requests disable proxies and redirects
  and source-bind to a dynamically re-resolved address on the selected physical
  LAN interface. Routed LAN subnets (including lights advertised through a
  local mDNS reflector) are supported without requiring the light to share
  the PC's subnet. No request silently switches to the VPN/default interface.
  Interface disappearance is an explicit error. IPv6 and TLS Elgato transports
  are not implemented.

## Security boundary and local data

The app runs as the current user with no elevation, service or helper. The
package declares `runFullTrust` (Windows App SDK desktop app), `webcam` (the
explicit local preview) and the restricted `packageQuery` capability (listing
installed packages that declare webcam access, to suggest apps). It declares no
other capabilities. Same-user processes
are the same trust boundary as this user's preferences.

Per-user preferences, the light recovery journal and logs live in the package's
local data folder, `%LOCALAPPDATA%\Packages\DamianEdwards.CameraLightTray_<hash>\LocalState\Data`,
when installed from the MSIX, or `%LOCALAPPDATA%\CameraLightTray` for an
unpackaged development build (or `--data-dir`). Runtime app identities, light
addresses and preferences are local data: do not upload them, raw traces,
camera usage history or hardware-specific diagnostics to the public repository.
Tests use only synthetic identities and documentation-only IP ranges.

## Repository and automation

`src\CameraLightTray.Core` contains testable sensor state, automation, storage,
source-bound HTTP and mDNS. `src\CameraLightTray.App` is the Reactor tray UI and
normal-user orchestration. `packaging` holds the MSIX manifest and logo assets,
and `tools` the build, package, verification and release scripts.

Pull request and `main` verification (`.github\workflows\verify.yml`, one job
named **Verification**) builds the solution, runs the managed and Native AOT
synthetic test harness and release-tooling tests, publishes the x64 and ARM64
Native AOT payloads, builds and validates the unsigned MSIX bundle, runs the
isolated native UI smoke against the x64 payload and launches the packaged app
under package identity. None of this contacts hardware, so camera and light
behavior still needs a manual acceptance run. CodeQL runs on `main` and weekly,
and Dependabot proposes NuGet, .NET SDK, GitHub Actions and npm updates.

Releases are cut by the manually dispatched **Release** workflow and are
documented in [docs/RELEASING.md](docs/RELEASING.md): the version is chosen
from the highest published release, the job requires approval on the `release`
environment, signs with Azure Artifact Signing over OIDC, attests every asset,
stages a draft, re-verifies the downloaded assets and publishes an immutable
release.
