#!/bin/sh
# Local Code server start for the Docker image. Everything the user keeps (projects, chats,
# skills, plugins, GitHub login) lives on the volume mounted at /workspace.
LC=/workspace/.localcode IMG=/opt/localcode
# LOCALCODE_PASSWORD / LOCALCODE_USERNAME are the documented names; the older OPENCODE_SERVER_* still work.
export OPENCODE_SERVER_PASSWORD="${LOCALCODE_PASSWORD:-${OPENCODE_SERVER_PASSWORD:-}}"
export OPENCODE_SERVER_USERNAME="${LOCALCODE_USERNAME:-${OPENCODE_SERVER_USERNAME:-localcode}}"
if [ -z "$OPENCODE_SERVER_PASSWORD" ]; then
  echo "Local Code: set the LOCALCODE_PASSWORD variable, then redeploy." >&2; exit 1
fi
export GH_CONFIG_DIR=$LC/gh GIT_CONFIG_GLOBAL=$LC/gitconfig
mkdir -p $LC/gh $LC/data $LC/skill $LC/command $LC/agent $LC/plugin $LC/plugins $LC/claude /root/.local/share /root/.config/opencode
touch $LC/gitconfig
# chats and settings survive redeploys
if [ ! -L /root/.local/share/opencode ]; then rm -rf /root/.local/share/opencode; ln -s $LC/data /root/.local/share/opencode; fi
for d in skill command agent plugin; do rm -rf /root/.config/opencode/$d; ln -s $LC/$d /root/.config/opencode/$d; done
cp $IMG/connect-github.md $LC/command/connect-github.md
# the Local Code system prompts replace the harness's own one (your own copies in /workspace/.localcode win)
python3 - "$IMG" "$LC" <<'PY' || cp $IMG/opencode.json /root/.config/opencode/opencode.json
import json, os, sys
img, lc = sys.argv[1], sys.argv[2]
def prompt(name):
    for d in (lc, img):
        f = os.path.join(d, name)
        if os.path.isfile(f):
            return open(f, encoding="utf-8").read().strip()
cfg = open(os.path.join(img, "opencode.json"), encoding="utf-8").read()
cfg = cfg.replace("__LC_PROMPT_CODE__", json.dumps(prompt("prompt-code.md"))[1:-1])
cfg = cfg.replace("__LC_PROMPT_CHAT__", json.dumps(prompt("prompt-chat.md"))[1:-1])
json.loads(cfg)
# Local Code 2 (Qwen on Cloudflare Workers AI) is only added when LC_CF_ACCOUNT_ID and LC_CF_API_TOKEN are both set.
# A provider without a key would otherwise show up in the model list and fail when used.
def merge(a, b):
    for k, v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict):
            merge(a[k], v)
        elif isinstance(v, list) and isinstance(a.get(k), list):
            a[k] = a[k] + [x for x in v if x not in a[k]]
        else:
            a[k] = v
    return a
lc2 = os.path.join(img, "lc2.json")
if os.path.isfile(lc2) and os.environ.get("LC_CF_ACCOUNT_ID") and os.environ.get("LC_CF_API_TOKEN"):
    t = open(lc2, encoding="utf-8").read().replace("__LC_PROMPT_CODE__", json.dumps(prompt("prompt-code.md"))[1:-1])
    cfg = json.dumps(merge(json.loads(cfg), json.loads(t)), indent=2)
open("/root/.config/opencode/opencode.json", "w", encoding="utf-8").write(cfg)
PY
# your own rules in /workspace/.localcode/AGENTS.md replace the built-in ones
if [ -f $LC/AGENTS.md ]; then ln -sf $LC/AGENTS.md /root/.config/opencode/AGENTS.md; else ln -sf $IMG/AGENTS.md /root/.config/opencode/AGENTS.md; fi
rm -rf /root/.claude; ln -s $LC/claude /root/.claude
gh auth status >/dev/null 2>&1 && gh auth setup-git >/dev/null 2>&1
# Always 4096: Railway injects its own PORT, which would not match the domain's target port.
PORT=${LC_PORT:-4096}
# first start: install the default skills and plugins in the background (LC_DEFAULT_PLUGINS=0 skips this)
if [ ! -f $LC/.seeded ] && [ "${LC_DEFAULT_PLUGINS:-1}" != 0 ]; then
  (
    lc-plugin install anthropics/skills
    for s in template brand-guidelines internal-comms slack-gif-creator discernment-nudge academy-guide claude-api; do lc-plugin drop "$s"; done
    for p in feature-dev code-review code-simplifier pr-review-toolkit; do lc-plugin install anthropics/claude-plugins-official/plugins/$p; done
    touch $LC/.seeded
    sleep 20
    AUTH=$(printf '%s:%s' "${OPENCODE_SERVER_USERNAME:-localcode}" "$OPENCODE_SERVER_PASSWORD" | base64 | tr -d '\n')
    wget -q -O /dev/null --header "Authorization: Basic $AUTH" --post-data '' "http://127.0.0.1:$PORT/instance/dispose?directory=/workspace"
  ) > $LC/seed.log 2>&1 &
fi
set --
for o in https://jontehettesheimer5-collab.github.io https://home.localcode.workers.dev https://chat.localcode.workers.dev https://start.localcode.workers.dev $(echo "${LC_CORS:-}" | tr ',' ' '); do
  set -- "$@" --cors "$o"
done
cd /workspace
exec opencode serve --hostname 0.0.0.0 --port "$PORT" "$@"
