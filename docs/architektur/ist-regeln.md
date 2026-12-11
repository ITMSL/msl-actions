# Regeln fuer den Ist-Extraktor (Syntax: README der Action)
# ignorieren: <Datei> <Zielknoten> — <Grund>
# deklariert: <art> <Zielknoten> <Datei> — <Grund>
# erwartet: <art> <Zielknoten>   |   erwartet: keine — <Grund>
# Reparatur bei rotem Waechter (im Repo-Root, ohne Build, ohne Stack, ohne Netz; <PIN> = SHA der ist-extraktor-Zeile im Workflow):
#   git -C <msl-actions-klon> archive <PIN> .github/actions/ist-extraktor | tar -x -C <tmp>
#   node <tmp>/.github/actions/ist-extraktor/bin/archify-ist.mjs update . --repo ITMSL/msl-actions --oeffentlich   (danach check, Exit 0)
erwartet: keine — Composite-Actions und Workflows erhalten ihre Ziele als Eingaben; uses:-Kanten folgen mit dem Actions-Erkenner (Spec 16.3)

# Rauschen, je Datei und Zielknoten
ignorieren: .github/workflows/deploy-stack.yml var:PUBLIC_HEALTHZ_URL — Workflow-Eingabe (inputs.public_healthz_url), keine Verbindung
ignorieren: .github/workflows/deploy-stack.yml var:SSH_HOST — Workflow-Eingabe (inputs.ssh_host), keine Verbindung
