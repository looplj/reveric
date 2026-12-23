// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/*
 * Copyright (C) 2007-2008 OpenIntents.org
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 * This file was modified by the Flutter authors from the following original file:
 * https://raw.githubusercontent.com/iPaulPro/aFileChooser/master/aFileChooser/src/com/ipaulpro/afilechooser/utils/FileUtils.java
 */

package dev.flutter.packages.file_selector_android;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Environment;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.util.Log;
import android.webkit.MimeTypeMap;
import androidx.annotation.NonNull;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.util.UUID;

public class FileUtils {

  /** URI authority that represents access to external storage providers. */
  public static final String EXTERNAL_DOCUMENT_AUTHORITY = "com.android.externalstorage.documents";

  /**
   * Retrieves path of directory represented by the specified {@code Uri}.
   *
   * <p>Intended to handle any cases needed to return paths from URIs retrieved from open
   * documents/directories by starting one of {@code Intent.ACTION_OPEN_FILE}, {@code
   * Intent.ACTION_OPEN_FILES}, or {@code Intent.ACTION_OPEN_DOCUMENT_TREE}.
   *
   * <p>Will return the path for on-device directories, but does not handle external storage
   * volumes.
   */
  @NonNull
  public static String getPathFromUri(@NonNull Context context, @NonNull Uri uri) {
    String uriAuthority = uri.getAuthority();

    if (EXTERNAL_DOCUMENT_AUTHORITY.equals(uriAuthority)) {
      String uriDocumentId = DocumentsContract.getDocumentId(uri);
      String[] uriDocumentIdSplit = uriDocumentId.split(":");

      if (uriDocumentIdSplit.length < 2) {
        // We expect the URI document ID to contain its storage volume and name to
        // determine its path.
        throw new UnsupportedOperationException(
            "Retrieving the path of a document with an unknown storage volume or name is"
                + " unsupported by this plugin.");
      }

      String documentStorageVolume = uriDocumentIdSplit[0];

      // Non-primary storage volumes come from SD cards, USB drives, etc. and are
      // not handled here.
      //
      // Constant for primary storage volumes found at
      // https://cs.android.com/android/platform/superproject/main/+/main:frameworks/base/core/java/android/provider/DocumentsContract.java;l=255?q=Documentscont&ss=android%2Fplatform%2Fsuperproject%2Fmain.
      if (!documentStorageVolume.equals("primary")) {
        throw new UnsupportedOperationException(
            "Retrieving the path of a document from storage volume "
                + documentStorageVolume
                + " is unsupported by this plugin.");
      }
      String innermostDirectoryName = uriDocumentIdSplit[1];
      String externalStorageDirectory = Environment.getExternalStorageDirectory().getPath();

      return externalStorageDirectory + "/" + innermostDirectoryName;
    } else {
      throw new UnsupportedOperationException(
          "Retrieving the path from URIs with authority "
              + uriAuthority.toString()
              + " is unsupported by this plugin.");
    }
  }

  /** The cache entry belongs to the caller only after both streams close successfully. */
  static FileResponse copyToCache(@NonNull Context context, @NonNull Uri uri) throws IOException {
    ContentResolver resolver = context.getContentResolver();
    String mimeType = resolver.getType(uri);
    String name = null;
    long expected = -1;
    String[] columns = {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
    try (Cursor cursor = resolver.query(uri, columns, null, null, null)) {
      if (cursor != null && cursor.moveToFirst()) {
        int nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
        int sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE);
        if (nameIndex >= 0) {
          name = cursor.getString(nameIndex);
        }
        if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
          expected = cursor.getLong(sizeIndex);
        }
      }
    }

    // Keep the original extension when present. A MIME type may match several extensions.
    if (name == null || !name.contains(".")) {
      String extension =
          mimeType == null ? null : MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType);
      if (extension != null && !extension.isEmpty()) {
        name = (name == null ? "file_selector" : name) + "." + extension;
      }
    }
    if (name == null
        || name.trim().isEmpty()
        || name.trim().startsWith(".")
        || name.contains("/")
        || name.contains("\\")
        || name.indexOf('\0') >= 0) {
      throw new IllegalArgumentException("Invalid document name");
    }

    // Repeated picks of the same URI must never overwrite an outstanding selection.
    File directory = new File(context.getCacheDir(), UUID.randomUUID().toString());
    File file = new File(directory, name);
    if (!directory.mkdir()) {
      throw new IOException("Cannot create picker cache directory");
    }
    boolean complete = false;
    try {
      long size = 0;
      try (InputStream input = resolver.openInputStream(uri)) {
        if (input == null) {
          throw new IOException("Provider returned no stream");
        }
        try (FileOutputStream output = new FileOutputStream(file)) {
          byte[] buffer = new byte[64 * 1024];
          int count;
          while ((count = input.read(buffer)) != -1) {
            if (Thread.currentThread().isInterrupted()) {
              throw new InterruptedIOException("Picker detached");
            }
            output.write(buffer, 0, count);
            size += count;
          }
        }
      }
      if (expected >= 0 && expected != size) {
        throw new IOException("Provider returned an incomplete document");
      }
      complete = true;
      return new FileResponse(file.getPath(), mimeType, name, size);
    } finally {
      if (!complete) {
        deleteCopy(file);
      }
    }
  }

  /** Only for private cache entries created by copyToCache in an undelivered operation. */
  static void deleteCopy(File file) {
    if (!file.delete() && file.exists()) {
      Log.w("FileSelector", "stage=cleanup result=file_failed");
    }
    File directory = file.getParentFile();
    if (directory != null && !directory.delete() && directory.exists()) {
      Log.w("FileSelector", "stage=cleanup result=directory_failed");
    }
  }
}
