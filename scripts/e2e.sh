#!/usr/bin/env bash
# End to end on a real MiniServer: installs this checkout into a scratch
# BoxLang home, points it at examples/stub-collector.bxs, makes a few
# requests (one of them failing) and prints what the collector received.
# Non-zero unless register, heartbeat and deregister all arrived.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
WORK="$ROOT/.tmp/e2e"
COLLECTOR_PORT="${COLLECTOR_PORT:-18089}"
WEB_PORT="${WEB_PORT:-18090}"

rm -rf "$WORK"
mkdir -p "$WORK/home/modules" "$WORK/home/config" "$WORK/web"
ln -s "$ROOT" "$WORK/home/modules/bx-monitor"
cat > "$WORK/home/config/boxlang.json" <<JSON
{
    "modules": {
        "bxMonitor": {
            "settings": {
                "collectorUrl": "\${env.BX_MONITOR_URL}",
                "apiKey": "\${env.BX_MONITOR_KEY}",
                "serverName": "e2e-server",
                "environment": "e2e",
                "tags": [ "miniserver" ],
                "diskPaths": [ "/" ]
            }
        }
    }
}
JSON
echo '<bx:output>hello #now()#</bx:output>' > "$WORK/web/index.bxm"
echo '<bx:script>throw( type = "Demo.Failure", message = "boom password=hunter2", detail = "GET /x?token=abc123" )</bx:script>' > "$WORK/web/boom.bxm"

boxlang examples/stub-collector.bxs "$COLLECTOR_PORT" 5 > "$WORK/collector.log" 2>&1 &
COLLECTOR_PID=$!
BX_MONITOR_URL="http://127.0.0.1:$COLLECTOR_PORT" BX_MONITOR_KEY="e2e-key" \
	boxlang-miniserver --port "$WEB_PORT" --webroot "$WORK/web" --serverHome "$WORK/home" > "$WORK/server.log" 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID $COLLECTOR_PID 2>/dev/null' EXIT

for _ in $(seq 1 60); do
	curl -s -o /dev/null -m 1 "http://127.0.0.1:$WEB_PORT/index.bxm" && break
	sleep 0.5
done
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/index.bxm?secret=q"
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/boom.bxm"
sleep 8
kill "$SERVER_PID"
for _ in $(seq 1 20); do
	kill -0 "$SERVER_PID" 2>/dev/null || break
	sleep 0.25
done
sleep 0.5
kill "$COLLECTOR_PID" 2>/dev/null
trap - EXIT

cat "$WORK/collector.log"
status=0
for endpoint in register heartbeat deregister; do
	if grep -q "POST /api/v1/$endpoint" "$WORK/collector.log"; then
		echo "ok: $endpoint received"
	else
		echo "MISSING: $endpoint"
		status=1
	fi
done
if grep -q "hunter2\|abc123" "$WORK/collector.log"; then
	echo "LEAK: an unredacted secret reached the collector"
	status=1
else
	echo "ok: no secret from the failing request reached the collector"
fi
exit $status
