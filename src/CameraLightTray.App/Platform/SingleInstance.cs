using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Logging;
using Microsoft.Win32.SafeHandles;

namespace CameraLightTray.App.Platform;

internal enum LaunchRequest { Show, Settings }

// One process owns each data directory. A later launch asks that process to come forward instead of starting.
internal static partial class SingleInstance
{
    private const int MaxLine = 32;
    private const string Ok = "ok", Busy = "busy", Invalid = "invalid";

    // Null when another process holds the lock.
    internal static FileStream? TryLock(string directory)
    {
        try
        {
            return new FileStream(Path.Combine(directory, "instance.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        }
        catch (IOException ex) when ((ex.HResult & 0xFFFF) is 32 or 33) // Sharing or lock violation.
        {
            return null;
        }
    }

    // Scoped to the Windows session and data directory, so isolated runs never answer each other.
    internal static string PipeName(string directory)
    {
        string path = Path.TrimEndingDirectorySeparator(Path.GetFullPath(directory)).ToUpperInvariant();
        using var self = Process.GetCurrentProcess();
        return $"CameraLightTray-{self.SessionId}-{Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path)))[..32]}";
    }

    // True when the running instance accepted the request; false if none answered or it is shutting down.
    internal static bool TrySend(string directory, LaunchRequest request, TimeSpan timeout)
    {
        try
        {
            using var client = new NamedPipeClientStream(".", PipeName(directory), PipeDirection.InOut,
                PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            client.Connect(timeout);
            // A user-started launch may take the foreground; hand that right to the instance it is redirecting to.
            if (GetNamedPipeServerProcessId(client.SafePipeHandle, out uint processId)) AllowSetForegroundWindow(processId);
            using var cancel = new CancellationTokenSource(timeout);
            client.WriteAsync(Encoding.ASCII.GetBytes(Name(request) + "\n"), cancel.Token).AsTask().GetAwaiter().GetResult();
            return ReadLineAsync(client, cancel.Token).GetAwaiter().GetResult() == Ok;
        }
        catch (Exception ex) when (ex is TimeoutException or IOException or UnauthorizedAccessException or OperationCanceledException)
        {
            return false;
        }
    }

    // The handler runs on a background thread and returns false to refuse the request (for example while exiting).
    internal static IDisposable Listen(string directory, Func<LaunchRequest, bool> handler, ILogger log) =>
        new Listener(PipeName(directory), handler, log);

    private static string Name(LaunchRequest request) => request == LaunchRequest.Settings ? "settings" : "show";

    private static LaunchRequest? Parse(string? line) => line switch
    {
        "show" => LaunchRequest.Show,
        "settings" => LaunchRequest.Settings,
        _ => null
    };

    private static async Task<string?> ReadLineAsync(Stream stream, CancellationToken cancel)
    {
        var buffer = new byte[MaxLine];
        for (int length = 0; length < buffer.Length; length++)
        {
            if (await stream.ReadAsync(buffer.AsMemory(length, 1), cancel) == 0) return null;
            if (buffer[length] == '\n') return Encoding.ASCII.GetString(buffer, 0, length);
        }
        return null;
    }

    private sealed class Listener : IDisposable
    {
        private readonly CancellationTokenSource _stop = new();
        private readonly Task _loop;

        internal Listener(string name, Func<LaunchRequest, bool> handler, ILogger log) =>
            _loop = Task.Run(() => ServeAsync(name, handler, log, _stop.Token));

        private static async Task ServeAsync(string name, Func<LaunchRequest, bool> handler, ILogger log, CancellationToken stop)
        {
            while (!stop.IsCancellationRequested)
            {
                NamedPipeServerStream server;
                try
                {
                    // Small buffers let replies complete without waiting for a misbehaving client to read.
                    server = new(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                        PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly | PipeOptions.FirstPipeInstance, 256, 256);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    log.LogWarning(ex, "Launch requests cannot be received; retrying");
                    if (!await DelayAsync(TimeSpan.FromSeconds(5), stop)) return;
                    continue;
                }
                await using (server)
                {
                    while (true)
                    {
                        try
                        {
                            await server.WaitForConnectionAsync(stop);
                            await AnswerAsync(server, handler, log, stop);
                        }
                        catch (OperationCanceledException) when (stop.IsCancellationRequested) { return; }
                        catch (Exception ex)
                        {
                            // A client that disconnects, misbehaves or stalls must not stop later launches from being answered.
                            log.LogWarning(ex, "Launch request failed");
                        }
                        try { server.Disconnect(); }
                        catch (Exception ex) when (ex is IOException or InvalidOperationException)
                        {
                            log.LogWarning(ex, "Launch channel reset");
                            break;
                        }
                    }
                }
                if (!await DelayAsync(TimeSpan.FromMilliseconds(250), stop)) return;
            }
        }

        private static async Task AnswerAsync(NamedPipeServerStream server, Func<LaunchRequest, bool> handler, ILogger log, CancellationToken stop)
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
            timeout.CancelAfter(TimeSpan.FromSeconds(2));
            var request = Parse(await ReadLineAsync(server, timeout.Token));
            string reply = request is not { } value ? Invalid : handler(value) ? Ok : Busy;
            log.LogInformation("Launch request received; request={Request}, reply={Reply}", request?.ToString() ?? "invalid", reply);
            await server.WriteAsync(Encoding.ASCII.GetBytes(reply + "\n"), timeout.Token);
            // Disconnecting discards unread data, so wait for the client to close after reading the reply.
            if (await server.ReadAsync(new byte[1], timeout.Token) != 0) throw new InvalidDataException("Unexpected data after a launch request.");
        }

        private static async Task<bool> DelayAsync(TimeSpan delay, CancellationToken stop)
        {
            try { await Task.Delay(delay, stop); return true; }
            catch (OperationCanceledException) { return false; }
        }

        public void Dispose()
        {
            _stop.Cancel();
            try { _loop.Wait(TimeSpan.FromSeconds(2)); }
            catch (AggregateException) { }
            _stop.Dispose();
        }
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint processId);

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AllowSetForegroundWindow(uint processId);
}
