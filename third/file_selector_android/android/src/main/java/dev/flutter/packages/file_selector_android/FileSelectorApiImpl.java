// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package dev.flutter.packages.file_selector_android;

import android.app.Activity;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.DocumentsContract;
import android.util.Log;
import android.webkit.MimeTypeMap;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.io.File;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.function.Consumer;
import kotlin.Result;
import kotlin.Unit;
import kotlin.jvm.functions.Function1;

public class FileSelectorApiImpl implements FileSelectorApi {
  private static final String TAG = "FileSelectorApiImpl";
  // Request code for selecting a file.
  private static final int OPEN_FILE = 221;
  // Request code for selecting files.
  private static final int OPEN_FILES = 222;
  // Request code for selecting a directory.
  private static final int OPEN_DIR = 223;

  private final Handler main = new Handler(Looper.getMainLooper());
  @Nullable private ActivityPluginBinding activityPluginBinding;
  @Nullable private PluginRegistry.ActivityResultListener listener;
  @Nullable private Consumer<Throwable> pendingError;
  @Nullable private Thread worker;

  private interface OnResultListener {
    void onResult(int resultCode, @Nullable Intent data);
  }

  public FileSelectorApiImpl(@NonNull ActivityPluginBinding binding) {
    activityPluginBinding = binding;
  }

  @Override
  public void openFile(
      @Nullable String initialDirectory,
      @NonNull FileTypes allowedTypes,
      @NonNull Function1<? super Result<FileResponse>, Unit> callback) {
    pick(
        initialDirectory,
        allowedTypes,
        false,
        files -> ResultUtilsKt.completeWithValue(callback, files.isEmpty() ? null : files.get(0)),
        error -> ResultUtilsKt.completeWithError(callback, error));
  }

  @Override
  public void openFiles(
      @Nullable String initialDirectory,
      @NonNull FileTypes allowedTypes,
      @NonNull Function1<? super Result<? extends List<FileResponse>>, Unit> callback) {
    pick(
        initialDirectory,
        allowedTypes,
        true,
        files -> ResultUtilsKt.completeWithValue(callback, files),
        error -> ResultUtilsKt.completeWithError(callback, error));
  }

  private void pick(
      @Nullable String initialDirectory,
      FileTypes types,
      boolean multiple,
      Consumer<List<FileResponse>> success,
      Consumer<Throwable> failure) {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
    if (multiple) {
      intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
    }
    setMimeTypes(intent, types);
    trySetInitialDirectory(intent, initialDirectory);
    startActivityForResult(
        intent,
        multiple ? OPEN_FILES : OPEN_FILE,
        (resultCode, data) -> {
          if (resultCode != Activity.RESULT_OK) {
            success.accept(Collections.emptyList());
            return;
          }
          List<Uri> uris = new ArrayList<>();
          ClipData clips = data == null ? null : data.getClipData();
          if (multiple && clips != null && clips.getItemCount() > 0) {
            for (int i = 0; i < clips.getItemCount(); i++) {
              uris.add(clips.getItemAt(i).getUri());
            }
          } else if (data != null && data.getData() != null) {
            uris.add(data.getData());
          }
          if (uris.isEmpty() || uris.contains(null)) {
            failure.accept(new FlutterError("invalid_result", "Missing document URI", null));
            return;
          }
          Context context = activityPluginBinding.getActivity().getApplicationContext();
          pendingError = failure;
          worker = new Thread(() -> copyFiles(context, uris, success, failure), "FileSelectorCopy");
          worker.start();
        },
        failure);
  }

  // A single worker reads one provider stream at a time. Only cache metadata crosses Pigeon.
  private void copyFiles(
      Context context,
      List<Uri> uris,
      Consumer<List<FileResponse>> success,
      Consumer<Throwable> failure) {
    Thread current = Thread.currentThread();
    long started = SystemClock.elapsedRealtime();
    List<FileResponse> files = new ArrayList<>();
    Log.i(TAG, "stage=copy result=started files=" + uris.size());
    try {
      for (Uri uri : uris) {
        if (current.isInterrupted()) {
          throw new InterruptedIOException();
        }
        FileResponse file = FileUtils.copyToCache(context, uri);
        files.add(file);
        Log.i(TAG, "stage=copy result=cached index=" + files.size() + " bytes=" + file.getSize());
      }
    } catch (Exception error) {
      discard(files);
      String code =
          error instanceof SecurityException
              ? "permission_denied"
              : error instanceof IllegalArgumentException ? "invalid_argument" : "copy_failed";
      String detail =
          "stage=copy result=failed completed="
              + files.size()
              + " files="
              + uris.size()
              + " cause="
              + error.getClass().getSimpleName();
      // Provider exceptions can include grant URIs and private paths.
      Throwable redacted = new IOException(detail);
      redacted.setStackTrace(error.getStackTrace());
      Log.e(TAG, detail, redacted);
      main.post(
          () -> {
            if (finishCopy(current)) {
              failure.accept(new FlutterError(code, detail, Log.getStackTraceString(redacted)));
            }
          });
      return;
    }
    main.post(
        () -> {
          if (finishCopy(current)) {
            Log.i(
                TAG,
                "stage=copy result=complete files="
                    + files.size()
                    + " elapsedMs="
                    + (SystemClock.elapsedRealtime() - started));
            success.accept(files);
          } else {
            // Detached between closing the streams and delivering the result.
            new Thread(() -> discard(files), "FileSelectorCleanup").start();
          }
        });
  }

