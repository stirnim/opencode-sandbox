# Environment

You run inside a disposable Debian 12 (bookworm) container, as the user `agent` with passwordless sudo.

- Run commands with the `shell` tool. There is no `bash` tool.
- The project is mounted at `/workspace`. Only changes there persist. Everything else, including installed
  packages, is gone when the session ends.
- Install what you need: `sudo apt-get update && sudo apt-get install -y <pkg>`, `python3 -m venv .venv`, or
  `sudo pip3 install --break-system-packages <pkg>`.
- Network access depends on the session mode and may be restricted. If a download fails with "connection
  refused" or a DNS error, the host is blocked by policy: say so instead of retrying or looking for a way around it.
