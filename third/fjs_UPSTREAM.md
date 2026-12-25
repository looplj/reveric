# FJS upstream

- Repository: https://github.com/fluttercandies/fjs
- Version / tag: 3.3.2 / v3.3.2
- Commit: `a13c2aee6e3b7019a3f6ce461f96193e4a1a2af4`
- Release archive: https://pub.dev/api/archives/fjs-3.3.2.tar.gz
- Archive SHA-256: `baebbebbc1695627b55f437bc6a48e5eb31c75b293f0c1d14874e17c37b0fd5f`
- Imported on: 2026-12-25

The import preserves every release-archive file byte-for-byte except
`darwin/fjs/Binaries/fjs.xcframework.zip`. That upstream precompiled archive
must never be used: build it from the patched source before building Apple apps.
The import includes upstream Dart/Rust generated sources, native build scripts,
Cargo.lock, CargoKit source and lockfile, tests and the MIT license. There is no
submodule or downloaded native artifact in the source history.

Local changes are documented in `fjs/REVERIC_PATCH.md`; Git commits are the
patch source of truth. Upgrades must preserve the Dart/Rust bridge version match,
reapply the loader restriction and the optional builtin removal, and rerun real native boundary/bridge/cancellation
tests plus platform build and app loading checks. Do not follow upstream main.
