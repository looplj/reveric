// 职责: 合并同目录纯单元测试入口，减少独立 Dart Isolate 加载开销。
import 'package:flutter_test/flutter_test.dart';

import 'agent_dispatcher_cases.dart' as t0_agent_dispatcher;
import 'config_cases.dart' as t1_config;
import 'data_cases.dart' as t2_data;
import 'files_cases.dart' as t3_files;
import 'host_cases.dart' as t4_host;
import 'http_cases.dart' as t5_http;
import 'marketplace_cases.dart' as t6_marketplace;
import 'media_cases.dart' as t7_media;
import 'package_archive_cases.dart' as t8_package_archive;
import 'prompt_queue_cases.dart' as t9_prompt_queue;
import 'source_map_cases.dart' as t10_source_map;
import 'sqlite_cases.dart' as t11_sqlite;
import 'sqlite_worker_cases.dart' as t12_sqlite_worker;
import 'storage_cases.dart' as t13_storage;
import 'tasks_cases.dart' as t14_tasks;

void main() {
  group('agent_dispatcher', t0_agent_dispatcher.main);
  group('config', t1_config.main);
  group('data', t2_data.main);
  group('files', t3_files.main);
  group('host', t4_host.main);
  group('http', t5_http.main);
  group('marketplace', t6_marketplace.main);
  group('media', t7_media.main);
  group('package_archive', t8_package_archive.main);
  group('prompt_queue', t9_prompt_queue.main);
  group('source_map', t10_source_map.main);
  group('sqlite', t11_sqlite.main);
  group('sqlite_worker', t12_sqlite_worker.main);
  group('storage', t13_storage.main);
  group('tasks', t14_tasks.main);
}
