// 职责: 使用项目内置 analyzer 对 lib/ 下非生成代码做语义级静态引用分析，找出未使用的函数、方法与访问器。
// 关联文件:
//   pubspec.yaml
//   analysis_options.yaml
// 遵循的 Rules:
//   .agents/rules/code-style.md
//
// 用法:
//   fvm dart --packages=.dart_tool/package_config.json scripts/find_unused_methods.dart [选项]
//
// 选项:
//   --root <dir>           仓库根目录（默认当前目录）
//   --scope <prefix>       仅报告指定相对路径前缀下的声明，例如 lib/shared/providers
//   --format text|json     输出格式（默认 text）
//   --out <path>           将结果写入指定文件（默认输出到 stdout）
//   --include-test-only    text 模式下同时列出「仅测试引用、lib/ 0 引用」的声明
//   -h, --help             显示帮助信息

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/diagnostic/diagnostic.dart' show Severity;
import 'package:path/path.dart' as p;

class _DeclInfo {
  _DeclInfo({
    required this.key,
    required this.kind,
    required this.name,
    required this.owner,
    required this.filePath,
    required this.line,
    required this.isPrivate,
    required this.isStatic,
    required this.isExtensionMember,
    required this.isVisibleForTesting,
  });

  final String key;
  final String kind;
  final String name;
  final String owner;
  final String filePath;
  final int line;
  final bool isPrivate;
  final bool isStatic;
  final bool isExtensionMember;
  final bool isVisibleForTesting;

  String get displaySymbol => owner.isEmpty ? name : '$owner.$name';
}

class _CliOptions {
  _CliOptions({
    required this.rootDir,
    required this.scopePrefix,
    required this.format,
    required this.outPath,
    required this.includeTestOnly,
    required this.showHelp,
  });

  final String rootDir;
  final String? scopePrefix;
  final String format;
  final String? outPath;
  final bool includeTestOnly;
  final bool showHelp;

  static _CliOptions parse(List<String> args) {
    var rootDir = '.';
    String? scopePrefix;
    var format = 'text';
    String? outPath;
    var includeTestOnly = false;
    var showHelp = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '-h' || arg == '--help') {
        showHelp = true;
      } else if (arg == '--include-test-only') {
        includeTestOnly = true;
      } else if (arg == '--root' && i + 1 < args.length) {
        rootDir = args[++i];
      } else if (arg == '--scope' && i + 1 < args.length) {
        scopePrefix = args[++i].replaceAll('\\', '/');
      } else if (arg == '--format' && i + 1 < args.length) {
        format = args[++i];
      } else if (arg == '--out' && i + 1 < args.length) {
        outPath = args[++i];
      } else {
        stderr.writeln('Unknown or incomplete argument: $arg');
        exitCode = 64;
        showHelp = true;
        break;
      }
    }

    if (format != 'text' && format != 'json') {
      stderr.writeln('Invalid --format "$format". Expected "text" or "json".');
      exitCode = 64;
      showHelp = true;
    }

    return _CliOptions(
      rootDir: p.normalize(p.absolute(rootDir)),
      scopePrefix: scopePrefix,
      format: format,
      outPath: outPath,
      includeTestOnly: includeTestOnly,
      showHelp: showHelp,
    );
  }
}

void _printUsage() {
  stdout.writeln('''
Usage:
  fvm dart --packages=.dart_tool/package_config.json scripts/find_unused_methods.dart [options]

Options:
  --root <dir>           Repository root directory (default: .)
  --scope <prefix>       Only report declarations under this relative path prefix (e.g. lib/shared/providers)
  --format text|json     Output format (default: text)
  --out <path>           Write output to file instead of stdout
  --include-test-only    In text format, also list declarations only referenced from tests
  -h, --help             Show this help message

Analysis errors leave a partial report (JSON complete=false) and exit with code 1.
''');
}

String _elementKey(Element element) {
  final base = element.baseElement;
  final frag = base.firstFragment;
  final file = frag.libraryFragment?.source.fullName ?? '';
  final offset = frag.nameOffset ?? -1;
  final enclosing = base.enclosingElement?.displayName ?? '';
  final kind = base.kind.name;
  return '$file|$enclosing|${base.lookupName ?? base.displayName}|$kind|$offset';
}

bool _isGeneratedFile(String relPath) {
  return relPath.endsWith('.g.dart') ||
      relPath.endsWith('.drift.dart') ||
      relPath.endsWith('.freezed.dart') ||
      relPath.endsWith('.mocks.dart') ||
      relPath.endsWith('.gr.dart');
}

