import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import '../core/config/api_config.dart';
import '../data/models/chat_message_model.dart';

/// Connects the native Flutter AI Agricultural Assistant screen to the
/// AgriSmart Phase 3B Hybrid RAG FastAPI backend (BAAI/bge-m3 + BM25 RRF + Gemini).
///
/// Zero API keys are stored in Flutter; all LLM and retrieval calls run on the backend.
class AiAssistantService {
  final http.Client _client;
  final String? _customBaseUrl;

  AiAssistantService({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _customBaseUrl = baseUrl;

  Uri get _askUri {
    if (_customBaseUrl != null && _customBaseUrl.isNotEmpty) {
      final clean = _customBaseUrl.endsWith('/')
          ? _customBaseUrl.substring(0, _customBaseUrl.length - 1)
          : _customBaseUrl;
      return Uri.parse('$clean/api/v1/rag/ask');
    }
    return ApiConfig.ragAskUri;
  }

  /// Sends the user's question + recent conversation history to the RAG backend
  /// and returns a real AI-generated response with verified source citations.
  Future<ChatMessage> getResponse(
    String userQuestion, {
    List<ChatMessage> history = const [],
    int topK = 5,
  }) async {
    final cleanQuestion = userQuestion.trim();
    if (cleanQuestion.isEmpty) {
      return ChatMessage(
        text: 'يرجى كتابة سؤالك الزراعي أولاً.',
        isUser: false,
        timestamp: DateTime.now(),
        isError: true,
        supported: false,
      );
    }

    // Build compact recent history (exclude welcome/error messages)
    final recentHistory = history
        .where((m) => !m.isError && m.text.trim().isNotEmpty)
        .toList();
    final tail = recentHistory.length > 4
        ? recentHistory.sublist(recentHistory.length - 4)
        : recentHistory;
    final historyPayload = tail
        .map((m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.text,
            })
        .toList();

    try {
      final response = await _client
          .post(
            _askUri,
            headers: const {
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'question': cleanQuestion,
              'history': historyPayload,
              'top_k': topK,
            }),
          )
          .timeout(const Duration(seconds: 60));

      if (response.statusCode != 200) {
        return ChatMessage(
          text:
              'تعذر الاتصال بخدمة المساعد الزراعي حالياً (رمز الخطأ: ${response.statusCode}). يُرجى المحاولة مرة أخرى.',
          isUser: false,
          timestamp: DateTime.now(),
          isError: true,
          supported: false,
        );
      }

      final Map<String, dynamic> data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final answer = (data['answer'] ?? '').toString().trim();
      final supported = data['supported'] != false;
      final provider = data['provider']?.toString();
      final rawSources = (data['sources'] as List<dynamic>?) ?? const [];
      final sources = rawSources
          .whereType<Map<String, dynamic>>()
          .map(RagSource.fromJson)
          .toList();

      return ChatMessage(
        text: answer.isNotEmpty
            ? answer
            : 'لم يتم استلام إجابة من الخادم. يُرجى المحاولة مرة أخرى.',
        isUser: false,
        timestamp: DateTime.now(),
        sources: sources,
        provider: provider,
        supported: supported,
        isError: answer.isEmpty,
      );
    } on TimeoutException {
      return ChatMessage(
        text:
            'انتهت مهلة الاتصال بخادم المساعد الزراعي. تأكد من تشغيل خادم AgriSmart RAG وحاول مرة أخرى.',
        isUser: false,
        timestamp: DateTime.now(),
        isError: true,
        supported: false,
      );
    } catch (_) {
      return ChatMessage(
        text:
            'تعذر الوصول إلى خادم المساعد الزراعي (${_askUri.host}:${_askUri.port}). تأكد من تشغيل خدمة الخلفية واتصال الشبكة.',
        isUser: false,
        timestamp: DateTime.now(),
        isError: true,
        supported: false,
      );
    }
  }
}
