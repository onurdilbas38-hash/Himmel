# Himmel

Private Wetter-App für iPhone (iOS 26), gemacht für Solingen, nutzbar für jeden Ort.

## Was drin ist

- Regen in Klartext, Regenradar mit zwei Stunden Vorschau, amtliche Warnungen
- 30 Stunden, 10 Tage mit Sicherheitsanzeige, Messwerte der nächsten DWD-Station
- Tipps: Anziehen, trockenes Zeitfenster, Eiskratzen, Vergleich mit gestern, Sonnenschutz, Lüften
- Pollen, Luftqualität, UV, Sonne und Mond
- Trefferquote der letzten 30 Tage je Wettermodell
- Widgets, Regen-Countdown als Live-Aktivität, Mitteilungen, Hell/Dunkel

## Einrichten

1. [App-IDs anlegen](https://developer.apple.com/account/resources/identifiers/list): `de.onurdilbas.wetter` und `de.onurdilbas.wetter.widgets`. Keine Capabilities ankreuzen.
2. [App Store Connect](https://appstoreconnect.apple.com/apps): Neue App, iOS, Deutsch, Bundle-ID `de.onurdilbas.wetter`, SKU `himmel`.
3. Im Repository unter Settings > Secrets and variables > Actions dieselben vier Secrets wie bei Aabsin anlegen: `TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.
4. Actions > „2 An TestFlight senden“ > Run workflow.

Ein TestFlight-Build läuft nach 90 Tagen ab. Vorher den Workflow neu starten.

## Wie die Vorhersage entsteht

- Bis 48 Stunden: Mittel aus DWD ICON (Open-Meteo) und DWD-Ortsprognose MOSMIX (Bright Sky), in den ersten Stunden an die Messstation angeglichen.
- Danach: Mittel aus allen verfügbaren Modellen (dazu ECMWF, GFS, Météo-France).
- Fällt eine Quelle aus, rechnet die App mit den übrigen. Ohne Netz zeigt sie den letzten Stand mit Uhrzeit.

„1 Code prüfen“ testet die Rechenlogik und fragt jede Quelle einmal echt ab.

## Quellen

Deutscher Wetterdienst über [Bright Sky](https://brightsky.dev), [Open-Meteo](https://open-meteo.com) (CC BY 4.0, kostenlos nur für nicht kommerzielle Nutzung), Copernicus CAMS.
