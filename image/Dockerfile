# opencode 2 sandbox image. Built by `opencode-sandbox --build-only`, which passes the build args below
# (the checksum comes from the GitHub release) and adds extra-packages.txt to the build context.
FROM debian:bookworm-slim

ARG OC_VERSION
ARG OC_SHA256
ARG UID=1000

# Base tools, so the agent rarely needs to install anything for common work.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl git ripgrep less procps sudo \
        python3 python3-venv python3-pip \
 && pip3 install --break-system-packages --no-cache-dir requests httpx \
 && rm -rf /var/lib/apt/lists/*

# Your own permanent additions: ~/.config/opencode-sandbox/extra-packages.txt, one Debian package per line.
COPY extra-packages.txt /tmp/extra-packages.txt
RUN pkgs="$(sed -e 's/#.*//' /tmp/extra-packages.txt | xargs)" \
 && if [ -n "$pkgs" ]; then apt-get update && apt-get install -y --no-install-recommends $pkgs \
      && rm -rf /var/lib/apt/lists/*; fi \
 && rm /tmp/extra-packages.txt

# opencode 2 from the GitHub release (npm and opencode.ai/install only ship 1.x), verified against its checksum.
RUN test -n "$OC_VERSION" && test -n "$OC_SHA256" \
 && curl -fsSL -o /tmp/oc.tgz \
        "https://github.com/anomalyco/opencode/releases/download/v${OC_VERSION}/opencode-linux-arm64.tar.gz" \
 && echo "${OC_SHA256}  /tmp/oc.tgz" | sha256sum -c - \
 && mkdir /tmp/oc && tar -xzf /tmp/oc.tgz -C /tmp/oc \
 && install -m 0755 /tmp/oc/opencode /usr/local/bin/opencode \
 && rm -rf /tmp/oc /tmp/oc.tgz \
 && opencode --version \
 && rm -rf /tmp/opencode /tmp/.bun-*

# The agent gets passwordless sudo so it can install packages. Each run is a throwaway VM (--rm) with only
# the project mounted, and the network policy is enforced by pf on the Mac, out of reach of root in here.
# opencode.jsonc is mounted read-only at /etc/opencode/opencode.jsonc at run time.
# /tmp/opencode is the scratch dir opencode tells the agent to use: it must belong to agent, not to root (the
# `opencode --version` check above runs as root and would otherwise leave a root-owned one behind).
COPY sandbox.md /etc/opencode/sandbox.md
COPY ocs-entry /usr/local/bin/ocs-entry
RUN chmod 0644 /etc/opencode/sandbox.md && chmod 0755 /usr/local/bin/ocs-entry \
 && useradd -m -u "${UID}" -s /bin/bash agent \
 && echo 'agent ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/agent && chmod 0440 /etc/sudoers.d/agent \
 && install -d -o agent -g agent /home/agent/.local /home/agent/.local/share \
        /home/agent/.local/share/opencode /home/agent/.local/state /home/agent/.cache /home/agent/.config \
        /home/agent/.config/opencode /home/agent/.config/opencode/plugins \
 && install -d -o agent -g agent -m 0700 /tmp/opencode

# curl in the sandbox sends the User-Agent of a current Chrome on Linux instead of `curl/<version>`, so fetches
# by the agent do not announce a tool. The format is Chrome's reduced UA string (minor versions are always
# 0.0.0, Linux is always "X11; Linux x86_64"); bump the major version now and then.
RUN printf '%s\n' 'user-agent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36"' \
        > /home/agent/.curlrc \
 && chmod 0644 /home/agent/.curlrc

ENV OPENCODE_CONFIG=/etc/opencode/opencode.jsonc \
    OPENCODE_DISABLE_AUTOUPDATE=true \
    OPENCODE_DISABLE_MODELS_FETCH=true \
    OPENCODE_DISABLE_FREE_MODELS=true \
    OPENCODE_DISABLE_CLAUDE_CODE=true \
    OPENCODE_DISABLE_PROJECT_CONFIG=true

USER agent
WORKDIR /workspace
ENTRYPOINT ["/usr/local/bin/ocs-entry"]
