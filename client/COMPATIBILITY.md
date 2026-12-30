# Mini World compatibility

MW Music runs in a Lua environment that exposes the Mini World client classes below. The scene and playback tests in this repo use mocks. Game updates can change these interfaces.

| Part | Mini World interface |
| --- | --- |
| Player panel | `MiniUIManager:OpenUI('QQMusicPlayer', 'miniui/miniworld/QQMusicPlayer', 'MiniClubPlayerAutoGen')` and `GetCtrl('MiniClubPlayer')` |
| Selector | `QQMusicTriggerAutoGen` creates the controller, refreshes on show and resets on hide or removal. |
| Playback | `QQMusicTriggerManager:PlayMusicOperate(url, playType, volume, isLoop)` uses `0` for remote URLs and `1` for local files. The game also calls `QQMusicPlayerIns:PlayMusicOperate(url, type, startPos)`. |
| Scene | `MiniUISceneMgr:getCurrentSceneRootNode()` and `MiniUIScheduler:regGloabel(callback, interval, repeatTimes, delay, paused)` |
| HTTP | `MiniHttp.Get(url, callback, secKey, caPath, priority, connectTimeout, timeout)` and `MiniHttp.Post(url, callback, secKey, rawHeaders, body, caPath, priority, connectTimeout, timeout)` |
| Language | `gFunc_getLanguage()` uses keys such as `en`, `esn`, `vie`, `ptb` and `rus`. |
| Creator links | `MINIUIMessageBox:ShowMessageBox` displays the credit. `GetClientInfo():clickCopy(url)` copies a link when available. |

Mini World removes its UI on scene change. MW Music waits for a stable scene, restores the panel and opens a new selector if the player had it open. It also restores a selector hidden or removed in the same scene. Tapping outside the player leaves it open when the native close button is available. The close button clears the request to reopen it. Playback state is kept while the same native player is available.

The history files contain track metadata and provider IDs. The client fetches a fresh audio URL when a saved track is selected. Played tracks enter history after the native player reports readiness.

### Source references

- [Scene manager](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/commonresource/script/miniui/manager/miniuiscenemgr.lua) and [scheduler](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/commonresource/script/miniui/manager/miniuischeduler.lua)
- [Selector lifecycle](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/commonresource/script/miniui/module/ugc/qqmusic/qqmusictrigger/qqmusictriggerautogen.lua) and [playback manager](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/commonresource/script/miniui/module/ugc/qqmusic/qqmusictrigger/qqmusictriggermanager.lua)
- [HTTP functions](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/script/ui/mobile/http.lua) and [language keys](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/tree/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/script/language)
- [Credit dialog](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/commonresource/script/miniui/module/ugc/qqmusic/qqmusicplayer/miniuimessagebox.lua) and [copy-link action](https://github.com/LeMinhVoid-VnxD/DecodeFullMW/blob/ee97d7f4df5ee166721542889b371155055f0b69/01_Nguon_MiniWorld_Data410/02_Lua_Scripts_va_Bang_CSV_script_res/script/miniui/module/commonshare/miniuicommonsharectrl.lua#L90)

The [public editor audio API](https://wiki.miniworldgame.com/doku.php?id=developer_center%3Adeveloper_editor%3Ascript%3Asound_event) plays map resources by ID. This client uses the internal player interface documented above.
