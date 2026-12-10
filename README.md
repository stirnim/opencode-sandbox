# opencode-sandbox

Run [opencode](https://github.com/anomalyco/opencode) 2 against a local model server, inside a throwaway
Linux VM on macOS, with the network policy enforced by the Mac's own firewall.

- **Filesystem:** each session is a fresh [Apple `container`](https://github.com/apple/container) VM that sees
  only the current project (at `/workspace`) and its own opencode session history. Not your home directory,
  SSH keys, other projects or your host opencode config.
- **Network:** pf on the Mac, out of reach of anything in the VM, decides what the sandbox can talk to. Three modes:

  | Mode | Internet | LAN and this Mac | Model server |
  |---|---|---|---|
  | `--web` (default) | yes (IPv4) | no | yes |
  | `--sandbox` | no | no | yes |
  | `--open` | yes | yes | yes |

  Extra hosts can be allowed per session (`TARGET` arguments).
- **Inside:** Debian 12 with git, ripgrep, curl and Python. The agent has passwordless `sudo`, so it can install
  what it needs. Installs vanish with the session; permanent ones go in `extra-packages.txt`.
- **No secrets:** made for a keyless local server (mlx-serve, vLLM, llama.cpp, LM Studio, Ollama's OpenAI API).
  Nothing in the VM holds a credential.

## Requirements

- Apple silicon Mac, macOS 26 (Tahoe) or later
- An OpenAI-compatible model server reachable over the LAN (or on this Mac, listening on its LAN IP)
- Homebrew, or Apple's `container` installed from its [releases](https://github.com/apple/container/releases)
- An admin account (`sudo`) for the one-time pf and sudoers setup

## Install

```bash
git clone https://github.com/stirnim/opencode-sandbox.git
cd opencode-sandbox
./install.sh
```

The first run asks for the model server URL, lists its models to pick one, and asks for the context size and a
command name (default `opencode-sandbox`). It writes them as the first profile into `config.env` and
`opencode.jsonc` (see [Model servers](#model-servers)). Then it:

1. installs Apple's `container` with Homebrew if it is missing, and starts its engine
2. copies the scripts to `~/.config/opencode-sandbox/lib/` and links the command into `~/.local/bin/`
3. builds the image (opencode release verified against its GitHub checksum)
4. installs the pf rules to `/etc/pf.anchors/ocs` and loads them into the `com.apple/ocs` anchor, which macOS
   already evaluates, so `/etc/pf.conf` is not edited
5. installs `/etc/sudoers.d/opencode-sandbox`, which lets the launcher check and reload those rules and add
   session targets without a password (only those exact `pfctl` commands)
6. runs `--check` to test the policy from inside the VM

Re-run `./install.sh` any time, for example after `git pull` or after changing `config.env`. It keeps your
configuration files and refreshes everything else.

## Usage

```bash
cd ~/src/myproject
opencode-sandbox                     # default mode (web)
opencode-sandbox --sandbox           # model server only
opencode-sandbox --open              # no network filter
opencode-sandbox --profile litellm   # another model server profile from config.env
opencode-sandbox 10.0.5.20 intranet.example.com https://app.test:8443   # also allow these hosts
opencode-sandbox -- --continue       # arguments after -- go to opencode
opencode-sandbox -- run "summarize this repo"
opencode-sandbox --shell             # bash in the sandbox instead of opencode
opencode-sandbox --check             # test the network policy
opencode-sandbox --rebuild           # force a rebuild (normally automatic, see below)
```

- Targets can be IPs, CIDR ranges, host names or URLs. The scheme, path and port are dropped, so the whole
  host is allowed. Names are resolved on the Mac and pinned in the VM's `/etc/hosts`. Targets live in a pf table
  for the session and are removed on exit.
- The launcher refuses to mount `/`, your home directory, `~/Documents`, `~/Desktop`, `~/Downloads`,
  `~/Library`, `~/.config` and `~/.ssh`.
- The VM's `~/.local/share` is kept per project in `~/.local/share/opencode-sandbox/<project>/`: opencode
  sessions (so `-- --continue` works) and data written by plugins.

## Configuration

All in `~/.config/opencode-sandbox/`:

| File | What | After a change |
|---|---|---|
| `config.env` | model server profiles (URL, model, small model, API key) and which one to use, default mode, clipboard relay, SearXNG URL, command name, CPUs and memory, opencode version, subnets | `./install.sh` for a new model server host or port, the command or subnets; otherwise nothing |
| `opencode.jsonc` | opencode config of the sandbox: a provider per model server, with model IDs, limits, reasoning variants, small model (the same model with thinking off). Mounted read-only | nothing |
| `extra-packages.txt` | Debian packages baked into the image | nothing (the next start rebuilds the image) |
| `cli.json` (optional) | opencode TUI settings and plugin options, like `~/.config/opencode/cli.json` | nothing |
| `plugins/` | opencode plugins: directories or symlinks to them, mounted read-only | nothing |

**Plugins.** Put a plugin directory, or a symlink to one, into `plugins/`, as you would into
`~/.config/opencode/plugins/`. For example
[opencode-session-stats](https://github.com/stirnim/opencode-session-stats):

```bash
git clone https://github.com/stirnim/opencode-session-stats.git ~/src/opencode-session-stats
ln -s ~/src/opencode-session-stats ~/.config/opencode-sandbox/plugins/session-stats
```

Plugins load without installing anything, so only plugins with no npm dependencies of their own work (the
plugin API, Solid and OpenTUI come with opencode). Their data lands in the per-project `~/.local/share` (for
session-stats: `~/.local/share/opencode-sandbox/<project>/opencode-session-stats/`). Plugin options go into
`cli.json` as `{"plugins": [{"package": "/home/agent/.config/opencode/plugins/<name>", "options": {...}}]}`,
using the path inside the VM. Plugin code runs inside the VM with the agent's rights, not on the Mac.

**Image rebuilds** happen automatically: the image tag includes the opencode version and a hash of the image
files and `extra-packages.txt`, so the next start after a change builds a new image and removes the old one.
After each build the launcher stops Apple's container builder VM, which would otherwise keep 2 GB of RAM.

See [Model servers](#model-servers) for switching between servers and models.

**opencode version.** By default (`OCS_OPENCODE_VERSION=host`) the sandbox runs the same opencode 2 version as
the Mac. After you upgrade opencode on the Mac, the next session builds a matching image and removes the old one.
Without opencode 2 on the Mac it uses the newest 2.x release, checked on install and on `--rebuild`. Set
`latest` to always take the newest release, or a fixed version such as `2.4.2` to pin it. Either way the
download is verified against the checksum GitHub publishes for the release.

## Model servers

`opencode.jsonc` holds a provider block for every server you use, each with its models. `config.env` has a
`profile` line for each, and says which one the session uses:

```bash
profile mlx     url=http://192.168.1.10:8000/v1 model=local/Qwen3-Coder small_model=local/Qwen3-Coder-nothink
profile llama   url=http://192.168.1.10:8080/v1 model=llama/gpt-oss-120b
profile litellm url=http://10.0.0.7:4000/v1 model=litellm/deepseek-v4.1-flash api_key=sk-...
OCS_PROFILE=mlx
```

- `model` and `small_model` are `provider/model key` as in `opencode.jsonc`, from the same provider.
  `small_model` (session titles and summaries) defaults to `model`.
- `api_key` defaults to `dummy`. The VM gets it as an environment variable, so the agent can read it.
- The launcher passes the chosen profile in as `OCS_MODEL_URL`, `OCS_MODEL_API_KEY`, `OCS_PROVIDER`,
  `OCS_MODEL` and `OCS_SMALL_MODEL`, which `opencode.jsonc` reads with `{env:...}`: every provider's `baseURL`
  is `{env:OCS_MODEL_URL}`, and only `{env:OCS_PROVIDER}` is enabled.

Switch by changing `OCS_PROFILE` (empty: the first profile), or per session with `--profile NAME`. Neither needs
`./install.sh`: the pf rules allow the host and port of every profile, so every session can reach all of them.
Re-run `./install.sh` only when a profile brings a host or port that no other profile has, whether new or
changed; until then the launcher refuses the filtered modes with "does not match config.env". Another model on a
known server needs only `opencode.jsonc` and a profile line.

A `config.env` from before profiles, with `OCS_MODEL_URL` and `OCS_MODEL_API_KEY` and the models set directly in
`opencode.jsonc`, keeps working as a single profile.

## Web search

opencode's `webfetch` tool fetches a page directly from the VM and returns it as markdown, so it works in
`--web` and is blocked in `--sandbox`. Its `websearch` tool sends the query to one of five hosted services built
into opencode (Exa, Parallel, Firecrawl, Tavily, TinyFish), without an API key. Those see the query, which the
model writes and which can describe your project, and your public IP. Exa's privacy policy says it trains models
on queries.

To keep queries away from them, run your own [SearXNG](https://docs.searxng.org/) and use the
[opencode-searxng](https://github.com/stirnim/opencode-searxng) plugin, which also explains the SearXNG setup:

```bash
git clone https://github.com/stirnim/opencode-searxng.git ~/src/opencode-searxng
ln -s ~/src/opencode-searxng ~/.config/opencode-sandbox/plugins/searxng
```

and set the URL in `config.env`, plus, optionally, a built-in provider for when SearXNG cannot be reached,
for example away from home:

```bash
OCS_SEARXNG_URL=http://10.0.0.2:8080
OCS_SEARXNG_FALLBACK=tavily
```

Then, on the next start:

- the SearXNG host is a target in every mode, so search also works in `--sandbox`, where `webfetch` and the rest
  of the internet stay blocked
- the URL is passed into the VM as `SEARXNG_URL` (and the fallback as `SEARXNG_FALLBACK`), where the plugin
  picks it up and makes SearXNG the default web search provider. The fallback needs the internet, so it works
  in `--web` but not in `--sandbox`.
- `--check` also tests that SearXNG answers

Use an IP address, or a name with an A record: the VM has no IPv6.

The launcher warns at start when only half of this is set up: `OCS_SEARXNG_URL` without the plugin in
`plugins/` (search would use the hosted providers), or the plugin without `OCS_SEARXNG_URL` (the plugin then
turns web search off). It also warns about a symlink in `plugins/` whose target is missing, which it skips.

## Copy and paste

The VM has no clipboard. When you copy text in opencode (select it, or use a copy command), opencode sends it
to the terminal as an OSC 52 escape sequence. Only the terminal can put it on the Mac's clipboard.

- **Ghostty, iTerm2, WezTerm, kitty:** OSC 52 works (in iTerm2, turn on Settings → General → Selection →
  "Applications in terminal may access clipboard"). Nothing else to do.
- **Apple Terminal** ignores OSC 52, so opencode says the text was copied, but nothing arrives. Set
  `OCS_CLIPBOARD=on` in `config.env`. The launcher then runs the container through `lib/ocs-clipboard`, a
  small Python relay on the Mac: it passes all terminal input and output through unchanged and hands the text
  of every OSC 52 write to `pbcopy`. It needs `python3` (the Xcode command line tools or Homebrew).

The relay is used only when the launcher runs in a terminal. It keeps the command's exit status, and closing the
window ends the session as before.

## How it works

```
 opencode-sandbox (bash, on the Mac)
   ├─ checks pf rules are loaded (reloads them after a reboot, refuses filtered modes if it can't)
   ├─ adds TARGETs to the pf table <ocs_allow>
   └─ container run --rm  ── VM on network "ocs" (192.168.65.0/24) or "ocs-web" (192.168.66.0/24)
                              ├─ /workspace                       ← the project (read-write)
                              ├─ ~/.local/share                   ← this project's sessions, plugin data
                              ├─ ~/.config/opencode/plugins/*     ← read-only
                              ├─ /etc/opencode/*                  ← config, cli.json (read-only)
                              └─ /etc/hosts                       ← read-only
 pf anchor com.apple/ocs filters everything that leaves those subnets
```

Hardening:

- **Network filtering:** pf filters traffic by the container networks' subnets. In the filtered modes the VM
  runs without `CAP_NET_ADMIN` and `CAP_NET_RAW`, so even root inside cannot change its address or forge packets
  to get out of the filtered subnet.
- **Fails closed:** the launcher will not start `--web` or `--sandbox` unless the rules are loaded. In
  `--sandbox` mode the VM itself also refuses to start opencode if it can reach the internet.
- **opencode is locked down:** its config is read-only, and project-level opencode config, autoupdate, model
  list downloads, free hosted models and Claude Code file loading are disabled.
- **Throwaway VMs:** `--rm` means nothing the agent does outside `/workspace` survives the session. If the
  launcher is stopped by a signal instead (closed terminal window, `kill`), it removes the VM itself.

## Limits

- **The project is writable,** including `.git` and any `.env` files in it. Keep secrets out of projects you
  open in the sandbox.
- **`--web` blocks all private IPv4 ranges** (10/8, 172.16/12, 192.168/16, 100.64/10, 169.254/16), apart from
  the model servers and targets. Public addresses are open, including networks your Mac reaches over a VPN.
- **No IPv6 in the sandbox.** Apple's `container` gives VMs no IPv6 route to the outside, in any mode. pf also
  drops IPv6 from the filtered networks, in case a later version adds it: LAN devices often have global IPv6
  addresses, which a fixed rule cannot tell apart from the internet.
- **Target IPs are fixed at session start.** A target behind a CDN whose IP changes needs a new session.
  Concurrent sessions share the target table, and the first to exit removes its targets.
- **The agent can write to the Mac's clipboard** when OSC 52 works (in the terminal or through `OCS_CLIPBOARD`), at
  any time, not only when you copy. Look at a command before you paste it into a shell.
- **Apple `container` mount bug:** Node's `fs.cpSync` into the project mount can fail with `EACCES`
  (`cp -a` and `copyFile` work).

## Uninstall

```bash
./uninstall.sh            # keeps ~/.config/opencode-sandbox and your sessions
./uninstall.sh --purge    # removes them too
```

Apple's `container` stays installed (`brew uninstall container`).

## Troubleshooting

- **"/etc/pf.anchors/ocs does not match config.env":** a profile has a new model server host or port, or
  you changed a subnet. Re-run `./install.sh`.
- **"subnet ... is already used":** another container network or a network this Mac is on uses
  192.168.65.0/24 or 192.168.66.0/24. Pick other /24s in `config.env` and re-run `./install.sh`.
- **The model server is not reachable:** check `curl <url>/models` on the Mac, then
  `opencode-sandbox --check`. The server must listen on its LAN address, not only on 127.0.0.1.
- **Look around inside:** `opencode-sandbox --shell`, then for example `curl -sI https://example.com`.

## License

MIT, see [LICENSE](LICENSE).
