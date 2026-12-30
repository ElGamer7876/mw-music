-- The runner loads the user's configuration before this script.
local config = rawget(_G, "MWMusicConfig")
if type(config) ~= "table" then config = {} end
local origin = config.api_url
local API = type(origin) == "string" and origin:match("^(https://[^/%s?#@]+)/*$")
if not API and origin ~= nil and origin ~= "" then
    print("[MW Music] Set api_url to your server's HTTPS origin in the client configuration.")
    return
end
local ONLINE_PROMPT = API and "Abre el botón de vinculación del reproductor para acceder al catálogo."
    or "El catálogo en línea requiere configurar api_url. Abre Biblioteca local para escuchar tus archivos."
local AUTHOR = type(config.author) == "string" and config.author:match("^%s*(.-)%s*$")
local CLUB = "MiniClubPlayerAutoGen"
local PICKER = "QQMusicTriggerAutoGen"
local PACKAGE = "miniui/miniworld/QQMusicPlayer"
local KEY = "__mwMusicPrivateClient"
local STORAGE = "data/http/mw_music/"
local LOCAL_STORAGE = STORAGE .. "local/"
local HISTORY_LIMIT = 20
local LOCAL_LIMIT = 300
local PROVIDERS = {jamendo = true, audius = true, archive = true, navidrome = true, azuracast = true}
local ABOUT = "mw-music-about"
local QUEUE = "mw-music-queue"
local LIBRARY = "mw-music-library"
local PRIVACY = "mw-music-privacy"
local QUEUE_ACTIONS = "mw-music-queue-actions"
local GET_KEY = "mw-music-get-key"
local HELP = "mw-music-help"
local CLIENT_PROTOCOL = 2
local CREDITS = {
    en = {"About", "Created by", "Close"},
    esn = {"Información", "Creado por", "Cerrar"},
    vie = {"Thông tin", "Tạo bởi", "Đóng"},
    ptb = {"Sobre", "Criado por", "Fechar"},
    rus = {"О программе", "Создано", "Закрыть"},
}
local MENU_TEXT = {
    en = {"Queue", "Website", "Links", "Bio", "Discord", "Local library", "Privacy"},
    esn = {"Cola", "Página", "Enlaces", "Bio", "Discord", "Biblioteca local", "Privacidad"},
    vie = {"Hàng đợi", "Trang web", "Liên kết", "Hồ sơ", "Discord", "Nhạc cục bộ", "Quyền riêng tư"},
    ptb = {"Fila", "Site", "Links", "Bio", "Discord", "Biblioteca local", "Privacidade"},
    rus = {"Очередь", "Сайт", "Ссылки", "Профиль", "Discord", "Локальная музыка", "Приватность"},
}
local ACTION_TEXT = {
    en = {
        "Get key", "Help", "Queue actions", "Add selected", "Remove selected", "Clear queue",
        "Clear all tracks from the queue?", "Open pairing page",
        "Generate a key on the pairing page, then paste it into the player search box. It expires in 5 minutes.",
        "Use the sidebar to browse your library, edit the queue or open privacy settings. Select a track before adding or removing it.",
    },
    esn = {
        "Obtener clave", "Ayuda", "Opciones de cola", "Añadir selección", "Quitar selección", "Vaciar cola",
        "¿Quitar todas las pistas de la cola?", "Abrir página de vinculación",
        "Genera una clave en la página de vinculación y pégala en el buscador del reproductor. Vence en 5 minutos.",
        "Usa el menú lateral para abrir tu biblioteca, editar la cola o gestionar tu privacidad. Selecciona una pista antes de añadirla o quitarla.",
    },
    vie = {
        "Lấy mã", "Trợ giúp", "Tùy chọn hàng đợi", "Thêm bài đã chọn", "Xóa bài đã chọn", "Xóa hàng đợi",
        "Xóa tất cả bài hát khỏi hàng đợi?", "Mở trang liên kết",
        "Tạo mã trên trang liên kết rồi dán vào ô tìm kiếm của trình phát. Mã hết hạn sau 5 phút.",
        "Dùng thanh bên để mở thư viện, chỉnh hàng đợi hoặc cài đặt quyền riêng tư. Chọn bài hát trước khi thêm hoặc xóa.",
    },
    ptb = {
        "Obter chave", "Ajuda", "Opções da fila", "Adicionar seleção", "Remover seleção", "Limpar fila",
        "Remover todas as faixas da fila?", "Abrir página de vinculação",
        "Gere uma chave na página de vinculação e cole na busca do player. A chave expira em 5 minutos.",
        "Use o menu lateral para abrir a biblioteca, editar a fila ou gerenciar a privacidade. Selecione uma faixa antes de adicionar ou remover.",
    },
    rus = {
        "Получить ключ", "Помощь", "Управление очередью", "Добавить выбранное", "Удалить выбранное", "Очистить очередь",
        "Удалить все треки из очереди?", "Открыть страницу подключения",
        "Создайте ключ на странице подключения и вставьте его в строку поиска. Ключ действует 5 минут.",
        "В боковом меню можно открыть библиотеку, изменить очередь и настроить приватность. Выберите трек, чтобы добавить или удалить его.",
    },
}

if rawget(_G, KEY) then return end
if not threadpool or type(threadpool.work) ~= "function" or type(threadpool.delay) ~= "function" then
    print("[MW Music] El programador de Mini World no está disponible.")
    return
end

local state = {
    history = {}, ids = {}, nextId = 1000000000, pairRevision = 0,
    volume = 1, epoch = os.time(), pendingArt = {}, loadedArt = {}, roomStable = 0, queue = {},
}
rawset(_G, KEY, state)

local function note(message)
    print("[MW Music] " .. message)
    if type(ShowGameTipsWithoutFilter) == "function" then
        ShowGameTipsWithoutFilter("[MW Music] " .. message, 3)
    end
end

local function deferred(delay, callback)
    threadpool:work(function() threadpool:delay(delay, callback) end)
end

local function encode(text)
    return (text:gsub("([^%w%-_%.~])", function(c) return string.format("%%%02X", string.byte(c)) end))
end

local function instance(name)
    if type(GetInst) ~= "function" then return nil end
    local ok, value = pcall(GetInst, name)
    if ok then return value end
end

local function native(object, method, ...)
    if not object then return false end
    local ok, fn = pcall(function() return object[method] end)
    if not ok or type(fn) ~= "function" then return false end
    return pcall(fn, object, ...)
end

local function https(url)
    return type(url) == "string" and #url <= 2048 and url:match("^https://[^%s]+$") ~= nil
end

