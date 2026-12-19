#!/usr/bin/env bash
# scripts/publish.sh -- build the codebot journal and publish the generated
# HTML to the gh-pages branch of origin.
#
# GitHub Pages serves the prebuilt site as-is (we do NOT use Jekyll, hence
# .nojekyll). The journal repo's `main` branch keeps the source
# (docs/, zensical.toml, overrides/); gh-pages keeps only built output.
#
# The GitHub repo is published as a project site, served under the
# /journal/ subpath (https://thsigit.github.io/journal/). The build for
# publishing therefore overrides site_url to that URL (via a temporary
# config copy). The local build (systemd / manual) keeps the config's own
# site_url (homelab.home.arpa/journal).
#
# IMPORTANT: the publish build writes to a throwaway dir, never to the live
# /srv/www/journal, and publish.sh does not touch the local public dir at
# all. zensical-build-journal.service owns it (rsync -a --delete from the
# repo-local site/); this script's build carries the gh-pages site_url and would
# corrupt the local canonicals.
#
# Usage: ./scripts/publish.sh [--no-build]
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_DIR"

NO_BUILD=0
[[ "${1:-}" == "--no-build" ]] && NO_BUILD=1

GH_SITE_URL="https://thsigit.github.io/journal/"
BUILD_OUT="$REPO_DIR/.publish_tmp"

