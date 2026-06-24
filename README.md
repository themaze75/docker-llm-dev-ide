# llm-dev-ide

A template for rapidly standing up a **controlled, self-hosted coding
environment** to use — and experiment with — LLMs. It's **VS Code in your
browser**, in a container: clone it, run one script, and you have an IDE ready for
LLM-assisted coding.

Because everything runs in a **container**, the IDE — and any LLM agent you let
work in it — is isolated from your host OS instead of running loose on your
machine; run Docker on a separate VM or remote box and that isolation gets
stronger still. That's the "controlled" part, and an area we're actively building
out (tighter egress and sandboxing are on the roadmap).

The IDE ships as **vanilla VS Code** — no LLM tooling baked in. You set it up for
your use case by installing the matching extension and pointing it at the right
backend. The simplest is **Claude Code** on a Claude subscription — it needs
nothing but the lean default stack. For multi-provider work you can turn on the
**optional** LLM gateway (LiteLLM, off by default) and drive it from a client
extension like **Continue**. Each use case has a short guide under [Recipes](#recipes).

It's a *template*: opinionated defaults that boot out of the box, with the knobs
you actually need exposed as plain config. No Docker expertise required to get
started; enough seams underneath for when you want to go deeper.

> **Status:** actively being shaped into a reusable template. The lean default
> stack (below) builds and runs from a fresh clone. Some advanced paths are
> scaffolded but not yet end-to-end — those are marked **🚧 in progress**.

---

## What's in the box

Three small services, layered front to back:

```
  you ──HTTPS──▶  Caddy  ──▶  OpenVSCode Server  ──▶  LiteLLM  ──▶  providers
                (reverse      (the browser IDE)      (LLM gateway,   (Gemini,
                 proxy +                              optional)      Anthropic,
                 TLS)                                                OpenRouter…)
```

- **OpenVSCode Server** — VS Code in your browser, the thing you actually use.
- **Caddy** — puts HTTPS in front of the IDE and is your single entry point.
- **LiteLLM** — an optional gateway that lets one OpenAI-style endpoint fan out
  to many providers. **Off by default** — the lean stack is just IDE + Caddy,
  which is all you need for Claude Code on a Claude subscription.

> **New to Docker?** You need [Docker](https://docs.docker.com/get-docker/) with
> the Compose plugin (`docker compose version` should print something). Compose
> reads `docker-compose.yml` and starts the services together; you mostly just
> run `docker compose up` and `docker compose down`. That's the depth required
> for the quick start.

> **On Windows, use WSL2.** Clone the repo into your WSL2 filesystem and run
> `bootstrap.sh` / `docker compose` from the WSL shell (Docker Desktop with the
> WSL2 backend, or Docker installed inside the distro). `bootstrap.sh` is a bash
> script and the stack expects a Linux environment — WSL2 is the supported
> Windows path, not native Windows / PowerShell.

---

## Quick start

```bash
./bootstrap.sh <domain>        # first run: seed config, create runtime dirs,
                               # generate an IDE auth token + SSH identity.
                               # use 'localhost' if you'll only browse from this machine.

docker compose up --build      # build the images and start everything
```

`bootstrap.sh` prints a **ready-to-click URL with your access token** when it
finishes. It's **idempotent** — re-run it any time to reprint that URL (it never
clobbers secrets you already have). The `<domain>` argument is only needed on the
very first run, before `.env` exists.

> Run `bootstrap.sh` as your **normal user**, not root — it creates files the
> container (uid 1000) must be able to write. Under `sudo` it re-execs itself as
> the invoking user; as real root it refuses.

To stop: `docker compose down`. Your work lives in `workspace/` and survives
restarts and rebuilds.

---

## Getting in (access & auth)

The IDE is protected by a **connection token** — a strong secret `bootstrap.sh`
generates into `.env` on first run. It is **always enforced**; there is no
no-auth mode (an empty token makes the server refuse to start, by design).

- Reach the IDE at `https://<IDE_DOMAIN>:<HTTPS_PORT>/?tkn=<token>` — bootstrap
  prints this exact URL, so you don't assemble it by hand.
- The cert is self-signed, so your browser shows a one-time trust warning. See
  **[Trust the HTTPS certificate](#recipe-trust-the-https-certificate)** to make
  it go away.
- **Rotate the token:** blank the `VSCODE_CONNECTION_TOKEN=` line in `.env` and
  re-run `bootstrap.sh`.

For setups reachable beyond your own machine, you can stack HTTP **basic auth** in
front — see **[Harden with basic auth](#recipe-harden-with-basic-auth)**.

*Why a token and not accounts: OpenVSCode's only built-in auth is a single shared
token. Full rationale in [DECISIONS.md](DECISIONS.md) ADR-009.*

---

## How this project is organized

Worth two minutes — it's the thing that makes the template safe to share and easy
to extend.

### Templates vs. your runtime copies

Every per-user file exists **twice**:

- **Tracked templates** live in [`seeds/`](seeds/) (plus the compose files,
  `Caddyfile`, and Dockerfiles). These are checked into git and carry **no
  personal data**.
- **Your runtime copies** — `.env`, `ide-ssh/`, `litellm_config/`,
  `docker-compose.override.yml`, `caddy-conf.d/`, and the `workspace/` volume —
  are **gitignored**. `bootstrap.sh` creates them from `seeds/` on first run, and
  never overwrites them after.

> **The one rule to remember:** to change a *shipped default*, edit the file under
> `seeds/`. Editing the root runtime copy only changes *your* machine (it's
> gitignored) and won't reach anyone else.

### Where each kind of setting goes

| Where | What goes there |
|---|---|
| **`.env`** | Simple knobs with sane defaults — ports, hostname, profiles, API keys. Every line is commented. Start here. |
| **`docker-compose.override.yml`** | *Structural* per-machine changes (extra hosts, extra mounts). Compose auto-merges it on top of the base file — no `-f` flag — so the base stays pristine. |
| **`caddy-conf.d/`** | Per-machine proxy snippets. Drop a `*.caddy` file in `global/` or `site/` to extend Caddy without editing the tracked `Caddyfile`. Bootstrap seeds `*.caddy.sample` examples — rename one to activate. |

The pattern throughout: **the tracked file stays pullable; your local changes go
in a gitignored seam beside it.** ([DECISIONS.md](DECISIONS.md) ADR-008 covers the
Caddy seam.)

> ⚠️ **Never commit identity data** — domains, IPs, API keys, tokens, SSH keys.
> Treat every tracked file as world-readable; this repo may go public.

---

## Recipes

### Recipe: Claude Code (the lean default)

Nothing to configure. The default stack is IDE + Caddy, gateway off — Claude Code
talks to Anthropic **directly** (it does *not* go through LiteLLM).

1. `./bootstrap.sh <domain>` → `docker compose up --build`
2. Open the printed URL.
3. Install the **Claude Code** extension in the IDE; sign in with your Claude
   subscription.

That's the whole thing. *(Verified end-to-end from a fresh clone — build, boot,
token auth, Claude Code → Sonnet.)*

---

### Recipe: Multi-provider via the LiteLLM gateway + Continue

Use other providers (e.g. **Gemini**) from the **Continue** sidebar, brokered by
LiteLLM so your provider keys never reach the client.

1. In `.env`: uncomment `COMPOSE_PROFILES=litellm` and set a real provider key
   (the shipped `litellm_config/config.yaml` uses Gemini → set `GEMINI_API_KEY`).
2. `docker compose up --build`
3. Install the **Continue** extension.
4. Configure Continue **by hand** in `~/.continue/config.yaml` (its add-model UI
   is fiddly for custom endpoints; the file persists via the workspace mount):

   ```yaml
   models:
     - name: "Gemini Flash"
       provider: "openai"        # = "speak the OpenAI protocol", NOT OpenAI itself
       model: "gemini-flash"     # must match a model_name in litellm_config/config.yaml
       apiBase: "http://litellm:4000/v1"   # the gateway, by its compose service name
       apiKey: "sk-…"            # = LITELLM_MASTER_KEY from .env (the gateway's door key)
       roles: [chat, edit]
   ```

   The four things that matter: `provider: openai` is just the wire protocol;
   `model:` must match `litellm_config/config.yaml`; `apiBase:` points at the
   `litellm` service; `apiKey:` is your `LITELLM_MASTER_KEY` (generated by
   bootstrap), **not** a provider key.

> **🚧 In progress.** The gateway-on path isn't yet confirmed end-to-end, and a
> walkthrough/screenshots are pending. Treat this recipe as the intended shape,
> not a verified one.

> **Known quirk — disappearing Continue icon.** After a window reload the Continue
> Activity Bar icon can vanish (it docks into the **Explorer** sidebar instead).
> Fix: right-click the **Continue** header in Explorer → **Reset Location**, or
> drag it back to the Activity Bar. It's not uninstalled.

---

### Recipe: Add a language toolchain

The IDE builds from a vanilla **base** plus an optional **variant**. Pick one with
`IDE_DOCKERFILE` in `.env`:

- **unset** → `Dockerfile` — lean, no language toolchains (the default).
- `Dockerfile.java-maven` → adds Temurin JDK + Maven.
- point it at your own `Dockerfile.<stack>` (it just needs `FROM base`).

Java/Maven knobs (all in `.env`, all documented inline): `JAVA_MAJOR` (default
`21` LTS) or an exact `JAVA_VERSION` pin; `MAVEN_VERSION` + `MAVEN_CHECKSUM`. The
Maven repo persists in `workspace/`. ([DECISIONS.md](DECISIONS.md) ADR-010/011.)

---

### Recipe: Run several instances on one host

Give each clone a distinct `COMPOSE_PROJECT_NAME` and distinct host ports
(`HTTPS_PORT`, and `LITELLM_PORT` if the gateway is on) in `.env`. Compose
namespaces all containers, networks, and volumes by project, so copies don't
collide. ([DECISIONS.md](DECISIONS.md) ADR-007.)

---

### Recipe: Harden with basic auth

Stack an HTTP basic-auth prompt at Caddy, on top of the token (two gates):

1. Rename `caddy-conf.d/site/basic-auth.caddy.sample` → `basic-auth.caddy`.
2. Generate a hash: `docker run --rm caddy caddy hash-password --plaintext '…'`
   and drop it in the snippet.
3. Restart Caddy.

See the sample file's comments and [DECISIONS.md](DECISIONS.md) ADR-009.

---

### Recipe: Trust the HTTPS certificate

Caddy uses an **internal CA** browsers don't trust until you install its root.
Extract it:

```bash
docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt ./caddy_root.crt
```

Then install `caddy_root.crt` as a trusted root:

- **Windows:** Local Machine → Trusted Root Certification Authorities
- **macOS:** Keychain Access → System → set to "Always Trust"
- **Linux:** copy to `/usr/local/share/ca-certificates/` → `sudo update-ca-certificates`

The cert is issued for `IDE_DOMAIN` only (default `localhost`), so reaching the box
**by name** (LAN/remote) means setting `IDE_DOMAIN` to that name *and* trusting the
root.

> **Sharing one CA across multiple instances** (so you trust a single root, not
> one per instance) is a documented manual recipe — the `shared-ca.caddy.sample`
> snippet plus a cert mount in the override file. See the **SSL details** below
> and [DECISIONS.md](DECISIONS.md) ADR-008. ⚠️ The CA's `root.key` is identity
> data — keep it out of git.

---

### Recipe: SSH / git over SSH

`bootstrap.sh` generates a single container identity (`ide-ssh/id_ed25519`) and
prints the public key for you to register with your git host. One identity is the
right default here (the container is a single trust boundary). Per-service keys are
an advanced opt-in via `ide-ssh/config`. ([DECISIONS.md](DECISIONS.md) ADR-012.)

---

## Configuration reference

The knob panel is **`.env`**, and **every line is commented** — read it there
rather than duplicating it here. The headline knobs:

| Knob | Does |
|---|---|
| `IDE_DOMAIN` | Hostname Caddy mints its cert for (default `localhost`). |
| `HTTPS_PORT` | Caddy's host port — your entry point. |
| `VSCODE_CONNECTION_TOKEN` | IDE access token (generated; blank + re-run to rotate). |
| `COMPOSE_PROFILES` | `litellm` to turn the gateway on (off by default). |
| `COMPOSE_PROJECT_NAME` | Namespace prefix for running multiple instances. |
| `IDE_DOCKERFILE` | Pick the image variant (toolchain). |
| `IDE_BASE_IMAGE`, `NODE_VERSION`/`NODE_CHECKSUM` | Bump/pin the base image & Node. |
| `JAVA_MAJOR`/`JAVA_VERSION`, `MAVEN_VERSION`/`MAVEN_CHECKSUM` | JVM-variant pins. |
| `LITELLM_MASTER_KEY`, provider keys | Gateway door key (generated) + provider secrets. |

The "move-ahead" knobs (base image, Node, Java, Maven) ship **pinned** for
reproducible builds; set the matching `.env` value to advance on your own.
Version + checksum must move **together** — a mismatch fails the build by design.
([DECISIONS.md](DECISIONS.md) ADR-004/005/010.)

---

## SSL details

<!-- 🚧 OUTLINE — the full notes currently live in WORK-README.md's SSL section.
     Fold in here for the public README: the "reuse ONE CA across instances"
     recipe (pki snippet + override cert mount), the mount-don't-copy guidance,
     and the root.key-is-identity-data warning. Keep it concise; link ADR-008. -->

The **internal CA** trust steps are in the
**[Trust the HTTPS certificate](#recipe-trust-the-https-certificate)** recipe
above. The deeper topics — sharing one CA across instances, and choosing a TLS
identity per access mode (localhost / LAN-by-name / real public domain) — are
being consolidated here. For now see [DECISIONS.md](DECISIONS.md) ADR-008 and
[IDEAS.md](IDEAS.md) ("Access modes & TLS identity").

---

## Roadmap (🚧 in progress)

Scaffolded or planned, not yet realized:

- **Gateway-on path, verified end-to-end** — boot with `COMPOSE_PROFILES=litellm`
  and confirm a brokered request; finish the Continue walkthrough.
- **Auto-seed the Continue config** from `litellm_config/config.yaml` (one source
  of truth, generated commented-out — no drift).
- **MCP module** — Claude Code is an MCP client; document wiring servers (stdio /
  remote SSE/HTTP), consider shipping a default via project-scope `.mcp.json`, and
  explore an isolated MCP sidecar. ([IDEAS.md](IDEAS.md) #3.)
- **Deployment modes & platforms** — a `BIND_ADDR` knob and named recipes for
  localhost / LAN / remote, a fuller **Windows/WSL2** setup walkthrough, plus
  heavier security postures (read-only root FS, egress control) as optional
  profiles. ([IDEAS.md](IDEAS.md).)
- **Privacy/egress** — extension webviews still load from Microsoft's CDN, leaking
  your internal hostname; self-hosting that endpoint is parked. ([IDEAS.md](IDEAS.md).)
- **Public distribution model** — sharing curated milestones to a public repo via
  an orphan-branch release pipeline.

---

## Where the docs live

- **Inline first** — config files carry their own explanation in comments
  (especially `.env` and the `*.sample` snippets). When in doubt, read the file.
- **[DECISIONS.md](DECISIONS.md)** — the *why* behind every non-obvious choice
  (ADR-lite log). The reference this README points to throughout.
- **[IDEAS.md](IDEAS.md)** — parked future options and the roadmap's reasoning.
- **[CLAUDE.md](CLAUDE.md)** — conventions for working in this repo (templates vs.
  runtime copies, the never-commit-identity rule).
