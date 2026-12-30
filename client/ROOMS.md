# Map room playback

Use `RoomMusic.lua` as a server-side map script in the official Mini World editor. Put this configuration before the script. Add audio resources you are authorized to use to the map, then fill in their resource IDs and durations.

```lua
MWRoomMusicConfig = {
    volume = 80,
    tracks = {
        -- Add entries by code, using the map's audio resource IDs.
        -- lobby = { id = YOUR_RESOURCE_ID, title = "Lobby", seconds = YOUR_DURATION },
    },
}
```

The first player to join controls `!mw add <track>` and `!mw next`. The next connected player takes over when the DJ leaves. Anyone can use `!mw queue`. Players who join mid-track hear the next track with the rest of the room. The map script calls `Player:playMusic` for each listener. That interface takes a resource ID, so this mode plays audio packaged with the map. [Mini World audio reference](https://wiki.miniworldgame.com/doku.php?id=developer_center%3Adeveloper_editor%3Ascript%3Asound_event) · [Room and chat events](https://wiki.miniworldgame.com/doku.php?id=developer_center%3Adeveloper_editor%3Alua_event)

## Optional VPS reporting

Set `MW_ROOM_SECRET` on the API to enable the room endpoint. Use a different, random secret. The map works without this endpoint.

In a trusted environment where you have a server-side HTTPS adapter, assign `MWRoomMusicConfig.report`. Send `PUT /v1/rooms/{room}` with the supplied snapshot as JSON and `Authorization: Bearer <MW_ROOM_SECRET>`. Follow the same route with `GET` to read it. The bridge should send `current` as a resource ID or `null` and encode an empty `queue` as `[]`. Never put the bearer into any downloadable or publicly distributed Lua file. Use a unique room ID for each running map instance. The API accepts newer revisions and expires stale data after one hour. It receives a player count and resource IDs. Account UIDs stay in Mini World.
