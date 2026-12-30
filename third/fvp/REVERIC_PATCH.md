# FVP desktop texture timestamps

See the [source and existing playback patches](../fvp_UPSTREAM.md).

On Windows and Linux, MDK can complete a seek before Flutter samples the new
frame. Caching the previous texture under the new time corrupts subsequent
previews and exports. The DXGI and GL callbacks record the timestamp returned
by `renderVideo()` in an atomic per texture. The internal `RenderedTime`
method lets Compose check the rendered sample after capturing the texture.

This costs one channel call per captured frame. Ordinary playback only performs
the atomic store. Run the [decoder integration test](../../integration_test/compose_decoder_test.dart)
on both platforms with hardware decoding enabled. Check forward stepping, a
backward seek and a jump to the end. Remove the patch when upstream exposes
the rendered timestamp or provides an equivalent synchronized capture API.