  private boolean finishCopy(Thread current) {
    if (worker != current) {
      return false;
    }
    worker = null;
    pendingError = null;
    return true;
  }

  private static void discard(List<FileResponse> files) {
    for (FileResponse file : files) {
      FileUtils.deleteCopy(new File(file.getPath()));
    }
  }

  @Override
  public void getDirectoryPath(
      @Nullable String initialDirectory,
      @NonNull Function1<? super Result<String>, Unit> callback) {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
    trySetInitialDirectory(intent, initialDirectory);
    startActivityForResult(
        intent,
        OPEN_DIR,
        (resultCode, data) -> {
          if (resultCode != Activity.RESULT_OK) {
            ResultUtilsKt.<String>completeWithValue(callback, null);
            return;
          }
          Uri uri = data == null ? null : data.getData();
          if (uri == null) {
            ResultUtilsKt.completeWithError(
                callback, new Exception("Failed to retrieve directory."));
            return;
          }
          try {
            Uri docUri =
                DocumentsContract.buildDocumentUriUsingTree(
                    uri, DocumentsContract.getTreeDocumentId(uri));
            String path = FileUtils.getPathFromUri(activityPluginBinding.getActivity(), docUri);
            ResultUtilsKt.completeWithValue(callback, path);
          } catch (RuntimeException error) {
            ResultUtilsKt.completeWithError(callback, error);
          }
        },
        error -> ResultUtilsKt.completeWithError(callback, error));
  }

  public void setActivityPluginBinding(@Nullable ActivityPluginBinding binding) {
    if (listener != null && activityPluginBinding != null) {
      activityPluginBinding.removeActivityResultListener(listener);
    }
    activityPluginBinding = binding;
    if (listener != null && binding != null) {
      binding.addActivityResultListener(listener);
    }
  }

  void dispose() {
    setActivityPluginBinding(null);
    listener = null;
    if (worker != null) {
      worker.interrupt();
      worker = null;
    }
    Consumer<Throwable> failure = pendingError;
    pendingError = null;
    if (failure != null) {
      failure.accept(new FlutterError("activity_closed", "Picker activity closed", null));
    }
  }

  // Setting the mimeType with `setType` is required when opening files. This handles setting the
  // mimeType based on the `mimeTypes` list and converts extensions to mimeTypes.
  // See https://developer.android.com/guide/components/intents-common#OpenFile
  private void setMimeTypes(@NonNull Intent intent, @NonNull FileTypes allowedTypes) {
    final Set<String> allMimetypes = new HashSet<>();
    allMimetypes.addAll(allowedTypes.getMimeTypes());
    allMimetypes.addAll(tryConvertExtensionsToMimetypes(allowedTypes.getExtensions()));

    if (allMimetypes.isEmpty()) {
      intent.setType("*/*");
    } else if (allMimetypes.size() == 1) {
      intent.setType(allMimetypes.iterator().next());
    } else {
      intent.setType("*/*");
      intent.putExtra(Intent.EXTRA_MIME_TYPES, allMimetypes.toArray(new String[0]));
    }
  }

  // Attempts to convert each extension to Android compatible mimeType. Logs a warning if an
  // extension could not be converted.
  @NonNull
  private List<String> tryConvertExtensionsToMimetypes(@NonNull List<String> extensions) {
    if (extensions.isEmpty()) {
      return Collections.emptyList();
    }

    final MimeTypeMap mimeTypeMap = MimeTypeMap.getSingleton();
    final Set<String> mimeTypes = new HashSet<>();
    for (String extension : extensions) {
      final String mimetype = mimeTypeMap.getMimeTypeFromExtension(extension);
      if (mimetype != null) {
        mimeTypes.add(mimetype);
      } else {
        Log.w(TAG, "Extension not supported: " + extension);
      }
    }

    return new ArrayList<>(mimeTypes);
  }

  private void trySetInitialDirectory(@NonNull Intent intent, @Nullable String initialDirectory) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && initialDirectory != null) {
      intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(initialDirectory));
    }
  }

  private void startActivityForResult(
      Intent intent,
      int requestCode,
      OnResultListener resultListener,
      Consumer<Throwable> failure) {
    ActivityPluginBinding binding = activityPluginBinding;
    if (binding == null || pendingError != null) {
      failure.accept(
          binding == null
              ? new FlutterError("no_activity", "No activity available", null)
              : new FlutterError("picker_busy", "A pick is already running", null));
      return;
    }
    pendingError = failure;
    listener =
        new PluginRegistry.ActivityResultListener() {
          @Override
          public boolean onActivityResult(int code, int resultCode, @Nullable Intent data) {
            if (code != requestCode || listener != this || activityPluginBinding == null) {
              return false;
            }
            activityPluginBinding.removeActivityResultListener(this);
            listener = null;
            pendingError = null;
            resultListener.onResult(resultCode, data);
            return true;
          }
        };
    binding.addActivityResultListener(listener);
    try {
      binding.getActivity().startActivityForResult(intent, requestCode);
    } catch (RuntimeException error) {
      binding.removeActivityResultListener(listener);
      listener = null;
      pendingError = null;
      failure.accept(error);
    }
  }
}
