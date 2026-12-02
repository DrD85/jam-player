# Jam Player

Der Jam-Track-Player aus dem Nano Cortex Editor als eigenes Programm: einen Ordner wählen, und jeder Track spielt in
derselben Lautheit – die Gitarre sitzt bei jedem Song gleich, ohne dass man zwischendurch an einem Regler dreht.
Die Dateien selbst werden nie verändert. Seit 1.1.0 steckt oben auch der **LUFS Meter** drin (Version 1.1.0, aus
`../lufs-meter`): eine App für beides.

Zwei Ansichten:

- **Groß**: oben der LUFS Meter, darunter ein Plattenspieler mit sich drehender Platte, das Cover des Tracks ist ihr
  Label. Die Platte läuft beim Abspielen an (33⅓) und läuft bei Pause aus, der Tonarm wandert mit der Spielzeit von
  außen nach innen. Daneben Titel, Messwerte und die Trackliste. Die Platte nimmt sich den Platz, den der Meter lässt.
- **Mini-Player**: nur die Leiste (wie das Dock im Editor), die Liste klappt darunter auf. In der Mac-App wird das
  Fenster dabei genau so hoch wie die Leiste; beide Ansichten merken sich ihre Größe und Position.
  Umschalten: die Pfeil-Knöpfe, ⌘⇧M oder ein Klick auf die kleine Platte.

## Starten

- **Mac-App** (Apple Silicon): `mac-app/build.sh` baut `mac-app/dist/Jam Player-darwin-arm64/Jam Player.app`
  (Electron, ad-hoc signiert). Nach `/Programme` kopieren und von dort starten. Beim ersten Start evtl. Rechtsklick →
  Öffnen.
- **Chrome**: `index.html` öffnen (direkt als Datei oder über einen lokalen Server). Der Ordner `fonts/` muss daneben
  liegen.

## Was er kann

- **Ordner**: wählen (Ordner-Knopf, ⌘O) oder aufs Fenster ziehen; Unterordner zählen mit, sortiert wird natürlich
  („2“ vor „10“). Die Mac-App öffnet beim Start den Ordner vom letzten Mal (Chrome kann das nicht – dort jedes Mal
  neu wählen).
- **Lautheit**: jeder Track wird einmal gemessen (integrierte Lautheit nach ITU-R BS.1770, K-Filter, Gating) – mit der
  Korrektur aus dem Editor, dass der Bass gegen eine Gitarre weniger zählt (Hochpass 200 Hz, + 1,4 dB, höchstens 3 dB).
  Mono zählt doppelt (aus beiden Lautsprechern). Die Messwerte werden zwischengespeichert, ein zweites Öffnen geht sofort.
- **Pegel**: „− | −21.0 LUFS · all | +“ für alle Tracks, „− | 0.0 dB · track | +“ für den einen Track nach Gehör
  (gemerkt pro Ordner/Dateiname, Klick auf die Zahl löscht). Spitzen bleiben unter −1 dBFS.
- **Bedienung**: Leertaste Play/Pause, ← → vorheriger/nächster Track (zurück: erst an den Anfang, wenn schon > 3 s
  gespielt), Wiederholen, Klick in die Zeitleiste springt. Am Ende geht’s zum nächsten Track; nicht lesbare werden
  übersprungen. Die Medientasten des Mac und „Läuft gerade“ sollten auch gehen (nicht getestet).
- **MIDI**: MIDI-Knopf → für Zurück / Play / Vor auf „Learn“ und am Controller einen Taster drücken. Voreinstellung
  wie im Editor: CC 102 / 107 / 108 auf Kanal 16 (Fußschalter 2, 7, 8 des Nano Cortex Controllers im Looper-Modus).
- **Ausgang**: Auswahl oben in der Trackliste (gemerkt). Ohne Wahl: das Nano Cortex, wenn es angeschlossen ist, sonst
  der Mac selbst.
- **Formate**: mp3, m4a/mp4 (AAC), aac, wav, flac, ogg, opus, webm. **Apple Lossless, AIFF und CAF nur in der Mac-App**:
  macOS wandelt sie mit `/usr/bin/afconvert` für den Moment in WAV (nichts bleibt liegen).