bool _isTestPath(String relPath) {
  return relPath.startsWith('test/') ||
      relPath.startsWith('integration_test/') ||
      relPath.startsWith('patrol_test/');
}

bool _isIncludedAnalysisFile(String relPath) {
  return relPath.startsWith('lib/') ||
      relPath.startsWith('test/') ||
      relPath.startsWith('integration_test/') ||
      relPath.startsWith('patrol_test/') ||
      relPath.startsWith('hook/');
}

bool _isTargetDeclarationFile(String relPath, String? scopePrefix) {
  if (!relPath.startsWith('lib/')) {
    return false;
  }
  if (relPath.startsWith('lib/third/')) {
    return false;
  }
  if (_isGeneratedFile(relPath)) {
    return false;
  }
  if (scopePrefix != null && !relPath.startsWith(scopePrefix)) {
    return false;
  }
  return true;
}

bool _isDriftTableOrView(InterfaceElement iface) {
  for (final supertype in iface.allSupertypes) {
    final name = supertype.element.name;
    final uri = supertype.element.library.uri.toString();
    if (uri.startsWith('package:drift/') &&
        (name == 'Table' || name == 'View')) {
      return true;
    }
  }
  return false;
}

bool _hasPragmaEntryPoint(Element element) {
  for (final annotation in element.metadata.annotations) {
    final name =
        annotation.element?.enclosingElement?.name ?? annotation.element?.name;
    if (name == 'pragma') {
      final src = annotation.toSource();
      if (src.contains('vm:entry-point')) {
        return true;
      }
    }
  }
  return false;
}

bool _hasRiverpodAnnotation(Element element) {
  for (final annotation in element.metadata.annotations) {
    final src = annotation.toSource();
    if (src.startsWith('@riverpod') || src.startsWith('@Riverpod')) {
      return true;
    }
  }
  return false;
}

bool _isOverridingMember(ExecutableElement element) {
  if (element.metadata.hasOverride) {
    return true;
  }
  final enclosing = element.enclosingElement;
  if (enclosing is! InterfaceElement || element.isStatic) {
    return false;
  }
  final lookup = element.lookupName;
  if (lookup == null) {
    return false;
  }
  final nameObj = Name.forLibrary(element.library, lookup);
  final overridden = enclosing.getOverridden(nameObj);
  if (overridden != null && overridden.isNotEmpty) {
    return true;
  }
  if (lookup == 'toString' ||
      lookup == 'hashCode' ||
      lookup == '==' ||
      lookup == 'noSuchMethod') {
    return true;
  }
  return false;
}

class _UnitVisitor extends RecursiveAstVisitor<void> {
  _UnitVisitor({
    required this.unit,
    required this.relPath,
    required this.libPrefix,
    required this.collectDecls,
    required this.isTest,
    required this.decls,
    required this.prodRefs,
    required this.testRefs,
    required this.dynamicNames,
  });

  final ResolvedUnitResult unit;
  final String relPath;
  final String libPrefix;
  final bool collectDecls;
  final bool isTest;
  final Map<String, _DeclInfo> decls;
  final Map<String, int> prodRefs;
  final Map<String, int> testRefs;
  final Set<String> dynamicNames;

  bool _inComment = false;
  final List<String?> _enclosingExecKeys = [];

  void _record(Element? rawElement) {
    if (_inComment || rawElement == null) {
      return;
    }
    final el = rawElement.baseElement;
    if (el is! ExecutableElement) {
      return;
    }

    if (!el.firstFragment.libraryFragment.source.fullName.startsWith(
      libPrefix,
    )) {
      return;
    }

    final key = _elementKey(el);
    if (_enclosingExecKeys.isNotEmpty && _enclosingExecKeys.last == key) {
      return;
    }

    final visited = <String>{};
    _markUsedRecursive(el, visited);
  }

  void _markUsedRecursive(ExecutableElement el, Set<String> visited) {
    final key = _elementKey(el);
    if (!visited.add(key)) {
      return;
    }

    if (isTest) {
      testRefs[key] = (testRefs[key] ?? 0) + 1;
    } else {
      prodRefs[key] = (prodRefs[key] ?? 0) + 1;
    }

    final enclosing = el.enclosingElement;
    if (enclosing is InterfaceElement &&
        !el.isStatic &&
        el.lookupName != null) {
      final nameObj = Name.forLibrary(el.library, el.lookupName!);
      final overridden = enclosing.getOverridden(nameObj);
      if (overridden != null) {
        for (final superEl in overridden) {
          final superBase = superEl.baseElement;
          final source = superBase.firstFragment.libraryFragment.source;
          if (source.fullName.startsWith(libPrefix)) {
            _markUsedRecursive(superBase, visited);
          }
        }
      }
    }
  }

