# Delivery of the console on Windows: runs the console probe
# (test/fixtures/console) in a console of its own, as a person runs an
# app in a console window, and ends it as they would:
#
#   interrupt  Ctrl-C, which GenerateConsoleCtrlEvent sends to every
#              process on the console, as the console does when a person
#              types it. Ruby's C runtime turns it into SIGINT, and Ruby
#              raises Interrupt; uncaught, it runs ensure clauses and
#              at_exit hooks, and ends by SIGINT, which on Windows is
#              exit code 3. Once with the console's code page UTF-8 (65001)
#              and once with 437, the default of an English Windows
#              console: the probe's line outside ASCII must appear on the
#              console as written, and Ruby must see the code page as
#              its locale's, and keep UTF-8 as its default external
#              encoding, as ruby.exe does on Windows since Ruby 3.0.
#
#   close      Closing the console's window. Windows sends CTRL_CLOSE_EVENT to
#              every program on a console its window closes, and a program
#              with no handler of its own is ended at once, with the status
#              STATUS_CONTROL_C_EXIT (0xC000013A), before any ensure clause
#              or at_exit hook runs. GitHub's runners would not close a
#              console window from a script, but
#              ClosePseudoConsole
#              does the same to a program on a pseudoconsole, as Windows
#              Terminal does when a tab closes.
#
# A terminal session, as a person at the keyboard has it, for the tests that
# need a program to read keys (-Terminal): the program runs on a
# pseudoconsole that is also its standard input, output and error, as it is
# in Windows Terminal; waits until what the console shows matches -Ready;
# types -Keys; waits for the program to end; and writes everything the
# console showed, without the control sequences it obeys, to -Shown. The
# program's status must be 0.
#
#   deliver-console.ps1 -Terminal PROGRAM,ARGUMENT... -Ready REGEX -Keys TEXT -Shown FILE
#
# And a windowed app started from a console, as a person types
# its name into one: like rubyw.exe, it gets no console, and the console
# does not wait for it.
#
#   deliver-console.ps1 -Archive Console-x64-mingw-ucrt.zip -Windowed "Hello Window-x64-mingw-ucrt.zip"
#   deliver-console.ps1 -Reference RUBY.EXE,MAIN_RB -WindowedReference RUBYW.EXE,WINDOWED_MAIN_RB
#
# With -Reference, it runs the probe's own main.rb with ruby.exe, and
# windowed_app's main.rb with rubyw.exe, and expects exactly the same;
# test/integration/built_app_test.rb runs both forms, the built apps'
# and the test's Ruby's. The launcher calls nothing that changes how the
# console's events reach Ruby: Ruby's DLL, which it loads, sets up its
# own handling as it does in ruby.exe.
#
# Its files go in RUNNER_TEMP, or, off GitHub's runners, in the system's
# temporary folder. -Inner is how the script runs itself in a new
# console; it is not for callers. PowerShell's variables ignore case, so
# no variable here shares a parameter's name: assigning to it would
# convert the value to the parameter's type.