- **An das Nano Board senden** (nur Mac-App, Knopf mit dem Board neben MIDI): schickt die Tracks des Ordners per WLAN
  auf die microSD-Karte des großen Controllers (`nano-cortex-controller-p4`). Am Board: Jam-Player › Wi-Fi an; der Mac
  im selben WLAN oder im Netz „Nano Board“. Das Board wird als `nano-board.local` gesucht, sonst unter `192.168.4.1`.
  **Jeder Ordner wird ein Album** am Board: der Ordner, in dem ein Track liegt (für die Tracks direkt im gewählten
  Ordner dessen Name); auf der Karte `jam/<Album>/<Titel>.wav`. Zwei verschiedene Ordner, die am Board gleich hießen
  (etwa `Band A/Live` und `Band B/Live`), werden zwei Alben mit dem Namen des Ordners darüber („Band A - Live“); zwei
  Titel eines Albums, die am Board gleich hießen (gleich in den ersten 76 Byte), bekommen „ ~2“. **Immer die neueste
  Version, nie doppelt**: das Board merkt sich zu jedem Track Größe und Änderungszeit der Datei auf dem Mac. Ist beides
  gleich, bleibt der Track weg; hat sich die Datei geändert (neu gebounct, bearbeitet), geht sie noch einmal und ersetzt
  die alte („newer version sent“). Eine auf dem Mac umbenannte oder in einen anderen Ordner verschobene Datei (auch ein
  umbenannter Ordner) wird am Board umbenannt statt neu geschickt („renamed on the board“ / „moved into the album“).
  Tracks, die von früher ohne Album auf der Karte liegen (gleicher Titel), werden ins Album verschoben statt neu
  geschickt („moved into the album“), ihre Messwerte, Korrektur und ihr Cover gehen mit – aber nur, wenn genau ein
  Ordner diesen Titel hat; haben ihn mehrere, gehen alle neu (welcher Song in der losen Datei steckt, weiß keiner), und
  das Board löscht die lose Kopie. Nennt das Board die Größe seiner Dateien, geht ein Track von früher, dessen WAV auf
  dem Mac inzwischen eine andere Größe hat, als neuere Version; ein Board, das sie nicht nennt, nimmt beim ersten
  Senden seine Kopien von früher als aktuell – wer seitdem neu gebounct hat, hakt dann einmal „Also the tracks the
  board has already“ an. Liegen zwei Dateien mit demselben Namen im selben Ordner (etwa MP3 und WAV), geht nur die
  neuere. „Also the tracks the board has already“ schickt alles noch einmal. Ein WAV, das das Board lesen kann, geht
  wie es ist; alles andere wandelt macOS (`afconvert`) vorher in 16-Bit-WAV. Mit jedem Track gehen seine Messwerte mit
  (das Board muss ihn dann nicht messen), die Korrekturen nach Gehör und sein **Cover** (die Mitte als Quadrat, 256 px,
  als einfaches JPEG; ein Track, den das Board schon hat, bekommt sein Cover, wenn es dort fehlt). Eine 0 setzt die
  Korrektur am Board nur für die Tracks zurück, die gerade geschickt wurden. Das Board spielt auf −21 LUFS (ihr eigener Pegel ist die Jam-Lautstärke dort).
  Ein Board mit älterer Firmware (ohne Alben) bekommt die Tracks wie mit 1.3.0: ohne Ordner, „schon da“ nach dem Namen.
- **Loops vom Nano Board** (nur Mac-App, Knopf mit dem Pfeil nach unten neben dem Senden-Knopf): die Loops, die der
  Looper des großen Boards auf seiner Karte gespeichert hat (am Board: Drum-Menü › „Save loops“, jeder Teil A / B als
  WAV, 48 kHz / 16 Bit, z. B. „Loop 0007 A, 120 BPM, 4 bars.wav“; mit Takten steht das Tempo auch in der Datei, für
  Logic & Co.). Die Liste zeigt die neuesten zuerst, mit Tempo, Takten, Länge, Größe und – wenn das Board die Uhrzeit
  kennt – dem Datum; „Download“ holt per WLAN die, die noch nicht im gewählten Ordner liegen (gleicher Name und gleiche
  Größe = schon da; eine andere Datei gleichen Namens bleibt, der Loop kommt als „… (2).wav“). Das × löscht einen Loop
  auf der Karte (mit Rückfrage). Beim Öffnen bekommt das Board die Uhrzeit des Mac: Loops, die es danach speichert,
  tragen das Datum im Namen (eine eigene Uhr hat es nicht).
- **Cover**: das Bild aus den Tags der Datei (MP3/WAV/AIFF: ID3, M4A: covr, FLAC: PICTURE), sonst ein Bild im Ordner –
  gleich benannt wie der Track, oder `cover`/`folder`/`front`/`album`/`artwork`.jpg/png daneben oder im gewählten
  Ordner, oder das einzige Bild daneben. Ohne Bild bekommt die Platte ein gezeichnetes Label in einer eigenen Farbe mit
  Trackname und Ordner. Interpret und Album aus den Tags stehen unter dem Titel.

