# airgap-bundle

Packs files, container images and Git repositories into one signed tar file, for installing software on a network with no
internet access.

By [Nesh Hari](https://github.com/NeshHari). I wrote it for the offline install in
[highly-available-kubernetes](https://github.com/NeshHari/highly-available-kubernetes), but it works with any list of files,
images and repositories.

```text
   connected side                                       offline side

   list --lock--> list.lock --build--> bundle.tar  ~~~> open-bundle ---> files, images, Git
                  (reviewed in Git)    bundle.tar.sig    checks the signature first
```

## Use it

Build the bundle on an Apple Silicon Mac with [jq](https://jqlang.org) installed:

```bash
./bundle setup                       # install the pinned tools and make a signing key
./bundle lock example.list           # write down the exact content of every item
./bundle build example.list out.tar  # download, inspect, pack and sign exactly that
```

Copy `open-bundle` and the `trusted-signers` file that `setup` made to the offline side once, separately from any bundle. Then
open each bundle there. This needs only Bash, OpenSSH and tar:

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

`archive` is for an image saved to a file, when it isn't in any registry.

## What it checks

- `lock` refuses an image without the expected signature, if `signers.txt` next to the list says who should have signed it.
- `build` stops if a download has changed since it was locked.
- `open-bundle` refuses a bundle that was altered in transit or signed by someone you don't trust. It checks the signature over
  the whole file before unpacking anything.

Each bundle also contains an SPDX list of the programs in every image and a count of their known vulnerabilities.

`./bundle check` tests the `build` and `open-bundle` checks by tampering with files. It needs
[ShellCheck](https://www.shellcheck.net).

## Limits

- Most publishers don't sign their images in a way that `lock` can check. Those are only pinned to an exact digest.
- Known vulnerabilities are reported, but they don't stop a build.
- An old bundle keeps a valid signature, so someone could pass it off as new. Check the version on the offline side.
- The signing key is a file on the connected computer. To use a hardware key through OpenSSH, set `BUNDLE_KEY`.

## Design choices

I sign bundles with OpenSSH because every Linux server can already check those signatures. Any other tool would have to be
carried in and trusted first. The lock file is kept in Git, so each new version can be reviewed as a diff.

## Credits

`./bundle setup` downloads the first four from their official releases. None of these tools are in this repository.

| Tool | What it does here | Licence |
|---|---|---|
| [regctl](https://github.com/regclient/regclient) | Copies images from their registries | Apache 2.0 |
| [Cosign](https://github.com/sigstore/cosign) | Checks who signed an image | Apache 2.0 |
| [Syft](https://github.com/anchore/syft) | Lists the programs in an image | Apache 2.0 |
| [Grype](https://github.com/anchore/grype) | Looks for known vulnerabilities | Apache 2.0 |
| [jq](https://github.com/jqlang/jq) | Reads and changes JSON | MIT |
| [ShellCheck](https://github.com/koalaman/shellcheck) | Checks the scripts | GPL 3.0 |

## Licence

Copyright © 2026 Nesh Hari, under the [MIT licence](LICENSE). What you pack into a bundle keeps its own licence.
