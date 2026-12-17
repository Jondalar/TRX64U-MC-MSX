# Provenance of MSX

Where the files of [Jondalar/TRX64U-MC-MSX](https://github.com/Jondalar/TRX64U-MC-MSX) come from.

| Path | Source |
|---|---|
| `cores/msx/` | this repository, started from `cores/example/` of [trx64-mc/core-example](https://github.com/trx64-mc/core-example) by `tools/new_core.py` |
| everything `ci/upstream.toml` gives to upstream | [trx64-mc/core-example](https://github.com/trx64-mc/core-example); each folder's `FROM` names its own source, commit and edits |
| the SDK | not in git: `sdk.pin` names the release of TRX64U MultiCore and its SHA-256 |
| the build, simulation and emulator images | not in git: `ci/images.env` names them by digest |

<!-- List here every file of cores/msx/ that came from elsewhere: source, commit or version, licence, edits. -->

No ROM, disk image or firmware image is in this repository or in a `.cor` it publishes.
