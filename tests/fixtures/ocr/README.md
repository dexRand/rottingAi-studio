# OCR fixtures

Used by `scripts/test-ocr.sh` (printed path) and `scripts/test-handwriting.sh`
(OCRia-1 swap). All are small, self-contained and contain unique markers so the
test can prove the text actually survived parse → RAG → `kb_search`.

| File | Marker | Origin / license |
|---|---|---|
| `ocr-table.png` | `ZQ7394FERRET` | synthetic table created for the OCR harness |
| `native-text.docx` | `XK4268OTTER` | synthetic DOCX with a native text layer |
| `handwriting-letter-1853.png` | `turbina`, `Genova`, `Gandolfo`, `1853` | [Lettera di Giovanni Ansaldo, prima pagina, 1853](https://commons.wikimedia.org/wiki/File:Lettera_di_Giovanni_Ansaldo,_prima_pagina,_1853.jpg), Wikimedia Commons, **public domain** |

The handwriting fixture is a dense 19th-century Italian cursive page: OCR is
expected to be usable but not word-perfect, so the test requires at least two
of the marker words instead of an exact transcription.
