#!/bin/bash
# Adds Sam, playing a song on the fake Spotify, and prints the group's invite code.
set -e
U=http://127.0.0.1:8787
req() { curl -sf --noproxy '*' "$@"; }
field() { python3 -c "import json,sys; print(json.load(sys.stdin)['$1'])"; }
TOKEN=$(req -X POST $U/v1/join -d '{"name":"Sam"}' | field token)
AUTH="authorization: Bearer $TOKEN"
STATE=$(req -X POST $U/v1/spotify/start -H "$AUTH" -d '{}' | field url | sed 's/.*state=//')
req -X POST $U/v1/spotify/finish -H "$AUTH" -d "{\"code\":\"x\",\"state\":\"$STATE\"}" > /dev/null
req $U/v1/feed -H "$AUTH" | field code