  bool _shouldTrack(ExecutableElement el) {
    final name = el.name ?? '';
    if (name.isEmpty) {
      return false;
    }
    if (name == 'main' && el.enclosingElement is LibraryElement) {
      return false;
    }
    if (name == 'toJson') {
      return false;
    }
    if (_hasPragmaEntryPoint(el) || _isOverridingMember(el)) {
      return false;
    }

    final enclosing = el.enclosingElement;
    if (enclosing is InterfaceElement) {
      if (_isDriftTableOrView(enclosing)) {
        return false;
      }
      if (name == 'build' && _hasRiverpodAnnotation(enclosing)) {
        return false;
      }
    }
    if (el is TopLevelFunctionElement && _hasRiverpodAnnotation(el)) {
      return false;
    }
    return true;
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    // 子类可直接继承父类或 mixin 的实现来满足接口，调用点只引用接口声明。
    for (final fragment in [
      ...unit.libraryFragment.classes,
      ...unit.libraryFragment.enums,
    ]) {
      final type = fragment.element;
      for (final contract in type.interfaces) {
        for (final name in contract.element.interfaceMembers.keys) {
          if (type.getInterfaceMember(name)?.baseElement.enclosingElement ==
              type) {
            continue;
          }
          _record(type.getInheritedConcreteMember(name));
        }
      }
    }
    super.visitCompilationUnit(node);
  }

