# Releasing compliance-to-policy

The version is set by hand in `pyproject.toml`. CI never changes it, never creates
a tag and never signs anything: a maintainer signs the tag locally with their own
key, pushes it, and then starts the release by hand.

A release takes two workflow runs:

1. **release** (`.github/workflows/release.yml`): checks the tag, builds, creates the
   GitHub Release (wheel, sdist, a `.sigstore.json` bundle for each, `SHA256SUMS`,
   generated notes), publishes to TestPyPI and runs the integration test against it.
2. **publish** (`.github/workflows/publish.yml`): checks the tag and the release again,
   verifies the release assets against `SHA256SUMS` and uploads them to PyPI.

Release notes come from `gh release create --generate-notes`. `CHANGELOG.md` is frozen
at v1.0.0 and is not edited for new releases.

## Before you start

- You can push tags to `oscal-compass/compliance-to-policy`.
- Your git signs tags with a GPG or SSH key that is added to your GitHub account as a
  **signing** key, and the email in your git config is verified on that account.
  Without both, GitHub will not mark the tag Verified and the release stops.
- `gh` is installed and logged in, if you want to start the workflows from the
  command line.

## 1. Bump the version

In a PR, set `project.version` in `pyproject.toml`, for example `1.1.0`. For a
pre-release use the PEP 440 form, for example `1.1.0rc1` (not `1.1.0-rc.1`), so that
the tag, the package and the index all show the same string. Make the bump the last
commit of the PR, after review has passed:

```bash
git commit --signoff -m "chore: release 1.1.0"
```

Merge the PR.

## 2. Sign and push the tag

The tag is `v` followed by `project.version`, exactly.

```bash
git checkout main
git pull
git tag -s v1.1.0 -m 'v1.1.0'
git tag -v v1.1.0
git push origin v1.1.0
```

`git tag -v` checks the signature locally. On GitHub, the tag page should show
**Verified** before you go on.

## 3. Run the release workflow

Actions → **release** → Run workflow → `tag` = `v1.1.0`, or:

```bash
gh workflow run release.yml -f tag=v1.1.0
gh run watch
```

The first job stops the run before anything is built if:

- the tag does not exist on origin,
- the tag is not signed, or GitHub does not report its signature as Verified,
- the tag version and `project.version` at the tag disagree,
- a GitHub Release for the tag already exists.

Nothing has been uploaded at that point. Fix the cause and run the workflow again.

A version that contains `a`, `b`, `rc` or `.dev` is marked as a pre-release on GitHub.

## 4. Publish to PyPI

Only once every job of step 3 has passed:

Actions → **publish** → Run workflow → `release-tag` = `v1.1.0`, or:

```bash
gh workflow run publish.yml -f release-tag=v1.1.0
gh run watch
```

Before it downloads anything it checks that the tag exists, is signed and Verified,
matches `project.version` at the tag, and has a GitHub Release. It then checks the
downloaded wheel and sdist against `SHA256SUMS` and only uploads files that
`SHA256SUMS` lists.

## If something goes wrong

- **A guard failed in step 3 or 4**: nothing was uploaded. Fix the cause (push the
  tag, re-sign it, fix the version) and run the workflow again.
- **The tag was wrong and no release was created yet**: delete it
  (`git push --delete origin v1.1.0` and `git tag -d v1.1.0`), fix, and tag again.
- **TestPyPI or PyPI already has the version**: indexes never accept the same version
  twice. Bump to the next version (for example `1.1.1`) and start again from step 1.

## Verifying a release

Anyone can check a release's files:

```bash
gh release download v1.1.0 -R oscal-compass/compliance-to-policy -D c2p-v1.1.0
cd c2p-v1.1.0
sha256sum -c SHA256SUMS

python -m pip install sigstore
for f in *.whl *.tar.gz; do
  python -m sigstore verify identity \
    --bundle "$f.sigstore.json" \
    --cert-identity "https://github.com/oscal-compass/compliance-to-policy/.github/workflows/release.yml@refs/heads/main" \
    --cert-oidc-issuer https://token.actions.githubusercontent.com \
    "$f"
done

for f in *.whl *.tar.gz; do
  gh attestation verify "$f" -R oscal-compass/compliance-to-policy
done
```

`--cert-identity` names the workflow file and the branch it was run from; adjust
`refs/heads/main` if the release workflow was started from another branch.
