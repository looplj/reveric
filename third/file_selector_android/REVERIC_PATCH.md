# Reveric patch for Android file selection

See [the upstream baseline](../file_selector_android_UPSTREAM.md) for the exact
release and license. Reveric overrides only the Android implementation of
`file_selector`. The public Dart selection API stays the same.

## Why large videos could crash the app

Android's system picker can return a `content://` URI that Dart cannot open as
a local file. Upstream added a [cache copy](https://github.com/flutter/packages/pull/6438)
to provide a usable path. Version 0.5.2+10 also reads the entire document into
a byte array and sends it to Dart. That allocation can exhaust the Android
heap before the app gets a chance to stream the file or check its size.
See [Flutter issue 141002](https://github.com/flutter/flutter/issues/141002).

Reveric keeps the cache copy because media probing and import need a local
path. This costs disk space proportional to the selection. The copy buffer
stays at 64 KiB regardless of file size.

## How the patch works

- [FileSelectorApiImpl](android/src/main/java/dev/flutter/packages/file_selector_android/FileSelectorApiImpl.java)
  processes single and multiple selections on a worker thread, one document
  at a time. It rejects overlapping requests and replies once on the main thread.
- [FileUtils](android/src/main/java/dev/flutter/packages/file_selector_android/FileUtils.java)
  validates the name and streams each URI once into a fresh UUID v4 directory
  under the app cache. It counts bytes as it copies and checks the final count
  against the provider's size when known.
- [Pigeon](pigeons/file_selector_api.dart) passes the path, MIME type, display
  name and byte count. [Dart](lib/src/file_selector_android.dart) returns an
  `XFile` backed by the cache file. Calling `readAsBytes()` still loads the
  whole file. Use `openRead()` or the local path for large media.
- The plugin removes partial and undelivered copies, including earlier files
  in a failed batch. After delivery, the caller owns the copies. Check the
  [home attachment](../../lib/shared/services/home_attachment_picker.dart) and
  [mobile media](../../lib/mobile/services/production_media_import.dart)
  cleanup rules whenever the cache layout changes.

## Verification and upgrades

From this package directory, run `fvm flutter pub get` for development tools.
After changing the Pigeon schema, regenerate both bindings together with
`fvm flutter pub run pigeon --input pigeons/file_selector_api.dart`, then run
`fvm dart format lib/src/file_selector_api.g.dart`.

Run `fvm flutter test --no-pub` here and
`./gradlew :file_selector_android:testDebugUnitTest` from the app's
[Android directory](../../android/). On Android, pick a video larger than the
Java heap limit from Home, then select it with a second file on the canvas.
Check the imported bytes, cancellation, failed batch cleanup and process survival.

Remove the override only after upstream passes these checks and the app can
still obtain a readable local path for the lifetime of each import. If upstream
returns a URI stream, adapt the path-dependent callers before switching.
