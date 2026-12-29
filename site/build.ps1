param(
    [Parameter(Mandatory)] [uri]$ApiUrl,
    [string]$OutputPath = (Join-Path $PSScriptRoot '../dist/site')
)

$ErrorActionPreference = 'Stop'
if (!$ApiUrl.IsAbsoluteUri -or $ApiUrl.Scheme -ne 'https' -or !$ApiUrl.Host -or
    $ApiUrl.UserInfo -or $ApiUrl.AbsolutePath -ne '/' -or $ApiUrl.Query -or $ApiUrl.Fragment) {
    throw 'Use the HTTPS origin that serves the pairing portal and API.'
}

$origin = $ApiUrl.GetLeftPart([UriPartial]::Authority)
$encoding = [Text.UTF8Encoding]::new($false)
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
$assets = Join-Path $output 'site-assets'
$downloads = Join-Path $output 'downloads'
$null = New-Item -Path $assets, $downloads -ItemType Directory -Force

$pairAssets = Join-Path $PSScriptRoot '../backend/src/pair'
foreach ($name in @('mw-icon.png', 'space-grotesk.woff2', 'OFL-space-grotesk.txt')) {
    Copy-Item -LiteralPath (Join-Path $pairAssets $name) -Destination $assets
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'site.css') -Destination $assets

$template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'index.html'))
$portal = [Net.WebUtility]::HtmlEncode($origin + '/')
[IO.File]::WriteAllText((Join-Path $output 'index.html'), $template.Replace('__PAIRING_URL__', $portal), $encoding)

$config = [IO.Path]::GetTempFileName()
try {
    $luaOrigin = ConvertTo-Json -Compress -InputObject $origin
    [IO.File]::WriteAllText($config, "MWMusicConfig = { api_url = $luaOrigin }", $encoding)
    & (Join-Path $PSScriptRoot '../client/build.ps1') -ConfigPath $config -OutputPath (Join-Path $downloads 'MWMusic.lua')
} finally {
    Remove-Item -LiteralPath $config
}
