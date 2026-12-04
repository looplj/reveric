// 职责: 扫描公开仓库的技能清单，按需读取选中的技能包。
// 关联文件:
//   lib/shared/services/agent_skill_import_source.dart
//   lib/shared/services/agent_skill_transfer.dart
//   lib/shared/services/agent_skill_import_parser.dart
//   lib/shared/services/agent_skill_package.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
//   .agents/rules/service-naming.md

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../logger/app_logger.dart';
import 'agent_skill_import_parser.dart';
import 'agent_skill_import_source.dart';
import 'agent_skill_package.dart';
import 'agent_skill_transfer.dart';

final _log = AppLogger.forModule('AgentSkillImport');

class AgentSkillImportUnavailableException implements Exception {
  const AgentSkillImportUnavailableException();
}

/// Retains downloaded archives until the caller finishes installing candidates.
class AgentSkillImportOrchestrator {
  AgentSkillImportOrchestrator({
    this._temporaryDirectory = getTemporaryDirectory,
  });

  final Future<Directory> Function() _temporaryDirectory;
  Directory? _archiveDirectory;
  var _closed = false;

  Future<void> close() async {
    _closed = true;
    final directory = _archiveDirectory;
    _archiveDirectory = null;
    if (directory != null) {
      await _deleteArchiveDirectory(directory);
    }
  }

  Future<void> _deleteArchiveDirectory(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException catch (error, stackTrace) {
      _log.error(
        'Repository archive cache cleanup failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<List<AgentSkillImportCandidate>> discover({
    required AgentSkillImportSource source,
    required Set<String> existingNames,
    required Dio client,
    required CancelToken cancelToken,
    Future<Dio> Function()? openPackageClient,
  }) async {
    if (_closed || _archiveDirectory != null) {
      throw StateError('Repository import session is unavailable');
    }
    _log.info('repository scan start host=${source.host}');
    Directory? staging;
    try {
      String? revision;
      var subpath = '';
      if (source.revisionPath.isNotEmpty) {
        // 尝试最长 ref，避免把 feature/topic 分支误认为 feature 下的目录。
        final maxSegments =
            source.revisionPath.length - (source.singleFile ? 1 : 0);
        for (var count = maxSegments; count >= 1; count--) {
          final ref = source.revisionPath.take(count).join('/');
          final Response<Object?> response;
          try {
            response = await client.get<Object?>(
              source.revisionUri(ref).toString(),
              cancelToken: cancelToken,
              options: Options(
                validateStatus: (status) => status == 200 || status == 404,
                receiveTimeout: const Duration(seconds: 20),
                sendTimeout: const Duration(seconds: 20),
              ),
            );
          } on DioException catch (error) {
            // GitHub 对不存在的 ref 返回 422；其他校验错误仍交给调用方。
            final data = error.response?.data;
            if (source.host == 'github.com' &&
                error.response?.statusCode == 422 &&
                data is Map &&
                data['message'] == 'No commit found for SHA: $ref') {
              continue;
            }
            rethrow;
          }
          if (response.statusCode == 404) {
            continue;
          }
          final data = response.data;
          final sha = data is Map ? data[source.revisionResponseKey] : null;
          if (sha is! String ||
              !RegExp(r'^[a-fA-F0-9]{40,64}$').hasMatch(sha)) {
            throw const FormatException('Invalid repository revision response');
          }
          revision = sha;
          subpath = source.revisionPath.skip(count).join('/');
          break;
        }
        if (revision == null) {
          throw const AgentSkillImportUnavailableException();
        }
      }
      final defaultBranchUri = source.defaultBranchUri;
      if (revision == null && defaultBranchUri != null) {
        final metadata = await client.get<Object?>(
          defaultBranchUri.toString(),
          cancelToken: cancelToken,
          options: Options(receiveTimeout: const Duration(seconds: 20)),
        );
        final data = metadata.data;
        final branch = data is Map ? data['default_branch'] : null;
        if (branch is! String || branch.trim().isEmpty) {
          throw const FormatException('Repository default branch is missing');
        }
        revision = branch;
      }
      if (source.usesFileApi) {
        final candidates = await _discoverFiles(
          source: source,
          target: (revision!, subpath),
          existingNames: existingNames,
          client: client,
          cancelToken: cancelToken,
          openPackageClient: openPackageClient,
        );
        _log.info(
          'repository file scan complete candidates=${candidates.length}',
        );
        return candidates;
      }
      final response = await client.get<ResponseBody>(
        source.archiveUri(revision).toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 20),
        ),
      );
      final directory = staging = await (await _temporaryDirectory())
          .createTemp('reveric_skill_archive_');
      final archive = File(p.join(directory.path, 'repository.zip'));
      final output = await archive.open(mode: FileMode.writeOnly);
      var downloaded = 0;
      try {
        await for (final chunk in response.data!.stream.timeout(
          const Duration(seconds: 30),
        )) {
          await output.writeFrom(chunk);
          downloaded += chunk.length;
        }
      } finally {
        await output.close();
      }
      if (cancelToken.isCancelled) {
        throw cancelToken.cancelError!;
      }
      final archivePath = archive.path;
      final result = await compute(_scanArchive, (
        archivePath,
        subpath,
        source.singleFile,
        existingNames,
      ));
      if (cancelToken.isCancelled) {
        throw cancelToken.cancelError!;
      }
      if (_closed) {
        throw StateError('Repository import session was closed');
      }
      _log.info(
        'repository archive scanned bytes=$downloaded candidates=${result.length}',
      );
      if (result.isEmpty) {
        return result;
      }
      _archiveDirectory = directory;
      staging = null;
      return [
        for (final skill in result)
          AgentSkillImportCandidate(
            filePath: skill.filePath,
            parsed: skill.parsed,
            nameConflict: skill.nameConflict,
            hasScripts: skill.hasScripts,
            materialize: (destination) async {
              final (files, bytes) = await compute(_copyArchivePackage, (
                archivePath,
                skill.filePath,
                destination.path,
              ));
              _log.info(
                'Repository skill package extracted files=$files bytes=$bytes',
              );
            },
          ),
      ];
    } on DioException catch (error, stackTrace) {
      _log.error(
        'repository request failed host=${source.host} '
        'status=${error.response?.statusCode} type=${error.type.name}',
        error: error.response?.data is Map
            ? (error.response!.data as Map)['message']
            : error.message,
        stackTrace: stackTrace,
      );
      rethrow;
    } catch (error, stackTrace) {
      _log.error(
        'repository scan failed host=${source.host}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    } finally {
      if (staging != null) {
        await _deleteArchiveDirectory(staging);
      }
    }
  }

