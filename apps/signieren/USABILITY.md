# Signieren – Bedienbarkeit

Durchgang durch jeden Bildschirm. Format: Bildschirm → Problem → Lösung. Status am Ende der Zeile: erledigt / übersprungen (Grund).

## Apps
1. Zeile → Wischen kennt nur Umbenennen und (lokal) Entfernen; Löschen steckt tief im Detail-Sheet → rechts wischen: Löschen (mit Rückfrage), Umbenennen; links wischen: Installieren / Aktualisieren, Neu signieren. – erledigt
2. Zeile → Langer Druck kennt nur Umbenennen → Kontextmenü mit Installieren, Neu signieren, Umbenennen, Duplizieren, Bundle-ID kopieren, Löschen. – erledigt
3. Zeile → Knopf heißt immer „Installieren“, auch bei Update; klein (unter 44 pt); bleibt bedienbar, während eine Offline-Aktion läuft → „Aktualisieren“ bei Update, normale Größe, gesperrt solange eine Aktion läuft. – erledigt
4. Leere Liste → nur leerer Bildschirm → Leerzustand mit einer klaren Aktion („Zu den Quellen“). – erledigt
5. Server nicht erreichbar → Hinweis ohne Wiederholen-Knopf → „Erneut versuchen“ im Hinweis. – erledigt
6. Symbolleiste → Symbole ohne Beschriftung (Updates suchen, Alle neu signieren) → Label (VoiceOver, Hilfetext). – erledigt
7. Fortschritt der angetippten Aktion steht als eigene Zeile über der Liste, nicht an der App → bleibt oben (Aufträge haben keine App-Zuordnung vom Server). – übersprungen (Server liefert keine App-ID je Auftrag)
8. Suche, Sortierung, Update-Zähler am Tab → vorhanden. – erledigt (nichts zu tun)

## Quellen
9. App-Zeile → kein Kontextmenü, kein Wischen → links wischen: Laden; Kontextmenü: Laden, Bundle-ID kopieren, Download-Link kopieren. – erledigt
10. „Mehr anzeigen“ als Knopf → lädt beim Scrollen nach. – erledigt
11. Suche ohne Treffer → graue Textzeile → Leerzustand für die Suche. – erledigt
12. „Laden“-Knopf klein → normale Größe. – erledigt
13. Quelle entfernen → Wischen mit Rückfrage. – erledigt (nichts zu tun)

## Hochladen
14. Link- und Repo-Feld → Return macht nichts, Tastatur bleibt beim Scrollen → Return startet die Aktion, Tastatur schließt beim Scrollen. – erledigt
15. Nach dem Start geht der Nutzer nicht automatisch zu „Apps“ → Fußzeilen sagen, wo die App landet; Auftrags-Symbol zeigt den Lauf. – übersprungen (ungebetener Tabwechsel wäre aufdringlich)

## Gerät
16. Neu: Geräteverwaltung (Belegung „n / 100“, Liste, Entfernen mit Rückfrage, Aktivieren, per UDID hinzufügen; offline nur Liste aus dem Zwischenspeicher). – erledigt
17. Alles andere (Rückfragen bei „Alles installieren“ und „Neu signieren“, Ziehen zum Aktualisieren) → vorhanden. – erledigt (nichts zu tun)

## App-Detail
18. Hauptaktion „Installieren“ steht erst im zweiten Abschnitt → ganz nach oben. – erledigt
19. Löschen mit Rückfrage → vorhanden. – erledigt (nichts zu tun)

## Umbenennen-Sheet
20. Feld nicht fokussiert, Return schließt nicht → Fokus beim Öffnen, Return speichert. – erledigt

## Übergreifend
21. Dynamic Type: Zeilen mit festem Symbol, Text und Knopf können bei sehr großer Schrift eng werden → nicht angefasst (kein Gestaltungswechsel gewünscht, Zeilen sind einzeilig begrenzt). – übersprungen
22. Haptik bei Erfolg/Fehler → vorhanden (Auftragsende). – erledigt (nichts zu tun)
