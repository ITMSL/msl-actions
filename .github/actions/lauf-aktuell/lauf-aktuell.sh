#!/usr/bin/env bash
# Entscheidet, ob ein master-Lauf ueberholt ist. Erwartet in der Umgebung:
# GH_TOKEN, GITHUB_REPOSITORY, GITHUB_REF, GITHUB_WORKFLOW_REF (von Actions
# gesetzt), TARGET_SHA. Schreibt aktuell=true|false und grund=<Text> nach
# GITHUB_OUTPUT; Exit 0 in beiden Entscheidungsfaellen, Exit 1 bei Fehlern
# (nie still "aktuell" oder "ueberholt" bei einem API-Fehler).
#
# Ein Lauf ist ueberholt, wenn sein Commit nicht mehr Vorfahre des Branches
# ist oder wenn ein neuerer Commit des Branches einen eigenen Push-Lauf
# desselben Workflows hat -- gleich in welchem Zustand: Ein neuerer Lauf kann
# sein Image schon gepusht haben und erst danach rot werden; ein Rerun des
# aelteren Laufs wuerde sonst :latest zurueckdrehen. Nur neuere Commits ohne
# eigenen Lauf (paths-ignore, [skip ci], Zwischencommits eines Mehrfach-Pushes)
# ueberholen nicht. Ausnahme, bewusst konservativ: Liegen mehr als 100 neuere
# Commits auf dem Branch (mehr, als eine Vergleichsseite liefert), gilt der
# Lauf ohne Blick auf die Laeufe als ueberholt -- er veroeffentlicht dann
# nichts, und der naechste Lauf eines neueren Commits holt das nach.
#
# In Funktionen gefasst und ueber BASH_SOURCE/$0 gegen direktes Ausfuehren
# abgesichert, damit lauf-aktuell.test.sh sie mit einem gh-Stub aufrufen kann.

# Wiederholt API-Aufrufe bis zu 3-mal bei transienten Netzfehlern / 5xx-
# Antworten (Backoff ueber GH_RETRY_SLEEP steuerbar).
mit_retry() {
  local versuch=1 max_versuche=3 Pause="${GH_RETRY_SLEEP:-1}"
  while true; do
    if "$@"; then
      return 0
    fi
    if [ "$versuch" -ge "$max_versuche" ]; then
      return 1
    fi
    sleep "$Pause"
    versuch=$((versuch + 1))
  done
}

# Gibt die Antwort nur bei Erfolg aus. Bei HTTP-Fehlern schreibt `gh api` den
# JSON-Fehlerbody auf stdout (siehe release-tags.sh); ein gescheiterter
# Versuch darf dem Ergebnis eines spaeteren Versuchs nicht anhaengen.
gh_lesen() {
  local antwort
  antwort="$(gh api "$@")" || return 1
  printf '%s\n' "$antwort"
}

branch_ermitteln() {
  case "${GITHUB_REF:-}" in
    refs/heads/?*)
      printf '%s\n' "${GITHUB_REF#refs/heads/}"
      ;;
    *)
      echo "FEHLER: GITHUB_REF '${GITHUB_REF:-}' ist kein Branch (erwartet refs/heads/<branch>)." >&2
      return 1
      ;;
  esac
}

workflow_datei_ermitteln() {
  local pfad="${GITHUB_WORKFLOW_REF:-}" datei=""
  pfad="${pfad%@*}"
  if [ -n "$pfad" ]; then
    datei="$(basename "$pfad")"
  fi
  if [ -z "$datei" ]; then
    echo "FEHLER: Workflow-Datei nicht aus GITHUB_WORKFLOW_REF '${GITHUB_WORKFLOW_REF:-}' ableitbar." >&2
    return 1
  fi
  printf '%s\n' "$datei"
}