  Future<List<AgentSkillImportCandidate>> _discoverFiles({
    required AgentSkillImportSource source,
    required (String, String) target,
    required Set<String> existingNames,
    required Dio client,
    required CancelToken cancelToken,
    required Future<Dio> Function()? openPackageClient,
  }) async {
    final (revision, subpath) = target;
    Future<Object?> getJson(Uri uri, Dio client, CancelToken token) async =>
        (await client.get<Object?>(
          uri.toString(),
          cancelToken: token,
          options: Options(receiveTimeout: const Duration(seconds: 20)),
        )).data;
    final data = await getJson(source.treeUri(revision), client, cancelToken);
    if (data is! Map || data['tree'] is! List) {
      throw const FormatException('Invalid repository tree response');
    }
    final tree = data['tree'] as List;
    if (data['truncated'] == true) {
      throw const FormatException(
        'Repository returned an incomplete file tree',
      );
    }
    final files = <String, (String, int)>{};
    for (final item in tree) {
      if (item is! Map ||
          item['type'] != 'blob' ||
          !{'100644', '100755'}.contains(item['mode'])) {
        continue;
      }
      final path = item['path'];
      final sha = item['sha'];
      final size = item['size'];
      if (path is! String ||
          sha is! String ||
          size is! int ||
          size < 0 ||
          !RegExp(r'^[a-fA-F0-9]{40,64}$').hasMatch(sha)) {
        throw const FormatException('Invalid repository file entry');
      }
      if (_safeRepositoryPath(path)) {
        files[path] = (sha, size);
      }
    }
    final skillPaths = _skillPaths(files.keys, subpath, source.singleFile);
    Future<String> readEncoded(
      String path,
      Dio client,
      CancelToken token,
    ) async {
      final (sha, _) = files[path]!;
      final blob = await getJson(source.blobUri(sha), client, token);
      if (blob is! Map ||
          blob['encoding'] != 'base64' ||
          blob['content'] is! String) {
        throw const FormatException('Invalid repository blob response');
      }
      return blob['content'] as String;
    }

    final whitespace = RegExp(r'\s');
    Iterable<String> encodedChunks(String encoded) sync* {
      const chunkSize = 64 * 1024;
      for (var offset = 0; offset < encoded.length; offset += chunkSize) {
        final end = (offset + chunkSize).clamp(0, encoded.length);
        yield encoded.substring(offset, end).replaceAll(whitespace, '');
      }
    }

    final candidates = <AgentSkillImportCandidate>[];
    for (final path in skillPaths) {
      final packagePaths = _packagePaths(files.keys, path).toList();
      try {
        final size = files[path]!.$2;
        final encoded = (await readEncoded(
          path,
          client,
          cancelToken,
        )).replaceAll(whitespace, '');
        if (encoded.length > ((size + 2) ~/ 3) * 4) {
          throw const FormatException(
            'Repository file size does not match its tree entry',
          );
        }
        final markdown = base64.decode(encoded);
        if (markdown.length != size) {
          throw const FormatException(
            'Repository file size does not match its tree entry',
          );
        }
        candidates.add(
          _candidate(
            path,
            utf8.decode(markdown),
            existingNames,
            hasScripts: agentSkillHasScripts(
              packagePaths.map((entry) => entry.relative),
            ),
            materialize: (destination) async {
              final packageClient = openPackageClient == null
                  ? client
                  : await openPackageClient();
              final token = CancelToken();
              final writer = AgentSkillPackageWriter(destination);
              try {
                await writer.addStream(
                  agentSkillMarkdownName,
                  Stream.value(markdown),
                  size: markdown.length,
                );
                for (final entry in packagePaths) {
                  final expectedSize = files[entry.source]!.$2;
                  Stream<List<int>> readBytes() async* {
                    final encoded = await readEncoded(
                      entry.source,
                      packageClient,
                      token,
                    );
                    yield* base64.decoder.bind(
                      Stream.fromIterable(encodedChunks(encoded)),
                    );
                  }

                  await writer.addStream(
                    entry.relative,
                    readBytes(),
                    size: expectedSize,
                  );
                }
                _log.info(
                  'Repository skill files copied files=${writer.fileCount} '
                  'bytes=${writer.bytesWritten}',
                );
              } finally {
                if (openPackageClient != null) {
                  packageClient.close(force: true);
                }
              }
            },
          ),
        );
      } on FormatException catch (error, stackTrace) {
        _log.error(
          'Invalid SKILL.md in repository tree',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (cancelToken.isCancelled) {
      throw cancelToken.cancelError!;
    }
    if (candidates.isEmpty && skillPaths.isNotEmpty) {
      throw const FormatException(
        'No readable SKILL.md in the repository tree',
      );
    }
    return candidates;
  }
}

Map<String, ZipFile> _archiveFiles(InputFileStream input) {
  if (input.length < ZipDirectory.eocdSize) {
    throw const FormatException('Response is not a ZIP archive');
  }
  final signature = input.readUint32();
  if (signature != ZipFile.zipSignature &&
      signature != ZipDirectory.eocdSignature) {
    throw const FormatException('Response is not a ZIP archive');
  }
  // ZipDirectory searches from the end using the remaining stream length.
  input.reset();
  final directory = ZipDirectory()..read(input);
  if (directory.filePosition < 0 ||
      directory.fileHeaders.length != directory.totalCentralDirectoryEntries) {
    throw const FormatException('ZIP central directory is incomplete');
  }
  final files = <String, ZipFile>{};
  for (final header in directory.fileHeaders) {
    final file = header.file!;
    if (header.uncompressedSize < 0) {
      throw const FormatException('Invalid ZIP file size');
    }
    final unixMode = (header.externalFileAttributes >> 16) & 0xf000;
    if (unixMode != 0 && unixMode != 0x8000) {
      continue;
    }
    final segments = file.filename.split('/');
    if (segments.length < 2 ||
        segments.first.isEmpty ||
        segments.first == '.' ||
        segments.first == '..' ||
        agentSkillIgnoredDirectories.contains(segments.first.toLowerCase()) ||
        segments.first.contains('\\')) {
      continue;
    }
    final path = segments.skip(1).join('/');
    if (_safeRepositoryPath(path)) {
      if (files.containsKey(path)) {
        throw const FormatException('Duplicate ZIP file path');
      }
      files[path] = file;
    }
  }
  return files;
}

Iterable<({String source, String relative})> _packagePaths(
  Iterable<String> files,
  String markdown,
) sync* {
  final parent = p.posix.dirname(markdown);
  final prefix = parent == '.' ? '' : '$parent/';
  for (final path in files) {
    if (path != markdown && path.startsWith(prefix)) {
      final relative = path.substring(prefix.length);
      if (!isAgentSkillRootMarkdown(relative) &&
          isAgentSkillImportFile(relative)) {
        yield (source: path, relative: relative);
      }
    }
  }
}

List<AgentSkillImportCandidate> _scanArchive(
  (String, String, bool, Set<String>) input,
) {
  final (archivePath, subpath, singleFile, existingNames) = input;
  final archive = InputFileStream(archivePath);
  try {
    final files = _archiveFiles(archive);
    final candidates = <AgentSkillImportCandidate>[];
    final skillPaths = _skillPaths(files.keys, subpath, singleFile);
    for (final path in skillPaths) {
      try {
        final output = OutputMemoryStream();
        _decompressZipFile(files[path]!, output);
        candidates.add(
          _candidate(
            path,
            utf8.decode(output.getBytes()),
            existingNames,
            hasScripts: agentSkillHasScripts(
              _packagePaths(files.keys, path).map((entry) => entry.relative),
            ),
          ),
        );
      } on FormatException catch (error, stackTrace) {
        _log.error(
          'Invalid SKILL.md in repository ZIP',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (candidates.isEmpty && skillPaths.isNotEmpty) {
      throw const FormatException('No readable SKILL.md in the repository ZIP');
    }
    return candidates;
  } finally {
    archive.closeSync();
  }
}

Future<(int, int)> _copyArchivePackage((String, String, String) input) async {
  final (archivePath, markdown, destination) = input;
  final archive = InputFileStream(archivePath);
  try {
    final files = _archiveFiles(archive);
    final writer = AgentSkillPackageWriter(Directory(destination));
    for (final entry in [
      (source: markdown, relative: agentSkillMarkdownName),
      ..._packagePaths(files.keys, markdown),
    ]) {
      final file = files[entry.source]!;
      await writer.write(entry.relative, (destination) async {
        final output = OutputFileStream(destination.path);
        try {
          _decompressZipFile(file, output);
        } finally {
          output.closeSync();
        }
      }, size: file.header!.uncompressedSize);
    }
    return (writer.fileCount, writer.bytesWritten);
  } finally {
    archive.closeSync();
  }
}

void _decompressZipFile(ZipFile file, OutputStream output) {
  final expectedSize = file.header!.uncompressedSize;
  final checked = _ZipEntryOutput(output, expectedSize);
  if (file.compressionMethod == CompressionType.deflate) {
    // archive's native decoder buffers its entire output before writing it.
    final compressed = file.getStream(decompress: false);
    final decoder = ZLibCodec(
      raw: true,
    ).decoder.startChunkedConversion(_DeflateOutputSink(checked));
    const chunkSize = 64 * 1024;
    while (!compressed.isEOS) {
      final size = compressed.length < chunkSize
          ? compressed.length
          : chunkSize;
      decoder.add(compressed.readBytes(size).toUint8List());
    }
    decoder.close();
  } else {
    file.decompress(checked);
  }
  if (checked.length != expectedSize) {
    throw const FormatException('ZIP entry size does not match its header');
  }
}

class _DeflateOutputSink extends ByteConversionSink {
  _DeflateOutputSink(this.output);

  final OutputStream output;

  @override
  void add(List<int> chunk) => output.writeBytes(chunk);

  @override
  void close() => output.flush();
}

/// Validates the actual output against the size declared by the ZIP entry.
class _ZipEntryOutput extends OutputStream {
  _ZipEntryOutput(this.output, this.expectedSize)
    : super(byteOrder: output.byteOrder);
  final OutputStream output;
  final int expectedSize;

  @override
  int get length => output.length;

  void _check(int count) {
    if (length + count > expectedSize) {
      throw const FormatException('ZIP entry size does not match its header');
    }
  }

  @override
  void clear() => output.clear();

  @override
  void flush() => output.flush();

  @override
  Uint8List subset(int start, [int? end]) => output.subset(start, end);

  @override
  void writeByte(int value) {
    _check(1);
    output.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    output.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    output.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    output.writeBackReference(distance, count);
  }
}

List<String> _skillPaths(
  Iterable<String> paths,
  String subpath,
  bool singleFile,
) {
  return paths
      .where(
        (path) =>
            p.posix.basename(path).toLowerCase() == 'skill.md' &&
            (singleFile
                ? path == subpath
                : subpath.isEmpty || path.startsWith('$subpath/')),
      )
      .toList()
    ..sort();
}

bool _safeRepositoryPath(String path) =>
    !path.contains('\\') &&
    !path.contains('\u0000') &&
    !path
        .split('/')
        .any(
          (s) =>
              s.isEmpty ||
              s == '.' ||
              s == '..' ||
              s == '.git' ||
              agentSkillIgnoredDirectories.contains(s.toLowerCase()),
        );

AgentSkillImportCandidate _candidate(
  String path,
  String raw,
  Set<String> existingNames, {
  required bool hasScripts,
  Future<void> Function(Directory)? materialize,
}) {
  final parsed = AgentSkillImportParser.parse(raw);
  if (parsed == null) {
    throw const FormatException('Invalid SKILL.md frontmatter');
  }
  return AgentSkillImportCandidate(
    filePath: path,
    parsed: parsed,
    nameConflict: existingNames.contains(parsed.name.trim()),
    hasScripts: hasScripts,
    materialize: materialize,
  );
}
