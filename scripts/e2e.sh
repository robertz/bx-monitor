#!/usr/bin/env bash
# End to end on a real MiniServer: installs this checkout into a scratch
# BoxLang home, points it at examples/stub-collector.bxs, makes a few
# requests (one of them failing), makes two outbound HTTP calls, runs a
# scheduler with one task that works and one that throws, and prints what the
# collector received. Non-zero unless register, heartbeat and deregister all
# arrived, with the calls and the task runs in a heartbeat.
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
cat > "$WORK/web/calls.bxm" <<BXM
<bx:http url="http://127.0.0.1:$COLLECTOR_PORT/ping?token=abc123" result="answered" timeout="3">
<bx:http url="http://127.0.0.1:1/nobody-home" result="refused" timeout="2">
<bx:output>#answered.statusCode# #refused.statusCode#</bx:output>
BXM
cat > "$WORK/web/E2EScheduler.bx" <<'BX'
class {
	property name="scheduler";

	function configure() {
		scheduler.setSchedulerName( "E2EScheduler" )
		scheduler.task( "works" ).call( () => { return "fine" } ).everySecond()
		scheduler.task( "throws" ).call( () => { throw( type = "Demo.TaskFailure", message = "task boom password=hunter2" ) } ).everySecond()
	}
}
BX
echo '<bx:script>writeLog( text = "card 4111111111111111 declined", type = "error", log = "payments" ); writeLog( text = "slow upstream", type = "warning" ); echo( "logged" )</bx:script>' > "$WORK/web/logs.bxm"
echo '<bx:script>bx:header statusCode=404; echo( "gone" )</bx:script>' > "$WORK/web/gone.bxm"
echo '<bx:script>schedulerStart( "E2EScheduler", "E2EScheduler", true ); echo( "started" )</bx:script>' > "$WORK/web/tasks.bxm"

STUB_ASK_THREAD_DUMP=1 boxlang examples/stub-collector.bxs "$COLLECTOR_PORT" 5 > "$WORK/collector.log" 2>&1 &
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
echo "calls.bxm answered: $(curl -s -m 10 "http://127.0.0.1:$WEB_PORT/calls.bxm" | tr -d '\n' | cut -c1-200)"
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/logs.bxm"
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/gone.bxm"
echo "tasks.bxm answered: $(curl -s -m 10 "http://127.0.0.1:$WEB_PORT/tasks.bxm" | tr -d '\n' | cut -c1-200)"
sleep 13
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
for sent in '"byHost"' '"127.0.0.1:1"' '"byTask"' '"E2EScheduler"' 'Demo.TaskFailure' \
	'"threads"' '"timedWaiting"' '"os"' '"openFiles"' '"fingerprint"' '"sections"' '"logs"' '"payments"' '"status4xx"' '"threadDump"' '"takenAt"'; do
	if grep -q "$sent" "$WORK/collector.log"; then
		echo "ok: $sent sent"
	else
		echo "MISSING: $sent"
		status=1
	fi
done
if grep -q "hunter2\|abc123\|4111111111111111" "$WORK/collector.log"; then
	echo "LEAK: an unredacted secret reached the collector"
	status=1
else
	echo "ok: no secret from the failing request reached the collector"
fi
exit $status
