-- Simula las firmas observadas en Mini World. No reproduce audio.
local openedUrl
MWMusicConfig = {
    api_url = "https://music.example.test/", author = "Example author",
    bio_url = "https://example.test/bio", discord_url = "https://example.test/discord",
    site_url = "https://example.test/home", open_url = function(url)
        if url:match("/home$") then return false end
        openedUrl = url
        return true
    end,
}
local queue, tick = {}, nil
local opened, club, picker, scene = 0, nil, nil, {}
local played, paused, resumed, stopped = 0, 0, 0, 0
local paired, lastGet = false, nil
local files, recordings = {}, {}
local language = "esn"
local uid, menuTrack, menuCover = nil, nil, nil
AccountManager = {getUin = function() return uid end}
g_photo_root = "data/http/fixture-"
local modal, recommendationRequests = nil, 0
local listeners, nextListener = {}, 0
local analytics, privacyRecords = {}, {}
local responses = {
    pair = {token = "catalogo.temporal", expires_in = 3600},
    first = {next_offset = 20, tracks = {
        {id = "jamendo:1", source_id = "1", title = "Una", provider = "jamendo", audio = "https://audio.example/one", download = "https://audio.example/download/one.mp3", duration = 300, image = "https://art.example/one.jpg"},
        {id = "audius:1", source_id = "1", title = "Dos", provider = "audius", audio = "https://audio.example/two", duration = 200},
    }},
    last = {tracks = {
        {id = "audius:1", source_id = "1", title = "Dos", provider = "audius", audio = "https://audio.example/two", duration = 200},
        {id = "audius:2", source_id = "2", title = "Tres", provider = "audius", audio = "https://audio.example/three", duration = 400},
    }},
    recommendations = {tracks = {
        {source_id = "1", title = "Una", provider = "jamendo", audio = "https://audio.example/one", download = "https://audio.example/download/one.mp3", duration = 300},
        {source_id = "2", title = "Siguiente", provider = "jamendo", audio = "https://audio.example/next", download = "https://audio.example/download/one.mp3", duration = 240},
    }},
}

