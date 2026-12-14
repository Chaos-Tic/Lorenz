#!/usr/bin/env bash
# Runs submit.sh against a stand-in for gh, to check what it would send to
# GitHub without sending anything: the release must exist (its installer is
# downloaded), and GitHub's own answers are not tested here.
#   packaging/winget/tests/submit.sh VERSION
set -euo pipefail
version=${1:?usage: packaging/winget/tests/submit.sh VERSION}
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# Answers as gh would after --jq, and records every call that writes.
printf '%s\n' "$*" >>"$CALLS/all"
case "$*" in
    *"contents/manifests/c/ChaosTic/Lorenz --silent") exit 0 ;;
    *"contents/manifests/c/ChaosTic/Lorenz/"*) exit 1 ;;
    *search/issues*) echo 0 ;;
    "api user "*) echo someone ;;
    *"repos/microsoft/winget-pkgs --jq .default_branch") echo master ;;
    *git/ref/heads/master*) echo 1111111111111111111111111111111111111111 ;;
    *"query(\$owner"*) echo FORK_ID ;;
    *createRef*) printf '%s\n' "$*" >"$CALLS/ref" ;;
    *"graphql --input -"*) cat >"$CALLS/commit.json" ;;
    *repos/microsoft/winget-pkgs/pulls*) printf '%s\n' "$*" >"$CALLS/pull"; echo https://github.com/microsoft/winget-pkgs/pull/0 ;;
    *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export CALLS="$work/calls" && mkdir "$CALLS"

echo "== without a token"
PATH="$work/bin:$PATH" WINGET_TOKEN='' bash "$here/submit.sh" "$version" | grep -q 'WINGET_TOKEN not configured'
test ! -e "$CALLS/all"

echo "== dry run"
PATH="$work/bin:$PATH" WINGET_TOKEN=token DRY_RUN=1 bash "$here/submit.sh" "$version" >"$work/log"
grep -q 'nothing was sent' "$work/log"
test ! -e "$CALLS/ref" && test ! -e "$CALLS/commit.json" && test ! -e "$CALLS/pull"

echo "== submission"
PATH="$work/bin:$PATH" WINGET_TOKEN=token bash "$here/submit.sh" "$version" >"$work/log"
grep -q '::notice::winget: https://github.com/microsoft/winget-pkgs/pull/0' "$work/log"
grep -q 'repository=FORK_ID' "$CALLS/ref"
grep -q "name=refs/heads/ChaosTic.Lorenz-$version-" "$CALLS/ref"
grep -q 'oid=1111111111111111111111111111111111111111' "$CALLS/ref"
input=.variables.input
test "$(jq -r "$input.branch.repositoryNameWithOwner" "$CALLS/commit.json")" = someone/winget-pkgs
test "$(jq -r "$input.expectedHeadOid" "$CALLS/commit.json")" = 1111111111111111111111111111111111111111
test "$(jq -r "$input.message.headline" "$CALLS/commit.json")" = "New version: ChaosTic.Lorenz version $version"
test "$(jq -r "$input.fileChanges.additions | length" "$CALLS/commit.json")" = 3
# What the commit carries must be the manifests that passed the checks.
mkdir "$work/sent"
for index in 0 1 2; do
    path=$(jq -r "$input.fileChanges.additions[$index].path" "$CALLS/commit.json")
    test "$(dirname "$path")" = "manifests/c/ChaosTic/Lorenz/$version"
    jq -r "$input.fileChanges.additions[$index].contents" "$CALLS/commit.json" | base64 -d >"$work/sent/$(basename "$path")"
done
"${PYTHON:-python3}" "$here/manifest.py" check "$work/sent" --version "$version"
branch=$(jq -r "$input.branch.branchName" "$CALLS/commit.json")
grep -q "head=someone:$branch" "$CALLS/pull"
grep -q 'base=master' "$CALLS/pull"
grep -q "title=New version: ChaosTic.Lorenz version $version" "$CALLS/pull"
echo "submit.sh sends one commit with the three checked manifests of $version and opens the pull request"
