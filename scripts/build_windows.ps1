param(
    [int]$BuildNumber = 10,
    [string]$FlutterBin = 'flutter'
)
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
    & $FlutterBin --no-version-check build windows --release --target=lib/main.dart --build-number=$BuildNumber
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed.' }
    $release = Join-Path $PWD 'build/windows/x64/runner/Release'
    if (!(Test-Path (Join-Path $release 'FutureMusic.exe'))) { throw 'Missing FutureMusic.exe.' }
    $versionLine = Get-Content 'pubspec.yaml' | Select-String '^version:\s*(\S+)'
    $version = ($versionLine.Matches[0].Groups[1].Value -split '\+')[0]
    $output = Join-Path $PWD 'build/releases'
    New-Item -ItemType Directory -Force $output | Out-Null
    $archive = Join-Path $output "FutureMusic-$version-$BuildNumber-windows-x64.zip"
    # The executable requires the adjacent DLLs and data directory.
    Compress-Archive -Path (Join-Path $release '*') -DestinationPath $archive -Force
    $hash = (Get-FileHash -Algorithm SHA256 $archive).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($archive))" | Set-Content "$archive.sha256"
    Write-Output "Windows ZIP: $archive"
} finally {
    Pop-Location
}
