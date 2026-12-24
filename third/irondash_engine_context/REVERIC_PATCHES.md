# Local changes

Source: published `irondash_engine_context 0.6.0-dev.0` from https://pub.dev/packages/irondash_engine_context/versions/0.6.0-dev.0.

- Upgrade the build dependency to `code_assets ^2.0.0` and `native_toolchain_rust ^1.0.7`. The Android hook uses `buildCodeAssets`, `config.code.targetOS` and `OS.android`; verify these APIs with the locked SDK during builds.
- On Windows bind the thread ID and dispatch window once at Flutter plugin registration. DLL attachment can run on a loader thread and leave drag and drop unable to create a context. Registration must precede native calls. Verify after a cold launch by dropping a file in chat and on a board. Remove this patch when upstream binds both to the platform thread.
