#!/usr/bin/env bash
# Sends a release to winget: writes the manifests of VERSION from the
# templates of this folder, checks them (manifest.py) and opens the pull
# request on microsoft/winget-pkgs from the fork of the account that owns
# WINGET_TOKEN, as one commit. Runs in the CI release job, from the
# repository root:
#   GH_TOKEN=... WINGET_TOKEN=... packaging/winget/submit.sh VERSION
# GH_TOKEN reads public repositories; WINGET_TOKEN is a classic personal
# access token with the public_repo scope. Without it, or when there is
# nothing to send, the script prints a notice and stops.
# DRY_RUN=1 stops before anything is written to GitHub.
set -euo pipefail
version=${1:?usage: packaging/winget/submit.sh VERSION}
identifier=ChaosTic.Lorenz
upstream=microsoft/winget-pkgs
path=manifests/c/ChaosTic/Lorenz
repository=${GITHUB_REPOSITORY:-Chaos-Tic/Lorenz}
title="New version: $identifier version $version"
here=$(dirname "$0")

if [ -z "${WINGET_TOKEN:-}" ]; then
    echo "::notice::WINGET_TOKEN not configured; skipping winget."
    exit 0
fi
if ! gh api "repos/$upstream/contents/$path" --silent 2>/dev/null; then
    echo "::notice::$identifier is not in winget-pkgs yet: submit the first version by hand, later releases follow automatically."
    exit 0
fi
if gh api "repos/$upstream/contents/$path/$version" --silent 2>/dev/null; then
    echo "::notice::winget-pkgs already has $identifier $version."
    exit 0
fi
# A second pull request for the same version is closed as a duplicate.
open=$(gh api -X GET search/issues -f q="repo:$upstream is:pr is:open in:title \"$identifier version $version\"" --jq .total_count)
if [ "$open" != 0 ]; then
    echo "::notice::A pull request for $identifier $version is already open on winget-pkgs."
    exit 0
fi

# The moderators ask for the latest manifest schema; the pull request template
# of winget-pkgs names it. A difference does not stop this release: it says
# that SCHEMA in manifest.py must be raised before the next one.
ours=$(sed -n 's/^SCHEMA = "\(.*\)"$/\1/p' "$here/manifest.py")
theirs=$(curl -fsSL "https://raw.githubusercontent.com/$upstream/master/.github/PULL_REQUEST_TEMPLATE.md" |
    grep -o 'manifest/schema/[0-9]*\.[0-9]*\.[0-9]*' | head -n 1 | cut -d/ -f3 || true)
if [ -n "$theirs" ] && [ "$theirs" != "$ours" ]; then
    echo "::warning::winget-pkgs asks for manifest schema $theirs; packaging/winget/manifest.py writes $ours."
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The checksum comes from the file winget will download.
installer="https://github.com/$repository/releases/download/v$version/Lorenz-Setup-x64.exe"
curl -fsSL --retry 3 -o "$work/installer.exe" "$installer"
sha256=$(sha256sum "$work/installer.exe" | cut -d' ' -f1)
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install --quiet --disable-pip-version-check -r "$here/requirements.txt"
"$work/venv/bin/python" "$here/manifest.py" render --version "$version" --sha256 "$sha256" --out "$work/manifests"
for file in "$work"/manifests/*.yaml; do
    echo "::group::$(basename "$file")"
    cat "$file"
    echo "::endgroup::"
done
if [ -n "${DRY_RUN:-}" ]; then
    echo "DRY_RUN: the manifests are valid, nothing was sent."
    exit 0
fi

# From here on, as the owner of the fork.
export GH_TOKEN=$WINGET_TOKEN
user=$(gh api user --jq .login)
base=$(gh api "repos/$upstream" --jq .default_branch)
head=$(gh api "repos/$upstream/git/ref/heads/$base" --jq .object.sha)
fork=$(gh api graphql -f owner="$user" --jq .data.repository.id -f query='
    query($owner: String!) { repository(owner: $owner, name: "winget-pkgs") { id } }')
# A new branch of the fork, at the head of winget-pkgs: the fork itself may be behind.
branch="$identifier-$version-$(date -u +%Y%m%d%H%M%S)"
gh api graphql -f repository="$fork" -f name="refs/heads/$branch" -f oid="$head" --silent -f query='
    mutation($repository: ID!, $name: String!, $oid: GitObjectID!) {
        createRef(input: {repositoryId: $repository, name: $name, oid: $oid}) { ref { name } }
    }'
# One commit with the three files, so the validation runs once, on the final manifests.
additions=$(for file in "$work"/manifests/*.yaml; do
    jq -n --arg path "$path/$version/$(basename "$file")" --arg contents "$(base64 -w0 "$file")" \
        '{path: $path, contents: $contents}'
done | jq -s .)
jq -n --arg repository "$user/winget-pkgs" --arg branch "$branch" --arg head "$head" \
    --arg title "$title" --argjson additions "$additions" '{
        query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { url } } }",
        variables: {input: {
            branch: {repositoryNameWithOwner: $repository, branchName: $branch},
            expectedHeadOid: $head,
            message: {headline: $title},
            fileChanges: {additions: $additions}
        }}
    }' | gh api graphql --input - --silent
body="$identifier $version, sent by the release workflow of https://github.com/$repository
(${GITHUB_SERVER_URL:-https://github.com}/$repository/actions/runs/${GITHUB_RUN_ID:-}).

Before this pull request was opened, the workflow checked the manifests against the $ours schemas,
ran \`winget validate --manifest\` on them, and installed and removed the package with \`winget install --manifest\` on a Windows runner.
Release notes: https://github.com/$repository/releases/tag/v$version"
url=$(gh api "repos/$upstream/pulls" -f title="$title" -f head="$user:$branch" -f base="$base" -f body="$body" --jq .html_url)
echo "::notice::winget: $url"
