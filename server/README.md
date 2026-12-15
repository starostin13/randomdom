# Todo sync server

## Docker

From the repository root, set a strong shared secret and start the service:

```powershell
$env:RANDOMDOM_SYNC_TOKEN = 'replace-with-a-long-random-secret'
docker compose -f server/compose.yaml up -d --build
```

The service listens on `127.0.0.1:8765` by default. To allow other devices to
connect, set `RANDOMDOM_BIND_ADDRESS` to `0.0.0.0` before starting Compose and
configure your firewall. Set `RANDOMDOM_PORT` to change the host port. Use the
host's Wi-Fi IP address and that port as the sync URL on other devices.

The `sync-data` Docker volume persists the SQLite database across container
restarts and rebuilds. Back up the volume; `docker compose down -v` deletes it.
Supply the same token again when recreating the container. Docker administrators
can inspect container environment variables, so restrict access to Docker.
The Docker service does not provide TLS; use HTTPS through a reverse proxy or
a secure private tunnel on untrusted networks.

## Direct Python

Run with Python 3.9 or newer. The server requires a shared secret and listens on
localhost by default:

```powershell
$env:RANDOMDOM_SYNC_TOKEN = 'replace-with-a-long-random-secret'
python server/app.py --database server/todos.sqlite3
```

To allow other devices to connect, start it with `--host 0.0.0.0` and configure
your firewall. In the Flutter task screen, open sync settings and enter the
server base URL and the same secret. Use the sync button on each device to
exchange changes. An empty URL disables sync. On Android, the optional Wi-Fi-only
sync setting checks for an active Wi-Fi connection before a request. It is off
by default; the operating system ultimately controls the network route. Windows
does not enforce this restriction.

The server stores all tasks, including deleted records, in SQLite. Newer
`updated_at` values win; for equal timestamps the server's copy wins. Keep
device clocks accurate and back up the database. All clients share the same
task collection and secret. The client stores that secret unencrypted in its
local `todos.json` file.

The server does not provide TLS. HTTP exposes tasks and the secret to the
network, including on Wi-Fi. For untrusted networks, put the server behind an
HTTPS reverse proxy or use a secure private tunnel. Do not expose the server
directly to the public internet.

Run server tests with `python -m unittest discover -s server`.