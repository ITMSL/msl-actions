# msl-actions

Geteilte GitHub-Actions-Mechanik (Composite Actions + ein wiederverwendbarer
Workflow) für die CI/CD-Pipelines mehrerer MSL-interner Repositories.

Dieses Repo enthält keine eigenständige Anwendung — nur Automatisierung, die
von den Workflows anderer Repos per `uses: ITMSL/msl-actions/...@main`
eingebunden wird:

- **`.github/actions/next-version`** — berechnet CalVer und SemVer aus der
  Git-Historie des aufrufenden Repos (Conventional-Commits-Auswertung).
  Der CalVer-Kalendertag zählt in Berliner Zeit (CET/CEST), nicht UTC.
- **`.github/actions/release-tags`** — setzt Git-Tags und legt das
  GitHub-Release für die berechnete Version an.
- **`.github/actions/lauf-aktuell`** — erkennt, ob ein master-Lauf von einem
  neueren Commit überholt wurde, damit der Aufrufer Image-Push, Tag und Release
  überspringen kann. Liefert nur die Entscheidung.
- **`.github/actions/flyway-guard`** — prüft geänderte Datenbank-Migrationen
  (Flyway-SQL, Liquibase-XML, eigene Migrationsläufer) auf Statements, die
  einen Image-Rollback unmöglich machen würden.
- **`.github/actions/ist-extraktor`** — prüft die eingecheckte
  `docs/architektur/ist.json` gegen den Code des aufrufenden Repos (ausgehende
  Verbindungen, Secret-Guard, Form-Guard für öffentliche Repos). Node 24, keine
  Abhängigkeiten. Siehe dessen README.
- **`.github/workflows/deploy-stack.yml`** — wiederverwendbarer
  Deploy-Workflow: löst die Zielversion auf, baut eine Vorschau, ruft per SSH
  ein serverseitig fest gebundenes Deploy-Kommando auf und verifiziert das
  Ergebnis. Zielserver, Port und User sind Eingaben des Aufrufers — dieses
  Repo kennt keine konkrete Infrastruktur.

Jede Komponente hat eigene Tests (`*.test.sh`), die in der CI dieses Repos
laufen und die Vertrauensgrundlage für den Einsatz in den abhängigen
Pipelines sind.

## Warum ein eigenes, öffentliches Repo

Die eigentliche MSL-Infrastruktur (Server, Betriebsdaten, Service-Verträge)
lebt in einem privaten Repo. Composite Actions und wiederverwendbare
Workflows zählen für Dependabot aber als Abhängigkeiten — ein privates
Ziel-Repo macht den `github-actions`-Dependabot-Updater in allen
referenzierenden Repos komplett funktionsunfähig, nicht nur für die
betroffenen Referenzen selbst. Dieses Repo enthält deshalb ausschließlich die
generische Automatisierungsmechanik, ohne jede Angabe zur MSL-Infrastruktur.

## Nutzung

Dieses Repo ist auf den internen Gebrauch durch MSL-Repositories
zugeschnitten (Namenskonventionen, Version-/Release-Schema, unterstützte
Migrationswerkzeuge). Es steht öffentlich, damit Dependabot es erreichen
kann — nicht als allgemein wiederverwendbares Actions-Paket für Dritte.

### Überholte Läufe

Ein Lauf gilt als überholt, wenn ein neuerer Commit des Branches einen eigenen
Push-Lauf desselben Workflows hat, gleich in welchem Zustand (laufend,
erfolgreich, fehlgeschlagen, abgebrochen), oder wenn sein Commit nicht mehr
Vorfahre des Branches ist. Der Grund: Ein neuerer Lauf kann sein Image schon
gepusht haben und erst danach rot werden; ein Rerun des älteren Laufs würde
`:latest` sonst zurückdrehen. Neuere Commits ohne eigenen Lauf (`paths-ignore`,
`[skip ci]`, Zwischencommits eines Mehrfach-Pushes) überholen nicht. Ausnahme,
bewusst konservativ: Bei mehr als 100 neueren Commits gilt der Lauf ohne Blick
auf die Läufe als überholt und veröffentlicht nichts; der nächste Lauf eines
neueren Commits holt das nach. Der
Workflow braucht zusätzlich zu den vorhandenen Rechten `permissions: actions:
read`; die Action schreibt `aktuell=true|false` und `grund`:

```yaml
permissions:
  contents: write
  actions: read
steps:
  - id: vor_push
    if: github.ref == 'refs/heads/master' && github.event_name == 'push'
    uses: ITMSL/msl-actions/.github/actions/lauf-aktuell@main
    with:
      token: ${{ secrets.GITHUB_TOKEN }}
  - name: Image bauen und pushen
    if: github.ref == 'refs/heads/master' && github.event_name == 'push' && steps.vor_push.outputs.aktuell == 'true'
    # ...
  - id: vor_tag
    if: github.ref == 'refs/heads/master' && github.event_name == 'push' && steps.vor_push.outputs.aktuell == 'true'
    uses: ITMSL/msl-actions/.github/actions/lauf-aktuell@main
    with:
      token: ${{ secrets.GITHUB_TOKEN }}
  - name: Tags und Release
    if: github.ref == 'refs/heads/master' && github.event_name == 'push' && steps.vor_push.outputs.aktuell == 'true' && steps.vor_tag.outputs.aktuell == 'true'
    uses: ITMSL/msl-actions/.github/actions/release-tags@main
    with:
      token: ${{ secrets.GITHUB_TOKEN }}
      # calver, semver, semver_changed ...
```

Die zweite Prüfung sitzt direkt vor `release-tags`, weil zwischen Image-Push und
Tag Zeit vergeht. Ein Rerun ist nur für den neuesten Lauf sinnvoll; ältere
Läufe überspringen. Reruns von Läufen, deren Commit die Prüfung noch nicht
enthält, bleiben ungeschützt.

### Ist-Extraktor

Ein Aufruf je Repo in einem Prüf-Job, auf einen Commit-SHA gepinnt:

```yaml
- uses: actions/checkout@v7
- uses: ITMSL/msl-actions/.github/actions/ist-extraktor@<sha>
```

Das Repo braucht `docs/architektur/ist.json` und `docs/architektur/ist-regeln.md`.
Beides legt `archify-ist update` an; Regelsyntax, Exit-Codes und die lokale
Reparatur stehen in `.github/actions/ist-extraktor/README.md`.
