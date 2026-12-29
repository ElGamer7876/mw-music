-- The runner loads the user's configuration before this script.
local config = rawget(_G, "MWMusicConfig")
local origin = type(config) == "table" and config.api_url
local API = type(origin) == "string" and origin:match("^(https://[^/%s?#@]+)/*$")
if not API then
    print("[MW Music] Set api_url to your server's HTTPS origin in the client configuration.")
    return
end
local AUTHOR = type(config.author) == "string" and config.author:match("^%s*(.-)%s*$")
local CLUB = "MiniClubPlayerAutoGen"
local PICKER = "QQMusicTriggerAutoGen"
local PACKAGE = "miniui/miniworld/QQMusicPlayer"
local KEY = "__mwMusicPrivateClient"
local STORAGE = "data/http/mw_music/"
local HISTORY_LIMIT = 20
local PROVIDERS = {jamendo = true, audius = true, archive = true, navidrome = true, azuracast = true}
local ABOUT = "mw-music-about"
local CREDITS = {
    en = {"About", "Created by", "Close"},
    esn = {"Información", "Creado por", "Cerrar"},
    vie = {"Thông tin", "Tạo bởi", "Đóng"},
    ptb = {"Sobre", "Criado por", "Fechar"},
    rus = {"О программе", "Создано", "Закрыть"},
}

if rawget(_G, KEY) then return end
if not threadpool or type(threadpool.work) ~= "function" or type(threadpool.delay) ~= "function" then
    print("[MW Music] El programador de Mini World no está disponible.")
    return
end

