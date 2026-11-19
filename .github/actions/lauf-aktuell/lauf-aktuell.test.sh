#!/usr/bin/env bash
# Tests fuer lauf-aktuell.sh. Kein echtes Netz: gh wird durch eine Stub-
# Funktion ersetzt, die ueber STUB_*-Variablen gesteuert wird, jeden Aufruf in
# eine Logdatei schreibt (keine Shell-Variable, siehe release-tags.test.sh)
# und die uebergebene --jq-Expression mit dem echten jq auf eine JSON-Vorlage
# anwendet -- so laufen die jq-Ausdruecke des Skripts mit. Bei Fehlerfaellen
# endet der Stub wie echtes gh: Exit 1 und der JSON-Fehlerbody auf STDOUT.
# Das Skript laeuft jeweils als eigener Prozess (Exit-Code, GITHUB_OUTPUT und
# GITHUB_STEP_SUMMARY werden geprueft); einmal wird es gesourct, um den
# BASH_SOURCE/$0-Guard zu belegen.
# Die gh()-Stub-Funktion wird nur INDIREKT aus dem Skript-Prozess aufgerufen
# (export -f); shellcheck haelt ihren Rumpf faelschlich fuer unerreichbar.
# shellcheck disable=SC2317
set -uo pipefail
HIER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKRIPT="$HIER/lauf-aktuell.sh"
FEHLER=0

if ! command -v jq >/dev/null 2>&1; then
  echo "FEHLER: jq wird fuer den gh-Stub benoetigt." >&2
  exit 1
fi

pruefe() { # pruefe <name> <erwartet> <ist>
  if [ "$2" = "$3" ]; then
    echo "  ok   $1"
  else
    echo "  FAIL $1: erwartet '$2', war '$3'"; FEHLER=$((FEHLER+1))
  fi
}

enthaelt() { # enthaelt <name> <nadel> <heuhaufen>
  case "$3" in
    *"$2"*) echo "  ok   $1" ;;
    *) echo "  FAIL $1: '$2' nicht enthalten in '$3'"; FEHLER=$((FEHLER+1)) ;;
  esac
}

zaehle() { # zaehle <muster> <datei>
  grep -c -- "$1" "$2" || true
}

# shellcheck source=lauf-aktuell.sh
# shellcheck disable=SC1091
source "$SKRIPT"

NEU1="2222222222222222222222222222222222222222"
NEU2="3333333333333333333333333333333333333333"
ALT="0000000000000000000000000000000000000000"
FREMD="9999999999999999999999999999999999999999"
CI_URL="https://github.com/ITMSL/test-repo/actions/runs"

GH_LOG_FILE="$(mktemp)"
OUT_DATEI="$(mktemp)"
SUMMARY_DATEI="$(mktemp)"
export GH_LOG_FILE
export GH_RETRY_SLEEP=0
export GH_TOKEN="dummy"

compare_setzen() { # compare_setzen <status> <total_commits> [sha...]
  local status="$1" total="$2" commits="" s
  shift 2
  for s in "$@"; do commits="${commits:+$commits,}{\"sha\":\"$s\"}"; done
  export STUB_COMPARE_JSON="{\"status\":\"$status\",\"total_commits\":$total,\"commits\":[$commits]}"
}

LAUF_NR=0
LAUF_LISTE=""
lauf_hinzu() { # lauf_hinzu <head_sha> <status> [conclusion]
  local conclusion="null"
  [ -n "${3:-}" ] && conclusion="\"$3\""
  LAUF_NR=$((LAUF_NR+1))
  LAUF_LISTE="${LAUF_LISTE:+$LAUF_LISTE,}{\"head_sha\":\"$1\",\"status\":\"$2\",\"conclusion\":$conclusion,\"html_url\":\"$CI_URL/$LAUF_NR\"}"
  export STUB_RUNS_JSON="{\"total_count\":$LAUF_NR,\"workflow_runs\":[$LAUF_LISTE]}"
}

