# Defines what a delivery script on Windows asks to learn the Ruby an app
# runs on, which the app prints as RUBY_VERSION, so that the script expects
# the Ruby of the runtime the app was built on and not a version written
# into it. app-ruby.sh is its counterpart:
#
#   . (Join-Path $PSScriptRoot 'app-ruby.ps1')
#   Get-AppRubyVersion $root
#
# Get-AppRubyVersion takes the app's folder, the one that holds ruby\lib\ruby,
# and returns MAJOR.MINOR.TEENY from the one rbconfig.rb in
# ruby\lib\ruby\ABI\ARCH, which is how Ruby builds RUBY_VERSION, so a preview
# of 4.1.0 returns 4.1.0. Get-RbconfigRubyVersion returns it from the text of
# an rbconfig.rb, for a script that reads one out of a package. A fault
# ends the script with an error that GitHub shows.
#
# Nothing here may need Ruby.

function Get-RbconfigRubyVersion([string] $Rbconfig, [string] $Label) {
  $version = foreach ($part in 'MAJOR', 'MINOR', 'TEENY') {
    $match = [regex]::Match($Rbconfig, "(?m)^\s*CONFIG\[`"$part`"\] = `"(\d+)`"")
    if (-not $match.Success) {
      Write-Host "::error::app-ruby.ps1: $Label has no $part"
      exit 1
    }
    $match.Groups[1].Value
  }
  $version -join '.'
}

function Get-AppRubyVersion([string] $Root) {
  $library = Join-Path $Root 'ruby\lib\ruby'
  $found = @()
  if (Test-Path -LiteralPath $library -PathType Container) {
    $found = @(Get-ChildItem -LiteralPath $library -Directory | Where-Object { $_.Name -match '^\d' } |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory } |
        ForEach-Object { Join-Path $_.FullName 'rbconfig.rb' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
  }
  if ($found.Count -ne 1) {
    Write-Host "::error::app-ruby.ps1: $library holds no one rbconfig.rb in a folder named for a Ruby version: $($found -join ', ')"
    exit 1
  }
  Get-RbconfigRubyVersion ([IO.File]::ReadAllText($found[0])) $found[0]
}
