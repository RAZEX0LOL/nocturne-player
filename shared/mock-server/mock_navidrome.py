#!/usr/bin/env python3
"""Minimal Subsonic/Navidrome mock for simulator checks: 1 album, 3 short WAV tracks, PNG covers."""
import hashlib, io, json, math, os, struct, sys, time, wave, zlib
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from itertools import count
from pathlib import Path
from urllib.parse import urlparse, parse_qs

TRACK_SECONDS = float(sys.argv[1]) if len(sys.argv) > 1 else 8
# Пароль, которым подписаны запросы: тестовый, для проверки алгоритма подписи.
PASSWORD = os.environ.get("NOCTURNE_MOCK_PASSWORD", "demo")
RESUMED_WEB = {}
FAIL_STREAMS = set()  # song ids whose stream returns 500 once (retry check)

# 22 кГц, а не телефонные 8: WebKit пропускает 8-килогерцовый звук через Web Audio тишиной, и
# десктопная версия с эквалайзером казалась бы немой, хотя с настоящей музыкой всё в порядке.
def wav(freq, seconds=TRACK_SECONDS, rate=22050):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", int(8000 * math.sin(2 * math.pi * freq * i / rate))) for i in range(int(seconds * rate))))
    return buf.getvalue()

def png(r, g, b, size=64):
    raw = b"".join(b"\x00" + bytes([r, g, b]) * size for _ in range(size))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

SONGS = [{"id": f"t{i}", "title": f"Тестовый трек {i + 1}", "artist": "Mock Artist", "album": "Mock Album",
          "albumId": "al-1", "artistId": "ar-1", "coverArt": "al-1", "duration": TRACK_SECONDS, "track": i + 1, "suffix": "wav", "bitRate": 352, "samplingRate": 22050, "size": int(TRACK_SECONDS * 44100 + 44), "created": f"2026-11-{20 + i:02d}T00:00:00Z"} for i in range(3)]
AUDIO = {s["id"]: wav(330 + 110 * i) for i, s in enumerate(SONGS)}
# Трек не из альбома: его отдаёт только «похожее» — проверка бесконечного воспроизведения.
SIMILAR = {"id": "s9", "title": "Похожий трек", "artist": "Another Artist", "album": "Elsewhere", "albumId": "al-9",
           "artistId": "ar-9", "coverArt": "al-1", "duration": TRACK_SECONDS, "track": 1}
AUDIO[SIMILAR["id"]] = wav(880)
SONG_BY_ID = {s["id"]: s for s in SONGS + [SIMILAR]}
PLAYLISTS = {}
PLAYLIST_NUMBERS = count(1)
RATINGS = {}
UNAVAILABLE_ROUTES = {}
EXPANDED_ALBUM_ROUTES = set()
NATIVE_ACCOUNTS = {}
RECAP_SAMPLE = json.loads((Path(__file__).resolve().parents[1] / "cases/year-recap.json").read_text())["cases"][0]["events"]
SCROBBLES = {}
SCROBBLE_NUMBERS = count(1 + max(row["id"] for row in RECAP_SAMPLE))
PLAY_QUEUES = {}
STARRED = {"t0"}
ALBUM = {"id": "al-1", "name": "Mock Album", "artist": "Mock Artist", "artistId": "ar-1", "coverArt": "al-1", "songCount": 3, "year": 2026}
ARTIST = {"id": "ar-1", "name": "Mock Artist", "albumCount": 1, "coverArt": "al-1"}

# Более одной страницы поиска позволяет проверить новую песню в старом альбоме.
COLLECTION_ALBUMS = [{**ALBUM, "id": f"al-{i}", "name": f"Collection {i}", "songCount": 12}
                     for i in range(50, 1, -1)] + [ALBUM]
COLLECTION_SONGS = [
    {**SONGS[0], "id": f"{album['id']}-t{i}", "title": f"{album['name']} · {i}",
     "albumId": album["id"], "album": album["name"], "track": i, "created": "2026-09-01T00:00:00Z"}
    for album in COLLECTION_ALBUMS[:-1] for i in range(1, 13)
] + SONGS
for song in COLLECTION_SONGS:
    SONG_BY_ID[song["id"]] = song
    AUDIO.setdefault(song["id"], AUDIO["t0"])

