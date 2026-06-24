#!/usr/bin/env bash
# Bootstrap a fresh checkout into a runnable environment.
# Idempotent: existing files/dirs are never overwritten. Safe to re-run.
set -euo pipefail

# This script needs no root of its own — it only copies seeds and makes dirs.
# But the container runs as uid 1000 and must be able to write to the files/dirs
# created here (workspace/, .env, ide-ssh/, ...). If those get created as root
# (e.g. `sudo ./bootstrap.sh`), startup later fails on permission denied. So if
# we're root via sudo, re-exec as the invoking user — nothing is ever created as
# root, now or for any step added later. (Run as real root, with no sudo user to
# fall back to, is refused rather than silently making root-owned files.)
if [ "$(id -u)" -eq 0 ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
    self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    echo "Running under sudo; re-running as '$SUDO_USER' so created files aren't root-owned."
    exec sudo -u "$SUDO_USER" -- "$self" "$@"
  fi
  echo "ERROR: run bootstrap.sh as your normal (non-root) user, not as root." >&2
  echo "       It needs no privileges, and its files must be owned by you so the" >&2
  echo "       container (uid 1000) can write to them." >&2
  exit 1
fi

cd "$(dirname "$0")"

# First run needs the IDE's domain/hostname (it sets IDE_DOMAIN + composes the access
# URL). Required only when .env doesn't exist yet — re-runs reuse what's in .env.
DOMAIN="${1:-}"
if [ ! -e .env ] && [ -z "$DOMAIN" ]; then
  echo "ERROR: first run needs the IDE's domain/hostname as an argument." >&2
  echo "  Usage: ./bootstrap.sh <domain>" >&2
  echo "  e.g.   ./bootstrap.sh ide.example.lan   (a LAN name / VM hostname)" >&2
  echo "         ./bootstrap.sh localhost         (local-only on this machine)" >&2
  echo "  It sets IDE_DOMAIN and generates the IDE connection token in .env." >&2
  exit 1
fi

# Read a KEY=value back out of .env (strips trailing inline comments + whitespace).
get_env() { sed -n "s/^$1=[[:space:]]*\([^[:space:]#]*\).*/\1/p" .env | tail -n1; }

copy_seed() {
  local src="$1" dest="$2"
  if [ -e "$dest" ]; then
    echo "  skip    $dest (already exists)"
  else
    mkdir -p "$(dirname "$dest")"
    cp -a "$src" "$dest"
    echo "  create  $dest"
  fi
}

echo "Seeding config from ./seeds ..."
# .env: create it from the seed (injecting the first-run domain) if absent. The
# connection token is handled separately just below, so the same step also powers the
# documented rotate flow.
if [ -e .env ]; then
  echo "  skip    .env (already exists)"
else
  cp -a seeds/.env .env
  sed -i "s|^IDE_DOMAIN=.*|IDE_DOMAIN=${DOMAIN}|" .env
  echo "  create  .env (IDE_DOMAIN=${DOMAIN})"
fi

# Ensure a connection token exists — auth is enforced (init-ide.sh refuses an empty
# one). This runs on EVERY invocation, so the documented rotate works: blank
# VSCODE_CONNECTION_TOKEN in .env, re-run, and a fresh token is generated here. A
# non-empty token is never touched (idempotent).
if [ -z "$(get_env VSCODE_CONNECTION_TOKEN)" ]; then
  # 48 URL-safe alnum chars from /dev/urandom (no openssl dependency). The `|| true`
  # guards against SIGPIPE from head closing the pipe early under `set -o pipefail`.
  token=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 48 || true)
  if [ -z "$token" ]; then
    echo "ERROR: could not generate a connection token (/dev/urandom unreadable?)." >&2
    exit 1
  fi
  # Replace the line if present (the usual case — rotate blanks but keeps it); append
  # it only if a hand-edited .env dropped the line entirely.
  if grep -q '^VSCODE_CONNECTION_TOKEN=' .env; then
    sed -i "s|^VSCODE_CONNECTION_TOKEN=.*|VSCODE_CONNECTION_TOKEN=${token}|" .env
  else
    printf 'VSCODE_CONNECTION_TOKEN=%s\n' "$token" >> .env
  fi
  echo "  token   generated VSCODE_CONNECTION_TOKEN in .env"
