#!/usr/bin/env bash
# Installs and upgrades a Kubernetes server that has no network card, from nothing but signed bundles.
# Needs an Intel or AMD computer running Linux with KVM, QEMU and xorriso.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
export BUNDLE_STATE_DIR=${BUNDLE_STATE_DIR:-$HOME/.local/state/airgap-bundle} BUNDLE_PLATFORM=linux/amd64
image=https://dl.rockylinux.org/pub/rocky/10/images/x86_64/Rocky-10-GenericCloud-Base-10.3-20261112.0.x86_64.qcow2

work=$(mktemp -d "${OFFLINE_TEST_DIR:-/var/tmp}/offline-test.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/disc" "$BUNDLE_STATE_DIR/lists"

# With internet: build one bundle per version. Both lists have the same name, so the second replaces the first.
"$root/bundle" setup
for version in old new; do
  mkdir -p "$work/$version"
  cp "$here/k3s-$version.lock" "$work/$version/k3s.lock"
  "$root/bundle" build "$work/$version/k3s" "$work/disc/$version.tar"
  sleep 1
done
cp "$root/open-bundle" "$BUNDLE_STATE_DIR/trusted-signers" "$here/inside.sh" "$work/disc/"

# The disc carries the bundles across. "cidata" makes the server run inside.sh when it first starts.
printf 'instance-id: offline\n' >"$work/disc/meta-data"
cat >"$work/disc/user-data" <<'YAML'
#cloud-config
hostname: offline
runcmd: [[sh, -c, "mkdir /disc; mount -r LABEL=cidata /disc; bash /disc/inside.sh >/dev/ttyS1 2>&1; poweroff"]]
YAML
xorriso -as mkisofs -quiet -V cidata -J -r -iso-level 3 -o "$work/disc.iso" "$work/disc" 2>/dev/null

server=$BUNDLE_STATE_DIR/cache/$(basename "$image")
if [[ ! -f $server ]]; then
  curl -fsSL -o "$server.part" "$image"
  curl -fsSL "$image.CHECKSUM" | grep -F "SHA256 ($(basename "$image"))" | sed "s/(.*)/($(basename "$server.part"))/" >"$server.sum"
  (cd "$(dirname "$server")" && sha256sum --check --quiet "$server.sum")
  mv "$server.part" "$server"
fi
qemu-img create -q -f qcow2 -b "$server" -F qcow2 "$work/server.qcow2" 20G

echo "==> Starting a server without a network card"
# Two serial lines: the first is the server's console, the second carries what inside.sh prints.
timeout "${OFFLINE_TEST_TIMEOUT:-1500}" qemu-system-x86_64 -accel "${OFFLINE_TEST_ACCEL:-kvm}" -cpu "${OFFLINE_TEST_CPU:-host}" \
  -smp 2 -m 4096 -nic none -display none -serial "file:$work/console" -serial "file:$work/results" \
  -drive "file=$work/server.qcow2,if=virtio,cache=unsafe" -drive "file=$work/disc.iso,if=virtio,format=raw,readonly=on" || true
tr -d '\r' <"$work/results"
grep -q '^all checks passed' "$work/results" || { tail -n 30 "$work/console"; echo "FAILED"; exit 1; }
