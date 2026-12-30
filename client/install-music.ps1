param(
    [ValidateSet('Install','Uninstall')] [string]$Action,
    [string]$GameDataDirectory,
    [string]$StartupDirectory,
    [string]$ClientPath = (Join-Path $PSScriptRoot 'MWMusic.lua')
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'Use PowerShell 7 or newer.' }

function Find-GameData {
    if (!$IsWindows) { return }
    foreach ($name in @('miniworddata410','miniworddata999','miniworlddata410','miniworlddata999')) {
        $profile = Join-Path $env:APPDATA $name
        $data = Join-Path $profile 'data'
        if (Test-Path -LiteralPath $data -PathType Container) { (Get-Item -LiteralPath $data).FullName }
        elseif (Test-Path -LiteralPath (Join-Path $profile 'http') -PathType Container) { $profile }
    }

    $steam = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (!$steam) { $steam = Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    $libraries = @($steam)
    $libraryFile = Join-Path $steam 'steamapps/libraryfolders.vdf'
    if (Test-Path -LiteralPath $libraryFile -PathType Leaf) {
        $text = Get-Content -Raw -LiteralPath $libraryFile
        $libraries += [regex]::Matches($text, '(?m)^\s*"path"\s+"([^\r\n"]+)"') |
            ForEach-Object { $_.Groups[1].Value.Replace('\\','\') }
    }
    foreach ($library in ($libraries | Select-Object -Unique)) {
        $apps = Join-Path $library 'steamapps'
        $manifest = Join-Path $apps 'appmanifest_814480.acf'
        if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { continue }
        $name = [regex]::Match((Get-Content -Raw -LiteralPath $manifest), '(?m)^\s*"installdir"\s+"([^\r\n"\\/:]+)"').Groups[1].Value
        if (!$name -or $name -in @('.','..')) { continue }
        $game = Join-Path $apps ('common/' + $name)
        foreach ($relative in @('data','miniworddata410/data','miniworddata999/data','miniworlddata410/data','miniworlddata999/data')) {
            $data = Join-Path $game $relative
            if (Test-Path -LiteralPath $data -PathType Container) { (Get-Item -LiteralPath $data).FullName }
        }
    }
}

$interactive = !$Action
if ($interactive) {
    $choice = Read-Host 'Choose 1 to install or update MW Music, or 2 to uninstall'
    if ($choice -eq '1') { $Action = 'Install' }
    elseif ($choice -eq '2') { $Action = 'Uninstall' }
    else { throw 'Choose 1 or 2.' }
}
if (!$GameDataDirectory) {
    $choices = @(Find-GameData | Select-Object -Unique)
    for ($i = 0; $i -lt $choices.Count; $i++) { Write-Host "[$($i + 1)] $($choices[$i])" }
    $inputPath = Read-Host 'Enter the folder number or the data folder used by your runtime'
    $selection = 0
    if ([int]::TryParse($inputPath, [ref]$selection) -and $selection -ge 1 -and $selection -le $choices.Count) {
        $GameDataDirectory = $choices[$selection - 1]
    } else { $GameDataDirectory = $inputPath.Trim('"') }
}
if (!$GameDataDirectory -or !(Test-Path -LiteralPath $GameDataDirectory -PathType Container)) { throw 'Choose an existing runtime data folder.' }
$data = (Get-Item -LiteralPath $GameDataDirectory).FullName
$installFolder = Join-Path $data 'http/mw_music'
$manifestPath = Join-Path $installFolder 'installation.json'
$defaultTarget = Join-Path $installFolder 'MWMusic.lua'
$target = $defaultTarget
if ($interactive -and !$StartupDirectory) {
    $StartupDirectory = (Read-Host 'Enter the documented Lua startup folder, or press Enter for manual loading').Trim('"')
}
if ($StartupDirectory) {
    if (!(Test-Path -LiteralPath $StartupDirectory -PathType Container)) { throw 'Choose the existing startup folder documented by your authorized Lua loader.' }
    $target = Join-Path (Get-Item -LiteralPath $StartupDirectory).FullName 'MWMusic.lua'
}

if ($Action -eq 'Uninstall' -and !(Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Write-Output 'MW Music was not installed by this installer in the selected data folder.'
    return
}
$null = New-Item -Path $installFolder -ItemType Directory -Force
$lock = [IO.File]::Open((Join-Path $installFolder '.install.lock'), 'OpenOrCreate', 'Write', 'None')
$fileTemp = $null
$manifestTemp = $null
try {
    $installed = $null
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        if ((Get-Item -LiteralPath $manifestPath).Length -gt 8192) { throw 'The installation record is invalid.' }
        $installed = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
        if ($installed.version -ne 1 -or $installed.sha -cnotmatch '^[0-9a-f]{64}$' -or $installed.target -isnot [string]) {
            throw 'The installation record is invalid.'
        }
        if ($installed.target -ne $target) {
            throw 'Use the same startup folder as the existing installation. Uninstall it before changing destinations.'
        }
        if ((Test-Path -LiteralPath $target -PathType Leaf) -and (Get-FileHash -LiteralPath $target).Hash -ine $installed.sha) {
            throw 'The installed Lua file was modified. The installer has preserved it.'
        }
    }

    if ($Action -eq 'Uninstall') {
        if (Test-Path -LiteralPath $target -PathType Leaf) { Remove-Item -LiteralPath $target }
        Remove-Item -LiteralPath $manifestPath
        Write-Output 'MW Music was removed. Your music, history and preferences are still in the data folder.'
        return
    }

    if (!$installed -and (Test-Path -LiteralPath $target)) { throw 'There is already an unmanaged MWMusic.lua at the destination.' }
    $client = Get-Item -LiteralPath $ClientPath
    if ($client.PSIsContainer -or $client.Extension -ine '.lua') { throw 'Choose the bundled MWMusic.lua file.' }
    $payload = [IO.File]::ReadAllBytes($client.FullName)
    $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($payload)).ToLowerInvariant()
    $oldPayload = $null
    if (Test-Path -LiteralPath $target -PathType Leaf) { $oldPayload = [IO.File]::ReadAllBytes($target) }
    $fileTemp = Join-Path (Split-Path $target -Parent) ('.mw-music-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $manifestTemp = Join-Path $installFolder ('.mw-install-' + [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllBytes($fileTemp, $payload)
    [IO.File]::WriteAllText($manifestTemp, (ConvertTo-Json -Compress -InputObject @{version=1; target=$target; sha=$sha}))
    [IO.File]::Move($fileTemp, $target, $null -ne $installed)
    try { [IO.File]::Move($manifestTemp, $manifestPath, $true) }
    catch {
        if ($oldPayload) { [IO.File]::WriteAllBytes($target, $oldPayload) }
        else { Remove-Item -LiteralPath $target }
        throw
    }
    Write-Output "MW Music installed at $target"
    if (!$StartupDirectory) { Write-Output 'Open this installed file using your compatible Lua loader.' }
} finally {
    foreach ($temporary in @($fileTemp, $manifestTemp)) {
        if ($temporary -and (Test-Path -LiteralPath $temporary -PathType Leaf)) { Remove-Item -LiteralPath $temporary }
    }
    $lock.Dispose()
}