threadpool = {
    work = function(_, callback) callback() end,
    delay = function(_, timeout, callback) queue[#queue + 1] = {timeout, callback} end,
}
MiniHttp = {
    Post = function(url, callback, key, headers, body, ca, priority, connect, timeout)
        if url == "https://music.example.test/v1/analytics" then
            assert(body == "analytics-json" and headers == "Content-Type:application/json")
            callback(204, "")
            return
        end
        assert(url == "https://music.example.test/v1/pair" and headers == "Content-Type:application/json")
        assert(key == "" and ca == "" and priority == 0 and connect == 8 and timeout == 30)
        assert(body == "json de canje" and not paired)
        paired = true
        callback(200, "pair")
    end,
    Get = function(url, callback, key, ca, priority, connect, timeout)
        assert(url:find("token=catalogo.temporal", 1, true))
        assert(key == "" and ca == "" and priority == 0 and connect == 8 and timeout == 30)
        lastGet = url
        if url:find("/v1/recommendations?", 1, true) then
            recommendationRequests = recommendationRequests + 1
            callback(200, "recommendations")
            return
        end
        if url:find("offset=20", 1, true) then callback(200, "last") else callback(200, "first") end
    end,
}
JSON = {
    encode = function(_, value)
        if value.language then
            assert(not value.token and not value.path and not value.title and not value.tracks)
            analytics[#analytics + 1] = value
            return "analytics-json"
        end
        if type(value.enabled) == "boolean" then
            privacyRecords[#privacyRecords + 1] = value
            return "privacy-" .. #privacyRecords
        end
        if value.tracks then
            local first = value.tracks[1]
            assert(value.version == 1 and (first.source_id == "1" or first.provider == "local"))
            assert(not value.tracks[1].audio and not value.tracks[1].download and not value.token)
            local key = "history-" .. value.generation
            recordings[key] = value
            return key
        end
        assert(value.code == string.rep("a", 48) and value.protocol == 2)
        return "json de canje"
    end,
    decode = function(_, body)
        return assert(responses[body] or recordings[body] or privacyRecords[tonumber(body:match("^privacy%-(%d+)$"))])
    end,
}
function gFunc_getLanguage() return language end
function gFunc_isStdioDirExist() return true end
function gFunc_makeStdioDir() end
function gFunc_readTxtFile(path) return files[path] or "" end
function gFunc_writeTxtFile(path, body) files[path] = body end
function gFunc_isStdioFileExist(path) return files[path] ~= nil end
function gFunc_renameStdioPath(before, after) files[after], files[before] = files[before], nil end
function gFunc_deleteStdioFile(path) files[path] = nil end
ns_http = {func = {downloadFile = function(url, path, _, done)
    assert(url == "https://audio.example/download/one.mp3" or url == "https://art.example/one.jpg")
    files[path] = "fixture"
    done({}, 0)
end}}

QQMusicPlayerIns = {
    PlayMusicOperate = function(_, url, mode)
        assert(url:match("^data/http/mw_music/track%-.*%.mp3$") and mode == 1 and files[url])
        played = played + 1
    end,
    PauseMusicOperate = function() paused = paused + 1 end,
    ResumeMusicOperate = function() resumed = resumed + 1 end,
    StopMusicOperate = function() stopped = stopped + 1 end,
    IsMusicReady = function() return true end,
}

local function createPicker()
    local model = { LISTTYPE = {RECOMMEND = 1, NEAR = 2, SEARCH = 3}, PLAYSTATE = {PLAY = 1, STOP = 2}, lists = {}, kind = 1 }
    function model:IsCloseUI() return self.closed end
    function model:SetIsCloseUI(value) self.closed = value end
    function model:SetIsSearching(value) self.searching = value end
    function model:GetIsSearching() return self.searching end
    function model:SetListType(value) self.kind = value end
    function model:GetListType() return self.kind end
    function model:SetSearchText(value) self.search = value end
    function model:GetMusicList(kind) return self.lists[kind] end
    function model:SetMusicList(kind, value)
        if kind == 3 then
            local current = self.lists[kind]
            for _, item in ipairs(value.list) do current.list[#current.list + 1] = item end
            current.count, current.total_count = #current.list, value.total_count
        else
            self.lists[kind] = value
        end
    end
    function model:ClearSearchList() self.lists[3] = {list = {}, count = 0, total_count = 0} end
    model.details = {}
    function model:AddDetailMusicList(tracks)
        for _, track in ipairs(tracks) do self:AddDetailMusic(track) end
    end
    function model:AddDetailMusic(track) self.details[track.song_id] = track end
    function model:GetMusicDetailByID(id) return self.details[id] end
    function model:AddRecentPlay(track) table.insert(self.lists[2], 1, track) end
    function model:SetPlayingMusic(track) self.playingTrack = track end
    function model:SetPlaying(value) self.playing = value end
    function model:SetPlayState(value) self.playState = value end
    local ctrl = {model = model, shown = true, define = {leftInfos = {{title = "Recommendations", type = 1}}}}
    local input = { text = "" }
    function input:getText() return self.text end
    function input:setText(text) self.text = text end
    ctrl.view = {
        widget = {searchEdit = input, bouttonClose = {}, bouttonNext = {
            setVisible = function(self, value) self.shown = value end,
        }}, data = {},
        OnSearchMusic = function() ctrl:SearchMusic(input.text) end,
        SetLoading = function() end, RefreshTime = function() end,
    }
    function ctrl:Refresh() self.model:SetIsCloseUI(false); self:OnClickLeftItem(self.model:GetListType()) end
    function ctrl:OnClickLeftItem(kind)
        self.model:SetListType(kind)
        if kind == 1 then self:RequestRecommendList() end
    end
    function ctrl:Reset() end
    function ctrl:RefreshMusicList() end
    function ctrl:RefreshLeftList() end
    function ctrl:GetSelectMusic() return self.selected end
    return ctrl
end

local scheduler = {
    luaScheduler = {},
    regGloabel = function(_, callback, interval, repeats)
        assert(not tick and interval == 0.5 and repeats == -1)
        tick = callback
        return "simulated-scheduler-key"
    end,
    unreg = function() tick = nil end,
}
local ui = {}
function ui:GetCtrl(kind) if kind == "MiniClubPlayer" then return club end; return picker end
function ui:CloseUI() picker:Reset(); picker.model, picker.view = nil, nil; picker = nil end
function ui:IsShown(kind)
    if kind == "MiniClubPlayerAutoGen" then return club and club.shown or false end
    return picker and picker.shown or false
end
function ui:ShowUI(kind)
    if kind == "MiniClubPlayerAutoGen" then
        assert(club and not club.shown)
        club.shown = true
        menuTrack = nil
    else
        picker.shown = true
        picker:Refresh()
    end
end
function ui:OpenUI(kind, package, controller)
    assert(package == "miniui/miniworld/QQMusicPlayer")
    if kind == "QQMusicPlayer" then
        assert(controller == "MiniClubPlayerAutoGen")
        assert(not club)
        club, opened = {
            shown = true,
            model = {PLAYSTATE = {PLAY = 1, STOP = 2, PAUSE = 3}},
            view = {
                widgets = {m_buoy = {
                    shown = true,
                    isVisible = function(self) return self.shown end,
                    setVisible = function(self, value) self.shown = value end,
                }},
                refreshPlayStateView = function(_, track, mode) if mode == 1 then menuTrack = track end end,
                RefreshRecord = function(_, path) menuCover = path end,
            },
        }, opened + 1
    else
        assert(controller == "QQMusicTriggerAutoGen")
        picker = createPicker()
    end
end

local instances = {
    MiniUIManager = ui, MiniUIScheduler = scheduler,
    MiniUISceneMgr = { getCurrentSceneRootNode = function() return scene end },
    MINIUIMessageBox = {
        ShowMessageBox = function(_, mode, title, content, buttons, _, actions)
            assert(type(title) == "string" and #buttons == #actions)
            modal = {mode = mode, title = title, content = content, buttons = buttons, actions = actions}
        end,
    },
    MiniUIEventDispatcher = {
        addEventListener = function(_, widget, _, callback)
            nextListener = nextListener + 1
            listeners[widget] = {key = nextListener, callback = callback}
            return nextListener
        end,
        removeEventListener = function(_, widget, key)
            assert(listeners[widget].key == key)
            listeners[widget] = nil
        end,
    },
}
function GetInst(name) return instances[name] end

local script = assert(loadfile("client/MWMusic.lua"))
script()
script()
assert(not club and not tick and #queue == 1 and queue[1][1] == 2, "inicialización prematura o duplicada")
queue[1][2]()
tick(); tick(); tick(); tick()
assert(opened == 1)
club:OpenMusicPlayer()
local function hasMenuEntry(kind)
    for _, item in ipairs(picker.define.leftInfos) do
        if item.type == kind then return true end
    end
    return false
end
assert(hasMenuEntry("mw-music-help") and hasMenuEntry("mw-music-get-key"))
picker:OnClickLeftItem("mw-music-help")
assert(modal.title == "Ayuda" and modal.content:find("/queue", 1, true))
picker.view.widget.searchEdit.text = "  /help  "
picker.view:OnSearchMusic()
assert(modal.title == "Ayuda" and picker.view.widget.searchEdit.text == "")
picker:OnClickLeftItem("mw-music-get-key")
assert(modal.title == "Obtener clave" and modal.content:find("https://music.example.test/", 1, true))
modal.actions[1]()
assert(openedUrl == "https://music.example.test/")
local expectedCredits = {
    esn = "Creado por", en = "Created by", vie = "Tạo bởi",
    ptb = "Criado por", rus = "Создано",
}
for locale, prefix in pairs(expectedCredits) do
    language = locale
    picker.view.widget.searchEdit.text = "/about"
    picker.view:OnSearchMusic()
    assert(modal.content == prefix .. " Example author" and modal.mode == 2)
end
language = "esn"
modal.actions[1]()
assert(modal.content == "https://example.test/home", "la página sigue visible si el cargador no abre URL")
MWMusicAbout()
modal.actions[2]()
modal.actions[1]()
assert(openedUrl == "https://example.test/bio")
MWMusicAbout()
modal.actions[2]()
modal.actions[2]()
assert(openedUrl == "https://example.test/discord")
picker.view.widget.searchEdit.text = string.rep("a", 48)
picker.view:OnSearchMusic()
assert(paired and picker.view.widget.searchEdit.text == "", "el código debe canjearse sin persistir en la búsqueda")
assert(not hasMenuEntry("mw-music-get-key"), "la vinculación oculta su botón")
local clientState = rawget(_G, "__mwMusicPrivateClient")
local expires = clientState.expires
clientState.expires = 0
tick()
assert(hasMenuEntry("mw-music-get-key"), "la vinculación vuelve a aparecer al vencer")
clientState.expires = expires
tick()
assert(recommendationRequests == 1 and #picker.model:GetMusicList(1) == 2, "carga recomendaciones al vincular")
picker:OnClickLeftItem(1)
assert(recommendationRequests == 1, "reutiliza la lista enviada por el servidor")
picker:SearchMusic("pista & voz")
assert(lastGet:find("q=pista%20%26%20voz", 1, true))
local data = picker.model:GetMusicList(3)
assert(data.count == 2 and data.total_count == 3)
assert(data.list[1].song_id ~= data.list[2].song_id, "IDs de proveedores distintos")
picker:GetSearchList("pista & voz")
assert(lastGet:find("offset=20", 1, true))
assert(data.count == 3 and data.total_count == 3, "paginación con deduplicación")
picker:OnAddMusic(data.list[1].song_id, data.list[1])
picker:OnClickLeftItem("mw-music-queue")
assert(#picker.model:GetMusicList("mw-music-queue") == 0, "reproducir con el icono nativo no añade otra copia")
picker.selected = data.list[1]
picker:OnClickLeftItem(3)
picker:OnClickLeftItem("mw-music-queue-actions")
assert(modal.title == "Opciones de cola" and modal.buttons[1] == "Añadir selección")
modal.actions[1]()
modal.actions[2]()
assert(#picker.model:GetMusicList("mw-music-queue") == 1, "la cola admite añadir una pista seleccionada")
picker:SetPlayingMusic(data.list[1], 1)
assert(#picker.model:GetMusicList("mw-music-queue") == 0, "al reproducir una pista sale de la cola")
tick()
assert(picker.model.playing and played == 1)
assert(menuTrack and menuTrack.mwKey == "jamendo:1" and menuCover and menuCover:match("%.jpg_$"), "el menú muestra la pista y su carátula")
assert(files["data/http/mw_music/history-1.json"] == "history-1", "se guarda un historial sin URLs ni tokens")
picker.view:bouttonState()
assert(not picker.model.playing and paused == 1)
club:M_playerButtonPlayClick()
assert(picker.model.playing and resumed == 1)
local savedTime = os.time
local later = savedTime() + 5
os.time = function() return later end
local previous = picker
ui:CloseUI()
tick()
assert(opened == 1 and picker and picker ~= previous, "recupera un selector retirado por el juego")
assert(picker.model.playingTrack == data.list[1] and picker.model.playing)
later = later + 5
previous, picker = picker, nil
tick()
assert(picker and picker ~= previous, "detecta que el selector desapareció sin Reset")
later = later + 5
previous = picker
picker.shown = false
club.shown = false
tick()
assert(picker == previous and picker.shown and club.shown, "restaura el botón y el selector que el juego ocultó")
previous = picker
ui:CloseUI()
scene, club = nil, nil
tick()
assert(not picker and opened == 1, "no abre el selector durante la carga del mapa")
scene = {}
later = later + 5
tick(); tick(); tick()
assert(opened == 2 and picker and picker ~= previous, "restaura el selector que estaba abierto")
assert(picker.model.playingTrack == data.list[1] and picker.model.playing)
assert(played == 1 and stopped == 0, "la restauración no reinicia el audio")
picker:OnClose()
assert(picker, "tocar el fondo no cierra el selector")
listeners[picker.view.widget.bouttonClose].callback()
assert(not picker and stopped == 0, "cerrar el selector no reinicia el audio")
local hiddenClub = club
club.shown = false
club.view.widgets.m_buoy.shown = false
tick()
assert(club == hiddenClub and club.shown and club.view.widgets.m_buoy.shown and not picker,
    "recupera el reproductor existente y su botón sin abrir el selector cerrado")
assert(menuTrack == data.list[1] and played == 1, "restaura la pista del menú sin volver a reproducirla")
club.view.widgets.m_buoy.shown = false
tick()
assert(club.view.widgets.m_buoy.shown and not picker, "recupera el acceso flotante aunque el controlador ya esté visible")
later = later + 5
local roomVisible = false
scene = {isVisible = function() return roomVisible end}
club = nil
tick(); tick(); tick()
assert(opened == 2 and not club, "no restaura el panel mientras la escena nueva esté oculta")
roomVisible = true
tick(); tick(); tick()
assert(opened == 3 and not picker, "respeta el cierre manual al cambiar de mapa")
club:OpenMusicPlayer()
assert(picker.model.playingTrack == data.list[1] and picker.model.playing)
assert(picker.model:GetMusicList(2)[1].mwKey == "jamendo:1")
assert(played == 1 and stopped == 0, "el cambio de mapa con el mismo reproductor conserva audio e historial")
assert(recommendationRequests == 1, "restaura recomendaciones sin otra solicitud al cambiar de mapa")
picker:OnClickLeftItem(1)
local recommended = picker.model:GetMusicList(1)
assert(picker.view.widget.bouttonNext.shown)
picker:SetPlayingMusic(recommended[1], 1)
tick()
later = later + 301
tick()
assert(picker.model.playingTrack.mwKey == "jamendo:2", "continúa con la siguiente recomendación al terminar")
listeners[picker.view.widget.bouttonNext].callback()
assert(picker.model.playingTrack.mwKey == "jamendo:1", "el botón Siguiente vuelve al inicio de la lista")
os.time = savedTime
listeners[picker.view.widget.bouttonClose].callback()
rawset(_G, "__mwMusicPrivateClient", nil)
queue, tick, club = {}, nil, nil
script()
queue[1][2]()
tick(); tick(); tick()
club:OpenMusicPlayer()
assert(picker.model:GetMusicList(2)[1].mwKey == "jamendo:1")
assert(not picker.model:GetMusicList(2)[1].song_play_url, "el historial renueva la URL al seleccionar")
local previousScheduler = tick
scheduler.luaScheduler = {}
queue[2][2]()
assert(tick and tick == previousScheduler, "vuelve a registrar el callback si Mini World reemplaza el programador")
uid = 300000001
tick()
assert(#picker.model:GetMusicList(2) == 0, "el historial de otro UID no se mezcla con el anterior")
local ready, triggerPause, triggerResume, triggerOpen = false, 0, 0, 0
local trigger = {
    IsMusicReady = function() return ready end,
    PauseMusicOperate = function() triggerPause = triggerPause + 1 end,
    ResumeMusicOperate = function() triggerResume = triggerResume + 1 end,
}
QQMusicPlayer4Trigger = {GetSingletonPtr = function() return trigger end}
local manager = {
    PlayMusicOperate = function() triggerOpen = triggerOpen + 1 end,
    PauseQQMusic = function() error("el método condicional no debe usarse para pausar") end,
    ResumeQQMusic = function() error("el método condicional no debe usarse para reanudar") end,
}
instances.QQMusicTriggerManager = manager
picker:SetPlayingMusic(data.list[1], 1)
picker.view:bouttonState()
assert(triggerPause == 1 and manager.m_CurState == 2, "el selector envía la pausa durante la carga")
ready = true
tick()
assert(triggerPause == 2 and not picker.model.playing, "el audio queda pausado cuando llega la señal de listo")
club:M_playerButtonPlayClick()
assert(triggerResume == 1 and manager.m_CurState == 1 and picker.model.playing, "el menú reanuda la misma pista")
manager.isPlaying = false
club:M_playerButtonPlayClick()
assert(triggerOpen == 1 and triggerPause == 3 and not picker.model.playing, "la pausa funciona con el estado del gestor desincronizado")
local firstId, nextId = string.rep("a", 64), string.rep("b", 64)
local base = "data/http/mw_music/local/"
local firstPath, nextPath = base .. firstId .. ".mp3", base .. nextId .. ".mp3"
files[base .. "library.json"] = "local-library"
files[firstPath], files[nextPath] = "fixture", "fixture"
responses["local-library"] = {version = 1, tracks = {
    {provider = "local", source_id = firstId, title = "Personal One", artist = "Private Artist", duration = 10},
    {provider = "local", source_id = nextId, title = "Personal Two", duration = 20},
    {provider = "local", source_id = "../other", title = "Invalid", duration = 5},
}}
local playedPath
manager.PlayMusicOperate = function(_, path, mode)
    assert(mode == 1 and files[path], "usa la biblioteca en modo de archivo local")
    playedPath = path
end
local previousRequest = lastGet
local function command(text)
    picker.view.widget.searchEdit.text = text
    picker.view:OnSearchMusic()
end
command("/library two")
assert(#picker.model:GetMusicList("mw-music-library") == 1)
picker:SearchMusic("one")
assert(picker.model:GetMusicList("mw-music-library")[1].mwKey == "local:" .. firstId and lastGet == previousRequest)
command("/library")
local personal = picker.model:GetMusicList("mw-music-library")
assert(#personal == 2 and personal[1].mwKey == "local:" .. firstId)
picker.selected = personal[2]
command("/queue add")
command("/queue")
assert(#picker.model:GetMusicList("mw-music-queue") == 1)
picker:OnClickLeftItem("mw-music-queue-actions")
assert(modal.buttons[1] == "Quitar selección")
modal.actions[1]()
assert(#picker.model:GetMusicList("mw-music-queue") == 0)
command("/queue add")
picker:OnClickLeftItem("mw-music-queue-actions")
modal.actions[2]()
assert(#picker.model:GetMusicList("mw-music-queue") == 1, "vaciar la cola requiere confirmación")
modal.actions[1]()
assert(#picker.model:GetMusicList("mw-music-queue") == 0)
command("/queue add")
local localTime = os.time()
os.time = function() return localTime end
picker:SetPlayingMusic(personal[1], 1)
tick()
assert(playedPath == firstPath and picker.model.playing)
localTime = localTime + 11
tick()
assert(playedPath == nextPath and files[firstPath] and lastGet == previousRequest,
    "la pista local siguiente reproduce sin HTTP y no se borra el archivo original")
localTime = localTime + 310
tick()
assert(#analytics == 0, "las analíticas están desactivadas por defecto")
language = "esn"
picker:OnClickLeftItem("mw-music-privacy")
modal.actions[1]()
command("/queue")
command("/library")
picker:SetPlayingMusic(personal[1], 1)
tick()
localTime = localTime + 300
tick()
assert(#analytics == 1 and analytics[1].language == "esn" and not analytics[1].uid
    and analytics[1].features.local_playback == 1 and analytics[1].startup.under_two_seconds == 1,
    "el permiso de analíticas no autoriza compartir el UID")
command("/privacy")
modal.actions[2]()
command("/queue")
command("/library")
localTime = localTime + 300
tick()
assert(#analytics == 2 and analytics[2].uid == tostring(uid), "el UID requiere un segundo permiso")
command("/privacy")
modal.actions[1]()
command("/queue")
command("/library")
localTime = localTime + 300
tick()
assert(#analytics == 2, "desactivar analíticas descarta las métricas pendientes")
os.time = savedTime
listeners[picker.view.widget.bouttonClose].callback()
rawset(_G, "__mwMusicPrivateClient", nil)
MWMusicConfig = {api_url = ""}
queue, tick, club = {}, nil, nil
script()
queue[1][2]()
tick(); tick(); tick()
club:OpenMusicPlayer()
assert(hasMenuEntry("mw-music-help") and not hasMenuEntry("mw-music-get-key"), "el modo local no pide vincular")
command("/library one")
picker:SetPlayingMusic(picker.model:GetMusicList("mw-music-library")[1], 1)
tick()
assert(playedPath == firstPath and lastGet == previousRequest, "el cliente arranca sin configurar el VPS")
print("OK Lua simulado: reproducción local, cola personal, pausa, canje, recuperación e historial")