local function request(path, payload, callback)
    if not API then callback(nil, ONLINE_PROMPT); return end
    if not MiniHttp or not JSON or type(JSON.decode) ~= "function" then
        callback(nil, "El transporte nativo o JSON no están disponibles.")
        return
    end
    local done = false
    local function finish(data, error, status)
        if done then return end
        done = true
        callback(data, error, status)
    end
    local function complete(status, body)
        threadpool:work(function()
            if done then return end
            if status == 204 and path == "/v1/analytics" then finish({}); return end
            if status ~= 200 or type(body) ~= "string" or #body > 1024 * 1024 then
                finish(nil, "La solicitud al servidor devolvió HTTP " .. tostring(status) .. ".", status)
                return
            end
            local ok, result = pcall(JSON.decode, JSON, body)
            if not ok or type(result) ~= "table" then
                finish(nil, "El servidor devolvió JSON inválido.", status)
                return
            end
            finish(result)
        end)
    end
    local ok
    if payload then
        local encoded, body = pcall(JSON.encode, JSON, payload)
        if encoded and type(body) == "string" and type(MiniHttp.Post) == "function" then
            ok = pcall(MiniHttp.Post, API .. path, complete, "", "Content-Type:application/json", body, "", 0, 8, 30)
        end
    elseif type(MiniHttp.Get) == "function" then
        -- MiniHttp.Get no recibe cabeceras. La URL viaja por HTTPS y el servidor excluye sus argumentos del registro.
        ok = pcall(MiniHttp.Get, API .. path, complete, "", "", 0, 8, 30)
    end
    if not ok then
        finish(nil, "No se pudo iniciar la solicitud HTTPS.")
        return
    end
    deferred(34, function() finish(nil, "El servidor de MW Music no respondió a tiempo.") end)
end

local function catalog(path, arguments, callback)
    local token = state.token
    if not token or state.expires <= os.time() then
        state.token = nil
        callback(nil, ONLINE_PROMPT)
        return
    end
    request(path .. "?" .. arguments .. "token=" .. encode(token), nil, function(data, error, status)
        if state.token ~= token then
            callback(nil, "La autorización cambió. Repite la operación.")
            return
        end
        if status == 401 then
            state.token = nil
            error = "La autorización venció o fue revocada."
        end
        callback(data, error)
    end)
end

local function pair(code)
    if not API then note(ONLINE_PROMPT); return end
    if type(code) ~= "string" or #code ~= 48 or not code:match("^%x+$") then
        note("Genera un código de un solo uso en " .. API .. ".")
        return
    end
    state.pairRevision = state.pairRevision + 1
    local revision = state.pairRevision
    request("/v1/pair", { code = code, protocol = CLIENT_PROTOCOL }, function(data, error, status)
        if revision ~= state.pairRevision then return end
        if status == 426 then
            note("Esta versión del cliente ya no es compatible. Descarga la versión actual.")
            return
        end
        local lifetime = data and tonumber(data.expires_in)
        if not lifetime or lifetime <= 0 or type(data.token) ~= "string" then
            note(error or "El servidor no autorizó el dispositivo.")
            return
        end
        state.token = data.token
        state.expires = os.time() + lifetime
        state.recommendations = nil
        note("Dispositivo autorizado.")
        local picker = state.picker
        if picker and picker.model and not picker.model:IsCloseUI() then
            picker:OnClickLeftItem(picker.model.LISTTYPE.RECOMMEND)
            picker:RefreshLeftList()
        end
    end)
end

local function localPath(id)
    if type(id) == "string" and #id == 64 and id:match("^[0-9a-f]+$") then
        return LOCAL_STORAGE .. id .. ".mp3"
    end
end

local function song(track, expiration, stored)
    if type(track) ~= "table" or type(track.source_id) ~= "string"
        or track.source_id == "" or #track.source_id > 420 or type(track.title) ~= "string"
        or track.title == "" then return end
    if track.provider == "local" then
        if not stored or not localPath(track.source_id) then return end
    elseif not PROVIDERS[track.provider] or (not stored and not https(track.audio)) then
        return
    end
    local key = track.provider .. ":" .. track.source_id
    local id = state.ids[key]
    if not id then
        state.nextId = state.nextId + 1
        id = state.nextId
        state.ids[key] = id
    end
    return {
        song_id = id, song_name = track.title:sub(1, 1280),
        singer_name = type(track.artist) == "string" and track.artist:sub(1, 1280) or "",
        song_play_time = math.max(0, tonumber(track.duration) or 0),
        song_play_url = not stored and track.audio or nil,
        album_pic = not stored and https(track.image) and track.image or nil,
        playable = 1, expire_time = tonumber(expiration),
        mwKey = key, mwSourceId = track.source_id, mwProvider = track.provider,
        mwDownload = not stored and https(track.download) and track.download or nil,
        mwLicense = not stored and track.license or nil,
    }
end

