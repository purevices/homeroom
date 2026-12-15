param([string]$OutputName = 'Classbell.exe', [string]$DesktopSdk, [switch]$Manual, [switch]$NoChat)

$ErrorActionPreference = 'Stop'

$framework = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319'
$wpf = Join-Path $framework 'WPF'
$output = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $output | Out-Null

$references = @('System.dll', 'System.Core.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll', 'System.Web.Extensions.dll') |
    ForEach-Object { '/reference:' + (Join-Path $framework $_) }
$references += @('WindowsBase.dll', 'UIAutomationClient.dll', 'UIAutomationTypes.dll') |
    ForEach-Object { '/reference:' + (Join-Path $wpf $_) }

$executable = Join-Path $output $OutputName
$source = @('Program.cs', 'AppIdentity.cs', 'Log.cs', 'JoinScheduler.cs', 'MeetingTracker.cs',
    'HostPolicy.cs', 'BackgroundHost.cs', 'Schedule.cs', 'TeamsMeeting.cs', 'TeamsChat.cs', 'MessageGenerator.cs') |
    ForEach-Object { Join-Path $PSScriptRoot "src/$_" }
$options = @()
if ($NoChat) { $options += '/define:NOCHAT' }
if ($Manual) {
    $source += Join-Path $PSScriptRoot 'src/ManualProgram.cs'
    $options += @('/main:Classbell.ManualProgram', '/define:MANUAL')
}
if ($DesktopSdk) {
    $source += Join-Path $PSScriptRoot 'src/DesktopWindow.cs'
    $references += @('Core', 'WinForms') | ForEach-Object {
        '/reference:' + (Join-Path $DesktopSdk "lib/net462/Microsoft.Web.WebView2.$_.dll")
    }
    $options += '/define:HOMEROOM', '/platform:x64'
}
# The automatic Homeroom editions get the equalizer icon; the manual edition keeps the bell.
$icon = if ($DesktopSdk -and !$Manual) { 'src/Homeroom.ico' } else { 'src/Classbell.ico' }
& (Join-Path $framework 'csc.exe') /nologo /target:winexe /optimize+ "/out:$executable" @options @references `
    "/win32icon:$(Join-Path $PSScriptRoot $icon)" @source
if ($LASTEXITCODE -ne 0) { throw 'Classbell compilation failed.' }
Write-Output $executable
