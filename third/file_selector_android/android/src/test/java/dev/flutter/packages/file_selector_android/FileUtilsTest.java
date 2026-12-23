// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package dev.flutter.packages.file_selector_android;

import static java.nio.charset.StandardCharsets.UTF_8;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mockStatic;
import static org.robolectric.Shadows.shadowOf;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Environment;
import android.provider.DocumentsContract;
import android.provider.MediaStore;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.test.core.app.ApplicationProvider;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.IOException;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.MockedStatic;
import org.mockito.stubbing.Answer;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowContentResolver;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 34)
public class FileUtilsTest {

  private Context context;
  ShadowContentResolver shadowContentResolver;

  @Before
  public void before() {
    context = ApplicationProvider.getApplicationContext();
    shadowContentResolver = shadowOf(context.getContentResolver());
  }

  @Test
  public void getPathFromUri_returnsExpectedPathForExternalDocumentUri() {
    // Uri that represents Documents/test directory on device:
    Uri uri =
        Uri.parse(
            "content://com.android.externalstorage.documents/tree/primary%3ADocuments%2Ftest");
    try (MockedStatic<DocumentsContract> mockedDocumentsContract =
        mockStatic(DocumentsContract.class)) {
      mockedDocumentsContract
          .when(() -> DocumentsContract.getDocumentId(uri))
          .thenAnswer((Answer<String>) invocation -> "primary:Documents/test");
      String path = FileUtils.getPathFromUri(context, uri);
      String externalStorageDirectoryPath = Environment.getExternalStorageDirectory().getPath();
      String expectedPath = externalStorageDirectoryPath + "/Documents/test";
      assertEquals(path, expectedPath);
    }
  }

  @Test
  public void getPathFromUri_throwExceptionForExternalDocumentUriWithNonPrimaryStorageVolume() {
    // Uri that represents Documents/test directory from some external storage volume ("external"
    // for this test):
    Uri uri =
        Uri.parse(
            "content://com.android.externalstorage.documents/tree/external%3ADocuments%2Ftest");
    try (MockedStatic<DocumentsContract> mockedDocumentsContract =
        mockStatic(DocumentsContract.class)) {
      mockedDocumentsContract
          .when(() -> DocumentsContract.getDocumentId(uri))
          .thenAnswer((Answer<String>) invocation -> "external:Documents/test");
      assertThrows(
          UnsupportedOperationException.class, () -> FileUtils.getPathFromUri(context, uri));
    }
  }

  @Test
  public void getPathFromUri_throwExceptionForUriWithUnhandledAuthority() {
    Uri uri = Uri.parse("content://com.unsupported.authority/tree/primary%3ADocuments%2Ftest");
    assertThrows(UnsupportedOperationException.class, () -> FileUtils.getPathFromUri(context, uri));
  }

