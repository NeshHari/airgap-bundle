#!/usr/bin/env bash
# Builds a small bundle without internet, then checks that every way of tampering with it is noticed.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf "${sandbox:?}"' EXIT
fail() { echo "FAILED: $*"; exit 1; }
refuses() { # refuses WHY EXPECTED_MESSAGE COMMAND...
  local why=$1 expected=$2 message; shift 2
  if message=$("$@" 2>&1); then fail "accepted $why"; fi
  [[ $message == *"$expected"* ]] || fail "refused $why for the wrong reason: $message"
}

export BUNDLE_STATE_DIR=$sandbox/state
mkdir -p "$sandbox/state/cache" "$sandbox/state/tools"
ln -s /usr/bin/true "$sandbox/state/tools/regctl"
ssh-keygen -q -t ed25519 -N '' -f "$sandbox/state/signing-key"
ssh-keygen -q -t ed25519 -N '' -f "$sandbox/stranger"
printf 'airgap-bundle namespaces="airgap-bundle" %s\n' "$(cut -d ' ' -f 1,2 "$sandbox/state/signing-key.pub")" >"$sandbox/signers"

# One file and one Git repository, both from this computer.
echo 'first version' >"$sandbox/hello.txt"
git init --quiet --initial-branch=main "$sandbox/repo"
git -C "$sandbox/repo" -c user.name=test -c user.email=test@example.com commit --quiet --allow-empty --message='A commit'
printf '%s\n' '# a comment' "file file://$sandbox/hello.txt" "git $sandbox/repo main" >"$sandbox/list"
bundle=$sandbox/test.tar
"$here/bundle" lock "$sandbox/list" >/dev/null
"$here/bundle" build "$sandbox/list" "$bundle" >/dev/null

"$here/open-bundle" "$bundle" "$sandbox/signers" "$sandbox/opened" >/dev/null || fail "refused a good bundle"
[[ $(cat "$sandbox/opened/files/hello.txt") == 'first version' ]] || fail "the file is missing"
git clone --quiet --branch=main "$sandbox/opened/git/repo.bundle" "$sandbox/cloned" 2>/dev/null || fail "the repository is missing"

open() { "$here/open-bundle" "$1" "$sandbox/signers" "$sandbox/refused"; }
cp "$bundle" "$sandbox/changed.tar"; cp "$bundle.sig" "$sandbox/changed.tar.sig"
printf 'x' | dd of="$sandbox/changed.tar" bs=1 seek=2000 conv=notrunc 2>/dev/null
refuses "a bundle with one changed byte" "not signed by anyone" open "$sandbox/changed.tar"
cp "$bundle" "$sandbox/foreign.tar"
ssh-keygen -q -Y sign -f "$sandbox/stranger" -n airgap-bundle "$sandbox/foreign.tar" 2>/dev/null
refuses "a stranger's signature" "not signed by anyone" open "$sandbox/foreign.tar"
cp "$bundle" "$sandbox/unsigned.tar"
refuses "a bundle without a signature" "both needed" open "$sandbox/unsigned.tar"
printf 'airgap-bundle valid-before="20200101",namespaces="airgap-bundle" %s\n' "$(cut -d ' ' -f 1,2 "$sandbox/state/signing-key.pub")" >"$sandbox/retired"
refuses "a key that has been retired" "not signed by anyone" "$here/open-bundle" "$bundle" "$sandbox/retired" "$sandbox/refused"

# An older bundle is still genuine, so only the note of what was opened before can stop it.
sleep 1
"$here/bundle" build "$sandbox/list" "$sandbox/newer.tar" >/dev/null
"$here/open-bundle" "$sandbox/newer.tar" "$sandbox/signers" "$sandbox/newer" >/dev/null || fail "refused a newer bundle"
refuses "an older bundle" "older than one" open "$bundle"
"$here/open-bundle" --older "$bundle" "$sandbox/signers" "$sandbox/older" >/dev/null || fail "refused to go back on purpose"
refuses "an older bundle after going back once" "older than one" open "$bundle"
[[ ! -e $sandbox/refused ]] || fail "unpacked something from a refused bundle"

# The address now serves something else than when the list was locked.
echo 'second version' >"$sandbox/hello.txt"
mv "$sandbox/state/cache" "$sandbox/old-cache"; mkdir "$sandbox/state/cache"
refuses "a file that changed after it was locked" "not the file that was locked" "$here/bundle" build "$sandbox/list" "$sandbox/second.tar"
[[ ! -e $sandbox/second.tar ]] || fail "built a bundle from a changed file"
echo "all checks passed"
