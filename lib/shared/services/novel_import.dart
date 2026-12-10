// 职责: 解析并导入 TXT 小说。
// 关联文件:
//   lib/shared/services/novel_write.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/models/novel_type.dart

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger/app_logger.dart';

import '../models/novel_type.dart';
import '../utils/text_file_decoder.dart';
import '../utils/text_unit_count.dart';
import 'novel_write.dart';
import 'novel_content.dart';

final _log = AppLogger.forModule('Import');

const novelDistillationKickoffPrompt = '''
请用本次导入的小说正文蒸馏可复用的写作风格，并保存成一个新的全局 AgentSkill。

先找 writing-dna-skill。已安装且可用时直接用 AgentSkill 加载。缺失时，按技能管理指引，通过 Run agent-skills search 搜索技能广场（source=marketplace，query=writing-dna-skill）。选择名称完全匹配的条目，查看技能详情，取得安装确认后安装，并用安装结果里的 call_name 加载技能。若已安装但停用、下载失败或用户取消，说明实际情况并暂停。

用 Read 列出当前作品的 /chapters，按返回的 path 读取章节正文，把小说章节作为分析样本。根据 writing-dna-skill 的方法提炼有文本依据的叙事、语言和结构规则，说明读了哪些章节与实际可分析的范围。仅根据读到的正文下结论，保留原作品内容。

通过 Run agent-skills create 新建风格技能。把可直接执行的写作规则写进 prompt，把需要单独查阅的分析写入 references。避免把人物、情节或长段原文写进可复用规则。如果名称已存在，给新技能名追加序号后重试，保留已有技能。以工具返回的结果为准，告诉我保存到技能库的名称。
''';

class ParsedNovelImport {
  const ParsedNovelImport({
    required this.suggestedTitle,
    required this.chapters,
    required this.volumeCount,
    required this.wordCount,
  });

  final String suggestedTitle;
  final List<ImportedChapterNode> chapters;
  final int volumeCount;
  final int wordCount;
}

class NovelImportResult {
  const NovelImportResult({
    required this.novelId,
    required this.chapterCount,
    required this.volumeCount,
    required this.wordCount,
  });

  final String novelId;
  final int chapterCount;
  final int volumeCount;
  final int wordCount;
}

class NovelImportService {
  NovelImportService({
    required this.novelWriteService,
    Future<void> Function(
      NovelContentService service,
      List<ImportedChapterNode> chapters,
    )?
    chapterImporter,
  }) : _chapterImporter =
           chapterImporter ??
           ((service, chapters) => service.replaceChaptersForImport(chapters));

  final NovelWriteService novelWriteService;
  final Future<void> Function(
    NovelContentService service,
    List<ImportedChapterNode> chapters,
  )
  _chapterImporter;

  Future<ParsedNovelImport> parseTxtFile(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final text = decodeImportedTextBytes(
      bytes,
      onGbkDecodeFailure: (error) {
        if (_log.isDebugEnabled) {
          _log.debug('GBK decode failed, fallback to UTF-8: $error');
        }
      },
    );
    final fallbackTitle = p.basenameWithoutExtension(filePath).trim();
    return parseTxt(text, fallbackTitle: fallbackTitle);
  }

  /// Normalize a chapter heading for duplicate detection.
  String _normalizeChapterTitle(String rawTitle) {
    return rawTitle
        .replaceAll(RegExp(r'【[^】]*】'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'^正文\s+', caseSensitive: false), '')
        .trim();
  }