zuruecksetzen() {
  : > "$GH_LOG_FILE"
  : > "$OUT_DATEI"
  : > "$SUMMARY_DATEI"
  LAUF_NR=0
  LAUF_LISTE=""
  export STUB_RUNS_JSON='{"total_count":0,"workflow_runs":[]}'
  compare_setzen ahead 1 "$NEU1"
  export STUB_COMPARE_FEHLER=0
  export STUB_RUNS_FEHLER=0
  export GITHUB_REPOSITORY="ITMSL/test-repo"
  export TARGET_SHA="1111111111111111111111111111111111111111"
  export GITHUB_REF="refs/heads/master"
  export GITHUB_WORKFLOW_REF="ITMSL/test-repo/.github/workflows/ci.yml@refs/heads/master"
}

# Stub fuer `gh`: bildet nur die zwei Aufrufmuster nach, die lauf-aktuell.sh
# nutzt (compare, workflow-runs). Die ersten STUB_*_FEHLER Aufrufe scheitern
# mit Exit 1 und Fehlerbody auf stdout.
gh() {
  echo "CALL: $*" >> "$GH_LOG_FILE"
  local jq_ausdruck="" vorher="" a json fehler_bis n
  for a in "$@"; do
    [ "$vorher" = "--jq" ] && jq_ausdruck="$a"
    vorher="$a"
  done
  case "$2" in
    repos/ITMSL/test-repo/compare/*)
      json="$STUB_COMPARE_JSON"; fehler_bis="$STUB_COMPARE_FEHLER"
      n="$(grep -c 'CALL: api repos/ITMSL/test-repo/compare/' "$GH_LOG_FILE" || true)"
      ;;
    repos/ITMSL/test-repo/actions/workflows/*/runs*)
      json="$STUB_RUNS_JSON"; fehler_bis="$STUB_RUNS_FEHLER"
      n="$(grep -c 'CALL: api repos/ITMSL/test-repo/actions/workflows/' "$GH_LOG_FILE" || true)"
      ;;
    *)
      echo "Stub: unerwarteter Aufruf: $*" >&2
      return 2
      ;;
  esac
  if [ "$n" -le "$fehler_bis" ]; then
    echo '{"message":"Server Error","documentation_url":"https://docs.github.com/rest","status":"502"}'
    return 1
  fi
  printf '%s' "$json" | jq -r "$jq_ausdruck" | tr -d '\r'
}
export -f gh

ausfuehren() {
  ausgabe="$(GITHUB_OUTPUT="$OUT_DATEI" GITHUB_STEP_SUMMARY="$SUMMARY_DATEI" bash "$SKRIPT" 2>&1)"; rc=$?
  out="$(cat "$OUT_DATEI")"
  summary="$(cat "$SUMMARY_DATEI")"
  compare_aufrufe="$(zaehle 'CALL: api repos/ITMSL/test-repo/compare/' "$GH_LOG_FILE")"
  runs_aufrufe="$(zaehle 'CALL: api repos/ITMSL/test-repo/actions/workflows/' "$GH_LOG_FILE")"
}

echo "Fall 0: Sourcen fuehrt den Hauptablauf nicht aus, Funktionen sind verfuegbar"
pruefe "lauf_pruefen definiert" "lauf_pruefen" "$(declare -F lauf_pruefen)"
pruefe "mit_retry definiert"    "mit_retry"    "$(declare -F mit_retry)"

echo "Fall 1: identical -> aktuell, genau ein API-Aufruf"
zuruecksetzen
compare_setzen identical 0
ausfuehren
pruefe "exit"               "0" "$rc"
pruefe "aktuell=true"       "1" "$(echo "$out" | grep -c '^aktuell=true$' || true)"
pruefe "grund gesetzt"      "1" "$(echo "$out" | grep -c '^grund=.' || true)"
pruefe "compare-Aufrufe"    "1" "$compare_aufrufe"
pruefe "runs-Aufrufe"       "0" "$runs_aufrufe"
pruefe "keine Warnung"      "0" "$(echo "$ausgabe" | grep -c '^::warning' || true)"
pruefe "Summary leer"       ""  "$summary"
enthaelt "compare-URL Basis...Branch" "compare/1111111111111111111111111111111111111111...master?per_page=100" "$(cat "$GH_LOG_FILE")"

