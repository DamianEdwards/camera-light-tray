using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO.Pipes;
using System.Text;
using CameraLightTray.App.Platform;
using Microsoft.Extensions.Logging.Abstractions;

namespace CameraLightTray.Tests;

internal static class SingleInstanceChecks
{
    internal static int Run()
    {
        int passed = 0;
        static void Assert(bool condition, string message)
        { if (!condition) throw new InvalidOperationException(message); }
        void Test(string name, Action test)
        {
            var clock = Stopwatch.StartNew();
            test();
            Console.WriteLine($"PASS {name} ({clock.ElapsedMilliseconds}ms)");
            passed++;
        }
        string root = Path.Combine(Path.GetTempPath(), "camera-light-tray-instance-" + Guid.NewGuid().ToString("N"));
        string first = Directory.CreateDirectory(Path.Combine(root, "first")).FullName;
        string second = Directory.CreateDirectory(Path.Combine(root, "second")).FullName;
        var timeout = TimeSpan.FromSeconds(3);
        try
        {
            Test("only one process can hold a data directory, and the lock frees on exit", () =>
            {
                using (var held = SingleInstance.TryLock(first))
                {
                    Assert(held is not null, "An unused data directory could not be locked.");
                    Assert(SingleInstance.TryLock(first) is null, "A second instance locked a data directory in use.");
                    using var other = SingleInstance.TryLock(second);
                    Assert(other is not null, "A lock on one data directory blocked another.");
                }
                using var again = SingleInstance.TryLock(first);
                Assert(again is not null, "A released data directory could not be locked again.");
            });
            Test("launch channels are scoped to the data directory regardless of spelling", () =>
            {
                string name = SingleInstance.PipeName(first);
                Assert(name == SingleInstance.PipeName(first.ToUpperInvariant() + Path.DirectorySeparatorChar) &&
                    name == SingleInstance.PipeName(Path.Combine(first, "..", "first")), "Equivalent paths used different channels.");
                Assert(name != SingleInstance.PipeName(second), "Different data directories shared a channel.");
            });
            Test("a later launch hands its request to the running instance", () =>
            {
                var received = new ConcurrentQueue<LaunchRequest>();
                using (SingleInstance.Listen(first, request => { received.Enqueue(request); return true; }, NullLogger.Instance))
                {
                    Assert(SingleInstance.TrySend(first, LaunchRequest.Show, timeout), "The running instance did not accept a launch.");
                    Assert(SingleInstance.TrySend(first, LaunchRequest.Settings, timeout), "The running instance did not accept a second launch.");
                    Assert(!SingleInstance.TrySend(second, LaunchRequest.Show, TimeSpan.FromMilliseconds(200)), "Another data directory answered.");
                }
                Assert(received.SequenceEqual([LaunchRequest.Show, LaunchRequest.Settings]), "Launch requests were lost or reordered.");
            });
            Test("an exiting instance refuses launches so they can retry, and a stopped one does not answer", () =>
            {
                using (SingleInstance.Listen(first, _ => false, NullLogger.Instance))
                    Assert(!SingleInstance.TrySend(first, LaunchRequest.Show, timeout), "A refusing instance reported success.");
                var clock = Stopwatch.StartNew();
                Assert(!SingleInstance.TrySend(first, LaunchRequest.Show, TimeSpan.FromMilliseconds(300)), "A stopped listener still answered.");
                Assert(clock.Elapsed < TimeSpan.FromSeconds(2), $"An unanswered launch waited {clock.ElapsedMilliseconds}ms.");
            });
            Test("malformed or stalled clients are rejected without blocking later launches", () =>
            {
                var received = new ConcurrentQueue<LaunchRequest>();
                using (SingleInstance.Listen(first, request => { received.Enqueue(request); return true; }, NullLogger.Instance))
                {
                    Assert(Raw(first, "exit\n") == "invalid\n", "An unknown request was accepted.");
                    Assert(Raw(first, new string('x', 64)) is not "ok\n", "An oversized request was accepted.");
                    using (var stalled = new NamedPipeClientStream(".", SingleInstance.PipeName(first), PipeDirection.InOut, PipeOptions.CurrentUserOnly))
                    {
                        stalled.Connect(timeout);
                        // A connected client that never writes must not hold the channel for long.
                        Assert(SingleInstance.TrySend(first, LaunchRequest.Show, TimeSpan.FromSeconds(5)), "A stalled client blocked a later launch.");
                    }
                    Assert(received.SequenceEqual([LaunchRequest.Show]), "A rejected request reached the handler.");
                }
            });
        }
        finally { Directory.Delete(root, true); }
        return passed;

        static string Raw(string directory, string request)
        {
            using var client = new NamedPipeClientStream(".", SingleInstance.PipeName(directory), PipeDirection.InOut, PipeOptions.CurrentUserOnly);
            client.Connect(3000);
            var reply = new StringBuilder();
            var buffer = new byte[64];
            try
            {
                // The listener may reject an oversized request and disconnect before the write completes.
                client.Write(Encoding.ASCII.GetBytes(request));
                for (int read; (read = client.Read(buffer)) > 0;)
                {
                    reply.Append(Encoding.ASCII.GetString(buffer, 0, read));
                    if (reply.ToString().EndsWith('\n')) break;
                }
            }
            catch (IOException) { }
            return reply.ToString();
        }
    }
}
