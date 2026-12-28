#!/bin/bash
# Runs the server on this Mac, with OpenAI made up (mock.ts) and a store of its own, and checks it: what requests hold and
# cost, limits and abuse, purchases, free points, reports and deleted accounts. Asks nothing outside, and leaves nothing.
#   npm test                  everything
#   npm test -- purchase      one of the files here
#   PORT=8790 npm test …      beside another one
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
port=${PORT:-8799}
wrangler=(npx wrangler)
export WRANGLER_SEND_METRICS=false CUE_SERVER="http://127.0.0.1:$port" CUE_WORK="$work" NO_PROXY=127.0.0.1,localhost
if curl -s -o /dev/null "$CUE_SERVER/"; then echo "Something is running on port $port already."; exit 1; fi
server=
trap '[ -z "$server" ] || kill "$server" 2>/dev/null; wait 2>/dev/null; rm -rf "$work"' EXIT

bundle() {
  npx esbuild "test/$1.ts" --bundle --platform=node --format=esm --log-level=error --outfile="$work/$1.mjs" \
    --banner:js="import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);"
}

# The database as it was before the migrations, as the deployed one is, with something in it.
"${wrangler[@]}" d1 execute cue --local --persist-to "$work/state" --file migrations/0001_accounts_and_library.sql > /dev/null
"${wrangler[@]}" d1 execute cue --local --persist-to "$work/state" --command "
  INSERT INTO accounts VALUES ('a0000000-0000-4000-8000-000000000000', '$(printf '%s' "$(printf 'z%.0s' {1..43})" | shasum -a 256 | cut -d' ' -f1)', 540000, 1);
  INSERT INTO purchases VALUES ('install-1', 'a0000000-0000-4000-8000-000000000000', 'testflight', 50, 'Sandbox', 0, 1);
  INSERT INTO ledger (account, change, kind, detail, created_at)
    VALUES ('a0000000-0000-4000-8000-000000000000', 1350000, 'testflight', 'install-1', 1);" > /dev/null
"${wrangler[@]}" d1 migrations apply cue --local --persist-to "$work/state" > "$work/migrations.log" 2>&1 || { cat "$work/migrations.log"; exit 1; }

# Voices the model before this one read: one as it should be, and one with nothing in it.
grep "^const MP3" src/mock.ts | cut -d"'" -f2 | base64 -d > "$work/heard.mp3"
node -e 'const frame = Buffer.alloc(192); frame.set([0xff, 0xf3, 0x84, 0xc0]);
  require("fs").writeFileSync(process.argv[1], Buffer.concat(Array(41).fill(frame)));' "$work/silent.mp3"
kept() {
  local name
  name=$(printf 'gpt-4o-mini-tts\037marin\037%s\037%s' "$(cat ../Cue/Resources/Prompts/speech-instructions.txt)" "$1" | shasum -a 256 | cut -d' ' -f1)
  "${wrangler[@]}" r2 object put "cue-library/speech/$name.mp3" --file "$2" --local --persist-to "$work/state" > /dev/null
}
kept "Kept from before." "$work/heard.mp3"
kept "Kept with nothing in it." "$work/silent.mp3"

# Recordings as the app makes them: three seconds, a minute, and ten minutes of silence.
sound() {
  node -e 'const [, name, seconds, loud] = process.argv; const samples = Buffer.alloc(seconds * 32000);
    if (+loud) for (let at = 0; at < samples.length; at += 2) samples.writeInt16LE(Math.sin(at / 9) * 9000, at);
    const head = Buffer.alloc(44); head.write("RIFF"); head.writeUInt32LE(36 + samples.length, 4); head.write("WAVEfmt ", 8);
    head.writeUInt32LE(16, 16); head.writeUInt16LE(1, 20); head.writeUInt16LE(1, 22); head.writeUInt32LE(16000, 24);
    head.writeUInt32LE(32000, 28); head.writeUInt16LE(2, 32); head.writeUInt16LE(16, 34); head.write("data", 36);
    head.writeUInt32LE(samples.length, 40); require("fs").writeFileSync(name, Buffer.concat([head, samples]));' "$work/$1.wav" "$2" "$3"
  afconvert -f m4af -d aac@16000 -b 32000 "$work/$1.wav" "$work/$1.m4a"
}
sound short 3 1; sound minute 60 1; sound silence 600 0

bundle certificates
root=$(node "$work/certificates.mjs" "$work/certificates.json")
"${wrangler[@]}" dev --port "$port" --inspector-port $((port + 1000)) --ip 127.0.0.1 --persist-to "$work/state" --test-scheduled --log-level warn \
  --show-interactive-dev-session=false --var MOCK_OPENAI:1 --var ALLOW_XCODE_TRANSACTIONS:1 --var DEV_GRANTS:1 \
  --var "TEST_ROOT:$root" > "$work/server.log" 2>&1 &
server=$!
for _ in $(seq 120); do curl -s -o /dev/null -I "$CUE_SERVER/" && break; sleep 0.25; done

failed=0
for name in ${@:-purchase limits}; do
  echo "== $name"
  bundle "$name.test"
  node --no-warnings "$work/$name.test.mjs" || failed=1
done
if [ "$failed" = 1 ]; then echo "== the server's log"; tail -40 "$work/server.log"; fi
exit $failed
