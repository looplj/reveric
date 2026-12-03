// 职责: 从社区接口读取群列表和二维码，并校验邀请数据。
// 关联文件:
//   lib/shared/providers/community_group_providers.dart
//   lib/shared/widgets/community_group_dialog.dart
//   lib/shared/app_config.dart

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../logger/app_logger.dart';

final _log = AppLogger.forModule('CommunityGroups');

sealed class CommunityGroup {
  const CommunityGroup(this.name);

  final String name;
  Uri? get imageUrl;
}

class QqCommunityGroup extends CommunityGroup {
  const QqCommunityGroup(
    super.name,
    this.number,
    this.joinUrl, {
    this.imageUrl,
  });

  final String number;
  final Uri joinUrl;
  @override
  final Uri? imageUrl;
}

class WechatCommunityGroup extends CommunityGroup {
  const WechatCommunityGroup(super.name, this.imageUrl, this.expiresAt);

  @override
  final Uri imageUrl;
  final DateTime expiresAt;

  bool get isExpired => !DateTime.now().isBefore(expiresAt);
}

class CommunityGroupService {
  const CommunityGroupService({
    required this.endpoint,
    required this.createClient,
  });

  final Uri endpoint;
  final Future<http.Client> Function() createClient;
  static final _qqNumber = RegExp(r'^[0-9]+$');
  static final _qrPath = RegExp(
    r'^/v1/community/qr/[a-zA-Z0-9][a-zA-Z0-9_-]*\.png$',
  );

  Future<List<CommunityGroup>> loadGroups() async {
    final response = await _get(endpoint, 'application/json');
    try {
      final payload = jsonDecode(utf8.decode(response.bodyBytes));
      if (payload is! Map<String, dynamic> || payload['groups'] is! List) {
        throw const FormatException('Expected a community groups array');
      }
      return List.unmodifiable((payload['groups'] as List).map(_parseGroup));
    } catch (error, stack) {
      _log.error(
        'Invalid community response url=$endpoint status=${response.statusCode}',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<Uint8List> loadQrImage(Uri url) async {
    final response = await _get(url, 'image/png');
    if (response.headers['content-type']?.split(';').first != 'image/png' ||
        response.bodyBytes.isEmpty) {
      _log.warning('Invalid QR image url=$url status=${response.statusCode}');
      throw const FormatException('Expected a PNG QR image');
    }
    return response.bodyBytes;
  }

  CommunityGroup _parseGroup(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected a community group object');
    }
    final name = _field(value, 'name');
    switch (value['type']) {
      case 'qq':
        final number = _field(value, 'group_number');
        final url = Uri.parse(_field(value, 'join_url'));
        if (!_qqNumber.hasMatch(number) ||
            url.scheme != 'https' ||
            url.authority != 'qm.qq.com' ||
            url.path.isEmpty) {
          throw const FormatException('Invalid QQ invite');
        }
        return QqCommunityGroup(
          name,
          number,
          url,
          imageUrl: value['qr_image_url'] == null ? null : _parseQrUrl(value),
        );
      case 'wechat':
        return WechatCommunityGroup(
          name,
          _parseQrUrl(value),
          DateTime.parse(_field(value, 'expires_at')),
        );
      default:
        throw const FormatException('Unrecognized community group type');
    }
  }

  Uri _parseQrUrl(Map<String, dynamic> group) {
    final path = _field(group, 'qr_image_url');
    if (!_qrPath.hasMatch(path)) {
      throw const FormatException('Invalid community QR image path');
    }
    return endpoint.resolve(path);
  }

  String _field(Map<String, dynamic> group, String field) {
    final value = group[field];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Invalid community field: $field');
    }
    return value;
  }

  Future<http.Response> _get(Uri url, String accept) async {
    http.Client? client;
    try {
      client = await createClient();
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['Accept'] = accept;
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        final detail = utf8.decode(
          response.bodyBytes.take(512).toList(),
          allowMalformed: true,
        );
        throw http.ClientException('HTTP ${response.statusCode}: $detail', url);
      }
      return response;
    } catch (error, stack) {
      _log.error(
        'Community request failed url=$url',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    } finally {
      client?.close();
    }
  }
}
