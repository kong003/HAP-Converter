# HAP Converter

Mac-App, die Videos und Bildsequenzen in den Videocodec HAP umwandelt, zum Beispiel für Medienserver und VJ-Software. Die App nutzt FFmpeg und verteilt die Arbeit auf mehrere Prozesse, damit die Umwandlung auf Apple Silicon schnell läuft.

## Funktionen

- Viele Clips auf einmal: Videos, Bildsequenzen oder ganze Ordner ins Fenster ziehen
- Variante für alle Clips gemeinsam oder je Clip einzeln wählbar
- Vorschau mit In- und Out-Punkt, um nur einen Ausschnitt umzuwandeln
- Bildsequenzen aus nummerierten PNG-, TIFF-, JPEG-, TGA- oder BMP-Dateien, Bildrate einstellbar
- Chunks automatisch nach Auflösung oder fest von 1 bis 16
- Ton wird auf Wunsch als PCM mit 16 Bit übernommen (erste Tonspur)
- Vorhandene Dateien werden nie überschrieben, sondern durchnummeriert

| Variante | Eigenschaften |
|---|---|
| Hap | Kleinste Dateien, geringste Last beim Abspielen |
| Hap Alpha | Wie Hap, zusätzlich mit Transparenz |
| Hap Q | Beste Bildqualität, größere Dateien, ohne Transparenz |

Hap Q Alpha und Hap R gibt es nicht, weil FFmpeg sie nicht kodieren kann.

## Gut zu wissen

- Auflösung und Bildrate von Videos lassen sich nicht ändern. Nur Größen, die nicht durch 4 teilbar sind, werden um höchstens 2 Pixel angepasst.
- HDR-Material wird nach SDR umgerechnet.
- Während der Umwandlung wird im Temp-Ordner kurzzeitig zusätzlich etwa so viel Platz gebraucht, wie das Ergebnis groß ist.

## Bauen

Voraussetzungen:

- Mac mit Apple Silicon, ab macOS 14
- Xcode oder die Command Line Tools mit Swift 6 (`xcode-select --install`)
- ein statischer FFmpeg-Build mit libsnappy

```bash
scripts/build-app.sh
```

Das Ergebnis ist `build/HAP Converter.app`. FFmpeg wird beim Bauen in die App kopiert und liegt nicht in diesem Repo. Das Skript nimmt das `ffmpeg` aus dem Suchpfad und bricht mit einer Meldung ab, wenn es sich nicht eignet. Ein anderes FFmpeg gibst du so an:

```bash
FFMPEG=/pfad/zu/ffmpeg scripts/build-app.sh
```

## Tastenkürzel

| Taste | Funktion |
|---|---|
| ⌘O | Clips hinzufügen |
| ⌘↩ | Umwandeln |
| ⌘. | Anhalten |
| ← / → | Ein Bild zurück / vor |
| I / O | In- / Out-Punkt setzen |
| ⌫ | Ausgewählten Clip aus der Liste entfernen |

## Tests

```bash
scripts/test.sh
```

Die Tests brauchen FFmpeg. Geschwindigkeit mit einem eigenen Clip messen:

```bash
BENCH=/pfad/clip.mov scripts/test.sh --filter Benchmark
```

## Aufbau

- `Sources/HAPConverterCore`: Quellen lesen, FFmpeg-Argumente, Prozesse, Ablauf der Umwandlung
- `Sources/HAPConverter`: Oberfläche in SwiftUI
- `CLAUDE.md`: Entscheidungen und ihre Begründungen
