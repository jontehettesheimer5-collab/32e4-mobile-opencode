#!/bin/sh
# Local Code server boot: keep agent rules, skills, commands, agents and plugins on the volume.
LC=/workspace/.localcode
apk add --no-cache git github-cli openssh-client python3 py3-pip nodejs npm >/dev/null 2>&1 || true
export GH_CONFIG_DIR=$LC/gh GIT_CONFIG_GLOBAL=$LC/gitconfig
mkdir -p $LC/gh $LC/data /root/.local/share
touch $LC/gitconfig
# chats and settings survive restarts
if [ ! -L /root/.local/share/opencode ]; then [ -z "$(ls -A $LC/data)" ] && cp -a /root/.local/share/opencode/. $LC/data/ 2>/dev/null; rm -rf /root/.local/share/opencode; ln -s $LC/data /root/.local/share/opencode; fi
mkdir -p $LC/skill $LC/command $LC/agent $LC/plugin $LC/claude /root/.config/opencode
for d in skill command agent plugin; do rm -rf /root/.config/opencode/$d; ln -s $LC/$d /root/.config/opencode/$d; done
[ -f $LC/AGENTS.md ] && ln -sf $LC/AGENTS.md /root/.config/opencode/AGENTS.md
rm -rf /root/.claude; ln -s $LC/claude /root/.claude
ln -sf $LC/bin/lc-plugin /usr/local/bin/lc-plugin
ln -sf $LC/bin/lc-github /usr/local/bin/lc-github
gh auth status >/dev/null 2>&1 && gh auth setup-git >/dev/null 2>&1
exec opencode serve --hostname 0.0.0.0 --port 4096 --cors https://jontehettesheimer5-collab.github.io --cors https://home.localcode.workers.dev --cors https://chat.localcode.workers.dev --cors https://start.localcode.workers.dev
