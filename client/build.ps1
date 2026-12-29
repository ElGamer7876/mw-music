param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.local.lua'),
    [string]$OutputPath = (Join-Path $PSScriptRoot 'MWMusic.local.lua')
)

$ErrorActionPreference = 'Stop'
$config = Get-Item -LiteralPath $ConfigPath
$source = Get-Item -LiteralPath (Join-Path $PSScriptRoot 'MWMusic.lua')
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)

if ($output -in @($config.FullName, $source.FullName)) {
    throw 'Choose a separate path for the bundled client.'
}

$combined = [IO.File]::ReadAllText($config.FullName) + "`n`n" + [IO.File]::ReadAllText($source.FullName)
[IO.File]::WriteAllText($output, $combined, [Text.UTF8Encoding]::new($false))
Write-Output $output