## Der LUFS Meter (oben in der großen Ansicht)

Derselbe Meter wie in der App „LUFS Meter“ 1.1.0, mit denselben Zielen und Einstellungen. Er misst den Sound des Nano
über USB (Kanäle 3/4, **LEVEL am Nano auf 10**) und sagt, um wie viele dB das gerade gespielte Preset leiser oder lauter
gemacht werden sollte.

- **Oben in der Leiste**: Audio-Eingang, Kanalpaar (3 / 4 = Sound, 1 / 2 = trockenes DI), Meter an/aus, **Quiet** oder
  **Rehearsal**.
- **Drei Karten**: die Lautheit (Short-term 3 s, Momentary, Integrated, Peak, Pegelbalken mit Zielmarke), der
  **Vorschlag** (z. B. „+2.5 dB: Turn the preset up …“, nach 4 Sekunden Spielen; „New measurement“, „New after a pause“,
  „Take … as the target“) und **Sound and dynamics** (Clean −20 LUFS als leisester Sound, Stufen Edge +1,5, Drive +3,
  Fuzz +3, Lead +3 über Drive; in den Feldern änderbar, „Reset“ stellt sie zurück).
- **History**: der zweite Reiter der Trackliste („Tracks | History“), dort bekommen die Messungen ihre Preset-Namen.
- **Tasten** (große Ansicht): **N** neue Messung, **1–5** der Sound, **P** Quiet/Rehearsal. Die **Leertaste bleibt
  Play/Pause** (im LUFS Meter war sie „New measurement“).
- Der Meter läuft nur in der großen Ansicht. Im Mini-Player ruht er, der Audio-Eingang ist dann zu (kein orangefarbener
  Punkt in der Menüleiste). Mit dem Schalter von Hand ausgeschaltet, bleibt er aus, auch beim nächsten Start.
- Beim ersten Einschalten fragt macOS nach dem „Mikrofon“, diesmal für **Jam Player** (die Erlaubnis der App „LUFS
  Meter“ gilt nicht mit). Es wird nichts aufgenommen.
- Die Ziele und die History der App „LUFS Meter“ werden nicht übernommen (eigener Speicher). Wer dort die Stufen oder
  Clean geändert hat, trägt sie hier einmal neu ein.
- In Chrome wartet der Meter auf einen Klick und bekommt auf dem Mac nur die Kanäle 1/2 (das DI-Signal). Für den Nano
  braucht es die Mac-App. Ihr Helfer `nano-meter` ist derselbe wie im Editor und im LUFS Meter.
- Warum die Ziele so sind: `../lufs-meter/Lautheit-Untersuchung.md`.

## Was gegenüber dem Editor anders ist

- **Ziel-Lautheit**: im Editor hing sie am Drive-Ziel von Auto level (−19 LUFS) plus Versatz (Standard −2). Hier ist
  es ein eigener fester Wert, **Standard −21 LUFS** (dasselbe wie der Editor-Standard), einstellbar −40 … −8.
- **USB-Wiedergabelautstärke des Nano** wird nicht mehr eingerechnet – dafür bräuchte es die Bluetooth-Verbindung zum
  Nano. Steht die USB-Wiedergabe am Nano nicht auf 0 dB, einfach den Gesamtpegel entsprechend verschieben.
- Die **Einstellungen aus dem Editor** (Versatz, Korrekturen nach Gehör, Messwerte) werden nicht übernommen – es ist
  ein eigenes Programm mit eigenem Speicher. Die Korrekturen nach Gehör also einmal neu setzen.
- Die Controller-Fußschalter über die Bluetooth-Brücke des Editors (Board → Editor) gibt es hier nicht; der Player hört
  nur auf normales MIDI (USB oder Bluetooth-MIDI).
- Neu: große Ansicht mit Platte und Cover, Ordner per Drag & Drop, letzter Ordner in der Mac-App, Mini-Fenster,
  „Keep on Top“ (Menü View), Medientasten.

## iPhone und iPhone Duo

Seit 1.2.0 gibt es den Player auch als iPhone-App (SwiftUI, mit LUFS-Meter, MIDI und den drei Ansichten des
iPhone Duo: zugeklappt, halb aufgeklappt, ganz aufgeklappt): `ios/JamPlayer.swiftpm`, Anleitung in
[ios/README.md](ios/README.md).

## Versionen

