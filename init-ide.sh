#!/bin/bash

#
# Entrypoint for the vscode service (compose: entrypoint -> this script). Runs as
# uid 1000 at container start, after the mounts are in place, then exec's the
# OpenVSCode server as PID 1. Responsibilities: normalize the mounted SSH key
# permissions, enforce the connection token (auth), and launch the server.
# See DECISIONS.md (ADR-003 SSH, ADR-009 auth) and WORK-DOCKERFILE.md §6.
#

set -e # Exit immediately if a command fails

echo "--- Starting IDE Initialization ---"

#CLAUDE_BIN=$(find /home/workspace/.openvscode-server/extensions -name "claude" -type f 2>/dev/null | head -1)
#if [ -n "$CLAUDE_BIN" ]; then
#    ln -sf "$CLAUDE_BIN" /usr/local/bin/claude
#    echo "Claude Code CLI linked from $CLAUDE_BIN"
#else
#    echo "Warning: Claude Code binary not found, skipping symlink"
#fi

#mkdir -p /home/workspace/project/.m2-repository
#ln -s /home/workspace/project/.m2-repository /home/workspace/.m2/repository

# --- Normalize SSH permissions (see DECISIONS.md, ADR-003) ---
# Keys are bind-mounted at runtime (not baked into the image); ssh refuses keys
# that are too open. Fix modes here, tolerant of an absent/empty mount so startup
# never breaks. Explicit path on purpose (terminal HOME is /home/openvscode-server,
# which may differ from this script's $HOME).
SSH_DIR="/home/openvscode-server/.ssh"
if [ -d "$SSH_DIR" ]; then
    chmod 700 "$SSH_DIR"       2>/dev/null || true   # the dir itself
    chmod 600 "$SSH_DIR"/*     2>/dev/null || true   # keys, config, known_hosts: owner-only
    chmod 644 "$SSH_DIR"/*.pub 2>/dev/null || true   # public keys may be world-readable
    echo "SSH permissions normalized in $SSH_DIR"
else
    echo "No $SSH_DIR present; skipping SSH permission fixup"
fi

# --- Connection token (auth) — see DECISIONS.md ADR-009 ---
# The IDE's only built-in auth is a connection token, and it's ENFORCED: bootstrap.sh
# generates one into .env (VSCODE_CONNECTION_TOKEN) and compose passes it in here as
# CONNECTION_TOKEN. An empty token is a misconfiguration, not an "open mode" (no-auth/
# POC mode was dropped) — so refuse to start rather than expose an unauthenticated IDE.
if [ -z "${CONNECTION_TOKEN:-}" ]; then
    echo "ERROR: CONNECTION_TOKEN is empty — refusing to start an unauthenticated IDE." >&2
    echo "       Set VSCODE_CONNECTION_TOKEN in .env (bootstrap.sh generates one)," >&2
    echo "       then 'docker compose up' again." >&2
    exit 1
fi

# Pass the token via a FILE, not --connection-token <value>, so the secret never shows
# up in the process list (ps / /proc). Written owner-only in this user's home.
TOKEN_FILE="/home/openvscode-server/.vscode-connection-token"
( umask 077; printf '%s' "$CONNECTION_TOKEN" > "$TOKEN_FILE" )

echo "--- Initialization Complete. Launching VS Code Server ---"

# Hand over control to the actual VS Code binary.
# 'exec' ensures the server becomes PID 1 and gets its signals (clean shutdowns).
exec /home/.openvscode-server/bin/openvscode-server \
     --host 0.0.0.0 \
     --connection-token-file "$TOKEN_FILE" \
     --telemetry-level off
