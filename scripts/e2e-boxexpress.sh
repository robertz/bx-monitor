#!/usr/bin/env bash
# End to end on a real BoxExpress app (boxlang-express 0.2.31+): installs this
# checkout and BoxExpress into a scratch BoxLang home, points the module at
# examples/stub-collector.bxs, makes concurrent requests (some failing) and
# prints what the collector received. Non-zero unless the requests arrive
# under their route patterns and the thrown error arrives redacted.
#   BOXEXPRESS_DIR  a boxlang-express checkout (default ../boxlang-express)
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
BOXEXPRESS_DIR="${BOXEXPRESS_DIR:-$ROOT/../boxlang-express}"
WORK="$ROOT/.tmp/e2e-boxexpress"
COLLECTOR_PORT="${COLLECTOR_PORT:-18091}"
WEB_PORT="${WEB_PORT:-18092}"

if [[ ! -f "$BOXEXPRESS_DIR/ModuleConfig.bx" ]]; then
	echo "no boxlang-express checkout at $BOXEXPRESS_DIR (set BOXEXPRESS_DIR)"
	exit 2
fi

rm -rf "$WORK"
mkdir -p "$WORK/home/modules" "$WORK/home/config" "$WORK/app"
ln -s "$ROOT" "$WORK/home/modules/bx-monitor"
ln -s "$(cd "$BOXEXPRESS_DIR" && pwd)" "$WORK/home/modules/boxexpress"
cat > "$WORK/home/config/boxlang.json" <<JSON
{
    "modules": {
        "bxMonitor": {
            "settings": {
                "collectorUrl": "\${env.BX_MONITOR_URL}",
                "apiKey": "\${env.BX_MONITOR_KEY}",
                "serverName": "e2e-boxexpress",
                "environment": "e2e",
                "tags": [ "boxexpress" ],
                "diskPaths": [ "/" ]
            }
        }
    }
}
JSON
cat > "$WORK/app/server.bxs" <<'BXS'
app = boxExpress()
app.set( "log", false )
app.get( "/feeds/:id", ( req, res ) => {
	sleep( 50 )
	res.json( { id: req.params.id } )
} )
app.get( "/boom", ( req, res ) => {
	throw( type = "Demo.Failure", message = "boom password=hunter2", detail = "GET /x?token=abc123" )
} )
app.get( "/handled", ( req, res ) => {
	throw( type = "Demo.Missing", message = "no such thing" )
} )
app.use( ( err, req, res, next ) => {
	if ( err.type == "Demo.Missing" ) {
		res.status( 404 ).json( { error: true } )
	} else {
		next( err )
	}
} )
app.listen( val( server.system.environment.WEB_PORT ) )
BXS

boxlang examples/stub-collector.bxs "$COLLECTOR_PORT" 5 > "$WORK/collector.log" 2>&1 &
COLLECTOR_PID=$!
( cd "$WORK/app" && BX_MONITOR_URL="http://127.0.0.1:$COLLECTOR_PORT" BX_MONITOR_KEY="e2e-key" WEB_PORT="$WEB_PORT" \
	exec boxlang --bx-home "$WORK/home" server.bxs ) > "$WORK/server.log" 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID $COLLECTOR_PID 2>/dev/null' EXIT

for _ in $(seq 1 60); do
	curl -s -o /dev/null -m 1 "http://127.0.0.1:$WEB_PORT/feeds/0" && break
	sleep 0.5
done
sleep 7
for i in $(seq 1 20); do
	curl -s -o /dev/null -m 5 "http://127.0.0.1:$WEB_PORT/feeds/$i?secret=q" &
done
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/boom"
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/handled"
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/nowhere"
sleep 8
kill "$SERVER_PID"
for _ in $(seq 1 80); do
	kill -0 "$SERVER_PID" 2>/dev/null || break
	sleep 0.25
done
sleep 0.5
kill "$COLLECTOR_PID" 2>/dev/null
trap - EXIT

cat "$WORK/collector.log"
echo "--- server log"
cat "$WORK/server.log"
status=0
for wanted in "POST /api/v1/register" "POST /api/v1/heartbeat" "POST /api/v1/deregister" \
	"GET /feeds/:id" "GET /boom" "GET /handled" "GET <unmatched>" "Demo.Failure"; do
	if grep -qF "$wanted" "$WORK/collector.log"; then
		echo "ok: $wanted"
	else
		echo "MISSING: $wanted"
		status=1
	fi
done
if grep -qF "Demo.Missing" "$WORK/collector.log"; then
	echo "UNWANTED: the error answered with a 404 was reported"
	status=1
else
	echo "ok: the error answered with a 404 was not reported"
fi
if grep -q "hunter2\|abc123\|/feeds/1[^0-9]\|secret=" "$WORK/collector.log"; then
	echo "LEAK: a secret or a raw path reached the collector"
	status=1
else
	echo "ok: no secret and no raw path reached the collector"
fi
exit $status
