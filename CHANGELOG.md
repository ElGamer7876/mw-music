# Changelog

## 0.2.0 · Windows setup

- Install and update MW Music from a single Windows executable. Remove it from Windows Settings.

## 0.2.0 · Player controls

- Use the sidebar to manage the personal queue, open the pairing page or check help. Search box shortcuts still work, including `/help`.

## 0.2.0 · Installer and privacy

- Install or uninstall the managed Lua file. The Windows installer detects existing data folders for Roaming profiles and Steam installations.
- Optional analytics share feature counts, the game language and playback startup ranges. Sending a UID is a separate opt-in.

## 0.2.0 · Personal library

- Import MP3s, search the local library and play without a pairing key. Edit the personal queue from the selector.

## 0.2.0 · Client hotfix

- Pause and resume work from both player controls. A pause requested while the track is loading is applied when the native player is ready.
- The floating player button returns when Mini World hides the existing player window. Closing the track selector keeps it closed and restores the floating button.

## 0.2.0

1. Compatibility. Pairing now requires protocol 2. The server also rejects catalog and media credentials issued by the previous protocol. Players must download the current Lua file and generate a fresh key.
2. Player recovery. The Lua client checks for a replaced scheduler or missing selector and restores its callbacks. The now-playing menu uses Mini World's view functions for play state and album artwork.
3. Pairing. The key page waits for the Lua client to redeem the key. The website hides Get key after the API verifies the link.
4. Playback. Add tracks to the local queue. Recommendations use recent artists and providers, with a separate local history for each available Mini World UID.
5. Room playback. Map owners can run a shared queue for packaged audio. The first player to join controls it. The optional VPS route accepts room snapshots from a trusted bridge.

### Known limits

- The room script uses map audio resource IDs. Late arrivals join playback on the next track.
- A Mini World UID names a local history. It is not a server sign-in credential.
- In-game creator links need a loader with a documented URL-opening callback. Otherwise the player displays the address. Links on the website open directly.
- The Lua runtime tests simulate native interfaces. Live compatibility depends on the installed Mini World build.

## 0.1.0 · Archived

- The website did not confirm whether a player had redeemed the key.
- The selector could disappear if Mini World replaced the Lua scheduler or removed an existing UI controller.
- Recommendations used the same feed for everyone.

For an isolated rollback, download the [0.1.0 source ZIP](https://github.com/ElGamer7876/mw-music/archive/f5274f8a8a23cb412653eb084158fcff9fe82f57.zip). Follow its README and build both the server and Lua client on a separate host with a fresh state directory and credentials. The current public server does not accept the archived client.
