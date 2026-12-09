#!/usr/bin/env bash
# Descarga Maven a través del wrapper (./mvnw) con reintentos.
# Maven Central a veces corta una descarga ("wget: Failed to fetch"); sin
# reintentos eso botaba el pipeline aunque el código estuviera bien.
set -uo pipefail
chmod +x mvnw
for i in 1 2 3 4 5; do
  if ./mvnw -v -B -ntp > /dev/null; then
    ./mvnw -v -B -ntp | head -1
    exit 0
  fi
  echo "::warning title=Maven::Falló la descarga de Maven (intento $i de 5), reintentando en $((i * 10)) s"
  rm -rf ~/.m2/wrapper/dists   # descarta una descarga a medias
  sleep $((i * 10))
done
echo "::error title=Maven::No se pudo descargar Maven después de 5 intentos"
exit 1
