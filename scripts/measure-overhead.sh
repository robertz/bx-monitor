#!/usr/bin/env bash
# Measures what the module costs a real MiniServer: time from launch to the
# first answered request, and mean latency over 300 requests, three ways:
# reporting to a black hole (a port that accepts and never answers), installed
# but disabled, and not installed. Run scripts/e2e.sh once first so the
# compiled classes are cached.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
WORK="$ROOT/.tmp/measure"
WEB_PORT="${WEB_PORT:-18092}"
HOLE_PORT="${HOLE_PORT:-18093}"
rm -rf "$WORK"
mkdir -p "$WORK/with/modules" "$WORK/with/config" "$WORK/without" "$WORK/web"
ln -s "$ROOT" "$WORK/with/modules/bx-monitor"
echo '{ "modules": { "bxMonitor": { "settings": { "collectorUrl": "${env.BX_MONITOR_URL}", "enabled": "${env.BX_MONITOR_ENABLED:true}" } } } }' > "$WORK/with/config/boxlang.json"
echo '<bx:output>hello #now()#</bx:output>' > "$WORK/web/index.bxm"

python3 -c "
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', $HOLE_PORT)); s.listen(50)
time.sleep(600)" &
HOLE_PID=$!
trap 'kill $HOLE_PID 2>/dev/null; pkill -f "miniserver.*--port $WEB_PORT" 2>/dev/null' EXIT

now() { python3 -c 'import time; print(time.time())'; }

run() {
	local label="$1" home="$2" enabled="$3"
	local startups="" latencies=""
	for _ in 1 2 3 4; do
		local began; began=$(now)
		BX_MONITOR_URL="http://127.0.0.1:$HOLE_PORT" BX_MONITOR_ENABLED="$enabled" \
			boxlang-miniserver --port "$WEB_PORT" --webroot "$WORK/web" --serverHome "$home" > "$WORK/server.log" 2>&1 &
		local pid=$!
		until curl -s -o /dev/null -m 1 "http://127.0.0.1:$WEB_PORT/index.bxm"; do sleep 0.02; done
		startups="$startups $(python3 -c "print(round(($(now) - $began) * 1000))")"
		for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$WEB_PORT/index.bxm"; done
		local total=0
		total=$(for _ in $(seq 1 300); do curl -s -o /dev/null -w '%{time_total}\n' "http://127.0.0.1:$WEB_PORT/index.bxm"; done | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(round(sum(v)/len(v)*1000, 3))")
		latencies="$latencies $total"
		kill "$pid"; wait "$pid" 2>/dev/null
	done
	# the first run of each kind warms caches and is left out
	echo "$label | startup ms:$(echo $startups | cut -d' ' -f2-) | mean request ms:$(echo $latencies | cut -d' ' -f2-)"
}

run "reporting to a black hole" "$WORK/with" true
run "installed, disabled      " "$WORK/with" false
run "not installed            " "$WORK/without" true
