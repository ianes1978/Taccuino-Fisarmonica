# Taccuino Fisarmonica 🪗

Un **blocco note musicale** (Flutter, Android + Web) per annotare al volo assoli
di fisarmonica toccando una tastiera verticale. Ogni nota è scritta come
**nome + ottava + trattini di durata** (es. `La4--`). Funziona offline e
salva il lavoro tra un avvio e l'altro.

## Caratteristiche

- Pianoforte **verticale** Do4…Mi6 (MIDI 60–88), tasti in madreperla e ottone,
  neri posizionati sui confini corretti, scroll con avvio centrato.
- Notazione: `La4`, `Sol#5-`, accordi `[Do4 Mi4 Sol4]--`, diteggiatura `La4(3)`.
- Modalità **accordo** (verticale, `[Do4 Mi4 Sol4]`) e **abbellimento**
  (orizzontale/veloce, `{Do4 Re4 Mi4}`, con ripetizioni per i trilli).
- Durata `+`/`−` (0–8), **diteggiatura 1–5** per nota, cancella `⌫`,
  selezione voce toccandola.
- **Play ▶** per ascoltare la sequenza (rispetta le durate) e **Stop**.
- Modalità **prova**: disattiva la scrittura, i tasti suonano soltanto.
- Editing: inserimento **dopo** la voce selezionata (anche in mezzo), **⌫**
  toglie solo la nota a fuoco negli accordi, **tieni premuto e trascina** per
  riordinare; i tasti evidenziati mostrano la diteggiatura.
- Toggle **nomi** IT (Do Re Mi) / EN (C D E) e **audio** (♪ / muto).
- Audio sintetizzato "musette" (due triangolari scordati ±7 cent):
  su Android via `flutter_soloud` (WAV in memoria), sul Web via Web Audio API.
- **Copia** negli appunti, **svuota**, **persistenza** con `shared_preferences`.
- **Salva con nome** e **Carica** (lista delle musiche salvate, con rinomina
  ed elimina) dal menu ☰ in alto.
- **👁 Vista a schermo intero**: note formattate con a-capo automatici, senza
  tastiera, con **+/−** per ridimensionare il testo.
- **Esporta PDF** (menu ☰) della sequenza corrente; **Esporta JSON** per ogni
  musica salvata (`[titolo].json`, portabile) e **Importa JSON…** dal menu.
- Dalla lista: **Esporta tutte** / **Importa file** (backup dell'intera
  libreria in/da un unico file). **Velocità abbellimento** regolabile (1–5).
- Font: Fraunces (titoli) + Space Mono (note), palette legno/ottone/avorio.
- Icona app (Android + Web) generata da `assets/icon/app_icon.png`.

## Eseguire in locale

### Windows desktop

Con Flutter stabile e Visual Studio 2022 con il carico di lavoro per lo
sviluppo desktop C++, eseguire dalla cartella del progetto:

```powershell
flutter create --no-pub --platforms=windows --project-name taccuino_fisarmonica --org com.taccuino .
flutter pub get
flutter run -d windows
```

Da 900 pixel logici di larghezza la finestra mostra la bottoniera Stradella
a sinistra, la tastiera della melodia al centro e le pagine del PDF a destra.
Trascinare il divisore per regolare lo spazio. Per annotare un giro di bassi,
attivare la modalità bassi, selezionare nella melodia le voci da accompagnare
e premere i bottoni. Per caricare un JSON, aprire la lista delle musiche dal
menu, importare il file e selezionare il brano.

Cliccare sullo spartito per selezionare una voce e vedere i tasti della
fisarmonica. Il clic destro apre le modifiche disponibili per quella voce.
Sopra lo spartito, **Annulla** e **Ripristina** corrispondono a Ctrl+Z e
Ctrl+Y. **Salva** aggiorna il brano nella lista, **Salva con nome** permette
di conservarne una variante. La bozza di lavoro viene recuperata al riavvio.

Per scrivere, cliccare sul foglio o selezionare una voce e iniziare a digitare.
La nuova voce si inserisce dopo quella selezionata. Con `[` si apre un accordo,
con `{` un abbellimento. Separare le note con spazi e confermare con Invio.
Ad esempio `[C E G]`, `{C D C}` oppure `C5(3)--`. L'ottava predefinita è 4.
Un doppio clic riapre la voce per aggiungere la diteggiatura o correggere le note.

Al passaggio del mouse il blocco sotto il puntatore ha un bordo ambra. Negli
spazi fra blocchi compare una linea blu: cliccarla per inserire in quel punto,
anche prima della prima nota o in fondo a una riga.

Il cursore di scrittura appare direttamente nella pagina. Le frecce sinistra
e destra percorrono il testo e, ai bordi del blocco, passano allo spazio
adiacente. Le frecce su e giù raggiungono la riga vicina. Spazio dopo una voce
completa continua sulla stessa riga. Invio va a capo anche nel PDF esportato.
Scrivere `# Ritornello` e premere Invio per creare un titolo di sezione.
Esc annulla la modifica in corso.

Per la mano sinistra, cliccare il **+ rosso** sotto una nota o trascinarlo fino
all'ultima voce da accompagnare. Premere i bottoni Stradella per scrivere il
giro, oppure digitare direttamente nel campo rosso (per esempio `C CM G7`
o `Do DoM Sol7`) e concludere con Invio. Cliccando sulla sigla dei bassi compaiono le
maniglie rosse per modificare l'estensione dell'accompagnamento.

Cliccare una sigla di bassi esistente per modificarne il giro da tastiera.
I suggerimenti riguardano la sigla sotto il cursore: cliccare una proposta
oppure sceglierla con ↑/↓ e Tab. Invio conferma l'intero giro.
Bemolli e diesis (ad esempio Db e C#) suonano sullo stesso tasto e mantengono
la grafia scelta nella musica salvata e nel PDF.

Per distribuire l'app usare `flutter build windows --release` e copiare tutta
la cartella Release. Il workflow **Windows desktop** raccoglie questa cartella
in un archivio scaricabile dagli artifact della compilazione.

### Android e web

```bash
flutter pub get
flutter run                 # dispositivo/emulatore Android
flutter run -d chrome       # web
```

> Le cartelle di piattaforma (`android/`, `web/`) non sono versionate: vengono
> rigenerate con `flutter create --platforms=android,web .` (lo fa anche la CI).
> Se lavori in locale la prima volta, esegui quel comando prima di `flutter run`.

## Deploy automatico (GitHub Actions)

Il workflow [`.github/workflows/deploy.yml`](.github/workflows/deploy.yml):

- **Web → GitHub Pages**: build con `--base-href` pari al nome del repo,
  pubblicazione sul ramo `gh-pages` e impostazione automatica della sorgente
  Pages via API (nessuna configurazione manuale). Questo percorso evita
  l'ambiente `github-pages`, le cui regole bloccavano il deploy dal ramo.
  URL: `https://ianes1978.github.io/Taccuino-Fisarmonica/`
- **Android → Release APK**: build `--release`, caricato come artifact di
  workflow e pubblicato nella release `apk-latest` (sui rami `main`/`master`).

Parte ad ogni push sui rami principali (e sul ramo di sviluppo) o manualmente
da **Actions → build-and-deploy → Run workflow**.
