#!/usr/bin/env bash
# =============================================================================
# Configura la protección de la rama main (ruleset de GitHub) y los
# environments. Debe ejecutarlo la DUEÑA del repositorio (permiso admin):
#
#   gh auth login            # una vez
#   bash scripts/configurar-proteccion-main.sh
#
# Reglas que aplica a main (política REPO-03 de la auditoría):
#   - Todo cambio entra por Pull Request con 1 aprobación (segregación de funciones)
#   - Se descartan aprobaciones si llegan commits nuevos
#   - Conversaciones resueltas antes de fusionar
#   - Checks obligatorios en verde: pruebas, seguridad, calidad, cumplimiento, build e imagen
#   - Sin force push y sin borrar la rama
#   - Nadie puede saltarse las reglas (sin bypass)
#
# Rama develop (ruleset proteger-develop): solo por Pull Request, conversaciones
# resueltas, sin force push y sin borrarla.
#
# Environments production y nube: solo despliegues desde main y con APROBACIÓN
# MANUAL de un revisor (FranAlarcon24 o JaimeBarrales) antes de desplegar.
# =============================================================================
set -euo pipefail

REPO="${REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
NOMBRE="proteger-main"
GHA=15368   # id de la app "GitHub Actions" (los checks deben venir del pipeline)

CUERPO=$(cat <<JSON
{
  "name": "${NOMBRE}",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 1,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [
          { "context": "Run Tests", "integration_id": ${GHA} },
          { "context": "Snyk Security Scan", "integration_id": ${GHA} },
          { "context": "SonarCloud Analysis", "integration_id": ${GHA} },
          { "context": "Auditoría de Cumplimiento", "integration_id": ${GHA} },
          { "context": "Validar Monitoreo (Prometheus, K8s, Grafana)", "integration_id": ${GHA} },
          { "context": "Build Jar", "integration_id": ${GHA} },
          { "context": "Docker Image (build, test, push)", "integration_id": ${GHA} }
        ] } }
  ]
}
JSON
)

ID=$(gh api "repos/${REPO}/rulesets" --jq ".[] | select(.name == \"${NOMBRE}\") | .id")
if [ -n "$ID" ]; then
  echo "Actualizando ruleset ${NOMBRE} (${ID}) en ${REPO}"
  echo "$CUERPO" | gh api -X PUT "repos/${REPO}/rulesets/${ID}" --input - > /dev/null
else
  echo "Creando ruleset ${NOMBRE} en ${REPO}"
  echo "$CUERPO" | gh api -X POST "repos/${REPO}/rulesets" --input - > /dev/null
fi

# Ruleset de develop: integración solo por Pull Request
DEV_NOMBRE="proteger-develop"
DEV_CUERPO=$(cat <<JSON
{
  "name": "${DEV_NOMBRE}",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["refs/heads/develop"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true } }
  ]
}
JSON
)
DEV_ID=$(gh api "repos/${REPO}/rulesets" --jq ".[] | select(.name == \"${DEV_NOMBRE}\") | .id")
if [ -n "$DEV_ID" ]; then
  echo "Actualizando ruleset ${DEV_NOMBRE} (${DEV_ID})"
  echo "$DEV_CUERPO" | gh api -X PUT "repos/${REPO}/rulesets/${DEV_ID}" --input - > /dev/null
else
  echo "Creando ruleset ${DEV_NOMBRE}"
  echo "$DEV_CUERPO" | gh api -X POST "repos/${REPO}/rulesets" --input - > /dev/null
fi

# Environments: producción y nube solo aceptan despliegues desde main y
# requieren la aprobación de un revisor antes de ejecutar el job de despliegue
REVISORES="${REVISORES:-FranAlarcon24 JaimeBarrales}"
LISTA=""
for U in $REVISORES; do
  ID_U=$(gh api "users/${U}" --jq .id)
  LISTA="${LISTA:+${LISTA},}{\"type\":\"User\",\"id\":${ID_U}}"
done
for ENV in production nube; do
  echo "Environment ${ENV}: solo desde main, aprobación de: ${REVISORES}"
  gh api -X PUT "repos/${REPO}/environments/${ENV}" --input - > /dev/null <<JSON
{ "reviewers": [${LISTA}],
  "prevent_self_review": false,
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true } }
JSON
  gh api -X POST "repos/${REPO}/environments/${ENV}/deployment-branch-policies"     -f name=main -f type=branch > /dev/null 2>&1 || true
done

echo "Listo. Reglas activas en main:"
gh api "repos/${REPO}/rules/branches/main" --jq '.[].type'