for zustand in in_progress queued pending waiting requested; do
  echo "Fall 2 ($zustand): ahead + neuerer Lauf mit Status $zustand -> ueberholt"
  zuruecksetzen
  compare_setzen ahead 2 "$NEU1" "$NEU2"
  lauf_hinzu "$ALT" completed success
  lauf_hinzu "$NEU1" "$zustand"
  ausfuehren
  pruefe "exit"           "0" "$rc"
  pruefe "aktuell=false"  "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
  enthaelt "grund nennt Commit" "2222222" "$(echo "$out" | grep '^grund=')"
  enthaelt "grund nennt Lauf-URL" "$CI_URL/2" "$(echo "$out" | grep '^grund=')"
  enthaelt "Warnung" "::warning title=Überholter Lauf::Commit 1111111 ist nicht mehr der neueste Stand von master" "$ausgabe"
  enthaelt "Warnung Folge" "Image-Push, Tag und Release entfallen; der Lauf endet grün." "$ausgabe"
done

echo "Fall 3: ahead + neuerer Lauf completed/success -> ueberholt, Summary gefuellt"
zuruecksetzen
compare_setzen ahead 2 "$NEU1" "$NEU2"
lauf_hinzu "$NEU2" completed success
ausfuehren
pruefe "exit"           "0" "$rc"
pruefe "aktuell=false"  "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
pruefe "grund einzeilig" "1" "$(echo "$out" | grep -c '^grund=' || true)"
pruefe "out hat 2 Zeilen" "2" "$(echo "$out" | wc -l | tr -d ' ')"
enthaelt "grund nennt 3333333" "3333333" "$out"
enthaelt "Summary Ueberschrift" "Überholter Lauf" "$summary"
enthaelt "Summary Lauf-Commit" "1111111" "$summary"
enthaelt "Summary Link" "$CI_URL/1" "$summary"
pruefe "runs-Aufrufe" "1" "$runs_aufrufe"
enthaelt "Workflow-Datei aus WORKFLOW_REF" "actions/workflows/ci.yml/runs?branch=master&event=push&per_page=100" "$(cat "$GH_LOG_FILE")"

for ergebnis in failure cancelled skipped timed_out; do
  echo "Fall 4 ($ergebnis): ahead + neuerer Lauf completed/$ergebnis -> ueberholt"
  zuruecksetzen
  compare_setzen ahead 1 "$NEU1"
  lauf_hinzu "$NEU1" completed "$ergebnis"
  ausfuehren
  pruefe "exit"          "0" "$rc"
  pruefe "aktuell=false" "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
  enthaelt "grund nennt Commit" "2222222" "$(echo "$out" | grep '^grund=')"
  enthaelt "grund nennt Ergebnis" "($ergebnis)" "$(echo "$out" | grep '^grund=')"
  enthaelt "Warnung" "::warning title=Überholter Lauf::" "$ausgabe"
done

echo "Fall 5: ahead, Laeufe nur fuer aeltere/fremde SHAs (auch der eigene laeuft) -> aktuell + notice"
zuruecksetzen
compare_setzen ahead 1 "$NEU1"
lauf_hinzu "$TARGET_SHA" in_progress
lauf_hinzu "$ALT" completed success
lauf_hinzu "$FREMD" queued
ausfuehren
pruefe "exit"          "0" "$rc"
pruefe "aktuell=true"  "1" "$(echo "$out" | grep -c '^aktuell=true$' || true)"
enthaelt "notice" "::notice::" "$ausgabe"
pruefe "keine Warnung" "0" "$(echo "$ausgabe" | grep -c '^::warning' || true)"

