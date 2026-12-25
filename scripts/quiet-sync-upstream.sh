#!/bin/zsh
# Brings upstream's latest into Quiet: fetches upstream/main, merges it into
# the branch you are on (quiet/main), regenerates the project and builds.
#
#   scripts/quiet-sync-upstream.sh            merge, generate, build
#   scripts/quiet-sync-upstream.sh --check    only say what a merge would do
#   scripts/quiet-sync-upstream.sh --no-build merge and generate
#
# It never pushes, and never touches a branch with uncommitted changes. A
# merge that conflicts is left open for you, with each file marked as one
# Quiet touches on purpose (docs/quiet/UPSTREAM_TOUCHES.md) or a surprise.
# `git merge --abort` puts everything back.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

UPSTREAM_URL=https://github.com/kaishi00/hermes-conduit
TOUCHES=docs/quiet/UPSTREAM_TOUCHES.md
mode=full
case "${1:-}" in
  "") ;;
  --check) mode=check ;;
  --no-build) mode=nobuild ;;
  *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 64 ;;
esac

say() { print -r -- "$@" }
fail() { print -r -- "$1" >&2; exit "${2:-1}" }

git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UPSTREAM_URL" || exit 1
# Nothing here pushes; this keeps a stray `git push upstream` from working.
git remote set-url --push upstream DISABLED_no_push_to_upstream
say "Fetching upstream/main…"
git fetch --quiet upstream main || fail "Couldn't reach upstream."

branch=$(git branch --show-current)
new=$(git rev-list --count HEAD..upstream/main)
if (( new == 0 )); then
  say "Already has everything in upstream/main."
  [[ $mode == check ]] && exit 0
else
  say "$new new upstream commits for ${branch:-this checkout}:"
  git log --no-decorate --format='  %h %s' HEAD..upstream/main | head -20
  (( new > 20 )) && say "  … and $(( new - 20 )) more"
fi

# Says for each conflicting file whether Quiet edits it on purpose.
report() {
  local file expected=0 surprise=0
  for file in "$@"; do
    # The list names some files in full and their neighbours by name alone.
    if grep -qF -- "${file:t}" "$TOUCHES"; then
      say "  $file (Quiet edits this one: keep the lines marked QUIET)"; (( expected++ ))
    else
      say "  $file (NOT in $TOUCHES: look at why)"; (( surprise++ ))
    fi
  done
  say "$expected expected, $surprise not."
}

if [[ $mode == check ]]; then
  out=$(git merge-tree --write-tree --name-only --no-messages HEAD upstream/main); code=$?
  (( code > 1 )) && fail "git couldn't try the merge."
  if (( code == 0 )); then say "It would merge cleanly."; exit 0; fi
  say "It would conflict in:"
  report ${(f)"$(print -r -- "$out" | tail -n +2)"}
  exit 2
fi

# Nothing to merge still generates and builds: that is the second run, after
# a conflict was settled.
if (( new > 0 )); then
  [[ -n $branch ]] || fail "Check out a branch first (quiet/main)."
  [[ $branch == main ]] && fail "This is main, not Quiet's branch."
  [[ -z $(git status --porcelain --untracked-files=no) ]] || fail "Commit your changes first."

  before=$(git rev-parse HEAD)
  if ! git merge --no-edit upstream/main >/dev/null 2>&1; then
    conflicts=(${(f)"$(git diff --name-only --diff-filter=U)"})
    (( $#conflicts )) || fail "The merge didn't start: run git merge upstream/main to see why."
    say "Conflicts in:"
    report $conflicts
    say "Fix them, git add, git commit, then run this again to build."
    say "Or git merge --abort."
    exit 2
  fi
  say "Merged. To undo: git reset --keep ${before[1,10]}"

  # Quiet's hooks that a clean merge could still have dropped.
  for file in $(git grep -l 'QUIET' "$before" -- ':!Conduit/Quiet' ':!docs' ':!ConduitTests/Quiet' ':!scripts/quiet-sync-upstream.sh' | cut -d: -f2-); do
    was=$(git show "$before:$file" | grep -c QUIET); now=$(grep -c QUIET "$file" 2>/dev/null || true)
    (( ${now:-0} < was )) && say "  Look at $file: it had $was QUIET marks and has ${now:-0}."
  done
fi

command -v xcodegen >/dev/null || fail "xcodegen is missing: brew install xcodegen"
xcodegen generate --spec project.quiet.yml --quiet || fail "xcodegen failed."
say "Project generated."
[[ $mode == nobuild ]] && exit 0

log=$(mktemp -t quiet-sync)
say "Building for the simulator…"
if xcodebuild build -project Conduit.xcodeproj -scheme Conduit -configuration Debug \
    -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" -skipMacroValidation -skipPackagePluginValidation \
    ${QUIET_DERIVED_DATA:+-derivedDataPath} ${QUIET_DERIVED_DATA:-} > "$log" 2>&1; then
  say "Builds."
  grep -E 'Conduit/Quiet/.*warning:' "$log" | sort -u
  rm -f "$log"
else
  grep -E 'error:' "$log" | sort -u | head -20
  fail "The build failed. Log: $log"
fi
