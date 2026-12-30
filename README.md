# MW Music

Search and play music in Mini World. The web page gives players a one-time code to link the Lua client.

## Server setup

Use Docker Compose or run the Rust binary directly. For remote clients, give the API an HTTPS hostname and put a TLS reverse proxy in front of it.

### Docker Compose

```bash
docker build -f deploy/Dockerfile -t mw-music:local .
cp .env.example .env
```

Open `.env` and set `MW_PUBLIC_URL` to your HTTPS origin, such as `https://music.example.com`. Set `SESSION_SECRET` and, if you want the admin panel, `ADMIN_SECRET`. Generate a different secret for each field. Keep `.env` on your server.

```bash
openssl rand -hex 32
docker compose --env-file .env -f deploy/compose.yaml up -d
curl -fsS http://127.0.0.1:19380/health
```

By default, Compose publishes container port `8080` on `127.0.0.1:19380` and stores settings in the `state` volume. Set `MW_HOST_IP`, `MW_HOST_PORT`, `MW_IMAGE`, or `MW_RESTART` in `.env` to change the published address, image, or restart policy. If you change the container port, set both `MW_BIND` and `MW_CONTAINER_PORT`. Point your reverse proxy at the published address. [Nginx example](deploy/nginx/mw-music.conf.example).

For an installed Compose project, `deploy/mw-music` uses `/opt/mw-music` and its `.env` by default. Set `MW_DEPLOY_DIR` or `MW_ENV_FILE` for a different layout.

### Native binary

Build it from the repo root. Copy `.env.example` to `.env` and fill in the same URL and secrets. Set `MW_BIND=127.0.0.1:19380` and `MW_STATE_DIR` to an absolute directory writable by the service user.

```bash
cargo build --manifest-path backend/Cargo.toml --release --locked
set -a
. ./.env
set +a
./backend/target/release/mw-music
```

Use shell quoting in `.env` when sourcing it this way. To keep the API running across reboots, use your service manager with the same environment and service user.

- Use `/` to generate a pairing code and `/admin` to configure providers, limits and devices.
- A pairing code works once and expires after five minutes. The client keeps its session in memory.

### Music sources

Use `MW_PROVIDERS` to select the services the server can use. For example, `MW_PROVIDERS=navidrome,azuracast` keeps all searches on those two libraries. Leave it blank for the default set of five or set it to `none` to run without a music source. Credentials and mounts for excluded providers are ignored. The admin panel can pause any provider in the list, and its choices survive restarts.

`MW_PUBLIC_PROVIDERS` selects what a player who pairs from the web page can use. For example, `MW_PUBLIC_PROVIDERS=archive` limits public pairing to Internet Archive. Use `none` for an empty public catalogue. The public list is further limited by `MW_PROVIDERS` and by the panel settings. Navidrome is available to devices paired by an admin and to agents. Restart the native service or run `docker compose --env-file .env -f deploy/compose.yaml up -d` after editing `.env`.

| Source | Setup |
| --- | --- |
| Jamendo | Set `JAMENDO_CLIENT_ID`. Tracks use Jamendo's streaming and download permissions. |
| Audius | Public catalogue. Set `AUDIUS_API_KEY` if you use an application key. |
| Internet Archive | Searches Creative Commons MP3s in `opensource_audio`. |
| Navidrome | Set its URL, user, token and salt. Access is issued through the admin panel. |
| AzuraCast | Set `AZURACAST_CATALOG` and `AZURACAST_MEDIA_ROOT`. Mount the selected libraries in read-only mode for Compose. |

Use [the AzuraCast exporter](deploy/azuracast-catalog.py) on the Docker host to index the station slugs you choose. It includes MP3 tracks of at least 30 seconds. Mount the catalogue directory and one `media` directory per station slug, then restart the API after replacing the index.

```bash
sudo python3 deploy/azuracast-catalog.py /path/to/catalog.json station-one station-two
```

For Compose, add a local override such as `deploy/compose.local.yaml`. Set the AzuraCast paths in `.env` to `/library/catalog/catalog.json` and `/library/media`. Each station directory inside the media root must match its slug in the index.

```yaml
services:
  api:
    volumes:
      - /path/to/catalog-directory:/library/catalog:ro
      - /path/to/station-one/media:/library/media/station-one:ro
      - /path/to/station-two/media:/library/media/station-two:ro
```

Start with `docker compose --env-file .env -f deploy/compose.yaml -f deploy/compose.local.yaml up -d`. Keep the override local if it contains server paths.

## Lua client setup

### Windows installer

Run `MWMusic-Setup.exe` from the download page and pick the game data folder. Setup looks for Roaming profiles `miniworddata410` and `miniworddata999` and uses the Steam installation manifest, including Steam libraries on other drives.

If your compatible Lua loader documents a startup scripts folder, select it during setup. Leave it blank to keep a persistent copy for manual loading. Run a newer setup to update, or remove **MW Music** from **Settings → Apps → Installed apps**. Imported music, history and preferences stay in the data folder.

### Manual setup

Copy the client example and put your server's HTTPS origin in `api_url`. Set `author`, `site_url`, `bio_url`, and `discord_url` if you want a credit and links in About. Supply `open_url` only if your runtime provides a documented URL opener. Otherwise the client displays the address.

```powershell
Copy-Item client/config.example.lua client/config.local.lua
# Edit client/config.local.lua before building.
pwsh -NoProfile -File client/build.ps1
```

