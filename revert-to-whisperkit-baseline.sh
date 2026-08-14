#!/usr/bin/env bash
# Restores the code to the `whisperkit-baseline` tag — the WhisperKit-based
# transcription engine (live + post-hoc) snapshot from 2026-08-14 — without
# rewriting git history.
#
# Usage:
#   ./revert-to-whisperkit-baseline.sh            # inspect: new branch at the tag
#   ./revert-to-whisperkit-baseline.sh --restore  # make main match the tag (new commit)
set -euo pipefail

TAG="whisperkit-baseline"
cd "$(dirname "$0")"

if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "Tag '$TAG' not found locally — fetching…"
    git fetch origin "refs/tags/$TAG:refs/tags/$TAG"
fi

if [[ -n "$(git status --porcelain)" ]]; then
    echo "ERROR: working tree has uncommitted changes. Commit or stash first."
    exit 1
fi

if [[ "${1:-}" == "--restore" ]]; then
    echo "This will make 'main' match '$TAG' via a single revert commit"
    echo "(history is preserved; nothing is force-pushed)."
    read -r -p "Continue? [y/N] " answer
    [[ "$answer" == "y" || "$answer" == "Y" ]] || exit 0

    git checkout main
    # Stage the tag's tree over the current one, including deletions of
    # files that were added after the tag.
    git rm -r -q .
    git checkout "$TAG" -- .
    git add -A
    if git diff --cached --quiet; then
        echo "main already matches $TAG — nothing to do."
        git checkout -- . 2>/dev/null || true
        exit 0
    fi
    git commit -m "Revert to $TAG (WhisperKit transcription engine)"
    echo
    echo "Done. main now matches $TAG. Regenerate and build:"
    echo "  xcodegen generate && open PrivateNotetaker.xcodeproj"
    echo "Push when ready: git push"
else
    BRANCH="restore-$TAG"
    git checkout -B "$BRANCH" "$TAG"
    echo
    echo "Checked out '$TAG' on branch '$BRANCH' (main untouched)."
    echo "Build it:   xcodegen generate && open PrivateNotetaker.xcodeproj"
    echo "Go back:    git checkout main"
    echo "Adopt it:   ./revert-to-whisperkit-baseline.sh --restore"
fi
