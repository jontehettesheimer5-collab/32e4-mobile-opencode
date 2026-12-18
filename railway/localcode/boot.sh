#!/bin/sh
# Local Code server boot: keep agent rules, skills, commands, agents and plugins on the volume.
LC=/workspace/.localcode
# ---- engine names ----
# The open-source engine underneath (MIT licence) only reads its own fixed names; they are all here.
ENGINE=opencode                          # the engine program
ENGINE_CONF=/root/.config/opencode       # rules, skills, commands, agents and plugins
ENGINE_DATA=/root/.local/share/opencode  # chats, settings and sign-ins
# ----
apk add --no-cache git github-cli openssh-client python3 py3-pip nodejs npm >/dev/null 2>&1 || true
export GH_CONFIG_DIR=$LC/gh GIT_CONFIG_GLOBAL=$LC/gitconfig
mkdir -p $LC/gh $LC/data "$(dirname "$ENGINE_DATA")"
touch $LC/gitconfig
# chats and settings survive restarts
if [ ! -L "$ENGINE_DATA" ]; then [ -z "$(ls -A $LC/data)" ] && cp -a "$ENGINE_DATA/." $LC/data/ 2>/dev/null; rm -rf "$ENGINE_DATA"; ln -s $LC/data "$ENGINE_DATA"; fi
mkdir -p $LC/skill $LC/command $LC/agent $LC/plugin $LC/claude "$ENGINE_CONF"
for d in skill command agent plugin; do rm -rf "$ENGINE_CONF/$d"; ln -s $LC/$d "$ENGINE_CONF/$d"; done
[ -f $LC/AGENTS.md ] && ln -sf $LC/AGENTS.md "$ENGINE_CONF/AGENTS.md"
rm -rf /root/.claude; ln -s $LC/claude /root/.claude
ln -sf $LC/bin/lc-plugin /usr/local/bin/lc-plugin
ln -sf $LC/bin/lc-github /usr/local/bin/lc-github
gh auth status >/dev/null 2>&1 && gh auth setup-git >/dev/null 2>&1
exec "$ENGINE" serve --hostname 0.0.0.0 --port 4096 --cors https://jontehettesheimer5-collab.github.io --cors https://home.localcode.workers.dev --cors https://chat.localcode.workers.dev --cors https://start.localcode.workers.dev
