#!/bin/sh
set -eu

REPO="${CONTENT_REPO_PATH:-/content/akisok-site}"
SITE_BRANCH="${SITE_GIT_BRANCH:-main}"
TOKEN="${GIT_TOKEN:-${GITHUB_TOKEN:-}}"

export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-akisok-bot}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-akisok-bot@keresifon.com}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

# Retry network steps so a short DNS or GitHub outage doesn't crash-loop the pod.
# GIT_RETRIES attempts, waiting 5s, 10s, 15s, ... between them (~2.5 min total by default).
RETRIES="${GIT_RETRIES:-6}"
retry() {
  n=1
  while :; do
    if "$@"; then return 0; fi
    if [ "$n" -ge "$RETRIES" ]; then
      echo "entrypoint: giving up after $n attempts: $*" >&2
      return 1
    fi
    echo "entrypoint: attempt $n failed, retrying in $((n * 5))s: $*" >&2
    sleep $((n * 5))
    n=$((n + 1))
  done
}

if [ -n "$TOKEN" ]; then
  SITE_REMOTE="https://x-access-token:${TOKEN}@github.com/kere-sifon/akisok-site.git"
else
  KEY="${GIT_SSH_KEY_PATH:-/var/run/secrets/git-ssh/id_ed25519}"
  SSH_DIR="${HOME:-/tmp}/.ssh"
  install -d -m 700 "$SSH_DIR"
  if [ ! -f "$KEY" ]; then
    echo "Set GIT_TOKEN (HTTPS) or mount an SSH deploy key at $KEY" >&2
    exit 1
  fi
  cp "$KEY" "$SSH_DIR/id_ed25519"
  chmod 600 "$SSH_DIR/id_ed25519"
  # -s, not -f: a keyscan that failed (e.g. no DNS) leaves an empty file, and
  # ssh-home survives container restarts, so an empty file would block every later start.
  if [ ! -s "$SSH_DIR/known_hosts" ]; then
    retry sh -c "ssh-keyscan github.com > '$SSH_DIR/known_hosts' 2>/dev/null && [ -s '$SSH_DIR/known_hosts' ]"
  fi
  export GIT_SSH_COMMAND="ssh -i $SSH_DIR/id_ed25519 -o UserKnownHostsFile=$SSH_DIR/known_hosts -o StrictHostKeyChecking=yes"
  SITE_REMOTE="${SITE_GIT_REMOTE:-git@github.com:kere-sifon/akisok-site.git}"
fi

if [ ! -d "$REPO/.git" ]; then
  # No local copy: the admin can't work without one, so exit after retries and let k8s restart.
  rm -rf "$REPO" 2>/dev/null || true   # clear a half-finished clone from a failed attempt
  retry git clone --branch "$SITE_BRANCH" "$SITE_REMOTE" "$REPO"
else
  git -C "$REPO" remote set-url origin "$SITE_REMOTE"
  git -C "$REPO" checkout "$SITE_BRANCH"
  # A local copy exists: if GitHub stays unreachable, start on it rather than crash.
  if retry git -C "$REPO" fetch origin; then
    git -C "$REPO" pull --rebase origin "$SITE_BRANCH"
  else
    echo "entrypoint: WARNING starting on the existing local copy; it may be behind origin/$SITE_BRANCH" >&2
  fi
fi

git -C "$REPO" config user.name "$GIT_AUTHOR_NAME"
git -C "$REPO" config user.email "$GIT_AUTHOR_EMAIL"

exec uvicorn src.admin.main:app --host "${ADMIN_UI_HOST:-0.0.0.0}" --port "${ADMIN_UI_PORT:-8001}"
