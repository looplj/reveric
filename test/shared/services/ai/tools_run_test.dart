// 职责: 测试 Run 工具子命令的注册、路由、会话范围与旧专用工具下线行为。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/bundled_control_skills.dart
//   lib/shared/services/ai/subagents_run_command_handler.dart
//   lib/shared/logger/log_manager.dart

import 'dart:async';
import 'dart:convert';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/models/novel_agent_skill.dart';
import 'package:reveric/shared/services/agent_skill_file_store.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/async_read.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/video_tasks.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';
import 'package:reveric/shared/services/object_storage/service.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/image_library_service.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:logger/logger.dart' show Level;
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/agent/tool_result.dart';
import 'package:reveric/shared/agent/message.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/logger/log_manager.dart';
import 'package:reveric/shared/services/ai/files/attachments.dart';
import 'package:reveric/shared/services/ai/files/text_reader.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/tool_permission_gate.dart';
import 'package:reveric/shared/services/tool_permissions.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import '../../../helpers/tool_operation_wait.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/map_agent.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/ai/ffmpeg/filters.dart';
import 'package:reveric/shared/services/bundled_control_skills.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Windows PowerShell selection', () {
    const windowsSystem = r'D:\Windows';
    const programFiles = r'C:\Program Files';
    const installed = r'C:\Program Files\PowerShell\7\pwsh.exe';
    const bundled =
        r'D:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe';

    Future<String> resolve(
      Map<String, String> environment,
      Set<String> files,
    ) => resolveWindowsPowerShellExecutable(
      environment,
      windowsSystem: windowsSystem,
      fileExists: (path) async => files.contains(path),
    );

    test('prefers the first installed pwsh.exe on PATH', () async {
      const first = r'C:\Portable Tools\PowerShell\pwsh.exe';
      const second = r'C:\Other\pwsh.exe';
      expect(
        await resolve(
          {
            'PATH': r'relative;\local;"C:\Portable Tools\PowerShell";C:\Other',
            'ProgramFiles': programFiles,
          },
          {r'relative\pwsh.exe', r'\local\pwsh.exe', first, second, installed},
        ),
        first,
      );
    });

    test('finds the normal PowerShell 7 installation outside PATH', () async {
      expect(
        await resolve({'ProgramFiles': programFiles}, {installed}),
        installed,
      );
    });

    test('falls back to Windows PowerShell when pwsh.exe is absent', () async {
      expect(
        await resolve(
          {'PATH': r'C:\Other', 'ProgramFiles': programFiles},
          {bundled},
        ),
        bundled,
      );
    });
  });

  group('Run commands', () {
    late NovelContentDatabase db;
    late AppDatabase appDb;
    late AiToolManager toolManager;
    late List<String> prompts;
    late List<Map<String, dynamic>> agentSkillCommands;
    late List<Map<String, dynamic>> subagentCommands;
    late List<MapDesignDraft> mapDrafts;

    Future<void> initializeFileRoot(Directory root) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      await RevericPaths.initialize();
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    Future<File> writeLog(String content) async {
      final root = await Directory.systemTemp.createTemp('run-debug-log-');
      final manager = LogManager.instance;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      addTearDown(() async {
        await manager.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      });
      await manager.initialize(level: Level.off);
      // logger 初始化只把启动头排入 IOSink。等末尾空行落盘后再覆盖测试样本。
      final file = File(manager.logFilePath!);
      final elapsed = Stopwatch()..start();
      while (!await file.exists() ||
          !(await file.readAsString()).endsWith('\n\n')) {
        if (elapsed.elapsed > const Duration(seconds: 5)) {
          fail('Timed out waiting for the log header');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return file.writeAsString(content);
    }

    Future<Map<String, dynamic>> runDebugLog(Map<String, dynamic> options) =>
        toolManager.executeTool(
          name: 'Run',
          input: {'command': 'debug', 'subcommand': 'log', 'options': options},
        );

    test(
      'desktop shell waits for approval and stops commands on timeout or cancellation',
      () async {
        final root = await Directory.systemTemp.createTemp('shell-permission-');
        await initializeFileRoot(root);
        addTearDown(() => root.delete(recursive: true));
        final workdir = Directory('${root.path}/file_workspaces/work');
        await workdir.create(recursive: true);
        await File(
          '${workdir.path}/素材 示例.txt',
        ).writeAsString('source material');
        final marker = File('${workdir.path}/ran.txt');
        await appDb
            .into(appDb.novels)
            .insert(
              NovelsCompanion.insert(
                id: 'work',
                title: 'Work',
                description: '',
              ),
            );
        await appDb
            .into(appDb.aiChatSessions)
            .insert(
              AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
            );
        final broker = AiToolApprovalController();
        final permissions = ToolPermissionService(
          appDb,
          episodeExists: (_, _) async => false,
        );
        final registry = ToolOperationRegistry();
        final operations = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: registry,
          gate: () => ToolPermissionGate(permissions, broker),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        addTearDown(() {
          operations.dispose();
          registry.dispose();
          broker.dispose();
        });
        final manager = AiToolManager(
          NovelContentService(db),
          workingOverlayService: toolManager.workingOverlayService,
          workId: 'work',
          sessionId: 'owner',
          operationHost: ToolOperationHost(operations, media: false),
        )..registerAllTools();
        addTearDown(manager.dispose);
        final tool = Platform.isWindows ? 'PowerShell' : 'Bash';
        final otherTool = Platform.isWindows ? 'Bash' : 'PowerShell';
        expect(manager.allToolNames(), contains(tool));
        expect(manager.allToolNames(), isNot(contains(otherTool)));
        final command = Platform.isWindows
            ? "Get-Content -Raw -Encoding UTF8 -LiteralPath '素材 示例.txt'; [Console]::Error.Write('diagnostic'); Set-Content -LiteralPath 'ran.txt' -Value 'ran'"
            : "cat -- '素材 示例.txt'; printf diagnostic >&2; printf ran > ran.txt";
        Future<Map<String, dynamic>> execute(
          String command,
          String callId, {
          String? cwd,
          int? timeout,
          AgentCancellationToken? cancellation,
        }) => manager.executeTool(
          name: tool,
          callId: callId,
          context: ToolExecutionContext(
            sessionId: 'owner',
            sourceSessionId: 'owner',
            sourceTurnId: 'turn',
            cancellationToken: cancellation,
          ),
          input: {'command': command, 'workdir': ?cwd, 'timeout': ?timeout},
        );

        final rejectedRequest = broker.stream.firstWhere(
          (rows) => rows.isNotEmpty,
        );
        final rejected = execute(command, 'rejected');
        final request = (await rejectedRequest).single;
        expect(request.action, shellExecutePermission);
        expect(request.targetPath, await workdir.resolveSymbolicLinks());
        expect(request.arguments['command'], command);
        expect(await marker.exists(), false);
        await broker.resolve(request, allow: false);
        expect((await rejected)['error_code'], 'permission_denied');
        expect(await marker.exists(), false);

        final allowedRequest = broker.stream.firstWhere(
          (rows) => rows.isNotEmpty,
        );
        final allowed = execute(command, 'allowed');
        await broker.resolve((await allowedRequest).single, allow: true);
        final response = await allowed;
        expect(response['status'], 'completed', reason: '$response');
        final result = response['result'] as Map;
        expect(result['exit_code'], 0);
        expect((result['stdout'] as String).trim(), 'source material');
        expect(result['stderr'], 'diagnostic');
        expect(await marker.exists(), true);

        final skills = AgentSkillFileStore(() async => root);
        await skills.migrateLegacy(appDb);
        final installed = await skills.save(
          const NovelAgentSkillModel(
            id: 'shell_skill',
            sourceKind: AgentSkillSourceKind.novelLocal,
            name: 'shell-skill',
            description: 'read an asset',
            prompt: 'Run the script in scripts/',
          ),
          files: {
            'assets/value.txt': utf8.encode('from a skill asset'),
            if (Platform.isWindows)
              'scripts/read.cmd': utf8.encode(r'@type assets\value.txt')
            else
              'scripts/read.sh': utf8.encode("cat -- assets/value.txt"),
          },
        );
        final skillRequest = broker.stream.firstWhere(
          (rows) => rows.isNotEmpty,
        );
        final skillProcess = execute(
          Platform.isWindows
              ? r'cmd.exe /d /c scripts\read.cmd'
              : 'bash scripts/read.sh',
          'installed-skill',
          cwd: installed.skillRoot!,
        );
        final skillApproval = (await skillRequest).single;
        expect(
          skillApproval.targetPath,
          await Directory(installed.skillRoot!).resolveSymbolicLinks(),
        );
        await broker.resolve(skillApproval, allow: true);
        final skillResult = (await skillProcess)['result'] as Map;
        expect(skillResult['exit_code'], 0);
        expect((skillResult['stdout'] as String).trim(), 'from a skill asset');

        if (Platform.isMacOS || Platform.isLinux) {
          final outside = await Directory('${root.path}/outside').create();
          final other = await Directory('${root.path}/other').create();
          final link = await Link(
            '${workdir.path}/linked',
          ).create(outside.path);
          final resolved = await outside.resolveSymbolicLinks();

          final linkedRequest = broker.stream.firstWhere(
            (rows) => rows.isNotEmpty,
          );
          final linked = execute('pwd -P', 'linked-cwd', cwd: 'linked');
          final linkedApproval = (await linkedRequest).single;
          await broker.resolve(linkedApproval, allow: true);
          final linkedResult = await linked;
          expect(linkedResult['status'], 'completed', reason: '$linkedResult');
          expect(
            ((linkedResult['result'] as Map)['stdout'] as String).trim(),
            resolved,
          );
          expect(linkedApproval.targetPath, resolved);

          final changedRequest = broker.stream.firstWhere(
            (rows) => rows.isNotEmpty,
          );
          final changed = execute(
            'printf ran > changed-cwd.txt',
            'changed-cwd',
            cwd: link.path,
          );
          final changedApproval = (await changedRequest).single;
          expect(changedApproval.targetPath, resolved);
          await link.update(other.path);
          await broker.resolve(changedApproval, allow: true);
          expect((await changed)['error_code'], 'conflict');
          expect(await File('${outside.path}/changed-cwd.txt').exists(), false);
          expect(await File('${other.path}/changed-cwd.txt').exists(), false);
        }

        await permissions.setRule(
          shellExecutePermission,
          const ToolPermissionScope.global(),
          ToolPermissionDecision.allow,
        );
        final noMatch = await execute(
          Platform.isWindows
              ? "Write-Output 'checked'; [Console]::Error.Write('diagnostic'); exit 1"
              : "printf checked; printf diagnostic >&2; grep -q -- 'never matches' '素材 示例.txt'",
          'nonzero-exit',
        );
        expect(noMatch['ok'], true, reason: '$noMatch');
        expect(noMatch['status'], 'completed');
        final noMatchResult = noMatch['result'] as Map;
        expect(noMatchResult['ok'], true);
        expect(noMatchResult['exit_code'], 1);
        expect((noMatchResult['stdout'] as String).trim(), 'checked');
        expect(noMatchResult['stderr'], 'diagnostic');
        for (final result in [noMatch, noMatchResult]) {
          expect(result, isNot(contains('error')));
          expect(result, isNot(contains('error_code')));
        }

        Future<bool> workerIsRunning(int pid) async {
          if (Platform.isWindows) {
            final tasks = await Process.run('tasklist.exe', [
              '/FI',
              'PID eq $pid',
              '/FO',
              'CSV',
              '/NH',
            ]);
            expect(tasks.exitCode, 0, reason: '${tasks.stderr}');
            return (tasks.stdout as String).contains(',"$pid",');
          }
          final status = await Process.run('ps', ['-o', 'stat=', '-p', '$pid']);
          return status.exitCode == 0 &&
              !(status.stdout as String).trimLeft().startsWith('Z');
        }

        Future<void> expectWorkerStopped(File pidFile) async {
          final pid = int.parse((await pidFile.readAsString()).trim());
          final deadline = DateTime.now().add(const Duration(seconds: 2));
          var alive = await workerIsRunning(pid);
          while (alive && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            alive = await workerIsRunning(pid);
          }
          if (alive) {
            Process.killPid(pid, ProcessSignal.sigkill);
          }
          expect(alive, false, reason: 'Shell worker $pid is still running');
        }

        const windowsWorker = r'''
$worker = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList '-NoProfile -NonInteractive -Command Start-Sleep -Seconds 30' -NoNewWindow -PassThru
''';
        if (Platform.isWindows) {
          final dollarInput = await execute(
            r"$input = 'from-dollar-input'; Write-Output $input",
            'dollar-input',
          );
          expect(dollarInput['status'], 'completed', reason: '$dollarInput');
          expect((dollarInput['result'] as Map)['exit_code'], 0);
          expect(
            ((dollarInput['result'] as Map)['stdout'] as String).trim(),
            'from-dollar-input',
          );

          final parseError = await execute(
            r'Write-Output "unterminated',
            'parse-error',
          );
          expect(parseError['status'], 'completed', reason: '$parseError');
          expect(
            (parseError['result'] as Map)['exit_code'],
            isNot(anyOf(isNull, 0)),
          );
          expect((parseError['result'] as Map)['stderr'], isNotEmpty);

          final nativeFailure = await execute(
            r'& "$env:SystemRoot\System32\cmd.exe" /d /c exit 37',
            'nonzero-native-exit',
          );
          expect((nativeFailure['result'] as Map)['exit_code'], 1);

          final parentExited = await execute(
            "$windowsWorker\nSet-Content -LiteralPath 'parent-exited.pid' -Value \$worker.Id\nexit 0",
            'parent-exited',
            timeout: 5000,
          );
          await expectWorkerStopped(File('${workdir.path}/parent-exited.pid'));
          expect(parentExited['status'], 'completed', reason: '$parentExited');
          expect((parentExited['result'] as Map)['exit_code'], 0);
        }

        final timedOut = await execute(
          Platform.isWindows
              ? "$windowsWorker\nSet-Content -LiteralPath 'timed-out.pid' -Value \$worker.Id\nStart-Sleep -Seconds 30"
              : r'''
# Suspend the launcher so it cannot run a signal trap.
kill -STOP "$PPID"
bash -c 'printf "%s\n" "$$" > timed-out.pid; exec sleep 20' | cat
''',
          'timed-out',
          timeout: Platform.isWindows ? 4000 : 1000,
        );
        expect(timedOut['ok'], false, reason: '$timedOut');
        expect(timedOut['status'], 'failed');
        expect(timedOut['error_code'], 'deadline_exceeded');
        expect((timedOut['result'] as Map)['timed_out'], true);
        await expectWorkerStopped(File('${workdir.path}/timed-out.pid'));
        expect(
          (timedOut['result'] as Map)['exit_code'],
          isNot(anyOf(isNull, 0)),
        );

        final immediateTimeout = await execute(
          Platform.isWindows ? 'Start-Sleep -Seconds 20' : 'sleep 20',
          'immediate-timeout',
          timeout: 1,
        );
        expect(immediateTimeout['ok'], false, reason: '$immediateTimeout');
        expect(immediateTimeout['status'], 'failed');
        expect(immediateTimeout['error_code'], 'deadline_exceeded');
        expect((immediateTimeout['result'] as Map)['timed_out'], true);
        expect(
          (immediateTimeout['result'] as Map)['exit_code'],
          isNot(anyOf(isNull, 0)),
        );

        final cancellation = AgentCancellationController();
        final running = execute(
          Platform.isWindows
              ? "$windowsWorker\nSet-Content -LiteralPath 'started.txt' -Value \$worker.Id\nStart-Sleep -Seconds 30"
              : r'''bash -c 'printf "%s\n" "$$" > started.txt; exec sleep 20' | cat''',
          'cancelled',
          cancellation: cancellation.token,
        );
        final started = File('${workdir.path}/started.txt');
        final deadline = DateTime.now().add(const Duration(seconds: 8));
        Future<bool> hasStarted() async =>
            await started.exists() && await started.length() > 0;
        while (!await hasStarted() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        cancellation.cancel();
        expect(await hasStarted(), true);
        final cancelled = await running.timeout(const Duration(seconds: 5));
        expect(cancelled['ok'], false);
        expect(cancelled['status'], 'cancelled');
        expect(cancelled['error_code'], 'cancelled');
        expect(
          (cancelled['result'] as Map)['exit_code'],
          isNot(anyOf(isNull, 0)),
        );
        await expectWorkerStopped(started);
      },
      skip: !(Platform.isMacOS || Platform.isLinux || Platform.isWindows),
    );

    test(
      'videos frames validates input and obeys files.read permission',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'frames-permission-',
        );
        await initializeFileRoot(root);
        addTearDown(() => root.delete(recursive: true));
        final source = File('${root.path}/input.mp4');
        await source.writeAsBytes([1]);
        final broker = AiToolApprovalController();
        addTearDown(broker.dispose);
        final permissions = ToolPermissionService(
          appDb,
          episodeExists: (_, _) async => false,
        );
        await permissions.setRule(
          'files.read',
          const ToolPermissionScope.global(),
          ToolPermissionDecision.deny,
        );
        final registry = ToolOperationRegistry();
        addTearDown(registry.dispose);
        final manager = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: registry,
          gate: () => ToolPermissionGate(permissions, broker, enabled: true),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        addTearDown(manager.dispose);
        await appDb
            .into(appDb.novels)
            .insert(
              NovelsCompanion.insert(
                id: 'work',
                title: 'Work',
                description: '',
              ),
            );
        await appDb
            .into(appDb.aiChatSessions)
            .insert(
              AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
            );
        toolManager = AiToolManager(
          NovelContentService(db),
          workingOverlayService: toolManager.workingOverlayService,
          workId: 'work',
          sessionId: 'owner',
          supportsImageInput: true,
          supportsAudioInput: true,
          operationHost: ToolOperationHost(manager),
        )..registerAllTools();
        final context = ToolExecutionContext(
          sessionId: 'owner',
          sourceTurnId: 'turn',
        );
        final missingAsset = await toolManager.executeTool(
          name: 'Run',
          context: context,
          input: {
            'command': 'videos',
            'subcommand': 'inspect_track',
            'options': {'track_id': 'test'},
          },
        );
        expect(missingAsset.toString(), contains('Tracking requires asset_id'));
        Future<Map<String, dynamic>> frames(Map<String, dynamic> options) =>
            toolManager.executeTool(
              name: 'Run',
              context: context,
              callId: 'frames',
              input: {
                'command': 'videos',
                'subcommand': 'frames',
                'options': options,
              },
            );
        final options = {
          'path': source.path,
          'timestamps_ms': [0, 100],
        };
        for (final invalid in [
          {...options, 'timestamps_ms': []},
          {
            ...options,
            'timestamps_ms': [0.1],
          },
          {...options, 'path': 'https://example.com/video.mp4'},
          {...options, 'args': []},
          {...options, 'request_id': 'old-request'},
        ]) {
          expect((await frames(invalid))['ok'], false);
        }
        for (final (group, action) in [
          ('assets', 'view-image'),
          ('files', 'view-image'),
          ('files', 'read-audio-metadata'),
          ('files', 'read-video-metadata'),
          ('ffmpeg', 'frames'),
          for (final group in ['ffmpeg', 'assets'])
            for (final op in [
              'inspect_audio',
              'visualize_audio',
              'listen_audio',
            ])
              (group, op),
        ]) {
          expect(toolManager.runCommandActions[group], isNot(contains(action)));
          final removed = await toolManager.executeTool(
            name: 'Run',
            context: context,
            input: {'command': group, 'subcommand': action, 'options': options},
          );
          expect(removed['ok'], false, reason: '$group $action');
        }
        for (final group in ['images', 'audios', 'videos']) {
          for (final input in [
            <String, dynamic>{},
            {'path': source.path, 'asset_id': 'id'},
            {'asset_id': ''},
            {'id': 'id', 'asset_id': 'another'},
          ]) {
            final invalid = await toolManager.executeTool(
              name: 'Run',
              context: context,
              input: {
                'command': group,
                'subcommand': 'inspect',
                'options': input,
              },
            );
            expect(
              invalid['error_code'],
              'invalid_argument',
              reason: '$group $invalid',
            );
          }
        }
        final denied = await frames(options);
        expect(denied['error_code'], 'permission_denied', reason: '$denied');
        expect(denied['kind'], 'videos.frames');
        for (final (group, action) in [
          ('audios', 'inspect'),
          ('audios', 'visualize'),
          ('audios', 'listen'),
          ('videos', 'inspect'),
          ('videos', 'visualize'),
          ('videos', 'watch'),
        ]) {
          final deniedMedia = await toolManager.executeTool(
            name: 'Run',
            context: context,
            callId: action,
            input: {
              'command': group,
              'subcommand': action,
              'options': {'path': source.path, 'start_ms': 0, 'end_ms': 100},
            },
          );
          expect(
            deniedMedia['error_code'],
            'permission_denied',
            reason: '$deniedMedia',
          );
          expect(deniedMedia['kind'], '$group.$action');
        }
        final subtitle = File('${root.path}/caption.srt');
        await subtitle.writeAsString(
          '1\n00:00:00,000 --> 00:00:01,000\nCaption\n',
        );
        final deniedProcessing = await _settled(
          manager,
          context,
          toolManager.executeTool(
            name: 'Run',
            context: context,
            callId: 'process',
            input: {
              'command': 'ffmpeg',
              'subcommand': 'execute',
              'options': {
                'args': [
                  '-i',
                  source.path,
                  '-vf',
                  'subtitles=${subtitle.path}',
                  'videos/out.mp4',
                ],
              },
            },
          ),
        );
        expect(deniedProcessing['error_code'], 'permission_denied');
        expect(deniedProcessing['kind'], 'ffmpeg.execute');
        final next = await frames(options);
        expect(next['error_code'], 'permission_denied');
        expect(next['run_id'], isNot(denied['run_id']));
        await source.delete();
        expect((await frames(options))['ok'], false);
        const missing = 'videos/video_asset_generation_missing.mp4';
        for (final subcommand in ['frames', 'execute']) {
          final failure = await _settled(
            manager,
            context,
            toolManager.executeTool(
              name: 'Run',
              context: context,
              callId: 'missing-$subcommand',
              input: {
                'command': subcommand == 'frames' ? 'videos' : 'ffmpeg',
                'subcommand': subcommand,
                'options': {
                  if (subcommand == 'frames') ...{
                    'path': missing,
                    'timestamps_ms': [0],
                  } else
                    'args': [
                      '-i',
                      missing,
                      '-af',
                      'volumedetect',
                      '-f',
                      'null',
                      '-',
                    ],
                },
              },
            ),
          );
          expect(failure['ok'], false);
          expect(failure['error_code'], 'file_unavailable');
          expect(failure['error'], contains(missing));
          expect(failure['error'], contains('File is unavailable'));
          expect(failure['hint'], contains('Run files list'));
          final saved = manager.read(failure['run_id'] as String, context);
          expect(saved['result']['error'], failure['error']);
          expect(saved['result']['hint'], contains('Run files list'));
        }
      },
    );

    for (final changedDependency in ['sequence', 'concat']) {
      test(
        'ffmpeg approval stays compact and verifies hidden $changedDependency files',
        () async {
          final root = await Directory.systemTemp.createTemp(
            'ffmpeg-approval-',
          );
          await initializeFileRoot(root);
          addTearDown(() => root.delete(recursive: true));
          final frames = await Directory('${root.path}/frames').create();
          for (var i = 1; i <= 128; i++) {
            await File('${frames.path}/frame-$i.png').writeAsBytes([1]);
          }
          final clips = <File>[];
          for (var i = 0; i < 10; i++) {
            final directory = await Directory('${root.path}/clip-$i').create();
            clips.add(
              await File('${directory.path}/input.mp4').writeAsBytes([1]),
            );
          }
          final list = await File('${root.path}/list.txt').writeAsString(
            [
              for (var i = 0; i < 10; i++) "file 'clip-$i/input.mp4'",
            ].join('\n'),
          );
          final font = await File('${root.path}/font.ttf').writeAsBytes([1]);
          final subtitle = await File('${root.path}/sub.srt').writeAsBytes([1]);
          final attachment = await File(
            '${root.path}/${List.filled(180, 'x').join()}.bin',
          ).writeAsBytes([1]);
          final pattern = '${frames.path}/frame-%d.png';
          final broker = AiToolApprovalController();
          addTearDown(broker.dispose);
          final registry = ToolOperationRegistry();
          addTearDown(registry.dispose);
          final operations = ToolOperationManager(
            ownerSessionId: 'owner',
            registry: registry,
            gate: () => ToolPermissionGate(
              ToolPermissionService(
                appDb,
                episodeExists: (_, _) async => false,
              ),
              broker,
              enabled: true,
            ),
            onChanged: (_) {},
            onRecord: (_) {},
          );
          addTearDown(operations.dispose);
          await appDb
              .into(appDb.novels)
              .insert(
                NovelsCompanion.insert(
                  id: 'work',
                  title: 'Work',
                  description: '',
                ),
              );
          await appDb
              .into(appDb.aiChatSessions)
              .insert(
                AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
              );
          toolManager = AiToolManager(
            NovelContentService(db),
            workingOverlayService: toolManager.workingOverlayService,
            workId: 'work',
            sessionId: 'owner',
            operationHost: ToolOperationHost(operations),
          )..registerAllTools();
          final args = [
            '-i',
            pattern,
            '-f',
            'concat',
            '-i',
            list.path,
            '-vf',
            'drawtext=fontfile=${ffmpegFilterValue(font.path)},subtitles=${ffmpegFilterValue(subtitle.path)}',
            '-attach',
            attachment.path,
            'videos/out.mkv',
          ];
          final waiting = broker.stream.firstWhere(
            (requests) => requests.isNotEmpty,
          );
          final processContext = ToolExecutionContext(
            sessionId: 'owner',
            sourceTurnId: 'turn',
          );
          final pending = _settled(
            operations,
            processContext,
            toolManager.executeTool(
              name: 'Run',
              callId: 'process',
              context: processContext,
              input: {
                'command': 'ffmpeg',
                'subcommand': 'execute',
                'options': {'args': args},
              },
            ),
          );
          final request = (await Future.any([
            waiting,
            pending.then(
              (result) => throw StateError('Exited before approval: $result'),
            ),
          ]).timeout(const Duration(seconds: 10))).single;
          expect(
            request.arguments['inputs'],
            unorderedEquals([
              pattern,
              list.path,
              font.path,
              subtitle.path,
              attachment.path,
            ]),
          );
          expect(request.arguments['input_count'], 5);
          expect(request.arguments['args'], args);
          expect(request.targetLabel, contains('frame-%d.png'));
          expect(request.targetLabel, isNot(contains('frame-128.png')));
          final nextApproval = broker.stream.firstWhere(
            (requests) =>
                requests.isNotEmpty && !identical(requests.single, request),
          );
          await broker.resolve(request, allow: true);
          final childrenRequest = (await nextApproval).single;
          expect(
            childrenRequest.arguments['inputs'],
            unorderedEquals(
              await Future.wait(
                clips.map((file) => file.resolveSymbolicLinks()),
              ),
            ),
          );
          expect(childrenRequest.arguments['input_count'], 10);
          final changed = changedDependency == 'sequence'
              ? File('${frames.path}/frame-128.png')
              : clips.last;
          await changed.writeAsBytes([1, 2]);
          await broker.resolve(childrenRequest, allow: true);
          final result = await pending;
          expect(result['error_code'], 'conflict', reason: '$result');
        },
      );
    }

    for (final subcommand in ['execute', 'probe']) {
      test('Run ffmpeg $subcommand rejects removed request_id', () async {
        final manager = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: ToolOperationRegistry(),
          gate: () => throw StateError('No execution expected'),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        addTearDown(manager.dispose);
        addTearDown(manager.registry.dispose);
        toolManager.operationHost = ToolOperationHost(manager);
        final result = await toolManager.executeTool(
          name: 'Run',
          callId: 'removed-option',
          context: ToolExecutionContext(
            sessionId: 'owner',
            sourceTurnId: 'turn',
          ),
          input: {
            'command': 'ffmpeg',
            'subcommand': subcommand,
            'options': {'request_id': 'old-request'},
          },
        );
        expect(result['ok'], false);
        expect(result.toString(), contains('Unsupported FFmpeg option'));
        expect(manager.state.runs, isEmpty);
      });
    }

    test(
      'Run operations validates options and controls the registered run',
      () async {
        final broker = AiToolApprovalController();
        final operations = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: ToolOperationRegistry(),
          gate: () => ToolPermissionGate(
            ToolPermissionService(appDb, episodeExists: (_, _) async => false),
            broker,
            enabled: true,
          ),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        toolManager.operationHost = ToolOperationHost(operations);
        final context = ToolExecutionContext(
          sessionId: 'owner',
          sourceTurnId: 'turn',
        );
        final finish = Completer<Map<String, dynamic>>();
        final receipt = await operations.start(
          context: context,
          callId: 'operation',
          workId: 'work',
          kind: 'editing.preview',
          targetPath: '/editings/one',
          toolName: 'Run',
          background: true,
          execute: (_) => finish.future,
          verifyTarget: () async {},
        );
        final id = receipt['run_id'];
        Future<Map<String, dynamic>> run(
          String action,
          Map<String, dynamic> options, {
          ToolExecutionContext? caller,
        }) => toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'operations',
            'subcommand': action,
            'options': options,
          },
          context: caller ?? context,
        );
        expect((await run('list', {}))['entries'], hasLength(1));
        expect(
          (await run('wait', {'run_id': id, 'timeout_ms': 1}))['timed_out'],
          true,
        );
        expect((await run('read', {'run_id': id}))['status'], 'running');
        expect(
          (await run('list', {'limit': 201}))['error_code'],
          'invalid_argument',
        );
        expect(
          (await run('list', {'status': 'invented'}))['error_code'],
          'invalid_argument',
        );
        expect(
          (await run(
            'read',
            {'run_id': id},
            caller: ToolExecutionContext(
              sessionId: 'other',
              sourceSessionId: 'owner',
            ),
          ))['error_code'],
          'permission_denied',
        );
        expect((await run('cancel', {'run_id': id}))['status'], 'cancelling');
        finish.complete({'ok': false, 'cancelled': true});
        expect((await run('wait', {'run_id': id}))['status'], 'cancelled');
        expect((await run('cancel', {'run_id': id}))['accepted'], false);

        final script = ToolExecutionContext(
          sessionId: 'owner',
          sourceTurnId: 'turn',
          parentToolCallId: 'script',
        );
        for (final (command, type, filename) in [
          ('editing.listen_audio', 'audio', 'sample.wav'),
          ('editing.visualize_audio', 'image', 'chart.jpg'),
          ('audios.listen', 'audio', 'sample.wav'),
          ('audios.visualize', 'image', 'chart.jpg'),
          ('videos.watch', 'image', 'frames.jpg'),
          ('videos.visualize', 'image', 'frames.jpg'),
          ('images.view', 'image', 'view.jpg'),
        ]) {
          final completed = await operations.start(
            context: context,
            callId: command,
            workId: 'work',
            kind: command,
            targetPath: '/editings/one',
            toolName: 'Run',
            background: false,
            execute: (_) async => {
              'ok': true,
              'content_format': 'session_files_v1',
              'attachments': [
                {
                  'type': type,
                  'file_path': 'sessions/owner/$filename',
                  'snapshot_path':
                      'file_workspaces/work/sessions/owner/$filename',
                  'mime_type': type == 'audio' ? 'audio/wav' : 'image/jpeg',
                  'duration_ms': 1000,
                },
              ],
            },
            verifyTarget: () async {},
          );
          final options = {'run_id': completed['run_id']};
          for (final caller in [context, script]) {
            final receipt = await run('cancel', options, caller: caller);
            expect(receipt, {...completed, 'accepted': false});
            expect(receipt, isNot(isA<StructuredToolResult>()));
            final replay = await assembleToolResultContent(
              jsonDecode(jsonEncode(receipt)),
            );
            expect(replay.single, isA<TextBlock>());
          }
          for (final action in ['read', 'wait']) {
            final replay = await run(action, options);
            expect(replay['error_code'], 'unsupported', reason: '$replay');
            expect(replay['hint'], contains('inspect'));
            final nested = await run(action, options, caller: script);
            expect(
              nested['error_code'],
              'permission_denied',
              reason: '$nested',
            );
          }
        }
        operations.dispose();
        broker.dispose();
      },
    );

    test(
      'Run themes preserves structured color patches and revisions',
      () async {
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'themes',
            'subcommand': 'update',
            'options': {
              'id': 'theme-1',
              'revision': 2,
              'lightOverrides': {'accent': '#245C42', 'border': null},
            },
          },
        );
        expect(result['ok'], isTrue);
        expect(result['received'], {
          'action': 'update',
          'id': 'theme-1',
          'revision': 2,
          'lightOverrides': {'accent': '#245C42', 'border': null},
        });
      },
    );

    setUp(() {
      db = NovelContentDatabase.forTest(NativeDatabase.memory());
      appDb = AppDatabase.forTest(NativeDatabase.memory());
      final contentService = NovelContentService(db);
      prompts = <String>[];
      agentSkillCommands = <Map<String, dynamic>>[];
      subagentCommands = <Map<String, dynamic>>[];
      mapDrafts = <MapDesignDraft>[];
      toolManager =
          AiToolManager(
              contentService,
              workingOverlayService: WorkingOverlayService(
                db,
                contentService,
                novelWriteService: buildNovelWriteService(appDb),
                readNovel: appDb.novelDao.get,
              ),
              imageGenerationCallback:
                  (prompt, {model, size, quality, complexity, options}) async {
                    prompts.add('${options?.preferredRatio ?? size}:$prompt');
                    return AiImageGenerationResult(
                      localFilePath: '/tmp/${size ?? 'unknown'}.png',
                    );
                  },
              agentSkillsCommandCallback: (command) async {
                agentSkillCommands.add(command);
                return {'ok': true, 'received': command};
              },
              themesCommandCallback: (command) async => {
                'ok': true,
                'received': command,
              },
              subagentsCommandCallback: (command) async {
                subagentCommands.add(command);
                if (command['action'] == 'delete' &&
                    !command.containsKey('confirm')) {
                  return {
                    'ok': false,
                    'error': 'subagents delete requires confirmation',
                    'error_code': 'confirmation_required',
                  };
                }
                return {'ok': true, 'received': command};
              },
            )
            ..mapDraftCommandCallback = (draft) async {
              mapDrafts.add(draft);
              return {
                'ok': true,
                'content': 'Map design draft is ready for review.',
              };
            }
            ..registerAllTools();
    });

    tearDown(() async {
      await db.close();
      await appDb.close();
    });

    test(
      'Run files waits for approval and returns a persistent text snapshot',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'files_dispatch_',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => directory.path,
        );
        await RevericPaths.initialize();
        addTearDown(() async {
          messenger.setMockMethodCallHandler(channel, null);
          await directory.delete(recursive: true);
        });
        await appDb
            .into(appDb.novels)
            .insert(
              NovelsCompanion.insert(
                id: 'work',
                title: 'Work',
                description: '',
              ),
            );
        await appDb
            .into(appDb.aiChatSessions)
            .insert(
              AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
            );
        final broker = AiToolApprovalController();
        final operations = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: ToolOperationRegistry(),
          gate: () => ToolPermissionGate(
            ToolPermissionService(appDb, episodeExists: (_, _) async => false),
            broker,
            enabled: true,
          ),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        addTearDown(() {
          operations.dispose();
          broker.dispose();
        });
        final manager = AiToolManager(
          NovelContentService(db),
          workingOverlayService: toolManager.workingOverlayService,
          workId: 'work',
          sessionId: 'owner',
          operationHost: ToolOperationHost(operations),
        )..registerAllTools();
        final source = File('${directory.path}/source.txt');
        await source.writeAsString('saved original');
        final approval = broker.stream.firstWhere((rows) => rows.isNotEmpty);
        final pending = manager.executeTool(
          name: 'Run',
          callId: 'read-call',
          context: ToolExecutionContext(
            sessionId: 'owner',
            sourceSessionId: 'owner',
            sourceTurnId: 'turn',
          ),
          input: {
            'command': 'files',
            'subcommand': 'read-text',
            'options': {'path': source.path},
          },
        );
        final requests = await approval;
        expect(
          await Directory(
            '${directory.path}/file_workspaces/work/sessions',
          ).exists(),
          isFalse,
        );
        expect(requests.single.callId, 'read-call');
        await broker.resolve(requests.single, allow: true);
        final result = await pending;
        expect(result['status'], 'completed');
        expect(result['result']['content'], 'saved original');
        expect(result['result'], isNot(contains('text')));
        expect(result['result'], isNot(contains('attachments')));
        expect(result['run_id'], isNotEmpty);
        final path = (result['result'] as Map)['snapshot_path'] as String;
        expect(
          (result['result'] as Map)['file_path'],
          startsWith('sessions/owner/'),
        );
        await source.delete();
        expect(
          await File('${directory.path}/$path').readAsString(),
          'saved original',
        );
      },
    );

    for (final decision in ['allow', 'deny', 'changed']) {
      test(
        'Run files list and remove keep read permission separate: $decision',
        () async {
          final root = await Directory.systemTemp.createTemp(
            'files-management-route-',
          );
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          const channel = MethodChannel('plugins.flutter.io/path_provider');
          messenger.setMockMethodCallHandler(channel, (_) async => root.path);
          await RevericPaths.initialize();
          addTearDown(() async {
            messenger.setMockMethodCallHandler(channel, null);
            await root.delete(recursive: true);
          });
          await appDb
              .into(appDb.novels)
              .insert(
                NovelsCompanion.insert(
                  id: 'work',
                  title: 'Work',
                  description: '',
                ),
              );
          await appDb
              .into(appDb.aiChatSessions)
              .insert(
                AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'),
              );
          final permissions = ToolPermissionService(
            appDb,
            episodeExists: (_, _) async => false,
          );
          await permissions.setRule(
            'files.read',
            const ToolPermissionScope.global(),
            ToolPermissionDecision.deny,
          );
          final broker = AiToolApprovalController();
          final operations = ToolOperationManager(
            ownerSessionId: 'owner',
            registry: ToolOperationRegistry(),
            gate: () => ToolPermissionGate(permissions, broker, enabled: true),
            onChanged: (_) {},
            onRecord: (_) {},
          );
          addTearDown(() {
            operations.dispose();
            broker.dispose();
          });
          final manager = AiToolManager(
            NovelContentService(db),
            workingOverlayService: toolManager.workingOverlayService,
            workId: 'work',
            sessionId: 'owner',
            operationHost: ToolOperationHost(operations, media: false),
          )..registerAllTools();
          await Directory(
            '${root.path}/file_workspaces/work/media',
          ).create(recursive: true);
          final selected = await File(
            '${root.path}/file_workspaces/work/media/failed-1.mp4',
          ).writeAsString('partial');
          final kept = await File(
            '${root.path}/file_workspaces/work/media/keep.mp4',
          ).writeAsString('keep');
          Future<Map<String, dynamic>> run(
            String action, {
            String path = 'media/failed-*.mp4',
          }) => manager.executeTool(
            name: 'Run',
            callId: 'files-$action',
            context: ToolExecutionContext(
              sessionId: 'owner',
              sourceSessionId: 'owner',
              sourceTurnId: 'turn',
            ),
            input: {
              'command': 'files',
              'subcommand': action,
              'options': {'path': path},
            },
          );
          final nothing = await manager.executeTool(
            name: 'Run',
            callId: 'files-none',
            context: ToolExecutionContext(
              sessionId: 'owner',
              sourceSessionId: 'owner',
              sourceTurnId: 'turn',
            ),
            input: {
              'command': 'files',
              'subcommand': 'remove',
              'options': {'path': 'media/missing-*.mp4'},
            },
          );
          expect(nothing['matched_count'], 0);
          expect(nothing['removed'], isEmpty);
          expect(broker.pending, isEmpty);
          final listed = await run('list');
          expect(listed['status'], 'completed');
          expect(listed['result']['entries'][0]['path'], 'media/failed-1.mp4');
          expect(broker.pending, isEmpty);
          await File(
            '${root.path}/file_workspaces/work/media/note.txt',
          ).writeAsString('local read\nsecond line');
          final localRead = await run('read-text', path: 'media/note.txt');
          expect(localRead['status'], 'completed');
          expect(localRead['result']['content'], 'local read\nsecond line');
          final localGrep = await manager.executeTool(
            name: 'Run',
            callId: 'files-grep-local',
            context: ToolExecutionContext(
              sessionId: 'owner',
              sourceSessionId: 'owner',
              sourceTurnId: 'turn',
            ),
            input: {
              'command': 'files',
              'subcommand': 'grep',
              'options': {'path': 'media/note.txt', 'pattern': 'second'},
            },
          );
          expect(localGrep['status'], 'completed');
          expect(localGrep['result']['matched_count'], 1);
          expect(localGrep['result']['entries'][0]['offset'], 1);
          final absoluteRead = await run('read-text', path: kept.path);
          expect(absoluteRead['error_code'], 'permission_denied');
          final absoluteGrep = await manager.executeTool(
            name: 'Run',
            callId: 'files-grep-abs',
            context: ToolExecutionContext(
              sessionId: 'owner',
              sourceSessionId: 'owner',
              sourceTurnId: 'turn',
            ),
            input: {
              'command': 'files',
              'subcommand': 'grep',
              'options': {'path': kept.path, 'pattern': 'keep'},
            },
          );
          expect(absoluteGrep['error_code'], 'permission_denied');
          final absoluteList = await run('list', path: kept.parent.path);
          expect(absoluteList['error_code'], 'permission_denied');
          expect(broker.pending, isEmpty);
          final approval = broker.stream.firstWhere((rows) => rows.isNotEmpty);
          final pending = run('remove');
          final request = (await approval).single;
          expect(request.action, 'files.remove');
          expect(request.arguments['matched_count'], 1);
          expect(request.arguments['folders'], [
            {'path': 'media/', 'count': 1},
          ]);
          expect(request.arguments.containsKey('paths'), false);
          expect(await selected.exists(), true);
          if (decision == 'changed') {
            await File(
              '${root.path}/file_workspaces/work/media/failed-2.mp4',
            ).writeAsString('new');
          }
          await broker.resolve(request, allow: decision != 'deny');
          final result = await pending;
          if (decision == 'allow') {
            expect(result['result']['removed'], ['media/failed-1.mp4']);
            expect(await selected.exists(), false);
          } else {
            expect(
              result['result']['error_code'],
              decision == 'deny' ? 'permission_denied' : 'conflict',
            );
            expect(await selected.exists(), true);
          }
          expect(await kept.exists(), true);
        },
      );
    }

    test('registers Run but not legacy top-level tools', () async {
      expect(toolManager.allToolNames(), contains('Run'));
      expect(toolManager.allToolNames(), isNot(contains('CreateTip')));
      expect(
        toolManager.allToolDefs().map((tool) => tool.name),
        contains('Run'),
      );
      expect(
        toolManager.allToolDefs().map((tool) => tool.name),
        isNot(contains('CreateTip')),
      );

      final oldTipResult = await toolManager.executeTool(
        name: 'CreateTip',
        input: {'tip_name': 'old top-level tool', 'tip_description': 'old'},
        callId: 'call_old_create_tip',
      );

      expect(oldTipResult['ok'], isFalse);
      expect(oldTipResult['error'], 'Unknown tool: CreateTip');
      expect(oldTipResult['error_code'], 'not_found');
    });

    test('rejects the retired novel command', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'novel',
          'subcommand': 'add-to-library',
          'options': const <String, dynamic>{},
        },
        callId: 'call_run_novel_title_conflict',
      );

      expect(result['ok'], isFalse);
      expect(result['exit_code'], 127);
      expect(result['error_code'], 'invalid_argument');
      expect(result['error'], 'unknown command: novel');
    });

    Future<AiToolApprovalController> useSubjectImageHost({
      required bool approval,
      AiImageEditCallback? edit,
      AiImageGenerationCallback? generate,
    }) async {
      final imageRoot = await Directory.systemTemp.createTemp('subject-image-');
      const imageChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(imageChannel, (_) async => imageRoot.path);
      await RevericPaths.initialize();
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(imageChannel, null);
        await imageRoot.delete(recursive: true);
      });
      await db
          .into(db.characterProfiles)
          .insert(CharacterProfilesCompanion.insert(id: 'c_1', name: '法师'));
      await db
          .into(db.items)
          .insert(
            ItemsCompanion.insert(id: 'item_1', type: 'item', title: '古剑'),
          );
      final broker = AiToolApprovalController();
      final operations = ToolOperationManager(
        ownerSessionId: 'owner',
        registry: ToolOperationRegistry(),
        gate: () => ToolPermissionGate(
          ToolPermissionService(appDb, episodeExists: (_, _) async => false),
          broker,
          enabled: approval,
        ),
        onChanged: (_) {},
        onRecord: (_) {},
      );
      addTearDown(() {
        operations.dispose();
        broker.dispose();
      });
      await appDb
          .into(appDb.novels)
          .insert(
            NovelsCompanion.insert(id: 'work', title: 'Work', description: ''),
          );
      await appDb
          .into(appDb.aiChatSessions)
          .insert(AiChatSessionsCompanion.insert(id: 'owner', novelId: 'work'));
      toolManager = AiToolManager(
        NovelContentService(
          db,
          imageLibraryService: buildImageLibraryService(appDb),
        ),
        workingOverlayService: toolManager.workingOverlayService,
        workId: 'work',
        sessionId: 'owner',
        operationHost: ToolOperationHost(operations, media: false),
        imageEditCallback: edit,
        imageGenerationCallback:
            generate ??
            (prompt, {model, size, quality, complexity, options}) async {
              prompts.add('${options?.preferredRatio ?? size}:$prompt');
              final file = await File('${imageRoot.path}/$size.png').writeAsBytes(
                base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                ),
              );
              final library = buildImageLibraryService(appDb);
              final asset = await library.importGenerated(
                AiImageGenerationResult(localFilePath: file.path),
                novelId: 'work',
                purpose: AssetPurpose.ai_chat_generated,
                prompt: prompt,
                model: model,
              );
              return AiImageGenerationResult(
                localFilePath: library.resolve(asset.path),
                assetId: asset.id,
              );
            },
      )..registerAllTools();
      return broker;
    }

    Future<Map<String, dynamic>> runSubjectImage(
      String command,
      String subcommand,
      Map<String, dynamic> options,
    ) => toolManager.executeTool(
      name: 'Run',
      input: {'command': command, 'subcommand': subcommand, 'options': options},
      callId: 'call_$command$subcommand',
      context: ToolExecutionContext(
        sessionId: 'owner',
        sourceSessionId: 'owner',
        sourceTurnId: 'turn',
      ),
    );

    test(
      'real image callbacks commit once and handlers consume durable generated and edited files',
      () async {
        HttpOverrides.global = null;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var calls = 0;
        final bytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
        server.listen((request) async {
          await request.drain<void>();
          calls++;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {
                  'b64_json': base64Encode([...bytes, calls]),
                  'revised_prompt': 'revised',
                },
              ],
            }),
          );
          await request.response.close();
        });
        final config = AiProvider(
          musicModels: const [],
          asrModels: const [],
          id: 'image-fixture',
          name: 'Fixture',
          builtin: false,
          type: 'openai_compatible',
          enabled: true,
          apiKey: 'fixture',
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          models: const [],
          imageModels: const ['image-advance'],
          audioModels: const [],
          videoModels: const [],
          embeddingModels: const [],
          temperature: .7,
          maxTurns: 8,
          proxyUrl: '',
          proxyUsername: '',
          proxyPassword: '',
          updatedAt: DateTime(2026),
          deletedAt: notDeletedSentinel,
        );
        await appDb.aiProviderDao.upsert(config);
        final library = buildImageLibraryService(appDb);
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            referenceStorageServiceProvider.overrideWithValue(
              ReferenceStorageService(
                database: appDb,
                storage: ObjectStorageService(database: appDb),
                probe: (_, {cancellation}) async => const MediaInfo(
                  duration: Duration.zero,
                  hasAudio: false,
                  hasVideo: true,
                  width: 1,
                  height: 1,
                ),
              ),
            ),
            imageGenerationConfigProvider.overrideWithValue(config),
            resolvedAiModelOptionForKindProvider(
              kind: AiModelKind.image,
            ).overrideWithValue(
              const AiModelOption(
                providerId: 'image-fixture',
                providerDisplayName: 'Fixture',
                model: 'image-advance',
                kind: AiModelKind.image,
              ),
            ),
            imageLibraryServiceProvider.overrideWithValue(library),
          ],
        );
        addTearDown(container.dispose);
        // 没有页面订阅或全局作品上下文，调用期间才持有生图依赖。
        await useSubjectImageHost(
          approval: false,
          generate: (prompt, {model, size, quality, complexity, options}) =>
              container.withProvider(
                imageGenerationCallbackProvider('work'),
                (callback) => callback!(
                  prompt,
                  model: model,
                  size: size,
                  quality: quality,
                  complexity: complexity,
                  options: options,
                ),
              ),
          edit: (prompt, {required imageData, model, options}) =>
              container.withProvider(
                imageEditCallbackProvider('work'),
                (callback) => callback!(
                  prompt,
                  imageData: imageData,
                  model: model,
                  options: options,
                ),
              ),
        );
        final first = await runSubjectImage('characters', 'generate-avatar', {
          'character': 'c_1',
          'prompt': 'first prompt',
        });
        expect(first['ok'], true, reason: '$first');
        await container.pump();
        expect(
          container.read(imageGenerationCallbackProvider('work').exists),
          isFalse,
        );
        // 模拟桌面切到另一作品，已有会话的照片仍归属发起作品。
        final contextSubscription = container.listen(
          aiSessionContextNotifierProvider,
          (_, _) {},
        );
        addTearDown(contextSubscription.close);
        container
            .read(aiSessionContextNotifierProvider.notifier)
            .updateContext(const AiSessionContext(workId: 'other-work'));
        final setAvatar = await toolManager.executeTool(
          name: 'Write',
          input: {
            'path': 'characters/c_1/avatar_asset_id',
            'value': first['asset_id'],
          },
        );
        expect(setAvatar['updated'], isTrue, reason: '$setAvatar');
        final avatar = await toolManager.executeTool(
          name: 'Read',
          input: {'path': 'characters/c_1/avatar_asset_id'},
        );
        final second = await runSubjectImage('characters', 'generate-photo', {
          'character': 'c_1',
          'prompt': 'edit prompt',
          'asset_id': avatar['value'],
        });
        expect(second['ok'], true, reason: '$second');
        await container.pump();
        expect(
          container.read(imageEditCallbackProvider('work').exists),
          isFalse,
        );
        final subscription = container.listen(
          aiChatSessionProvider('image-result'),
          (_, _) {},
        );
        addTearDown(subscription.close);
        final session = container.read(
          aiChatSessionProvider('image-result').notifier,
        );
        session.startStreamingMessage();
        for (final result in [first, second]) {
          session.upsertImageBlock(
            const AiImageBlock(id: 'result', prompt: 'portrait'),
          );
          session.patchImageBlock(
            'result',
            status: AiImageStatus.success,
            assetId: result['asset_id'] as String?,
            localFilePath: result['local_path'] as String?,
          );
          final block = container
              .read(aiChatSessionProvider('image-result'))
              .messages
              .expand((message) => message.blocks)
              .whereType<AiImageBlock>()
              .single;
          expect(block.assetId, isNotNull);
          final restored =
              AiMessageBlock.fromJson(block.toJson()) as AiImageBlock;
          expect(restored.assetId, result['asset_id']);
          expect(result['local_path'], startsWith('images/'));
          expect(
            await appDb.imageAssetDao.getAsset(result['asset_id'] as String),
            isNotNull,
          );
          expect(
            await File(
              '${RevericPaths.supportRoot}/file_workspaces/work/${result['local_path']}',
            ).exists(),
            true,
          );
        }
        final assets = await appDb.select(appDb.assets).get();
        expect(assets, hasLength(2));
        expect(assets.map((asset) => asset.novelId), everyElement('work'));
        expect(
          assets.map((a) => a.purpose),
          everyElement(AssetPurpose.ai_chat_generated.value),
        );
        expect(assets.map((a) => a.prompt).toSet(), {
          'first prompt',
          'edit prompt',
        });
        expect(assets.map((a) => a.model), everyElement('image-advance'));
        expect(
          Directory('${RevericPaths.supportRoot}/file_workspaces')
              .listSync(recursive: true)
              .where((entry) => entry.path.endsWith('.part')),
          isEmpty,
        );
      },
    );

    test(
      'routes character avatar and character photo through image handlers',
      () async {
        await useSubjectImageHost(approval: false);
        final avatar = await runSubjectImage('characters', 'generate-avatar', {
          'character': 'c_1',
          'prompt': 'stern mage',
        });
        final photo = await runSubjectImage('characters', 'generate-photo', {
          'character': 'c_1',
          'prompt': 'full body',
        });

        expect(avatar['command'], 'characters generate-avatar');
        expect(avatar['local_path'], startsWith('images/'));
        expect(avatar['asset_id'], isA<String>());
        expect(avatar['character_id'], 'c_1');
        expect(photo['command'], 'characters generate-photo');
        expect(photo['local_path'], startsWith('images/'));
        expect(photo['asset_id'], isA<String>());
        expect(photo['character_id'], 'c_1');
        final write = await toolManager.executeTool(
          name: 'Write',
          input: {
            'path': 'characters/c_1/avatar_asset_id',
            'value': avatar['asset_id'],
          },
        );
        expect(write['updated'], isTrue, reason: '$write');
        final read = await toolManager.executeTool(
          name: 'Read',
          input: {'path': 'characters/c_1/avatar_asset_id'},
        );
        expect(read['value'], avatar['asset_id']);
        final photos = await toolManager.executeTool(
          name: 'Write',
          input: {
            'path': 'characters/c_1/photos',
            'value': [
              {'asset_id': photo['asset_id'], 'name': '全身'},
            ],
          },
        );
        expect(photos['updated'], isTrue, reason: '$photos');
        expect(await appDb.select(appDb.assets).get(), hasLength(1));
        expect(prompts, ['1:1:stern mage', '9:16:full body']);
      },
    );

    test('routes item photo command through item-only subcommand', () async {
      await useSubjectImageHost(approval: false);
      final photo = await runSubjectImage('items', 'generate-photo', {
        'item': 'item_1',
        'prompt': 'ancient sword',
      });

      expect(photo['ok'], isTrue);
      expect(photo['success'], isTrue);
      expect(photo['command'], 'items generate-photo');
      expect(photo['local_path'], startsWith('images/'));
      expect(photo['item_id'], 'item_1');
      expect(photo['_metadata'], containsPair('item_id', 'item_1'));
      expect(prompts, ['9:16:ancient sword']);
    });

    for (final (command, subcommand, key, subject) in [
      ('characters', 'generate-avatar', 'character', 'c_1'),
      ('characters', 'generate-photo', 'character', 'c_1'),
      ('items', 'generate-photo', 'item', 'item_1'),
    ]) {
      test(
        '$command $subcommand references valid work and shared images only',
        () async {
          final edited = <String>[];
          late AssetRow reference;
          await useSubjectImageHost(
            approval: false,
            edit: (prompt, {required imageData, model, options}) async {
              edited.add(imageData);
              return AiImageGenerationResult(
                localFilePath: imageData,
                assetId: reference.id,
              );
            },
          );
          final source = await File('${RevericPaths.supportRoot}/参考图.png')
              .writeAsBytes(
                base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                ),
              );
          final library = buildImageLibraryService(appDb);
          reference = await library.importFile(
            source.path,
            novelId: 'work',
            purpose: AssetPurpose.avatar,
          );
          final options = {key: subject, 'prompt': 'Keep the character'};
          final result = await runSubjectImage(command, subcommand, {
            ...options,
            'asset_id': reference.id,
          });
          expect(result['ok'], isTrue, reason: '$result');
          expect(
            edited.single,
            await File(
              RevericPaths.resolveStored(reference.path)!,
            ).resolveSymbolicLinks(),
          );
          expect(
            await File(edited.single).readAsBytes(),
            await source.readAsBytes(),
          );

          const sharedPath = 'file_workspaces/shared/images/reference.png';
          final sharedFile = File(RevericPaths.resolveDatabasePath(sharedPath));
          await sharedFile.parent.create(recursive: true);
          await source.copy(sharedFile.path);
          await (appDb.update(
            appDb.assets,
          )..where((row) => row.id.equals(reference.id))).write(
            const AssetsCompanion(
              novelId: Value(null),
              path: Value(sharedPath),
            ),
          );
          final shared = await runSubjectImage(command, subcommand, {
            ...options,
            'asset_id': reference.id,
          });
          expect(shared['ok'], isTrue, reason: '$shared');
          expect(edited.last, await sharedFile.resolveSymbolicLinks());

          for (final invalid in [
            'missing',
            source.path,
            'https://example.com/reference.png',
            '',
            42,
            null,
          ]) {
            final rejected = await runSubjectImage(command, subcommand, {
              ...options,
              'asset_id': invalid,
            });
            expect(rejected['ok'], isFalse, reason: '$rejected');
          }
          for (final invalidState in [
            const AssetsCompanion(novelId: Value('other-work')),
            AssetsCompanion(deletedAt: Value(DateTime(2026))),
            const AssetsCompanion(type: Value('video')),
            const AssetsCompanion(path: Value(null)),
            const AssetsCompanion(
              path: Value('file_workspaces/work/images/missing.png'),
            ),
          ]) {
            await (appDb.update(
              appDb.assets,
            )..where((row) => row.id.equals(reference.id))).write(invalidState);
            final rejected = await runSubjectImage(command, subcommand, {
              ...options,
              'asset_id': reference.id,
            });
            expect(rejected['ok'], isFalse, reason: '$rejected');
            await (appDb.update(
              appDb.assets,
            )..where((row) => row.id.equals(reference.id))).write(
              AssetsCompanion(
                novelId: const Value('work'),
                deletedAt: Value(notDeletedSentinel),
                type: const Value('image'),
                path: Value(reference.path),
              ),
            );
          }
          expect(edited, hasLength(2));
          expect(prompts, isEmpty);
        },
      );
    }

    test('reference asset is checked again after approval', () async {
      var edits = 0;
      final broker = await useSubjectImageHost(
        approval: true,
        edit: (prompt, {required imageData, model, options}) async {
          edits++;
          throw StateError(
            'Deleted reference must not reach the image service',
          );
        },
      );
      final source = await File('${RevericPaths.supportRoot}/reference.png')
          .writeAsBytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            ),
          );
      final reference = await buildImageLibraryService(
        appDb,
      ).importFile(source.path, novelId: 'work', purpose: AssetPurpose.avatar);
      final waiting = broker.stream.firstWhere((rows) => rows.isNotEmpty);
      final pending = runSubjectImage('characters', 'generate-photo', {
        'character': 'c_1',
        'prompt': 'Portrait',
        'asset_id': reference.id,
      });
      final request = (await waiting).single;
      await (appDb.update(appDb.assets)
            ..where((row) => row.id.equals(reference.id)))
          .write(AssetsCompanion(deletedAt: Value(DateTime(2026))));
      await broker.resolve(request, allow: true);
      final result = await pending;
      expect(result['ok'], isFalse, reason: '$result');
      expect(edits, 0);
      expect(prompts, isEmpty);
    });

    test(
      'character image waits for approval and denial never generates',
      () async {
        final broker = await useSubjectImageHost(approval: true);
        final waiting = broker.stream.firstWhere((rows) => rows.isNotEmpty);
        final pending = runSubjectImage('characters', 'generate-avatar', {
          'character': 'c_1',
          'prompt': 'stern mage',
        });
        final request = (await waiting).single;
        expect(request.action, 'generation.image');
        expect(request.targetLabel, '法师');
        expect(prompts, isEmpty);
        await broker.resolve(request, allow: false);
        final result = await pending;
        expect(result['ok'], isFalse);
        expect(result['error_code'], 'permission_denied');
        expect(prompts, isEmpty);
      },
    );

    test('rejects unknown subjects and removed image command', () async {
      await useSubjectImageHost(approval: false);
      final missing = await runSubjectImage('characters', 'generate-avatar', {
        'character': 'missing',
        'prompt': 'stern mage',
      });
      expect(missing['error_code'], 'not_found');
      final itemAsCharacter = await runSubjectImage(
        'characters',
        'generate-photo',
        {'character': 'item_1', 'prompt': 'sword'},
      );
      expect(itemAsCharacter['error_code'], 'not_found');
      final removed = await runSubjectImage('image', 'character-avatar', {
        'character': 'c_1',
        'prompt': 'stern mage',
      });
      expect(removed['exit_code'], 127);
      expect(prompts, isEmpty);
    });

    test('singular resource commands are no longer registered', () async {
      for (final (command, action) in [
        ('character', 'generate-avatar'),
        ('item', 'generate-photo'),
        ('map', 'draft'),
      ]) {
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {'command': command, 'subcommand': action},
        );
        expect(result['exit_code'], 127, reason: command);
        expect(result['error'], 'unknown command: $command');
      }
    });

    test('rejects unsupported mixed photo command', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'items',
          'subcommand': 'photo',
          'options': {'item': 'item_1', 'prompt': 'ancient sword'},
        },
        callId: 'call_run_unsupported_photo',
      );

      expect(result['ok'], isFalse);
      expect(result['exit_code'], 1);
      expect(result['content'], contains('items requires generate-photo'));
      expect(result['content'], contains('Item commands:'));
      expect(prompts, isEmpty);
    });

    test(
      'Agent discovers Run debug log and receives the raw file text',
      () async {
        const content =
            '[DEBUG] response={"token":"fixture","body":"原文"}\r\n'
            '[ERROR] Failed\n  #0  service.dart:12\n\n';
        await writeLog(content);
        final client = FakeProviderClient(
          responses: const [
            FakeProviderClientResponse.toolCalls([
              ToolCall(
                callId: 'help',
                toolName: 'Run',
                arguments: {'command': 'help', 'subcommand': 'debug'},
              ),
            ]),
            FakeProviderClientResponse.toolCalls([
              ToolCall(
                callId: 'log',
                toolName: 'Run',
                arguments: {'command': 'debug', 'subcommand': 'log'},
              ),
            ]),
            FakeProviderClientResponse.text('Done'),
          ],
        );
        final agent = FakeAgent.create(
          client: client,
          toolManager: toolManager,
        );
        await agent.process('Read my application log').drain<void>();

        final requests = client.capturedStreamRequests;
        expect(requests, hasLength(3));
        expect(requests.first.tools!.map((tool) => tool.name), contains('Run'));
        final results = requests.last.messages
            .expand((message) => message.blocks)
            .whereType<ToolResultBlock>();
        final help = results.singleWhere((block) => block.toolCallId == 'help');
        expect(
          help.content.whereType<TextBlock>().single.text,
          contains('Run debug log'),
        );
        final log = results.singleWhere((block) => block.toolCallId == 'log');
        expect(log.isError, isFalse);
        final payload =
            jsonDecode(log.content.whereType<TextBlock>().single.text)
                as Map<String, dynamic>;
        expect(payload['command'], 'debug log');
        expect(payload['content'], content);
      },
    );

    test('Run debug log pages older lines by line offset', () async {
      const content = '\uFEFF开头\r\n\n红😀\n\uFEFFZ中é';
      final file = await writeLog(content);
      final pages = <String>[];
      int? offset;
      for (var i = 0; i < 4; i++) {
        final result = await runDebugLog({'limit': 1, 'offset': ?offset});
        expect(result['ok'], isTrue, reason: '$result');
        expect(result['truncated'], isFalse);
        pages.add(result['content'] as String);
        expect(result['has_more'], i < 3);
        offset = result['next_offset'] as int?;
      }
      expect(offset, isNull);
      expect(pages, ['\uFEFFZ中é', '红😀\n', '\n', '\uFEFF开头\r\n']);
      expect(pages.reversed.join(), content);

      for (final options in [
        {'offset': -1},
        {'limit': 0},
        {'limit': 1001},
        {'keyword': 123},
        {'before_byte': 1},
        {'limit_bytes': 12},
        {'continuation': 'not-valid'},
        {'path': 'other.log'},
      ]) {
        expect((await runDebugLog(options))['error_code'], 'invalid_argument');
      }
      await file.writeAsString('');
      final empty = await runDebugLog({});
      expect(empty['content'], '');
      expect(empty['has_more'], isFalse);
      expect(empty.containsKey('next_offset'), isFalse);
    });

    test(
      'Run debug log continues a line with the file reader cursor',
      () async {
        final prefix = List.filled(65536, 'a').join();
        final file = await writeLog('${prefix}before');
        final first = await runDebugLog({});
        final direct = await readTextPage(file, const {});
        expect(first['content'], direct['content']);
        expect(first['continuation'], direct['continuation']);
        expect(first['has_more'], isTrue);
        expect(first['truncated'], isTrue);
        expect(first['next_offset'], 0);
        expect(
          jsonDecode(
            utf8.decode(base64Url.decode(first['continuation'] as String)),
          ),
          {'line': 0, 'skip': 65536},
        );

        final combined = await runDebugLog({
          'continuation': first['continuation'],
          'offset': 0,
        });
        expect(combined['error_code'], 'invalid_argument');
        final rest = await runDebugLog({'continuation': first['continuation']});
        expect(rest['content'], 'before');
        expect(rest['has_more'], isFalse);
        expect(rest.containsKey('continuation'), isFalse);
      },
    );

    test(
      'Run debug log reads the previous page without repeating it',
      () async {
        final line = '${'x' * (40 * 1024)}\n';
        await writeLog('$line$line');
        final recent = await runDebugLog({});
        expect(recent['content'], line);
        expect(recent['truncated'], isTrue);
        expect(recent['has_more'], isTrue);
        final older = await runDebugLog({'offset': recent['next_offset']});
        expect(older['content'], line);
        expect(older['truncated'], isFalse);
        expect(older['has_more'], isFalse);
      },
    );

    test('Run debug log continues at UTF-8 and CRLF boundaries', () async {
      final file = await writeLog('');
      for (final (head, tail) in [
        ('x' * 65535, '😀\n'),
        ('x' * 65535, '\r\n'),
      ]) {
        await file.writeAsString('$head$tail');
        final first = await runDebugLog({});
        expect(first['content'], head);
        expect(first['truncated'], isTrue);
        final rest = await runDebugLog({'continuation': first['continuation']});
        expect(rest['content'], tail);
        expect(rest['has_more'], isFalse);
        expect(rest['total_lines'], 1);
      }
    });

    test('Run debug log limits the number of matching lines', () async {
      await writeLog('keep older\nskip this\nkeep latest\n');
      const options = {'limit': 1, 'keyword': 'keep'};
      final recent = await runDebugLog(options);
      expect(recent['content'], 'keep latest\n');
      expect(recent['has_more'], isTrue);
      final previous = await runDebugLog({
        ...options,
        'offset': recent['next_offset'],
      });
      expect(previous['content'], 'keep older\n');
      expect(previous['has_more'], isFalse);
      expect(previous.containsKey('next_offset'), isFalse);

      final noMatches = await runDebugLog({'keyword': 'unmatched'});
      expect(noMatches['content'], '');
      expect(noMatches['has_more'], isFalse);
    });

    test(
      'Run debug log bounds filtered pages by physical line offset',
      () async {
        await writeLog('skip\nkeep older\nskip\nkeep latest\nskip');
        for (final offset in [4, 5, 10]) {
          final result = await runDebugLog({
            'offset': offset,
            'limit': 1,
            'keyword': 'keep',
          });
          expect(result['content'], 'keep latest\n');
          expect(result['total_lines'], 5);
          expect(result['start_line'], 4);
          expect(result['end_line'], 4);
          expect(result['next_offset'], 3);
        }

        final older = await runDebugLog({'offset': 3, 'keyword': 'keep'});
        expect(older['content'], 'keep older\n');
        expect(older['start_line'], 2);
        expect(older['has_more'], isFalse);

        final empty = await runDebugLog({'offset': 1, 'keyword': 'keep'});
        expect(empty['content'], '');
        expect(empty['has_more'], isFalse);
      },
    );

    test('Run debug log shares Grep pattern options and validation', () async {
      await writeLog(
        'error 500\r\nWARN 404\nerror 503 retry\ntrace (404)\nerror 599',
      );
      const pattern = r'^(error|warn) \d+$';
      expect(
        (await runDebugLog({'pattern': pattern}))['content'],
        'error 500\r\nerror 599',
      );
      expect(
        (await runDebugLog({
          'pattern': pattern,
          'ignore_case': true,
        }))['content'],
        'error 500\r\nWARN 404\nerror 599',
      );
      expect(
        (await runDebugLog({
          'pattern': pattern,
          'ignore_case': true,
          'keyword': '404',
        }))['content'],
        'WARN 404\n',
      );
      expect(
        (await runDebugLog({'pattern': '(404)', 'literal': true}))['content'],
        'trace (404)\n',
      );
      expect((await runDebugLog({'pattern': r'^$'}))['content'], '');

      final invalidLog = await runDebugLog({'pattern': '['});
      final invalidGrep = await toolManager.executeTool(
        name: 'Grep',
        input: {'pattern': '['},
      );
      expect(invalidLog['error_code'], 'invalid_argument');
      expect(invalidLog['error'], invalidGrep['error']);
    });

    test(
      'Run debug requires the log action and reports unavailable logs',
      () async {
        final missingAction = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'debug'},
        );
        expect(missingAction['error_code'], 'invalid_argument');
        expect(missingAction['hint'], contains('Run debug log'));
        final unavailable = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'debug', 'subcommand': 'log'},
        );
        expect(unavailable['error_code'], 'unavailable');
      },
    );

    test(
      'Run ui render validates JSON and only acknowledges direct calls',
      () async {
        const options = {
          'components': [
            {'id': 'root', 'component': 'CharacterCard', 'characterId': 'c1'},
          ],
        };
        const input = {
          'command': 'ui',
          'subcommand': 'render',
          'options': options,
        };
        for (final args in [
          input,
          {
            'options': {'command': 'ui', 'subcommand': 'render', ...options},
          },
        ]) {
          final response = await toolManager.executeTool(
            name: 'Run',
            input: args,
          );
          expect(jsonDecode(jsonEncode(response)), {
            'ok': true,
            'command': 'ui render',
            'rendered': true,
          });
        }
        final invalid = await toolManager.executeTool(
          name: 'Run',
          input: {
            ...input,
            'options': {
              'components': [
                {'id': 'root', 'component': 'Button'},
              ],
            },
          },
        );
        expect(invalid['error_code'], 'invalid_argument');
        expect(
          invalid['hint'],
          contains(bundledControlRunCommandToCallName['ui']!),
        );
        final script = await toolManager.executeTool(
          name: 'Run',
          input: input,
          context: ToolExecutionContext(
            sessionId: 'session',
            parentToolCallId: 'script',
          ),
        );
        expect(script['error_code'], 'permission_denied');
      },
    );

    test(
      'Run help lists all base commands and points to skill-owned contracts',
      () async {
        final baseSkillCommands = Map.of(bundledControlRunCommandToCallName)
          ..removeWhere(
            (command, _) => const {
              'stagings',
              'styles',
              'production',
              'editing',
              'ffmpeg',
              'images',
              'audios',
              'videos',
              'files',
              'operations',
              'settings',
              'compose',
            }.contains(command),
          );
        final help = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'help'},
          callId: 'call_run_help',
        );

        expect(help['ok'], isTrue);
        expect(help['content'], contains('Available commands:'));
        final listed = RegExp(
          r'^  ([a-z-]+) +',
          multiLine: true,
        ).allMatches(help['content'] as String).map((match) => match.group(1)!);
        expect(
          listed,
          unorderedEquals([
            'providers',
            'debug',
            'sessions',
            'maps',
            'notify',
            'characters',
            'items',
            ...baseSkillCommands.keys,
          ]),
        );
        for (final entry in baseSkillCommands.entries) {
          expect(
            help['content'],
            matches(
              RegExp(
                '^  ${entry.key} +[^\\n]*Load AgentSkill "${entry.value}"',
                multiLine: true,
              ),
            ),
            reason: entry.key,
          );
          expect(
            help['content'],
            isNot(contains('"command":"${entry.key}"')),
            reason: entry.key,
          );

          final directedHelp = await toolManager.executeTool(
            name: 'Run',
            input: {'command': 'help', 'subcommand': entry.key},
            callId: 'call_run_skill_help_${entry.key}',
          );
          expect(directedHelp['ok'], isTrue);
          final reversed = await toolManager.executeTool(
            name: 'Run',
            input: {'command': entry.key, 'subcommand': 'help'},
          );
          expect(reversed['ok'], isTrue, reason: entry.key);
          expect(reversed['content'], directedHelp['content']);
          expect(directedHelp['content'], contains(entry.value));
          expect(directedHelp['content'], isNot(contains('options={')));

          final missingSubcommand = await toolManager.executeTool(
            name: 'Run',
            input: {'command': entry.key},
            callId: 'call_run_skill_empty_${entry.key}',
          );
          expect(missingSubcommand['ok'], isFalse);
          expect(missingSubcommand['content'], contains(entry.value));
          expect(missingSubcommand['content'], isNot(contains('options={')));
        }
        expect(help['content'], isNot(contains('account')));
        expect(help['content'], isNot(contains('tips')));
        expect(help['content'], contains('sessions'));
        expect(help['content'], contains('maps'));
        expect(help['content'], contains('notify'));
      },
    );

    test(
      'media commands require a host with media enabled for execution and help',
      () async {
        Future<Map<String, dynamic>> run(Map<String, dynamic> input) =>
            toolManager.executeTool(name: 'Run', input: input);
        const commands = [
          'assets',
          'stagings',
          'styles',
          'editing',
          'production',
          'ffmpeg',
          'images',
          'audios',
          'videos',
          'files',
          'operations',
          'settings',
        ];
        final operations = ToolOperationManager(
          ownerSessionId: 'owner',
          registry: ToolOperationRegistry(),
          gate: () => throw StateError('No permission check expected'),
          onChanged: (_) {},
          onRecord: (_) {},
        );
        addTearDown(operations.dispose);
        for (final host in [
          null,
          ToolOperationHost(operations, media: false),
        ]) {
          toolManager.operationHost = host;
          final hidden = await run({'command': 'help'});
          for (final command in commands) {
            if (host != null &&
                {
                  'files',
                  'operations',
                  'settings',
                  'images',
                  'audios',
                  'videos',
                }.contains(command)) {
              expect(hidden['content'], contains('\n  $command '));
              final directed = await run({
                'command': 'help',
                'subcommand': command,
              });
              expect(directed['content'], isNot(contains('unknown command:')));
              continue;
            }
            expect(hidden['content'], isNot(contains('\n  $command ')));
            final unknown = await run({
              'command': command,
              'subcommand': 'list',
            });
            expect(unknown['ok'], isFalse);
            expect(unknown['content'], contains('unknown command: $command'));
            final directed = await run({
              'command': 'help',
              'subcommand': command,
            });
            expect(directed['content'], contains('unknown command: $command'));
          }
        }
        toolManager.operationHost = ToolOperationHost.forChat(
          operations,
          production: null,
          openSettings: (_) {},
        );
        final limited = await run({'command': 'help'});
        expect(limited['content'], contains('Read video metadata only'));
        expect(limited['content'], isNot(contains('extract frames')));
        expect(limited['content'], isNot(contains('  production ')));
        toolManager.operationHost = ToolOperationHost.forChat(
          operations,
          production: () => throw StateError('No access expected'),
          openSettings: (_) {},
        );
        for (final command in ['audios', 'editing']) {
          for (final action in ['visualize', 'listen']) {
            final blocked = await run({
              'command': command,
              'subcommand': command == 'editing' ? '${action}_audio' : action,
            });
            expect(blocked['error_code'], 'unsupported', reason: '$blocked');
            expect(
              blocked['hint'],
              contains(
                command == 'editing' ? 'inspect_audio' : 'audios inspect',
              ),
            );
          }
        }
        toolManager.operationHost = ToolOperationHost(operations);
        final listed = await run({'command': 'help'});
        for (final command in commands) {
          expect(listed['content'], contains('\n  $command '));
          final directed = await run({
            'command': 'help',
            'subcommand': command,
          });
          expect(directed['content'], isNot(contains('unknown command:')));
          final skill = bundledControlRunCommandToCallName[command];
          final reversed = await run({
            'command': command,
            'subcommand': 'help',
          });
          expect(reversed['ok'], isTrue, reason: command);
          expect(reversed['content'], directed['content']);
          if (skill != null) {
            expect(
              (directed['content'] as String).split('\n').first,
              'Command "$command" is documented by bundled AgentSkill '
              '"$skill". Load that skill for supported calls.',
            );
            expect(
              listed['content'],
              matches(
                RegExp(
                  '^  $command +[^\\n]*Load AgentSkill "$skill"',
                  multiLine: true,
                ),
              ),
            );
            for (final subcommand in [null, '--help', 'unknown-action']) {
              final result = await run({
                'command': command,
                'subcommand': ?subcommand,
              });
              expect(result['ok'], isFalse);
              expect(result['error_code'], 'invalid_argument');
              expect(result['content'], contains(skill));
              expect(result['content'], isNot(contains('options={')));
            }
          }
        }
      },
    );

    test('returns an error for unsupported commands', () async {
      final help = await toolManager.executeTool(
        name: 'Run',
        input: {'command': 'help'},
        callId: 'call_run_help',
      );
      final unknown = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'web',
          'subcommand': 'search',
          'options': {'query': 'riverpod'},
        },
        callId: 'call_run_unknown',
      );

      expect(help['ok'], isTrue);
      expect(unknown['ok'], isFalse);
      expect(unknown['exit_code'], 127);
      expect(
        unknown['content'],
        contains('Use: command=help to list available commands.'),
      );
    });

    test('submits a complete map draft without generating an image', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {
            'location': 'world_1',
            'prompt': 'A complete illustrated world map',
            'style': 'atlas',
            'resolution': 'workflow-large',
            'quality': 'studio',
            'include_locations': false,
            'reference_current_image': true,
          },
        },
        callId: 'call_run_map_draft',
      );

      expect(result['ok'], isTrue);
      expect(result['command'], 'maps draft');
      expect(mapDrafts, hasLength(1));
      final draft = mapDrafts.single;
      expect(draft.worldId, 'world_1');
      expect(draft.prompt, 'A complete illustrated world map');
      expect(draft.styleId, 'atlas');
      expect(draft.resolutionId, 'workflow-large');
      expect(draft.qualityId, 'studio');
      expect(draft.includeLocations, isFalse);
      expect(draft.referenceCurrentImage, isTrue);
      expect(prompts, isEmpty);
    });

    test(
      'map help asks for Chinese prompts without rejecting other text',
      () async {
        final help = await toolManager.executeTool(
          name: 'Run',
          input: const {'command': 'help', 'subcommand': 'maps'},
          callId: 'call_run_help_map',
        );

        expect(help['ok'], isTrue);
        expect(help['content'], contains('written in Chinese'));
        expect(help['content'], contains('must not include the visual style'));
        expect(help['content'], contains('custom_style'));
        expect(
          help['content'],
          contains('a value supported by the selected image model'),
        );
        expect(help['content'], isNot(contains('1k | 2k | 4k')));
        for (final command in ['characters', 'items']) {
          final subjectHelp = await toolManager.executeTool(
            name: 'Run',
            input: {'command': 'help', 'subcommand': command},
            callId: 'help-$command',
          );
          expect(subjectHelp['content'], contains('preferring'));
          expect(subjectHelp['content'], contains('when supported'));
        }
      },
    );

    test('map draft defaults match the Cartographer contract', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {'location': 'world_1', 'prompt': 'Map prompt'},
        },
        callId: 'call_run_map_draft_defaults',
      );

      expect(result['ok'], isTrue);
      final draft = mapDrafts.single;
      expect(draft.styleId, mapDesignDefaultStyleId);
      expect(draft.resolutionId, mapDesignDefaultResolutionId);
      expect(draft.qualityId, mapDesignDefaultQualityId);
      expect(draft.includeLocations, isTrue);
      expect(draft.referenceCurrentImage, isFalse);
    });

    test('map draft accepts a custom style as a separate option', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {
            'location': 'world_1',
            'prompt': '地图内容提示词',
            'style': 'custom',
            'custom_style': '低多边形复古航海图',
          },
        },
        callId: 'call_run_map_draft_custom_style',
      );

      expect(result['ok'], isTrue);
      final draft = mapDrafts.single;
      expect(draft.prompt, '地图内容提示词');
      expect(draft.styleId, mapCustomStyleId);
      expect(draft.customStyleWord, '低多边形复古航海图');
    });

    test('map draft rejects options outside the contract', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {
            'location': 'world_1',
            'prompt': '地图内容提示词',
            'reference_parent_image': true,
          },
        },
        callId: 'call_run_map_draft_unknown_option',
      );

      expect(result['ok'], isFalse);
      expect(
        result['content'],
        contains('unsupported map option: reference_parent_image'),
      );
      expect(mapDrafts, isEmpty);
    });

    test('map draft rejects an empty custom style', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {
            'location': 'world_1',
            'prompt': '地图内容提示词',
            'style': 'custom',
          },
        },
        callId: 'call_run_map_draft_empty_custom_style',
      );

      expect(result['ok'], isFalse);
      expect(result['content'], contains('custom_style'));
      expect(mapDrafts, isEmpty);
    });

    test('rejects unsupported map options before submitting', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'maps',
          'subcommand': 'draft',
          'options': {
            'location': 'world_1',
            'prompt': 'Map prompt',
            'style': 'oil-painting',
          },
        },
        callId: 'call_run_map_draft_invalid',
      );

      expect(result['ok'], isFalse);
      expect(result['content'], contains('invalid map style'));
      expect(mapDrafts, isEmpty);
      expect(prompts, isEmpty);
    });

    test(
      'hoists command/subcommand mistakenly nested inside options',
      () async {
        // 实测模型误发过 {"options":{"command":...,"subcommand":...}}，顶层 command
        // 为空会被误判「Run requires command」。防呆应从 options 回捞并正常分发。
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {
            'options': {'command': 'help', 'subcommand': 'characters'},
          },
          callId: 'call_run_nested',
        );

        expect(result['ok'], isTrue);
        expect(result['exit_code'], 0);
        expect(result['content'], contains('Character commands:'));
        expect(result['content'], contains('generate-avatar'));
        expect(result['content'], isNot(contains('Run requires command')));
      },
    );

    test('routes agent skill management through Run subcommand', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-skills',
          'subcommand': 'create',
          'options': {'name': '正文写作', 'prompt': '按本书规则写正文', 'scope': 'novel'},
        },
        callId: 'call_run_agent_skills',
      );

      expect(result['ok'], isTrue);
      expect(result['command'], 'agent-skills create');
      expect(agentSkillCommands, hasLength(1));
      expect(agentSkillCommands.single, {
        'action': 'create',
        'name': '正文写作',
        'prompt': '按本书规则写正文',
      });
    });

    test('routes installed skill and subagent reads by ID', () async {
      for (final group in ['agent-skills', 'subagents']) {
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': group,
            'subcommand': 'read',
            'options': {'id': 'example'},
          },
          callId: 'read_$group',
        );
        expect(result['ok'], isTrue, reason: '$result');
      }
      expect(agentSkillCommands.single, {'action': 'read', 'id': 'example'});
      expect(subagentCommands.single, {'action': 'read', 'id': 'example'});
    });

    test('routes agent skill Reference CRUD through Run subcommands', () async {
      final create = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-skills',
          'subcommand': 'create',
          'options': {
            'name': '章节审稿',
            'prompt': '审查章节',
            'references': [
              {'path': 'references/rubric.md', 'content': '# 量表'},
            ],
          },
        },
        callId: 'call_run_agent_skills_create_with_references',
      );
      expect(create['ok'], isTrue);
      expect(agentSkillCommands.last, {
        'action': 'create',
        'name': '章节审稿',
        'prompt': '审查章节',
        'references': [
          {'path': 'references/rubric.md', 'content': '# 量表'},
        ],
      });

      final move = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-skills',
          'subcommand': 'reference-move',
          'options': {
            'name': '章节审稿',
            'path': 'references/rubric.md',
            'new_path': 'references/review/rubric.md',
          },
        },
        callId: 'call_run_agent_skills_reference_move',
      );
      expect(move['ok'], isTrue);
      expect(agentSkillCommands.last, {
        'action': 'reference-move',
        'name': '章节审稿',
        'path': 'references/rubric.md',
        'new_path': 'references/review/rubric.md',
      });
    });

    test('routes subagent CRUD commands through Run subcommand', () async {
      final create = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'subagents',
          'subcommand': 'create',
          'options': {
            'slug': 'continuity_auditor',
            'name': '连续性审查',
            'description': '检查连续性',
            'prompt': '审查上下文并报告问题',
            'mode': 'council',
            'enabled': false,
          },
        },
        callId: 'call_run_subagents_create',
      );
      expect(create['ok'], isTrue);
      expect(create['command'], 'subagents create');
      expect(subagentCommands.single, {
        'action': 'create',
        'slug': 'continuity_auditor',
        'name': '连续性审查',
        'description': '检查连续性',
        'prompt': '审查上下文并报告问题',
        'mode': 'council',
        'enabled': 'false',
      });

      subagentCommands.clear();
      await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'subagents',
          'subcommand': 'update',
          'options': {'id': 'subagent_1', 'enabled': true},
        },
        callId: 'call_run_subagents_update',
      );
      expect(subagentCommands.single, {
        'action': 'update',
        'id': 'subagent_1',
        'enabled': 'true',
      });

      subagentCommands.clear();
      await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'subagents',
          'subcommand': 'delete',
          'options': {'id': 'subagent_1', 'confirm': true},
        },
        callId: 'call_run_subagents_delete',
      );
      expect(subagentCommands.single, {
        'action': 'delete',
        'id': 'subagent_1',
        'confirm': 'true',
      });

      subagentCommands.clear();
      final unconfirmedDelete = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'subagents',
          'subcommand': 'delete',
          'options': {'id': 'subagent_1'},
        },
        callId: 'call_run_subagents_delete_unconfirmed',
      );
      expect(unconfirmedDelete['ok'], isFalse);
      expect(unconfirmedDelete['error_code'], 'confirmation_required');
      expect(subagentCommands.single, {'action': 'delete', 'id': 'subagent_1'});
    });

    test('subagents help redirects to its bundled skill', () async {
      final help = await toolManager.executeTool(
        name: 'Run',
        input: {'command': 'help', 'subcommand': 'subagents'},
        callId: 'call_run_subagents_help',
      );
      final unknown = await toolManager.executeTool(
        name: 'Run',
        input: {'command': 'subagents', 'subcommand': 'install', 'options': {}},
        callId: 'call_run_subagents_unknown',
      );

      expect(help['ok'], isTrue);
      expect(help['content'], contains('系统管理'));
      expect(help['content'], isNot(contains('options={')));
      expect(unknown['ok'], isFalse);
      expect(unknown['exit_code'], 127);
      expect(unknown['content'], contains('系统管理'));
      expect(unknown['content'], isNot(contains('Available:')));
      expect(subagentCommands, isEmpty);
    });

    test('rejects the removed account command', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {'command': 'account', 'subcommand': 'login'},
      );
      expect(result['ok'], isFalse);
      expect(result['exit_code'], 127);
    });

    test(
      'agent-skills search routes with query only when source omitted',
      () async {
        agentSkillCommands.clear();
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'search',
            'options': {'query': '伏笔'},
          },
          callId: 'call_run_agent_skills_search_default',
        );

        expect(result['ok'], isTrue);
        expect(result['command'], 'agent-skills search');
        expect(agentSkillCommands, hasLength(1));
        expect(agentSkillCommands.single, {'action': 'search', 'query': '伏笔'});
      },
    );

    test(
      'agent-skills search routes with source=official and source=marketplace',
      () async {
        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'search',
            'options': {'query': 'q', 'source': 'official'},
          },
          callId: 'call_run_agent_skills_search_official',
        );
        expect(agentSkillCommands.single, {
          'action': 'search',
          'query': 'q',
          'source': 'official',
        });

        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'search',
            'options': {'query': 'q', 'source': 'marketplace'},
          },
          callId: 'call_run_agent_skills_search_marketplace',
        );
        expect(agentSkillCommands.single, {
          'action': 'search',
          'query': 'q',
          'source': 'marketplace',
        });
      },
    );

    test('agent-skills search allows missing query', () async {
      agentSkillCommands.clear();
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-skills',
          'subcommand': 'search',
          'options': {'source': 'official'},
        },
        callId: 'call_run_agent_skills_search_missing_query',
      );

      expect(result['ok'], isTrue);
      expect(result['command'], 'agent-skills search');
      expect(agentSkillCommands.single, {
        'action': 'search',
        'source': 'official',
      });
    });

    test(
      'agent-skills get routes for official and marketplace sources',
      () async {
        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'get',
            'options': {'source': 'official', 'source_id': 'off_1'},
          },
          callId: 'call_run_agent_skills_get_official',
        );
        expect(agentSkillCommands.single, {
          'action': 'get',
          'source': 'official',
          'source_id': 'off_1',
        });

        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'get',
            'options': {'source': 'marketplace', 'source_id': 'mkt_1'},
          },
          callId: 'call_run_agent_skills_get_marketplace',
        );
        expect(agentSkillCommands.single, {
          'action': 'get',
          'source': 'marketplace',
          'source_id': 'mkt_1',
        });
      },
    );

    test(
      'agent-skills get rejects missing source or source_id with usage hint',
      () async {
        agentSkillCommands.clear();
        final missingSource = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'get',
            'options': {'source_id': 'lib_1'},
          },
          callId: 'call_run_agent_skills_get_missing_source',
        );
        expect(missingSource['ok'], isFalse);
        expect(
          missingSource['content'],
          contains('Run command requires option "source"'),
        );
        expect(
          missingSource['content'],
          contains(
            'Usage: command=agent-skills subcommand=get options={source, source_id}',
          ),
        );
        expect(agentSkillCommands, isEmpty);

        final missingSourceId = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'get',
            'options': {'source': 'official'},
          },
          callId: 'call_run_agent_skills_get_missing_source_id',
        );
        expect(missingSourceId['ok'], isFalse);
        expect(
          missingSourceId['content'],
          contains('Run command requires option "source_id"'),
        );
      },
    );

    test(
      'agent-skills install routes source/source_id and optional call_name/conflict_resolution',
      () async {
        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'install',
            'options': {
              'source': 'official',
              'source_id': 'off_1',
              'call_name': 'expand_scene',
              'conflict_resolution': 'overwrite',
            },
          },
          callId: 'call_run_agent_skills_install_overwrite',
        );
        expect(agentSkillCommands.single, {
          'action': 'install',
          'source': 'official',
          'source_id': 'off_1',
          'call_name': 'expand_scene',
          'conflict_resolution': 'overwrite',
        });

        agentSkillCommands.clear();
        await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'install',
            'options': {
              'source': 'marketplace',
              'source_id': 'mkt_1',
              'conflict_resolution': 'rename',
            },
          },
          callId: 'call_run_agent_skills_install_rename',
        );
        expect(agentSkillCommands.single, {
          'action': 'install',
          'source': 'marketplace',
          'source_id': 'mkt_1',
          'conflict_resolution': 'rename',
        });
      },
    );

    test(
      'agent-skills install rejects missing source or source_id with usage hint',
      () async {
        agentSkillCommands.clear();
        final missingSource = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'install',
            'options': {'source_id': 'lib_1'},
          },
          callId: 'call_run_agent_skills_install_missing_source',
        );
        expect(missingSource['ok'], isFalse);
        expect(
          missingSource['content'],
          contains('Run command requires option "source"'),
        );
        expect(
          missingSource['content'],
          contains(
            'Usage: command=agent-skills subcommand=install options={source, source_id, call_name?, conflict_resolution?}',
          ),
        );
        expect(agentSkillCommands, isEmpty);

        final missingSourceId = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'install',
            'options': {'source': 'official'},
          },
          callId: 'call_run_agent_skills_install_missing_source_id',
        );
        expect(missingSourceId['ok'], isFalse);
        expect(
          missingSourceId['content'],
          contains('Run command requires option "source_id"'),
        );
      },
    );

    test(
      'agent-skills rejects the removed library source before invoking handlers',
      () async {
        for (final input in [
          {
            'command': 'agent-skills',
            'subcommand': 'search',
            'options': {'source': 'library'},
          },
          {
            'command': 'agent-skills',
            'subcommand': 'get',
            'options': {'source': 'library', 'source_id': 'lib_1'},
          },
          {
            'command': 'agent-skills',
            'subcommand': 'install',
            'options': {'source': 'library', 'source_id': 'lib_1'},
          },
        ]) {
          agentSkillCommands.clear();
          final result = await toolManager.executeTool(
            name: 'Run',
            input: input,
            callId: 'call_run_agent_skills_invalid_source',
          );

          expect(result['ok'], isFalse);
          expect(
            result['content'],
            contains('invalid agent skill source: library'),
          );
          expect(
            result['content'],
            contains('Supported: official, marketplace'),
          );
          expect(agentSkillCommands, isEmpty);
        }
      },
    );

    test(
      'agent-skills unknown subcommand redirects to its bundled skill',
      () async {
        agentSkillCommands.clear();
        final result = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-skills',
            'subcommand': 'frobnicate',
            'options': {},
          },
          callId: 'call_run_agent_skills_unknown',
        );

        expect(result['ok'], isFalse);
        expect(result['exit_code'], 127);
        expect(
          result['content'],
          contains('unknown agent-skills command: frobnicate'),
        );
        expect(result['content'], contains('系统管理'));
        expect(result['content'], isNot(contains('Available:')));
        expect(agentSkillCommands, isEmpty);
      },
    );

    test('agent-skills help redirects to its bundled skill', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {'command': 'help', 'subcommand': 'agent-skills'},
        callId: 'call_run_agent_skills_help',
      );

      expect(result['ok'], isTrue);
      expect(result['content'], contains('系统管理'));
      expect(result['content'], isNot(contains('options={')));
    });

    test('routes agent-rules create through Run subcommand', () async {
      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-rules',
          'subcommand': 'create',
          'options': {'name': '章节字数', 'content': '4000-5000 字'},
        },
        callId: 'call_run_agent_rules',
      );

      expect(result['ok'], isTrue);
      expect(result['command'], 'agent-rules create');
      expect(result['name'], '章节字数');
      expect(result['created'], isTrue);
      expect(result, isNot(contains('path')));
      expect(result['read_command'], {
        'tool': 'Run',
        'input': {
          'command': 'agent-rules',
          'subcommand': 'read',
          'options': {'name': '章节字数'},
        },
      });

      final rules = await db.agentRuleDao.getAll();
      expect(rules, hasLength(1));
      expect(rules.single.name, '章节字数');
      expect(rules.single.content, '4000-5000 字');
    });

    test('routes agent-rules read through Run subcommand', () async {
      await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-rules',
          'subcommand': 'create',
          'options': {'name': '章节字数', 'content': '4000-5000 字'},
        },
        callId: 'call_run_agent_rules_create_for_read',
      );

      final result = await toolManager.executeTool(
        name: 'Run',
        input: {
          'command': 'agent-rules',
          'subcommand': 'read',
          'options': {'name': '章节字数'},
        },
        callId: 'call_run_agent_rules_read',
      );

      expect(result['ok'], isTrue);
      expect(result['command'], 'agent-rules read');
      expect(result['name'], '章节字数');
      expect(result['content'], '4000-5000 字');
      expect(result['enabled'], isTrue);
      expect(result, isNot(contains('path')));
      expect(result['hint'], contains('Run command=agent-rules'));
      expect(result['hint'], contains('subcommand=read'));
    });

    test(
      'agent rules reject Remove and remain deletable through Run',
      () async {
        for (final name in ['目标规则', '保留规则']) {
          await toolManager.executeTool(
            name: 'Run',
            input: {
              'command': 'agent-rules',
              'subcommand': 'create',
              'options': {'name': name, 'content': '规则内容'},
            },
          );
        }
        final before = (await db.select(db.agentRules).get())
            .map((rule) => rule.toJson())
            .toList();
        final rejected = await toolManager.executeTool(
          name: 'Remove',
          input: {'path': '.agents/rules/目标规则', 'force': true},
        );
        expect(rejected['error_code'], 'invalid_argument');
        expect(
          (await db.select(db.agentRules).get())
              .map((rule) => rule.toJson())
              .toList(),
          before,
        );
        expect(await db.select(db.workingChanges).get(), isEmpty);

        final deleted = await toolManager.executeTool(
          name: 'Run',
          input: {
            'command': 'agent-rules',
            'subcommand': 'delete',
            'options': {'name': '目标规则'},
          },
        );
        expect(deleted['ok'], isTrue);
        expect(deleted['deleted'], isTrue);
        expect(deleted['name'], '目标规则');
        expect((await db.agentRuleDao.getAll()).map((rule) => rule.name), [
          '保留规则',
        ]);
        expect(await db.select(db.workingChanges).get(), isEmpty);
      },
    );

    test('sessions forwards fresh execution context on every call', () async {
      final service = NovelContentService(db);
      final calls = <Map<String, dynamic>>[];
      final manager = AiToolManager(
        service,
        workingOverlayService: WorkingOverlayService(
          db,
          service,
          novelWriteService: buildNovelWriteService(appDb),
          readNovel: appDb.novelDao.get,
        ),
        sessionId: 'parent',
        sourceSessionId: 'old-source',
        sessionsCommandCallback:
            (action, options, {currentSessionId, sourceSessionId}) async {
              calls.add({
                'action': action,
                'options': options,
                'current': currentSessionId,
                'source': sourceSessionId,
              });
              return {'ok': true, 'entries': []};
            },
      )..registerAllTools();
      addTearDown(manager.dispose);
      for (final child in ['child-1', 'child-2']) {
        final result = await manager.executeTool(
          name: 'Run',
          input: {
            'command': 'sessions',
            'subcommand': 'read',
            'options': {'scope': 'current'},
          },
          context: ToolExecutionContext(
            sessionId: child,
            sourceSessionId: 'parent',
          ),
        );
        expect(result['ok'], true);
        expect(result['entries'], isEmpty);
        expect(result, isNot(contains('data')));
        expect(result, isNot(contains('output')));
      }
      expect(calls.map((c) => c['current']), ['child-1', 'child-2']);
      expect(calls.map((c) => c['source']), ['parent', 'parent']);
      expect(calls.first['options'], {'scope': 'current'});
    });
    test(
      'sessions unavailable is explicit and history is an ordinary unknown command',
      () async {
        final missing = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'sessions', 'subcommand': 'list'},
        );
        expect(missing['error_code'], 'unavailable');
        final old = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'history', 'subcommand': 'search'},
        );
        expect(old['exit_code'], 127);
        expect(old['error'], 'unknown command: history');
      },
    );
    test(
      'sessions help publishes four commands and complete filtering contract',
      () async {
        final help = await toolManager.executeTool(
          name: 'Run',
          input: {'command': 'help', 'subcommand': 'sessions'},
        );
        expect(help['ok'], true);
        for (final token in [
          'list',
          'read',
          'search',
          'get',
          'source (default)',
          'current',
          'scope=work',
          'kinds',
          'max_chars',
          'next_cursor',
          'tool_status',
        ]) {
          expect(help['content'], contains(token));
        }
        expect(help['content'], isNot(contains('include-tool-results')));
      },
    );

    test('Run input schema keeps command fields at the top level', () {
      final runDef = toolManager.allToolDefs().singleWhere(
        (tool) => tool.name == 'Run',
      );

      expect(
        runDef.inputSchema['properties'],
        allOf(contains('command'), contains('subcommand'), contains('options')),
      );
    });
  });
}

/// ffmpeg execute 固定后台执行；拿到回执后等待同一 run 结束，同步命令原样返回。
Future<Map<String, dynamic>> _settled(
  ToolOperationManager operations,
  ToolExecutionContext context,
  Future<Map<String, dynamic>> response,
) async {
  final receipt = await response;
  final runId = receipt['run_id'];
  if (runId is! String || receipt['background'] != true) {
    return receipt;
  }
  return waitPastApproval(operations, runId, context);
}
