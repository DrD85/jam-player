# Jam Player fürs iPhone (und fürs iPhone Duo)

Der Jam Player als eigene iPhone-App, nicht als Webseite in einer Hülle: eine SwiftUI-App mit AVAudioEngine. Sie
kann alles, was der Player auf dem Mac kann, plus Sperrbildschirm und Scharnier. Version 1.6.0, wie die Mac-App.

## Drei Ansichten, je nach Scharnier

- **Zugeklappt oder normales iPhone:** der Handy-Player. Platte mit Cover, Titel, Messwerte, Zeitleiste, Zurück /
  Play / Vor, die beiden Pegel. Trackliste und LUFS-Meter öffnen sich als Blätter (Knöpfe rechts neben dem Transport).
- **Halb aufgeklappt (wie ein kleiner Laptop):** oben, stehend, die Platte und der Titel, dazu eine Zeile des
  LUFS-Meters. Unten, liegend, direkt unter dem Falz Transport, Zeitleiste und Pegel, darunter die Reiter
  **Tracks | Meter | History**. Seitlich gehalten liegen die beiden Hälften links und rechts vom Falz.
- **Ganz aufgeklappt:** die große Ansicht wie auf dem Mac. Platte und Titel, darunter der LUFS-Meter (Anzeige,
  Vorschlag, die fünf Sounds als Leiste; die Stufen hinter dem Regler-Knopf), dann die Liste (Tracks | History) und
  unten die Leiste.

Die App liest das Scharnier mit `onHingeChange` (iOS 27.1) und legt die Hälften um den Falz, den das System meldet
(`reservedRegions(kind: .division)`).

## Was sie kann

- **Ordner:** Ordner-Knopf → „Choose a folder …“ öffnet die Dateien-App (auch iCloud Drive). Die App merkt sich den
  Ordner und öffnet ihn beim nächsten Start wieder. Dateien, die nur in iCloud liegen, lädt sie beim Messen oder
  Abspielen. Unterordner zählen mit, sortiert wird natürlich.
- **Eigener Ordner:** „Jam Player's own folder“ ist der Ordner der App. Er erscheint in der Dateien-App unter „Auf
  meinem iPhone › Jam Player“ und im Finder, wenn das iPhone am Mac hängt. Dort kann man Tracks hineinziehen, falls der
  Logic-Ordner in der Dateien-App nicht auftaucht.
- **Lautheit:** genau die Messung der Mac-App (BS.1770, K-Filter, Gating, der Bass zählt weniger: Hochpass 200 Hz,
  + 1,4 dB, höchstens 3 dB). Am Mac verglichen: gleiche Werte auf ein Hundertstel, auch auf drei deiner Tracks gegen
  die Werte der Mac-App. Ein 6-Minuten-WAV braucht in der Release-Version Bruchteile einer Sekunde. Gemessen wird
  einmal, danach liegt der Wert im Speicher der App.
- **Pegel:** „− | −21.0 LUFS · all | +“ und „− | 0.0 dB · track | +“ nach Gehör (Antippen der Zahl löscht). Spitzen
  bleiben unter −1 dBFS; leise Tracks werden auch angehoben (bis +24 dB).
- **Formate:** mp3, m4a (AAC und Apple Lossless), aac, wav, aiff, caf, flac. Anders als im Browser kann das iPhone
  Apple Lossless und AIFF selbst lesen. Nicht dabei: ogg und opus.
- **Cover:** aus den Tags (MP3, M4A, FLAC), sonst ein Bild im Ordner (gleich benannt, oder cover / folder / front …),
  sonst ein gezeichnetes Label in der eigenen Farbe des Tracks.
- **Sperrbildschirm, Kontrollzentrum, Kopfhörertasten:** Play/Pause, Vor, Zurück, Springen, mit Titel und Cover.
  Spielt weiter, wenn das iPhone gesperrt ist oder eine andere App vorn ist.
- **Ausgang:** der AirPlay-Knopf oben (das System-Menü). Steckt der Nano per USB-C, nimmt iOS ihn von selbst.
- **MIDI:** Klaviertasten-Knopf. Learn für Zurück / Play / Stop / Vor. Voreinstellung wie am Mac: Nano Cortex
  Controller im Looper-Modus (CC 102 / 107 / 108 auf Kanal 16) und die Transport-Tasten des Nektar CS12.
  **„Bluetooth MIDI …“** verbindet Bluetooth-MIDI-Geräte, etwa das Controller-Board.
- **LUFS-Meter:** derselbe wie in LUFS Meter 1.1.0 und der Mac-App, mit Zielen, Vorschlag, „Take … as the target“,
  „New after a pause“ und History. Am iPhone liefert der Nano per USB-C alle vier Kanäle; der Meter nimmt 3 / 4. Er
  bleibt aus, bis man ihn einschaltet. Beim ersten Mal fragt iOS nach dem Mikrofon. Zugeklappt hört er nur zu, solange
  sein Blatt offen ist.
