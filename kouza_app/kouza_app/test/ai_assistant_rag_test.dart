import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:agrihelper/screens/ai_assistant/ask_kooza_screen.dart';
import 'package:agrihelper/services/ai_assistant_service.dart';

void main() {
  testWidgets('AskKoozaScreen renders RAG answer, real citations, and clears chat',
      (WidgetTester tester) async {
    final mockClient = MockClient((request) async {
      expect(request.url.path, '/api/v1/rag/ask');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['question'], isNotEmpty);

      return http.Response(
        jsonEncode({
          'status': 'ok',
          'supported': true,
          'provider': 'gemini',
          'model': 'gemini-3.5-flash-lite',
          'answer':
              'للأراضي المالحة يُنصح بتحسين الصرف وغسيل الأملاح واختيار محاصيل متحملة مثل النخيل [FAO-SOIL-005, p. 11].',
          'sources': [
            {
              'document_id': 'FAO-SOIL-005',
              'chunk_id': 'FAO-SOIL-005-P011-C005',
              'title': 'ملوحة التربة',
              'organization': 'FAO',
              'original_page_number': 11,
              'category': 'soil',
              'language': 'Arabic',
              'publication_year': 2024,
              'egyptian_relevance': 'EGYPT_REGIONALLY_APPLICABLE',
              'source_url': 'https://doi.org/10.4060/cd3029ar',
              'rrf_score': 0.0111,
              'dense_cosine_sim': 0.5664,
              'currency_review_flag': false,
              'snippet': 'تربة عالية النفاذية ومحصول متحمل للملوحة',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final service = AiAssistantService(
      client: mockClient,
      baseUrl: 'http://127.0.0.1:8000',
    );

    await tester.pumpWidget(
      MaterialApp(home: AskKoozaScreen(aiService: service)),
    );

    // Enter question and press send
    await tester.enterText(
      find.byType(TextField),
      'إيه أفضل محصول ممكن أزرعه في أرض فيها نسبة ملوحة عالية؟',
    );
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    // Verify answer and real source citation card appear
    expect(find.textContaining('FAO-SOIL-005'), findsWidgets);
    expect(find.textContaining('المصادر الرسمية الموثقة (1)'), findsOneWidget);
    expect(find.textContaining('ملوحة التربة'), findsOneWidget);

    // Clear conversation
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.textContaining('المصادر الرسمية الموثقة'), findsNothing);
  });

  testWidgets('AskKoozaScreen handles backend HTTP error without mocked advice',
      (WidgetTester tester) async {
    final errClient = MockClient((_) async => http.Response('error', 503));
    final service = AiAssistantService(
      client: errClient,
      baseUrl: 'http://127.0.0.1:8000',
    );

    await tester.pumpWidget(
      MaterialApp(home: AskKoozaScreen(aiService: service)),
    );

    await tester.enterText(find.byType(TextField), 'سؤال تجريبي');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    expect(find.textContaining('503'), findsOneWidget);
    expect(find.textContaining('المصادر الرسمية الموثقة'), findsNothing);
  });
}
