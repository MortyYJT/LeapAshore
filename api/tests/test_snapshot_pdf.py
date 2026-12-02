"""A PDF answer is stored as its text (#111): many programs list their documents in a PDF."""

import json

from app.collect import snapshot


def tiny_pdf(lines: list[str]) -> bytes:
    """A one-page PDF with `lines` in Helvetica, built by hand so the test needs no PDF writer."""
    text = "BT /F1 12 Tf 72 720 Td 14 TL " + " ".join(f"({line}) Tj T*" for line in lines) + " ET"
    objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
        f"<< /Length {len(text)} >>\nstream\n{text}\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out, offsets = b"%PDF-1.4\n", []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n{body}\nendobj\n".encode()
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    out += "".join(f"{offset:010d} 00000 n \n" for offset in offsets).encode()
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return out


LINES = ["Supporting Documents", "A CV and two academic references are required."]


def test_a_pdf_body_becomes_its_text():
    body = snapshot.decode_body(tiny_pdf(LINES), "application/pdf", None)
    text = snapshot.html_to_text(body)
    for line in LINES:
        assert line in text


def test_a_pdf_is_known_by_its_bytes_whatever_the_header_says():
    body = snapshot.decode_body(tiny_pdf(LINES), "application/octet-stream", None)
    assert "A CV and two academic references are required." in snapshot.html_to_text(body)


def test_html_is_decoded_as_before():
    assert snapshot.decode_body("<p>Bonjour é</p>".encode("latin-1"), "text/html", "latin-1") == "<p>Bonjour é</p>"


def test_an_unreadable_pdf_is_an_empty_page_not_a_crash_or_a_missing_one():
    body = snapshot.decode_body(b"%PDF-1.4 truncated", "application/pdf", None)
    assert body, "an empty body would be refused as a failed fetch; a scan is a page with no text"
    assert snapshot.html_to_text(body).strip() == ""


def test_a_stored_pdf_snapshot_says_so(tmp_path):
    body = snapshot.decode_body(tiny_pdf(LINES), "application/pdf", None)
    meta = snapshot.save_snapshot("example-school", "https://example.test/docs.pdf", "https://example.test/docs.pdf",
                                  200, "application/pdf", body, root=tmp_path)
    stored = json.loads((tmp_path / "example-school" / f"{meta['sha256']}.json").read_text())
    assert stored["content_type"] == "application/pdf"
    assert "two academic references" in (tmp_path / "example-school" / f"{meta['sha256']}.txt").read_text()