param(
  [string[]] $Terminal,
  [string] $Ready,
  [string] $Keys,
  [string] $Shown,
  [string] $Archive,
  [string] $Windowed,
  [string[]] $Reference,
  [string[]] $WindowedReference,
  [string] $Inner,
  [string] $Work
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Expand-Archive draws a progress bar for each file it unpacks, which cost
# 51 seconds for 3,077 files against 15 without it, in a job nobody watches.
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

Add-Type -Namespace Fledge -Name Console -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct Coord { public short X; public short Y; }
[StructLayout(LayoutKind.Sequential)]
public struct Rect { public short Left; public short Top; public short Right; public short Bottom; }
[StructLayout(LayoutKind.Sequential)]
public struct BufferInfo { public Coord Size; public Coord Cursor; public ushort Attributes; public Rect Window; public Coord MaximumWindow; }

[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleCP(uint codePage);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleOutputCP(uint codePage);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleCtrlHandler(IntPtr handler, bool add);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GenerateConsoleCtrlEvent(uint ctrlEvent, uint processGroupId);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GetConsoleScreenBufferInfo(IntPtr output, out BufferInfo info);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool ReadConsoleOutputCharacterW(IntPtr output, System.Text.StringBuilder text, uint length, Coord start, out uint read);

// The text of every row of this process's console, one line each.
public static string[] Screen() {
  IntPtr output = CreateFileW("CONOUT$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
  BufferInfo info;
  if (!GetConsoleScreenBufferInfo(output, out info)) throw new System.ComponentModel.Win32Exception();
  var rows = new string[info.Cursor.Y + 1];
  for (short y = 0; y <= info.Cursor.Y; y++) {
    var text = new System.Text.StringBuilder(info.Size.X);
    uint read;
    var start = new Coord { X = 0, Y = y };
    ReadConsoleOutputCharacterW(output, text, (uint)info.Size.X, start, out read);
    rows[y] = text.ToString(0, (int)read).TrimEnd();
  }
  return rows;
}
'@

# A pseudoconsole (ConPTY), the console Windows Terminal and OpenSSH give a
# program, which a script can close: ClosePseudoConsole ends it as a person
# closing its window does.
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
namespace Fledge { public static class PseudoConsole {
  [StructLayout(LayoutKind.Sequential)] public struct Coord { public short X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct StartupInfo {
    public int cb; public IntPtr lpReserved, lpDesktop, lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
  [StructLayout(LayoutKind.Sequential)] public struct StartupInfoEx { public StartupInfo StartupInfo; public IntPtr lpAttributeList; }
  [StructLayout(LayoutKind.Sequential)] public struct ProcessInfo { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool CreatePipe(out IntPtr r, out IntPtr w, IntPtr a, int size);
  [DllImport("kernel32.dll")] static extern int CreatePseudoConsole(Coord size, IntPtr input, IntPtr output, uint flags, out IntPtr pc);
  [DllImport("kernel32.dll")] static extern void ClosePseudoConsole(IntPtr pc);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool InitializeProcThreadAttributeList(IntPtr l, int n, int f, ref IntPtr size);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool UpdateProcThreadAttribute(IntPtr l, uint f, IntPtr a, IntPtr v, IntPtr s, IntPtr p, IntPtr r);
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref StartupInfoEx si, out ProcessInfo pi);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool ReadFile(IntPtr h, byte[] b, int n, out int read, IntPtr o);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool WriteFile(IntPtr h, byte[] b, int n, out int written, IntPtr o);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
  [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
  [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);

  public static IntPtr Pc, Process, OutRead, InWrite;
  static readonly MemoryStream shown = new MemoryStream();
  static Thread drain;
  // Starts a program on a new pseudoconsole; returns its process id.
  public static int Start(string commandLine, string dir) { return Start(commandLine, dir, false); }
  // With ownHandles, the program's standard input, output and error are the
  // pseudoconsole (STARTF_USESTDHANDLES with no handles given); without it,
  // the program gets this process's own, and only its console is the
  // pseudoconsole's.
  public static int Start(string commandLine, string dir, bool ownHandles) {
    IntPtr inRead, inWrite, outRead, outWrite;
    CreatePipe(out inRead, out inWrite, IntPtr.Zero, 0);
    CreatePipe(out outRead, out outWrite, IntPtr.Zero, 0);
    if (CreatePseudoConsole(new Coord { X = 120, Y = 30 }, inRead, outWrite, 0, out Pc) != 0) throw new Exception("CreatePseudoConsole");
    CloseHandle(inRead); CloseHandle(outWrite);
    OutRead = outRead; InWrite = inWrite;
    drain = new Thread(() => { var b = new byte[4096]; int n; while (ReadFile(outRead, b, b.Length, out n, IntPtr.Zero) && n > 0) lock (shown) shown.Write(b, 0, n); });
    drain.IsBackground = true; drain.Start();
    IntPtr size = IntPtr.Zero;
    InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
    var si = new StartupInfoEx(); si.StartupInfo.cb = Marshal.SizeOf(typeof(StartupInfoEx));
    if (ownHandles) si.StartupInfo.dwFlags = 0x100;
    si.lpAttributeList = Marshal.AllocHGlobal(size);
    if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, ref size)) throw new Exception("Initialize");
    if (!UpdateProcThreadAttribute(si.lpAttributeList, 0, (IntPtr)0x20016, Pc, (IntPtr)IntPtr.Size, IntPtr.Zero, IntPtr.Zero)) throw new Exception("Update");
    ProcessInfo pi;
    if (!CreateProcessW(null, commandLine, IntPtr.Zero, IntPtr.Zero, false, 0x80000, IntPtr.Zero, dir, ref si, out pi))
      throw new System.ComponentModel.Win32Exception();
    Process = pi.hProcess;
    return pi.dwProcessId;
  }
  public static void Close() { ClosePseudoConsole(Pc); }
  // Types the text, as UTF-8, into the pseudoconsole.
  public static void Write(string text) {
    var bytes = Encoding.UTF8.GetBytes(text); int written;
    if (!WriteFile(InWrite, bytes, bytes.Length, out written, IntPtr.Zero)) throw new System.ComponentModel.Win32Exception();
  }
  // Everything the pseudoconsole has shown so far.
  public static string Shown() { lock (shown) return Encoding.UTF8.GetString(shown.ToArray()); }
  // Closes the pseudoconsole, which ends its output, and waits for the rest of it.
  public static void Finish() { ClosePseudoConsole(Pc); drain.Join(10000); }
  // Waits for the program to end; returns its exit code, or -1 if it did not.
  public static long Await(int seconds) {
    if (WaitForSingleObject(Process, (uint)(seconds * 1000)) != 0) return -1;
    uint code; GetExitCodeProcess(Process, out code); return code;
  }
  public static void Kill() { TerminateProcess(Process, 99); }
} }
'@

function Fail([string] $message) {
  Write-Host "::error::Delivery (console): $message"
  exit 1
}

function Expect([string] $Label, $Actual, $Expected) {
  if ($Actual -cne $Expected) { Fail "$Label is '$Actual', not '$Expected'" }
  Write-Host "ok: $Label is $Expected"
}

# Waits up to 30 seconds for $Test to be true.
function Await([scriptblock] $Test) {
  for ($tick = 0; $tick -lt 300; $tick++) {
    if (& $Test) { return $true }
    Start-Sleep -Milliseconds 100
  }
  return $false
}

function Quote([string] $argument) { "`"$argument`"" }

# The program and the arguments before the log, from a state file the
# outer run wrote.
function Read-Command([string] $work) {
  Get-Content -LiteralPath (Join-Path $work 'command.txt') -Encoding utf8
}

# Runs a program on a pseudoconsole as a person at the keyboard has it, and
# writes what the console showed.
if ($Terminal) {
  # The sequences a console obeys, which include the program's path (as its
  # window title), and fall between a program's lines in no fixed order.
  function Plain([string] $text) { [regex]::Replace($text, '\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)', '') }
  $saved = $env:PATH
  $system = $env:SystemRoot
  $env:PATH = "$system\System32;$system;$system\System32\Wbem"
  [void][Fledge.PseudoConsole]::Start((@($Terminal | ForEach-Object { Quote $_ }) -join ' '), $system, $true)
  $env:PATH = $saved
  if (-not (Await { (Plain ([Fledge.PseudoConsole]::Shown())) -match $Ready })) {
    [Fledge.PseudoConsole]::Kill()
    [Fledge.PseudoConsole]::Finish()
    Fail "the program never showed text matching $Ready, only: $(Plain ([Fledge.PseudoConsole]::Shown()))"
  }
  [Fledge.PseudoConsole]::Write($Keys)
  $status = [Fledge.PseudoConsole]::Await(30)
  if ($status -ne 0) {
    [Fledge.PseudoConsole]::Kill()
    [Fledge.PseudoConsole]::Finish()
    Fail "the program's exit status is $status, not 0"
  }
  [Fledge.PseudoConsole]::Finish()
  [IO.File]::WriteAllText($Shown, (Plain ([Fledge.PseudoConsole]::Shown())), [Text.UTF8Encoding]::new($false))
  exit 0
}

# Inside the new console: sets its code page, starts the probe on it with
# a PATH of only Windows' own folders, ends it as the scenario says, and
# writes what happened for the outer run to read.
if ($Inner) {
  $scenario, $codePage = $Inner -split ':'
  # Whatever fails in here, the outer run reads why.
  trap {
    Set-Content -LiteralPath (Join-Path $Work "$scenario-$codePage.result") -Value "failed: $_"
    exit 1
  }
  [void][Fledge.Console]::SetConsoleCP([uint32]$codePage)
  [void][Fledge.Console]::SetConsoleOutputCP([uint32]$codePage)
  # A process started in a new process group ignores Ctrl-C, and so does
  # every process it starts (SetConsoleCtrlHandler's documentation), which
  # a program Explorer starts does not; the probe starts as Explorer's
  # would, however this script was started.
  [void][Fledge.Console]::SetConsoleCtrlHandler([IntPtr]::Zero, $false)
  $command = @(Read-Command $Work)
  $log = Join-Path $Work "$scenario-$codePage.log"
  $system = $env:SystemRoot
  $env:PATH = "$system\System32;$system;$system\System32\Wbem"
  $arguments = @($command | Select-Object -Skip 1 | ForEach-Object { Quote $_ }) + (Quote $log)
  $probe = Start-Process -FilePath $command[0] -ArgumentList $arguments -NoNewWindow -PassThru -WorkingDirectory $system
  $null = $probe.Handle
  if (-not (Await { (Test-Path -LiteralPath $log) -and (Get-Content -LiteralPath $log) -contains 'ready' })) {
    Set-Content -LiteralPath (Join-Path $Work "$scenario-$codePage.result") -Value 'never ready'
    $probe.Kill()
    exit 1
  }
  if ($scenario -eq 'interrupt') {
    # This console's Ctrl-C, ignored by this process, which the probe
    # did not inherit, having started before.
    [void][Fledge.Console]::SetConsoleCtrlHandler([IntPtr]::Zero, $true)
    if (-not [Fledge.Console]::GenerateConsoleCtrlEvent(0, 0)) { throw [ComponentModel.Win32Exception]::new() }
  }
  if (-not $probe.WaitForExit(30000)) {
    Set-Content -LiteralPath (Join-Path $Work "$scenario-$codePage.result") -Value 'did not end'
    $probe.Kill()
    exit 1
  }
  $screen = [Fledge.Console]::Screen()
  Set-Content -LiteralPath (Join-Path $Work "$scenario-$codePage.screen") -Value $screen -Encoding utf8
  Set-Content -LiteralPath (Join-Path $Work "$scenario-$codePage.result") -Value $probe.ExitCode
  exit 0
}

$work = Join-Path $(if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }) "console-$PID"
New-Item -ItemType Directory -Force $work | Out-Null

if ($Reference) {
  $label = 'ruby.exe main.rb'
  $command = @((Resolve-Path -LiteralPath $Reference[0]).Path, (Resolve-Path -LiteralPath $Reference[1]).Path)
} else {
  $label = 'the built app'
  $Archive = (Resolve-Path -LiteralPath $Archive).Path
  $name = [IO.Path]::GetFileNameWithoutExtension($Archive)
  Expand-Archive -LiteralPath $Archive -DestinationPath (Join-Path $work 'apps')
  $command = @(Join-Path (Join-Path (Join-Path $work 'apps') $name) "$($name -replace '-(?:x64|aarch64)-mingw-ucrt$', '').exe")
}
Set-Content -LiteralPath (Join-Path $work 'command.txt') -Value $command -Encoding utf8

# Runs the probe in a new console, which Start-Process opens for a
# console program, as Explorer does, and returns the inner run's process.
function Start-Inner([string] $scenario, [string] $codePage) {
  $shell = (Get-Process -Id $PID).Path
  Start-Process -FilePath $shell -PassThru -ArgumentList '-NoProfile', '-File', (Quote $PSCommandPath),
    '-Inner', "${scenario}:$codePage", '-Work', (Quote $work)
}

function Record([string] $scenario, [string] $codePage) {
  (Get-Content -LiteralPath (Join-Path $work "$scenario-$codePage.log") -Encoding utf8) -join "`n"
}

foreach ($codePage in @('65001', '437')) {
  $console = Start-Inner 'interrupt' $codePage
  if (-not $console.WaitForExit(90000)) { Fail "$label's console did not finish (interrupt, code page $codePage)" }
  $result = Get-Content -LiteralPath (Join-Path $work "interrupt-$codePage.result") -ErrorAction SilentlyContinue
  if ($console.ExitCode -ne 0) { Fail "$label, interrupted on code page ${codePage}: $result" }
  Expect "$label's exit status on Ctrl-C (code page $codePage)" $result '3'
  Expect "what $label recorded on Ctrl-C (code page $codePage)" (Record 'interrupt' $codePage) `
    "locale CP$codePage`nexternal UTF-8`nready`nensure ran (Interrupt: )`nat_exit ran"
  $screen = Get-Content -LiteralPath (Join-Path $work "interrupt-$codePage.screen") -Encoding utf8
  Expect "the line $label printed, on the console (code page $codePage)" ($screen | Where-Object { $_ -like 'caf*' } | Select-Object -First 1) "caf$([char]0xE9) $([char]0x2713)"
}

# Closes a pseudoconsole with the program on it, as closing a console
# window does: the program ends at once, with STATUS_CONTROL_C_EXIT,
# without running ensure clauses or at_exit hooks.
$closeLog = Join-Path $work 'close.log'
$closePath = $env:PATH
$system = $env:SystemRoot
$env:PATH = "$system\System32;$system;$system\System32\Wbem"
$closeLine = (@($command | ForEach-Object { Quote $_ }) + (Quote $closeLog)) -join ' '
[void][Fledge.PseudoConsole]::Start($closeLine, $system)
$env:PATH = $closePath
if (-not (Await { (Test-Path -LiteralPath $closeLog) -and (Get-Content -LiteralPath $closeLog) -contains 'ready' })) {
  [Fledge.PseudoConsole]::Kill()
  Fail "$label never became ready on a pseudoconsole"
}
[Fledge.PseudoConsole]::Close()
Expect "$label's exit status when its console is closed" ([Fledge.PseudoConsole]::Await(30)) 3221225786
$recorded = Get-Content -LiteralPath $closeLog -Encoding utf8
Expect "when $label was closed, what it recorded" (($recorded | Select-Object -Skip 1) -join "`n") "external UTF-8`nready"
if ($recorded[0] -cnotmatch '^locale CP\d+$') { Fail "$label's locale on a pseudoconsole is '$($recorded[0])'" }

# A windowed app, typed into a console: PowerShell starts it and goes
# on, as it does rubyw.exe, and the app has no console.
if ($WindowedReference) {
  $windowedLabel = 'rubyw.exe main.rb'
  $windowedCommand = @((Resolve-Path -LiteralPath $WindowedReference[0]).Path, (Resolve-Path -LiteralPath $WindowedReference[1]).Path)
} elseif ($Windowed) {
  $windowedLabel = 'the built windowed app'
  $Windowed = (Resolve-Path -LiteralPath $Windowed).Path
  $name = [IO.Path]::GetFileNameWithoutExtension($Windowed)
  Expand-Archive -LiteralPath $Windowed -DestinationPath (Join-Path $work 'windowed')
  $windowedCommand = @(Join-Path (Join-Path (Join-Path $work 'windowed') $name) "$($name -replace '-(?:x64|aarch64)-mingw-ucrt$', '').exe")
}
if ($Windowed -or $WindowedReference) {
  $report = Join-Path $work 'windowed report.json'
  $clock = [Diagnostics.Stopwatch]::StartNew()
  & $windowedCommand[0] @($windowedCommand | Select-Object -Skip 1) $report 4
  $returned = $clock.Elapsed.TotalSeconds
  if ($returned -ge 1.5) { Fail "the console waited $returned seconds for $windowedLabel, which lives for 2" }
  Write-Host "ok: the console went on after $([math]::Round($returned, 2)) seconds"
  if (-not (Await { Test-Path -LiteralPath $report })) { Fail "$windowedLabel never wrote its report" }
  Start-Sleep -Seconds 3
  $facts = Get-Content -LiteralPath $report -Raw | ConvertFrom-Json
  Expect "whether $windowedLabel had a console" $facts.console $false
}

Write-Host "Delivered: Ctrl-C ends $label as it ends ruby.exe, on both code pages, and so does closing its console"
