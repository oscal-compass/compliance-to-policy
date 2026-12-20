#!/usr/bin/env bash
# Guards shared by release.yml and publish.yml. Every check fails closed: an
# unexpected API answer stops the run just like a failed check does.
#
# Usage:
#   check-release-tag.sh <tag> --release-must-not-exist   # release.yml
#   check-release-tag.sh <tag> --release-must-exist       # publish.yml
#
# Needs GH_TOKEN and GITHUB_REPOSITORY (both set on Actions runners), gh, jq
# and python3 >= 3.11 (for tomllib).
#
# Checks, in this order:
#   1. the tag exists on origin
#   2. it is an annotated tag that carries a signature, and GitHub reports
#      that signature as Verified
#   3. project.version in pyproject.toml at the tag equals the tag version
#   4. no published GitHub Release for the tag exists yet (release.yml), or
#      a published, non-draft Release exists (publish.yml). release.yml
#      creates the Release as a draft and publishes it only after the
#      integration test passes, so a draft means that run did not finish.
#
# When GITHUB_OUTPUT is set, tag, version, name and prerelease are written
# to it for later jobs.
set -euo pipefail

TAG="${1:-}"
MODE="${2:-}"

case "$MODE" in
  --release-must-not-exist | --release-must-exist) ;;
  *)
    echo "usage: $0 <tag> --release-must-not-exist|--release-must-exist" >&2
    exit 2
    ;;
esac

: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"
repo="$GITHUB_REPOSITORY"

# The tag is user input. Hold it to a plain version-tag shape before it goes
# anywhere near an API path or a ref.
if ! [[ "$TAG" =~ ^v[0-9][0-9A-Za-z.+-]*$ ]]; then
  echo "::error::'$TAG' is not a release tag; expected v<project.version>, e.g. v1.1.0"
  exit 1
fi
VERSION="${TAG#v}"

# Prints the HTTP status of a GET, or 000 when no response came back at all.
http_status() {
  local status
  status="$(gh api --include "$1" 2>/dev/null | head -n 1 | awk '{print $2}')" || true
  echo "${status:-000}"
}

# 1. The tag exists on origin. The workflows never create tags, so a typo or a
#    tag that was not pushed stops here.
status="$(http_status "repos/$repo/git/ref/tags/$TAG")"
case "$status" in
  200) ;;
  404)
    echo "::error::tag $TAG does not exist on origin; sign it with 'git tag -s' and push it first"
    exit 1
    ;;
  *)
    echo "::error::could not look up tag $TAG (HTTP $status)"
    exit 1
    ;;
esac
ref_json="$(gh api "repos/$repo/git/ref/tags/$TAG")"
if [ "$(jq -r '.ref' <<<"$ref_json")" != "refs/tags/$TAG" ]; then
  echo "::error::origin has no ref named exactly refs/tags/$TAG"
  exit 1
fi
echo "tag $TAG exists on origin"

# 2. Signed and Verified. A lightweight tag points straight at a commit and has
#    nowhere to carry a signature.
obj_type="$(jq -r '.object.type' <<<"$ref_json")"
obj_sha="$(jq -r '.object.sha' <<<"$ref_json")"
if [ "$obj_type" != "tag" ]; then
  echo "::error::$TAG is a lightweight tag (it points at a $obj_type), so it is not signed; recreate it with 'git tag -s'"
  exit 1
fi
verification="$(gh api "repos/$repo/git/tags/$obj_sha" --jq '.verification')"
echo "tag object $obj_sha: $(jq -c '{verified, reason}' <<<"$verification")"
if [ "$(jq -r '.signature // ""' <<<"$verification")" = "" ]; then
  echo "::error::tag $TAG is not signed; recreate it with 'git tag -s'"
  exit 1
fi
if [ "$(jq -r '.verified' <<<"$verification")" != "true" ]; then
  echo "::error::GitHub did not verify the signature on $TAG: $(jq -r '.reason' <<<"$verification")"
  exit 1
fi
echo "tag $TAG is signed and Verified"

# 3. The tag and the package agree. Read pyproject.toml as it is at the tag,
#    not on the branch the workflow was started from.
pyproject="$(gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/contents/pyproject.toml?ref=refs/tags/$TAG")"
read -r project_name project_version < <(
  python3 -c 'import sys, tomllib; p = tomllib.loads(sys.stdin.read())["project"]; print(p["name"], p["version"])' \
    <<<"$pyproject"
)
if [ "$project_version" != "$VERSION" ]; then
  echo "::error::tag $TAG says $VERSION but project.version in pyproject.toml at $TAG is $project_version"
  exit 1
fi
echo "project.version at $TAG is $project_version"

# 4. Release state. The releases/tags endpoint is documented to return a
#    published release, so a draft should read as 404. That is not relied on:
#    if a release does come back, its draft flag is checked as well.
status="$(http_status "repos/$repo/releases/tags/$TAG")"
draft=""
if [ "$status" = 200 ]; then
  draft="$(gh api "repos/$repo/releases/tags/$TAG" --jq '.draft')"
  case "$draft" in
    true | false) ;;
    *)
      echo "::error::could not read the draft flag of the GitHub Release for $TAG"
      exit 1
      ;;
  esac
fi
case "$MODE:$status:$draft" in
  --release-must-not-exist:404:) echo "no published GitHub Release exists for $TAG yet" ;;
  --release-must-not-exist:200:true)
    echo "only a draft GitHub Release exists for $TAG (left by an earlier run that did not finish); it will be replaced"
    ;;
  --release-must-not-exist:200:false)
    echo "::error::a published GitHub Release for $TAG already exists"
    exit 1
    ;;
  --release-must-exist:200:false) echo "a published GitHub Release for $TAG exists" ;;
  --release-must-exist:200:true | --release-must-exist:404:)
    echo "::error::no published GitHub Release exists for $TAG. The release workflow publishes it only after every job has passed, so that run either failed or has not been started."
    exit 1
    ;;
  *)
    echo "::error::could not look up the GitHub Release for $TAG (HTTP $status)"
    exit 1
    ;;
esac

# PEP 440 pre-releases (1.1.0a1, 1.1.0b1, 1.1.0rc1, 1.1.0.dev1).
prerelease=false
if [[ "$VERSION" =~ (a|b|rc|\.dev)[0-9]+ ]]; then
  prerelease=true
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "tag=$TAG"
    echo "version=$VERSION"
    echo "name=$project_name"
    echo "prerelease=$prerelease"
  } >>"$GITHUB_OUTPUT"
fi
echo "all checks passed for $TAG ($project_name $VERSION, prerelease=$prerelease)"