  @Test
  public void copyToCache_returnsPathWithContent() throws IOException {
    Uri uri = MockContentProvider.PNG_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));

    String path = FileUtils.copyToCache(context, uri).getPath();
    assertEquals(
        "fileStream", new String(java.nio.file.Files.readAllBytes(new File(path).toPath()), UTF_8));
  }

  @Test
  public void incompleteLargeDocumentDoesNotAllocateFromReportedSizeOrLeaveACopy() {
    Uri uri = Uri.parse("content://dummy/truncated.mp4");
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(uri, new ByteArrayInputStream(new byte[] {1}));
    String[] before = context.getCacheDir().list();
    assertThrows(IOException.class, () -> FileUtils.copyToCache(context, uri));
    org.junit.Assert.assertArrayEquals(before, context.getCacheDir().list());
  }

  @Test
  public void getFileExtension_returnsExpectedFileExtension() throws IOException {
    Uri uri = MockContentProvider.TXT_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));

    String path = FileUtils.copyToCache(context, uri).getPath();
    assertTrue(path.endsWith(".txt"));
  }

  @Test
  public void getFileName_returnsExpectedName() throws IOException {
    Uri uri = MockContentProvider.PNG_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));
    String path = FileUtils.copyToCache(context, uri).getPath();
    assertTrue(path.endsWith("a.b.png"));
  }

  @Test
  public void copyToCache_returnsExpectedPathForUriWithNoExtensionInBaseName() throws IOException {
    Uri uri = MockContentProvider.NO_EXTENSION_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));
    String path = FileUtils.copyToCache(context, uri).getPath();
    assertTrue(path.endsWith("abc.png"));
  }

  @Test
  public void keepsProviderExtensionWhenMimeDiffers() throws IOException {
    Uri uri = MockContentProvider.WEBP_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));
    String path = FileUtils.copyToCache(context, uri).getPath();
    assertTrue(path.endsWith("c.d.png"));
  }

  @Test
  public void copyToCache_returnsExpectedPathForUriWithUnknownType() throws IOException {
    Uri uri = MockContentProvider.UNKNOWN_URI;
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    shadowContentResolver.registerInputStream(
        uri, new ByteArrayInputStream("fileStream".getBytes(UTF_8)));
    String path = FileUtils.copyToCache(context, uri).getPath();
    assertTrue(path.endsWith("e.f.g"));
  }

  @Test
  public void rejectsUnsafeNames() {
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    for (String name : new String[] {"..", ".hidden", "a/b", "a\\b", " "}) {
      Uri uri = Uri.parse("content://dummy").buildUpon().appendPath(name).build();
      shadowContentResolver.registerInputStream(uri, new ByteArrayInputStream(new byte[0]));
      assertThrows(IllegalArgumentException.class, () -> FileUtils.copyToCache(context, uri));
    }
  }

  @Test
  public void copiesUnknownSizeDocumentsToIndependentFiles() throws IOException {
    Robolectric.buildContentProvider(MockContentProvider.class).create("dummy");
    for (String name : new String[] {"章节.txt", "大纲.md", "清单.csv", "镜头.mp4"}) {
      Uri uri = Uri.parse("content://dummy/nested/").buildUpon().appendPath(name).build();
      shadowContentResolver.registerInputStream(uri, new ByteArrayInputStream(new byte[0]));
      FileResponse empty = FileUtils.copyToCache(context, uri);
      shadowContentResolver.registerInputStream(uri, new ByteArrayInputStream(new byte[] {42}));
      FileResponse next = FileUtils.copyToCache(context, uri);
      assertEquals(name, next.getName());
      assertEquals(0, new File(empty.getPath()).length());
      assertEquals(1, next.getSize());
      assertFalse(empty.getPath().equals(next.getPath()));
    }
  }

  public static class MockContentProvider extends ContentProvider {
    public static final Uri TXT_URI = Uri.parse("content://dummy/dummydocument");
    public static final Uri PNG_URI = Uri.parse("content://dummy/a.b.png");
    public static final Uri WEBP_URI = Uri.parse("content://dummy/c.d.png");
    public static final Uri UNKNOWN_URI = Uri.parse("content://dummy/e.f.g");
    public static final Uri NO_EXTENSION_URI = Uri.parse("content://dummy/abc");

    @Override
    public boolean onCreate() {
      return true;
    }

    @Nullable
    @Override
    public Cursor query(
        @NonNull Uri uri,
        @Nullable String[] projection,
        @Nullable String selection,
        @Nullable String[] selectionArgs,
        @Nullable String sortOrder) {
      if ("truncated.mp4".equals(uri.getLastPathSegment())) {
        MatrixCursor large =
            new MatrixCursor(
                new String[] {MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE});
        large.addRow(new Object[] {"truncated.mp4", 1L << 32});
        return large;
      }
      MatrixCursor cursor = new MatrixCursor(new String[] {MediaStore.MediaColumns.DISPLAY_NAME});
      cursor.addRow(new Object[] {uri.getLastPathSegment()});
      return cursor;
    }

    @Nullable
    @Override
    public String getType(@NonNull Uri uri) {
      if (uri.equals(TXT_URI)) return "text/plain";
      if (uri.equals(PNG_URI)) return "image/png";
      if (uri.equals(WEBP_URI)) return "image/webp";
      if (uri.equals(NO_EXTENSION_URI)) return "image/png";
      return null;
    }

    @Nullable
    @Override
    public Uri insert(@NonNull Uri uri, @Nullable ContentValues values) {
      return null;
    }

    @Override
    public int delete(
        @NonNull Uri uri, @Nullable String selection, @Nullable String[] selectionArgs) {
      return 0;
    }

    @Override
    public int update(
        @NonNull Uri uri,
        @Nullable ContentValues values,
        @Nullable String selection,
        @Nullable String[] selectionArgs) {
      return 0;
    }
  }
}
