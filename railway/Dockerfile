# opencode server for 32e4 Code, deployable on Railway.
FROM node:22-slim
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates curl \
 && rm -rf /var/lib/apt/lists/* \
 && npm install -g opencode-ai@latest
WORKDIR /workspace
ENV OPENCODE_SERVER_USERNAME=opencode
# Railway injects PORT. OPENCODE_SERVER_PASSWORD must be set as a Railway variable.
CMD ["sh", "-c", "test -n \"$OPENCODE_SERVER_PASSWORD\" || { echo 'Set OPENCODE_SERVER_PASSWORD'; exit 1; }; exec opencode serve --hostname 0.0.0.0 --port ${PORT:-4096}"]
