param([string]$OutputFolder = 'Homeroom', [switch]$Manual, [switch]$Automatic, [switch]$NoChat)
if ($NoChat -and !$Automatic) { throw 'NoChat requires Automatic.' }
if ($Manual -and $Automatic) { throw 'Choose one edition.' }
if ($Automatic -and !$PSBoundParameters.ContainsKey('OutputFolder')) { $OutputFolder = if ($NoChat) { 'Homeroom Auto Join' } else { 'Homeroom Automatic' } }

$ErrorActionPreference = 'Stop'

$frontend = Join-Path $PSScriptRoot 'Homeroom'
$output = Join-Path (Join-Path $PSScriptRoot 'dist') $OutputFolder
$cache = Join-Path $PSScriptRoot 'dist/homeroom-build'
$version = '1.0.4314.35'
$sdk = Join-Path $cache "webview2-$version"
$loader = Join-Path $sdk 'build/native/x64/WebView2Loader.dll'

if (!(Test-Path -LiteralPath (Join-Path $frontend 'node_modules/vite/package.json'))) {
    throw 'Install the Homeroom frontend dependencies before building.'
}
if (!(Test-Path -LiteralPath $loader)) {
    New-Item -ItemType Directory -Path $cache -Force | Out-Null
    $archive = Join-Path $cache "webview2-$version.zip"
    $package = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg"
    Invoke-WebRequest -UseBasicParsing -Uri $package -OutFile $archive
    Expand-Archive -LiteralPath $archive -DestinationPath $sdk -Force
}

Push-Location -LiteralPath $frontend
try {
    & node './node_modules/vite/bin/vite.js' build --config vite.desktop.config.ts
    if ($LASTEXITCODE -ne 0) { throw 'Homeroom dashboard build failed.' }
} finally {
    Pop-Location
}

$dashboard = Join-Path $output 'dashboard'
New-Item -ItemType Directory -Path $dashboard -Force | Out-Null
Copy-Item -Path (Join-Path $frontend 'dist/desktop/*') -Destination $dashboard -Recurse -Force
foreach ($component in @('Core', 'WinForms')) {
    Copy-Item -LiteralPath (Join-Path $sdk "lib/net462/Microsoft.Web.WebView2.$component.dll") -Destination $output -Force
}
Copy-Item -LiteralPath $loader -Destination $output -Force

$seed = Join-Path $PSScriptRoot 'dist/meeting-links.local.json'
$localSeed = Join-Path $output 'meeting-links.local.json'
if ((Test-Path -LiteralPath $seed) -and !(Test-Path -LiteralPath $localSeed)) {
    Copy-Item -LiteralPath $seed -Destination $localSeed
}

& (Join-Path $PSScriptRoot 'build.ps1') -OutputName "$OutputFolder/Homeroom.exe" -DesktopSdk $sdk -Manual:(!$Automatic) -NoChat:$NoChat
