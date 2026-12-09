"""Unit tests for deterministic RAG citation verification in src/rag_api.py."""

from src.rag_api import verify_and_clean_citations


SAMPLE_SOURCES = [
    {
        "document_id": "FAO-CROPS-018",
        "original_page_number": 27,
        "title": "سلسلة القيمة وتقليل الفاقد والمهدر من الطماطم في مصـر",
        "organization": "FAO",
    },
    {
        "document_id": "FAO-CROPS-013",
        "original_page_number": 26,
        "title": "دليل المزارع للمعاملات الزراعية الجيدة لزراعة البطاطا",
        "organization": "FAO",
    },
]


def test_keeps_valid_doc_and_page_citations():
    answer = (
        "تحتاج الطماطم إلى 16 عنصراً غذائياً [FAO-CROPS-018, p. 27] "
        "بينما يبدأ نقص النيتروجين في البطاطا من الأوراق السفلى [FAO-CROPS-013, ص 26]."
    )
    cleaned, audit = verify_and_clean_citations(answer, SAMPLE_SOURCES)

    assert "[FAO-CROPS-018, p. 27]" in cleaned
    assert "[FAO-CROPS-013, p. 26]" in cleaned
    assert audit["all_citations_verified"] is True
    assert audit["removed_unsupported_citations"] == []
    assert audit["valid_citations"] == [
        "[FAO-CROPS-018, p. 27]",
        "[FAO-CROPS-013, p. 26]",
    ]


def test_removes_hallucinated_document_id_and_wrong_page_number():
    answer = (
        "حقيقة صحيحة [FAO-CROPS-018, p. 27] "
        "وحقيقة بصفحة غير موجودة [FAO-CROPS-018, p. 99] "
        "ومصدر مخترع [FAO-FAKE-999, p. 3]."
    )
    cleaned, audit = verify_and_clean_citations(answer, SAMPLE_SOURCES)

    assert "[FAO-CROPS-018, p. 27]" in cleaned
    assert "p. 99" not in cleaned
    assert "FAO-FAKE-999" not in cleaned
    assert audit["all_citations_verified"] is False
    assert "[FAO-CROPS-018, p. 99]" in audit["removed_unsupported_citations"]
    assert "[FAO-FAKE-999, p. 3]" in audit["removed_unsupported_citations"]


def test_normalizes_valid_numeric_chunk_citations_and_strips_invalid_ones():
    answer = (
        "نص من المصدر الأول [1, p. 27] "
        "ونص من المصدر الثاني [2] "
        "ومرجع برقم خاطئ [9, p. 12] "
        "وصفحة خاطئة للمصدر الأول [1, p. 55]."
    )
    cleaned, audit = verify_and_clean_citations(answer, SAMPLE_SOURCES)

    assert "[FAO-CROPS-018, p. 27]" in cleaned
    assert "[FAO-CROPS-013, p. 26]" in cleaned
    assert "[9, p. 12]" not in cleaned
    assert "[1, p. 55]" not in cleaned
    assert audit["all_citations_verified"] is False
    assert "[9, p. 12]" in audit["removed_unsupported_citations"]
    assert "[1, p. 55]" in audit["removed_unsupported_citations"]


def test_strips_truncated_trailing_citation_fragment():
    answer = "يتوقف التسميد على خواص التربة ونظام الري [FAO-CROPS"
    cleaned, audit = verify_and_clean_citations(answer, SAMPLE_SOURCES)

    assert cleaned == "يتوقف التسميد على خواص التربة ونظام الري"
    assert "[FAO" not in cleaned
    assert audit["all_citations_verified"] is True