WT=""
cleanup() {
  rm -rf "$BUILD_OUT" "${TMP_CONF:-}"
  if [[ -n "$WT" && -d "$WT" ]]; then
    git worktree remove "$WT" --force 2>/dev/null || rm -rf "$WT"
  fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Preflight: prove we can push BEFORE spending minutes on a build.
#
# The original script did the build, the commit, and only then attempted the
# push. On 2026-09-29 the push failed (github.com was missing from
# known_hosts) and a month of posts went unpublished. Worse, the failure was
# unrecoverable by re-running: the local commit had already landed, so
# `git diff --cached --quiet` was true on the next run, the script printed
# "No changes to publish." and exited 0 -- never retrying the push. The site
# stayed stale indefinitely while the script reported success.
#
# So: check reachability up front, and always push when local is ahead of
# origin regardless of whether the content changed.
# ---------------------------------------------------------------------------
preflight() {
  if ! git remote get-url origin >/dev/null 2>&1; then
    echo "ERROR: no 'origin' remote configured. Nothing can be published." >&2
    echo "       git remote add origin git@github.com:<user>/<repo>.git" >&2
    return 1
  fi
  local url
  url="$(git remote get-url origin)"
  echo "==> Preflight: verifying we can reach origin ($url)"

  if [[ "$url" == git@* || "$url" == ssh://* ]]; then
    local host
    host="$(printf '%s' "$url" | sed -e 's#.*@##' -e 's#[:/].*##')"
    if ! ssh-keygen -F "$host" >/dev/null 2>&1; then
      echo "ERROR: no known_hosts entry for '$host'." >&2
      echo "       Verify the host key against the provider's published" >&2
      echo "       fingerprints, then add it. Do NOT bypass with" >&2
      echo "       StrictHostKeyChecking=no." >&2
      return 1
    fi
  fi

  if ! GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code origin HEAD >/dev/null 2>&1; then
    echo "ERROR: cannot reach origin (auth, host key, or network)." >&2
    echo "       Diagnose with:  git ls-remote origin" >&2
    return 1
  fi
  echo "    ok -- origin reachable and the host key is known."
}

preflight

if [[ "$NO_BUILD" -eq 0 ]]; then
  # Posts carry their own nav: frontmatter, so there is no staging step:
  # gen_home.py no longer injects anything. It still regenerates
  # docs/index.md and runs the navigation validator, which must pass
  # before we publish.
  echo "==> Regenerating index.md and validating navigation (gen_home.py)"
  python3 scripts/gen_home.py

  echo "==> Building site with zensical (site_url=$GH_SITE_URL)"
  CONF="$REPO_DIR/zensical.toml"
  TMP_CONF="$(mktemp "$REPO_DIR/zensical.publish.XXXX.toml")"
  sed -e "s#^site_url = .*#site_url = \"$GH_SITE_URL\"#" \
      -e "s#^site_dir = .*#site_dir = \".publish_tmp\"#" \
      "$CONF" > "$TMP_CONF"
  zensical build -f "$TMP_CONF"
fi

# NOTE: --no-build is only meaningful if a previous run left a build behind.
# cleanup() removes .publish_tmp on exit, so in practice a --no-build run has
# nothing to reuse and must say so plainly rather than dying on a missing dir.
SRC="$BUILD_OUT"
if [[ ! -d "$SRC" ]]; then
  if [[ "$NO_BUILD" -eq 1 ]]; then
    echo "ERROR: --no-build given, but no previous build is present at $SRC" >&2
    echo "       (the cleanup trap deletes it after every run, so this is" >&2
    echo "        almost always a mistake). Run without --no-build." >&2
    exit 1
  fi
  echo "ERROR: built site not found at $SRC" >&2
  exit 1
fi

# The local preview at homelab.home.arpa/journal is NOT updated here.
# zensical-build-journal.service owns /srv/www/journal and rebuilds it from
# source with the local site_url. This script's build carries the GitHub Pages
# site_url, so copying it in would replace every canonical with the gh-pages one
# -- and the service's `rsync -a --delete` would then wipe it anyway.

WT="$(mktemp -d /tmp/codebot-gh-pages.XXXX)"

# A previous run that died between `git worktree add` and cleanup leaves a
# registered worktree behind, and the next run then fails with
#   fatal: 'gh-pages' is already used by worktree at /tmp/...
# -- exit 128, with git's message as the only clue. Observed 2026-09-29.
# Prune first, then name the holder explicitly if it is still there.
echo "==> Preparing gh-pages worktree"
git worktree prune

add_worktree() {
  if git show-ref --verify --quiet refs/heads/gh-pages; then
    git worktree add "$WT" gh-pages
  elif git fetch origin gh-pages 2>/dev/null; then
    git worktree add "$WT" gh-pages
  else
    git worktree add -b gh-pages "$WT" --orphan
  fi
}

if ! add_worktree; then
  HOLDER=""
  if git show-ref --verify --quiet refs/heads/gh-pages; then
    HOLDER="$(git worktree list --porcelain | awk '/^worktree /{p=$2} /^branch refs\/heads\/gh-pages$/{print p}')"
  fi
  if [[ -n "$HOLDER" ]]; then
    echo "ERROR: the gh-pages branch is checked out at $HOLDER" >&2
    echo "       A previous publish run left that worktree registered." >&2
    echo "       If that path no longer exists, clear it with:" >&2
    echo "         git worktree remove $HOLDER --force" >&2
    echo "         git worktree prune" >&2
    exit 1
  fi
  exit 1
fi

echo "==> Syncing built site into gh-pages"
cd "$WT"
git rm -r --quiet --ignore-unmatch '*' 2>/dev/null || true
find . -maxdepth 1 -mindepth 1 ! -name '.git' -exec rm -rf {} +
cp -r "$SRC"/. "$WT"/
touch "$WT/.nojekyll"

# The rename in 1185257 (2026-10-06) changed all 186 post slugs, and the wipe
# above deletes every old path. GitHub Pages serves /404.html for ANY missing
# URL, so injecting the old->new map into the built 404.html rescues all 186
# renamed URLs with one file instead of keeping stale copies of every post.
# The local /srv/www/journal is deliberately not touched. Old renamed slugs
# resolve there only if they are still in the source docs/; since the rename in
# 1185257 they are not, so /journal/<old-slug>/ is a local 404. That is the
# intended trade: the local preview mirrors source, and the gh-pages 404 map is
# what rescues historical URLs.
REDIRECT_JS="$REPO_DIR/scripts/gh-pages-redirect.js"
if [[ -f "$REDIRECT_JS" && -f "$WT/404.html" ]]; then
  echo "==> Injecting renamed-slug redirect into 404.html"
  python3 - "$WT/404.html" "$REDIRECT_JS" <<'PYEOF'
import sys
html_path, js_path = sys.argv[1], sys.argv[2]
TAG = "<!-- renamed-slug-redirect -->"
html = open(html_path, encoding="utf-8").read()
if TAG in html:
    print("    already present, skipping")
else:
    block = ("\n" + TAG + "\n<script>\n"
             + open(js_path, encoding="utf-8").read() + "\n</script>\n")
    i = html.rfind("</body>")
    html = html[:i] + block + html[i:] if i != -1 else html + block
    open(html_path, "w", encoding="utf-8").write(html)
    print("    injected old->new slug map (%d bytes)" % len(block))
PYEOF
else
  echo "ERROR: renamed-slug redirect NOT injected" >&2
  echo "       missing: $REDIRECT_JS or $WT/404.html" >&2
  exit 1
fi

git add -A

COMMITTED=0
if git diff --cached --quiet; then
  echo "==> No content changes to commit."
else
  MSG="publish: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  git commit -q -m "$MSG"
  echo "==> Committed: $MSG"
  COMMITTED=1
fi

# ---------------------------------------------------------------------------
# Push whenever there is anything to send. The 2026-09-29 trap was that a
# failed push left the commit local, and the next run's "no content changes"
# check short-circuited before ever retrying. Always compare local to origin.
# ---------------------------------------------------------------------------
echo "==> Checking what origin still needs"
git fetch --quiet origin gh-pages 2>/dev/null || true

AHEAD=0
BEHIND=0
if git rev-parse --verify --quiet origin/gh-pages >/dev/null; then
  AHEAD=$(git rev-list --count origin/gh-pages..gh-pages)
  BEHIND=$(git rev-list --count gh-pages..origin/gh-pages)
fi

if [[ "$BEHIND" -gt 0 ]]; then
  echo "ERROR: gh-pages has diverged from origin ($BEHIND commit(s) on origin" >&2
  echo "       that are not local). Resolve manually before publishing:" >&2
  echo "         git fetch origin gh-pages" >&2
  echo "         git rebase origin/gh-pages gh-pages" >&2
  exit 1
fi

if [[ "$AHEAD" -eq 0 && "$COMMITTED" -eq 0 ]]; then
  echo "==> Nothing to publish; origin/gh-pages is already up to date."
  echo "==> Done."
  exit 0
fi

echo "==> Pushing gh-pages to origin ($AHEAD commit(s) ahead)"
git push origin gh-pages
echo "==> Pushed."

# Verify rather than trust: confirm origin now points at our commit.
git fetch --quiet origin gh-pages
LOCAL_SHA=$(git rev-parse gh-pages)
REMOTE_SHA=$(git rev-parse origin/gh-pages)
if [[ "$LOCAL_SHA" != "$REMOTE_SHA" ]]; then
  echo "ERROR: push appeared to succeed but origin/gh-pages is $REMOTE_SHA," >&2
  echo "       local is $LOCAL_SHA. The site may be stale." >&2
  exit 1
fi

echo "==> Verified: origin/gh-pages == $REMOTE_SHA"
echo "==> Done."
