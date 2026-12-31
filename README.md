# airgap-bundle

[![Script checks and offline install test](https://github.com/NeshHari/airgap-bundle/actions/workflows/check.yml/badge.svg)](https://github.com/NeshHari/airgap-bundle/actions/workflows/check.yml)

airgap-bundle packs files, container images and Git repositories into one signed tar file, for installing software on a network without
internet access. On the offline side, a short Bash script checks the signature before it unpacks anything. It also remembers the newest
build time of each list, and rejects a bundle that is older.

In CI, a Rocky Linux 10 VM without a network card
[installs K3s from one bundle and upgrades it from a second](https://github.com/NeshHari/airgap-bundle/actions/runs/52936699732/job/163892523284).
It then rejects the first bundle, which is now out of date, and a copy of the second with one byte changed.

By [Nesh Hari](https://github.com/NeshHari) · [CI test](#ci-test) · [Build a bundle](#build-a-bundle) · [Open it offline](#open-it-offline)
· [What is verified](#what-is-verified)

```text
 connected side                                          offline side

 list ──lock──> list.lock ──build──> out.tar     ──┐
                (you review it)      out.tar.sig ──┴──> open-bundle ──> files, images, Git
                                                          ↑
 once, by hand:  open-bundle and trusted-signers ─────────┘
```

## CI test

On every push to `main`, GitHub Actions builds two bundles with different K3s versions and boots the VM with `-nic none`.
[This run](https://github.com/NeshHari/airgap-bundle/actions/runs/52936699732/job/163892523284) printed:

```text
==> Starting a server without a network card
==> this server has no network card, only: lo
==> /disc/old.tar is genuine, and unpacked in /root/old
==> installed K3s v1.37.2+k3s1 from the first bundle, and all its parts run
==> /disc/new.tar is genuine, and unpacked in /root/new
==> upgraded to K3s v1.37.4+k3s1 from the second bundle, and kept the data
==> every running image is in the bundle's lock file
==> refused the first bundle, because it is older than the one that was opened after it
==> refused a copy with one changed byte
all checks passed
```

- "All its parts run" means that the node is `Ready` on the expected version, and that CoreDNS, metrics-server, Traefik and the local path
  provisioner have rolled out.
- "Kept the data" means that a ConfigMap created before the upgrade is still there.
- The image check compares the image names in the Pod specifications with the lock file. It doesn't cover init containers or the digests
  that containerd reports.

K3s won't start without an address and a default route, so [the test](tests/offline/inside.sh) adds a dummy interface that leads nowhere.
The bundles take 314 and 318 MiB on disk, with [K3s, its eight images and two kernel packages](tests/offline/k3s-new). To run the test
yourself, use an x86-64 Linux machine with KVM, QEMU, qemu-img, xorriso and [what building needs](#build-a-bundle), and start
`bash tests/offline/run.sh`.

`./bundle check` runs [quicker tests](tests/selftest.sh) without a VM, and also needs [ShellCheck](https://www.shellcheck.net). They cover a
missing signature, an unknown key, a retired key, a rollback, and a file that changed after it was locked.

## Build a bundle

You need an Apple Silicon Mac or an x86-64 Linux machine with Git, OpenSSH, OpenSSL, curl and [jq](https://jqlang.org). `setup` downloads
the other tools, pinned in [tools.txt](tools.txt). This builds [example.list](example.list):

```bash
./bundle setup                       # install the tools, create a signing key
./bundle lock example.list           # write the digest of every item to example.list.lock
git diff example.list.lock           # review what changed, then commit it
./bundle build example.list out.tar  # download, scan, pack and sign those exact items
```

The result is `out.tar` and `out.tar.sig`. `build` doesn't overwrite them, so give the next release another file name and keep the name of
the list. Images from a registry are packed for `linux/arm64`, even on an x86-64 machine. For x86-64 servers, set
`BUNDLE_PLATFORM=linux/amd64` when you run `build`.

Tools, downloads and the signing key are kept in `~/.local/state/airgap-bundle`, or wherever `BUNDLE_STATE_DIR` points. Software lists are
cached there too, by image digest and not by platform. If you build for both platforms, use a separate `BUNDLE_STATE_DIR` for each and
select the same key with `BUNDLE_KEY`.

### What a list can hold

One item per line:

```text
file    https://example.com/tool.tar.gz
image   quay.io/keycloak/keycloak:26.8.4
archive file:///tmp/my-image.tar
git     https://github.com/me/my-repo main
```

Use `archive` for a local OCI image tarball, already built for the right platform. An `image` needs a tag, and a `git` item needs the name
of a branch, not a tag or a commit. Two files or archives can't have the same file name.

### Checking who published an image

If there is a `signers.txt` next to the list, `lock` also verifies images with [Cosign](https://github.com/sigstore/cosign). Each line holds
the start of an image name, a pattern for the identity that must have signed it, and the service that vouches for that identity:

```text
START_OF_IMAGE_NAME IDENTITY_PATTERN ISSUER
```

[This file](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/signers.txt) has three working lines. The first line
that matches an image applies. Only Cosign's keyless signatures are supported. An image without a matching line is pinned to its digest, and
nothing more is known about its origin.

## Open it offline

Do this once, over a channel you trust: copy `open-bundle` from this repository and `~/.local/state/airgap-bundle/trusted-signers` into one
folder on the offline side. The script keeps its history next to them, in `trusted-signers.opened`, so the folder has to stay writable.

For every release, copy `out.tar` and `out.tar.sig` into that folder and open them there. The last argument is a new folder for the
contents:

```bash
bash open-bundle out.tar trusted-signers release-1
```

The offline machine needs Bash, tar, awk and [OpenSSH 8.1](https://www.openssh.org/txt/release-8.1) or newer.

| In `release-1` | Contents |
|---|---|
| `files/` | Every `file` and `archive` item, under its own name. In the example, `k3s-images.txt` |
| `images.tar` | Every `image` item, if the list has any. K3s imports it from `/var/lib/rancher/k3s/agent/images` |
| `git/` | One Git bundle per repository. In the example: `git clone -b master release-1/git/Hello-World.bundle` |
| `contents/` | An SPDX software bill of materials for each image |
| `holes.txt` | How many critical and high vulnerabilities each image had on the day of the build, and how many of them have a fix |
| `lock.txt` | The lock file that the bundle was built from |
| `release.txt` | The name of the list and the build time |

An `archive` image is not part of `images.tar`, because K3s imports everything in there, and an archive may be meant for Podman. If a list
has one, load it with `podman load --input release-1/files/my-image.tar`.

## What is verified

| Step | Check |
|---|---|
| [`lock`](bundle#L54-L93) | Records the SHA-256 digest of each file, the digest that the registry reports for each image, and the newest commit of each Git branch. Verifies Cosign signatures where `signers.txt` asks for it |
| [`build`](bundle#L125-L172) | Stops if a downloaded file differs from the lock file. A file in the cache was checked when it was downloaded, and isn't checked again. Images are fetched by their locked digest. Git branches are packed at the locked commit, even if they have moved on |
| [`open-bundle`](open-bundle) | Verifies the signature over the whole tar file before it reads anything inside. Then compares the build time with the newest release opened from this list, and stops if the bundle is older |

The first `lock` accepts whatever it finds, so check that lock file before you sign a bundle. The signature then proves what you packed, and
not who published it.

An old release can still have a valid signature, so `open-bundle` also checks the build time:

- Bundles are compared if their lists have the same file name. `old/k3s` and `new/k3s` count as one list, but `k3s-old` and `k3s-new` don't.
- The time is that of the build machine, in seconds. A rebuild of old software therefore counts as new, and after a build with the clock set
  ahead, later ones are rejected until the time has passed.
- `bash open-bundle --older …` goes back on purpose. The newest release stays on record.
- Deleting `trusted-signers.opened` removes the protection.

I sign with OpenSSH because RHEL servers already have it, so there is no extra verification tool to carry across.

## Used in

The bundle for [highly-available-kubernetes](https://github.com/NeshHari/highly-available-kubernetes) holds the software for eight machines:
[20 registry images](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/list), a locally built Samba image, K3s and
its SELinux policy, SeaweedFS, nine Kubernetes manifests, and the Git repository that the cluster is deployed from. RHEL's packages come
from the DVD. [This run](https://github.com/NeshHari/highly-available-kubernetes/blob/main/tests/results/airgap.jsonl#L9-L24) installed the
eight machines from one bundle and provisioned them again from a second. Three of the 20 images have a
[signer rule](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/signers.txt), which is applied when the list is
locked.

## Limits

- Vulnerabilities are counted but don't stop a build. Grype uses the newest database it can download, so the same image can get another
  count later.
- The first bundle opened from a list has nothing to be compared with. Compare its `lock.txt` with the release that you approved.
- The signing key that `setup` creates has no passphrase, so anyone who can read it can sign bundles. `BUNDLE_KEY` selects another key, with
  its `.pub` file next to it. I haven't tested hardware keys.
- Replacing a key is manual. On each offline machine, add the new key to `trusted-signers` and give the old line a `valid-before` date,
  which [OpenSSH 8.7](https://www.openssh.org/txt/release-8.7) and newer compare with the machine's own clock.
- The automated tests don't cover Cosign, `archive` items, the software lists or the vulnerability counts. The VM test installs a single K3s
  server, without K3s's SELinux policy.
- airgap-bundle only moves files. [Zarf](https://docs.zarf.dev) also deploys them, and brings a registry for the cluster.

## Credits

| Tool | What it does here | Licence |
|---|---|---|
| [regctl](https://github.com/regclient/regclient) | Copies images from their registries | Apache 2.0 |
| [Cosign](https://github.com/sigstore/cosign) | Verifies who signed an image | Apache 2.0 |
| [Syft](https://github.com/anchore/syft) | Lists the packages in an image | Apache 2.0 |
| [Grype](https://github.com/anchore/grype) | Finds known vulnerabilities | Apache 2.0 |
| [jq](https://github.com/jqlang/jq) | Queries and edits JSON | MIT |
| [ShellCheck](https://github.com/koalaman/shellcheck) | Lints the Bash scripts | GPL 3.0 |

`./bundle setup` downloads the first four from their official releases.

## Licence

[MIT](LICENSE), © 2026 Nesh Hari. What you pack into a bundle keeps its own licence.
