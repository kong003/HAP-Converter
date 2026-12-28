# HAP Converter

Mac-App (SwiftUI, ab macOS 14, Apple Silicon), die Videos und Bildsequenzen mit FFmpeg in HAP umwandelt. Der Projektordner heißt weiterhin `VideoConv`.

## Befehle
- App bauen: `scripts/build-app.sh` → `build/HAP Converter.app`
- Tests: `scripts/test.sh` (findet Testing.framework auch ohne Xcode; braucht FFmpeg)
- Geschwindigkeit messen: `BENCH=/pfad/clip.mov scripts/test.sh --filter Benchmark`

## Aufbau
- `Sources/HAPConverterCore`: Quellen lesen, FFmpeg-Argumente (`Commands`), Prozesse (`FFmpeg`), Ablauf (`Converter`)
- `Sources/HAPConverter`: Oberfläche

## Entscheidungen

### Grundlagen (28.12.2026)
Vorgaben von Kenneth:
- Name „HAP Converter“. Keine Wortspiele („Häppchen“ wurde abgelehnt).
- Varianten Hap, Hap Alpha und Hap Q. Hap Q Alpha und Hap R bewusst nicht, weil FFmpeg sie nicht kodieren kann.
- Nur für den eigenen Mac, keine Weitergabe.
- Funktionen: Stapel per Drag-and-drop, Chunks, Ton, Bildsequenzen, In/Out-Punkte. Kein Ändern von Auflösung oder Bildrate.
- Die Umwandlung soll auf diesem Mac möglichst schnell sein.

Eigene Entscheidungen:
- „Performance“ gibt es als HAP-Variante nicht. Gemeint ist das normale Hap, die Oberfläche beschreibt es so.
- Vorbilder: AVF Batch Exporter (Vidvox), HAPpy, GlEnc. Übernommen: Warteschlange, Variante je Clip, Vorschau, Behandlung krummer Größen.
- FFmpeg wird beim Bauen in die App kopiert. Es muss ein statischer Build mit libsnappy sein. ffprobe ist nicht nötig, `Probe` liest die Ausgabe von `ffmpeg -i`.
- Swift Package statt Xcode-Projekt, weil nur die Command Line Tools installiert sind.

### Geschwindigkeit (28.12.2026)
- FFmpegs HAP-Encoder nutzt nur rund 2,5 von 10 Kernen, weil Snappy je Bild einzeln läuft. HAP besteht nur aus Einzelbildern, darum kodieren bis zu sechs Prozesse je einen Abschnitt, die ohne Neukodierung verbunden werden. Das Ergebnis ist bitgenau gleich (Test `paralleleKodierungIstBitgenau`).
- Gemessen auf M4, 4K, 240 Bilder: Hap 10,4 → 5,4 s, Hap Alpha 14,3 → 6,3 s, Hap Q 17,7 → 7,9 s.
- Bei 8K laufen nur zwei Prozesse; ein dritter brachte 4 % und kostet Arbeitsspeicher.
- H.264 und HEVC werden per VideoToolbox dekodiert, das entlastet die CPU.
- Nicht geteilt wird bei schwankender Bildrate, sehr kurzen Clips oder zu wenig Speicherplatz. Stimmt die Bildzahl eines Abschnitts nicht, wird alles am Stück neu kodiert.
- Abschnitte liegen im Temp-Ordner und brauchen kurzzeitig zusätzlich so viel Platz wie das Ergebnis.
- Bis zu drei Clips sind gleichzeitig offen, damit viele kurze Clips den Mac auslasten.

### Bild und Ton (28.12.2026)
- Größen, die nicht durch 4 teilbar sind, werden auf das nächste Vielfache skaliert (höchstens 2 Pixel), statt schwarze Ränder zu ergänzen.
- HD-Material ohne Farbangabe gilt als BT.709, weil FFmpeg sonst SD-Farben annimmt. HDR wird nach SDR umgerechnet.
- Transparenz wird bei Hap und Hap Q auf Schwarz gerechnet, die App weist darauf hin.
- VP8/VP9 mit Alpha wird über libvpx dekodiert, FFmpegs eigener Decoder verwirft Alpha.
- Ausgabe mit konstanter Bildrate. Ton: erste Spur als PCM 16 Bit.
- Chunks „Automatisch“: 1 bis Full HD, 4 bis 4K, darüber 8.

### Dateien und Prozesse (28.12.2026)
- Nichts wird überschrieben, stattdessen wird durchnummeriert. Geschrieben wird erst in eine versteckte Datei, die am Ende umbenannt wird.
- Prozessende über `terminationHandler`, nicht `waitUntilExit()`: Das blieb auf Hintergrund-Threads hängen.
- Abbruch per SIGKILL statt SIGTERM, damit 4K-Prozesse sofort enden. Teildateien werden ohnehin gelöscht.
- „Anhalten“ bleibt immer ganz rechts, damit ein Doppelklick keinen anderen Knopf trifft.
- Die Vorschau läuft über FFmpeg statt AVPlayer, damit auch HAP, WebM und Bildsequenzen funktionieren. Dafür gibt es keine laufende Wiedergabe.

### GitHub-Repo (28.12.2026)
Vorgabe von Kenneth:
- Das Projekt liegt in `kong003/HAP-Converter` (öffentlich, von Kenneth angelegt).
- Bewusst keine Lizenz: Andere dürfen den Code ansehen, aber nicht frei nutzen.

Eigene Entscheidungen:
- Nur der Quellcode liegt im Repo. Die gebaute App und FFmpeg bleiben draußen; das passt zur Vorgabe „keine Weitergabe“ und hält das Repo klein.
- README auf Deutsch, wie Oberfläche und Kommentare.
- Commits nutzen die GitHub-Noreply-Adresse, damit keine private E-Mail-Adresse öffentlich wird (nur in diesem Repo eingestellt).
