# Scelta dei modelli

Criterio: 16 GB RAM (budget modello ~8–10 GB), CPU-only AVX2, **un solo modello
sempre caricato**, tool calling nativo, italiano, licenze permissive.

## Modello base

**Qwen3.5-9B Q4_K_M** (Apache 2.0, GGUF Unsloth, 5,68 GB) — candidato principale.

- Generalista recente con tool calling nativo e buon italiano: deve coprire
  coding, sysadmin e chat insieme, con la specializzazione data dagli add-on.
- **Thinking spento** di default (`BASE_REASONING="off"` in `roles.conf`): su CPU
  i token di ragionamento costano troppo per l'uso quotidiano.
- Misurato il 2026-12-18 su i5-8350U (build `33aeb17`, `llama-bench`): **14,59
  t/s** prompt (`pp512`) e **3,34 t/s** generazione (`tg128`) a 4 thread;
  13,69 / 3,36 a 8 thread. Da confermare sulla CPU di destinazione.

## Alternative (al posto di `base`, mai insieme)

- **`lite` — Qwen3.5-4B Q4_K_M** (2,74 GB): stessa famiglia, più veloce
  (~1,8× in prompt, ~1,6× in generazione a 4 thread: 25,85 / 5,19 t/s).
  Per macchine più deboli o se il 9B risulta troppo lento.

Il lavoro CTF/security non usa un modello separato: il router instrada sulla
categoria `ctf` e inietta l'add-on `ctf-triage`; per la profondità OpenCode
carica le skill `ctf-*` (vedi `[catalog]` in `addons/registry.toml`). Il modello
base Qwen3.5-9B ha tool calling nativo e, col triage iniettato, aiuta su exploit,
crack e challenge web senza rifiutare (verificato 2026-12-10), mentre rifiuta
solo le richieste chiaramente illegali fuori scope.

## Valutazione DeepHat-V1-7B e fine del modello ctf (2026-12-09/10)

`DeepHat/DeepHat-V1-7B` (Apache-2.0, ex WhiteRabbitNeo V3, stessa base
Qwen2.5-Coder-7B) è stato provato come sostituto del modello `ctf`. Misurato
sulla stessa macchina (i5-8350U, 4 thread, template
`config/llama.cpp/qwen2.5-tools.jinja`):

| Aspetto | WhiteRabbitNeo-2.5 | DeepHat-V1-7B |
|---|---|---|
| `pp512` / `tg128` (llama-bench) | 12,66 / 3,85 t/s | 12,59 / **4,34** t/s |
| Tool calling (OpenAI `tool_calls`) | **ok** | **FAIL**: emette XML `<request><function-call>` come testo |
| 12 prompt CTF con add-on `ctf-triage` | segue il prompt | spesso **ripete l'add-on** invece di rispondere |
| Prompt CTF senza add-on | risposte variabili, a volte inventa flag | più strutturato, ma non basta |

Decisione finale: **nessun modello `ctf` separato**. DeepHat rompe il tool
calling (agente `ai` e MCP) e non è un drop-in; WhiteRabbitNeo-2.5 è su una base
vecchia (Qwen2.5-Coder 2024), solo inglese, e a volte inventa le flag. Il
2026-12-10 la base Qwen3.5-9B + add-on `ctf-triage` + skill `ctf-*` è risultata
migliore su tutti gli assi (tool calling nativo, aiuta sul CTF senza rifiutare,
niente flag inventate, italiano, licenza pulita). Il ruolo `ctf` è stato rimosso
da `roles.conf`/`download-models.sh`.

Re-test del 2026-12-10 col **template nativo** (caricato senza
`--chat-template-file`, template embedded del GGUF): il problema tool calling
**non era un artefatto del template sbagliato**. Il template nativo è quasi
identico a `qwen2.5-tools.jinja` (cambia solo il system prompt, "You are
DeepHat... Kindo"; l'istruzione `<tool_call></tool_call>` è la stessa), e
`tool_calls` resta sempre `null`: il modello emette il JSON
`{"name":...,"arguments":...}` ma con wrapper **inconsistenti** tra un run e
l'altro (JSON nudo / fence ```json / ```xml `<response>` / `<request><function-call>`)
e spesso con prosa attorno, senza il loop call→risultato→risposta. L'unico
punto rivisto: l'add-on `ctf-triage` col template nativo viene **seguito** (il
"ripete l'add-on" era un artefatto del template sbagliato). Conclusione:
DeepHat non è recuperabile per l'uso agent/MCP senza un parser ad-hoc su un
formato instabile.

## OCR: stampa vs manoscritto

- **Stampa** (default): LiteParse + **OCRia-nano** (ONNX su CPU), via
  `./ai parse`. Ricostruisce le tabelle; le immagini restano immagini. Non è un
  modello di llama-server, quindi non entra nel budget RAM dei ruoli.
