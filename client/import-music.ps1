param(
    [Parameter(Mandatory)] [string]$MusicDirectory,
    [Parameter(Mandatory)] [string]$GameDataDirectory
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'Use PowerShell 7 or newer.' }
$music = Get-Item -LiteralPath $MusicDirectory
$data = Get-Item -LiteralPath $GameDataDirectory
if (!$music.PSIsContainer -or !$data.PSIsContainer -or ($data.Name -ine 'data' -and
    !(Test-Path -LiteralPath (Join-Path $data.FullName 'http') -PathType Container))) {
    throw 'Choose an existing music folder and the data folder used by your Mini World runtime.'
}
$files = @(Get-ChildItem -LiteralPath $music.FullName -Filter '*.mp3' -File | Where-Object Length -gt 0 | Sort-Object Name)
if (!$files.Count) { throw 'There are no MP3 files in the selected folder.' }

$library = Join-Path $data.FullName 'http/mw_music/local'
$null = New-Item -Path $library -ItemType Directory -Force
$index = Join-Path $library 'library.json'
$lock = [IO.File]::Open((Join-Path $library '.import.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
$temp = $null
try {
    $tracks = [Collections.Generic.List[object]]::new()
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if (Test-Path -LiteralPath $index) {
        if ((Get-Item -LiteralPath $index).Length -gt 262144) { throw 'The local index exceeds its size limit.' }
        $previous = Get-Content -Raw -LiteralPath $index | ConvertFrom-Json
        if ($previous.version -ne 1 -or $previous.tracks -isnot [array]) { throw 'The local index format is invalid.' }
        foreach ($entry in $previous.tracks) {
            if ($entry.provider -cne 'local' -or $entry.source_id -cnotmatch '^[0-9a-f]{64}$' -or !$entry.title) {
                throw 'An existing track entry is invalid.'
            }
            if ((Test-Path -LiteralPath (Join-Path $library ($entry.source_id + '.mp3')) -PathType Leaf) -and $ids.Add($entry.source_id)) {
                $tracks.Add($entry)
            }
        }
    }

    $shellFolder = $null
    if ($IsWindows) {
        try { $shellFolder = (New-Object -ComObject Shell.Application).Namespace($music.FullName) } catch {}
    }

    $added = 0
    foreach ($file in $files) {
        if ($tracks.Count -ge 300) { break }
        $id = (Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash.ToLowerInvariant()
        if (!$ids.Add($id)) { continue }
        $target = Join-Path $library ($id + '.mp3')
        if (!(Test-Path -LiteralPath $target -PathType Leaf)) {
            $temp = Join-Path $library ('.' + [Guid]::NewGuid().ToString('N') + '.tmp')
            Copy-Item -LiteralPath $file.FullName -Destination $temp
            if ((Get-FileHash -Algorithm SHA256 -LiteralPath $temp).Hash -ine $id) { throw "The file changed during import: $($file.Name)" }
            [IO.File]::Move($temp, $target)
            $temp = $null
        }

        $seconds = 0
        if ($shellFolder) {
            try {
                $duration = $shellFolder.ParseName($file.Name).ExtendedProperty('System.Media.Duration')
                if ($duration -gt 0) { $seconds = [int][math]::Ceiling($duration / 10000000) }
            } catch {}
        }
        $title = ($file.BaseName -replace '[\x00-\x1f\x7f]', ' ').Trim()
        if (!$title) { $title = 'Untitled MP3' }
        $tracks.Add([ordered]@{provider='local'; source_id=$id; title=$title; duration=$seconds})
        $added++
    }

    $json = ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{version=1; tracks=$tracks.ToArray()})
    if ([Text.Encoding]::UTF8.GetByteCount($json) -gt 262144) { throw 'The local index exceeds its size limit.' }
    $temp = Join-Path $library ('.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temp, $index, $true)
    $temp = $null
    Write-Output "Added $added MP3 files. Your local library contains $($tracks.Count) tracks."
    if ($tracks.Count -eq 300) { Write-Output 'The library has reached its 300-track limit.' }
} finally {
    if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp }
    $lock.Dispose()
}
