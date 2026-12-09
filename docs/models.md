# Scelta dei modelli

Criterio: 16 GB RAM (budget modello ~8–10 GB), CPU-only AVX2, **un solo modello
sempre caricato**, tool calling nativo, italiano, licenze permissive.

## Modello base

**Qwen3.5-9B Q4_K_M** (Apache 2.0, GGUF Unsloth, 5,68 GB) — candidato principale.

- Generalista recente con tool calling nativo e buon italiano: deve coprire
  coding, sysadmin e chat insieme, con la specializzazione data dagli add-on.
- **Thinking spento** di default (`BASE_REASONING="off"` in `roles.conf`): su CPU
  i token di ragionamento costano troppo per l'uso quotidiano.
- Da **confermare con benchmark** sulla CPU di destinazione:
  `./ai benchmark base "4 6 8"`.

## Alternative (al posto di `base`, mai insieme)

- **`lite` — Qwen3.5-4B Q4_K_M** (2,74 GB): stessa famiglia, ~2× più veloce.
  Per macchine più deboli o se il 9B risulta troppo lento.
- **`ctf` — WhiteRabbitNeo-2.5-Qwen-2.5-Coder-7B Q4_K_M** (4,68 GB): l'unica
  eccezione al modello unico. Fine-tune di sicurezza per CTF/pentesting
  autorizzato, avviato esplicitamente (`./ai start ctf`) nei casi rari.
  Usa `config/llama.cpp/qwen2.5-tools.jinja`: il template dentro il GGUF è
  ChatML semplice, **senza tool calling** (il modello "inventava" l'output dei
  tool). Con il template Qwen2.5 emette `tool_calls` validi (misurato
  2026-11-21: due chiamate su due prompt, più un giro completo con risultato).

## Valutazione DeepHat-V1-7B (2026-12-09: non adottato)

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

Decisione: **tenere WhiteRabbitNeo-2.5**. DeepHat è leggermente più veloce in
generazione, ma rompe il tool calling (agente `ai` e MCP) e non gestisce bene
l'add-on iniettato dal router; non è un drop-in. Nessun cambio a
`roles.conf`/`scripts/download-models.sh`. Rivalutare solo se esce un template o
un parser che produca `tool_calls` standard, o se cambia l'iniezione degli
add-on.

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

## Modelli rimossi nel passaggio al modello unico

Prima c'erano sei ruoli con cambio di modello (`coder` Qwen2.5-Coder-7B,
`general` Qwen3-8B, `fast` Qwen3.5-4B, `sysadmin` Qwen2.5-7B, `sysadmin-heavy`
Gemma 3 12B, `ctf`). La specializzazione per compito ora la danno gli add-on;
`fast` è diventato `lite`, `ctf` è rimasto come eccezione.

## Perché NON altri runtime

- **vLLM**: orientato GPU, inefficace su CPU.
- **Ollama**: daemon persistente e gestione del contesto meno controllabile.
- **LM Studio / KoboldCpp**: GUI non richieste.
- **Unsloth Studio**: su CPU il motore è comunque llama.cpp; i suoi GGUF dinamici
  (UD-*) restano un'opzione (qualità per bit, non velocità).
- Modelli > 12B: non stanno nel budget RAM senza swap massiccio.

## Stime di velocità (da verificare con benchmark reale)

Generazione memory-bound: t/s ≈ banda RAM effettiva / dimensione del modello.
Con DDR4 dual-channel (~27–30 GB/s): 9B-Q4 ≈ 4–5 t/s, 4B-Q4 ≈ 9–11 t/s. Con
DDR5/LPDDR5 (es. Core Ultra) circa il doppio.
Il prefill su contesti grandi resta la parte lenta: proprio per questo il
router non deve mai invalidare la cache KV.
