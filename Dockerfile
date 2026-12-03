FROM maven:3.10.0-eclipse-temurin-27 AS build
WORKDIR /app
COPY pom.xml .
RUN mvn dependency:go-offline -B
COPY src ./src
RUN mvn package -DskipTests -B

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
COPY --from=build /app/target/*.jar app.jar
USER app
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]