def page(items, params, offset, count, default, cap=None):
    start = max(0, int(params.get(offset, 0)))
    size = max(0, int(params.get(count, default)))
    if cap is not None: size = min(size, cap)
    return items[start:start + size]

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def reply(self, body, ctype="application/json", status=200):
        self.send_response(status); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body)))
        self.cors(); self.end_headers(); self.wfile.write(body)

    def audio(self, data, cors=False):
        start, end = 0, len(data) - 1
        byte_range = self.headers.get("Range")
        if byte_range:
            first, _, last = byte_range.removeprefix("bytes=").partition("-")
            if not first.isdecimal() or (last and not last.isdecimal()):
                return self.reply(b"", "audio/wav", 416)
            start = int(first)
            end = min(end, int(last)) if last else end
            if end < start: return self.reply(b"", "audio/wav", 416)
        self.send_response(206 if byte_range else 200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Accept-Ranges", "bytes")
        if byte_range: self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("Content-Length", str(end - start + 1))
        if cors: self.cors()
        self.end_headers(); self.wfile.write(data[start:end + 1])

    def cors(self):
        # Веб-версия ходит сюда с другого порта (Vite), иначе браузер отклонит ответ.
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Expose-Headers", "Content-Length, Content-Range")

    def do_OPTIONS(self):
        self.send_response(204); self.cors(); self.send_header("Content-Length", "0"); self.end_headers()

    # Native API работает и для серверов в подпути. Токен привязан к нему и к пользователю.
    def native(self, method):
        url = urlparse(self.path)
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else {}
        if url.path.endswith("/auth/login") and method == "POST":
            if body.get("password") != PASSWORD: return self.reply(b'{"error":"Invalid credentials"}', status=401)
            owner = (url.path.removesuffix("/auth/login"), body.get("username"))
            token = hashlib.sha256(json.dumps(owner).encode()).hexdigest()
            NATIVE_ACCOUNTS["Bearer " + token] = owner
            return self.reply(json.dumps({"id": "u1", "name": owner[1], "token": token}).encode())
        mount, _, resource = url.path.rstrip("/").rpartition("/api/")
        owner = NATIVE_ACCOUNTS.get(self.headers.get("X-ND-Authorization", ""))
        if not owner or owner[0] != mount: return self.reply(b"{}", status=401)
        if resource == "scrobble" and method == "GET" and not mount.startswith("/legacy-"):
            query = {k: v[0] for k, v in parse_qs(url.query).items()}
            seeds = RECAP_SAMPLE if owner[1] == "test" else []
            rows = seeds + SCROBBLES.get(owner, [])
            lower, upper = int(query.get("from", 0)), int(query.get("to", sys.maxsize))
            rows = [r for r in rows if lower <= r["submissionTime"] <= upper]
            key = "submissionTime" if query.get("_sort") in ("submissionTime", "submission_time") else "id"
            rows.sort(key=lambda r: r[key], reverse=query.get("_order", "ASC").upper() == "DESC")
            return self.reply(json.dumps(rows[int(query.get("_start", 0)):int(query.get("_end", len(rows)))]).encode())
        parts = ("/api/" + resource).split("/")
        if resource == "playlist":
            if method == "GET":
                return self.reply(json.dumps([{"id": pid, "name": p["name"], "rules": p.get("rules")} for pid, p in PLAYLISTS.items()]).encode())
            if method == "POST":
                pid = f"pl{next(PLAYLIST_NUMBERS)}"
                PLAYLISTS[pid] = {"name": body["name"], "songs": [], "rules": body.get("rules"), "public": body.get("public", False)}
                return self.reply(json.dumps({"id": pid}).encode())
        if len(parts) == 4 and parts[2] == "playlist" and parts[3] in PLAYLISTS:
            p = PLAYLISTS[parts[3]]
            if method == "GET": return self.reply(json.dumps({"id": parts[3], "name": p["name"], "rules": p.get("rules"), "public": p.get("public", False)}).encode())
            if method == "PUT":
                p.update({key: body[key] for key in ("name", "rules", "public") if key in body})
                return self.reply(b"{}")
        return self.reply(b"{}", status=404)

    def do_POST(self):
        # Отдельный путь позволяет одному тесту отключить свой сервер, пока другие клиенты онлайн.
        parts = urlparse(self.path).path.strip("/").split("/")
        if len(parts) == 3 and parts[0] == "__test" and parts[1] == "append-album-track" and parts[2]:
            EXPANDED_ALBUM_ROUTES.add(parts[2])
            return self.reply(b"ok", "text/plain")
        outages = {"offline": "*", "album-offline": "getAlbum", "search-offline": "search3"}
        if len(parts) == 3 and parts[0] == "__test" and parts[2] and (parts[1] == "online" or parts[1] in outages):
            if parts[1] == "online": UNAVAILABLE_ROUTES.pop(parts[2], None)
            else: UNAVAILABLE_ROUTES[parts[2]] = outages[parts[1]]
            return self.reply(b"ok", "text/plain")
        return self.native("POST")
    def do_PUT(self): return self.native("PUT")

    @staticmethod
    def smart_songs(rules):
        """Грубая сборка умного плейлиста: «в избранном» — избранные, иначе все; потом лимит."""
        conditions = (rules or {}).get("all") or (rules or {}).get("any") or []
        loved = any(c.get("is", {}).get("loved") is True for c in conditions)
        songs = [s for s in SONGS if s["id"] in STARRED] if loved else list(SONGS)
        return songs[: rules.get("limit") or len(songs)]

    def ok(self, **payload):
        if self.path.startswith("/audit-duration-"):
            # Каталог намеренно сообщает лишние 100 с; аудиофайл остаётся исходным.
            for group, field in (("album", "song"), ("playlist", "entry")):
                if group in payload and field in payload[group]:
                    entries = [{**song, "duration": TRACK_SECONDS + 100} if song["id"] == "t0" else song
                               for song in payload[group][field]]
                    payload[group] = {**payload[group], field: entries}
        self.reply(json.dumps({"subsonic-response": {"status": "ok", "version": "1.16.1", "type": "navidrome",
                              "serverVersion": "0.58.0" if self.path.startswith("/legacy-") else "0.64.0", **payload}}).encode())

    def failed(self, code, message):
        # Subsonic отвечает кодом 200 даже на ошибку: важен status внутри тела.
        body = {"status": "failed", "version": "1.16.1", "error": {"code": code, "message": message}}
        self.reply(json.dumps({"subsonic-response": body}).encode())

    def signed(self, q):
        """Токен из пароля и соли — то же правило, что в shared/spec/api.md."""
        token, salt = q.get("t"), q.get("s")
        if not token or not salt:
            return False
        return token.lower() == hashlib.md5((PASSWORD + salt).encode()).hexdigest()

    def do_GET(self):
        url = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(url.query, keep_blank_values=True).items()}
        endpoint = url.path.rsplit("/", 1)[-1].replace(".view", "")
        route = url.path.strip("/").split("/", 1)[0]
        if UNAVAILABLE_ROUTES.get(route) in ("*", endpoint):
            return self.reply(b"offline", "text/plain", status=503)
        # Интернет-радио — чужой поток без подписи Subsonic и без CORS, как у настоящих станций.
        if "/api/" in url.path: return self.native("GET")
        if url.path in ("/web-resume-fixture", "/web-resume-audio", "/web-resume-status"):
            run = q.get("run", "")
            if not (run.isascii() and run.isalnum() and len(run) <= 16):
                return self.reply(b"invalid run", status=400)
            if url.path == "/web-resume-fixture":
                return self.reply(('<meta name="viewport" content="width=device-width,initial-scale=1">'
                                   '<style>body{margin:0}a{display:block;height:48px}</style>'
                                   f'<a href="/web-resume-audio?run={run}" download>Download audio</a>'
                                   '<script>document.cookie="webimport=active; path=/; max-age=3600";location.hash="ready"</script>').encode(), "text/html")
            if url.path == "/web-resume-status":
                return self.reply(json.dumps(RESUMED_WEB.get(run, [])).encode())
            print("Browser resume fixture", run, "Range", self.headers.get("Range", "none"), flush=True)
            if "webimport=active" not in self.headers.get("Cookie", ""):
                return self.reply(b"Login required", status=403)
            data = AUDIO["t0"]
            byte_range = self.headers.get("Range", "")
            try: start = int(byte_range.removeprefix("bytes=").split("-")[0]) if byte_range else 0
            except ValueError: return self.reply(b"", status=416)
            if not 0 <= start < len(data): return self.reply(b"", status=416)
            RESUMED_WEB.setdefault(run, []).append(start)
            self.send_response(206 if byte_range else 200)
            self.send_header("Content-Type", "audio/wav")
            self.send_header("ETag", '"resume-fixture-v1"')
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Disposition", f'attachment; filename="Resume-{run}.wav"')
            self.send_header("Content-Length", str(len(data) - start))
            if byte_range: self.send_header("Content-Range", f"bytes {start}-{len(data)-1}/{len(data)}")
            self.end_headers()
            if start == 0:
                # Половина тела уже записана, когда UI-тест отправляет приложение в фон.
                middle = len(data) // 2
                self.wfile.write(data[:middle]); self.wfile.flush()
                time.sleep(20)
                start = middle
            try: self.wfile.write(data[start:])
            except (BrokenPipeError, ConnectionResetError): pass
            return
        if url.path == "/web-import-fixture":
            links = (b'<a href="/web-import-fixture?page=files" target="_blank">Open download page</a>' if "page" not in q else
                     b'<a href="/web-import-file" download="Browser named.wav">Download named audio</a><br>'
                     b'<a href="/web-import-file?generic=1">Download attachment</a><br>'
                     b'<a id="slow" href="/web-import-file?slow=1">Download slow audio</a><br>'
                     b'<a href="/web-import-file?invalid=1" download="Fake.wav">Download invalid audio</a><br>'
                     b'<a href="/web-music/Session.wav">Open audio</a>')
            return self.reply(b'<meta name="viewport" content="width=device-width, initial-scale=1">'
                              b'<style>body{margin:0}a{display:block;height:48px;line-height:48px}br{display:none}</style>'
                              + links + b'<script>document.cookie="webimport=active; path=/";'
                              b'const run=new URLSearchParams(location.search).get("run");'
                              b'if(run) for (const a of document.querySelectorAll("a[href]")) {const u=new URL(a.href);'
                              b'if(u.pathname.startsWith("/web-music/")) u.pathname="/web-source-"+encodeURIComponent(run)+"/Session-"+encodeURIComponent(run)+".wav";'
                              b'u.searchParams.set("run", run); a.href=u.href;}'
                              b'history.replaceState(null,"",location.pathname+location.search+"#ready")</script>', "text/html")
        if url.path == "/web-import-file":
            if "webimport=active" not in self.headers.get("Cookie", ""):
                return self.reply(b"Login required", "text/html", 403)
            if "invalid" in q:
                return self.reply(b"<html>Please sign in</html>", "application/octet-stream")
            # Разный звук отличает новый успешный импорт от дубликата при повторном прогоне.
            data = wav(180 + (time.time_ns() % 1000000) / 1000, seconds=1)
            self.send_response(200)
            self.send_header("Content-Type", "audio/wav" if "slow" in q else "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            if "generic" in q:
                self.send_header("Content-Disposition", 'attachment; filename="Browser attachment"')
            if "slow" in q:
                run = q.get("run", "")
                suffix = " " + run if run.isascii() and run.isalnum() and len(run) <= 8 else ""
                self.send_header("Content-Disposition", f'attachment; filename="Browser background{suffix}.wav"')
            self.end_headers()
            if "slow" in q:
                self.wfile.write(data[:4096]); self.wfile.flush()
                time.sleep(8)
                data = data[4096:]
            self.wfile.write(data); return
        if url.path == "/radio" or url.path.startswith(("/web-music/", "/web-source-")):
            return self.audio(next(iter(AUDIO.values())))
        if url.path == "/fail-next-stream":
            FAIL_STREAMS.add(q.get("id", "t2"))
            return self.reply(b"ok", "text/plain")
        indexed = not route.startswith("legacy-")
        if endpoint == "getOpenSubsonicExtensions":
            return self.ok(openSubsonicExtensions=[{"name": "indexBasedQueue", "versions": [1]}] if indexed else [])
        # Подпись проверяется по-настоящему: иначе ошибку в алгоритме заметит только живой Navidrome.
        if not self.signed(q):
            print(time.strftime("%H:%M:%S"), endpoint, "неверная подпись", flush=True)
            return self.failed(40, "Wrong username or password.")
        extra = {k: q[k] for k in ("id", "query", "size", "format", "maxBitRate", "offset", "type", "submission", "name", "genre", "playlistId", "songIdToAdd", "songIndexToRemove") if k in q}
        print(time.strftime("%H:%M:%S"), endpoint, extra, "range=" + self.headers.get("Range", "-"), flush=True)
        if endpoint == "ping": return self.ok()
        if endpoint == "getSong":
            song = SONG_BY_ID.get(q.get("id"))
            return self.ok(song=song) if song else self.failed(70, "Song not found")
        large_collection = route.startswith("collection-")
        albums = COLLECTION_ALBUMS if large_collection else [ALBUM]
        library_songs = COLLECTION_SONGS if large_collection else SONGS
        if route in EXPANDED_ALBUM_ROUTES:
            library_songs = library_songs + [{**SIMILAR, "albumId": ALBUM["id"], "album": ALBUM["name"], "created": "2026-12-01T10:00:00Z"}]
        if endpoint == "getAlbumList2": return self.ok(albumList2={"album": page(albums, q, "offset", "size", 10)})
        if endpoint == "getArtists": return self.ok(artists={"index": [{"name": "M", "artist": [ARTIST]}]})
        if endpoint == "getArtist": return self.ok(artist={**ARTIST, "album": albums})
        if endpoint == "search3":
            # Поиск по подстроке без учёта регистра — как у Navidrome для простых запросов.
            needle = q.get("query", "").lower()
            match = lambda text: needle in (text or "").lower()
            return self.ok(searchResult3={
                "song": page([s for s in library_songs if match(s["title"]) or match(s["artist"])], q, "songOffset", "songCount", 20, 125 if route.startswith("collection-capped-") else None),
                "album": page([a for a in albums if match(a["name"]) or match(a["artist"])], q, "albumOffset", "albumCount", 20),
                "artist": page([ARTIST] if match(ARTIST["name"]) else [], q, "artistOffset", "artistCount", 20),
            })
        if endpoint == "getPlaylists":
            return self.ok(playlists={"playlist": [{"id": pid, "name": p["name"], "songCount": len(p["songs"]), "coverArt": "al-1"} for pid, p in PLAYLISTS.items()]})
        if endpoint == "getPlaylist":
            p = PLAYLISTS[q["id"]]
            entries = self.smart_songs(p["rules"]) if p.get("rules") else [SONG_BY_ID[i] for i in p["songs"]]
            return self.ok(playlist={"id": q["id"], "name": p["name"], "entry": entries})
        if endpoint == "createPlaylist":
            songs = parse_qs(url.query).get("songId", [])
            if "playlistId" in q:
                target = PLAYLISTS.get(q["playlistId"])
                if target is None: return self.failed(70, "Playlist not found")
                target["songs"] = songs
            elif q.get("name"):
                PLAYLISTS[f"pl{next(PLAYLIST_NUMBERS)}"] = {"name": q["name"], "songs": songs}
            else:
                return self.failed(10, "Missing playlistId or name")
            return self.ok()
        if endpoint == "updatePlaylist":
            p = PLAYLISTS[q["playlistId"]]; multi = parse_qs(url.query)
            if "name" in q: p["name"] = q["name"]
            if "public" in q: p["public"] = q["public"].lower() == "true"
            for idx in sorted((int(i) for i in multi.get("songIndexToRemove", [])), reverse=True): p["songs"].pop(idx)
            p["songs"] += multi.get("songIdToAdd", []); return self.ok()
        if endpoint == "deletePlaylist": PLAYLISTS.pop(q["id"], None); return self.ok()
        if endpoint == "getStarred2": return self.ok(starred2={"song": [SONG_BY_ID[i] for i in STARRED], "album": [ALBUM]})
        if endpoint == "star": STARRED.add(q.get("id")) if "id" in q else None; return self.ok()
        if endpoint == "unstar": STARRED.discard(q.get("id")); return self.ok()
        if endpoint == "getGenres": return self.ok(genres={"genre": [{"value": "Ambient", "albumCount": 1, "songCount": 3}]})
        if endpoint == "getTopSongs": return self.ok(topSongs={"song": SONGS[::-1]})
        if endpoint == "getLyricsBySongId":
            if url.path.startswith("/player-fit-") and q.get("id") == "t1":
                return self.ok(lyricsList={"structuredLyrics": [{"lang": "rus", "synced": False, "line": [
                    {"value": text} for text in ["Первая строка без таймкодов", "Вторая строка", "", "Новый куплет"]
                ]}]})
            return self.ok(lyricsList={"structuredLyrics": [{"lang": "rus", "synced": True, "line": [{"start": i * 5000, "value": f"Строка {i + 1}"} for i in range(8)]}]})
        if endpoint == "getAlbum":
            album = next((a for a in albums if a["id"] == q.get("id")), ALBUM)
            tracks = [s for s in library_songs if s["albumId"] == album["id"]]
            return self.ok(album={**album, "songCount": len(tracks), "song": tracks})
        owner = (route, q.get("u"))
        if endpoint in ("savePlayQueueByIndex", "getPlayQueueByIndex") and not indexed:
            return self.failed(70, "Extension not supported")
        if endpoint in ("savePlayQueue", "savePlayQueueByIndex"):
            ids = parse_qs(url.query).get("id", [])
            if any(song_id not in SONG_BY_ID for song_id in ids): return self.failed(70, "Song not found")
            current = q.get("current")
            index = ids.index(current) if current in ids else 0
            if endpoint == "savePlayQueueByIndex":
                try:
                    index = int(q.get("currentIndex", -1))
                except ValueError:
                    return self.failed(10, "Invalid currentIndex")
                if (ids and not 0 <= index < len(ids)) or (not ids and "currentIndex" in q):
                    return self.failed(10, "Invalid currentIndex")
                current = ids[index] if ids else None
            PLAY_QUEUES[owner] = dict(ids=ids, current=current, index=index, position=int(q.get("position", 0)),
                                      changed=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), changedBy=q.get("c", ""))
            return self.ok()
        if endpoint in ("getPlayQueue", "getPlayQueueByIndex"):
            queue = PLAY_QUEUES.get(owner)
            if not queue or not queue["ids"]: return self.ok()
            payload = {key: queue[key] for key in ("position", "changed", "changedBy")}
            payload.update(entry=[SONG_BY_ID[i] for i in queue["ids"]], username=q.get("u"))
            if endpoint == "getPlayQueueByIndex": return self.ok(playQueueByIndex={**payload, "currentIndex": queue["index"]})
            return self.ok(playQueue={**payload, "current": queue["current"]})
        if endpoint == "getSimilarSongs2": return self.ok(similarSongs2={"song": [x for x in SONGS + [SIMILAR] if x["id"] != q.get("id")]})
        if endpoint == "createShare":
            return self.ok(shares={"share": [{"id": "sh1", "url": f"http://127.0.0.1:{self.server.server_port}/share/{q.get('id')}", "entry": []}]})
        if endpoint == "getArtistInfo2":
            return self.ok(artistInfo2={"biography": "Mock Artist — вымышленный исполнитель для проверок. <a href=\"https://last.fm\">Read more on Last.fm</a>", "similarArtist": [{"id": "ar-2", "name": "Похожий исполнитель", "albumCount": 0}]})
        if endpoint == "getAlbumInfo2": return self.ok(albumInfo={"notes": "Альбом для проверок: три синусоиды разной частоты."})
        if endpoint == "getInternetRadioStations":
            return self.ok(internetRadioStations={"internetRadioStation": [{"id": "rd1", "name": "Тестовое радио", "streamUrl": f"http://127.0.0.1:{self.server.server_port}/radio"}]})
        if endpoint == "setRating": RATINGS[q.get("id")] = int(q.get("rating", 0)); return self.ok()
        if endpoint == "scrobble":
            song_id = q.get("id")
            if song_id in SONG_BY_ID and q.get("submission", "true") == "true":
                owner = (url.path.rpartition("/rest/")[0], q.get("u"))
                started = int(q["time"]) // 1000 if "time" in q else int(time.time())
                SCROBBLES.setdefault(owner, []).append({"id": next(SCROBBLE_NUMBERS), "mediaFileId": song_id, "submissionTime": started})
            return self.ok()
        if endpoint == "getCoverArt": return self.reply(png(140, 90, 200, min(int(q.get("size", 64)), 256)), "image/png")
        if endpoint == "stream":
            sid = q.get("id")
            if sid in FAIL_STREAMS:
                FAIL_STREAMS.discard(sid); return self.reply(b"fail", "text/plain", 500)
            data = AUDIO.get(sid)
            if data is None: return self.reply(b"", "text/plain", 404)
            return self.audio(data, cors=True)
        self.ok()

ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("NOCTURNE_MOCK_PORT", 4533))), Handler).serve_forever()
