"use strict";

const http = require("node:http");
const data = Buffer.from("0123456789abcdef");
const song = { id: "test-song", title: "Pista de prueba", artist: "Fixture", duration: 20, coverArt: "al-test" };

function json(response, value) {
  response.writeHead(200, { "Content-Type": "application/json" });
  response.end(JSON.stringify({ "subsonic-response": { status: "ok", ...value } }));
}

http.createServer((request, response) => {
  const url = new URL(request.url, "http://127.0.0.1");
  if (url.searchParams.get("u") !== process.env.NAVIDROME_USER
      || url.searchParams.get("t") !== process.env.NAVIDROME_TOKEN
      || url.searchParams.get("s") !== process.env.NAVIDROME_SALT) {
    response.writeHead(403).end();
    return;
  }
  switch (url.pathname) {
    case "/rest/ping.view":
      json(response, {});
      return;
    case "/rest/search3.view":
      json(response, { searchResult3: { song: url.searchParams.get("songOffset") === "0" ? [song] : [] } });
      return;
    case "/rest/getSong.view":
      json(response, { song: url.searchParams.get("id") === song.id ? song : null });
      return;
    case "/rest/getRandomSongs.view":
      json(response, { randomSongs: { song: [song] } });
      return;
    case "/rest/getCoverArt.view":
      response.writeHead(200, { "Content-Type": "image/png", "Content-Length": 8 });
      response.end(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
      return;
    case "/rest/stream.view":
      break;
    default:
      response.writeHead(404).end();
      return;
  }
  const id = url.searchParams.get("id");
  if (id === "redirect") {
    response.writeHead(302, { Location: "http://127.0.0.1:" + process.argv[2] + "/internal" }).end();
    return;
  }
  if (id !== song.id || url.searchParams.get("format") !== "mp3" || url.searchParams.get("maxBitRate") !== "96") {
    response.writeHead(404).end();
    return;
  }
  const headers = { "Content-Type": "audio/mpeg", "Accept-Ranges": "bytes" };
  if (request.headers.range === "bytes=2-5") {
    response.writeHead(206, { ...headers, "Content-Range": "bytes 2-5/16", "Content-Length": 4 }).end(data.subarray(2, 6));
  } else if (request.headers.range === "bytes=16-") {
    response.writeHead(416, { "Content-Range": "bytes */16" }).end();
  } else {
    response.writeHead(200, { ...headers, "Content-Length": data.length }).end(data);
  }
}).listen(Number(process.argv[2]), "127.0.0.1");
