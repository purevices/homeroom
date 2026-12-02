param(
    [string]$Version = '1.0.1',
    [string]$AppFolder = 'dist/homeroom-build/release-v1.0.0',
    [string]$WixFolder = 'dist/homeroom-build/wix3141',
    [switch]$IncludeMeetingLinks
)

$ErrorActionPreference = 'Stop'
$app = (Resolve-Path -LiteralPath $AppFolder).Path
$wix = (Resolve-Path -LiteralPath $WixFolder).Path
$output = Join-Path $PSScriptRoot "dist/releases/v$Version"
New-Item -ItemType Directory -Path $output -Force | Out-Null

$manifest = Join-Path $output 'Homeroom.wxs'
$object = Join-Path $output 'Homeroom.wixobj'
$package = Join-Path $output "Homeroom-$Version-windows-x64.msi"

function New-AppDirectory([string]$Path, [string]$Id, [string]$Name) {
    $xml = [System.Text.StringBuilder]::new()
    $componentKey = 'Homeroom x64 files:' + $Path.Substring($app.Length).ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($componentKey)) }
    finally { $sha.Dispose() }
    $guid = [guid]::new([byte[]]$hash[0..15])
    $directoryName = [System.Security.SecurityElement]::Escape($Name)
    [void]$xml.AppendLine("<Directory Id='$Id' Name='$directoryName'>")
    [void]$xml.AppendLine("<Component Id='Files_$Id' Guid='$guid' Win64='yes'>")
    [void]$xml.AppendLine("<RegistryValue Root='HKCU' Key='Software\Homeroom\Installer' Name='$guid' Type='integer' Value='1' KeyPath='yes' />")
    [void]$xml.AppendLine("<RemoveFolder Id='Remove_$Id' On='uninstall' />")
    $fileIndex = 0
    foreach ($file in Get-ChildItem -LiteralPath $Path -File | Sort-Object Name) {
        if ($file.Name -eq 'meeting-links.local.json' -and !$IncludeMeetingLinks) { continue }
        $fileIndex++
        $fileId = if ($Id -eq 'INSTALLFOLDER' -and $file.Name -eq 'Homeroom.exe') { 'HomeroomExe' } else { "File_${Id}_$fileIndex" }
        $source = [System.Security.SecurityElement]::Escape($file.FullName)
        [void]$xml.AppendLine("<File Id='$fileId' Source='$source' />")
    }
    [void]$xml.AppendLine('</Component>')
    $directoryIndex = 0
    foreach ($directory in Get-ChildItem -LiteralPath $Path -Directory | Sort-Object Name) {
        $directoryIndex++
        [void]$xml.AppendLine((New-AppDirectory $directory.FullName "${Id}_$directoryIndex" $directory.Name))
    }
    [void]$xml.AppendLine('</Directory>')
    $xml.ToString()
}

$appTree = New-AppDirectory $app 'INSTALLFOLDER' 'Homeroom'
$componentRefs = [regex]::Matches($appTree, "<Component Id='([^']+)'") | ForEach-Object {
    "<ComponentRef Id='$($_.Groups[1].Value)' />"
}
@"
<Wix xmlns="http://schemas.microsoft.com/wix/2006/wi">
  <Product Id="*" Name="Homeroom" Language="1033" Version="$Version" Manufacturer="purevices" UpgradeCode="E5E8A601-2C3B-4DF5-9A23-0411883F78C7">
    <Package InstallerVersion="500" Compressed="yes" InstallScope="perUser" Platform="x64" />
    <MajorUpgrade DowngradeErrorMessage="A newer version of Homeroom is already installed." />
    <MediaTemplate EmbedCab="yes" />
    <Directory Id="TARGETDIR" Name="SourceDir">
      <Directory Id="LocalAppDataFolder">
        $appTree
      </Directory>
      <Directory Id="ProgramMenuFolder">
        <Component Id="StartMenuShortcut" Guid="*" Win64="yes">
          <Shortcut Id="StartHomeroom" Name="Homeroom" Target="[#HomeroomExe]" WorkingDirectory="INSTALLFOLDER" />
          <RegistryValue Root="HKCU" Key="Software\Homeroom\Installer" Name="Shortcut" Type="integer" Value="1" KeyPath="yes" />
        </Component>
      </Directory>
    </Directory>
    <Feature Id="Application" Title="Homeroom" Level="1">
      $($componentRefs -join [Environment]::NewLine)
      <ComponentRef Id="StartMenuShortcut" />
    </Feature>
  </Product>
</Wix>
"@ | Set-Content -LiteralPath $manifest -Encoding utf8

& (Join-Path $wix 'candle.exe') -nologo -arch x64 -out $object $manifest
if ($LASTEXITCODE -ne 0) { throw 'WiX compilation failed.' }
& (Join-Path $wix 'light.exe') -nologo -out $package $object
if ($LASTEXITCODE -ne 0) { throw 'MSI linking or validation failed.' }
Get-Item -LiteralPath $package
