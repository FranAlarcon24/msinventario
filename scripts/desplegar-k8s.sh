#!/usr/bin/env bash
# =============================================================================
# Despliega el stack de monitoreo y el microservicio en el clúster de kubectl
# actual (kind en el pipeline o un clúster en la nube) y mide cuánto tarda.
#
# Variables de entrada:
#   IMAGE, TAG              imagen exacta construida por el pipeline (obligatorias)
#   GIT_SHA, RUN_ID         trazabilidad: se anotan en el Deployment
#   GRAFANA_ADMIN_PASSWORD  (opcional) contraseña de admin de Grafana
#
# Escribe en $GITHUB_OUTPUT (si existe): tiempo_despliegue=<segundos>
# =============================================================================
set -euo pipefail

: "${IMAGE:?Falta IMAGE}" "${TAG:?Falta TAG}"
GIT_SHA="${GIT_SHA:-local}"
RUN_ID="${RUN_ID:-local}"
SALIDA="${GITHUB_OUTPUT:-/dev/null}"
TRABAJO="$(mktemp -d)"
trap 'rm -rf "$TRABAJO"' EXIT

echo "==> 1/4 Stack de observabilidad (Prometheus, Grafana, Loki, Alloy, Pushgateway)"
kubectl apply -k k8s/monitoreo
if [ -n "${GRAFANA_ADMIN_PASSWORD:-}" ]; then
  kubectl -n monitoreo create secret generic grafana-admin \
    --from-literal=password="$GRAFANA_ADMIN_PASSWORD" --dry-run=client -o yaml | kubectl apply -f -
fi
for d in prometheus pushgateway loki alloy grafana; do
  kubectl -n monitoreo rollout status "deployment/$d" --timeout=300s
done

echo "==> 2/4 Renderizar manifiestos con la imagen exacta ${IMAGE}:${TAG}"
cp -r k8s "$TRABAJO/k8s"
sed -i.bak "s|newName: .*|newName: ${IMAGE}|; s|newTag: .*|newTag: ${TAG}|" "$TRABAJO/k8s/kustomization.yaml"
kubectl kustomize "$TRABAJO/k8s" > manifiesto-renderizado.yaml
export CAUSA="commit ${GIT_SHA} | run ${RUN_ID} | ${IMAGE}:${TAG}"
export GIT_SHA
yq -i '(select(.kind == "Deployment") | .metadata.annotations."kubernetes.io/change-cause") = strenv(CAUSA)' manifiesto-renderizado.yaml
yq -i '(select(.kind == "Deployment") | .spec.template.metadata.annotations."inventario/commit") = strenv(GIT_SHA)' manifiesto-renderizado.yaml
yq -i '(select(.kind == "Deployment") | .metadata.labels."app.kubernetes.io/version") = env(TAG)' manifiesto-renderizado.yaml
grep -n "image:" manifiesto-renderizado.yaml

echo "==> 3/4 Desplegar y esperar el rollout (se mide el tiempo de despliegue)"
INICIO=$(date +%s)
kubectl apply -f manifiesto-renderizado.yaml
kubectl -n inventario rollout status deployment/msinventario --timeout=300s
FIN=$(date +%s)
TIEMPO=$((FIN - INICIO))
echo "Tiempo de despliegue: ${TIEMPO} s"
echo "tiempo_despliegue=${TIEMPO}" >> "$SALIDA"

echo "==> 4/4 Estado"
kubectl -n inventario get deploy,pods,svc,hpa -o wide
kubectl -n monitoreo get deploy,pods,svc