- **1.6.0** – **Loops zum Nano Board**: „Send loops…“ im Loops-Dialog schickt Audiodateien vom Mac auf die
  Karte des großen Boards (Ordner `loops/`, neben dessen eigenen Loops); am Board kommen sie über das Schlagzeug-Menü
  (Load loop) in Part A oder B. Was nicht 48 kHz / 16 Bit / Stereo ist, wandelt macOS vorher um; das Tempo (aus dem
  acid-Chunk der Datei oder „96 BPM“ im Namen) geht im Kopf der Datei mit. Länger als ein Part (das Board sagt wie
  lang) geht nicht. Braucht die Board-Firmware 1.3.0 (PUT /api/loops). Getestet gegen den nachgestellten Board-Server.
- **1.5.0** – **Loops vom Nano Board**: die Loops, die der Looper des großen Boards auf seiner Karte gespeichert hat,
  per WLAN in einen Ordner auf dem Mac holen (nur die neuen) und am Board löschen. Braucht die Board-Firmware mit
  „Save loops“ (sonst sagt der Dialog, dass die Firmware zu alt ist). Getestet gegen den nachgestellten Board-Server
  (`nano-cortex-controller-p4/firmware/tools/mock-board`) mit Dateien, wie das Board sie schreibt; mit dem echten Board
  noch nicht.

- **1.4.0** – Senden an das Nano Board mit **Alben**: jeder Ordner des Jam Players ist am Board ein eigenes Album. Das
  Board merkt sich zu jedem Track die Datei auf dem Mac (Größe und Änderungszeit), ein Track geht nur noch, wenn er neu
  ist oder sich geändert hat – immer die neueste Version, keine Duplikate. Lose Tracks von früher werden ins passende
  Album verschoben statt doppelt geschickt, umbenannte oder verschobene Dateien am Board umbenannt, gleichnamige Ordner
  an verschiedenen Stellen werden getrennte Alben. Die Cover gehen mit (256 px, JPEG). Braucht die Board-Firmware mit Alben;
  ein älteres Board bekommt die Tracks wie mit 1.3.0. Getestet gegen nachgestellte Board-Server (mit und ohne Alben);
  mit dem echten Board noch nicht.

- **1.3.0** – „An das Nano Board senden“ (Mac-App, `mac-app/board.js`): Tracks per WLAN auf das große Board, mit
  Messwerten und Korrekturen. Getestet gegen einen nachgestellten Board-Server (WAV direkt, MP3 und M4A über
  afconvert); mit dem echten Board noch nicht.

- **iOS 1.2.0** – die iPhone-App (`ios/`), Stand der Mac-App 1.2.0.

- **1.1.0** – Der LUFS Meter 1.1.0 ist eingebaut (oben in der großen Ansicht, History als zweiter Reiter der Liste, mit
  Helfer und Mikrofon-Erlaubnis in der Mac-App), die Platte dafür kleiner. Neue Taste N für eine neue Messung.
  Fenster: Standardhöhe 880, Mindesthöhe 700; in kleinen Fenstern scrollt der Bereich zwischen den Leisten.

- **1.0.1** – Die Trackliste springt nicht mehr bei jedem Neuzeichnen zum laufenden Track zurück (man konnte nicht
  nach unten scrollen, und Klicks trafen manchmal einen anderen Track) und lässt sich immer bis zum Ende scrollen.
  Die Mac-App streamt die Dateien (jamfile://) statt sie ganz durchzureichen – ein Track startet sofort, auch ein
  100-MB-WAV; Apple Lossless wird pro App-Start nur einmal gewandelt. Das Messen läuft in einem Worker (die Seite friert
  nicht mehr ein), die Platte dreht der Browser selbst. Nach einem Mausklick auf einen Knopf bleibt die Leertaste
  Play/Pause (vorher: „nächster Track“ noch einmal).
- **1.0.0** – erste Version.

## Dateien

- `index.html` – der ganze Player (eine Seite), `fonts/` – IBM Plex Sans (SIL OFL 1.1) wie im Editor
- `mac-app/` – Electron-Hülle: `main.js` (Fenster, Menü), `view.js` (Größe groß / mini), `jam.js` (Ordner, Dateien,
  afconvert), `meter.js` + `native/nano-meter.swift` (der Helfer des LUFS Meters, beim Bauen übersetzt; braucht Xcode
  oder die Command Line Tools), `preload.js` (Brücke zur Seite), `build.sh`, `assets/` (Icon, gezeichnet von
  `make-icon.swift`)
- Bauen in einen anderen Ordner, während die App läuft: `JAM_DIST=dist/next ./build.sh`; `./build.sh --zip` legt
  zusätzlich ein Zip in `release/` ab.
