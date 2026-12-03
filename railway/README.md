# 32e4 Code server on Railway

1. Railway → New Project → Deploy from GitHub repo → this repo, **Root Directory** `railway`.
2. Variables: `OPENCODE_SERVER_PASSWORD` (a long random password) plus your model key,
   e.g. `ANTHROPIC_API_KEY`.
3. Add a Volume mounted at `/workspace` (your projects) — otherwise files vanish on redeploy.
4. Settings → Networking → Generate Domain (HTTPS).
5. In the 32e4 Code app: server URL `https://<your-app>.up.railway.app`,
   username `opencode`, the password from step 2.
