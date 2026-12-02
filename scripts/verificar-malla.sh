#!/usr/bin/env bash
# =============================================================================
# Verifica AUTOMÁTICAMENTE que las políticas de la malla se cumplen de verdad
# (no solo que existen). Si alguna falla, el pipeline se detiene.
#
#   1. mTLS STRICT: un pod FUERA de la malla no puede conectarse (texto plano)
#   2. AuthorizationPolicy: un pod DENTRO de la malla pero de un namespace no
#      autorizado es rechazado
#   3. Un pod autorizado (namespace inventario) sí puede conectarse
#   4. Kiali ve el tráfico del microservicio
# =============================================================================
set -euo pipefail

RESUMEN="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
URL=http://msinventario.inventario.svc/actuator/health
FALLAS=0
FILAS=()
fila() { FILAS+=("| $1 | $2 | $3 |"); }

# Pod temporal con curl que cumple el perfil restricted
probar() {  # probar <namespace> <nombre> -> imprime el código HTTP (000 = conexión rechazada)
  kubectl -n "$1" run "$2" --rm -i --restart=Never --quiet --image=curlimages/curl:8.16.0 \
    --overrides='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":100,"seccompProfile":{"type":"RuntimeDefault"}},
      "containers":[{"name":"'"$2"'","image":"curlimages/curl:8.16.0","command":["curl","-s","-o","/dev/null","-w","%{http_code}","--max-time","5","'"$URL"'"],
      "securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}' 2>/dev/null || true
}

kubectl create namespace auditoria-fuera-malla --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace auditoria-no-autorizado --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace auditoria-no-autorizado istio.io/dataplane-mode=ambient --overwrite
trap 'kubectl delete namespace auditoria-fuera-malla auditoria-no-autorizado --wait=false > /dev/null 2>&1 || true' EXIT

echo "==> 1. Origen fuera de la malla (texto plano) -> debe ser rechazado por mTLS STRICT"
C=$(probar auditoria-fuera-malla prueba-plano | tail -c 3)
if [ "$C" = "000" ]; then fila "Sin mTLS (fuera de la malla)" "rechazado ($C)" "✅"
else fila "Sin mTLS (fuera de la malla)" "respondió $C" "❌"; FALLAS=$((FALLAS + 1)); fi

echo "==> 2. Origen en la malla, namespace NO autorizado -> debe ser rechazado"
C=$(probar auditoria-no-autorizado prueba-no-autorizado | tail -c 3)
if [ "$C" = "000" ]; then fila "mTLS pero namespace no autorizado" "rechazado ($C)" "✅"
else fila "mTLS pero namespace no autorizado" "respondió $C" "❌"; FALLAS=$((FALLAS + 1)); fi

echo "==> 3. Origen autorizado (namespace inventario) -> debe responder 200"
C=$(probar inventario prueba-autorizado | tail -c 3)
if [ "$C" = "200" ]; then fila "Namespace autorizado (inventario)" "HTTP $C" "✅"
else fila "Namespace autorizado (inventario)" "respondió $C" "❌"; FALLAS=$((FALLAS + 1)); fi

echo "==> 4. Kiali: grafo de tráfico del namespace inventario"
kubectl -n istio-system port-forward svc/kiali 20001:20001 > /dev/null 2>&1 &
PF=$!
sleep 5
NODOS=0
for _ in $(seq 1 30); do
  NODOS=$(curl -fs "http://localhost:20001/kiali/api/namespaces/graph?namespaces=inventario&graphType=workload&duration=600s" \
    | jq '.elements.nodes | length' 2>/dev/null || echo 0)
  [ "${NODOS:-0}" -gt 0 ] && break
  sleep 5
done
mkdir -p evidencia-cumplimiento
curl -fs "http://localhost:20001/kiali/api/namespaces/graph?namespaces=inventario,monitoreo&graphType=workload&duration=600s" \
  > evidencia-cumplimiento/kiali-grafo.json || true
curl -fs "http://localhost:20001/kiali/api/istio/validations?namespaces=inventario" \
  > evidencia-cumplimiento/kiali-validaciones.json || true
kill $PF 2>/dev/null || true
if [ "${NODOS:-0}" -gt 0 ]; then fila "Kiali muestra el tráfico de la malla" "${NODOS} nodos en el grafo" "✅"
else fila "Kiali muestra el tráfico de la malla" "grafo vacío" "❌"; FALLAS=$((FALLAS + 1)); fi

{
  echo "### Verificación de políticas de la malla (Istio)"
  echo "| Prueba | Resultado | OK |"
  echo "|---|---|---|"
  printf '%s\n' "${FILAS[@]}"
} | tee -a "$RESUMEN"

if [ "$FALLAS" -gt 0 ]; then
  echo "::error title=Malla de servicios::${FALLAS} política(s) de Istio no se cumplen en el clúster"
  exit 1
fi
