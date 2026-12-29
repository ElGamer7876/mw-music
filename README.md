# MW Music

Search and play music in Mini World. The web page gives players a one-time code to link the Lua client.

## Server setup

You need Docker with Compose and a hostname with HTTPS. Build the image from the repo root.

```bash
docker build -f deploy/Dockerfile -t mw-music:local .
cp .env.example .env
```

Open `.env` and set `MW_PUBLIC_URL` to your HTTPS origin, such as `https://music.example.com`. Set `SESSION_SECRET` and, if you want the admin panel, `ADMIN_SECRET`. Generate a different secret for each field. Keep `.env` on your server.

```bash
openssl rand -hex 32
docker compose -f deploy/compose.yaml up -d
curl -fsS http://127.0.0.1:19380/health
```

The container listens on port 8080 and Compose publishes it on loopback port 19380. Put your HTTPS proxy in front of it. [Nginx example](deploy/nginx/mw-music.conf.example).

- Use `/` to generate a pairing code and `/admin` to configure providers, limits and devices.
- A pairing code works once and expires after five minutes. The client keeps its session in memory.
- Compose stores server settings in the `state` volume.
- On an installed server, `deploy/mw-music` uses `/opt/mw-music` by default. Set `MW_DEPLOY_DIR` or `MW_ENV_FILE` for a different layout.

### Music sources

| Source | Setup |
| --- | --- |
| Jamendo | Set `JAMENDO_CLIENT_ID`. Tracks use Jamendo's streaming and download permissions. |
| Audius | Public catalogue. Set `AUDIUS_API_KEY` if you use an application key. |
| Internet Archive | Searches Creative Commons MP3s in `opensource_audio`. |
| Navidrome | Set its URL, user, token and salt. Access is issued through the admin panel. |
| AzuraCast | Set `AZURACAST_CATALOG` and `AZURACAST_MEDIA_ROOT`. Mount the selected libraries in read-only mode. Public devices can access the selected tracks. |

Use [the AzuraCast exporter](deploy/azuracast-catalog.py) on the Docker host to index the station slugs you choose. It includes MP3 tracks of at least 30 seconds. Mount the catalogue directory and one `media` directory per station slug, then restart the API after replacing the index.

```bash
sudo python3 deploy/azuracast-catalog.py /path/to/catalog.json station-one station-two
```

## Lua client setup

Copy the client example and put your server's HTTPS origin in `api_url`. `author` is optional and appears in About.

```powershell
Copy-Item client/config.example.lua client/config.local.lua
# Edit client/config.local.lua before building.
pwsh -NoProfile -File client/build.ps1
```

Load `client/MWMusic.local.lua` with the normal script loader of a compatible Mini World Lua runtime.

1. Open the server homepage and select **Generate code**.
2. Open the MW Music search box in Mini World.
3. Paste the full `/mw ...` command into the search box and submit it.

Use `/about` to open the credit dialog. The client keeps its recent tracks on disk and requests a fresh stream link when you play one again. [Runtime details](client/COMPATIBILITY.md).

## Notes

- The selector comes back after a game UI reset or a map change if it was open. Close it from the selector to keep it closed.
- The client bundle contains your local settings. Share the clean sources or build a separate bundle for the server you want people to use.
- The Lua test simulates scene changes and the player. Test the bundle in your own Mini World version before sharing it.

## Tests

```powershell
cargo test --manifest-path backend/Cargo.toml --locked
cargo build --manifest-path backend/Cargo.toml --release --locked
pwsh -NoProfile -File tests/smoke.ps1 -Binary backend/target/release/mw-music.exe
lua tests/client.lua
```

The HTTP smoke test uses Node.js for a local Navidrome fixture. Add `-LivePublicCatalog` to check Audius and Internet Archive metadata.

## License

MW Music source code is available under [MIT](LICENSE). [Space Grotesk license](backend/src/pair/OFL-space-grotesk.txt).
