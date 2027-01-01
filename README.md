# airgap-bundle

[![Script checks and offline install test](https://github.com/NeshHari/airgap-bundle/actions/workflows/check.yml/badge.svg)](https://github.com/NeshHari/airgap-bundle/actions/workflows/check.yml)

airgap-bundle packs files, container images and Git repositories into one tar file with a detached signature (`.sig`), for installing
software on a network without internet access. On the offline side, a short Bash script checks the signature before it unpacks anything. It
also remembers the newest build time of each list, and rejects a bundle that is older.

In CI, a test script [installs K3s from one bundle and upgrades it from
another](https://github.com/NeshHari/airgap-bundle/actions/runs/53076632783/job/164356428252) in a Rocky Linux 10 VM without a network card.
After the upgrade the VM rejects the first bundle, because it has opened a newer one, and a copy of the second with one byte changed,
because the signature no longer matches.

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
[This run](https://github.com/NeshHari/airgap-bundle/actions/runs/53076632783/job/164356428252) printed:

```text
==> Starting a server without a network card
==> this server has no network card, only: lo
==> /disc/old.tar is genuine, and unpacked in /root/old
==> installed K3s v1.37.2+k3s1 from the first bundle, and all its parts run
==> /disc/new.tar is genuine, and unpacked in /root/new
==> upgraded to K3s v1.37.4+k3s1 from the second bundle, and kept the data
==> every running image is in the bundle's lock file
==> refused to open old.tar again, because new.tar was built later
==> refused a copy with one changed byte
all checks passed
```

- "All its parts run" means that the node is `Ready` on the expected version, and that CoreDNS, metrics-server, Traefik and the local path
  provisioner have rolled out.
- "Kept the data" means that a ConfigMap created before the upgrade is still there.
- The image check compares the image names in the Pod specifications with the lock file. It doesn't cover init containers or the digests
  that containerd reports.

[The script in the VM](tests/offline/inside.sh) gives K3s an address and a default route to work with, on a dummy interface that leads
nowhere. Each bundle holds K3s, its eight images and two kernel packages, as locked in [k3s-old.lock](tests/offline/k3s-old.lock) and
[k3s-new.lock](tests/offline/k3s-new.lock). They take 318 and 314 MiB on disk. [run.sh](tests/offline/run.sh) copies both lock files to the
name `k3s.lock`, so the two bundles count as versions of one list.

To run the test yourself, you need an x86-64 Linux machine with KVM, QEMU, qemu-img, xorriso and the [build dependencies](#build-a-bundle):

```bash
bash tests/offline/run.sh
```

`./bundle check` runs [quicker tests](tests/selftest.sh) without a VM, and also needs [ShellCheck](https://www.shellcheck.net). They cover a
missing signature, an unknown key, a retired key, a rollback, and a download that no longer matches the lock file.

## Build a bundle

You need an Apple Silicon Mac or an x86-64 Linux machine with Git, OpenSSH, OpenSSL, curl and [jq](https://jqlang.org).

If one of these defaults doesn't suit you, export the variable before the first command and use the same value from then on:

| Variable | Default | Meaning |
|---|---|---|
| `BUNDLE_PLATFORM` | `linux/arm64` | The platform that images are packed for. Use `linux/amd64` for x86-64 servers |
| `BUNDLE_KEY` | `signing-key` in the folder below | The private key that signs bundles, with its `.pub` file next to it. `setup` creates it if it doesn't exist |
| `BUNDLE_STATE_DIR` | `~/.local/state/airgap-bundle` | The folder for tools, downloads and the signing key |

Start with [example.list](example.list):

```bash
./bundle setup                # install the tools, create a signing key
./bundle lock example.list    # write file and image digests and Git commits to example.list.lock
git diff example.list.lock
```

`setup` installs the versions in [tools.txt](tools.txt) and prints the path of a file called `trusted-signers`. The offline side needs that
file once.

Check that each URL, image and commit that changed is one you meant to release, and commit the lock file. For a new list, read the whole
lock file, because `git diff` doesn't show a file that Git isn't tracking yet. The platform isn't in the lock file, although one image
digest can cover several platforms, so note it in a comment in the list.

Then download, scan, pack and sign exactly what was locked:

```bash
./bundle build example.list out-1.tar
```

The result is `out-1.tar` and `out-1.tar.sig`. `build` never overwrites a bundle, so give the next one another name.

### What a list can hold

One item per line. A `#` starts a comment:

```text
file    https://example.com/tool.tar.gz
image   quay.io/keycloak/keycloak:26.8.4
archive file:///tmp/my-image.tar
git     https://github.com/me/my-repo main
```

Use `archive` for a local OCI image tarball, already built for the right platform. An `image` needs a tag, and a `git` item needs the name
of a branch, not a tag or a commit. File names must be unique within a list, and so must the last part of a repository's address.

### Checking who published an image

If there is a `signers.txt` next to the list, `lock` also verifies images with [Cosign](https://github.com/sigstore/cosign). Each line holds
the start of an image name, a pattern for the identity that must have signed it, and the service that vouches for that identity:

```text
START_OF_IMAGE_NAME IDENTITY_PATTERN ISSUER
```

[This file](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/signers.txt) has three examples. The first line that
matches an image applies. Only Cosign's keyless signatures are supported. An image without a matching line is pinned to its digest, and
nothing more is known about its origin.

## Open it offline

The offline machine needs Bash, tar, awk and [OpenSSH 8.1](https://www.openssh.org/txt/release-8.1) or newer.

Once, over a channel you trust, copy `open-bundle` from this repository and the `trusted-signers` file from `setup` into one folder on that
machine. The script keeps its history next to them, in `trusted-signers.opened`, so the folder has to stay writable.

Copy the bundle and its `.sig` file into that folder too, and open it:

```bash
bash open-bundle out-1.tar trusted-signers release-1
```

The last argument is a new folder for the contents. The next delivery gets its own, such as `release-2`.

| Path | Contents |
|---|---|
| `files/` | Every `file` and `archive` item, under its own name. In the example, `k3s-images.txt` |
| `images.tar` | Every `image` item, if the list has any. K3s imports it from `/var/lib/rancher/k3s/agent/images` |
| `git/` | One Git bundle per repository. In the example, `Hello-World.bundle` |
| `contents/` | An SPDX software bill of materials (SBOM) for each `image` and `archive` item |
| `holes.txt` | The number of distinct critical and high vulnerability IDs that Grype found in each image, and how many of those have a fix. Missing if the list has no images |
| `lock.txt` | The lock file that the bundle was built from |
| `release.txt` | The name of the list and the build time |

To get the files out of a Git bundle, clone it:

```bash
git clone -b master release-1/git/Hello-World.bundle
```

An `archive` image is not part of `images.tar`, because K3s imports everything in there, and an archive may be meant for Podman. Load the
one from [What a list can hold](#what-a-list-can-hold) with `podman load --input FOLDER/files/my-image.tar`.

### Replacing the signing key

On each offline machine, add a line for the new key to `trusted-signers` and an end date to the old one:

```text
airgap-bundle namespaces="airgap-bundle",valid-before="20270201" ssh-ed25519 OLD_PUBLIC_KEY
airgap-bundle namespaces="airgap-bundle" ssh-ed25519 NEW_PUBLIC_KEY
```

Edit the file where it is, because `open-bundle` looks for its history under the same name. The end date is compared with the machine's own
clock, and needs [OpenSSH 8.7](https://www.openssh.org/txt/release-8.7) or newer there.

## What is verified

| Step | Check |
|---|---|
| [`lock`](bundle#L54-L93) | Records the SHA-256 digest of each file, the digest that the registry reports for each image, and the newest commit of each Git branch. Verifies Cosign signatures where `signers.txt` asks for it |
| [`build`](bundle#L128-L175) | Stops if a downloaded file differs from the lock file. A file in the cache was checked when it was downloaded, and isn't checked again. Images are fetched by their locked digest. A Git bundle ends at the locked commit, even if the branch has moved on. If the branch was rewritten and the commit is gone, the build stops |
| [`open-bundle`](open-bundle) | Verifies the signature over the whole tar file before it reads anything inside. Then compares the build time with the newest release opened from this list, and stops if the bundle is older |

The first lock of a list has nothing to be compared with. `lock` hashes whatever a file's address returns, asks the registry for an image's
digest, and takes the newest commit of a branch. Compare these values with the checksums, digests or tags that each project publishes,
before you approve the lock file. Only images with a rule in `signers.txt` have been checked against their publisher by then. The signature
on a bundle proves what you packed, and not who published it.

### How release times are compared

`build` writes the time of its machine into the bundle, in whole seconds. `open-bundle` records the newest time that it
has opened from each list, and accepts another bundle from that list only if its time is at least as high.

- Only the file name identifies a list. `old/k3s` and `new/k3s` are the same list, `k3s-old` and `k3s-new` aren't. Use letters, digits,
  dots, hyphens and underscores. Other characters are stored as underscores, so `team+east` and `team_east` would count as one list.
- A rebuild of old software has a new time, so it is accepted.
- Once a bundle from a build machine whose clock was ahead has been opened, only bundles built after that wrong time are accepted.
- `bash open-bundle --older out-1.tar trusted-signers old-release` unpacks an older bundle on purpose. It doesn't change the recorded time
  or any installed software.
- Deleting `trusted-signers.opened` removes the protection.

I sign with OpenSSH because RHEL servers already have it, so there is no extra verification tool to carry across.

## Used in

The eight machines of [highly-available-kubernetes](https://github.com/NeshHari/highly-available-kubernetes) were [installed from one bundle
and provisioned again from a second](https://github.com/NeshHari/highly-available-kubernetes/blob/main/tests/results/airgap.jsonl#L9-L24).
The log doesn't record the commits that the two were built from.

[The current list](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/list) has 20 registry images, K3s and its
SELinux policy, SeaweedFS and nine Kubernetes manifests. The lab adds a Samba image that it builds itself and the Git repository that the
cluster is deployed from. RHEL's packages come from the DVD. Three of the 20 images have a [signer
rule](https://github.com/NeshHari/highly-available-kubernetes/blob/main/offline/signers.txt), which is applied when the list is locked.

## Limits

- Vulnerabilities are counted but don't stop a build. The counts depend on the Grype database on the build machine at that time, and
  `holes.txt` doesn't record its date. An ID that affects several packages counts once, with the fix status of one of them.
- On first use there is no local release history. Compare the `lock.txt` of that bundle with the release that you approved.
- The signing key that `setup` creates has no passphrase, so anyone who can read it can sign bundles. I haven't tested hardware keys.
- A compromised key has to be removed from `trusted-signers` by hand on every offline machine.
- The automated tests don't cover Cosign or `archive` items. CI generates SBOMs and vulnerability counts, but nothing checks what is in
  them. The VM test installs a single K3s server, without K3s's SELinux policy.
- You supply the script that installs or upgrades the software.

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
