// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package dev.flutter.packages.file_selector_android

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Looper
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry.ActivityResultListener
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentCaptor
import org.mockito.Mockito.*
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FileSelectorAndroidPluginTest {
  private val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
  private val binding = mock(ActivityPluginBinding::class.java)
  private val api = FileSelectorApiImpl(binding)
  private val types = FileTypes(listOf("video/mp4"), listOf("mp4"))
  private val uri = Uri.parse("content://dummy/镜头.mp4")
  private val resolver = shadowOf(activity.contentResolver)

  @Before
  fun setUp() {
    doReturn(activity).`when`(binding).activity
    Robolectric.buildContentProvider(FileUtilsTest.MockContentProvider::class.java).create("dummy")
  }

  private fun listener(): ActivityResultListener {
    val captor = ArgumentCaptor.forClass(ActivityResultListener::class.java)
    verify(binding).addActivityResultListener(captor.capture())
    return captor.value
  }

  private fun awaitReply(ready: () -> Boolean) {
    val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
    while (!ready() && System.nanoTime() < deadline) {
      shadowOf(Looper.getMainLooper()).idle()
      Thread.sleep(5)
    }
    assertTrue("picker callback missing", ready())
  }

  @Test
  fun readsOnWorkerWithBoundedBufferAndRepliesOnceOnMain() {
    val length = 3 * 1024 * 1024 + 7
    val input = object : InputStream() {
      var left = length
      var maxRead = 0
      var onMain = false
      override fun read(): Int = throw IOException("single-byte read")
      override fun read(b: ByteArray, off: Int, len: Int): Int {
        onMain = onMain || Looper.myLooper() == Looper.getMainLooper()
        maxRead = maxOf(maxRead, len)
        if (left == 0) return -1
        val n = minOf(len, left)
        left -= n
        return n
      }
    }
    resolver.registerInputStream(uri, input)
    val replies = mutableListOf<Result<FileResponse?>>()
    api.openFile(null, types) {
      assertSame(Looper.getMainLooper(), Looper.myLooper())
      replies.add(it)
    }
    val callback = listener()
    val data = Intent().setData(uri)
    assertTrue(callback.onActivityResult(221, Activity.RESULT_OK, data))
    assertFalse(callback.onActivityResult(221, Activity.RESULT_OK, data))
    awaitReply { replies.isNotEmpty() }
    val file = replies.single().getOrThrow()!!
    assertEquals(length.toLong(), File(file.path).length())
    assertEquals(length.toLong(), file.size)
    assertFalse(input.onMain)
    assertTrue(input.maxRead in 1..65536)
    assertFalse(file.toList().any { it is ByteArray })
  }

  @Test
  fun multiPickRollsBackBothPartialAndCompletedFiles() {
    val before = activity.cacheDir.list()!!.toSet()
    val second = Uri.parse("content://dummy/second.mp4")
    resolver.registerInputStream(uri, ByteArrayInputStream(byteArrayOf(42)))
    resolver.registerInputStream(second, object : InputStream() {
      var first = true
      override fun read(): Int = throw IOException("interrupted")
      override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (!first) throw IOException("interrupted")
        first = false
        return 1
      }
    })
    val data = Intent().setData(uri)
    data.clipData = ClipData.newRawUri("first", uri).apply { addItem(ClipData.Item(second)) }
    val replies = mutableListOf<Result<List<FileResponse>>>()
    api.openFiles(null, types) { replies.add(it) }
    listener().onActivityResult(222, Activity.RESULT_OK, data)
    awaitReply { replies.isNotEmpty() }
    assertEquals("copy_failed", (replies.single().exceptionOrNull() as FlutterError).code)
    assertEquals(before, activity.cacheDir.list()!!.toSet())
  }

  @Test
  fun deniedReadIsNotCancellation() {
    resolver.registerInputStream(uri, object : InputStream() {
      override fun read(): Int = throw SecurityException("denied")
    })
    var result: Result<FileResponse?>? = null
    api.openFile(null, types) { result = it }
    listener().onActivityResult(221, Activity.RESULT_OK, Intent().setData(uri))
    awaitReply { result != null }
    assertEquals("permission_denied", (result!!.exceptionOrNull() as FlutterError).code)
  }

  @Test
  fun cancelBusyAndDetachAreDistinct() {
    val results = mutableListOf<Result<FileResponse?>>()
    api.openFile(null, types) { results.add(it) }
    api.openFile(null, types) { results.add(it) }
    assertEquals("picker_busy", (results.single().exceptionOrNull() as FlutterError).code)
    listener().onActivityResult(221, Activity.RESULT_CANCELED, null)
    assertNull(results[1].getOrThrow())
    api.openFile(null, types) { results.add(it) }
    api.dispose()
    assertEquals("activity_closed", (results[2].exceptionOrNull() as FlutterError).code)
  }
}
