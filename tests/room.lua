local events, reports, audio = {}, {}, {}
ScriptSupportEvent = {registerEvent = function(_, name, callback) events[name] = callback end}
Chat = {sendSystemMsg = function() end}
Player = {
    playMusic = function(_, player, id) audio[#audio + 1] = {player, id} end,
    stopMusic = function() end,
}
MWRoomMusicConfig = {
    tracks = {first = {id = 10, title = "First", seconds = 5}, second = {id = 20, title = "Second", seconds = 5}},
    report = function(value) reports[#reports + 1] = value end,
}
assert(loadfile("client/RoomMusic.lua"))()
local join = events["Game.AnyPlayer.EnterGame"]
local leave = events["Game.AnyPlayer.LeaveGame"]
local chat = events["Player.NewInputContent"]
join({eventobjid = 1})
join({eventobjid = 2})
chat({eventobjid = 2, content = "!mw add first"})
assert(#audio == 0)
chat({eventobjid = 1, content = "!mw add first"})
assert(#audio == 2 and audio[2][2] == 10)
join({eventobjid = 3})
assert(#audio == 2, "late arrivals wait for the next track")
leave({eventobjid = 1})
chat({eventobjid = 2, content = "!mw add second"})
assert(reports[#reports].queue[1] == 20)
events["Game.RunTime"]({second = 5})
assert(#audio == 4 and audio[3][1] == 2 and audio[4][1] == 3 and audio[4][2] == 20)
leave({eventobjid = 2})
leave({eventobjid = 3})
local empty = reports[#reports]
assert(empty.players == 0 and empty.current == nil and #empty.queue == 0)
print("OK room DJ, ownership transfer, shared queue and reports")
