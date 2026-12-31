---
name: mocks
description: Start or stop the WireMock API mock server for UI testing and E2E verification.
user-invocable: true
allowed-tools: "Bash"
argument-hint: "[start|stop] [port]"
---

# WireMock Mock Server

WireMock serves the fixtures in `Modules/Sources/APIMocks/Resources/` (`mappings/`, `__files/`) on port 8282 by
default. `API-Mocks/scripts/start.sh` downloads the pinned WireMock jar on first run and needs Java
(`brew install openjdk`); if Java is missing, report it and stop.

## Start

Several checkouts and tasks share this machine. If the port is taken, find which checkout's fixtures it serves:
reuse it only when they are this checkout's, otherwise leave it running and pick a free port.

```bash
./API-Mocks/scripts/start.sh <port> &
MOCKS_WRAPPER_PID=$!
sleep 3
lsof -nP -iTCP:<port> -sTCP:LISTEN
curl --fail --silent http://localhost:<port>/__admin/mappings > /dev/null
```

Record the Java listener PID from `lsof` and confirm with `ps -p <listener-pid> -o pid,ppid,command` that its
parent is the wrapper and it serves this checkout. The wrapper PID is not the listener PID.

## Stop

Stop only a server this task started. Recheck its recorded listener PID, parent, command and port, then run
`./API-Mocks/scripts/stop.sh <port>` (a graceful `__admin/shutdown`). Confirm the process exited and the port is
free; if not, terminate only that recorded PID.