- **Nano Board (7"):** der Knopf ganz rechts oben öffnet das Blatt „Nano Board“, wie in der Mac-App:
  - **Send tracks** schickt die Tracks des Ordners per WLAN auf die microSD des Boards, jeder Ordner ein Album, mit
    Lautheit, Korrektur nach Gehör und Cover (≤ 256 px, JPEG). Was das Board schon hat, geht nur als neuere Fassung
    wieder hin; umbenannte oder verschobene Tracks werden auf dem Board umbenannt / verschoben statt neu geschickt.
    Formate, die das Board nicht liest, werden vorher in 16-bit-WAV umgerechnet. „Also the tracks the board has
    already“ schickt alles.
  - **Loops** zeigt die Loops des Boards, lädt die neuen in den Ordner „Loops from the Nano Board“ (im eigenen Ordner
    der App, wird nicht als Track gelistet), löscht einzelne und schickt Audiodateien als Loop hin (48 kHz, Tempo aus
    dem Namen, z. B. „Groove 120bpm“, Länge passend zum Looper des Boards).
  - Das Board wird unter `nano-board.local` / `192.168.4.1` gesucht. Beim ersten Mal fragt iOS nach dem lokalen
    Netzwerk.
  Die Regeln (Namen, Stempel, Schritte, Umrechnung) sind dieselben wie in `mac-app/board.js`; am Mac gegen den
  Stand-in des Boards Datei für Datei verglichen (`claude-werkzeuge/jam-board-test/run.sh`).

## Installieren

Mit Xcode 27.1 (Persönliches Team, wie bei der Duo-DAW):

```bash
cd ios/JamPlayer.swiftpm
xcodebuild -scheme JamPlayer -configuration Release -destination 'id=<UDID>' -derivedDataPath /tmp/jamplayer-device -allowProvisioningUpdates DEVELOPMENT_TEAM=2ZV2D5MFR2 build
```

```bash
xcrun devicectl device install app --device <UDID> /tmp/jamplayer-device/Build/Products/Release-iphoneos/JamPlayer.app
```

Die UDID zeigt `xcrun devicectl list devices`. Oder in Xcode `ios/JamPlayer.swiftpm` öffnen, das iPhone wählen, ▶.
Mit dem kostenlosen Konto hält die Signatur 7 Tage, danach neu installieren. Beim ersten Start evtl. dem Entwickler
vertrauen (Einstellungen › Allgemein › VPN & Geräteverwaltung).

Im Simulator:

```bash
xcodebuild -scheme JamPlayer -destination 'platform=iOS Simulator,name=iPhone Duo' -derivedDataPath /tmp/jamplayer build
```

## Startargumente für Tests

`-folder "Jam Test"` (ein Ordner im eigenen Ordner der App), `-autoplay YES`, `-silent YES` (ohne Ton),
`-meterTest YES` (Meter auf einem Testton, ohne Mikrofon), `-posture phone|half|flat` (Ansicht erzwingen),
`-sheet meter|list|board`, `-tab meter|history`, `-boardTab loops`, `-snapshot 669x951` (Bild der App in dieser Größe in den eigenen Ordner).
Im Simulator stellt man das Scharnier von Hand in DeviceHub.

## Anders als am Mac

- Ausgang über das System-Menü statt einer eigenen Liste.
- Kein Ziehen eines Ordners aufs Fenster; dafür der eigene Ordner der App.
- Die Einstellungen (Pegel, Korrekturen nach Gehör, Meter-Ziele, MIDI) hat die App für sich; sie werden nicht vom
  Mac übernommen.
- Schrift: IBM Plex Sans Medium und SemiBold (aus dem Controller-Projekt, SIL OFL 1.1).

## Noch nicht ausprobiert

Geprüft im Simulator des iPhone Duo:
- zugeklappt, wie es läuft;
- halb und ganz aufgeklappt über Bilder in der echten Größe;
- sieben Tracks nacheinander, MP3, AAC, FLAC, WAV, AIFF und Apple Lossless gemischt.

Am echten iPhone Duo ist die App installiert, aber noch nicht bedient. Offen:
- das echte Scharnier;
- deine Tracks aus iCloud;
- der Nano am USB-C mit dem Meter;
- Bluetooth MIDI mit dem Board;
- der Sperrbildschirm;
- das Nano-Board-Blatt (1.6.0): bisher nur als Mac-Catalyst-Testkopie gegen den Stand-in des Boards gelaufen, nicht
  am echten Board, nicht mit iCloud-Dateien, und die Frage nach dem lokalen Netzwerk noch nicht gesehen.
