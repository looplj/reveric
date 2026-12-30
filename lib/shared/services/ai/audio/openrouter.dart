// 职责: 处理 OpenRouter 语音二进制回执和 Lyria 音乐的 SSE 音频分片。
// 关联文件:
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/request.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../../../models/audio/exception.dart';
import '../../../models/audio/request.dart';
import '../../../models/audio/music.dart';
import 'client.dart';

class OpenRouterAudioClient extends AudioClient {
  OpenRouterAudioClient(
    super.client,
    super.apiKey, {
    required super.providerType,
    super.timeout,
  });
  @override
  Uri get requestUrl => Uri.parse('https://openrouter.ai/api/v1/audio/speech');
  @override
  Uri submissionUrl(AudioRequest request) =>
      MusicProtocol.openrouter.lookup(request.modelId) == MusicModel.lyria
      ? requestUrl.resolve('/api/v1/chat/completions')
      : requestUrl;
  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};
  @override
  Map<String, dynamic> encode(
    AudioRequest request, {
    List<Uint8List> references = const [],
  }) {
    if (MusicProtocol.openrouter.lookup(request.modelId) == MusicModel.lyria) {
      return {
        'model': request.modelId,
        'modalities': ['audio', 'text'],
        'stream': true,
        'messages': [
          {
            'role': 'user',
            'content': MusicModel.lyria.prompt(
              request.prompt,
              request.parameters.lyrics,
            ),
          },
        ],
      };
    }
    if (!{'pcm', 'mp3'}.contains(request.parameters.responseFormat)) {
      throw const AudioException('invalid_config');
    }
    if (references.length != request.references.length) {
      throw const AudioException('invalid_config');
    }
    return {
      'model': request.modelId,
      'input': request.prompt,
      if (request.parameters.voice?.isNotEmpty == true)
        'voice': request.parameters.voice,
      if (request.parameters.instructions?.isNotEmpty == true)
        'instructions': request.parameters.instructions,
      'response_format': request.parameters.responseFormat,
      if (references.isNotEmpty)
        'input_references': [
          for (var i = 0; i < references.length; i++)
            if (request.references[i].kind == 'image')
              {
                'type': 'image_url',
                'image_url': {
                  'url':
                      'data:${request.references[i].mimeType};base64,${base64Encode(references[i])}',
                },
              }
            else
              {
                'type': 'input_audio',
                'input_audio': {
                  'data':
                      'data:${request.references[i].mimeType};base64,${base64Encode(references[i])}',
                },
              },
        ],
    };
  }

  @override
  AudioGenerationResult decodeBinaryResult(
    Uint8List bytes,
    Map<String, String> headers,
    AudioRequest request,
  ) {
    // https://openrouter.ai/docs/api/api-reference/tts/create-speech
    // The PCM wire contract is signed 16-bit little-endian; rate and channel
    // count are supplied in Content-Type, not inferred from the model ID.
    final type = ContentType.parse(headers['content-type'] ?? '');
    if (MusicProtocol.openrouter.lookup(request.modelId) == MusicModel.lyria) {
      if (type.mimeType != 'text/event-stream') {
        throw const FormatException('Expected OpenRouter music stream');
      }
      bytes = _musicBytes(bytes);
      return _mp3(bytes);
    }
    if (request.parameters.responseFormat == 'mp3') {
      if (type.mimeType != 'audio/mpeg') {
        throw const FormatException('Invalid OpenRouter MP3 MIME');
      }
      return _mp3(bytes);
    }
    final rate = int.tryParse(type.parameters['rate'] ?? '');
    final channels = int.tryParse(type.parameters['channels'] ?? '');
    if (request.parameters.responseFormat != 'pcm' ||
        type.mimeType != 'audio/pcm' ||
        rate == null ||
        rate <= 0 ||
        channels == null ||
        channels <= 0 ||
        channels > 32767 ||
        rate * channels * 2 > 0xffffffff ||
        bytes.isEmpty ||
        bytes.length % (channels * 2) != 0) {
      throw const FormatException('Invalid OpenRouter PCM response');
    }
    final wav = Uint8List(44 + bytes.length);
    final header = ByteData.sublistView(wav);
    wav.setRange(0, 4, ascii.encode('RIFF'));
    header.setUint32(4, 36 + bytes.length, Endian.little);
    wav.setRange(8, 16, ascii.encode('WAVEfmt '));
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, rate, Endian.little);
    header.setUint32(28, rate * channels * 2, Endian.little);
    header.setUint16(32, channels * 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    wav.setRange(36, 40, ascii.encode('data'));
    header.setUint32(40, bytes.length, Endian.little);
    wav.setRange(44, wav.length, bytes);
    return AudioGenerationResult(wav);
  }

  AudioGenerationResult _mp3(Uint8List bytes) {
    final id3 =
        bytes.length >= 3 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33;
    final frame =
        bytes.length >= 4 && bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0;
    if (!id3 && !frame) {
      throw const FormatException('Invalid OpenRouter MP3 response');
    }
    return AudioGenerationResult(bytes);
  }

  // 每个 SSE 音频片段独立编码，拼接 Base64 字符串会破坏分片末尾的填充。
  Uint8List _musicBytes(Uint8List body) {
    final result = BytesBuilder(copy: false);
    for (final line in const LineSplitter().convert(utf8.decode(body))) {
      if (!line.startsWith('data:')) {
        continue;
      }
      final payload = line.substring(5).trim();
      if (payload == '[DONE]') {
        if (result.isEmpty) {
          throw const FormatException('Missing OpenRouter music audio');
        }
        return result.takeBytes();
      }
      final event = jsonDecode(payload) as Map<String, dynamic>;
      final choice = (event['choices'] as List?)?.firstOrNull;
      if (event['error'] != null || choice?['finish_reason'] == 'error') {
        throw AudioException(
          'rejected',
          providerMessage: providerMessage(event),
        );
      }
      final data = choice?['delta']?['audio']?['data'];
      if (data is String && data.isNotEmpty) {
        result.add(base64Decode(data));
      }
    }
    throw const FormatException('Incomplete OpenRouter music stream');
  }

  @override
  AudioGenerationResult decodeResult(Map<String, dynamic> json) =>
      throw const FormatException('Expected OpenRouter binary PCM audio');
}
