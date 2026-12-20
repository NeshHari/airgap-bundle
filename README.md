# airgap-bundle

Packs files, container images and Git repositories into one signed file, for installing software on a network that has no
internet.

A project by [Nesh Hari](https://github.com/NeshHari). It was built for [highly-available-kubernetes](https://github.com/NeshHari/highly-available-kubernetes), but works with any list.

```text
   connected side                                       offline side

   list --lock--> list.lock --build--> bundle.tar  ~~~> open-bundle ---> files, images, Git
                  (reviewed in Git)    bundle.tar.sig    checks the signature first
```

## Use it

On a Mac with an Apple chip, with [jq](https://jqlang.org) installed:

```bash
./bundle setup                       # install the pinned tools and make a signing key
./bundle lock example.list           # write down the exact content of every item
./bundle build example.list out.tar  # download, inspect, pack and sign exactly that
```

On the offline side, which needs only Bash, OpenSSH and tar:

```bash
./open-bundle out.tar trusted-signers folder
```

A list has one item per line:

```text
file    https://example.com/tool.tar.gz
image   quay.io/keycloak/keycloak:26.8.3
archive file:///tmp/my-image.tar
git     https://github.com/me/my-repo main
```

`archive` is an image saved to a file, for one that is in no registry.

## What it protects against

| Risk | What happens |
|---|---|
| A download changes after it was reviewed | The build stops, because the content no longer matches the lock file |
| An image doesn't come from its real maker | `lock` refuses it, if `signers.txt` next to the list says who must have signed it |
| A bundle is changed on its way, or made by a stranger | `open-bundle` refuses it before reading anything inside |
| Nobody knows what is in a bundle | It carries a list of every program in every image (SPDX), and a count of known security holes |

`./bundle check` tests the first and third with bundles that were tampered with. It needs [ShellCheck](https://www.shellcheck.net).

## What it doesn't do

- Most makers don't sign their images in a way that can be checked. Those are only pinned to one exact version.
- It reports known security holes, but doesn't refuse a bundle because of them.
- An old bundle stays valid, so someone could pass off an old one as new. The offline side has to check which it is.
- The signing key is a file on the connected computer. OpenSSH can keep it on a hardware key instead; set `BUNDLE_KEY`.

## Choices

- **OpenSSH signatures.** Every Linux server can already check them, so the offline side needs no new tool that it would
  have to trust first.
- **One signature over the whole file.** Nothing is unpacked before it has been checked.
- **A lock file in Git.** New versions arrive as a change that someone can review.

## Credits

None of these are part of this repository. `./bundle setup` downloads the first four from their makers.

| Tool | What it does here | Licence |
|---|---|---|
| [regctl](https://github.com/regclient/regclient) | Copies images from their registries | Apache 2.0 |
| [Cosign](https://github.com/sigstore/cosign) | Checks who signed an image | Apache 2.0 |
| [Syft](https://github.com/anchore/syft) | Lists the programs in an image | Apache 2.0 |
| [Grype](https://github.com/anchore/grype) | Looks for known security holes | Apache 2.0 |
| [jq](https://github.com/jqlang/jq) | Reads and changes JSON | MIT |
| [ShellCheck](https://github.com/koalaman/shellcheck) | Checks the scripts | GPL 3.0 |

## Licence

Copyright © 2026 Nesh Hari, under the [MIT licence](LICENSE). What you pack into a bundle keeps its own licence.
