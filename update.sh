#!/usr/bin/env bash
set -euo pipefail

# Resolve the real directory of this script (even when invoked via symlink)
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ "$SOURCE" != /* ]] && SOURCE="$DIR/$SOURCE"
done
REPO_DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"

SITE_URL="https://daarnolducsd.github.io/econ139"
DRY_RUN=false
SKIP_RENDER=false
COMMIT_MSG=""

usage() {
  cat <<EOF
Usage: update [options] [commit message]

Renders the ECON 139 textbook (HTML), commits and pushes changes to 'main',
and publishes '_book/' to the 'gh-pages' branch at:
  $SITE_URL

Options:
  --dry-run    Render and show pending changes without committing or pushing
  --no-render  Skip 'quarto render --to html' and publish existing '_book/'
  -h, --help   Show this help message

Examples:
  update
  update "Add recent AI papers to Chapter 8"
  update --dry-run
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --no-render)
      SKIP_RENDER=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [ -z "$COMMIT_MSG" ]; then
        COMMIT_MSG="$1"
      else
        COMMIT_MSG="$COMMIT_MSG $1"
      fi
      shift
      ;;
  esac
done

if [ -z "$COMMIT_MSG" ]; then
  COMMIT_MSG="Update textbook ($(date '+%Y-%m-%d %H:%M'))"
fi

for cmd in git quarto rsync; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: '$cmd' is not installed or not in PATH." >&2
    exit 1
  fi
done

cd "$REPO_DIR"

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "$CURRENT_BRANCH" != "main" ]; then
  echo "Error: Current branch is '$CURRENT_BRANCH'. Switch to 'main' before running update." >&2
  exit 1
fi

echo "==> Working in: $REPO_DIR"

if [ "$SKIP_RENDER" = false ]; then
  echo "==> Rendering HTML textbook with Quarto..."
  quarto render --to html
fi

if [ ! -f "$REPO_DIR/_book/index.html" ]; then
  echo "Error: '_book/index.html' not found. Render failed or '_book/' is missing." >&2
  exit 1
fi

touch "$REPO_DIR/_book/.nojekyll"

if [ "$DRY_RUN" = true ]; then
  echo "==> Dry run complete. Pending git changes on 'main':"
  git status -s
  exit 0
fi

echo "==> Fetching latest remote refs..."
git fetch origin main gh-pages

BEHIND_COUNT="$(git rev-list --count HEAD..origin/main)"
if [ "$BEHIND_COUNT" -gt 0 ]; then
  echo "Error: Local 'main' is behind 'origin/main' by $BEHIND_COUNT commit(s)." >&2
  echo "Run 'git pull --rebase origin main' first, then re-run 'update'." >&2
  exit 1
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "==> Committing changes on 'main'..."
  git add -A
  git commit -m "$COMMIT_MSG"
else
  echo "==> No new uncommitted changes on 'main'."
fi

AHEAD_COUNT="$(git rev-list --count origin/main..HEAD)"
if [ "$AHEAD_COUNT" -gt 0 ]; then
  echo "==> Pushing 'main' to origin..."
  git push origin main
else
  echo "==> 'main' is already up to date with origin."
fi

echo "==> Publishing '_book/' to 'gh-pages'..."
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/econ139-gh-pages.XXXXXX")"
cleanup() {
  git -C "$REPO_DIR" worktree remove --force "$TMP_DIR" >/dev/null 2>&1 || true
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

git worktree add --detach "$TMP_DIR" origin/gh-pages >/dev/null

rsync -a --delete \
  --exclude='.git' \
  --exclude='.DS_Store' \
  "$REPO_DIR/_book/" "$TMP_DIR/"

touch "$TMP_DIR/.nojekyll"

(
  cd "$TMP_DIR"
  git add -A
  if git diff --cached --quiet; then
    echo "==> Live site on 'gh-pages' is already up to date — no publish commit needed."
  else
    git commit -m "Publish textbook: $COMMIT_MSG" >/dev/null
    git push origin HEAD:gh-pages
    echo "==> Pushed updated site to 'gh-pages'."
  fi
)

# Keep local gh-pages branch synced with origin/gh-pages
git fetch origin gh-pages >/dev/null
git branch -f gh-pages origin/gh-pages >/dev/null

echo ""
echo "Done! Your textbook is updating online at:"
echo "  $SITE_URL"
echo "(GitHub Pages typically refreshes within 30-60 seconds.)"
