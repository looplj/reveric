// 职责: 解析 New API 模型目录。
// 关联文件:
//   lib/shared/services/ai/new_api.dart
//   lib/shared/models/gateway_chat_protocol.dart
import 'gateway_chat_protocol.dart';

typedef NewApiChatProtocol = GatewayChatProtocol;

class NewApiModel {
  const NewApiModel({required this.id, required this.endpointTypes});
  final String id;
  final Set<String> endpointTypes;

  factory NewApiModel.fromJson(Map<String, dynamic> json) => NewApiModel(
    id: json['id'] as String,
    endpointTypes: (json['supported_endpoint_types'] as List? ?? [])
        .cast<String>()
        .toSet(),
  );
}
