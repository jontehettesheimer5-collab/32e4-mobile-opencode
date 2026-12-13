#!/bin/sh
# Optional boot step: publish websites from /workspace/sites at /<name>/ on the server's own
# address. Runs the usual boot script with the agent server moved to port 4097 and puts
# lc-sites.mjs on port 4096 in front of it. Needs the boot script at $LC/boot.sh.
LC=/workspace/.localcode
DIR=$(dirname "$0")
mkdir -p /workspace/sites
command -v node >/dev/null 2>&1 || apk add --no-cache nodejs >/dev/null 2>&1
if command -v node >/dev/null 2>&1 && [ -f "$DIR/lc-sites.mjs" ]; then
  sed 's/--port 4096/--port 4097/' $LC/boot.sh > /tmp/lc-agent-boot.sh
  (while :; do node "$DIR/lc-sites.mjs" 4096 4097 /workspace/sites; sleep 1; done) &
  exec /bin/sh /tmp/lc-agent-boot.sh
fi
# no Node: start as before, without sites
exec /bin/sh $LC/boot.sh
