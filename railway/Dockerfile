# Local Code server: opencode plus the Local Code rules, plugin manager and GitHub login.
# Prebuilt image: ghcr.io/jontehettesheimer5-collab/localcode-server:latest
FROM ghcr.io/anomalyco/opencode:latest
RUN apk add --no-cache git github-cli openssh-client ca-certificates python3 py3-pip nodejs npm
COPY localcode/ /opt/localcode/
RUN chmod +x /opt/localcode/start.sh /opt/localcode/lc-plugin /opt/localcode/lc-github \
 && ln -sf /opt/localcode/lc-plugin /usr/local/bin/lc-plugin \
 && ln -sf /opt/localcode/lc-github /usr/local/bin/lc-github
ENV OPENCODE_SERVER_USERNAME=localcode
WORKDIR /workspace
VOLUME /workspace
EXPOSE 4096
# OPENCODE_SERVER_PASSWORD must be set; the server refuses to start without it.
ENTRYPOINT ["/bin/sh", "/opt/localcode/start.sh"]
