#!/usr/bin/env bash
# End to end on a real BoxExpress app (boxlang-express 0.2.33+): installs this
# checkout and BoxExpress into a scratch BoxLang home, points the module at
# examples/stub-collector.bxs, makes concurrent requests (some failing), has
# the app make outbound HTTP calls, run a scheduler and app.schedule() jobs, and
# prints what the collector received. Non-zero unless the requests arrive under
# their route patterns, the thrown error arrives redacted, and the calls, task
# runs and job runs arrive in a heartbeat.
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
# a JDBC driver, when one is installed, so real queries are timed too
DERBY_DIR="${DERBY_DIR:-$HOME/.boxlang/modules/bx-derby}"
HAS_DB=0
if [[ -d "$DERBY_DIR" ]]; then
	ln -s "$DERBY_DIR" "$WORK/home/modules/bx-derby"
	HAS_DB=1
fi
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
                "appVersion": "e2e-build-7",
                "slowRequestMs": 300,
                "longRequestMs": 2000,
                "slowQueryMs": 1,
                "slowHttpMs": 300,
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
app.get( "/slow", ( req, res ) => {
	sleep( 600 )
	res.json( { slow: true } )
} )
app.get( "/stuck", ( req, res ) => {
	sleep( 9000 )
	res.json( { stuck: true } )
} )
things = { driver: "derby", connectionString: "jdbc:derby:memory:e2e;create=true" }
app.get( "/db/:id", ( req, res ) => {
	lock name="e2e-things" type="exclusive" timeout="10" {
		if ( !server.keyExists( "e2eThings" ) ) {
			queryExecute( "CREATE TABLE things ( id INT, name VARCHAR(40) )", [], { datasource: things } )
			server.e2eThings = true
		}
	}
	queryExecute( "INSERT INTO things VALUES ( :id, 'secret-literal' )", { id: req.params.id }, { datasource: things } )
	var found = queryExecute( "SELECT * FROM things WHERE name = 'secret-literal' AND id > 0", [], { datasource: things } )
	res.json( { rows: found.recordCount } )
} )
app.get( "/dberror", ( req, res ) => {
	try {
		queryExecute( "SELECT nope FROM things WHERE name = 'secret-literal'", [], { datasource: things } )
	} catch ( any e ) {
	}
	try {
		transaction {
			queryExecute( "INSERT INTO things VALUES ( 99, 'secret-literal' )", [], { datasource: things } )
			throw( message = "undo" )
		}
	} catch ( any e ) {
	}
	res.json( { tried: true } )
} )
app.get( "/boom", ( req, res ) => {
	throw( type = "Demo.Failure", message = "boom password=hunter2", detail = "GET /x?token=abc123" )
} )
app.get( "/handled", ( req, res ) => {
	throw( type = "Demo.Missing", message = "no such thing" )
} )
app.get( "/calls/:id", ( req, res ) => {
	var here = "http://127.0.0.1:" & server.system.environment.WEB_PORT
	bx:http url="#here#/slow?token=abc123" result="local.answered" timeout=5;
	bx:http url="http://127.0.0.1:1/nobody-home" result="local.refused" timeout=2;
	res.json( { answered: answered.statusCode, refused: refused.statusCode } )
} )
app.use( ( err, req, res, next ) => {
	if ( err.type == "Demo.Missing" ) {
		res.status( 404 ).json( { error: true } )
	} else {
		next( err )
	}
} )
schedulerStart( "E2EScheduler", "E2EScheduler", true )
app.schedule( 1000, () => { return "fine" }, { name: "job-works" } )
app.schedule( 1000, () => { throw( type = "Demo.JobFailure", message = "job boom password=hunter2" ) }, { name: "job-throws" } )
app.listen( val( server.system.environment.WEB_PORT ) )
BXS
cat > "$WORK/app/E2EScheduler.bx" <<'BX'
class {
	property name="scheduler";

	function configure() {
		scheduler.setSchedulerName( "E2EScheduler" )
		scheduler.task( "works" ).call( () => { return "fine" } ).everySecond()
		scheduler.task( "throws" ).call( () => { throw( type = "Demo.TaskFailure", message = "task boom password=hunter2" ) } ).everySecond()
	}
}
BX

boxlang examples/stub-collector.bxs "$COLLECTOR_PORT" 5 > "$WORK/collector.log" 2>&1 &
COLLECTOR_PID=$!
( cd "$WORK/app" && BOXLANG_HOME="$WORK/home" BX_MONITOR_URL="http://127.0.0.1:$COLLECTOR_PORT" BX_MONITOR_KEY="e2e-key" WEB_PORT="$WEB_PORT" \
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
curl -s -o /dev/null -m 3 "http://127.0.0.1:$WEB_PORT/slow"
curl -s -o /dev/null -m 12 "http://127.0.0.1:$WEB_PORT/stuck" &
echo "calls answered: $(curl -s -m 10 "http://127.0.0.1:$WEB_PORT/calls/7" | cut -c1-200)"
if [[ "$HAS_DB" == 1 ]]; then
	for i in 1 2 3; do
		curl -s -m 5 "http://127.0.0.1:$WEB_PORT/db/$i"; echo
	done
	curl -s -m 5 "http://127.0.0.1:$WEB_PORT/dberror"; echo
fi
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
	"GET /feeds/:id" "GET /boom" "GET /handled" "GET <unmatched>" "Demo.Failure" \
	"e2e-build-7" "gcCount" "inFlight" "slowest" "GET /slow" "bx-monitor.LongRequest" "GET /stuck" \
	'"byHost"' '"127.0.0.1:1"' '"path" : "/slow"' '"byTask"' '"E2EScheduler"' "Demo.TaskFailure" \
	'"BoxExpress"' '"job-works"' '"job-throws"' "Demo.JobFailure" \
	'"threads"' '"os"' '"fingerprint"' '"status4xx"' '"status5xx"'; do
	if grep -qF "$wanted" "$WORK/collector.log"; then
		echo "ok: $wanted"
	else
		echo "MISSING: $wanted"
		status=1
	fi
done
if [[ "$HAS_DB" == 1 ]]; then
	for wanted in '"queries"' '"dbCount"' "<inline>" "GET /db/:id" "FROM things WHERE name = ?" \
		'"connectionPools"' '"failed"' "SELECT nope FROM things WHERE name = ?" '"rollbacks"'; do
		if grep -qF "$wanted" "$WORK/collector.log"; then
			echo "ok: $wanted"
		else
			echo "MISSING: $wanted"
			status=1
		fi
	done
	if grep -qF "secret-literal" "$WORK/collector.log"; then
		echo "LEAK: a literal from a query reached the collector"
		status=1
	else
		echo "ok: no literal from a query reached the collector"
	fi
else
	echo "skipped: no bx-derby at $DERBY_DIR, so no real query was run"
fi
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