fi

# Ensure the LiteLLM gateway master key exists — same ensure/rotate pattern as the
# connection token above. Generated unconditionally (even when the gateway profile is
# off) so it's ready whenever the gateway is turned on; idempotent (a non-empty value
# is never touched); blank the line + re-run to rotate. LiteLLM expects an "sk-"
# prefix. Only the gateway uses it. See DECISIONS.md ADR-013.
if [ -z "$(get_env LITELLM_MASTER_KEY)" ]; then
  mk=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 48 || true)
  if [ -z "$mk" ]; then
    echo "ERROR: could not generate a LiteLLM master key (/dev/urandom unreadable?)." >&2
    exit 1
  fi
  mk="sk-${mk}"
  if grep -q '^LITELLM_MASTER_KEY=' .env; then
    sed -i "s|^LITELLM_MASTER_KEY=.*|LITELLM_MASTER_KEY=${mk}|" .env
  else
    printf 'LITELLM_MASTER_KEY=%s\n' "$mk" >> .env
  fi
  echo "  key     generated LITELLM_MASTER_KEY in .env"
fi
copy_seed seeds/ide-ssh ide-ssh

# Create the container's default SSH identity (a single ed25519 keypair for git
# access), if absent. Named id_ed25519 so stock ssh finds it with no config needed.
# Rationale (single identity, host-side, empty passphrase, warn-on-missing): ADR-012.
ssh_key=ide-ssh/id_ed25519
if [ -e "$ssh_key" ]; then
  echo "  skip    $ssh_key (already exists)"
elif command -v ssh-keygen >/dev/null 2>&1; then
  ssh-keygen -t ed25519 -N '' -C 'vscode-server' -f "$ssh_key" -q
  echo "  create  $ssh_key (+ .pub)"
else
  echo "  WARN    ssh-keygen not found; skipped generating $ssh_key." >&2
  echo "          Generate it yourself later with: ssh-keygen -t ed25519 -f $ssh_key" >&2
fi
copy_seed seeds/litellm_config litellm_config
copy_seed seeds/docker-compose.override.yml docker-compose.override.yml
# Caddy per-machine config seam (incl. *.caddy.sample examples; rename to *.caddy
# to activate). Seeding the tree also gives the bind mount a source that exists.
copy_seed seeds/caddy-conf.d caddy-conf.d

echo "Creating runtime volume directories ..."
for d in workspace; do
  if [ -d "$d" ]; then
    echo "  skip    $d/ (already exists)"
  else
    mkdir -p "$d"
    echo "  create  $d/"
  fi
done

echo "Checking required files ..."
missing=0
for f in init-ide.sh; do
  if [ ! -e "$f" ]; then
    echo "  MISSING $f (referenced by docker-compose.yml — must be created before 'up')"
    missing=1
  fi
done
[ "$missing" -eq 0 ] && echo "  ok"

echo
echo "Done. Next steps:"
echo "  1. (optional) add provider API keys / enable the gateway in .env"
echo "  2. register the container's key (see below) — or drop your own keys into"
echo "     ide-ssh/ and review ide-ssh/config for per-host routing"
echo "  3. (optional) tweak docker-compose.override.yml for this machine"
echo "  4. docker compose up --build"

# Guided access path (QOL): print the ready-to-click IDE URL, read from .env so it's
# also handy on re-runs. The token already lives in .env; surfacing it here is fine.
domain=$(get_env IDE_DOMAIN);  domain=${domain:-localhost}
port=$(get_env HTTPS_PORT);    port=${port:-3443}
tkn=$(get_env VSCODE_CONNECTION_TOKEN)   # guaranteed set by the ensure-token step above
echo
echo "Once it's up, open the IDE at:"
echo "  https://${domain}:${port}/?tkn=${tkn}"
echo "(Self-signed cert -> expect a one-time browser trust warning; see README 'SSL'.)"

# Surface the container's default public key (if present) so it can be registered with
# a git host without hunting for it. A public key is safe to display; the private half
# never leaves ide-ssh/.
if [ -e "$ssh_key.pub" ]; then
  echo
  echo "Container SSH public key (add to your git host, e.g. GitHub > Settings > SSH keys):"
  echo "  $(cat "$ssh_key.pub")"
fi
