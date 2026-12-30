param(
    [Parameter(Mandatory)] [uri]$ApiUrl,
    [string]$Author = '',
    [ValidatePattern('^[0-9]+$')] [string]$AuthorUid,
    [uri]$SiteUrl,
    [uri]$BioUrl,
    [uri]$DiscordUrl,
    [string]$InnoCompiler,
    [string]$OutputPath = (Join-Path $PSScriptRoot '../dist/site')
)

$ErrorActionPreference = 'Stop'
if (!$ApiUrl.IsAbsoluteUri -or $ApiUrl.Scheme -ne 'https' -or !$ApiUrl.Host -or
    $ApiUrl.UserInfo -or $ApiUrl.AbsolutePath -ne '/' -or $ApiUrl.Query -or $ApiUrl.Fragment) {
    throw 'Use the HTTPS origin that serves the pairing portal and API.'
}
foreach ($link in @($BioUrl, $DiscordUrl, $SiteUrl)) {
    if ($null -ne $link -and (!$link.IsAbsoluteUri -or $link.Scheme -ne 'https' -or !$link.Host -or $link.UserInfo)) {
        throw 'Creator links must be absolute HTTPS URLs without credentials.'
    }
}
if ($Author -match '[\x00-\x1f\x7f-\x9f]') { throw 'The author name must be on one line.' }
if ($AuthorUid -and !$Author) { throw 'Set the author name before setting a Mini World UID.' }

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
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'site.css'), (Join-Path $PSScriptRoot 'site.js') -Destination $assets
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../client/import-music.ps1') -Destination $assets

$template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'index.html'))
$manifest = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../backend/Cargo.toml'))
$version = [regex]::Match($manifest, '(?m)^version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"').Groups[1].Value
if (!$version) { throw 'The server manifest is missing the release version.' }
$portal = [Net.WebUtility]::HtmlEncode($origin + '/')
$links = @(
    if ($BioUrl) { '<a class="button secondary" href="' + [Net.WebUtility]::HtmlEncode($BioUrl.AbsoluteUri) + '">Visit bio</a>' }
    if ($DiscordUrl) { '<a class="button secondary" href="' + [Net.WebUtility]::HtmlEncode($DiscordUrl.AbsoluteUri) + '">Join Discord</a>' }
)
$creator = ''
if ($Author -or $links.Count) {
    $title = if ($Author) { 'Created by ' + [Net.WebUtility]::HtmlEncode($Author) } else { 'Creator links' }
    $creator = '<section class="section" aria-labelledby="creator-title"><h2 id="creator-title">' + $title + '</h2>'
    if ($links.Count) { $creator += '<div class="actions">' + ($links -join ' ') + '</div>' }
    $creator += '</section>'
}
$config = [IO.Path]::GetTempFileName()
try {
    $lua = @('MWMusicConfig = {')
    $clientAuthor = if ($AuthorUid) { "$Author (UID: $AuthorUid)" } else { $Author }
    $fields = [ordered]@{ api_url = $origin; author = $clientAuthor; bio_url = $BioUrl.AbsoluteUri;
        discord_url = $DiscordUrl.AbsoluteUri; site_url = $SiteUrl.AbsoluteUri }
    foreach ($field in $fields.GetEnumerator()) {
        if ($field.Value) { $lua += '    ' + $field.Key + ' = ' + (ConvertTo-Json -Compress -InputObject $field.Value) + ',' }
    }
    $lua += '}'
    [IO.File]::WriteAllText($config, ($lua -join "`n"), $encoding)
    & (Join-Path $PSScriptRoot '../client/build.ps1') -ConfigPath $config -OutputPath (Join-Path $downloads 'MWMusic.lua')
} finally {
    Remove-Item -LiteralPath $config
}

$primaryDownload = '<a class="button primary" href="/downloads/MWMusic.lua" download>Download Lua <span aria-hidden="true">↓</span></a>'
$clientSetup = '<li><h3>Load the Lua file</h3><p>Open <code>MWMusic.lua</code> in a compatible Mini World Lua runtime.</p></li>'
$installerNoticeHidden = ' hidden'
if ($InnoCompiler) {
    & (Join-Path $PSScriptRoot '../client/windows/build.ps1') -InnoCompiler $InnoCompiler `
        -LuaFile (Join-Path $downloads 'MWMusic.lua') -Version $version -OutputDirectory $assets
    $primaryDownload = '<a class="button primary" href="/site-assets/MWMusic-Setup.exe" download aria-describedby="installer-notice">Download for Windows (.exe) <span aria-hidden="true">↓</span></a>'
    $clientSetup = '<li><h3>Install or load the Lua file</h3><p>Run the Windows setup and choose your Mini World data folder. If your loader supports automatic startup, choose its startup folder. For manual setup, <a href="/downloads/MWMusic.lua" download>download the Lua file</a>.</p></li>'
    $installerNoticeHidden = ''
}
$page = $template.Replace('__PAIRING_URL__', $portal).Replace('__CREATOR_SECTION__', $creator)
$page = $page.Replace('__RELEASE_VERSION__', $version).Replace('__PRIMARY_DOWNLOAD__', $primaryDownload)
$page = $page.Replace('__INSTALLER_NOTICE_HIDDEN__', $installerNoticeHidden)
[IO.File]::WriteAllText((Join-Path $output 'index.html'), $page.Replace('__CLIENT_SETUP__', $clientSetup), $encoding)
