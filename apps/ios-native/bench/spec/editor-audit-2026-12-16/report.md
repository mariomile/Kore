# Editor Kore Native vs Tauri, riga per riga (16 dicembre 2026)

## In breve

- **iPhone Native: 86% del comportamento dell'editor Tauri**, e su velocità, memoria e solidità è già meglio. Ha una matrice di 476 casi con test che girano a ogni build (532 test unitari passati su 0.3.24, più due fuzzer). Mancano 7 cose precise, nessuna grave per l'uso di tutti i giorni tranne la matematica e le sostituzioni.
- **Mac Native: 39%.** Scrivere testo semplice va bene ed è veloce, ma è un editor di testo con stile sopra, non ancora l'editor di Tauri: niente incolla intelligente, niente tabelle, niente codice colorato, poche regole su Return e Backspace, mancano metà delle scorciatoie, e **zero test automatici sull'editor**.
- Quindi alla domanda "il nostro livello è altissimo e meglio di Tauri?": sull'iPhone quasi sì, sul Mac no.

Punteggio: 1 = come Tauri, 0,5 = parziale, 0 = manca, su 55 comportamenti (54 sul Mac, la barra sopra la tastiera è solo iPhone).

## Come l'ho fatto

1. **Tauri come verità, verificato davvero.** Ho fatto girare l'editor Tauri di `master` (4b5ebd8) nel browser (Vite + Playwright, stesso codice Meowdown dell'app) e ho digitato 45 scenari, leggendo il file Markdown salvato dopo ognuno. Script e risultati: `tauri-probe.mjs`, `cases1.json`, `cases2.json`, `out2.txt` in questa cartella. Più lettura di Meowdown 0.74.1 (`EDITOR_KEY_BINDINGS`, input rule, sostituzioni, menu slash) e dei plugin Kore in `apps/desktop/src/editor/`.
2. **Native iPhone** (branch `claude/project-thread-8mb9ds`, 35b3a7e6): codice in `apps/ios-native/KoreNative/UI/` e la matrice `bench/editor-use-cases.md` con i suoi test.
3. **Native Mac** (branch `claude/project-thread-95ndvb`, 5d9559f4, 0.2.18): codice in `apps/macos-native/KoreMac/Editor/` (editor proprio, condivide con l'iPhone solo `EditorSyntax`, `InlineFormat`, `SlashCommand`).
4. **Tempi**: bench iPhone sul simulatore del 13/12 (`bench/perf-vs-tauri.md`) e bench Mac su GitHub runner, stesso vault, Tauri e Native nella stessa run (run 49163109568 del 13/12) più la run di oggi (49731142197).

Non ho usato il Mac di Mario né il simulatore: i controlli dal vivo sul Native li faranno i due thread Native con lo stesso elenco di scenari.

## Cose che ho scoperto su Tauri (prima non erano verificate)

Verificate digitando nell'editor vero:

- **Tauri sostituisce mentre scrivi**: `->` diventa `→`, `<-` `←`, `--` `—`, `(c)` `©`, `1/2` `½`, `!=` `≠`, `<<` `«`, `>>` `»` (Meowdown `substitution`, acceso di default, Kore non lo spegne). La matrice iPhone dice il contrario (riga TYP-09, "Tauri substitution is off by default"): **è sbagliata**, e infatti nessuno dei due Native lo fa.
- `[] ` diventa `- [ ] `, `+ ` diventa `+ [ ] ` (task ricorrente/cerchio), Cmd-Shift-Return fa un task cerchio.
- Incollare testo su più righe in un item (`- a` + `x\ny\nz`) dà `- ax\n  y\n  z` (righe a capo nello stesso item), **non** tre item come dice la riga PST-02 della matrice iPhone. Anche questa riga è da correggere.
- `1. a` + Return scrive `1. b` (Tauri scrive "1." su ogni riga, la numerazione la fa il disegno). I Native scrivono `2.`: si legge uguale ovunque, cambiano solo i byte. Non lo conto come errore.
- `$x^2$`, ` ```math ` e ` ```mermaid ` vengono disegnati (KaTeX e diagramma, `math.png`).
- Backspace a inizio di item, task o titolo toglie il marcatore intero e lascia il testo; su un item annidato lo porta su di un livello.
- Tre Return alla fine di un blocco di codice escono dal blocco.

## Tabella completa

| Comportamento | Mac | iPhone | Note ed evidenze |
|---|---|---|---|
| Scorciatoie di blocco (`- ` `1. ` `> ` `# ` ` ``` ` `---`) | ✓ | ✓ | testo Markdown, lo stile segue |
| `[] ` diventa task | ✗ | ✗ | nessuna regola di input in nessuno dei due |
| `+ ` diventa `+ [ ] ` | ✗ | ✗ | |
| Sostituzioni `→ — © ½ ≠ « »` | ✗ | ✗ | iPhone: spec sbagliata (TYP-09) |
| Marcatori inline (`**` `*` `~~` `==` `` ` ``) | ✓ | ✓ | |
| Sintassi nascosta, cursore mai dentro un marcatore | ½ | ✓ | Mac mostra l'intera riga del cursore in Markdown, anche `- [ ] `; Tauri non mostra mai i marcatori di blocco |
| Matematica `$x$`, ` ```math ` | ✗ | ✗ | Tauri la disegna con KaTeX |
| Mermaid | ✗ | ✓ | iPhone via web embed |
| Colori nel codice | ✗ | ✓ | Mac: solo monospace (`MacMarkdownStyler.swift:508`) |
| Tabelle disegnate a griglia | ✗ | ✓ | Mac: pipe grezze, `EditorSyntax.table` c'è ma il Mac non lo usa |
| Tab/Return/Backspace sicuri nelle tabelle | ✗ | ✓ | iPhone RET-37, TAB-12, BSP-19 |
| Callout | ✓ | ✓ | |
| Return continua la lista, vuoto la chiude | ✓ | ✓ | |
| Return su item annidato vuoto sale di livello | ✗ | ✓ | Mac svuota la riga (`MacNoteTextView.swift:511`) |
| Return continua citazioni e callout | ✗ | ✓ | Mac continua solo le liste |
| Return dentro un blocco di codice non continua liste | ✗ | ✓ | Mac: `- x` + Return dentro ` ``` ` aggiunge `- ` (nessun controllo sul fence in `insertNewline`) |
| Uscita dal blocco di codice | ½ | ½ | iPhone RET-35 lasciata "decision" |
| Backspace toglie il marcatore intero | ½ | ✓ | Mac non ha regole su Backspace: cancella un carattere alla volta del marcatore visibile |
| Backspace su item annidato sale di livello | ✗ | ✓ | |
| Tab/Shift-Tab con i figli e l'unità della nota | ½ | ✓ | Mac: solo la riga del cursore, sempre `\t` |
| Shift-Return a capo nello stesso item | ✗ | ✓ | Mac non lo gestisce (da verificare: AppKit potrebbe scrivere un separatore U+2028 nel file) |
| Rinumerazione dopo cancellazione/spostamento | ½ | ✓ | Mac rinumera solo quando sposta |
| Spunta task (click, Cmd-Return) | ✓ | ✓ | |
| Task cerchio Cmd-Shift-Return | ✗ | ✗ | minore |
| Opt-Su/Giù sposta blocco | ✓ | ✓ | |
| Piega titoli | ✓ | ✓ | |
| Piega bullet (Mod-.) | ✗ | ✗ | iPhone LST-17 "decision" |
| Incolla HTML in Markdown | ✗ | ✓ | Mac: `isRichText = false` e nessun override di paste, dal web arriva solo testo nudo, link persi |
| Incolla URL su selezione = `[testo](url)` | ✗ | ✓ | |
| Incolla/trascina immagine = asset + embed | ✗ | ✓ | Mac: `importsGraphics = false`, nessun drop; solo "Image" dallo slash |
| URL su riga vuota prende il look di Settings > Links | ✗ | ✓ | |
| Undo: un passo per Return e per comando | ½ | ✓ | Mac: undo di AppKit, raggruppati solo sposta e spunta |
| `[[` con Create | ✓ | ✓ | |
| `#` tag suggeriti | ✗ | ✓ | |
| `@` date e note | ✗ | ✓ | |
| Menu `/` | ✓ | ✓ | a entrambi mancano Math e Attach file |
| Cmd-Shift-K inserisci wikilink | ✗ | ✗ | |
| Cmd-B/I/E/Shift-X/Shift-H | ✓ | ✓ | |
| Cmd-1…6 titoli | ✗ | ✓ | |
| Cmd-Shift-7/8/9 liste | ✗ | ✓ | |
| Embed di nota `![[Nota]]` | ✗ | ✓ | Mac lo disegna come un link |
| YouTube nel testo, post X | ½ | ✓ | Mac: solo card del link |
| Immagini nel testo | ✓ | ✓ | |
| Collection embed | ✓ | ✓ | |
| Chip date, pill tag | ✓ | ✓ | |
| Maniglia, trascina, zoom, sposta in nota | ✓ | ✓ | |
| Selezione di più blocchi (Turn into, Delete) | ✗ | ✓ | |
| Barra formattazione sulla selezione | ✓ | ✓ | |
| Trova nella nota | ½ | ✓ | Mac usa la find bar di AppKit, che conta anche la sintassi nascosta (l'iPhone l'ha già corretto) |
| Composizione IME e dettatura protette | ✗ | ✓ | Mac: lo styler riformatta anche durante il testo in composizione (nessun controllo su `markedRange`); rischio per giapponese/cinese e dettatura |
| Writing Tools protetti | ½ | ✓ | |
| Note da 300 KB fluide | ✓ | ✓ | vedi tempi |
| Salvataggio byte-esatto, niente scritture senza modifiche | ½ | ✓ | Mac non ha test che lo provino |
| Barra sopra la tastiera | n/a | ✓ | |
| Test automatici sull'editor | ✗ | ✓ | Mac: nessun target di test nel progetto |

## Le lacune peggiori, in ordine

### Mac (dal più grave)

1. **Nessun test sull'editor.** Ogni correzione qui sotto può rompersi senza che nessuno se ne accorga. L'iPhone ha già `EditorHarness`, `EditorKeysTests`, `EditorContentTests` e i fuzzer: vanno portati sul Mac (o l'editor va condiviso, vedi sotto).
2. **Incolla e trascina**: HTML in Markdown, URL su selezione, immagini incollate o trascinate, look dei link. Oggi incollare da una pagina web perde grassetti, link e liste.
3. **Regole di Return e Backspace**: dentro i blocchi di codice (bug: continua le liste), item annidati, citazioni e callout, Backspace che toglie il marcatore intero, Shift-Return.
4. **Tabelle** (disegno e tasti) e **colori del codice**.
5. **Scorciatoie** mancanti: Cmd-1…6, Cmd-Shift-7/8/9, Cmd-Shift-K, Cmd-] e Cmd-[.
6. **Suggerimenti `#` e `@`**, embed di nota `![[Nota]]`, selezione di più blocchi.
7. **IME e dettatura** senza protezione.
8. Marcatori di blocco visibili sulla riga del cursore (`- [ ] `), dove Tauri e l'iPhone non li mostrano mai.

La strada strutturale (regola "niente scorciatoie" di Mario del 14/12): l'editor iPhone ha già risolto quasi tutto questo con i test. Conviene **spostare le regole di testo dell'iPhone (Return, Backspace, Tab, incolla, tabelle, IME) in file condivisi senza UIKit** e farle usare anche al Mac, invece di riscriverle una seconda volta in AppKit. È lo stesso schema già usato per `EditorSyntax` e `InlineFormat`.

### iPhone (dal più grave)

1. **Matematica** (`$…$`, ` ```math `): Tauri la disegna, il Native mostra il sorgente.
2. **Sostituzioni** (`→ — © ½ ≠ « »`): mancano, e la riga TYP-09 della matrice va corretta perché descrive Tauri al contrario.
3. **Regole `[] ` e `+ `** che creano i task.
4. **Uscita dal blocco di codice** (RET-35) e **piega bullet** (LST-17): entrambe ferme come "decision"; Tauri ha già la risposta.
5. Cmd-Shift-K e Cmd-Shift-Return (task cerchio).
6. Riga PST-02 da correggere: Tauri mette le righe incollate nello stesso item, non in item separati.
7. Menu `/`: mancano Math e Attach file.

Le stesse 1-5 valgono per il Mac.

## Dove il Native è già meglio di Tauri

iPhone:

- **Memoria 3-4 volte meno**: 78 MB contro 304 MB di picco mentre si scrive in una nota da 300 KB.
- **Nota da 300 KB aperta in metà del tempo**: 298-365 ms contro circa 700 ms.
- Lista All notes a 97 fps contro 60 (ProMotion contro webview a 60 Hz).
- Lavoro per tasto 1,6 ms, cursore e selezione di sistema, cursore che scivola, trascina blocchi con molla e haptics.
- Robustezza che Tauri non ha in modo esplicito: composizione IME protetta, Writing Tools che non toccano il Markdown, Trova che non conta la sintassi nascosta, fuzzer che hanno trovato un crash prima degli utenti.
- Controllo ortografico rispettato (Tauri sull'iPhone lo spegne sempre).

Mac (run del 13/12, stesso runner per entrambi):

| Metrica | Tauri | Native Mac | |
|---|---|---|---|
| Tasto, nota normale | 16 ms (tetto: Tauri misura solo ≥16 ms) | 9,6 ms | Native almeno pari |
| Tasto, nota enorme | 24 ms | 13,9 ms | Native meglio |
| Apertura nota enorme | 158 ms | 140 ms | Native un po' meglio |
| Apertura nota | 142 ms | 159 ms | Tauri un po' meglio |
| Cambio tab | 66 ms | 75 ms | Tauri un po' meglio |
| Blocco dopo il salvataggio | 0 ms | 52 ms | Tauri meglio |

**Attenzione**: nella run di oggi (0.2.18) il Mac Native segna tasto 28 ms, tasto su nota enorme 46 ms, apertura 251 ms. Il runner di oggi era più lento (riferimento 92-175 contro 95), ma il tasto su nota enorme è salito di 3,3 volte, più del rumore massimo del runner (circa 1,8 volte). Da verificare come possibile regressione.

## Tempi iPhone (simulatore, 13/12, dopo le correzioni)

| Metrica | Tauri 0.212 | Native |
|---|---|---|
| Apertura nota 20 KB | 95 ms | 106-118 ms (quasi pari) |
| Apertura nota 300 KB | circa 700 ms | 298-365 ms |
| Tasto (prossimo frame), mediana | 16 ms | 10 ms |
| Salvataggio | debounce 800 ms | debounce 400 ms, scrittura 14 ms (un campione) |
| RAM di picco mentre scrivi | 304 MB | 78 MB |

## Per rifare la verifica su Tauri

```bash
cd apps/desktop && npx vite --port 1420 &
cp /mnt/project-files/analisi/editor-native-vs-tauri-2026-12-16/tauri-probe.mjs e2e/_probe.mjs
node e2e/_probe.mjs "$(cat /mnt/project-files/analisi/editor-native-vs-tauri-2026-12-16/cases2.json)"
```

Ogni scenario parte da una nota vuota, digita, aspetta il salvataggio e stampa il Markdown scritto. Gli stessi scenari, con lo stesso risultato atteso, sono l'elenco da far passare sui due Native.