  /// Extract the user-facing title from a normalized chapter heading.
  String _chapterTitleFromHeading(String normalizedTitle) {
    return normalizedTitle
        .replaceFirst(
          RegExp(
            r'^第\s*[0-9零〇一二两三四五六七八九十百千万]+\s*[章节回]\s*[:：、]?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  ParsedNovelImport parseTxt(String text, {required String fallbackTitle}) {
    final normalized = text
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = const LineSplitter().convert(normalized);
    final chapters = <ImportedChapterNode>[];
    final volumes = <String>{};
    final content = StringBuffer();
    String? currentVolume;
    String? currentChapterTitle;
    String? lastNormalizedTitle;
    var hasChapterHeading = false;

    void flushChapter() {
      final title = currentChapterTitle?.trim();
      if (title == null) {
        return;
      }
      final chapterContent = content.toString().trimRight();
      // Skip chapters with no content — they're empty formatting duplicates.
      if (chapterContent.isEmpty) {
        content.clear();
        return;
      }
      chapters.add(
        ImportedChapterNode(
          title: title,
          volumeTitle: currentVolume,
          content: chapterContent,
        ),
      );
      content.clear();
    }

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (_isVolumeHeading(line)) {
        flushChapter();
        currentVolume = line;
        volumes.add(line);
        currentChapterTitle = null;
        lastNormalizedTitle = null;
        continue;
      }
      if (_isChapterHeading(line)) {
        hasChapterHeading = true;
        final normalizedTitle = _normalizeChapterTitle(line);
        // If content is still empty and the same normalized title was the
        // previous chapter, this is a formatting duplicate (e.g. same chapter
        // heading with/without 【】 or different whitespace). Just update the
        // title reference and keep accumulating.
        if (content.toString().trimRight().isEmpty &&
            lastNormalizedTitle == normalizedTitle) {
          currentChapterTitle = _chapterTitleFromHeading(normalizedTitle);
          continue;
        }
        flushChapter();
        currentChapterTitle = _chapterTitleFromHeading(normalizedTitle);
        lastNormalizedTitle = normalizedTitle;
        continue;
      }
      if (currentChapterTitle == null && line.isEmpty && content.isEmpty) {
        continue;
      }
      if (currentChapterTitle == null && line.isNotEmpty) {
        currentChapterTitle = _fallbackChapterTitle(fallbackTitle);
      }
      if (currentChapterTitle != null) {
        content.writeln(rawLine);
      }
    }
    flushChapter();

    if (!hasChapterHeading) {
      chapters.clear();
    }

    return ParsedNovelImport(
      suggestedTitle: fallbackTitle.isEmpty ? '未命名作品' : fallbackTitle,
      chapters: chapters,
      volumeCount: volumes.length,
      wordCount: chapters.fold<int>(
        0,
        (sum, chapter) => sum + countTextUnits(chapter.content.trim()),
      ),
    );
  }

  Future<NovelImportResult> importTxt({
    required String filePath,
    required String title,
    required String description,
    required String category,
    required String type,
    required List<String> tags,
  }) async {
    return importParsed(
      await parseTxtFile(filePath),
      title: title,
      description: description,
      category: category,
      type: type,
      tags: tags,
    );
  }

  /// 未指定 [title] 时，用文件建议标题导入，重名时给新作品追加序号。
  Future<NovelImportResult> importParsed(
    ParsedNovelImport parsed, {
    String? title,
    String description = '',
    String category = '',
    String type = novelTypeOriginal,
    List<String> tags = const [],
  }) async {
    if (parsed.chapters.isEmpty) {
      throw const NovelImportException('TXT 文件未识别到章节，无法导入。');
    }
    final preferredTitle = title ?? parsed.suggestedTitle;
    String? novelId;
    try {
      // 章节在作品登记前写入内容库：导入失败时作品不会登记，也不会进回收站。
      var totalWordCount = 0;
      for (var number = 1; ; number++) {
        final candidate = number == 1
            ? preferredTitle
            : '$preferredTitle ($number)';
        try {
          novelId = await novelWriteService.createNovel(
            title: candidate,
            description: description,
            category: category,
            type: novelTypes.contains(type) ? type : novelTypeOriginal,
            tags: tags,
            setNovelOnboardingEligible: false,
            populateContent: (contentDatabase) async {
              final contentService = NovelContentService(
                contentDatabase,
                novelWriteService: novelWriteService,
              );
              await _chapterImporter(contentService, parsed.chapters);
              final importedChapters = await contentService.getChapters();
              totalWordCount = importedChapters.fold<int>(
                0,
                (sum, chapter) => sum + chapter.wordCount,
              );
            },
          );
          break;
        } on NovelTitleConflictException {
          if (title != null) {
            throw NovelImportException('作品「$title」已存在，请使用不同的名称。');
          }
        }
      }
      await novelWriteService.updateNovelWordCount(
        novelId: novelId,
        wordCount: totalWordCount,
      );
    } catch (error, stackTrace) {
      _log.error(
        'IMPORT_TXT id=${novelId ?? '<not_created>'} error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      // 作品登记后的后续步骤失败时整次导入作废：已登记的作品移入回收站，可恢复。
      if (novelId != null) {
        try {
          final createdNovel = await novelWriteService.getNovel(novelId);
          if (createdNovel != null) {
            await novelWriteService.deleteNovel(createdNovel);
          }
        } catch (cleanupError, cleanupStackTrace) {
          _log.error(
            'ROLLBACK_IMPORT_TXT id=$novelId error=$cleanupError',
            error: cleanupError,
            stackTrace: cleanupStackTrace,
          );
        }
      }
      rethrow;
    }

    return NovelImportResult(
      novelId: novelId,
      chapterCount: parsed.chapters.length,
      volumeCount: parsed.volumeCount,
      wordCount: parsed.wordCount,
    );
  }

  bool _isVolumeHeading(String line) {
    if (line.isEmpty || line.length > 80) {
      return false;
    }
    return RegExp(
      r'^(第\s*[0-9零〇一二两三四五六七八九十百千万]+\s*[卷部集篇]|卷\s*[0-9零〇一二两三四五六七八九十百千万]+)(\s|[:：]|$)',
      caseSensitive: false,
    ).hasMatch(line);
  }

  bool _isChapterHeading(String line) {
    if (line.isEmpty || line.length > 100) {
      return false;
    }
    return RegExp(
          r'^((正文\s+)?第\s*[0-9零〇一二两三四五六七八九十百千万]+\s*[章节回]|番外|序章|楔子)(\s|[:：、]|$)',
          caseSensitive: false,
        ).hasMatch(line) ||
        RegExp(
          r'^(chapter\s+\d+|prologue|epilogue)(\s|[:：]|$)',
          caseSensitive: false,
        ).hasMatch(line);
  }

  String _fallbackChapterTitle(String fallbackTitle) {
    final title = fallbackTitle.trim();
    return title.isEmpty ? '正文' : title;
  }
}

class NovelImportException implements Exception {
  const NovelImportException(this.message);

  final String message;

  @override
  String toString() => message;
}
