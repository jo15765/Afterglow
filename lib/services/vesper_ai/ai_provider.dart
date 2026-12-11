import 'dart:convert';

import 'package:http/http.dart' as http;

import 'gemini_provider.dart';
import 'openai_provider.dart';
import 'vesper_tools.dart';

typedef VesperToolRunner = Future<Map<String, Object?>> Function(
    String name, Map<String, Object?> args);

class AiProviderError implements Exception {
  AiProviderError(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class AiProvider {

  String get id;

  Future<String> send(String text,
      {required String system,
      required List<VesperTool> tools,
      required VesperToolRunner runTool,
      int maxRounds = 8});

  void reset();

  static AiProvider? fromSettings(
      {required String? provider,
      required String? model,
      required String? apiKey,
      required String? baseUrl,
      http.Client? client}) {
    final key = apiKey?.trim() ?? '';
    final m = model?.trim() ?? '';
    switch (provider) {
      case 'openai':
        final base = (baseUrl?.trim().isNotEmpty ?? false)
            ? baseUrl!.trim()
            : OpenAiProvider.defaultBaseUrl;

        if (m.isEmpty ||
            (key.isEmpty && base == OpenAiProvider.defaultBaseUrl)) {
          return null;
        }
        return OpenAiProvider(
            apiKey: key, model: m, baseUrl: base, client: client);
      case 'gemini':
        if (key.isEmpty) return null;
        return GeminiProvider(
            apiKey: key,
            model: m.isEmpty ? GeminiProvider.defaultModel : m,
            client: client);
    }
    return null;
  }
}

String toolResultText(Map<String, Object?> result) => jsonEncode(result);

AiProviderError httpError(String provider, http.Response res) {
  final code = res.statusCode;
  String detail = '';
  try {
    final body = jsonDecode(res.body);
    final err = body is Map ? body['error'] : null;
    final msg = err is Map ? err['message'] : (err is String ? err : null);
    if (msg is String) {
      detail = msg.length > 160 ? '${msg.substring(0, 160)}…' : msg;
    }
  } catch (_) {}
  final words = switch (code) {
    400 => 'The AI could not read the request',
    401 || 403 => 'The AI key was refused',
    404 => 'The AI model was not found (check its name)',
    429 => 'The AI is busy or out of credit, try again later',
    >= 500 => 'The AI service is having trouble, try again later',
    _ => 'The AI answered with an error',
  };
  return AiProviderError(
      '$words ($provider HTTP $code${detail.isEmpty ? '' : ': $detail'}).');
}
