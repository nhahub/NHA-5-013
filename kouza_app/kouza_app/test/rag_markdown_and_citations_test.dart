import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:agrihelper/screens/ai_assistant/ask_kooza_screen.dart';
import 'package:agrihelper/services/ai_assistant_service.dart';
import 'package:agrihelper/widgets/rag_markdown_text.dart';

void main() {
  group('RagMarkdownText rendering', () {
    testWidgets(
      'renders Arabic RTL headings, bold, numbered & bullet lists, and inline citations with zero raw Markdown markers',
      (WidgetTester tester) async {
        const sampleArabic = '''
### 1. أسباب اصفرار أوراق الطماطم
* **زيادة معدلات الري:** يتم خفض الري تدريجياً مع رش **المغنيسيوم** [FAO-CROPS-018, p. 27].
* **مقارنة النيتروجين والكبريت:** يبدأ نقص النيتروجين من الأوراق السفلى [FAO-CROPS-013, p. 26].

1. تحديد **نوع التربة** والمحصول السابق.
2. توزيع التسميد على دفعات منتظمة.

> ملاحظة: لم يرد تفصيل لنقص الحديد في الطماطم.
''';

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: RagMarkdownText(data: sampleArabic),
              ),
            ),
          ),
        );

        // Directionality should be RTL for Arabic content
        expect(RagMarkdownText.detectDirection(sampleArabic), TextDirection.rtl);
        final dirWidget = tester.widget<Directionality>(
          find.descendant(
            of: find.byType(RagMarkdownText),
            matching: find.byType(Directionality),
          ).first,
        );
        expect(dirWidget.textDirection, TextDirection.rtl);

        // Clean heading text rendered without '###'
        expect(find.textContaining('1. أسباب اصفرار أوراق الطماطم'), findsOneWidget);
        expect(find.textContaining('###'), findsNothing);

        // Clean bold and list text rendered without raw '**'
        expect(find.textContaining('**'), findsNothing);
        expect(find.textContaining('زيادة معدلات الري:'), findsOneWidget);
        expect(find.textContaining('تحديد نوع التربة والمحصول السابق.'), findsOneWidget);

        // Inline citation pills rendered cleanly
        expect(find.text('FAO-CROPS-018, p. 27'), findsOneWidget);
        expect(find.text('FAO-CROPS-013, p. 26'), findsOneWidget);

        // Numbered list markers present
        expect(find.text('1. '), findsOneWidget);
        expect(find.text('2. '), findsOneWidget);
      },
    );

    testWidgets(
      'renders English LTR Markdown cleanly without raw markers',
      (WidgetTester tester) async {
        const sampleEnglish = '''
## Tomato Irrigation Guidelines
1. Monitor **leaf wilting** during midday [FAO-CROPS-018, p. 27].
- Reduce irrigation gradually if yellowing appears.
''';

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: RagMarkdownText(data: sampleEnglish),
            ),
          ),
        );

        expect(RagMarkdownText.detectDirection(sampleEnglish), TextDirection.ltr);
        expect(find.textContaining('Tomato Irrigation Guidelines'), findsOneWidget);
        expect(find.textContaining('##'), findsNothing);
        expect(find.textContaining('**'), findsNothing);
        expect(find.text('FAO-CROPS-018, p. 27'), findsOneWidget);
      },
    );
  });

  group('AskKoozaScreen upgraded source citation presentation', () {
    testWidgets(
      'displays document title, document ID, page number, organization, relevance, and snippet',
      (WidgetTester tester) async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'supported': true,
              'provider': 'gemini',
              'model': 'gemini-3.5-flash-lite',
              'answer':
                  '### توصية الري\n* خفض **معدلات الري** تدريجياً مع رش المغنيسيوم [FAO-CROPS-018, p. 27].',
              'sources': [
                {
                  'document_id': 'FAO-CROPS-018',
                  'chunk_id': 'FAO-CROPS-018-P027-C001',
                  'title': 'سلسلة القيمة وتقليل الفاقد والمهدر من الطماطم في مصـر',
                  'organization': 'FAO / MALR Egypt',
                  'original_page_number': 27,
                  'category': 'crops',
                  'language': 'Arabic',
                  'publication_year': 2021,
                  'egyptian_relevance': 'EGYPT_REGIONALLY_APPLICABLE',
                  'source_url': 'https://www.fao.org/documents/card/en/c/cb6573ar',
                  'rrf_score': 0.0294,
                  'dense_cosine_sim': 0.6102,
                  'currency_review_flag': false,
                  'snippet':
                      'في حالة اصفرار النبات نتيجة زيادة معدلات الري يتم خفض المعدلات تدريجياً مع رشة مغنيسيوم.',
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

        await tester.enterText(
          find.byType(TextField),
          'ما سبب اصفرار أوراق الطماطم؟',
        );
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpAndSettle();

        // No raw markdown symbols visible
        expect(find.textContaining('###'), findsNothing);
        expect(find.textContaining('**'), findsNothing);

        // Upgraded source citation card fields
        expect(find.text('FAO-CROPS-018'), findsOneWidget);
        expect(find.textContaining('صفحة 27'), findsOneWidget);
        expect(find.textContaining('سلسلة القيمة وتقليل الفاقد والمهدر من الطماطم'), findsOneWidget);
        expect(find.textContaining('FAO / MALR Egypt'), findsOneWidget);
        expect(find.textContaining('في حالة اصفرار النبات نتيجة زيادة معدلات الري'), findsOneWidget);
      },
    );
  });
}
