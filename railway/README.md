# Host your own Local Code server

The server ships as a ready-made Docker image. You do not need this repository to run it:

```
ghcr.io/jontehettesheimer5-collab/localcode-server:latest
```

## Railway in one click

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/N463WO)

Railway asks for `OPENCODE_SERVER_PASSWORD` (pick a long random password) and sets up the
volume and domain for you. When the deploy is done, open Local Code and sign in with the
service's `https://<name>.up.railway.app` address, username `localcode` and your password.

## Railway by hand

1. Railway → **New Project** → **Docker Image** → paste the image name above.
2. **Variables** on the new service:
   - `OPENCODE_SERVER_PASSWORD`: a long random password. The server refuses to start without it.
3. Right-click the service → **Attach Volume** → mount path `/workspace`.
   Your projects, chats, skills and GitHub login live there and survive redeploys.
4. **Settings → Networking → Generate Domain**, target port `4096`.
5. Open Local Code (web or iOS app) and sign in with
   server `https://<your-service>.up.railway.app`, username `localcode` and your password.

On the first start the server installs the default skills and plugins in the background
(about a minute). The free models work without an API key.

## Docker anywhere else

```sh
docker run -d --name localcode -p 4096:4096 \
  -e OPENCODE_SERVER_PASSWORD=change-me \
  -v localcode:/workspace \
  ghcr.io/jontehettesheimer5-collab/localcode-server:latest
```

Reach it only over a connection you trust (HTTPS, VPN, LAN or a tunnel). Do not expose plain
HTTP to the internet.

## Optional variables

| Variable | Default | What it does |
| --- | --- | --- |
| `OPENCODE_SERVER_USERNAME` | `localcode` | Sign-in username |
| `LC_DEFAULT_PLUGINS` | `1` | `0` skips installing the default skills and plugins |
| `LC_PORT` | `4096` | Port the server listens on |
| `LC_CORS` | | Extra web origins allowed to connect, comma separated |
| `OPENCODE_CONFIG_CONTENT` | | opencode config JSON merged over the built-in one |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, … | | Keys for paid model providers |

To change the agent rules, put your own `AGENTS.md` in `/workspace/.localcode/` and restart.