echo "Fall 6: ahead ohne jeden Lauf -> aktuell + notice"
zuruecksetzen
compare_setzen ahead 1 "$NEU1"
ausfuehren
pruefe "exit"          "0" "$rc"
pruefe "aktuell=true"  "1" "$(echo "$out" | grep -c '^aktuell=true$' || true)"
enthaelt "notice" "::notice::" "$ausgabe"
pruefe "runs-Aufrufe"  "1" "$runs_aufrufe"

for zustand in behind diverged; do
  echo "Fall 7 ($zustand): Commit nicht mehr Vorfahre des Branches -> ueberholt, kein runs-Aufruf"
  zuruecksetzen
  compare_setzen "$zustand" 0
  ausfuehren
  pruefe "exit"          "0" "$rc"
  pruefe "aktuell=false" "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
  enthaelt "grund" "nicht mehr Vorfahre von master" "$(echo "$out" | grep '^grund=')"
  enthaelt "Warnung" "::warning title=Überholter Lauf::" "$ausgabe"
  pruefe "compare-Aufrufe" "1" "$compare_aufrufe"
  pruefe "runs-Aufrufe"    "0" "$runs_aufrufe"
done

echo "Fall 8: unbekannter compare-Status -> Exit 1, nichts in GITHUB_OUTPUT (fail-closed)"
zuruecksetzen
compare_setzen bogus 1 "$NEU1"
ausfuehren
pruefe "exit"             "1" "$rc"
pruefe "GITHUB_OUTPUT leer" "" "$out"
enthaelt "Meldung" "bogus" "$ausgabe"
pruefe "runs-Aufrufe"     "0" "$runs_aufrufe"

echo "Fall 9: total_commits groesser als gelieferte Commits -> ueberholt"
zuruecksetzen
compare_setzen ahead 150 "$NEU1" "$NEU2"
ausfuehren
pruefe "exit"          "0" "$rc"
pruefe "aktuell=false" "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
enthaelt "grund" "mehr als 2 neuere Commits" "$(echo "$out" | grep '^grund=')"
pruefe "runs-Aufrufe"  "0" "$runs_aufrufe"

echo "Fall 9b: ahead mit nicht-numerischem total_commits -> Exit 1, nichts in GITHUB_OUTPUT"
zuruecksetzen
compare_setzen ahead null "$NEU1"
ausfuehren
pruefe "exit"             "1" "$rc"
pruefe "GITHUB_OUTPUT leer" "" "$out"
enthaelt "Meldung" "keine Zahl" "$ausgabe"
pruefe "runs-Aufrufe"     "0" "$runs_aufrufe"

echo "Fall 10: compare dauerhaft fehlerhaft -> Exit 1, 3 Versuche, kein aktuell= in GITHUB_OUTPUT"
zuruecksetzen
STUB_COMPARE_FEHLER=99
ausfuehren
pruefe "exit"             "1" "$rc"
pruefe "GITHUB_OUTPUT leer" "" "$out"
pruefe "compare-Aufrufe"  "3" "$compare_aufrufe"
pruefe "kein aktuell in Ausgabe" "0" "$(echo "$ausgabe" | grep -c 'aktuell=' || true)"
pruefe "kein Fehlerbody in Ausgabe" "0" "$(echo "$ausgabe" | grep -c 'Server Error' || true)"
enthaelt "Fehlermeldung" "FEHLER" "$ausgabe"

echo "Fall 11: compare erst transient fehlerhaft, dann ok -> Retry greift"
zuruecksetzen
STUB_COMPARE_FEHLER=1
compare_setzen ahead 1 "$NEU1"
ausfuehren
pruefe "exit"             "0" "$rc"
pruefe "aktuell=true"     "1" "$(echo "$out" | grep -c '^aktuell=true$' || true)"
pruefe "compare-Aufrufe"  "2" "$compare_aufrufe"

echo "Fall 12: runs-Aufruf dauerhaft fehlerhaft -> Exit 1, kein aktuell= in GITHUB_OUTPUT"
zuruecksetzen
compare_setzen ahead 1 "$NEU1"
STUB_RUNS_FEHLER=99
ausfuehren
pruefe "exit"             "1" "$rc"
pruefe "GITHUB_OUTPUT leer" "" "$out"
pruefe "runs-Aufrufe"     "3" "$runs_aufrufe"
pruefe "Summary leer"     ""  "$summary"

