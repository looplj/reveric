# Android playback diagnostics

The [upstream plugin](../video_player_android_UPSTREAM.md) sends a generic
`VideoError` with empty details when Media3 fails to load a source. That loses
the distinction between a file read failure and a container parsing error.

[ExoPlayerEventListener](android/src/main/kotlin/io/flutter/plugins/videoplayer/ExoPlayerEventListener.kt)
adds the Media3 error number, symbolic name and up to six cause class names to
the existing event details. Cause messages may contain file paths or signed
URLs and are excluded. Playback and live-window recovery remain unchanged.
The [consumer rules](android/consumer-rules.pro) preserve Media3 exception
class names in minified builds, with a small cost in APK size.

Run the following from `android/` after resolving the Flutter dependencies.

```sh
./gradlew :video_player_android:assembleDebug :video_player_android:assembleRelease \
  :video_player_android:testDebugUnitTest --tests '*ExoPlayerEventListenerTest' \
  --tests '*VideoPlayerEventCallbacksTest'
```

On Android, open an invalid MP4 in the mobile preview and check the
`MobileProductionPreview` log for the code, cause types and file size.
Confirm that a valid file still plays. Remove the override when upstream
exposes equivalent diagnostics and the Flutter caller consumes them.
