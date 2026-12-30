param(
    [string]$Binary = (Join-Path $PSScriptRoot '..\backend\target\release\mw-music.exe'),
    [switch]$LivePublicCatalog
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Get-EphemeralPort {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try { return $listener.LocalEndpoint.Port } finally { $listener.Stop() }
}

function Assert-Equal($Actual, $Expected, [string]$Scenario) {
    if ($Actual -cne $Expected) { throw "$Scenario resultó en '$Actual'. Se esperaba '$Expected'." }
    Write-Output "OK $Scenario"
}

function Call-Api([string]$Path, [int]$Expected, [string]$Credential = '', [string]$Method = 'GET', $Body, [string]$Range = '', [string]$Origin = '') {
    $url = if ($Path.StartsWith('http://')) { $Path } else { "$base$Path" }
    $headers = @{}
    if ($Credential) { $headers.Authorization = "Bearer $Credential" }
    if ($Range) { $headers.Range = $Range }
    if ($Origin) { $headers.Origin = $Origin }
    $params = @{ Uri = $url; Method = $Method; Headers = $headers; SkipHttpErrorCheck = $true; TimeoutSec = 24 }
    if ($null -ne $Body) {
        $params.Body = ConvertTo-Json -InputObject $Body -Compress
        $params.ContentType = 'application/json'
    }
    $response = Invoke-WebRequest @params
    Assert-Equal ([int]$response.StatusCode) $Expected "$Method $(([uri]$url).AbsolutePath)" | Write-Host
    return $response
}

function Start-Backend {
    $process = Start-Process -WindowStyle Hidden -FilePath $binaryPath -PassThru
    for ($attempt = 0; $attempt -lt 25; $attempt++) {
        if ($process.HasExited) { throw "El backend terminó con código $($process.ExitCode)." }
        try {
            if ((Invoke-RestMethod -Uri "$base/health" -TimeoutSec 2).status -eq 'ok') { return $process }
        } catch { Start-Sleep -Milliseconds 200 }
    }
    Stop-Process -InputObject $process -ErrorAction SilentlyContinue
    throw 'El backend no respondió a la comprobación de arranque.'
}

if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'Estas pruebas requieren PowerShell 7.' }
$binaryPath = (Resolve-Path -LiteralPath $Binary).Path
$fixtureFile = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'navidrome-fixture.cjs')).Path
$fixtureExecutable = (Get-Command node.exe -ErrorAction Stop).Source
$apiPort = Get-EphemeralPort
$fixturePort = Get-EphemeralPort
$base = "http://127.0.0.1:$apiPort"
$stateDir = Join-Path ([System.IO.Path]::GetTempPath()) ("mw-smoke-" + [Guid]::NewGuid().ToString('N'))
$mediaDir = Join-Path $stateDir 'azuracast'
$stationDir = Join-Path $mediaDir 'test-station'
$catalogFile = Join-Path $mediaDir 'catalog.json'
$fixtureTrack = Join-Path $stationDir 'fixture.mp3'
$null = New-Item -ItemType Directory -Path $stationDir -Force
[IO.File]::WriteAllBytes($fixtureTrack, [Text.Encoding]::ASCII.GetBytes('0123456789abcdef'))
@(
    @{ id = 'fixture-short'; station = 'test-station'; path = 'fixture.mp3'; title = 'Corte de prueba'; seconds = 29.9 },
    @{ id = 'fixture-track'; station = 'test-station'; path = 'fixture.mp3'; title = 'Pista de prueba'; seconds = 30 }
) | ConvertTo-Json | Set-Content -LiteralPath $catalogFile
$env:MW_BIND = "127.0.0.1:$apiPort"
$env:MW_PUBLIC_URL = $base
$env:MW_SITE_URL = 'https://music.example.test'
$env:MW_ANALYTICS_ENABLED = 'true'
$env:MW_STATE_DIR = $stateDir
$env:MW_PROVIDERS = ''
$env:MW_PUBLIC_PROVIDERS = ''
$env:AGENT_SECRET = "agent-" + [Guid]::NewGuid().ToString('N')
$env:ADMIN_SECRET = "admin-" + [Guid]::NewGuid().ToString('N')
$env:SESSION_SECRET = "session-" + [Guid]::NewGuid().ToString('N')
$env:MW_ROOM_SECRET = "room-" + [Guid]::NewGuid().ToString('N')
$env:NAVIDROME_URL = "http://127.0.0.1:$fixturePort"
$env:NAVIDROME_ALLOW_HTTP = 'true'
$env:NAVIDROME_USER = 'smoke'
$env:NAVIDROME_SALT = 'smoke-only-salt'
$env:NAVIDROME_TOKEN = [Guid]::NewGuid().ToString('N')
$env:NAVIDROME_FORMAT = 'mp3'
$env:NAVIDROME_MAX_BITRATE = '96'
$env:JAMENDO_CLIENT_ID = ''
$env:AZURACAST_CATALOG = $catalogFile
$env:AZURACAST_MEDIA_ROOT = $mediaDir
$backend = $null
$fixture = $null

