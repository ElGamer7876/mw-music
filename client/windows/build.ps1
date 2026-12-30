param(
    [Parameter(Mandatory)] [string]$InnoCompiler,
    [Parameter(Mandatory)] [string]$LuaFile,
    [Parameter(Mandatory)] [string]$Version,
    [Parameter(Mandatory)] [string]$OutputDirectory,
    [switch]$TestInstance
)

$ErrorActionPreference = 'Stop'
$compiler = (Resolve-Path -LiteralPath $InnoCompiler).Path
$lua = (Resolve-Path -LiteralPath $LuaFile).Path
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$payload = Join-Path $tempRoot ('mw-music-setup-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $payload, $output -Force
try {
    Copy-Item -LiteralPath $lua -Destination (Join-Path $payload 'MWMusic.lua')

    Add-Type -AssemblyName System.Drawing
    $original = [Drawing.Image]::FromFile((Join-Path $PSScriptRoot '../../backend/src/pair/mw-icon.png'))
    try {
        $logo = [Drawing.Bitmap]::new($original, 256, 256)
        $png = [IO.MemoryStream]::new()
        $ico = [IO.BinaryWriter]::new([IO.File]::Create((Join-Path $payload 'MWMusic.ico')))
        try {
            $logo.Save($png, [Drawing.Imaging.ImageFormat]::Png)
            $ico.Write([uint16]0)
            $ico.Write([uint16]1)
            $ico.Write([uint16]1)
            $ico.Write([uint32]0)
            $ico.Write([uint16]1)
            $ico.Write([uint16]32)
            $ico.Write([uint32]$png.Length)
            $ico.Write([uint32]22)
            $ico.Write($png.ToArray())
        } finally {
            $ico.Dispose()
            $png.Dispose()
            $logo.Dispose()
        }
    } finally {
        $original.Dispose()
    }

    $defines = @("/DProductVersion=$Version", "/DPayloadDir=$payload", "/DOutputFolder=$output")
    if ($TestInstance) { $defines += '/DTestInstance' }
    & $compiler /Qp @defines (Join-Path $PSScriptRoot 'MWMusic.iss')
    if ($LASTEXITCODE -ne 0) { throw 'Failed to build MWMusic-Setup.exe.' }
    Get-Item -LiteralPath (Join-Path $output 'MWMusic-Setup.exe')
} finally {
    $resolved = (Resolve-Path -LiteralPath $payload).Path
    if ([IO.Path]::GetDirectoryName($resolved).TrimEnd('\') -ieq $tempRoot.TrimEnd('\') -and
        [IO.Path]::GetFileName($resolved) -cmatch '^mw-music-setup-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
