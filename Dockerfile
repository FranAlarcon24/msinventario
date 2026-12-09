# -----------------------------------------------------------------------------
# Etapa 1 "dependencias": descarga las librerías una sola vez (queda en caché)
# -----------------------------------------------------------------------------
FROM maven:3.10.0-eclipse-temurin-27 AS dependencias
WORKDIR /app
COPY pom.xml .
RUN mvn dependency:go-offline -B
COPY src ./src

# -----------------------------------------------------------------------------
# Etapa 2 "test": ejecuta las pruebas unitarias y de integración DENTRO del
# contenedor (mvn verify = mvn test + cobertura JaCoCo >= 70 % + empaquetado).
# Si una prueba falla o baja la cobertura, esta etapa falla y la imagen final
# NO se construye, porque el .jar solo existe si las pruebas pasaron.
#   Solo pruebas:  docker build --target test .
# -----------------------------------------------------------------------------
FROM dependencias AS test
RUN mvn verify -B

# -----------------------------------------------------------------------------
# Etapa 3: imagen final mínima (solo JRE + el .jar probado)
# -----------------------------------------------------------------------------
FROM eclipse-temurin:17-jre-alpine
WORKDIR /app
# Trazabilidad: el pipeline inyecta el commit y la versión; la app los expone en
# /actuator/info y en la métrica inventario_build_info
ARG GIT_COMMIT=local
ARG APP_VERSION=local
ENV GIT_COMMIT=${GIT_COMMIT} \
    APP_VERSION=${APP_VERSION} \
    LOGGING_STRUCTURED_FORMAT_CONSOLE=ecs
LABEL org.opencontainers.image.revision=${GIT_COMMIT} \
      org.opencontainers.image.version=${APP_VERSION}
# Aplica parches de seguridad de Alpine sobre la imagen base (ej. brotli CVE-2026-111497)
RUN apk upgrade --no-cache && addgroup -S app && adduser -S app -G app
COPY --from=test /app/target/*.jar app.jar
USER app
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]