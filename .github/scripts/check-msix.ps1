# Checks windowed_app's MSIX packages: builds test/fixtures/windowed_app
# with the runtime in RUNTIMES (bundle exec rake runtime, or one CI
# built) unsigned, signed with --sign, and signed through --sign-command
# with signtool, each signed one with a test certificate made for this
# run in the current user's store, whose subject is the fixture's msix
# publisher; writes the unsigned and the --sign app folders again with
# Fledge's own writer; has deliver-msix.ps1 check each signed package
# beside an unsigned one; and removes the certificate again.
#
# On a contributor's Windows computer, with no administrator, it checks
# what each package holds, and that Windows refuses them, the signed ones
# because their certificate is trusted nowhere (deliver-msix.ps1
# -UntrustedOnly). Windows takes a sideloaded package only when its
# certificate is trusted machine-wide, which needs an administrator; the
# current user's TrustedPeople store is not enough (0x800B0109). With
# -Install, as an administrator, as CI's Windows legs run it, it then
# trusts the certificate, installs each package, runs the app from it,
# and removes it.
#
#   pwsh -NoProfile -File .github/scripts/check-msix.ps1 [-Runtimes tmp/runtime] [-Work tmp/msix-check] [-Install]
#
# Run it from the repository's root, after bundle install. It needs the
# Windows SDK's MakeAppx and signtool, which mise.toml's
# http:windows-sdk-buildtools puts on PATH.

param(
  [string] $Runtimes = 'tmp/runtime',
  [string] $Work = 'tmp/msix-check',
  [switch] $Install
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string] $message) {
  Write-Host "::error::MSIX check: $message"
  exit 1
}

$platform = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64-mingw-ucrt' } else { 'x64-mingw-ucrt' }
$Work = [IO.Path]::GetFullPath($Work)
Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $Work | Out-Null
$env:FLEDGE_RUNTIME_DIR = [IO.Path]::GetFullPath($Runtimes)
# The runtime is this checkout's build, which no release lists.
$env:FLEDGE_RUNTIME_DIR_UNCHECKED = '1'

$made = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Fledge Test Signing' `
  -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(1)
$certificate = Join-Path $Work 'certificate.cer'
Export-Certificate -Cert $made -FilePath $certificate | Out-Null
Write-Host "Made Fledge Test Signing, $($made.Thumbprint), in Cert:\CurrentUser\My"

try {
  bundle exec ruby -I lib exe/fledge build -o (Join-Path $Work 'dist') test/fixtures/windowed_app
  if ($LASTEXITCODE -ne 0) { Fail 'the unsigned build failed' }
  bundle exec ruby -I lib exe/fledge build --sign $made.Thumbprint -o (Join-Path $Work 'signed') test/fixtures/windowed_app
  if ($LASTEXITCODE -ne 0) { Fail 'the signed build failed' }

  # The same certificate through a developer's own command, here
  # signtool, as a developer runs a cloud signer's tool. An environment
  # variable carries the command whole, where bundle, a .bat file, would
  # split a --sign-command at the spaces of its quoted path. The require
  # is in the script, since a -r on ruby's command line loads fledge, and
  # so a default gem's newest version, before bundler/setup from RUBYOPT
  # can hold it to the Gemfile.lock's.
  $signtool = bundle exec ruby -I lib -e 'require %(fledge); print Fledge::Nsis.host_path(Fledge::WindowsSigning.signtool(ENV))'
  if ($LASTEXITCODE -ne 0) { Fail 'found no signtool' }
  $env:FLEDGE_SIGN_COMMAND = "`"$signtool`" sign /sha1 $($made.Thumbprint) /fd sha256 /tr http://timestamp.digicert.com /td sha256 %1"
  try {
    bundle exec ruby -I lib exe/fledge build -o (Join-Path $Work 'command') test/fixtures/windowed_app
    if ($LASTEXITCODE -ne 0) { Fail 'the build signed through a signing command failed' }
  } finally {
    Remove-Item Env:FLEDGE_SIGN_COMMAND
  }

  # The same two app folders, written by Fledge's own writer, which
  # writes a package on macOS and Linux (Fledge::Msix::Package). The
  # signed one is signed as --sign signs.
  foreach ($built in 'dist', 'signed') {
    $sign = @(if ($built -eq 'signed') { $made.Thumbprint })
    bundle exec ruby -I lib .github/scripts/msix-own.rb test/fixtures/windowed_app `
      (Join-Path $Work "$built/Hello Window-$platform") (Join-Path $Work "own-$built/Hello Window-$platform.msix") @sign
    if ($LASTEXITCODE -ne 0) { Fail "Fledge's writer wrote no package from $built" }
  }

  # deliver-msix.ps1 takes the certificate out of TrustedPeople as it
  # ends, so its next run sees a Windows that trusts it nowhere.
  $trust = @(if (-not $Install) { '-UntrustedOnly' })
  foreach ($pair in @('dist', 'signed'), @('dist', 'command'), @('own-dist', 'own-signed')) {
    $unsigned, $signed = $pair
    pwsh -NoProfile -File (Join-Path $PSScriptRoot 'deliver-msix.ps1') `
      -Package (Join-Path $Work "$unsigned/Hello Window-$platform.msix") `
      -Signed (Join-Path $Work "$signed/Hello Window-$platform.msix") `
      -Certificate $certificate -Work $Work @trust
    if ($LASTEXITCODE -ne 0) { Fail "the package in $unsigned, or the one in $signed, is not as it should be" }
  }
} finally {
  Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($made.Thumbprint)" -ErrorAction SilentlyContinue
}

if ($Install) {
  Write-Host 'Checked: the MSIX packages built, hold what they should, are refused until their certificate is trusted, and install, run, and leave'
} else {
  Write-Host 'Checked: the MSIX packages built, hold what they should, and are refused where Windows should refuse them'
}