try {
    $fixture = Start-Process -WindowStyle Hidden -FilePath $fixtureExecutable -ArgumentList @('"' + $fixtureFile + '"', $fixturePort) -PassThru
    $backend = Start-Backend
    $null = Call-Api /health 200
    $version = (Call-Api /v1/version 200).Content | ConvertFrom-Json
    Assert-Equal $version.client_protocol 2 'protocolo mínimo anunciado'
    $null = Call-Api /v1/analytics 204 '' POST @{ language = 'esn'; features = @{ library = 2 } }
    $metrics = @{ language = 'en'; startup = @{ under_two_seconds = 1 }; uid = '1234567890123' }
    $null = Call-Api /v1/analytics 204 '' POST $metrics
    $null = Call-Api /v1/analytics 204 '' POST $metrics
    $null = Call-Api /v1/analytics 422 '' POST @{ language = 'en'; features = @{ library = 1 }; path = 'private' }
    $null = Call-Api /v1/analytics 400 '' POST @{ language = 'en'; features = @{ library = 101 } }
    $analytics = ((Call-Api /admin/api/status 200 $env:ADMIN_SECRET).Content | ConvertFrom-Json).analytics
    Assert-Equal $analytics.languages.esn 1 'informes sin clave ni UID'
    Assert-Equal $analytics.features.library 2 'conteo agregado de funciones'
    Assert-Equal $analytics.startup.under_two_seconds 2 'tiempo de inicio por rangos'
    Assert-Equal $analytics.uids_today 1 'cuenta una vez el UID voluntario'
    if ((Get-Content -Raw -LiteralPath (Join-Path $stateDir 'analytics.json')).Contains($metrics.uid)) { throw 'Se almacenó el UID sin transformar.' }
    $snap = @{ revision = 1; players = 2; current = 90001; queue = @(90002) }
    $null = Call-Api /v1/rooms/fixture 401 '' PUT $snap
    $null = Call-Api /v1/rooms/fixture 204 $env:MW_ROOM_SECRET PUT $snap
    $null = Call-Api /v1/rooms/fixture 409 $env:MW_ROOM_SECRET PUT $snap
    $room = (Call-Api /v1/rooms/fixture 200 $env:MW_ROOM_SECRET).Content | ConvertFrom-Json
    Assert-Equal $room.queue[0] 90002 'cola del mapa autenticada'
    $portal = Call-Api / 200
    if ($portal.Content -notmatch 'Generate code' -or $portal.Content -notmatch 'MW Music search box in Mini World') {
        throw 'La portada debe permitir generar un código y mostrar cómo vincularlo.'
    }
    $null = Call-Api /pair.css 200
    $null = Call-Api /pair.js 200
    $null = Call-Api /mw-icon.png 200
    $null = Call-Api /space-grotesk.woff2 200
    $null = Call-Api /v1/pair/public 403 '' POST -Origin 'https://example.invalid'
    $publicCode = (Call-Api /v1/pair/public 201 '' POST -Origin $base).Content | ConvertFrom-Json
    Assert-Equal $publicCode.expires_in 300 'vigencia del código público'
    $receiptPath = "/v1/pair/public/$($publicCode.receipt)"
    $pending = Call-Api $receiptPath 200 '' GET -Origin $env:MW_SITE_URL
    Assert-Equal ($pending.Content | ConvertFrom-Json).status 'pending' 'el sitio espera el canje'
    Assert-Equal $pending.Headers['Access-Control-Allow-Origin'][0] $env:MW_SITE_URL 'origen web autorizado'
    $null = Call-Api /v1/pair 426 '' POST @{ code = $publicCode.code }
    $null = Call-Api /v1/pair 426 '' POST @{ code = $publicCode.code; protocol = 1 }
    $publicGrant = (Call-Api /v1/pair 200 '' POST @{ code = $publicCode.code; protocol = 2 }).Content | ConvertFrom-Json
    $linked = (Call-Api $receiptPath 200).Content | ConvertFrom-Json
    Assert-Equal $linked.status 'linked' 'el sitio verifica el canje'
    $null = Call-Api /v1/pair 401 '' POST @{ code = $publicCode.code; protocol = 2 }
    $null = Call-Api '/v1/search?provider=jamendo' 200 $publicGrant.token
    $publicCatalog = (Call-Api '/v1/search?provider=navidrome' 200 $publicGrant.token).Content | ConvertFrom-Json
    Assert-Equal $publicCatalog.providers.navidrome.status 'disabled' 'biblioteca privada fuera del catálogo público'
    $null = Call-Api '/v1/navidrome/test-song/url' 503 $publicGrant.token
    $null = Call-Api /admin/api/status 401 $publicGrant.token
    $azura = (Call-Api '/v1/search?provider=azuracast&q=test-station' 200 $publicGrant.token).Content | ConvertFrom-Json
    Assert-Equal @($azura.tracks).Count 1 'AzuraCast excluye pistas de menos de 30 segundos'
    Assert-Equal $azura.tracks[0].id 'azuracast:fixture-track' 'AzuraCast incluye una pista de 30 segundos'
    $azuraTrack = (Call-Api '/v1/track?provider=azuracast&id=fixture-track' 200 $publicGrant.token).Content | ConvertFrom-Json
    $null = Call-Api '/v1/track?provider=azuracast&id=fixture-short' 404 $publicGrant.token
    $azuraAudio = $azuraTrack.tracks[0].audio
    $null = Call-Api '/v1/azuracast/fixture-track' 401
    $azuraRange = Call-Api $azuraAudio 206 '' GET $null 'bytes=2-5'
    Assert-Equal $azuraRange.Headers['Content-Range'][0] 'bytes 2-5/16' 'Content-Range de AzuraCast'
    Assert-Equal ([Text.Encoding]::ASCII.GetString($azuraRange.Content)) '2345' 'audio simulado de AzuraCast'
    $null = Call-Api $azuraAudio 416 '' GET $null 'bytes=16-'
    $null = Call-Api /admin 200
    $null = Call-Api /admin/panel.js 200
    $null = Call-Api /admin/api/status 401 $env:AGENT_SECRET
    $null = Call-Api /v1/search 401
    $null = Call-Api /v1/session 401 $env:ADMIN_SECRET POST
    $agent = (Call-Api /v1/session 200 $env:AGENT_SECRET POST).Content | ConvertFrom-Json
    $null = Call-Api '/v1/search?offset=1001' 400 $agent.token
    $null = Call-Api '/v1/search?token=invalido' 401
    $admin = $env:ADMIN_SECRET
    $publicId = ($publicGrant.token -split ':')[2]
    $publicStatus = (Call-Api /admin/api/status 200 $admin).Content | ConvertFrom-Json
    Assert-Equal ($publicStatus.devices | Where-Object id -eq $publicId).status 'active' 'vínculo público visible en el panel'
    $null = Call-Api "/admin/api/devices/$publicId" 204 $admin DELETE
    $revokedReceipt = (Call-Api $receiptPath 200).Content | ConvertFrom-Json
    Assert-Equal $revokedReceipt.status 'expired' 'el sitio detecta la revocación'
    $null = Call-Api '/v1/search?provider=jamendo' 401 $publicGrant.token
    $nav = (Call-Api /admin/api/providers/navidrome/check 200 $admin POST).Content | ConvertFrom-Json
    Assert-Equal $nav.status 'ok' 'ping del proveedor Navidrome simulado'
    $null = Call-Api /admin/api/providers/audius 204 $admin PUT @{ enabled = $false }
    $device = (Call-Api /admin/api/devices 201 $admin POST @{ label = 'Cliente de prueba' }).Content | ConvertFrom-Json
    $handoff = (Call-Api /v1/pair/prepare 200 '' POST @{ code = $device.code }).Content | ConvertFrom-Json
    if ($handoff.code -eq $device.code -or $handoff.expires_in -le 0) { throw 'La portada no devolvió un código temporal nuevo.' }
    $null = Call-Api /v1/pair 401 '' POST @{ code = $device.code; protocol = 2 }
    $grant = (Call-Api /v1/pair 200 '' POST @{ code = $handoff.code; protocol = 2 }).Content | ConvertFrom-Json
    $null = Call-Api /v1/pair 401 '' POST @{ code = $handoff.code; protocol = 2 }
    $session = [uri]::EscapeDataString($grant.token)
    $catalog = (Call-Api "/v1/search?provider=navidrome&q=prueba&token=$session" 200).Content | ConvertFrom-Json
    Assert-Equal $catalog.tracks[0].id 'navidrome:test-song' 'identificador normalizado'
    Assert-Equal $catalog.tracks[0].duration 20 'duración normalizada'
    $selected = (Call-Api "/v1/track?provider=navidrome&id=test-song&token=$session" 200).Content | ConvertFrom-Json
    Assert-Equal $selected.tracks[0].id 'navidrome:test-song' 'recuperación de pista guardada'
    $url = $catalog.tracks[0].audio
    $null = Call-Api "/v1/navidrome/test-song?token=$session" 401
    if ($url.Contains($env:NAVIDROME_TOKEN)) { throw 'Se expuso la credencial de Navidrome.' }
    $media = Call-Api $url 200
    Assert-Equal ([Text.Encoding]::ASCII.GetString($media.Content)) '0123456789abcdef' 'cuerpo de audio simulado'
    $range = Call-Api $url 206 '' GET $null 'bytes=2-5'
    Assert-Equal $range.Headers['Content-Range'][0] 'bytes 2-5/16' 'Content-Range de audio simulado'
    Assert-Equal ([Text.Encoding]::ASCII.GetString($range.Content)) '2345' 'bytes devueltos'
    $rangeError = Call-Api $url 416 '' GET $null 'bytes=16-'
    Assert-Equal $rangeError.Headers['Content-Range'][0] 'bytes */16' 'Content-Range de 416'
    $null = Call-Api $url 400 '' GET $null 'bytes=0-1,2-4'
    $null = Call-Api $catalog.tracks[0].image 200
    $null = Call-Api $url.Replace('/test-song?', '/other-song?') 401
    $renew = (Call-Api "/v1/navidrome/redirect/url?token=$session" 200).Content | ConvertFrom-Json
    $null = Call-Api $renew.audio 502
    $null = Call-Api "/admin/api/devices/$($device.id)" 204 $admin DELETE
    $null = Call-Api "/v1/search?provider=navidrome&token=$session" 401
    $null = Call-Api $url 401
    $null = Call-Api /admin/api/limits 400 $admin PUT @{ global_per_minute = 5; client_per_minute = 8; auth_per_minute = 20 }
    $null = Call-Api /admin/api/limits 204 $admin PUT @{ global_per_minute = 3; client_per_minute = 2; auth_per_minute = 20 }
    Stop-Process -InputObject $backend
    $backend.WaitForExit()
    $backend = Start-Backend
    $status = (Call-Api /admin/api/status 200 $admin).Content | ConvertFrom-Json
    Assert-Equal ($status.providers | Where-Object id -eq 'audius').enabled $false 'proveedor deshabilitado después de reiniciar'
    Assert-Equal $status.limits.global_per_minute 3 'límite persistente después de reiniciar'
    $null = Call-Api '/v1/search?provider=jamendo' 200 $agent.token
    $null = Call-Api '/v1/recommendations?provider=navidrome' 200 $agent.token
    $null = Call-Api '/v1/search?provider=navidrome' 429 $agent.token
    $second = (Call-Api /admin/api/devices 201 $admin POST @{ label = 'Segundo cliente' }).Content | ConvertFrom-Json
    $secondGrant = (Call-Api /v1/pair 200 '' POST @{ code = $second.code; protocol = 2 }).Content | ConvertFrom-Json
    $null = Call-Api '/v1/search?provider=jamendo' 200 $secondGrant.token
    $null = Call-Api '/v1/search?provider=jamendo' 429 $secondGrant.token
    if ($LivePublicCatalog) {
        $null = Call-Api /admin/api/providers/audius 204 $admin PUT @{ enabled = $true }
        foreach ($name in @('audius', 'archive')) {
            $result = (Call-Api "/admin/api/providers/$name/check" 200 $admin POST).Content | ConvertFrom-Json
            $diagnostic = if ($result.error) { " ($($result.error.kind) $($result.error.upstream_code))" }
            Assert-Equal $result.status 'ok' "metadatos reales de $name$diagnostic"
        }
        $null = Call-Api /admin/api/limits 204 $admin PUT @{ global_per_minute = 80; client_per_minute = 20; auth_per_minute = 20 }
        $publicArchive = (Call-Api '/v1/search?provider=archive&q=piano' 200 $agent.token).Content | ConvertFrom-Json
        $licensedTrack = $publicArchive.tracks | Where-Object { $_.license -and $_.download } | Select-Object -First 1
        if (!$licensedTrack) { throw 'La búsqueda de Archive no devolvió pistas con licencia y MP3 disponibles.' }
        $id = [uri]::EscapeDataString($licensedTrack.source_id)
        $freshArchive = (Call-Api "/v1/track?provider=archive&id=$id" 200 $agent.token).Content | ConvertFrom-Json
        Assert-Equal $freshArchive.tracks[0].id $licensedTrack.id 'recuperación de pista con licencia de Archive'
    }

    $null = Call-Api /admin/api/limits 204 $admin PUT @{ global_per_minute = 80; client_per_minute = 20; auth_per_minute = 20 }
    $nextCode = (Call-Api /v1/pair/public 201 '' POST -Origin $base).Content | ConvertFrom-Json
    $nextGrant = (Call-Api /v1/pair 200 '' POST @{ code = $nextCode.code; protocol = 2 }).Content | ConvertFrom-Json
    $nextTrack = (Call-Api '/v1/track?provider=azuracast&id=fixture-track' 200 $nextGrant.token).Content | ConvertFrom-Json

    Stop-Process -InputObject $backend
    $backend.WaitForExit()
    $env:MW_PROVIDERS = 'azuracast'
    $env:MW_PUBLIC_PROVIDERS = 'none'
    $env:NAVIDROME_URL = 'ignored-provider-invalid-url'
    $backend = Start-Backend
    $filtered = (Call-Api '/v1/search?q=test-station' 200 $agent.token).Content | ConvertFrom-Json
    Assert-Equal $filtered.providers.archive.status 'disabled' 'catálogo excluido por el servidor'
    Assert-Equal $filtered.tracks[0].id 'azuracast:fixture-track' 'biblioteca seleccionada disponible para agentes'
    $publicFiltered = (Call-Api '/v1/search?provider=azuracast&q=test-station' 200 $nextGrant.token).Content | ConvertFrom-Json
    Assert-Equal $publicFiltered.providers.azuracast.status 'disabled' 'biblioteca excluida de la vinculación pública'
    $null = Call-Api '/v1/track?provider=azuracast&id=fixture-track' 503 $nextGrant.token
    $null = Call-Api $nextTrack.tracks[0].audio 503
    $null = Call-Api '/v1/navidrome/test-song/url' 503 $agent.token
    $null = Call-Api /admin/api/providers/archive 403 $admin PUT @{ enabled = $true }
    $blockedProbe = (Call-Api /admin/api/providers/archive/check 200 $admin POST).Content | ConvertFrom-Json
    Assert-Equal $blockedProbe.status 'disabled' 'el panel no consulta servicios excluidos'
} finally {
    foreach ($process in @($backend, $fixture)) {
        if ($process -and !$process.HasExited) {
            Stop-Process -InputObject $process -ErrorAction SilentlyContinue
            $process.WaitForExit()
        }
    }
    if (Test-Path -LiteralPath $stateDir) {
        Remove-Item -LiteralPath $fixtureTrack, $catalogFile, $stationDir, $mediaDir
        foreach ($file in @('settings.json', 'settings.tmp', 'analytics.json', 'analytics.tmp')) {
            $path = Join-Path $stateDir $file
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
        }
        Remove-Item -LiteralPath $stateDir
    }
}
