#!/usr/bin/env bash
# Descarga Maven a través del wrapper (./mvnw) con reintentos y espejo.
# Maven Central a veces corta una descarga ("wget: Failed to fetch"); sin
# reintentos eso botaba el pipeline aunque el código estuviera bien.
# Los intentos alternan entre Maven Central y el espejo de Google, así un
# corte de Central no detiene el pipeline.
set -uo pipefail
chmod +x mvnw

REPOS=(
  "https://repo.maven.apache.org/maven2"
  "https://maven-central.storage-download.googleapis.com/maven2"
)

for i in 1 2 3 4 5 6; do
  REPO="${REPOS[$(( (i - 1) % ${#REPOS[@]} ))]}"
  if MVNW_REPOURL="$REPO" ./mvnw -v -B -ntp > /dev/null; then
    MVNW_REPOURL="$REPO" ./mvnw -v -B -ntp | head -1
    echo "Maven descargado desde ${REPO}"
    # Los pasos siguientes del job deben usar el mismo origen: el wrapper
    # ubica la instalación según la URL de descarga.
    if [ -n "${GITHUB_ENV:-}" ]; then
      echo "MVNW_REPOURL=${REPO}" >> "$GITHUB_ENV"
    fi
    exit 0
  fi
  echo "::warning title=Maven::Falló la descarga desde ${REPO} (intento $i de 6), reintentando en $((i * 5)) s"
  rm -rf ~/.m2/wrapper/dists   # descarta una descarga a medias
  sleep $((i * 5))
done
echo "::error title=Maven::No se pudo descargar Maven después de 6 intentos (Central y espejo)"
exit 1
