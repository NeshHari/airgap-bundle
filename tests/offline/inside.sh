#!/usr/bin/env bash
# Runs as root on the server without a network card. Everything it uses comes from the disc.
set -euo pipefail
export PATH=$PATH:/usr/local/bin
say() { printf '==> %s\n' "$*"; }
trap 'say "stopped at line $LINENO"; journalctl --unit=k3s --no-pager --lines=30 || true' ERR

install_k3s() { # install_k3s FOLDER, as K3s describes for a server without internet
  mkdir -p /var/lib/rancher/k3s/agent/images
  cp "$1/images.tar" /var/lib/rancher/k3s/agent/images/
  install -m 0755 "$1/files/k3s" /usr/local/bin/k3s
  # The program is already in place, so the installer would see nothing new and leave the old one running.
  INSTALL_K3S_FORCE_RESTART=true INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_SKIP_SELINUX_RPM=true \
    sh "$1/files/install.sh" >/dev/null 2>&1
}

locked_version() { # locked_version FOLDER: the K3s version in the lock file of an opened bundle
  sed -n 's/^file .*download\/\(v[0-9.]*\)%2B\(k3s[0-9]*\).*/\1+\2/p' "$1/lock.txt"
}

ready() { # ready VERSION: the server runs it, and everything that K3s starts by itself works
  [[ $(k3s kubectl get nodes -o 'jsonpath={.items[0].status.nodeInfo.kubeletVersion}') == "$1" ]] &&
    k3s kubectl wait --for=condition=Ready node --all --timeout=5s &&
    for name in coredns local-path-provisioner metrics-server traefik; do
      k3s kubectl --namespace=kube-system rollout status "deployment/$name" --timeout=5s || return 1
    done
}

only_locked_images() { # only_locked_images FOLDER: every Pod uses images from the bundle that was opened there
  k3s kubectl get pods -A -o 'jsonpath={range .items[*].spec.containers[*]}{.image}{"\n"}{end}' | sort -u |
    while read -r image; do grep -qF "${image#docker.io/} " "$1/lock.txt" || exit 1; done
}

# K3s replaces its own parts a little after it has restarted, so for a while the old ones still look ready.
wait_for() { # wait_for VERSION FOLDER
  local tries=0
  until ready "$1" >/dev/null 2>&1 && only_locked_images "$2"; do
    ((++tries < 120)) || { k3s kubectl get pods -A; k3s kubectl get events -A | tail -n 20; return 1; }
    sleep 5
  done
}

cards=$(ls /sys/class/net)
[[ $cards == lo ]]
say "this server has no network card, only: $cards"
cp /disc/trusted-signers /root/

bash /disc/open-bundle /disc/old.tar /root/trusted-signers /root/old
# K3s wants an address and a default route, so give it a card that leads nowhere.
ip link add nowhere type dummy
ip address add 203.0.113.10/24 dev nowhere
ip link set nowhere up
ip route add default via 203.0.113.1 dev nowhere
old=$(locked_version /root/old)

# Rocky Linux 10 keeps some network modules that K3s needs in packages that a small install leaves out.
rpmkeys --import /etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-10
rpm --install /root/old/files/kernel-modules-*.rpm
install_k3s /root/old
wait_for "$old" /root/old
say "installed K3s $old from the first bundle, and all its parts run"
k3s kubectl create configmap kept --from-literal=from="$old" >/dev/null

bash /disc/open-bundle /disc/new.tar /root/trusted-signers /root/new
new=$(locked_version /root/new)
install_k3s /root/new
wait_for "$new" /root/new
[[ $(k3s kubectl get configmap kept -o 'jsonpath={.data.from}') == "$old" ]]
say "upgraded to K3s $new from the second bundle, and kept the data"
only_locked_images /root/new
say "every running image is in the bundle's lock file"

if bash /disc/open-bundle /disc/old.tar /root/trusted-signers /root/again 2>/root/message; then false; fi
grep -q 'older than one' /root/message
say "refused to open old.tar again, because new.tar was built later"

cp /disc/new.tar /disc/new.tar.sig /root/
printf x | dd of=/root/new.tar bs=1 seek=5000000 conv=notrunc 2>/dev/null
if bash /disc/open-bundle /root/new.tar /root/trusted-signers /root/again 2>/root/message; then false; fi
grep -q 'has changed since' /root/message
say "refused a copy with one changed byte"
echo "all checks passed"
