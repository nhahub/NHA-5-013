class RagSource {
  final String documentId;
  final String chunkId;
  final String title;
  final String organization;
  final int pageNumber;
  final String category;
  final String language;
  final int? publicationYear;
  final String egyptianRelevance;
  final String sourceUrl;
  final double? rrfScore;
  final double? denseCosineSim;
  final bool currencyReviewFlag;
  final String snippet;

  const RagSource({
    required this.documentId,
    required this.chunkId,
    required this.title,
    required this.organization,
    required this.pageNumber,
    required this.category,
    required this.language,
    this.publicationYear,
    required this.egyptianRelevance,
    required this.sourceUrl,
    this.rrfScore,
    this.denseCosineSim,
    this.currencyReviewFlag = false,
    required this.snippet,
  });

  factory RagSource.fromJson(Map<String, dynamic> json) {
    return RagSource(
      documentId: (json['document_id'] ?? '').toString(),
      chunkId: (json['chunk_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      organization: (json['organization'] ?? '').toString(),
      pageNumber: (json['original_page_number'] as num?)?.toInt() ?? 0,
      category: (json['category'] ?? '').toString(),
      language: (json['language'] ?? '').toString(),
      publicationYear: (json['publication_year'] as num?)?.toInt(),
      egyptianRelevance: (json['egyptian_relevance'] ?? '').toString(),
      sourceUrl: (json['source_url'] ?? '').toString(),
      rrfScore: (json['rrf_score'] as num?)?.toDouble(),
      denseCosineSim: (json['dense_cosine_sim'] as num?)?.toDouble(),
      currencyReviewFlag: json['currency_review_flag'] == true,
      snippet: (json['snippet'] ?? '').toString(),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final List<String>? suggestedActions;
  final List<RagSource>? sources;
  final bool isError;
  final String? provider;
  final bool supported;

  const ChatMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.suggestedActions,
    this.sources,
    this.isError = false,
    this.provider,
    this.supported = true,
  });
}
