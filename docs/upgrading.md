# Aggiornamento e manutenzione

## Comando unico

```bash
./scripts/ai upgrade            # repo + llama.cpp + skills (il solito)
./scripts/ai upgrade check      # mostra versioni/stato (nessuna modifica)
./scripts/ai upgrade runtime    # ricompila solo llama.cpp
UPGRADE_YES=1 ./scripts/ai upgrade runtime   # unpin senza prompt (script/CI)
./scripts/ai upgrade skills     # ri-sincronizza le skill addyosmani
```

## Cosa si aggiorna e come

| Componente | Come | Frequenza |
|---|---|---|
| **Repo** (script, config, docs) | `git pull` (via `upgrade`) | quando serve |
| **llama.cpp** | `upgrade runtime` (git pull + `cmake --build`) | spesso (release frequenti con speedup CPU); **>= 2026-11-24 per OCRia-1** |
| **Skill addyosmani** | `upgrade skills` (ri-clona e ricopia `skills/` + `references/`) | quando serve |
| **Skill custom** (`local-ai`, `arch-sysadmin`) | manuale (sono tue, non toccate da `skills`) | quando vuoi |
| **find-skills** | `npx skills update` o ri-copia da vercel-labs/skills | raro |
| **Modelli** | manuale (vedi sotto) | quando esce un modello/quant migliore |

## Versione minima per OCRia-1 (manoscritto)

OCRia-1 è un `qwen35` ibrido (SSM + attention) e il suo GGUF usa i tensori fusi
`ssm_beta_alpha`. Serve una build di llama.cpp con il merge dei tensori qwen3.5
(**>= `33aeb17`, 2026-11-24**). Con una build precedente il caricamento fallisce
con:

```
error loading model: check_tensor_dims: tensor 'blk.0.ssm_beta.weight' not found
```

Rimedio: `./ai upgrade runtime` (fetch + rebuild). Se il clone è fermo su un
commit pinnato in detached HEAD, `upgrade` **avvisa e chiede conferma** prima di
passare a `master`; in un contesto non interattivo serve `UPGRADE_YES=1`.
Fetch/pull falliti ora sono errori, non vengono nascosti con `|| true`. Dopo
l'aggiornamento, se usi OCRia-1, ri-pinna un commit noto-buono e ricompila.

## Aggiornare i modelli (manuale, voluto)

I modelli sono una scelta "pinnata", non si aggiornano da soli. Per cambiare
modello/quant:

1. Scegli il nuovo GGUF e il suo file/alias.
2. Aggiorna `config/llama.cpp/roles.conf` (file + alias + ctx).
3. Aggiorna `config/opencode/opencode.jsonc` (il `modelID` deve combaciare con
   l'alias).
4. `./ai download <role>` e `./ai benchmark <role>`.
5. Rileggi gli add-on con il nuovo modello (`./ai route "..." --show` + una
   prova reale): istruzioni pensate per un modello possono servire meno a un altro.

## Riproducibilità / pinning (opzionale)

Per congelare una configurazione nota-buona:

- **llama.cpp**: fare `git -C llama.cpp checkout <tag>` prima del build
  (es. un tag di release), invece di inseguire l'ultimo commit.
- **Modelli**: il checksum in `models/SHA256SUMS` garantisce l'integrità.
- **Repo**: i tag git (`git tag`) fissano uno snapshot.

## Manutenzione quotidiana

```bash
./scripts/ai healthcheck   # integrità modelli + health endpoint + RAM
./scripts/ai status        # runtime + modello + RAM
./scripts/ai logs          # log del server
```