local function localLibrary(filter)
    local tracks, seen = {}, {}
    if not JSON or type(JSON.decode) ~= "function" or type(gFunc_readTxtFile) ~= "function" then return tracks end
    local ok, raw = pcall(gFunc_readTxtFile, LOCAL_STORAGE .. "library.json")
    if not ok or type(raw) ~= "string" or #raw == 0 or #raw > 262144 then return tracks end
    local decoded, data = pcall(JSON.decode, JSON, raw)
    if not decoded or type(data) ~= "table" or data.version ~= 1 or type(data.tracks) ~= "table" then return tracks end
    local query = string.lower(filter or "")
    for i = 1, math.min(#data.tracks, LOCAL_LIMIT) do
        local entry = data.tracks[i]
        if type(entry) == "table" and entry.provider == "local" then
            local track = song(entry, nil, true)
            if track and not seen[track.mwKey] and string.lower(track.song_name):find(query, 1, true) then
                seen[track.mwKey] = true
                tracks[#tracks + 1] = track
            end
        end
    end
    return tracks
end

local function list(data)
    local tracks = {}
    if type(data.tracks) ~= "table" then return tracks end
    for _, track in ipairs(data.tracks) do
        local item = song(track, data.media_expires_at)
        if item then tracks[#tracks + 1] = item end
    end
    return tracks
end

local function storage()
    if type(gFunc_isStdioDirExist) ~= "function" or type(gFunc_makeStdioDir) ~= "function" then return false end
    if not gFunc_isStdioDirExist(STORAGE) then gFunc_makeStdioDir(STORAGE) end
    return gFunc_isStdioDirExist(STORAGE)
end

local function accountUid()
    local ok, uid = native(AccountManager, "getUin")
    if not ok then return end
    if type(uid) == "number" then
        if uid < 1 or uid > 9007199254740991 or uid % 1 ~= 0 then return end
        uid = string.format("%.0f", uid)
    end
    if type(uid) == "string" and #uid <= 16 and uid:match("^[1-9]%d*$") then return uid end
end

local function gameLanguage()
    if type(gFunc_getLanguage) == "function" then
        local ok, locale = pcall(gFunc_getLanguage)
        if ok and CREDITS[locale] then return locale end
    end
    return "other"
end

local function privacyFile()
    return STORAGE .. "privacy-" .. (state.uid or "local") .. ".json"
end

local function clearMetrics()
    state.metrics = {features = {}, startup = {}}
    state.nextReport = os.time() + 300
end

local function readPrivacy()
    state.privacy = {enabled = false, uid = false}
    clearMetrics()
    if not JSON or type(JSON.decode) ~= "function" or type(gFunc_readTxtFile) ~= "function" then return end
    local ok, raw = pcall(gFunc_readTxtFile, privacyFile())
    if not ok or type(raw) ~= "string" or #raw == 0 or #raw > 256 then return end
    local decoded, saved = pcall(JSON.decode, JSON, raw)
    if decoded and type(saved) == "table" and saved.version == 1 and saved.enabled == true then
        state.privacy = {enabled = true, uid = state.uid ~= nil and saved.uid == true}
    end
end

local function savePrivacy(enabled, withUid)
    local choice = {version = 1, enabled = enabled, uid = enabled and withUid and state.uid ~= nil}
    clearMetrics()
    if not enabled then state.privacy.enabled = false end
    if not choice.uid then state.privacy.uid = false end
    local ok, written = pcall(function()
        return storage() and gFunc_writeTxtFile(privacyFile(), JSON:encode(choice)) ~= false
    end)
    if not ok or not written then
        if (not enabled or not choice.uid) and type(gFunc_deleteStdioFile) == "function" then
            pcall(gFunc_deleteStdioFile, privacyFile())
        end
        note("No se pudo guardar la preferencia de privacidad.")
        return
    end
    state.privacy = choice
end

local function countMetric(group, name)
    if not API or not state.privacy or not state.privacy.enabled then return end
    local totals = state.metrics[group]
    totals[name] = math.min(100, (totals[name] or 0) + 1)
end

local function sendMetrics()
    if not API or not state.privacy.enabled or os.time() < state.nextReport or accountUid() ~= state.uid then return end
    local totals = state.metrics
    clearMetrics()
    if not next(totals.features) and not next(totals.startup) then return end
    request("/v1/analytics", {
        language = gameLanguage(), features = next(totals.features) and totals.features or nil,
        startup = next(totals.startup) and totals.startup or nil,
        uid = state.privacy.uid and state.uid or nil,
    }, function() end)
end

local function measureStartup(play, failed)
    if play.measured or play.privacy ~= state.privacy then return end
    play.measured = true
    local seconds = os.time() - play.requestedAt
    local bucket = failed and "failed" or (seconds < 2 and "under_two_seconds"
        or (seconds < 5 and "under_five_seconds" or "five_seconds_or_more"))
    countMetric("startup", bucket)
end

local function historyFile(slot)
    local suffix = state.uid and (state.uid .. "-") or ""
    return STORAGE .. "history-" .. suffix .. slot .. ".json"
end

local function readHistory()
    if not JSON or type(JSON.decode) ~= "function" or type(gFunc_readTxtFile) ~= "function" then return end
    local newest
    for slot = 0, 1 do
        local ok, content = pcall(gFunc_readTxtFile, historyFile(slot))
        if ok and type(content) == "string" and #content > 0 and #content <= 65536 then
            local decoded, data = pcall(JSON.decode, JSON, content)
            if decoded and type(data) == "table" and data.version == 1
                and type(data.generation) == "number" and type(data.tracks) == "table"
                and (not newest or data.generation > newest.generation) then
                newest = data
            end
        end
    end
    if not newest then return end
    state.historyGeneration = newest.generation
    for i = 1, math.min(#newest.tracks, HISTORY_LIMIT) do
        local item = song(newest.tracks[i], nil, true)
        if item then state.history[#state.history + 1] = item end
    end
end

local function remember(item)
    for index, previous in ipairs(state.history) do
        if previous.mwKey == item.mwKey then table.remove(state.history, index); break end
    end
    table.insert(state.history, 1, item)
    if #state.history > HISTORY_LIMIT then table.remove(state.history) end
    if not JSON or type(JSON.encode) ~= "function" or type(gFunc_writeTxtFile) ~= "function" then return end
    local ok, available = pcall(storage)
    if not ok or not available then return end
    local generation = (state.historyGeneration or 0) + 1
    local tracks = {}
    for index, record in ipairs(state.history) do
        tracks[index] = {
            provider = record.mwProvider, source_id = record.mwSourceId,
            title = record.song_name, artist = record.singer_name, duration = record.song_play_time,
        }
    end
    local encoded, body = pcall(JSON.encode, JSON, {version = 1, generation = generation, tracks = tracks})
    if not encoded or type(body) ~= "string" then return end
    local written, result = pcall(gFunc_writeTxtFile, historyFile(generation % 2), body)
    if written and result ~= false then state.historyGeneration = generation end
end

local function providerFailed(data)
    local failed = false
    if type(data.providers) ~= "table" then return false end
    for _, provider in pairs(data.providers) do
        if provider.status == "ok" or provider.status == "partial" then return false end
        if provider.status == "unavailable" then failed = true end
    end
    return failed
end

local function visible(ctrl)
    return ctrl and state.picker == ctrl and ctrl.model and ctrl.view and not ctrl.model:IsCloseUI()
end

local function loadArt(track, paint)
    if not track or not https(track.album_pic) or not g_photo_root then return end
    local path = g_photo_root .. "mw_music_" .. state.epoch .. "_" .. track.song_id .. ".jpg_"
    if state.loadedArt[path] then paint(path); return end
    if state.pendingArt[path] then
        local callbacks = state.pendingArt[path]
        if #callbacks < 8 then callbacks[#callbacks + 1] = paint end
        return
    end
    local downloader = ns_http and ns_http.func and ns_http.func.downloadFile
    if type(downloader) ~= "function" or type(gFunc_isStdioFileExist) ~= "function"
        or type(gFunc_renameStdioPath) ~= "function" then return end
    local temp, callbacks = path .. ".tmp", {paint}
    state.pendingArt[path] = callbacks
    local ok = pcall(downloader, track.album_pic, temp, nil, function(_, result)
        state.pendingArt[path] = nil
        if result == 0 and gFunc_isStdioFileExist(temp) then
            gFunc_renameStdioPath(temp, path)
            state.loadedArt[path] = gFunc_isStdioFileExist(path)
            if state.loadedArt[path] then
                for _, callback in ipairs(callbacks) do callback(path) end
            end
        end
    end, {filePath = temp})
    if not ok then state.pendingArt[path] = nil end
end

local function language()
    local locale = gameLanguage()
    return CREDITS[locale] or CREDITS.en, MENU_TEXT[locale] or MENU_TEXT.en, ACTION_TEXT[locale] or ACTION_TEXT.en
end

local function showGetKey()
    return API ~= nil and (not state.token or state.expires <= os.time())
end

local function openUrl(url)
    if type(config.open_url) == "function" then
        local ok, opened = pcall(config.open_url, url)
        return ok and opened == true
    end
end

local function help(ctrl)
    local box = instance("MINIUIMessageBox")
    local credits, _, actions = language()
    local commands = "/help · /library [filter] · /queue · /queue add|remove|clear · /privacy · /about"
    if API then commands = commands .. " · /mw <key>" end
    local content = actions[10] .. "\n\n" .. commands
    if not native(box, "ShowMessageBox", 1, actions[2], content, {credits[3]}, ctrl,
        {function() native(box, "HideMessageBox") end}) then note(content) end
end

local function getKey(ctrl)
    if not showGetKey() then return end
    local box = instance("MINIUIMessageBox")
    local credits, _, actions = language()
    local url = API .. "/"
    if not native(box, "ShowMessageBox", 2, actions[1], actions[9] .. "\n" .. url,
        {actions[8], credits[3]}, ctrl, {
            function()
                if openUrl(url) then
                    native(box, "HideMessageBox")
                else
                    native(box, "ShowMessageBox", 1, actions[1], actions[9] .. "\n" .. url,
                        {credits[3]}, ctrl, {function() native(box, "HideMessageBox") end})
                end
            end,
            function() native(box, "HideMessageBox") end,
        }) then note(actions[9] .. " " .. url) end
end

local function privacy(ctrl)
    local box = instance("MINIUIMessageBox")
    local _, menu = language()
    local enabled, uid = state.privacy.enabled, state.privacy.uid
    local content = "Optional reports include features used, the game language and playback startup ranges. "
        .. "Sharing your Mini World UID is a separate choice.\nReports: " .. (enabled and "on" or "off")
        .. " · Share UID: " .. (uid and "on" or "off")
    native(box, "ShowMessageBox", 2, menu[7], content,
        {enabled and "Turn reports off" or "Turn reports on", uid and "Keep UID private" or "Share UID"}, ctrl, {
        function() savePrivacy(not enabled, false); privacy(ctrl) end,
        function()
            if not enabled or not state.uid then
                note("Activa las analíticas primero y entra con una cuenta de Mini World.")
                return
            end
            savePrivacy(true, not uid)
            privacy(ctrl)
        end,
    })
end

local function about(ctrl)
    local box = instance("MINIUIMessageBox")
    local copy, menu = language()
    local content = AUTHOR and AUTHOR ~= "" and (copy[2] .. " " .. AUTHOR) or "MW Music"
    local function close()
        native(box, "HideMessageBox")
        if visible(ctrl) then native(ctrl.view, "SelectLeftItem", ctrl.model:GetListType()) end
    end
    local buttons, actions = {}, {}
    local function addLink(url, title)
        if not https(url) then return end
        buttons[#buttons + 1] = title
        actions[#actions + 1] = function()
            if openUrl(url) then close(); return end
            native(box, "ShowMessageBox", 1, "MW Music", url, {copy[3]}, ctrl, {close})
        end
    end
    addLink(config.bio_url, menu[4])
    addLink(config.discord_url, menu[5])
    if https(config.site_url) then
        local linkButtons, linkActions = buttons, actions
        buttons, actions = {}, {}
        addLink(config.site_url, menu[2])
        if #linkButtons > 0 then
            buttons[2] = menu[3]
            actions[2] = function()
                native(box, "ShowMessageBox", #linkButtons == 2 and 2 or 1, "MW Music", content, linkButtons, ctrl, linkActions)
            end
        end
    end
    if #buttons == 0 then buttons, actions = {copy[3]}, {close} end
    native(box, "ShowMessageBox", #buttons == 2 and 2 or 1, "MW Music", content, buttons, ctrl, actions)
end

local function clock(play)
    return play.position + (play.started and math.max(0, os.time() - play.started) or 0)
end

local function updatePlayer(ctrl, repaint)
    local play = state.play
    if not play or not visible(ctrl) then return end
    local model, view = ctrl.model, ctrl.view
    model:AddDetailMusic(play.track)
    model:SetPlayingMusic(play.track, play.index)
    model:SetPlaying(play.started ~= nil)
    model:SetPlayState(play.started and model.PLAYSTATE.PLAY or model.PLAYSTATE.STOP)
    if view.data then view.data.musicPlayTime = clock(play) end
    if repaint then view:SetLoading(play.loading == true) end
    local widgets = view.widget
    if widgets and widgets.bouttonPlay then
        local button = widgets.bouttonPlay:getController("ButtonPlay")
        local canPause = play.started or (play.loading and not play.pauseRequested)
        if button then button:setSelectedIndex(canPause and view.BUTTONSTATE.PLAY or view.BUTTONSTATE.STOP) end
        native(widgets.bouttonPlay, "setTouchable", play.player ~= nil or play.loading or play.logged == true)
    end
    view:RefreshTime()
end

local function updateMenu()
    local club, play = state.club, state.play
    if not club or not club.view or not club.model or not club.model.PLAYSTATE then return end
    local modes = club.model.PLAYSTATE
    local mode = play and (play.started and modes.PLAY or (play.player and not play.loading and modes.PAUSE)) or modes.STOP
    if not play and state.menuClub ~= club then return end
    if state.menuClub == club and state.menuPlay == play and state.menuMode == mode then return end
    state.menuClub, state.menuPlay, state.menuMode = club, play, mode
    native(club.view, "refreshPlayStateView", play and play.track, mode, modes)
    native(club.view, "RefreshRecord")
    if play and mode ~= modes.STOP then
        loadArt(play.track, function(path)
            if state.club == club and state.play == play and state.menuMode ~= modes.STOP then
                native(club.view, "RefreshRecord", path)
            end
        end)
    end
end

local function volume(value)
    value = tonumber(value)
    if not value or value ~= value then return end
    state.volume = math.max(0, math.min(1, value))
    local play = state.play
    if play and play.native and AccountManager then
        local ok, uin = native(AccountManager, "getUin")
        if ok and uin then native(play.player, "SetMusicVolume", state.volume, uin) end
    end
end

local function availablePlayer()
    local ok, trigger = native(QQMusicPlayer4Trigger, "GetSingletonPtr")
    if not ok then trigger = nil end
    local manager = instance("QQMusicTriggerManager")
    if trigger and manager and type(manager.PlayMusicOperate) == "function" then return manager, "trigger", trigger end
    if trigger then return trigger, "trigger_native", trigger end
    if QQMusicPlayerIns then return QQMusicPlayerIns, "native", QQMusicPlayerIns end
end

local function discard(path)
    if path and type(gFunc_deleteStdioFile) == "function" then pcall(gFunc_deleteStdioFile, path) end
end

local function operate(play, action)
    if play.engine == "trigger" and action ~= "Stop" then
        -- El gestor puede omitir PauseQQMusic si su indicador isPlaying quedó desincronizado.
        local ok, result = native(play.readiness, action .. "MusicOperate")
        if not ok or result == false then return false end
        play.player.m_CurState = action == "Pause" and 2 or 1
        play.player.isPlaying = action == "Resume"
        return true
    end
    local method = action .. (play.engine == "trigger" and "QQMusic" or "MusicOperate")
    local ok, result = native(play.player, method)
    return ok and result ~= false
end

local function stop(play)
    if play and play.player then
        if not operate(play, "Stop") then operate(play, "Pause") end
    end
    if play then discard(play.file) end
end

local function setTrack(ctrl, track, index, position)
    if type(track) ~= "table" or not track.mwKey then return end
    stop(state.play)
    local play = { track = track, index = index, position = position or 0, loading = true,
        requestedAt = os.time(), privacy = state.privacy }
    state.play = play
    updatePlayer(ctrl, true)
    local function failed(error)
        if state.play ~= play then return end
        measureStartup(play, true)
        play.loading = false
        updatePlayer(state.picker, true)
        note(error)
    end
    local function open(url, mode, temporaryFile)
        if state.play ~= play then return end
        local player, engine, readiness = availablePlayer()
        local ok, result
        if engine == "native" then
            ok, result = native(player, "PlayMusicOperate", url, mode, math.floor(play.position))
        elseif player then
            play.position = 0
            if engine == "trigger" then
                player.m_CurPlayingMusicId = play.track.song_id
                player.m_CurVolume = state.volume
                player.m_CurIsLoop = false
                player.m_CurState = 1
            end
            ok, result = native(player, "PlayMusicOperate", url, mode, state.volume, false)
        end
        if not ok or result == false then
            discard(temporaryFile)
            failed("El reproductor nativo no pudo abrir el audio.")
            return
        end
        play.player, play.engine, play.readiness, play.opened = player, engine, readiness, os.time()
        play.native, play.isLocal, play.file = engine == "native", mode == 1, temporaryFile
        volume(state.volume)
    end
    local function playResource(resource)
        if state.play ~= play then return end
        play.track = resource
        local downloader = ns_http and ns_http.func and ns_http.func.downloadFile
        local canStore, exists = pcall(storage)
        if not resource.mwDownload or type(downloader) ~= "function" or not canStore or not exists
            or type(gFunc_renameStdioPath) ~= "function" or type(gFunc_isStdioFileExist) ~= "function" then
            open(resource.song_play_url, 0)
            return
        end
        -- Reutiliza la ruta local comprobada en v4 solo cuando el catálogo permite descargar.
        state.downloadNumber = (state.downloadNumber or 0) + 1
        local path = STORAGE .. "track-" .. state.epoch .. "-" .. state.downloadNumber .. ".mp3"
        local temporary, done = path .. ".tmp", false
        local function fallback()
            if state.play == play then open(resource.song_play_url, 0) end
        end
        local ok = pcall(downloader, resource.mwDownload, temporary, nil, function(_, result)
            if done or state.play ~= play then discard(temporary); return end
            done = true
            if result == 0 and gFunc_isStdioFileExist(temporary) then
                gFunc_renameStdioPath(temporary, path)
                if gFunc_isStdioFileExist(path) then open(path, 1, path); return end
            end
            discard(temporary)
            fallback()
        end, {filePath = temporary})
        if not ok and not done then done = true; fallback(); return end
        deferred(45, function()
            if done then return end
            done = true
            fallback()
        end)
    end
    if track.mwProvider == "local" then
        local path = localPath(track.mwSourceId)
        if path and type(gFunc_isStdioFileExist) == "function" and gFunc_isStdioFileExist(path) then
            open(path, 1)
        else
            failed("El MP3 ya no está en tu biblioteca local.")
        end
    elseif not https(track.song_play_url) or track.mwProvider == "navidrome" or track.mwProvider == "audius"
        or track.mwProvider == "azuracast" then
        local query = "provider=" .. encode(track.mwProvider) .. "&id=" .. encode(track.mwSourceId) .. "&"
        catalog("/v1/track", query, function(data, error)
            local found = data and list(data)[1]
            if found then playResource(found)
            else failed(error or "El proveedor no devolvió una pista reproducible.") end
        end)
    else
        playResource(track)
    end
end

local function rankRecommendations(primary, related)
    local artists, providers, played, found, ranked = {}, {}, {}, {}, {}
    for i = 1, math.min(12, #state.history) do
        local recent = state.history[i]
        if PROVIDERS[recent.mwProvider] then
            local artist = string.lower(recent.singer_name or "")
            if artist ~= "" and not artists[artist] then artists[artist] = (13 - i) * 4 end
            providers[recent.mwProvider] = (providers[recent.mwProvider] or 0) + 1
            played[recent.mwKey] = true
        end
    end
    for _, tracks in ipairs({primary, related}) do
        for _, track in ipairs(tracks) do
            if not found[track.mwKey] then
                found[track.mwKey] = true
                local artist = string.lower(track.singer_name or "")
                local score = (artists[artist] or 0) + (providers[track.mwProvider] or 0)
                ranked[#ranked + 1] = {track = track, score = score - (played[track.mwKey] and 60 or 0), order = #ranked + 1}
            end
        end
    end
    table.sort(ranked, function(a, b)
        if a.score == b.score then return a.order < b.order end
        return a.score > b.score
    end)
    local tracks = {}
    for i = 1, math.min(40, #ranked) do tracks[i] = ranked[i].track end
    return tracks
end

local function recommendations(ctrl)
    if not visible(ctrl) then return end
    local function show(picker, tracks)
        if not visible(picker) then return end
        local model = picker.model
        model:AddDetailMusicList(tracks)
        model:SetMusicList(model.LISTTYPE.RECOMMEND, tracks)
        if model:GetListType() == model.LISTTYPE.RECOMMEND then picker:RefreshMusicList() end
    end
    local token = state.token
    if not token or state.expires <= os.time() then show(ctrl, {}); return end
    local feed = state.recommendations
    if not feed or feed.token ~= token then
        feed = {token = token, tracks = {}, refreshAt = 0}
        state.recommendations = feed
    end
    show(ctrl, feed.tracks)
    if feed.loading or feed.refreshAt > os.time() then return end
    feed.loading = true
    catalog("/v1/recommendations", "", function(data, error)
        if state.recommendations ~= feed then return end
        if not data then
            feed.loading, feed.refreshAt = false, os.time() + 15
            if state.token then note(error) end
            return
        end
        if providerFailed(data) then
            feed.loading, feed.refreshAt = false, os.time() + 15
            note("Los proveedores no pudieron responder.")
            return
        end
        local primary = list(data)
        local function finish(related)
            if state.recommendations ~= feed or state.token ~= token then return end
            feed.loading, feed.refreshAt = false, os.time() + 120
            feed.tracks = rankRecommendations(primary, related)
            show(state.picker, feed.tracks)
        end
        for _, recent in ipairs(state.history) do
            local artist = recent.singer_name
            if PROVIDERS[recent.mwProvider] and artist and artist ~= "" and #artist <= 160 then
                catalog("/v1/search", "provider=" .. encode(recent.mwProvider) .. "&q=" .. encode(artist) .. "&", function(result)
                    finish(result and list(result) or {})
                end)
                return
            end
        end
        finish({})
    end)
end

local function nextRecommendation(ctrl, sequence, start)
    for i = start, #sequence do
        local item = sequence[i]
        if item.mwKey and (not state.play or state.play.track.mwKey ~= item.mwKey) then
            setTrack(ctrl, item, i)
            state.play.sequence, state.play.sequenceIndex = sequence, i
            return true
        end
    end
    return false
end

local function playQueue(ctrl)
    local online = state.token and state.expires > os.time()
    for i, track in ipairs(state.queue) do
        if online or track.mwProvider == "local" then
            table.remove(state.queue, i)
            setTrack(ctrl, track, 1)
            if visible(ctrl) then ctrl:RefreshMusicList() end
            return true
        end
    end
    return false
end

local function advance(ctrl)
    if playQueue(ctrl) then return end
    if not state.token or state.expires <= os.time() then
        note(state.play and state.play.track.mwProvider == "local" and "No hay otra pista local en la cola." or ONLINE_PROMPT)
        return
    end
    local play = state.play
    if play and play.sequence and nextRecommendation(ctrl, play.sequence, play.sequenceIndex + 1) then return end
    local feed = state.recommendations
    if feed and feed.token == state.token and nextRecommendation(ctrl, feed.tracks, 1) then return end
    recommendations(ctrl)
    note("No hay otra pista en la cola ni en las recomendaciones.")
end

local function markStarted(play)
    play.started = os.time()
    if not play.logged then
        play.logged = true
        countMetric("features", play.track.mwProvider == "local" and "local_playback" or "online_playback")
        remember(play.track)
    end
end

local function changePlayback(ctrl, pause)
    local play = state.play
    if not play then return end
    if play.loading then
        if (play.pauseRequested == true) ~= pause then
            play.pauseRequested = pause
            if play.player then operate(play, pause and "Pause" or "Resume") end
        end
    elseif pause and play.started then
        if operate(play, "Pause") then
            play.position, play.started = clock(play), nil
            countMetric("features", "pause")
        else
            note("El reproductor no pudo pausar la pista.")
        end
    elseif not pause and not play.started and (play.player or play.logged) then
        if play.player and operate(play, "Resume") then
            markStarted(play)
        else
            local position = play.track.song_play_time > play.position and play.position or 0
            local sequence, sequenceIndex = play.sequence, play.sequenceIndex
            setTrack(ctrl, play.track, play.index, position)
            state.play.sequence, state.play.sequenceIndex = sequence, sequenceIndex
        end
    end
    updatePlayer(ctrl, false)
    updateMenu()
end

local function togglePlayback(ctrl)
    local play = state.play
    if not play or (not play.loading and not play.player and not play.logged) then return false end
    local pause = play.started ~= nil or (play.loading and not play.pauseRequested)
    changePlayback(ctrl, pause)
    return true
end

local function searchPage(ctrl, query, emptyPages)
    if not visible(ctrl) or ctrl.model:GetIsSearching() or ctrl.mwOffset == nil then return end
    local offset, revision = ctrl.mwOffset, ctrl.mwRevision
    ctrl.model:SetIsSearching(true)
    catalog("/v1/search", "q=" .. encode(query) .. "&offset=" .. offset .. "&", function(data, error)
        if not visible(ctrl) or revision ~= ctrl.mwRevision then return end
        ctrl.model:SetIsSearching(false)
        if not data then note(error); return end
        if providerFailed(data) then note("Los proveedores no pudieron responder."); return end
        local nextOffset = tonumber(data.next_offset)
        ctrl.mwOffset = nextOffset and nextOffset > offset and nextOffset or nil
        local tracks, additions = list(data), {}
        for _, track in ipairs(tracks) do
            if not ctrl.mwSeen[track.song_id] then
                ctrl.mwSeen[track.song_id] = true
                additions[#additions + 1] = track
            end
        end
        local model = ctrl.model
        local result = model:GetMusicList(model.LISTTYPE.SEARCH)
        model:AddDetailMusicList(additions)
        model:SetMusicList(model.LISTTYPE.SEARCH, {
            list = additions, total_count = result.count + #additions + (ctrl.mwOffset and 1 or 0),
        })
        if model:GetListType() == model.LISTTYPE.SEARCH then
            ctrl:RefreshMusicList()
            ctrl:RefreshLeftList()
            if #additions == 0 and ctrl.mwOffset and emptyPages < 2 then
                searchPage(ctrl, query, emptyPages + 1)
            elseif result.count == 0 and #additions == 0 then
                note("Sin resultados para esta búsqueda.")
            end
        end
    end)
end

local function attachPicker(ctrl, ui)
    if not ctrl or not ctrl.model or not ctrl.view then return end
    state.picker = ctrl
    if ctrl.mwPrivate then return end
    ctrl.mwPrivate = true
    local model, view = ctrl.model, ctrl.view
    local inheritedRefresh, inheritedReset = ctrl.Refresh, ctrl.Reset
    local inheritedRefreshLeft = ctrl.RefreshLeftList
    local inheritedLeft = ctrl.OnClickLeftItem
    local inheritedSearchMusic = ctrl.SearchMusic
    local inheritedSearch = view.OnSearchMusic
    local inheritedToggle = view.bouttonState
    local closeKey, nextKey, dispatcher
    local closeButton = view.widget and view.widget.bouttonClose
    local nextButton = view.widget and view.widget.bouttonNext

    local function closePicker()
        state.pickerWanted = false
        state.nextOpen = nil
        if ctrl.model then ctrl.model:SetIsCloseUI(true) end
        native(ui, "CloseUI", PICKER)
    end

    local function bindButtons()
        dispatcher = instance("MiniUIEventDispatcher")
        if closeButton and not closeKey then
            local ok, key = native(dispatcher, "addEventListener", closeButton, UIEventType_Click, closePicker)
            if ok then closeKey = key end
        end
        if nextButton and not nextKey then
            local ok, key = native(dispatcher, "addEventListener", nextButton, UIEventType_Click, function()
                if visible(ctrl) then advance(ctrl) end
            end)
            if ok and key then
                nextKey = key
                native(nextButton, "setVisible", true)
            end
        end
    end

    local customEntries = {
        [LIBRARY] = true, [QUEUE] = true, [QUEUE_ACTIONS] = true, [PRIVACY] = true,
        [ABOUT] = true, [HELP] = true, [GET_KEY] = true,
    }
    local function refreshMenuEntries()
        local getKeyVisible = showGetKey()
        if ctrl.mwGetKeyVisible == getKeyVisible then return end
        if not ctrl.define or type(ctrl.define.leftInfos) ~= "table" then return end
        local entries = {}
        for _, item in ipairs(ctrl.define.leftInfos) do
            if not customEntries[item.type] then entries[#entries + 1] = item end
        end
        local credits, menu, actions = language()
        if getKeyVisible then entries[#entries + 1] = {title = actions[1], type = GET_KEY} end
        entries[#entries + 1] = {title = menu[6], type = LIBRARY}
        entries[#entries + 1] = {title = menu[1], type = QUEUE}
        entries[#entries + 1] = {title = actions[3], type = QUEUE_ACTIONS}
        entries[#entries + 1] = {title = menu[7], type = PRIVACY}
        entries[#entries + 1] = {title = credits[1], type = ABOUT}
        entries[#entries + 1] = {title = actions[2], type = HELP}
        ctrl.define.leftInfos = entries
        ctrl.mwGetKeyVisible = getKeyVisible
    end

    local function changeQueue(action)
        if not visible(ctrl) then return end
        if action == "clear" then
            if #state.queue > 0 then countMetric("features", "queue") end
            for i = #state.queue, 1, -1 do state.queue[i] = nil end
            ctrl:RefreshMusicList()
            return
        end
        local selected = ctrl:GetSelectMusic()
        if not selected or not selected.mwKey then
            note("Selecciona una pista.")
            return
        end
        if action == "add" then ctrl:OnAddMusic(selected.song_id); return end
        for i, track in ipairs(state.queue) do
            if track.mwKey == selected.mwKey then
                table.remove(state.queue, i)
                countMetric("features", "queue")
                break
            end
        end
        ctrl:RefreshMusicList()
    end

    local function queueActions()
        local box = instance("MINIUIMessageBox")
        local credits, menu, actions = language()
        local selected = ctrl:GetSelectMusic()
        local content = selected and selected.mwKey and selected.song_name or menu[1]
        if model:GetListType() == QUEUE then
            native(box, "ShowMessageBox", 2, actions[3], content, {actions[5], actions[6]}, ctrl, {
                function() changeQueue("remove") end,
                function()
                    native(box, "ShowMessageBox", 2, actions[3], actions[7], {actions[6], credits[3]}, ctrl, {
                        function() changeQueue("clear") end,
                        function() native(box, "HideMessageBox") end,
                    })
                end,
            })
        else
            native(box, "ShowMessageBox", 2, actions[3], content, {actions[4], menu[1]}, ctrl, {
                function() changeQueue("add") end,
                function()
                    ctrl:OnClickLeftItem(QUEUE)
                    ctrl:RefreshLeftList()
                end,
            })
        end
    end

    refreshMenuEntries()
    function ctrl:RefreshLeftList(...)
        refreshMenuEntries()
        return inheritedRefreshLeft(self, ...)
    end
    function ctrl:OnClickLeftItem(kind)
        if kind == ABOUT then about(self); return end
        if kind == PRIVACY then privacy(self); return end
        if kind == HELP then help(self); return end
        if kind == GET_KEY then getKey(self); return end
        if kind == QUEUE_ACTIONS then queueActions(); return end
        if kind == QUEUE or kind == LIBRARY then
            if kind == LIBRARY and model:GetListType() ~= LIBRARY then countMetric("features", "library") end
            local tracks = kind == QUEUE and state.queue or localLibrary(self.mwLocalFilter)
            model:SetMusicList(kind, tracks)
            model:AddDetailMusicList(tracks)
            model:SetListType(kind)
            self:RefreshMusicList()
            return
        end
        inheritedLeft(self, kind)
    end

    function ctrl:Refresh()
        state.picker = self
        refreshMenuEntries()
        self.model:SetMusicList(self.model.LISTTYPE.NEAR, state.history)
        self.model:AddDetailMusicList(state.history)
        bindButtons()
        inheritedRefresh(self)
        updatePlayer(self, true)
    end
    function ctrl:Reset()
        self.mwRevision = (self.mwRevision or 0) + 1
        if closeKey then native(dispatcher, "removeEventListener", closeButton, closeKey); closeKey = nil end
        if nextKey then native(dispatcher, "removeEventListener", nextButton, nextKey); nextKey = nil end
        if self.model then
            self.model:SetIsCloseUI(true)
            self.model:SetIsSearching(false)
        end
        inheritedReset(self)
        if state.picker == self then
            state.picker = nil
        end
    end
    function ctrl:RequestRecommendList() recommendations(self) end
    function ctrl:SearchMusic(text)
        if not visible(self) then return end
        if model:GetListType() == LIBRARY then
            self.mwLocalFilter = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
            self:OnClickLeftItem(LIBRARY)
            return
        end
        if text == nil or text == "" then
            if inheritedSearchMusic then inheritedSearchMusic(self, nil) end
            return
        end
        if type(text) ~= "string" then return end
        local query = text:match("^%s*(.-)%s*$")
        if query == "" then return end
        if #query > 200 then note("La búsqueda admite hasta 200 bytes."); return end
        if state.token and state.expires > os.time() then countMetric("features", "online_search") end
        local m = self.model
        if m:GetListType() ~= m.LISTTYPE.SEARCH then self.oldListType = m:GetListType() end
        m:SetListType(m.LISTTYPE.SEARCH)
        m:SetSearchText(query)
        m:ClearSearchList()
        m:SetIsSearching(false)
        self.mwRevision = (self.mwRevision or 0) + 1
        self.mwOffset, self.mwSeen = 0, {}
        searchPage(self, query, 0)
    end
    function view:OnSearchMusic()
        if not visible(ctrl) then return end
        local input = self.widget.searchEdit
        local text = input and input:getText()
        local code = type(text) == "string" and text:match("^%s*/mw%s+(%S+)%s*$")
        if type(text) == "string" and showGetKey() then
            local key = text:match("^%s*(%x+)%s*$")
            if key and #key == 48 then code = key end
        end
        local localFilter = type(text) == "string" and text:match("^%s*/library%s+(.-)%s*$")
        if type(text) == "string" and text:match("^%s*/library%s*$") then localFilter = "" end
        if localFilter then
            input:setText("")
            ctrl.mwLocalFilter = localFilter
            ctrl:OnClickLeftItem(LIBRARY)
            ctrl:RefreshLeftList()
            return
        end
        if type(text) == "string" and text:match("^%s*/about%s*$") then
            input:setText("")
            about(ctrl)
            return
        end
        if type(text) == "string" and text:match("^%s*/privacy%s*$") then
            input:setText("")
            privacy(ctrl)
            return
        end
        if type(text) == "string" and text:match("^%s*/help%s*$") then
            input:setText("")
            help(ctrl)
            return
        end
        if type(text) == "string" and text:match("^%s*/queue%s*$") then
            input:setText("")
            ctrl:OnClickLeftItem(QUEUE)
            ctrl:RefreshLeftList()
            return
        end
        local queueAction = type(text) == "string" and text:match("^%s*/queue%s+(%a+)%s*$")
        if queueAction == "add" or queueAction == "remove" or queueAction == "clear" then
            input:setText("")
            changeQueue(queueAction)
            return
        end
        if code then
            input:setText("")
            pair(code)
            return
        end
        inheritedSearch(self)
    end
    function ctrl:GetSearchList(query) searchPage(self, query, 0) end
    function view:bouttonState(...)
        if not togglePlayback(ctrl) and inheritedToggle then inheritedToggle(self, ...) end
    end
    function ctrl:SetPlayingMusic(track, index)
        if not track or not track.mwKey then return end
        for i, queued in ipairs(state.queue) do
            if queued.mwKey == track.mwKey then table.remove(state.queue, i); break end
        end
        setTrack(self, track, index)
        if model:GetListType() == model.LISTTYPE.RECOMMEND then
            local tracks = model:GetMusicList(model.LISTTYPE.RECOMMEND)
            for i, item in ipairs(tracks or {}) do
                if item.mwKey == track.mwKey then state.play.sequence, state.play.sequenceIndex = tracks, i; break end
            end
        end
    end
    function ctrl:OnButtonStateChange(buttonState)
        if buttonState == model.PLAYSTATE.STOP then changePlayback(self, true)
        elseif buttonState == model.PLAYSTATE.PLAY then changePlayback(self, false) end
    end
    function ctrl:OnAddMusic(id, nativePlayback)
        -- El botón nativo de reproducir llama a este método después de iniciar la pista.
        if nativePlayback ~= nil then return end
        local track = self.model:GetMusicDetailByID(id)
        if not track or not track.mwKey then return end
        if #state.queue >= 50 then note("La cola admite hasta 50 pistas."); return end
        for _, queued in ipairs(state.queue) do
            if queued.mwKey == track.mwKey then return end
        end
        state.queue[#state.queue + 1] = track
        countMetric("features", "queue")
        note("Pista añadida a la cola.")
        self:RefreshMusicList()
    end
    function ctrl:OnClickMusicSure()
        local track = self:GetSelectMusic()
        if track and track.mwKey then self:SetPlayingMusic(track, 1)
        else note("Selecciona una pista.") end
    end
    function ctrl:OnClose()
        -- El fondo y la X llaman a OnClose. La X tiene su propio evento para evitar cierres al tocar fuera.
        if not closeKey then closePicker() end
    end
    function ctrl:loadAlbumPic(track)
        loadArt(track, function(path)
            if visible(ctrl) and state.play and state.play.track.song_id == track.song_id then ctrl:refreshAlbumPic(path) end
        end)
    end
    model:SetMusicList(model.LISTTYPE.NEAR, state.history)
    model:AddDetailMusicList(state.history)
end

local function uiShown(ui, name)
    local ok, shown = native(ui, "IsShown", name)
    return not ok or shown == true
end

local function pickerReady(ui, ctrl)
    return visible(ctrl) and ui:GetCtrl("QQMusicTrigger") == ctrl and uiShown(ui, PICKER)
end

local function openPicker(ui)
    if pickerReady(ui, state.picker) then return true end
    local existing = ui:GetCtrl("QQMusicTrigger")
    if existing then
        ui:ShowUI(PICKER)
    else
        ui:OpenUI("QQMusicTrigger", PACKAGE, PICKER, {callbackSelectMusic = function() end})
    end
    local picker = ui:GetCtrl("QQMusicTrigger")
    if not picker or not picker.model or not picker.view then return false end
    local wasAttached = picker.mwPrivate
    attachPicker(picker, ui)
    if not wasAttached or not visible(picker) then picker:Refresh() end
    return pickerReady(ui, picker)
end

local function attachClub(ui, club)
    if club.mwPrivate then return end
    club.mwPrivate = true
    local inheritedVolume = club.OnButtonVoice
    local inheritedPlay, inheritedNext = club.M_playerButtonPlayClick, club.M_playerButtonNextClick
    function club:OnButtonVoice()
        if inheritedVolume then inheritedVolume(self) end
        if self.model then volume(self.model:GetVolume()) end
    end
    function club:M_playerButtonPlayClick(...)
        local play = state.play
        if play and (play.player or play.loading) then togglePlayback(state.picker)
        elseif inheritedPlay then inheritedPlay(self, ...) end
    end
    function club:M_playerButtonNextClick(...)
        local play = state.play
        if play and (play.player or play.loading) then advance(state.picker)
        elseif inheritedNext then inheritedNext(self, ...) end
    end
    function club:OpenMusicPlayer()
        state.pickerWanted = true
        if not openPicker(ui) then note("El selector de canciones no está disponible.") end
    end
end

local function refreshScene()
    local scene = instance("MiniUISceneMgr")
    local ok, root = native(scene, "getCurrentSceneRootNode")
    if not ok then root = nil end
    if state.root ~= root then
        state.root, state.roomStable = root, 0
        -- MiniUISceneMgr removes the UI during a scene change.
        state.club, state.picker = nil, nil
        state.nextOpen, state.nextPickerOpen = nil, nil
        return
    end
    if not root then return end
    local check, shown = native(root, "isVisible")
    if check and not shown then state.roomStable = 0; return end
    state.roomStable = math.min(2, state.roomStable + 1)
    if state.roomStable < 2 then return end
    local ui = instance("MiniUIManager")
    if not ui or type(ui.GetCtrl) ~= "function" then return end
    local club = ui:GetCtrl("MiniClubPlayer")
    if not club or not uiShown(ui, CLUB) then
        state.club = nil
        if os.time() >= (state.nextOpen or 0) then
            state.nextOpen = os.time() + 4
            if club then
                -- El controlador puede seguir registrado aunque el juego oculte la interfaz.
                native(ui, "ShowUI", CLUB)
            else
                native(ui, "OpenUI", "QQMusicPlayer", PACKAGE, CLUB)
            end
            club = ui:GetCtrl("MiniClubPlayer")
            state.menuClub = nil
        end
    end
    if not club or not uiShown(ui, CLUB) then return end
    state.club = club
    attachClub(ui, club)
    if not state.pickerWanted and club.view and club.view.widgets then
        local button = club.view.widgets.m_buoy
        local ok, shown = native(button, "isVisible")
        if ok and not shown then native(button, "setVisible", true) end
    end
    if state.pickerWanted and not pickerReady(ui, state.picker) then
        state.picker = nil
        if os.time() >= (state.nextPickerOpen or 0) then
            state.nextPickerOpen = os.time() + 4
            openPicker(ui)
        end
    end
end

local function tick()
    local uid = accountUid()
    if uid and state.uid ~= uid then
        stop(state.play)
        state.uid, state.history, state.queue, state.historyGeneration = uid, {}, {}, nil
        state.play, state.token, state.recommendations = nil, nil, nil
        state.pairRevision = state.pairRevision + 1
        readHistory()
        readPrivacy()
        if visible(state.picker) then
            local model = state.picker.model
            model:ClearSearchList()
            model:SetPlaying(false)
            model:SetMusicList(model.LISTTYPE.NEAR, state.history)
            model:AddDetailMusicList(state.history)
            state.picker:OnClickLeftItem(model.LISTTYPE.RECOMMEND)
            state.picker:RefreshLeftList()
        end
    end
    sendMetrics()
    refreshScene()
    local picker, feed = state.picker, state.recommendations
    if visible(picker) and picker.mwGetKeyVisible ~= nil and picker.mwGetKeyVisible ~= showGetKey() then
        picker:RefreshLeftList()
    end
    if visible(picker) and picker.model:GetListType() == picker.model.LISTTYPE.RECOMMEND
        and state.token and state.expires > os.time()
        and (not feed or (not feed.loading and feed.refreshAt <= os.time())) then
        recommendations(picker)
    end
    local play = state.play
    if play and play.player then
        local player, _, readiness = availablePlayer()
        if player ~= play.player or readiness ~= play.readiness then
            play.position, play.started, play.loading, play.player = clock(play), nil, false, nil
            updatePlayer(state.picker, true)
        elseif play.loading then
            local checked, ready = native(play.readiness, "IsMusicReady")
            if checked and ready then
                measureStartup(play, false)
                play.loading = false
                if not play.pauseRequested or not operate(play, "Pause") then
                    if play.pauseRequested then note("El reproductor no pudo pausar la pista.") end
                    markStarted(play)
                else
                    countMetric("features", "pause")
                end
                play.pauseRequested = nil
                updatePlayer(state.picker, true)
                if visible(state.picker) then state.picker:RefreshMusicList() end
            elseif os.time() - play.opened >= (play.isLocal and 12 or 25) then
                measureStartup(play, true)
                stop(play)
                play.player, play.loading = nil, false
                updatePlayer(state.picker, true)
                note(play.isLocal and "Mini World no pudo leer el archivo de audio local."
                    or "Mini World no recibió audio del proveedor a tiempo.")
            end
        elseif play.started and play.track.song_play_time > 0 and clock(play) >= play.track.song_play_time then
            local continued = playQueue(state.picker) or (state.token and state.expires > os.time()
                and play.sequence and nextRecommendation(state.picker, play.sequence, play.sequenceIndex + 1))
            if not continued then
                stop(play)
                play.position, play.started, play.player = 0, nil, nil
                updatePlayer(state.picker, true)
            end
        end
    end
    updateMenu()
end

local function guardedTick()
    state.lastTick = os.time()
    if not pcall(tick) and not state.tickError then
        state.tickError = true
        note("Mini World aún no puede restaurar el reproductor.")
    end
end

local function watchScheduler()
    local scheduler = instance("MiniUIScheduler")
    if scheduler and scheduler.luaScheduler then
        local handle = scheduler.luaScheduler
        if not state.schedulerKey or state.scheduler ~= scheduler or state.schedulerHandle ~= handle
            or os.time() - (state.lastTick or 0) >= 6 then
            if state.schedulerKey then native(state.scheduler, "unreg", state.schedulerKey) end
            local ok, key = native(scheduler, "regGloabel", guardedTick, 0.5, -1, 0, false)
            state.schedulerKey = ok and key or nil
            state.scheduler, state.schedulerHandle, state.lastTick = scheduler, handle, os.time()
        end
    end
    deferred(2, watchScheduler)
end

local function initialize()
    state.uid = accountUid()
    readHistory()
    readPrivacy()
    watchScheduler()
    rawset(_G, "MWMusicConnect", pair)
    rawset(_G, "MWMusicVolume", volume)
    rawset(_G, "MWMusicAbout", function() about(state.picker) end)
    note(API and ONLINE_PROMPT or "Abre Biblioteca local para escuchar tus MP3.")
end

deferred(2, initialize)
