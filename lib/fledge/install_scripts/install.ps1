# Installs @name@ on Windows from its releases at
# @releases@
#
# fledge build wrote this script. ".\install.ps1 -Help" says what it does, and
# which options it takes.

# PowerShell runs none of this until it has read the brace that ends the
# script, so a script that arrives in part does nothing. The first block hands
# the options to the second, and nothing here is set in the session that runs
# the script but its Path.
& { param($Options, $Install) $ErrorActionPreference = 'Stop'; & $Install @Options } $args {
[CmdletBinding(PositionalBinding = $false)]
param([string]$Version, [string]$InstallDir, [switch]$Help)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# Windows PowerShell spends most of a download's time on drawing its progress.
$ProgressPreference = 'SilentlyContinue'

$name = '@name@'
$releases = '@releases@'
# What each archive's name begins with. The platform follows it.
$archives = '@archives@'
# The platforms that the developer publishes the app for.
$platforms = '@platforms@' -split ' '
# Each command, with the program in the app's folder that it starts.
$programs = '@programs@' -split ' '
# The oldest build of Windows that the app runs on.
$oldestWindows = @windows@
# The key that has the person's environment, under HKEY_CURRENT_USER.
$environment = '@environment@'

function Say([string[]]$Lines) { $Lines | ForEach-Object { Write-Host $_ } }

# Ends the script with the reason. It throws, since exit would close the
# terminal of a person who runs the script with iex.
function Stop-Script([string[]]$Why) { throw ($Why -join [Environment]::NewLine) }

function Show-Help {
  Say @"
Installs $name, or upgrades it, from $releases

Usage: install.ps1 [-Version VERSION] [-InstallDir FOLDER]

Options:
  -Version VERSION    Install this version, such as 1.2.3, and not the newest
  -InstallDir FOLDER  Install into FOLDER, and not into
                      %LOCALAPPDATA%\Programs\$name
  -Help               Print this help

The script downloads the build for this computer, checks it against the
release's checksum, and unpacks it. It asks nothing, and needs no administrator.
It puts one folder on your user Path, the one that has the command.

To give it options when you run it from the internet:
  & ([scriptblock]::Create((irm $releases/latest/download/install.ps1))) -Version 1.2.3
"@
}

# $Text as one word of a PowerShell command.
function Get-Quoted([string]$Text) { "'" + $Text.Replace("'", "''") + "'" }

# What this computer's platform is called in a release. Windows tells a program
# that it emulates that the processor is the emulated one, and not here.
function Get-Platform {
  $machine = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
  $processor = [Microsoft.Win32.Registry]::GetValue($machine, 'PROCESSOR_ARCHITECTURE', $env:PROCESSOR_ARCHITECTURE)
  switch ($processor) {
    'AMD64' { 'x64-mingw-ucrt' }
    'ARM64' { 'aarch64-mingw-ucrt' }
    default { "$processor-mingw-ucrt" }
  }
}

# What a person calls $platform.
function Get-System {
  switch ($platform) {
    'x64-mingw-ucrt' { 'Windows on x64' }
    'aarch64-mingw-ucrt' { 'Windows on ARM64' }
    default { '32-bit Windows' }
  }
}

function Assert-Platform {
  if ($platforms -notcontains $platform) {
    Stop-Script "$name has no build for $system, which this computer has.", "It has builds for these platforms: $platforms"
  }
  $build = [Environment]::OSVersion.Version.Build
  if ($build -lt $oldestWindows) {
    Stop-Script "$name needs Windows 11, build $oldestWindows, or newer, and this computer has build $build."
  }
}

# Stops where the script would take the place of what it didn't put there.
function Assert-Folder {
  if (-not (Test-Path -LiteralPath $root)) { return }

  $first = ''
  if (Test-Path -LiteralPath $uninstaller) { $first = [IO.File]::ReadAllLines($uninstaller)[0] }
  if ($first -eq $origin) { return }
  if ($first) {
    Stop-Script "$root has another program in it: $($first.TrimStart('# '))", "To remove that one, run:", "  $(Get-Removal)",
      'To keep it, give the script another folder with -InstallDir.'
  }
  if (-not (Test-Path -LiteralPath $root -PathType Container) -or (Get-ChildItem -LiteralPath $root -Force)) {
    Stop-Script "$root is there already, and this script didn't put it there.", 'Give the script another folder with -InstallDir.'
  }
}

# The folder that the junction at $Path leads to, or nothing.
function Get-Target([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction Ignore
  if ($item -and $item.LinkType -eq 'Junction') { @($item.Target)[0] }
}

# Whether the server has $Address, which it then puts in $File. Stops when the
# answer is neither yes nor no.
function Save-File([string]$Address, [string]$File) {
  try {
    Invoke-WebRequest -UseBasicParsing -Uri $Address -OutFile $File -TimeoutSec 60
    return $true
  } catch {
    $response = $_.Exception | Select-Object -ExpandProperty Response -ErrorAction Ignore
    if ($response -and [int]$response.StatusCode -eq 404) { return $false }
    Stop-Script "The script couldn't download ${Address}: $($_.Exception.Message)", 'To try again, run the script again.'
  }
}

# The tag of the newest release, which GitHub redirects to.
function Get-NewestTag {
  Say "Looking for the newest release at $releases/latest"
  $problem = ''
  try {
    $response = (Invoke-WebRequest -UseBasicParsing -Method Head -Uri "$releases/latest" -TimeoutSec 60).BaseResponse
    # Windows PowerShell and PowerShell 7 have the address in different places.
    $address = if ($response.PSObject.Properties['ResponseUri']) { $response.ResponseUri } else { $response.RequestMessage.RequestUri }
    if ($address.AbsoluteUri -match '/releases/tag/(.+)$') { return $Matches[1] }
  } catch {
    $problem = ": $($_.Exception.Message)"
  }
  Stop-Script "The script found no release at $releases/latest$problem", "If this computer is online, $name may have no release yet."
}

# The release to install, with its tag and the SHA-256 that it has for the
# archive.
function Get-Release {
  # A release's tag has a v before the version, or doesn't.
  $tags = @(if ($Version) { "v$($Version -creplace '^v', '')", ($Version -creplace '^v', '') } else { Get-NewestTag })
  foreach ($tag in $tags) {
    # The tag becomes a part of addresses and of a folder's name.
    if ($tag -notmatch '^[A-Za-z0-9._+~%-][A-Za-z0-9._+~%/-]*$' -or $tag.Contains('..')) { Stop-Script "$tag can't be a version of $name." }
    $file = "$downloads\sha256"
    Say "Downloading $releases/download/$tag/$archive.sha256"
    if (-not (Save-File "$releases/download/$tag/$archive.sha256" $file)) { continue }
    if ([IO.File]::ReadAllText($file) -cmatch '^([0-9a-f]{64}) ') { return @{ Tag = $tag; Sum = $Matches[1] } }
    Stop-Script "What the script got from $releases/download/$tag/$archive.sha256 isn't a checksum.",
      "A proxy or a network's sign-in page may have answered in the release's place."
  }
  if ($Version) { Stop-Script "$name has no release $Version with a build for $system, which this computer has.", "Its releases are at $releases" }
  Stop-Script "The newest release of $name, $($tags[0]), has no build for $system, which this computer has.",
    "To install an earlier release, give the script its version with -Version. The releases are at $releases"
}

# Downloads the archive to $File, and stops unless it is the one that the
# release has a checksum for.
function Save-Archive($Release, [string]$File) {
  $address = "$releases/download/$($Release.Tag)/$archive"
  Say "Downloading $address"
  if (-not (Save-File $address $File)) { Stop-Script "The release has no file $archive.", "Its releases are at $releases" }
  $sha256 = [Security.Cryptography.SHA256]::Create()
  $stream = [IO.File]::OpenRead($File)
  try { $sum = [BitConverter]::ToString($sha256.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() } finally { $stream.Dispose() }
  if ($sum -ne $Release.Sum) {
    Stop-Script "The file that was downloaded isn't the one that the release has a checksum for, in $archive.sha256.",
      'The download may have been cut short. To try again, run the script again.'
  }
  Say "Its SHA-256 is the one in the release's $archive.sha256."
}

# Unpacks $File into the new folder $Folder, and stops unless the app is whole
# and its Ruby starts.
function Expand-App([string]$File, [string]$Folder) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  try { [IO.Compression.ZipFile]::ExtractToDirectory($File, $Folder) } catch {
    Stop-Script "The script couldn't unpack the app in ${root}: $($_.Exception.GetBaseException().Message)",
      ('If a path is too long, give the script a folder with a shorter one, such as -InstallDir C:\' + $name)
  }
  foreach ($command in $programs) {
    $word, $program = $command -split '='
    $file = "$Folder\$archives-$platform\$program.exe"
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Stop-Script "The release's $archive has no program named $program.exe." }
    # The folder is on the Path, so the program's file is the command.
    if ($word -ne $program) { Copy-Item -LiteralPath $file -Destination "$Folder\$archives-$platform\$word.exe" }
  }
  $trouble = Get-Trouble "$Folder\$archives-$platform"
  if ($trouble) { Stop-Script "$name doesn't start on this computer: $trouble" }
}

# What stops the Ruby of the app in $App from starting, or nothing. The person's
# settings for a Ruby of their own don't reach it.
function Get-Trouble([string]$App) {
  $ruby = "$App\ruby\bin\ruby.exe"
  if (-not (Test-Path -LiteralPath $ruby)) { return }

  $settings = $env:RUBYOPT, $env:RUBYLIB
  $ErrorActionPreference = 'Continue'
  try {
    $env:RUBYOPT = $env:RUBYLIB = $null
    $said = & $ruby -e 0 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { "$said(status $LASTEXITCODE)" }
  } catch {
    $_.Exception.Message
  } finally {
    $env:RUBYOPT, $env:RUBYLIB = $settings
  }
}

# What removes the app, which the script leaves in the app's folder. It has
# everything that it uses, since it runs without the rest of this script.
$uninstall = {
  param([string]$Name, [string]$Root, [string]$Environment)
  $ErrorActionPreference = 'Stop'
  $current = "$Root\current"
  $versions = [Management.Automation.WildcardPattern]::Escape($Root) + '\*\*\*.exe'
  foreach ($program in Get-ChildItem -Path $versions -ErrorAction Ignore) {
    try { [IO.File]::Open($program.FullName, 'Open', 'ReadWrite', 'None').Dispose() } catch {
      throw "$Name wasn't removed, because $($program.Name) is running. Close it, and run this again."
    }
  }
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Environment, $true)
  if ($key -and $key.GetValue('Path')) {
    $path = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    $kept = ($path -split ';' | Where-Object { $_ -ne $current }) -join ';'
    if ($kept -ne $path) { $key.SetValue('Path', $kept, $key.GetValueKind('Path')) }
  }
  $env:Path = ($env:Path -split ';' | Where-Object { $_ -ne $current }) -join ';'
  # This deletes the junction, and not the folder that it leads to.
  if (Test-Path -LiteralPath $current) { [IO.Directory]::Delete($current) }
  Remove-Item -LiteralPath $Root -Recurse -Force
  Write-Host "Removed $Name."
}

# The line that takes all of the app away. PowerShell has read the whole file,
# and closed it, before iex runs what was in it.
function Get-Removal { "iex (Get-Content -Raw -LiteralPath $(Get-Quoted $uninstaller))" }

# Writes the uninstaller. Windows PowerShell reads a file as UTF-8, which a
# folder's name can need, when it begins with a byte order mark.
function Save-Uninstaller {
  $values = $name, $root, $environment | ForEach-Object { Get-Quoted $_ }
  $text = "$origin`r`n& {$uninstall} $($values -join ' ')`r`n"
  [IO.File]::WriteAllText($uninstaller, $text, (New-Object Text.UTF8Encoding $true))
}

# Stops when a program of the version in $App runs, since its files would
# change under it. Something else, such as a virus scanner, can have a program
# open for a moment.
function Assert-NotRunning([string]$App) {
  foreach ($command in $programs) {
    $file = "$App\$(($command -split '=')[0]).exe"
    if (-not (Test-Path -LiteralPath $file)) { continue }
    for ($try = 1; $true; $try++) {
      try { [IO.File]::Open($file, 'Open', 'ReadWrite', 'None').Dispose(); break } catch {
        if ($try -eq 10) { Stop-Script "$(Split-Path -Leaf $file) is running. Close it, and run the script again." }
        Start-Sleep -Milliseconds 300
      }
    }
  }
}

# Windows PowerShell's New-Item takes a bracket in -Value, and not in -Path,
# for a wildcard's. PowerShell 7's takes -Value as it is written.
function New-Junction([string]$Path, [string]$To) {
  if ($PSVersionTable.PSVersion.Major -lt 6) { $To = [Management.Automation.WildcardPattern]::Escape($To) }
  New-Item -ItemType Junction -Path $Path -Value $To | Out-Null
}

# Has the folder on the Path lead to $App. The junction is made under another
# name first, so that what can fail does so while the old one is there.
function Set-Current([string]$App) {
  $new = "$App.current"
  New-Junction $new $App
  $old = Get-Target $current
  if ($old) { [IO.Directory]::Delete($current) }
  try { [IO.Directory]::Move($new, $current) } catch {
    if ($old) { New-Junction $current $old }
    throw
  }
}

# Puts $current first on the person's Path, in the registry and in this session.
# The value keeps its kind and its references, such as %USERPROFILE%.
function Add-ToPath {
  $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($environment)
  $path = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
  if (($path -split ';') -notcontains $current) {
    Say "Putting $current on your user Path"
    $kind = if ($path) { $key.GetValueKind('Path') } else { 'ExpandString' }
    $key.SetValue('Path', (@($current) + @($path | Where-Object { $_ })) -join ';', $kind)
    Send-Change
  }
  if (($env:Path -split ';') -contains $current) { return }

  $env:Path = "$current;$env:Path"
  Say '', "This terminal and each new one find $name. In a terminal that was open before, run the line for its shell:",
    "  `$env:Path = $(Get-Quoted "$current;") + `$env:Path", "  set `"Path=$current;%Path%`""
}

# Tells File Explorer that the environment changed, so that the terminals it
# starts have the new Path. Without it, they have it after the next sign-in.
function Send-Change {
  try {
    $send = '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(' +
      'IntPtr window, uint message, UIntPtr wParam, string lParam, uint flags, uint timeout, IntPtr result);'
    $user32 = Add-Type -Namespace FledgeInstall -Name User32 -MemberDefinition $send -PassThru
    [void]$user32::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [IntPtr]::Zero)
  } catch {
    Say 'Windows gives new terminals the Path after you sign out and in again.'
  }
}

# Says which other programs of a command's name there are, and which of them a
# new terminal finds first: it has the computer's Path, and then the person's.
function Show-Others {
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($environment)
  $folders = @([Environment]::GetEnvironmentVariable('Path', 'Machine'), $key.GetValue('Path'), $env:Path) -join ';' -split ';' |
    Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') } | Select-Object -Unique
  foreach ($command in $programs) {
    $word = ($command -split '=')[0]
    $found = @(foreach ($folder in $folders) {
      foreach ($extension in '.ps1', '.com', '.exe', '.bat', '.cmd') {
        if ([IO.File]::Exists("$folder\$word$extension")) { "$folder\$word$extension"; break }
      }
    })
    $other = $found | Where-Object { -not $_.StartsWith("$current\", 'OrdinalIgnoreCase') } | Select-Object -First 1
    if (-not $other) { continue }
    if ($found[0] -eq $other) { Say '', "Another $word is at $other, and a new terminal finds that one first. Remove the one you don't want." }
    else { Say '', "Another $word is at $other. A new terminal finds this one first." }
  }
}

function Install-App {
  $release = Get-Release
  $version = $release.Tag -replace '^v', ''
  $build = ($version -replace '[^A-Za-z0-9._+-]', '_') + '-' + $release.Sum.Substring(0, 8)
  $previous = Get-Target $current
  if ($previous -and (Split-Path -Leaf (Split-Path $previous)) -match "^$([regex]::Escape($build))(-\d+)?$" -and -not (Get-Trouble $previous)) {
    Say "$name $version, the build for $system, is installed already, in $root"
    return
  }

  Say "Installing $name $version for $system."
  $file = "$downloads\$archive"
  Save-Archive $release $file
  if ($previous) { Assert-NotRunning $previous }
  Say "Putting the app in $root"
  $folder = "$root\$build"
  for ($number = 2; Test-Path -LiteralPath $folder; $number++) { $folder = "$root\$build-$number" }
  $fresh = -not (Test-Path -LiteralPath $uninstaller)
  $made = -not (Test-Path -LiteralPath $root)
  try {
    [void][IO.Directory]::CreateDirectory($root)
    Save-Uninstaller
    Expand-App $file $folder
    Set-Current "$folder\$archives-$platform"
  } finally {
    if ((Get-Target $current) -ne "$folder\$archives-$platform") {
      Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction Ignore
      if ($fresh) { Remove-Item -LiteralPath $uninstaller -Force -ErrorAction Ignore }
      # Remove-Item asks before it removes a folder that still has something,
      # as when a file in it is held open.
      if ($made) { try { [IO.Directory]::Delete($root) } catch { Write-Verbose "$root stays" } }
    }
  }
  if ($previous) { Remove-Item -LiteralPath (Split-Path $previous) -Recurse -Force -ErrorAction Ignore }
  Say "Installed $name $version."
}

if ($Help) { Show-Help; return }

$installed = $false
$downloads = $null
try {
  if ($env:OS -ne 'Windows_NT') {
    Stop-Script 'This script is for Windows. On macOS and Linux, run this:', "  curl -fsSL $releases/latest/download/install.sh | sh"
  }
  $platform = Get-Platform
  $system = Get-System
  Assert-Platform
  $archive = "$archives-$platform.zip"

  if (-not $InstallDir -and -not $env:LOCALAPPDATA) {
    Stop-Script "LOCALAPPDATA isn't set, so the script can't tell where your folder is. Give it a folder with -InstallDir."
  }
  $root = if ($InstallDir) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir).TrimEnd('\') } else { "$env:LOCALAPPDATA\Programs\$name" }
  $current = "$root\current"
  $uninstaller = "$root\uninstall.ps1"
  $origin = "# $name, which install.ps1 installed from $releases"
  Assert-Folder
  $installed = [bool](Get-Target $current)

  $downloads = Join-Path ([IO.Path]::GetTempPath()) "$name-$([guid]::NewGuid())"
  [void][IO.Directory]::CreateDirectory($downloads)
  Install-App
  Add-ToPath
  Show-Others
  Say '', "To remove $name, run:", "  $(Get-Removal)"
} catch {
  $Host.UI.WriteErrorLine($_.Exception.Message)
  throw $(if ($installed) { "The $name that you had is still installed." } else { "$name wasn't installed." })
} finally {
  if ($downloads) { Remove-Item -LiteralPath $downloads -Recurse -Force -ErrorAction Ignore }
}
}