  @override
  void visitComment(Comment node) {
    final prev = _inComment;
    _inComment = true;
    super.visitComment(node);
    _inComment = prev;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final frag = node.declaredFragment;
    final el = frag?.element.baseElement;
    if (collectDecls && el != null && _shouldTrack(el)) {
      final key = _elementKey(el);
      final loc = unit.lineInfo.getLocation(node.name.offset);
      final enclosing = el.enclosingElement;
      final owner = enclosing?.displayName ?? '';
      final kind = node.isGetter
          ? 'getter'
          : node.isSetter
          ? 'setter'
          : node.isOperator
          ? 'operator'
          : 'method';
      decls[key] = _DeclInfo(
        key: key,
        kind: kind,
        name: node.name.lexeme,
        owner: owner,
        filePath: relPath,
        line: loc.lineNumber,
        isPrivate: el.isPrivate,
        isStatic: node.isStatic,
        isExtensionMember: enclosing is ExtensionElement,
        isVisibleForTesting: el.metadata.hasVisibleForTesting,
      );
    }

    _enclosingExecKeys.add(el != null ? _elementKey(el) : null);
    super.visitMethodDeclaration(node);
    _enclosingExecKeys.removeLast();
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final frag = node.declaredFragment;
    final el = frag?.element.baseElement;
    if (collectDecls &&
        node.parent is CompilationUnit &&
        el != null &&
        _shouldTrack(el)) {
      final key = _elementKey(el);
      final loc = unit.lineInfo.getLocation(node.name.offset);
      final kind = node.isGetter
          ? 'top-getter'
          : node.isSetter
          ? 'top-setter'
          : 'function';
      decls[key] = _DeclInfo(
        key: key,
        kind: kind,
        name: node.name.lexeme,
        owner: '',
        filePath: relPath,
        line: loc.lineNumber,
        isPrivate: el.isPrivate,
        isStatic: true,
        isExtensionMember: false,
        isVisibleForTesting: el.metadata.hasVisibleForTesting,
      );
    }

    _enclosingExecKeys.add(el != null ? _elementKey(el) : null);
    super.visitFunctionDeclaration(node);
    _enclosingExecKeys.removeLast();
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!_inComment && !node.inDeclarationContext()) {
      _record(node.element);
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (!_inComment &&
        node.prefix.staticType is DynamicType &&
        node.identifier.element == null) {
      dynamicNames.add(node.identifier.name);
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitImplicitCallReference(ImplicitCallReference node) {
    _record(node.element);
    super.visitImplicitCallReference(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!_inComment && node.methodName.element == null) {
      dynamicNames.add(node.methodName.name);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (!_inComment && node.propertyName.element == null) {
      dynamicNames.add(node.propertyName.name);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    _record(node.element);
    super.visitBinaryExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _record(node.element);
    _record(node.readElement);
    _record(node.writeElement);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _record(node.element);
    _record(node.readElement);
    _record(node.writeElement);
    super.visitPostfixExpression(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    _record(node.element);
    super.visitIndexExpression(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _record(node.readElement);
    _record(node.writeElement);
    _record(node.element);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    _record(node.element);
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitPatternField(PatternField node) {
    _record(node.element);
    super.visitPatternField(node);
  }

  @override
  void visitRelationalPattern(RelationalPattern node) {
    _record(node.element);
    super.visitRelationalPattern(node);
  }
}

String _formatTextReport({
  required int elapsedSeconds,
  required int analyzedUnits,
  required int failedLibraries,
  required int totalTracked,
  required List<_DeclInfo> zeroAll,
  required List<_DeclInfo> testOnly,
  required Map<String, int> testRefs,
  required Set<String> dynamicNames,
  required bool includeTestOnly,
}) {
  final out = StringBuffer();
  if (failedLibraries > 0) {
    out.writeln('INCOMPLETE: Analysis failed. References may be missing.');
  }
  out
    ..writeln(
      'Analyzed $analyzedUnits units in ${elapsedSeconds}s (failed libs: $failedLibraries)',
    )
    ..writeln(
      'Tracked: $totalTracked | Zero-ref: ${zeroAll.length} | Test-only: ${testOnly.length}',
    )
    ..writeln();

  out.writeln('=== Zero References (${zeroAll.length}) ===');
  for (final d in zeroAll) {
    final flags = <String>[
      if (d.isStatic && d.owner.isNotEmpty) 'static',
      if (d.isVisibleForTesting) '@visibleForTesting',
      if (!d.isExtensionMember && dynamicNames.contains(d.name))
        'maybe-dynamic',
    ];
    final suffix = flags.isEmpty ? '' : ' [${flags.join(', ')}]';
    out.writeln(
      '  ${d.filePath}:${d.line} (${d.kind}) ${d.displaySymbol}$suffix',
    );
  }

  if (includeTestOnly) {
    out.writeln();
    out.writeln('=== Test-Only References (${testOnly.length}) ===');
    for (final d in testOnly) {
      final flags = <String>[
        'testRefs=${testRefs[d.key] ?? 0}',
        if (d.isVisibleForTesting) '@visibleForTesting',
        if (!d.isExtensionMember && dynamicNames.contains(d.name))
          'maybe-dynamic',
      ];
      out.writeln(
        '  ${d.filePath}:${d.line} (${d.kind}) ${d.displaySymbol} [${flags.join(', ')}]',
      );
    }
  }

  return out.toString();
}

Future<void> main(List<String> args) async {
  final options = _CliOptions.parse(args);
  if (options.showHelp) {
    _printUsage();
    return;
  }

  final sw = Stopwatch()..start();
  final libPrefix = p.join(options.rootDir, 'lib') + p.separator;

  stderr.writeln('Initializing analyzer context at ${options.rootDir} ...');
  final collection = AnalysisContextCollection(
    includedPaths: [options.rootDir],
  );

  final libraryEntries = <(AnalysisSession session, String filePath)>[];
  var totalDartFiles = 0;
  var failedLibCount = 0;

  for (final context in collection.contexts) {
    final session = context.currentSession;
    final files =
        context.contextRoot
            .analyzedFiles()
            .where((f) => f.endsWith('.dart'))
            .where(
              (f) => _isIncludedAnalysisFile(
                p.relative(f, from: options.rootDir).replaceAll('\\', '/'),
              ),
            )
            .toList()
          ..sort();
    totalDartFiles += files.length;
    for (final filePath in files) {
      final fileRes = session.getFile(filePath);
      if (fileRes is! FileResult) {
        stderr.writeln('Cannot read $filePath (${fileRes.runtimeType})');
        failedLibCount++;
      } else if (!fileRes.isPart) {
        libraryEntries.add((session, filePath));
      }
    }
  }

  stderr.writeln(
    'Found $totalDartFiles dart files (${libraryEntries.length} libraries). Analyzing...',
  );

  final decls = <String, _DeclInfo>{};
  final prodRefs = <String, int>{};
  final testRefs = <String, int>{};
  final dynamicNames = <String>{};

  var resolvedLibCount = 0;
  var analyzedUnits = 0;

  for (final (session, libPath) in libraryEntries) {
    final res = await session.getResolvedLibrary(libPath);
    resolvedLibCount++;
    if (resolvedLibCount % 300 == 0) {
      stderr.writeln(
        '  Analyzed $resolvedLibCount / ${libraryEntries.length} libraries (${sw.elapsed.inSeconds}s, decls: ${decls.length})...',
      );
    }
    if (res is! ResolvedLibraryResult) {
      stderr.writeln('Cannot resolve $libPath (${res.runtimeType})');
      failedLibCount++;
      continue;
    }
    var hasErrors = false;
    for (final unit in res.units) {
      analyzedUnits++;
      final relPath = p
          .relative(unit.path, from: options.rootDir)
          .replaceAll('\\', '/');
      for (final diagnostic in unit.diagnostics) {
        if (diagnostic.severity != Severity.error) {
          continue;
        }
        hasErrors = true;
        final loc = unit.lineInfo.getLocation(diagnostic.offset);
        stderr.writeln(
          '$relPath:${loc.lineNumber}:${loc.columnNumber}: ${diagnostic.message}',
        );
      }
      unit.unit.accept(
        _UnitVisitor(
          unit: unit,
          relPath: relPath,
          libPrefix: libPrefix,
          collectDecls: _isTargetDeclarationFile(relPath, options.scopePrefix),
          isTest: _isTestPath(relPath),
          decls: decls,
          prodRefs: prodRefs,
          testRefs: testRefs,
          dynamicNames: dynamicNames,
        ),
      );
    }
    if (hasErrors) {
      failedLibCount++;
    }
  }

  if (failedLibCount > 0) {
    exitCode = 1;
    stderr.writeln('INCOMPLETE: Analysis failed. References may be missing.');
  }

  final zeroAll = <_DeclInfo>[];
  final testOnly = <_DeclInfo>[];

  for (final d in decls.values) {
    final pr = prodRefs[d.key] ?? 0;
    final tr = testRefs[d.key] ?? 0;
    if (pr == 0 && tr == 0) {
      zeroAll.add(d);
    } else if (pr == 0 && tr > 0) {
      testOnly.add(d);
    }
  }

  int compareDecl(_DeclInfo a, _DeclInfo b) {
    final fileCmp = a.filePath.compareTo(b.filePath);
    if (fileCmp != 0) {
      return fileCmp;
    }
    return a.line.compareTo(b.line);
  }

  zeroAll.sort(compareDecl);
  testOnly.sort(compareDecl);

  stderr.writeln(
    'Done in ${sw.elapsed.inSeconds}s. Units: $analyzedUnits, Tracked: ${decls.length}, Zero-ref: ${zeroAll.length}, Test-only: ${testOnly.length}, Failed libs: $failedLibCount.',
  );

  final String output;
  if (options.format == 'json') {
    final summary = {
      'complete': failedLibCount == 0,
      'elapsedSeconds': sw.elapsed.inSeconds,
      'analyzedUnits': analyzedUnits,
      'failedLibraries': failedLibCount,
      'totalTracked': decls.length,
      'zeroRefCount': zeroAll.length,
      'testOnlyCount': testOnly.length,
      'zeroRef': zeroAll
          .map(
            (d) => {
              'file': d.filePath,
              'line': d.line,
              'kind': d.kind,
              'owner': d.owner,
              'name': d.name,
              'isPrivate': d.isPrivate,
              'isStatic': d.isStatic,
              'isExtensionMember': d.isExtensionMember,
              'isVisibleForTesting': d.isVisibleForTesting,
              'maybeDynamic':
                  !d.isExtensionMember && dynamicNames.contains(d.name),
            },
          )
          .toList(),
      'testOnly': testOnly
          .map(
            (d) => {
              'file': d.filePath,
              'line': d.line,
              'kind': d.kind,
              'owner': d.owner,
              'name': d.name,
              'testRefs': testRefs[d.key] ?? 0,
              'isPrivate': d.isPrivate,
              'isStatic': d.isStatic,
              'isExtensionMember': d.isExtensionMember,
              'isVisibleForTesting': d.isVisibleForTesting,
              'maybeDynamic':
                  !d.isExtensionMember && dynamicNames.contains(d.name),
            },
          )
          .toList(),
    };
    output = const JsonEncoder.withIndent('  ').convert(summary);
  } else {
    output = _formatTextReport(
      elapsedSeconds: sw.elapsed.inSeconds,
      analyzedUnits: analyzedUnits,
      failedLibraries: failedLibCount,
      totalTracked: decls.length,
      zeroAll: zeroAll,
      testOnly: testOnly,
      testRefs: testRefs,
      dynamicNames: dynamicNames,
      includeTestOnly: options.includeTestOnly,
    );
  }

  if (options.outPath != null) {
    await File(options.outPath!).writeAsString(output);
    stderr.writeln('Report written to ${options.outPath}');
  } else {
    stdout.write(output);
  }
}
