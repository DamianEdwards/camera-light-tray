using System.Text.Json;
using CameraLightTray.App.Diagnostics;
using CameraLightTray.App.Platform;
using CameraLightTray.Core;

namespace CameraLightTray.Tests;

internal static class AppTriggerChecks
{
    internal static int Run()
    {
        int passed = 0;
        var now = new DateTimeOffset(2026, 11, 25, 0, 0, 0, TimeSpan.Zero);
        static void Assert(bool condition, string message)
        { if (!condition) throw new InvalidOperationException(message); }
        void Test(string name, Action test) { test(); Console.WriteLine("PASS " + name); passed++; }
        static Settings Load(string json) => JsonSerializer.Deserialize(json, AppJson.Default.Settings)!;
        static CameraApp App(string key, CameraStatus status) => new(key, key, status);
        MonitorSnapshot Snapshot(int ms, bool healthy, params CameraApp[] apps) =>
            new(1, 1, 1, now.AddMilliseconds(ms), healthy, "Synthetic", apps);
        bool Decide(AutomationDecision decision, Settings settings, int ms, params CameraApp[] apps) =>
            decision.Update(settings, Snapshot(ms, true, apps), ManualMode.Automatic, now.AddMilliseconds(ms));

        Test("any app is the default, and preferences saved with a selection keep filtering to it", () =>
        {
            Assert(new Settings().TriggerOnAnyApp && Load("{}").TriggerOnAnyApp, "Any app is not the default.");
            Assert(!Load("""{"apps":[{"key":"zoom","name":"Zoom","enabled":true}]}""").TriggerOnAnyApp,
                "A saved selection was widened to every app.");
            Assert(Load("""{"apps":[{"key":"zoom","name":"Zoom","enabled":false}]}""").TriggerOnAnyApp,
                "Apps that were listed but never selected blocked the default.");
            Assert(Load("""{"triggerOnAnyApp":true,"apps":[{"key":"zoom","name":"Zoom","enabled":true}]}""").TriggerOnAnyApp,
                "An explicit Any app choice was migrated away.");
            Assert(!Load("""{"triggerOnAnyApp":false}""").TriggerOnAnyApp, "An explicit Only specific apps choice was lost.");
        });
        Test("the trigger mode is persisted so clearing the last selected app cannot widen to every app", () =>
        {
            var legacy = Load("""{"apps":[{"key":"zoom","name":"Zoom","enabled":true}]}""");
            legacy.Apps[0] = legacy.Apps[0] with { Enabled = false };
            string json = JsonSerializer.Serialize(legacy, AppJson.Default.Settings);
            Assert(json.Contains("\"triggerOnAnyApp\":false") && !json.Contains("hasTriggerApps"), "The trigger mode was not saved explicitly: " + json);
            var reloaded = Load(json);
            Assert(!reloaded.TriggerOnAnyApp && !reloaded.HasTriggerApps, "An emptied selection became every app after reload.");
            Assert(Load(JsonSerializer.Serialize(new Settings(), AppJson.Default.Settings)).TriggerOnAnyApp, "The default did not round trip.");
        });
        Test("any app accepts every app, specific apps accept only enabled identities, and an empty selection accepts none", () =>
        {
            var any = new Settings { Apps = [new("zoom", "Zoom", false)] };
            Assert(any.HasTriggerApps && any.IsTriggerApp("anything") && any.IsTriggerApp("zoom"), "Any app rejected an app.");
            var specific = new Settings { TriggerOnAnyApp = false, Apps = [new("Zoom", "Zoom", true), new("teams", "Teams", false)] };
            Assert(specific.HasTriggerApps && specific.IsTriggerApp("zoom") && !specific.IsTriggerApp("teams") && !specific.IsTriggerApp("other"),
                "Specific apps matched the wrong identities.");
            Assert(!new Settings { TriggerOnAnyApp = false }.HasTriggerApps &&
                !new Settings { TriggerOnAnyApp = false, Apps = [new("zoom", "Zoom", false)] }.HasTriggerApps, "An empty selection means every app.");
        });
        Test("any app debounces and holds leave grace exactly like a selected app, with no list of apps", () =>
        {
            var settings = new Settings { AutomationEnabled = true, ActivationMilliseconds = 500, LeaveMilliseconds = 2500 };
            var decision = new AutomationDecision();
            Assert(!Decide(decision, settings, 0, App("zoom", CameraStatus.Active)), "Activation skipped the debounce.");
            Assert(!Decide(decision, settings, 499, App("zoom", CameraStatus.Active)), "Activation was early.");
            Assert(Decide(decision, settings, 500, App("zoom", CameraStatus.Active)), "An unselected app did not trigger.");
            Assert(Decide(decision, settings, 800, App("zoom", CameraStatus.Inactive), App("teams", CameraStatus.Active)), "A second app dropped the lights.");
            Assert(Decide(decision, settings, 1000, App("zoom", CameraStatus.Inactive), App("teams", CameraStatus.Inactive)), "Leave grace was skipped.");
            Assert(Decide(decision, settings, 3499, App("teams", CameraStatus.Inactive)), "Leave grace ended early.");
            Assert(!Decide(decision, settings, 3500, App("teams", CameraStatus.Inactive)), "Leave grace did not end.");
            Assert(!Decide(decision, settings, 3600), "An empty snapshot turned the lights on.");
        });
        Test("any app still treats unknown camera state conservatively and never turns on from idle apps", () =>
        {
            var settings = new Settings { AutomationEnabled = true, ActivationMilliseconds = 500, LeaveMilliseconds = 2500 };
            var decision = new AutomationDecision();
            Assert(!Decide(decision, settings, 0, App("zoom", CameraStatus.Inactive), App("teams", CameraStatus.Unknown)), "Unknown activated.");
            Decide(decision, settings, 1000, App("zoom", CameraStatus.Active));
            Assert(Decide(decision, settings, 1500, App("zoom", CameraStatus.Active)), "Active did not trigger.");
            Assert(Decide(decision, settings, 9000, App("zoom", CameraStatus.Unknown)), "Unknown released the lights.");
            Assert(Decide(decision, settings, 9100, App("zoom", CameraStatus.Inactive)), "Leave grace was skipped after unknown.");
            Assert(decision.Update(settings, Snapshot(20000, false, App("zoom", CameraStatus.Inactive)), ManualMode.Automatic,
                now.AddMilliseconds(20000)), "An unhealthy sensor released the lights.");
        });
        Test("switching modes takes effect immediately and keeps the saved selection for later", () =>
        {
            var settings = new Settings
            {
                AutomationEnabled = true, ActivationMilliseconds = 500, LeaveMilliseconds = 2500, TriggerOnAnyApp = false,
                Apps = [new("teams", "Teams", true), new("zoom", "Zoom", false)]
            };
            var decision = new AutomationDecision();
            Decide(decision, settings, 0, App("zoom", CameraStatus.Active));
            Assert(!Decide(decision, settings, 600, App("zoom", CameraStatus.Active)), "An unselected app triggered in specific mode.");
            settings.TriggerOnAnyApp = true;
            Decide(decision, settings, 700, App("zoom", CameraStatus.Active));
            Assert(Decide(decision, settings, 1200, App("zoom", CameraStatus.Active)), "Switching to any app did not take effect.");
            settings.TriggerOnAnyApp = false;
            Assert(Decide(decision, settings, 1300, App("zoom", CameraStatus.Active)), "Switching back released owned lights immediately.");
            Decide(decision, settings, 1400, App("teams", CameraStatus.Active));
            Assert(Decide(decision, settings, 4000, App("teams", CameraStatus.Active)), "The saved selection no longer holds the lights.");
            Assert(settings.Apps.Count == 2 && settings.Apps.Single(app => app.Enabled).Key == "teams", "Switching modes rewrote the selection.");
        });
        Test("only specific apps with nothing selected never triggers, even when apps are using the camera", () =>
        {
            var settings = new Settings { AutomationEnabled = true, ActivationMilliseconds = 500, TriggerOnAnyApp = false };
            var decision = new AutomationDecision();
            Assert(!Decide(decision, settings, 0, App("zoom", CameraStatus.Active)) && !Decide(decision, settings, 5000, App("zoom", CameraStatus.Active)),
                "An empty selection triggered lights.");
        });
        Test("activity status explains any app and only-specific-apps modes", () =>
        {
            var any = new Settings { AutomationEnabled = true };
            Assert(ActivityStatus.Evaluate(any, Snapshot(0, true, App("zoom", CameraStatus.Inactive)), ManualMode.Automatic, now).Code == "healthy-idle",
                "Any app idle status asks for trigger apps.");
            Assert(ActivityStatus.Evaluate(any, Snapshot(0, true, App("zoom", CameraStatus.Active)), ManualMode.Automatic, now) is
                { Code: "selected-camera-active", Title: "Camera in use" }, "Any app activity was not reported.");
            var none = new Settings { AutomationEnabled = true, TriggerOnAnyApp = false };
            Assert(ActivityStatus.Evaluate(none, Snapshot(0, true, App("zoom", CameraStatus.Active)), ManualMode.Automatic, now) is
                { Code: "no-trigger-apps", Title: "Choose trigger apps" }, "An empty selection was reported as ready.");
            var other = new Settings { AutomationEnabled = true, TriggerOnAnyApp = false, Apps = [new("teams", "Teams", true)] };
            Assert(ActivityStatus.Evaluate(other, Snapshot(0, true, App("zoom", CameraStatus.Active)), ManualMode.Automatic, now).Code == "healthy-idle",
                "An unselected app was reported as in use.");
        });
        Test("app version text is parsed from the stamped informational version", () =>
        {
            Assert(AppInfo.Parse(null) is { Version: "Unknown", Commit: null }, "A missing version was not handled.");
            Assert(AppInfo.Parse("0.1.0") is { Version: "0.1.0", Commit: null }, "A plain version gained a commit.");
            Assert(AppInfo.Parse("0.1.0+6AEBFF941674c349742f80bcad826272e0fd4e36") is { Version: "0.1.0", Commit: "6aebff9" },
                "The source commit was not shortened.");
            Assert(AppInfo.Parse("0.2.0-preview.1+abcdef1") is { Version: "0.2.0-preview.1", Commit: "abcdef1" }, "A prerelease version was changed.");
            Assert(AppInfo.Parse("0.1.0+local.build") is { Version: "0.1.0", Commit: null } &&
                AppInfo.Parse("0.1.0+abc") is { Commit: null }, "Other build metadata was shown as a commit.");
        });
        return passed;
    }
}
