-- Script del mapa para el editor oficial de Mini World.
local config = MWRoomMusicConfig or {}
local tracks = config.tracks or {}
local players, queue = {}, {}
local current, endsAt, revision = nil, nil, 0
local seconds, lastReport = 0, 0
local volume = math.min(100, math.max(0, tonumber(config.volume) or 100))

local function report()
    if type(config.report) ~= "function" then return end
    revision, lastReport = revision + 1, seconds
    local ids = {}
    for i, item in ipairs(queue) do ids[i] = item.id end
    pcall(config.report, {revision = revision, players = #players, current = current and current.id, queue = ids})
end

local function playNext()
    if current then
        for _, player in ipairs(players) do Player:stopMusic(player) end
    end
    current = table.remove(queue, 1)
    endsAt = current and (seconds + current.seconds) or nil
    if current then
        for _, player in ipairs(players) do Player:playMusic(player, current.id, volume, 1, false) end
    end
    report()
end

ScriptSupportEvent:registerEvent("Game.AnyPlayer.EnterGame", function(event)
    local player = event.eventobjid
    if type(player) ~= "number" then return end
    for _, joined in ipairs(players) do if joined == player then return end end
    players[#players + 1] = player
    if players[1] == player then Chat:sendSystemMsg("You control the room queue. Use !mw queue or !mw add <track>.", player) end
    report()
end)

ScriptSupportEvent:registerEvent("Game.AnyPlayer.LeaveGame", function(event)
    for index, player in ipairs(players) do
        if player == event.eventobjid then
            table.remove(players, index)
            if #players == 0 then
                current, endsAt, queue = nil, nil, {}
            elseif index == 1 then
                Chat:sendSystemMsg("You now control the room queue.", players[1])
            end
            report()
            return
        end
    end
end)

ScriptSupportEvent:registerEvent("Game.RunTime", function(event)
    if type(event.second) ~= "number" then return end
    seconds = event.second
    if endsAt and seconds >= endsAt then
        playNext()
    elseif #players > 0 and seconds - lastReport >= 60 then
        report()
    end
end)

ScriptSupportEvent:registerEvent("Player.NewInputContent", function(event)
    if type(event.content) ~= "string" then return end
    local action, code = event.content:match("^!mw%s+(%a+)%s*([%w_%-]*)%s*$")
    if not action then return end
    local player = event.eventobjid
    if type(player) ~= "number" then return end
    if action == "queue" then
        Chat:sendSystemMsg((current and ("Playing: " .. current.title) or "Nothing playing") .. " · Queued: " .. #queue, player)
        return
    end
    if player ~= players[1] then
        Chat:sendSystemMsg("Only the current room DJ can change the queue.", player)
        return
    end
    if action == "next" and code == "" then playNext(); return end
    if action ~= "add" then return end
    local item = tracks[code]
    if type(item) ~= "table" or type(item.id) ~= "number" or item.id < 1 or item.id > 4294967295
        or item.id % 1 ~= 0 or type(item.seconds) ~= "number" or item.seconds < 1
        or item.seconds > 7200 or item.seconds ~= item.seconds or type(item.title) ~= "string" then
        Chat:sendSystemMsg("Unknown track. Use a code supplied by the map owner.", player)
        return
    end
    if #queue >= 30 then Chat:sendSystemMsg("The room queue is full.", player); return end
    queue[#queue + 1] = item
    if current then report() else playNext() end
end)
