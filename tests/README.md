# tests

## Unit test (nessun modello necessario)

```bash
python3 -m unittest discover -s tests -v
```

`test_router.py` copre registro, decisioni del router, e soprattutto le regole
del composer sulla cache KV: prefisso identico tra turni, add-on mai scaricati,
retry identico, nuova conversazione pulita, contenuti multi-part, e il proxy
(inoltro, header `X-Router-*`, pass-through degli altri endpoint) contro un
finto llama-server.

`discover` include anche i moduli nuovi: `test_examples.py` (copertura del
dataset reale), `test_handwriting.py` (richiesta OCRia-1, alias, fence) e
`test_ocr_verify.py` (helper del harness OCR). `./ai test`, più sotto, è lo
smoke test col modello vero: non lo sostituisce.

## Test con modelli reali

```bash
./ai test                 # skill + config + registro + smoke test per ruolo
./ai test --skills-only   # solo controlli statici
./ai route-eval -v        # accuratezza del router su router/examples/smoke.jsonl
./scripts/test-ocr.sh           # OCR stampa: parse -> rag-index -> kb_search
./scripts/test-handwriting.sh   # OCR manoscritto: swap OCRia-1 (~5.8 GB, ~7 GB RAM)
```

`test-handwriting.sh` richiede `./ai download ocria` e una build di llama.cpp
>= `33aeb17`; usa la fixture pubblica in `tests/fixtures/ocr/`.

`./ai test` avvia llama-server su una porta privata (8091) e manda un prompt
anche attraverso il router: non tocca uno stack già avviato. Usa lo stesso
`--chat-template-file` di `./ai start` e verifica il **tool calling**: un
modello che non emette `tool_calls` è un FAIL (l'agente `ai` e gli MCP server
non funzionerebbero).

> `router/examples/smoke.jsonl` è **illustrativo**: i casi non-CTF sono stati
> scritti a mano assieme alle keyword che li valutano, quindi il punteggio di
> `route-eval` non è una misura indipendente. `router/examples/real.jsonl`
> contiene invece prompt reali di tutte le categorie (CTF, coding, sysadmin):
> è l'eval indipendente, e `tests/test_examples.py` ne controlla la copertura.