echo "Fall 13: runs-Aufruf erst transient fehlerhaft -> Retry greift, Fehlerbody verfaelscht nichts"
zuruecksetzen
compare_setzen ahead 1 "$NEU1"
lauf_hinzu "$NEU1" in_progress
STUB_RUNS_FEHLER=2
ausfuehren
pruefe "exit"             "0" "$rc"
pruefe "aktuell=false"    "1" "$(echo "$out" | grep -c '^aktuell=false$' || true)"
pruefe "runs-Aufrufe"     "3" "$runs_aufrufe"

echo "Fall 14: GITHUB_REF kein Branch-Ref -> Exit 1, kein API-Aufruf"
for ref in "refs/tags/v1.0.0" "refs/pull/3/merge" "master" ""; do
  zuruecksetzen
  export GITHUB_REF="$ref"
  ausfuehren
  pruefe "exit fuer '$ref'"  "1" "$rc"
  pruefe "GITHUB_OUTPUT leer" "" "$out"
  pruefe "keine API-Aufrufe" "0" "$(zaehle 'CALL:' "$GH_LOG_FILE")"
done

echo "Fall 15: GITHUB_WORKFLOW_REF leer -> Exit 1, kein API-Aufruf"
zuruecksetzen
export GITHUB_WORKFLOW_REF=""
ausfuehren
pruefe "exit"              "1" "$rc"
pruefe "GITHUB_OUTPUT leer" "" "$out"
pruefe "keine API-Aufrufe" "0" "$(zaehle 'CALL:' "$GH_LOG_FILE")"

echo "Fall 16: TARGET_SHA bzw. GITHUB_REPOSITORY fehlt -> Exit 1, kein API-Aufruf"
zuruecksetzen
export TARGET_SHA=""
ausfuehren
pruefe "exit ohne TARGET_SHA"  "1" "$rc"
pruefe "keine API-Aufrufe"     "0" "$(zaehle 'CALL:' "$GH_LOG_FILE")"
zuruecksetzen
export GITHUB_REPOSITORY=""
ausfuehren
pruefe "exit ohne GITHUB_REPOSITORY" "1" "$rc"
pruefe "keine API-Aufrufe"           "0" "$(zaehle 'CALL:' "$GH_LOG_FILE")"

echo "Fall 17: Branch mit Schraegstrich und andere Workflow-Datei"
zuruecksetzen
export GITHUB_REF="refs/heads/release/2026"
export GITHUB_WORKFLOW_REF="ITMSL/test-repo/.github/workflows/build-and-release.yml@refs/heads/release/2026"
compare_setzen ahead 1 "$NEU1"
ausfuehren
pruefe "exit"          "0" "$rc"
enthaelt "compare mit Branch" "...release/2026?per_page=100" "$(cat "$GH_LOG_FILE")"
enthaelt "runs mit Workflow-Datei und Branch" "actions/workflows/build-and-release.yml/runs?branch=release/2026&event=push&per_page=100" "$(cat "$GH_LOG_FILE")"

echo "Fall 18: ohne GITHUB_OUTPUT/GITHUB_STEP_SUMMARY laeuft das Skript trotzdem"
zuruecksetzen
compare_setzen ahead 1 "$NEU1"
lauf_hinzu "$NEU1" in_progress
ausgabe="$(env -u GITHUB_OUTPUT -u GITHUB_STEP_SUMMARY bash "$SKRIPT" 2>&1)"; rc=$?
pruefe "exit" "0" "$rc"
enthaelt "Warnung" "::warning title=Überholter Lauf::" "$ausgabe"

unset -f gh
rm -f "$GH_LOG_FILE" "$OUT_DATEI" "$SUMMARY_DATEI"

echo
if [ "$FEHLER" -eq 0 ]; then echo "Alle Faelle bestanden."; else echo "$FEHLER Fehlschlag/Fehlschlaege."; fi
exit "$FEHLER"