local state = {
    history = {}, ids = {}, nextId = 1000000000, pairRevision = 0,
    volume = 1, epoch = os.time(), pendingArt = {}, loadedArt = {}, roomStable = 0,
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
        callback(nil, "Genera un código en " .. API .. " y pega el comando /mw en el buscador.")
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
    if type(code) ~= "string" or #code ~= 48 or not code:match("^%x+$") then
        note("Genera un código de un solo uso en " .. API .. ".")
        return
    end
    state.pairRevision = state.pairRevision + 1
    local revision = state.pairRevision
    request("/v1/pair", { code = code }, function(data, error)
        if revision ~= state.pairRevision then return end
        local lifetime = data and tonumber(data.expires_in)
        if not lifetime or lifetime <= 0 or type(data.token) ~= "string" then
            note(error or "El servidor no autorizó el dispositivo.")
            return
        end
        state.token = data.token
        state.expires = os.time() + lifetime
        note("Dispositivo autorizado.")
        local picker = state.picker
        if picker and picker.model and not picker.model:IsCloseUI() then
            picker:OnClickLeftItem(picker.model.LISTTYPE.RECOMMEND)
        end
    end)
end

local function song(track, expiration, stored)
    if type(track) ~= "table" or not PROVIDERS[track.provider] or type(track.source_id) ~= "string"
        or track.source_id == "" or #track.source_id > 420 or type(track.title) ~= "string"
        or track.title == "" or (not stored and not https(track.audio)) then return end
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

local function readHistory()
    if not JSON or type(JSON.decode) ~= "function" or type(gFunc_readTxtFile) ~= "function" then return end
    local newest
    for slot = 0, 1 do
        local ok, content = pcall(gFunc_readTxtFile, STORAGE .. "history-" .. slot .. ".json")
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
    local written, result = pcall(gFunc_writeTxtFile, STORAGE .. "history-" .. (generation % 2) .. ".json", body)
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

local function language()
    if type(gFunc_getLanguage) == "function" then
        local ok, locale = pcall(gFunc_getLanguage)
        if ok and type(locale) == "string" then
            return CREDITS[locale] or CREDITS.en
        end
    end
    return CREDITS.en
end

local function about(ctrl)
    local box = instance("MINIUIMessageBox")
    local copy = language()
    local content = AUTHOR and AUTHOR ~= "" and (copy[2] .. " " .. AUTHOR) or "MW Music"
    native(box, "ShowMessageBox", 1, "MW Music", content, {copy[3]}, ctrl, {function()
        native(box, "HideMessageBox")
        if visible(ctrl) then native(ctrl.view, "SelectLeftItem", ctrl.model:GetListType()) end
    end})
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
        if button then button:setSelectedIndex(play.started and view.BUTTONSTATE.PLAY or view.BUTTONSTATE.STOP) end
    end
    view:RefreshTime()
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
    local play = { track = track, index = index, position = position or 0, loading = true }
    state.play = play
    updatePlayer(ctrl, true)
    local function failed(error)
        if state.play ~= play then return end
        play.loading = false
        updatePlayer(state.picker, true)
        note(error)
    end
    local function open(url, localFile)
        if state.play ~= play then return end
        local player, engine, readiness = availablePlayer()
        local ok, result
        local mode = localFile and 1 or 0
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
            discard(localFile)
            failed("El reproductor nativo no pudo abrir el audio.")
            return
        end
        play.player, play.engine, play.readiness, play.opened = player, engine, readiness, os.time()
        play.native, play.file = engine == "native", localFile
        volume(state.volume)
    end
    local function playResource(resource)
        if state.play ~= play then return end
        play.track = resource
        local downloader = ns_http and ns_http.func and ns_http.func.downloadFile
        local canStore, exists = pcall(storage)
        if not resource.mwDownload or type(downloader) ~= "function" or not canStore or not exists
            or type(gFunc_renameStdioPath) ~= "function" or type(gFunc_isStdioFileExist) ~= "function" then
            open(resource.song_play_url)
            return
        end
        -- Reutiliza la ruta local comprobada en v4 solo cuando el catálogo permite descargar.
        state.downloadNumber = (state.downloadNumber or 0) + 1
        local path = STORAGE .. "track-" .. state.epoch .. "-" .. state.downloadNumber .. ".mp3"
        local temporary, done = path .. ".tmp", false
        local function fallback()
            if state.play == play then open(resource.song_play_url) end
        end
        local ok = pcall(downloader, resource.mwDownload, temporary, nil, function(_, result)
            if done or state.play ~= play then discard(temporary); return end
            done = true
            if result == 0 and gFunc_isStdioFileExist(temporary) then
                gFunc_renameStdioPath(temporary, path)
                if gFunc_isStdioFileExist(path) then open(path, path); return end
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
    if not https(track.song_play_url) or track.mwProvider == "navidrome" or track.mwProvider == "audius"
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

local function recommendations(ctrl)
    if not visible(ctrl) then return end
    local revision = (ctrl.mwRecRevision or 0) + 1
    ctrl.mwRecRevision = revision
    catalog("/v1/recommendations", "", function(data, error)
        if not visible(ctrl) or revision ~= ctrl.mwRecRevision then return end
        if not data then
            if state.token then note(error) end
            return
        end
        if providerFailed(data) then note("Los proveedores no pudieron responder."); return end
        local tracks = list(data)
        ctrl.model:AddDetailMusicList(tracks)
        ctrl.model:SetMusicList(ctrl.model.LISTTYPE.RECOMMEND, tracks)
        if ctrl.model:GetListType() == ctrl.model.LISTTYPE.RECOMMEND then ctrl:RefreshMusicList() end
    end)
end

local function searchPage(ctrl, query, emptyPages)
    if not visible(ctrl) or ctrl.model:GetIsSearching() or ctrl.mwOffset == nil then return end
    local offset, revision = ctrl.mwOffset, ctrl.mwRevision
    ctrl.model:SetIsSearching(true)
    catalog("/v1/search", "q=" .. encode(query) .. "&offset=" .. offset .. "&", function(data, error)
        if not visible(ctrl) or revision ~= ctrl.mwRevision then return end
        ctrl.model:SetIsSearching(false)
        if type(ShowLoadLoopFrame) == "function" then ShowLoadLoopFrame(false) end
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
    local inheritedLeft = ctrl.OnClickLeftItem
    local inheritedSearchMusic = ctrl.SearchMusic
    local inheritedSearch = view.OnSearchMusic

    if ctrl.define and type(ctrl.define.leftInfos) == "table" then
        local entries = {}
        for _, item in ipairs(ctrl.define.leftInfos) do entries[#entries + 1] = item end
        entries[#entries + 1] = {title = language()[1], type = ABOUT}
        ctrl.define.leftInfos = entries
    end
    function ctrl:OnClickLeftItem(kind)
        if kind == ABOUT then about(self); return end
        inheritedLeft(self, kind)
    end

    function ctrl:Refresh()
        state.picker = self
        self.model:SetMusicList(self.model.LISTTYPE.RECOMMEND, {})
        self.model:SetMusicList(self.model.LISTTYPE.NEAR, state.history)
        self.model:AddDetailMusicList(state.history)
        inheritedRefresh(self)
        updatePlayer(self, true)
    end
    function ctrl:Reset()
        self.mwRevision = (self.mwRevision or 0) + 1
        self.mwRecRevision = (self.mwRecRevision or 0) + 1
        if self.model then
            self.model:SetIsCloseUI(true)
            self.model:SetIsSearching(false)
        end
        if type(ShowLoadLoopFrame) == "function" then ShowLoadLoopFrame(false) end
        inheritedReset(self)
        if state.picker == self then
            state.picker = nil
            state.restorePicker = state.pickerWanted
        end
    end
    function ctrl:RequestRecommendList() recommendations(self) end
    function ctrl:SearchMusic(text)
        if not visible(self) then return end
        if text == nil or text == "" then
            if inheritedSearchMusic then inheritedSearchMusic(self, nil) end
            return
        end
        if type(text) ~= "string" then return end
        local query = text:match("^%s*(.-)%s*$")
        if query == "" then return end
        if #query > 200 then note("La búsqueda admite hasta 200 bytes."); return end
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
        if type(text) == "string" and text:match("^%s*/about%s*$") then
            input:setText("")
            about(ctrl)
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
    function ctrl:SetPlayingMusic(track, index) setTrack(self, track, index) end
    function ctrl:OnButtonStateChange(buttonState)
        local play = state.play
        if not play or play.loading then return end
        if buttonState == self.model.PLAYSTATE.STOP and play.started then
            if operate(play, "Pause") then
                play.position, play.started = clock(play), nil
            else
                note("El reproductor no pudo pausar la pista.")
            end
        elseif buttonState == self.model.PLAYSTATE.PLAY and not play.started then
            if operate(play, "Resume") then
                play.started = os.time()
            else
                local position = play.track.song_play_time > play.position and play.position or 0
                setTrack(self, play.track, play.index, position)
            end
        end
        updatePlayer(self, false)
    end
    function ctrl:OnAddMusic(id)
        local track = self.model:GetMusicDetailByID(id)
        if track and track.mwKey then remember(track); self:RefreshMusicList() end
    end
    function ctrl:OnClickMusicSure()
        local track = self:GetSelectMusic()
        if track and track.mwKey then setTrack(self, track, 1)
        else note("Selecciona una pista.") end
    end
    function ctrl:OnClose()
        state.pickerWanted, state.restorePicker = false, false
        if self.model then self.model:SetIsCloseUI(true) end
        ui:CloseUI(PICKER)
    end
    function ctrl:loadAlbumPic(track)
        if not track or not track.album_pic or not g_photo_root then return end
        local path = g_photo_root .. "mw_music_" .. state.epoch .. "_" .. track.song_id .. ".jpg_"
        local function paint()
            if visible(ctrl) and state.play and state.play.track.song_id == track.song_id then ctrl:refreshAlbumPic(path) end
        end
        if state.loadedArt[path] then paint(); return end
        if state.pendingArt[path] or not ns_http or not ns_http.func or type(ns_http.func.downloadFile) ~= "function" then return end
        if type(gFunc_isStdioFileExist) ~= "function" or type(gFunc_renameStdioPath) ~= "function" then return end
        state.pendingArt[path] = true
        local temp = path .. ".tmp"
        ns_http.func.downloadFile(track.album_pic, temp, nil, function(_, result)
            state.pendingArt[path] = nil
            if result == 0 and gFunc_isStdioFileExist(temp) then
                gFunc_renameStdioPath(temp, path)
                state.loadedArt[path] = gFunc_isStdioFileExist(path)
                if state.loadedArt[path] then paint() end
            end
        end, { filePath = temp })
    end
    model:SetMusicList(model.LISTTYPE.NEAR, state.history)
    model:AddDetailMusicList(state.history)
end

local function openPicker(ui)
    if visible(state.picker) then return true end
    ui:OpenUI("QQMusicTrigger", PACKAGE, PICKER, {callbackSelectMusic = function() end})
    local picker = ui:GetCtrl("QQMusicTrigger")
    if not picker or not picker.model or not picker.view then return false end
    attachPicker(picker, ui)
    picker:Refresh()
    return true
end

local function attachClub(ui, club)
    if club.mwPrivate then return end
    club.mwPrivate = true
    local inheritedVolume = club.OnButtonVoice
    function club:OnButtonVoice()
        if inheritedVolume then inheritedVolume(self) end
        if self.model then volume(self.model:GetVolume()) end
    end
    function club:OpenMusicPlayer()
        state.pickerWanted = true
        state.restorePicker = not openPicker(ui)
        if state.restorePicker then note("El selector de canciones no está disponible.") end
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
        state.restorePicker = state.pickerWanted
        return
    end
    if not root then return end
    state.roomStable = state.roomStable + 1
    if state.roomStable < 2 then return end
    local ui = instance("MiniUIManager")
    if not ui or type(ui.GetCtrl) ~= "function" then return end
    local club = ui:GetCtrl("MiniClubPlayer")
    if not club then
        if state.club then
            state.club, state.picker = nil, nil
            state.restorePicker = state.pickerWanted
        end
        if os.time() >= (state.nextOpen or 0) then
            state.nextOpen = os.time() + 4
            ui:OpenUI("QQMusicPlayer", PACKAGE, CLUB)
            club = ui:GetCtrl("MiniClubPlayer")
        end
    end
    if not club then return end
    state.club = club
    attachClub(ui, club)
    if state.restorePicker and os.time() >= (state.nextPickerOpen or 0) then
        state.nextPickerOpen = os.time() + 4
        if openPicker(ui) then state.restorePicker = false end
    end
end

local function tick()
    refreshScene()
    local play = state.play
    if play and play.player then
        local player = availablePlayer()
        if player ~= play.player then
            play.position, play.started, play.loading, play.player = clock(play), nil, false, nil
            updatePlayer(state.picker, true)
        elseif play.loading then
            local checked, ready = native(play.readiness, "IsMusicReady")
            if checked and ready then
                play.started, play.loading = os.time(), false
                remember(play.track)
                updatePlayer(state.picker, true)
                if visible(state.picker) then state.picker:RefreshMusicList() end
            elseif os.time() - play.opened >= (play.file and 12 or 25) then
                stop(play)
                play.player, play.loading = nil, false
                updatePlayer(state.picker, true)
                note(play.file and "Mini World no pudo leer el archivo de audio local."
                    or "Mini World no recibió audio del proveedor a tiempo.")
            end
        elseif play.started and play.track.song_play_time > 0 and clock(play) >= play.track.song_play_time then
            stop(play)
            play.position, play.started, play.player = 0, nil, nil
            updatePlayer(state.picker, true)
        end
    end

end

local function guardedTick()
    if not pcall(tick) and not state.tickError then
        state.tickError = true
        note("Mini World aún no puede restaurar el reproductor.")
    end
end

local function initialize()
    local scheduler = instance("MiniUIScheduler")
    if not scheduler or type(scheduler.regGloabel) ~= "function" or not scheduler.luaScheduler then
        deferred(2, initialize)
        return
    end
    if not state.schedulerKey then
        readHistory()
        state.schedulerKey = scheduler:regGloabel(guardedTick, 0.5, -1, 0, false)
        state.scheduler = scheduler
    end
    rawset(_G, "MWMusicConnect", pair)
    rawset(_G, "MWMusicVolume", volume)
    rawset(_G, "MWMusicAbout", function() about(state.picker) end)
    note("Genera un código en " .. API .. " y pega el comando /mw en el buscador.")
end

deferred(2, initialize)