Load `client/MWMusic.local.lua` with the normal script loader of a compatible Mini World Lua runtime.

1. Use **Get key** in the player sidebar or open the server homepage.
2. Select **Generate code** on the pairing page.
3. Paste the copied text into the player search box and submit it. A bare key or the full `/mw ...` command both work.

The **Get key** button disappears when the client verifies the link and returns when it expires. Open **About** for creator links and **Help** (or enter `/help` in the search box) for available shortcuts. The client keeps its recent tracks on disk and requests a fresh stream link when you play one again. [Runtime details](client/COMPATIBILITY.md).

### Play local MP3s

The importer copies MP3 files from the folder you choose into your Mini World runtime's `data/http/mw_music/local` directory. Point `-GameDataDirectory` at the existing `data` directory used by your Lua runtime. The importer reads the selected folder and skips duplicate files.

```powershell
pwsh -NoProfile -File client/import-music.ps1 -MusicDirectory 'C:\Music' -GameDataDirectory 'C:\path\to\MiniWorld\data'
```

Open **Local library** and search by title. Select a track and use **Queue actions** to add it. Open **Queue** and use **Queue actions** there to remove a track or clear the list. Local tracks can play before linking to the server. For a local-only client, leave `api_url` blank. Known track durations support automatic advance. You can also use Next when a file has no duration metadata.

The client keeps local filenames and listening history on your device. Local playback and the personal queue work independently of the map room script.

### Optional analytics

Open **Privacy** or enter `/privacy` in the player. Reports start off. If you enable them, the client may send counts of features used, the game language and playback startup ranges to the MW Music server configured in `api_url`. It sends batches at most once every five minutes. Local files, track names, paths and history stay on the device.

Sharing your Mini World UID is a separate choice. The server counts distinct opted-in UIDs per day using a daily keyed tag. The raw UID is discarded after the report is processed. Turn off either choice from the same dialog. The client drops pending reports when consent changes or the Mini World account changes.

For a self-hosted server, set `MW_ANALYTICS_ENABLED=true` to accept reports. The admin panel shows aggregate counts for the most recent 14 UTC days. Old daily buckets are pruned when opening or updating the analytics file. Reports are voluntary indicators of use. If you log request bodies at a reverse proxy, exclude `/v1/analytics`.

## Download site

Build the static home page with the HTTPS origin of your API and its pairing portal. The build puts the same origin into the downloadable Lua client.

```powershell
pwsh -NoProfile -File site/build.ps1 -ApiUrl https://api.example.com
```

To include the Windows installer, run the site build on Windows with Inno Setup 7. Pass `-InnoCompiler 'C:\path\to\ISCC.exe'` to produce `dist/site/site-assets/MWMusic-Setup.exe`. Pass `-ExistingWindowsInstaller` when rebuilding the pages for a site that already serves that file.

Serve `dist/site` from your static web host. The home page is `index.html`, with separate pages at `download/index.html`, `setup/index.html` and `project/index.html`. Keep `site-assets` and `downloads` at the root of the site. To serve it from a dedicated HTTPS host in Nginx, use the [static locations example](deploy/nginx/mw-music-site.locations.conf.example). The **Get key** links open your API's pairing page, where players generate a key and copy the `/mw` command. Each key can be used once within five minutes.

Pass `-Author`, `-BioUrl`, and `-DiscordUrl` to show the creator credit on the page and in the Lua download. `-AuthorUid` adds a Mini World UID to the Lua credit.

Set `MW_SITE_URL` to the public download site's origin on the API server. Pass the same origin as `-SiteUrl` when building the site. The pairing page can then return a linked player to the website, where the Get key button disappears once the API confirms the receipt.

## Releases and rooms

- Use the server and Lua files from the same release. Pairing in 0.2.0 requires protocol 2. [Changelog and archives](CHANGELOG.md).
- For shared audio in a map you own, install the [room script](client/ROOMS.md) through the official editor. Players can listen to the map's audio without running the downloadable client.

## Notes

- The selector comes back after a game UI reset or a map change if it was open. Close it from the selector to keep it closed.
- Recommendations load when you link the client and refresh while the recommendation tab is open. Start a track from that tab to play the remaining recommendations in order, or use Next to skip ahead.
- The client uses recent artists and providers to rank suggestions. It keeps each recognized Mini World UID's history on that device. The UID is never sent to the API as a credential.
- Select a track and enter `/queue add` to add it. Open Queue or enter `/queue` to see it. Next and automatic continuation take queued tracks first.
- The client bundle contains your local settings. Share the clean sources or build a separate bundle for the server you want people to use.
- The Lua test simulates scene changes and the player. Test the bundle in your own Mini World version before sharing it.

## Tests

```powershell
cargo test --manifest-path backend/Cargo.toml --locked
cargo build --manifest-path backend/Cargo.toml --release --locked
pwsh -NoProfile -File tests/smoke.ps1 -Binary backend/target/release/mw-music.exe
lua tests/client.lua
lua tests/room.lua
```

The HTTP smoke test uses Node.js for a local Navidrome fixture. Add `-LivePublicCatalog` to check Audius and Internet Archive metadata.

## License

MW Music source code is available under [MIT](LICENSE). [Space Grotesk license](backend/src/pair/OFL-space-grotesk.txt).
