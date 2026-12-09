#!/usr/bin/env bash
set -euo pipefail
# Isolated demo emulators and fictional Places response. No production project or API key.
api_dir=$(cd "$(dirname "$0")/../.." && pwd)
run_dir=$(mktemp -d "${TMPDIR:-/tmp}/nomnom-callable-XXXXXX")
trap 'rm -rf "$run_dir"' EXIT
mkdir -p "$run_dir/functions" "$run_dir/config"
rsync -a --exclude node_modules --exclude .test-build --exclude '.env*' --exclude lib --exclude data "$api_dir/functions/" "$run_dir/functions/"
ln -s "$api_dir/functions/node_modules" "$run_dir/functions/node_modules"
cp "$api_dir/firestore.group-phase1.rules" "$run_dir/firestore.rules"
cat > "$run_dir/firebase.json" <<'JSON'
{"functions":{"source":"functions"},"firestore":{"rules":"firestore.rules"},"emulators":{"functions":{"port":15001},"firestore":{"port":18285},"auth":{"port":19099},"ui":{"enabled":false},"singleProjectMode":true}}
JSON
npm --prefix "$run_dir/functions" run build
node - "$run_dir/functions/lib/group-dining/current-places.js" <<'NODE'
const fs = require('node:fs');
const file = process.argv[2];
const source = fs.readFileSync(file, 'utf8');
const original = 'function currentGroupPlaces(apiKey, registry, fetcher = fetch) {';
if (!source.includes(original)) throw new Error('Places fixture could not be installed safely');
const replacement = `function currentGroupPlaces(apiKey, registry, fetcher = async (url) => { const id = decodeURIComponent(new URL(url).pathname.split('/').pop()); return new Response(JSON.stringify({id, displayName: {text: 'Fictional Cafe'}, location: {latitude: 3, longitude: 101}, types: ['halal_restaurant']}), {status: 200}); }) {`;
fs.writeFileSync(file, source.replace(original, replacement));
NODE
printf 'PLACES_API_KEY=fake-local-only\n' > "$run_dir/functions/.secret.local"
export XDG_CONFIG_HOME="$run_dir/config"
export GCLOUD_PROJECT=demo-nomnom-group-phase1
export FIRESTORE_EMULATOR_HOST=127.0.0.1:18285
export LOCAL_PLACES_FIXTURE=true
unset GOOGLE_APPLICATION_CREDENTIALS
cd "$run_dir"
firebase emulators:exec --project demo-nomnom-group-phase1 --config firebase.json --only functions,firestore,auth 'node functions/test/group-voting-callable-http.cjs'