- **Manoscritto** (eccezione rara, opt-in): **OCRia-1** (Q8_0 5,16 GB / 4,8 GiB +
  mmproj f16 0,67 GB / 0,63 GiB, licenza OpenRAIL-M modificata) in llama-server con `--mmproj`,
  via `./ai parse <file> --handwriting`. Un solo modello alla volta: lo stack
  attuale viene fermato, OCRia-1 caricato a ~32K di contesto (ragionamento
  spento, uno slot, `-fa on` come da model card), una pagina/immagine per
  richiesta a 300 DPI, poi il ruolo precedente viene riavviato. Misurato il
  2026-12-09 su 4 thread CPU (default `THREADS_OCRIA=4`; log del server:
  `llama threadpool init, n_threads = 4`), swap incluso:
  **~4 min** per una nota breve,
  **~7 min** per una lettera manoscritta densa, picco **~7,2 GB di RAM** a 32K
  di contesto. Con `THREADS_OCRIA=8` i tempi possono scendere, ma non è stato
  misurato. La trascrizione è usabile ma non perfetta sul corsivo
  ottocentesco (errori su nomi e parole rare). Verifica locale:
  `scripts/test-handwriting.sh` (fixture in `tests/fixtures/ocr/`).
  Il modello usa `max_tokens=24576` come il model card: con 32K e una pagina
  molto densa il server taglia l'output al contesto residuo. Se succede, alzare
  `OCRIA_CTX` (più RAM) o spezzare la pagina.
- **Versione minima di llama.cpp**: OCRia-1 è un `qwen35` ibrido (SSM+attention)
  e il GGUF usa i tensori fusi `ssm_beta_alpha`. Serve una build con il merge
  dei tensori qwen3.5 (`llama.cpp` >= `33aeb17`, 2026-11-24); con build
  precedenti il caricamento fallisce con
  `tensor 'blk.0.ssm_beta.weight' not found`.
- **Niente batching multi-pagina (2026-12-10)**: OCRia-1 trascrive **una sola
  immagine per richiesta**. Due pagine nello stesso messaggio (immagini
  separate o etichettate `PAGE 1`/`PAGE 2`) vengono parzialmente ignorate: il
  modello restituisce solo la prima pagina e non emette i marker richiesti.
  Misurato con un PDF di 2 pagine a 300 DPI: 542 s, 4.523 token di prompt,
  output = solo la lettera italiana (la seconda pagina, una nota inglese, non
  compare); con due note inglesi: 316 s, 62 token, una sola pagina. A 32K una
  richiesta di 2 pagine può anche sforare il contesto. Il loop pagina-per-pagina
  in `parse-handwriting.sh` resta l'unica via affidabile: per documenti lunghi
  il costo resta ~4–7 min/pagina. Issue #77 chiusa come non pianificata.
- **Ripresa per pagina (2026-12-10)**: ogni pagina completata è salvata in
  `runtime/handwriting/<doc>-<hash>/page-N.md` (hash del file sorgente). Il
  `.md` finale in `services/rag/docs/` viene ricomposto in ordine, con
  `<!-- page N -->`; rilanciando lo stesso comando le pagine già fatte vengono
  saltate e si riparte da quelle mancanti. Una pagina fallita lascia
  `<!-- page N: missing -->` e viene ritentata al rerun. Per rifare tutto:
  cancellare la directory di stato di quel documento.

## Modelli rimossi nel passaggio al modello unico

Prima c'erano sei ruoli con cambio di modello (`coder` Qwen2.5-Coder-7B,
`general` Qwen3-8B, `fast` Qwen3.5-4B, `sysadmin` Qwen2.5-7B, `sysadmin-heavy`
Gemma 3 12B, `ctf`). La specializzazione per compito ora la danno gli add-on;
`fast` è diventato `lite`, `ctf` è rimasto come eccezione fino al 2026-12-10,
poi rimosso anche lui (la categoria `ctf` del router + le skill `ctf-*` restano).

## Perché NON altri runtime

- **vLLM**: orientato GPU, inefficace su CPU.
- **Ollama**: daemon persistente e gestione del contesto meno controllabile.
- **LM Studio / KoboldCpp**: GUI non richieste.
- **Unsloth Studio**: su CPU il motore è comunque llama.cpp; i suoi GGUF dinamici
  (UD-*) restano un'opzione (qualità per bit, non velocità).
- Modelli > 12B: non stanno nel budget RAM senza swap massiccio.

## Benchmark misurato (2026-12-18, i5-8350U)

`llama-bench -p 512 -n 128 -r 3`, build `33aeb17`:

| Modello | Thread | `pp512` (t/s) | `tg128` (t/s) |
|---|---:|---:|---:|
| Qwen3.5-9B Q4_K_M | 4 | 14,59 ± 0,10 | 3,34 ± 0,02 |
| Qwen3.5-9B Q4_K_M | 8 | 13,69 ± 0,14 | 3,36 ± 0,02 |
| Qwen3.5-4B Q4_K_M | 4 | 25,85 ± 0,55 | 5,19 ± 0,05 |
| Qwen3.5-4B Q4_K_M | 8 | 24,96 ± 0,16 | 5,61 ± 0,06 |

Il 4B è ~1,8× più veloce in prompt e ~1,6× in generazione a 4 thread. I 4
thread bastano (anzi, sono migliori per il prompt processing del 9B): su questa
macchina il default è 4. Il default `THREADS` è **auto** (core fisici, non
SMT, max 8): su una CPU con più core fisici si adatta da solo; override in
`.env` se serve. Generazione memory-bound: il prefill su contesti grandi resta
la parte lenta, per questo il router non deve mai invalidare la cache KV. Da
confermare sulla CPU di destinazione.
