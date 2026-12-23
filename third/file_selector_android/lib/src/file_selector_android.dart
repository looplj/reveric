// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// ignore_for_file: public_member_api_docs

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'file_selector_api.g.dart';
import 'types/native_illegal_argument_exception.dart';

/// An implementation of [FileSelectorPlatform] for Android.
class FileSelectorAndroid extends FileSelectorPlatform {
  FileSelectorAndroid({@visibleForTesting FileSelectorApi? api})
    : _api = api ?? FileSelectorApi();

  final FileSelectorApi _api;

  /// Registers this class as the implementation of the file_selector platform interface.
  static void registerWith() {
    FileSelectorPlatform.instance = FileSelectorAndroid();
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    final FileResponse? file = await _pick(
      () => _api.openFile(
        initialDirectory,
        _fileTypesFromTypeGroups(acceptedTypeGroups),
      ),
    );
    return file == null ? null : _xFileFromFileResponse(file);
  }

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    final List<FileResponse> files = await _pick(
      () => _api.openFiles(
        initialDirectory,
        _fileTypesFromTypeGroups(acceptedTypeGroups),
      ),
    );
    return files.map<XFile>(_xFileFromFileResponse).toList();
  }

  @override
  Future<String?> getDirectoryPath({
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    return _api.getDirectoryPath(initialDirectory);
  }

  Future<T> _pick<T>(Future<T> Function() select) async {
    try {
      return await select();
    } on PlatformException catch (error) {
      if (error.code == 'invalid_argument') {
        throw NativeIllegalArgumentException(error.message ?? error.code);
      }
      rethrow;
    }
  }

  XFile _xFileFromFileResponse(FileResponse file) => _PickedFile(file);

  FileTypes _fileTypesFromTypeGroups(List<XTypeGroup>? typeGroups) {
    if (typeGroups == null) {
      return FileTypes(extensions: <String>[], mimeTypes: <String>[]);
    }

    final mimeTypes = <String>{};
    final extensions = <String>{};

    for (final XTypeGroup group in typeGroups) {
      if (!group.allowsAny &&
          group.mimeTypes == null &&
          group.extensions == null) {
        throw ArgumentError(
          'Provided type group $group does not allow all files, but does not '
          'set any of the Android supported filter categories. At least one of '
          '"extensions" or "mimeTypes" must be non-empty for Android.',
        );
      }

      mimeTypes.addAll(group.mimeTypes ?? <String>{});
      extensions.addAll(group.extensions ?? <String>{});
    }

    return FileTypes(
      mimeTypes: mimeTypes.toList(),
      extensions: extensions.toList(),
    );
  }
}

// XFile ignores its name parameter on dart:io. Keep the provider's display
// name independent of the private cache path and read the file on demand.
class _PickedFile extends XFile {
  _PickedFile(FileResponse file)
    : name = file.name,
      super(file.path, mimeType: file.mimeType);

  @override
  final String name;
}
