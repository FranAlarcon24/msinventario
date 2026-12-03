#!/usr/bin/env bash
# =============================================================================
# Instala Istio (modo ambient) y Kiali, incorpora los namespaces a la malla y
# aplica las políticas de cumplimiento (mTLS STRICT + AuthorizationPolicy).
# Basado en la clase 3.2.2 (istioctl + Kiali), adaptado a modo ambient.
#
# Variables: ISTIO_VERSION (1.32.1), KIALI_VERSION (2.35.0),
#            ISTIO_PLATFORM (vacío en kind; "k3s" en el clúster de AWS)
# =============================================================================
set -euo pipefail

ISTIO_VERSION="${ISTIO_VERSION:-1.32.1}"
KIALI_VERSION="${KIALI_VERSION:-2.35.0}"

if ! command -v istioctl > /dev/null || ! istioctl version --remote=false 2>/dev/null | grep -q "$ISTIO_VERSION"; then
  echo "==> Descargando istioctl ${ISTIO_VERSION}"
  curl --proto "=https" -fsSL https://istio.io/downloadIstio | ISTIO_VERSION="$ISTIO_VERSION" sh - > /dev/null
  export PATH="$PWD/istio-${ISTIO_VERSION}/bin:$PATH"
fi

echo "==> Instalando Istio ${ISTIO_VERSION} (perfil ambient, recursos mínimos)"
PLATAFORMA=()
[ -n "${ISTIO_PLATFORM:-}" ] && PLATAFORMA=(--set "values.global.platform=${ISTIO_PLATFORM}")
istioctl install -y --set profile=ambient "${PLATAFORMA[@]}" \
  --set values.pilot.resources.requests.cpu=100m \
  --set values.pilot.resources.requests.memory=256Mi
kubectl -n istio-system rollout status deployment/istiod --timeout=300s
kubectl -n istio-system rollout status daemonset/ztunnel --timeout=300s
kubectl -n istio-system rollout status daemonset/istio-cni-node --timeout=300s

echo "==> Incorporando los namespaces a la malla (ambient)"
kubectl label namespace inventario istio.io/dataplane-mode=ambient --overwrite
kubectl label namespace monitoreo istio.io/dataplane-mode=ambient --overwrite

echo "==> Aplicando políticas de cumplimiento de la malla"
kubectl apply -k k8s/istio
kubectl -n inventario get peerauthentication,authorizationpolicy

echo "==> Instalando Kiali ${KIALI_VERSION} (solo lectura, usa el Prometheus del namespace monitoreo)"
helm upgrade --install kiali-server kiali-server \
  --repo https://kiali.org/helm-charts --version "$KIALI_VERSION" \
  --namespace istio-system \
  --set auth.strategy=anonymous \
  --set deployment.view_only_mode=true \
  --set external_services.prometheus.url=http://prometheus.monitoreo.svc:9090 \
  --set external_services.grafana.enabled=false \
  --set external_services.tracing.enabled=false \
  --wait --timeout 5m
kubectl -n istio-system get pods

echo "==> Validación de la configuración de Istio (istioctl analyze)"
istioctl analyze -n inventario