ausgeben() { # ausgeben <aktuell> <grund> <branch> <sha> [lauf_url]
  local aktuell="$1" grund="$2" branch="$3" sha="$4" lauf_url="${5:-}"
  local sha7="${sha:0:7}"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      echo "aktuell=${aktuell}"
      echo "grund=${grund}"
    } >> "$GITHUB_OUTPUT"
  fi
  if [ "$aktuell" = "true" ]; then
    echo "Lauf aktuell: Commit ${sha7} auf ${branch} (${grund})."
    return 0
  fi
  echo "::warning title=Überholter Lauf::Commit ${sha7} ist nicht mehr der neueste Stand von ${branch} (${grund}). Image-Push, Tag und Release entfallen; der Lauf endet grün."
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### Überholter Lauf"
      echo
      echo "- Lauf-Commit: \`${sha7}\` auf \`${branch}\`"
      echo "- Grund: ${grund}"
      if [ -n "$lauf_url" ]; then
        echo "- Neuerer Lauf: ${lauf_url}"
      fi
      echo "- Image-Push, Tag und Release entfallen; der Lauf endet grün."
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

lauf_pruefen() {
  local repo="${GITHUB_REPOSITORY:-}" sha="${TARGET_SHA:-}"
  if [ -z "$repo" ] || [ -z "$sha" ]; then
    echo "FEHLER: GITHUB_REPOSITORY und TARGET_SHA muessen gesetzt sein." >&2
    return 1
  fi
  local branch datei
  branch="$(branch_ermitteln)" || return 1
  datei="$(workflow_datei_ermitteln)" || return 1

  local vergleich
  vergleich="$(mit_retry gh_lesen "repos/${repo}/compare/${sha}...${branch}?per_page=100" \
    --jq '.status, .total_commits, (.commits[]?.sha)')" || {
    echo "FEHLER: Vergleich ${sha}...${branch} nicht lesbar." >&2
    return 1
  }
  local status total neuere geliefert
  status="$(printf '%s\n' "$vergleich" | sed -n 1p)"
  total="$(printf '%s\n' "$vergleich" | sed -n 2p)"
  neuere="$(printf '%s\n' "$vergleich" | sed -n '3,$p')"

  case "$status" in
    identical)
      ausgeben true "Commit ist der neueste Stand von ${branch}" "$branch" "$sha"
      return 0
      ;;
    behind | diverged)
      ausgeben false "Commit ist nicht mehr Vorfahre von ${branch}" "$branch" "$sha"
      return 0
      ;;
    ahead) ;;
    *)
      echo "FEHLER: unbekannter Vergleichsstatus '${status}' fuer ${sha}...${branch}." >&2
      return 1
      ;;
  esac

  case "$total" in
    '' | *[!0-9]*)
      echo "FEHLER: total_commits '${total}' ist keine Zahl." >&2
      return 1
      ;;
  esac
  geliefert="$(printf '%s\n' "$neuere" | grep -c . || true)"
  if [ "$total" -gt "$geliefert" ]; then
    ausgeben false "mehr als ${geliefert} neuere Commits auf ${branch}" "$branch" "$sha"
    return 0
  fi

  local laeufe
  laeufe="$(mit_retry gh_lesen \
    "repos/${repo}/actions/workflows/${datei}/runs?branch=${branch}&event=push&per_page=100" \
    --jq '.workflow_runs[]? | [.head_sha, .status, (.conclusion // "-"), .html_url] | join(" ")')" || {
    echo "FEHLER: Workflow-Laeufe von ${datei} auf ${branch} nicht lesbar." >&2
    return 1
  }

  # Eine Seite (100) reicht: Reruns sind derselbe Eintrag mit hoeherem
  # run_attempt, und mehr als 100 spaetere Push-Laeufe setzen mehr als 100
  # neuere Commits voraus, die schon die total_commits-Kappe abfaengt.
  local l_sha l_status l_ergebnis l_url
  while read -r l_sha l_status l_ergebnis l_url; do
    [ -n "$l_sha" ] || continue
    if printf '%s\n' "$neuere" | grep -qxF "$l_sha"; then
      local zustand="$l_status"
      [ "$l_status" = "completed" ] && zustand="$l_ergebnis"
      ausgeben false "neuerer Commit ${l_sha:0:7} hat einen eigenen Lauf (${zustand}): ${l_url}" \
        "$branch" "$sha" "$l_url"
      return 0
    fi
  done <<< "$laeufe"

  echo "::notice::Neuere Commits auf ${branch} haben keinen eigenen Lauf von ${datei}; dieser Lauf gilt als aktuell."
  ausgeben true "neuere Commits ohne eigenen Lauf" "$branch" "$sha"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  lauf_pruefen
fi
