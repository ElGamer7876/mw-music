param(
    [Parameter(Mandatory)] [uri]$ApiUrl,
    [string]$Author = '',
    [ValidatePattern('^[0-9]+$')] [string]$AuthorUid,
    [uri]$SiteUrl,
    [uri]$BioUrl,
    [uri]$DiscordUrl,
    [string]$InnoCompiler,
    [string]$OutputPath = (Join-Path $PSScriptRoot '../dist/site'),
    [switch]$ExistingWindowsInstaller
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

$layout = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'layout.html'))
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

if ($InnoCompiler) {
    & (Join-Path $PSScriptRoot '../client/windows/build.ps1') -InnoCompiler $InnoCompiler `
        -LuaFile (Join-Path $downloads 'MWMusic.lua') -Version $version -OutputDirectory $assets
}

$pages = @(
    @{ Id = 'home'; Label = 'Home'; Path = 'index.html'; Title = 'MW Music for Mini World'
        Description = 'Play your own MP3s in Mini World or link the MW Music online catalog.' }
    @{ Id = 'download'; Label = 'Downloads'; Path = 'download/index.html'; Title = 'Downloads · MW Music'
        Description = 'Download MW Music for Mini World, the Lua client or the MP3 importer.' }
    @{ Id = 'setup'; Label = 'Setup'; Path = 'setup/index.html'; Title = 'Setup · MW Music'
        Description = 'Load MW Music in Mini World, add local MP3s and link the online catalog.' }
    @{ Id = 'project'; Label = 'Project'; Path = 'project/index.html'; Title = 'Project · MW Music'
        Description = 'Find the MW Music source code, server setup and creator links.' }
)

foreach ($page in $pages) {
    $content = [IO.File]::ReadAllText((Join-Path $PSScriptRoot $page.Path))
    if ($page.Id -eq 'download' -and !$InnoCompiler -and !$ExistingWindowsInstaller) {
        $content = [regex]::Replace($content, '(?s)<!-- WINDOWS-INSTALLER -->.*?<!-- /WINDOWS-INSTALLER -->\s*', '')
    }
    $content = $content.Replace('__PAIRING_URL__', $portal).Replace('__RELEASE_VERSION__', $version)
    $content = $content.Replace('__CREATOR_SECTION__', $creator)
    $navigation = foreach ($link in $pages) {
        $current = if ($link.Id -eq $page.Id) { ' aria-current="page"' } else { '' }
        '<a href="/' + $link.Path + '"' + $current + '>' + $link.Label + '</a>'
    }
    $document = $layout.Replace('__PAGE__', $page.Id).Replace('__TITLE__', $page.Title)
    $document = $document.Replace('__DESCRIPTION__', $page.Description).Replace('__CONTENT__', $content.TrimEnd())
    $destination = Join-Path $output $page.Path
    $null = New-Item -Path (Split-Path -Parent $destination) -ItemType Directory -Force
    [IO.File]::WriteAllText($destination, $document.Replace('__NAVIGATION__', ($navigation -join "`n      ")), $encoding)
}
