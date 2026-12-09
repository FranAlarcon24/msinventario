<!-- Título del PR con formato Conventional Commits: tipo(alcance): resumen
     Ver CONTRIBUTING.md -->

## Descripción del cambio

<!-- Qué cambia y POR QUÉ. Decisiones tomadas y alternativas descartadas. -->

Closes #

## Tipo de cambio

- [ ] `feature/*` → `develop` (funcionalidad nueva)
- [ ] `develop` → `main` (release, crear tag `vX.Y.0` al fusionar)
- [ ] `hotfix/*` → `main` (corrección urgente; crear tag `vX.Y.Z` y sincronizar `develop`)
- [ ] Otro: docs / ci / deps

## Cómo se probó

<!-- Pruebas agregadas, comandos ejecutados, evidencia -->

## Checklist de cumplimiento

- [ ] Los commits siguen Conventional Commits y explican el porqué
- [ ] El pipeline está en verde (pruebas, Snyk, SonarCloud, Auditoría de Cumplimiento, Build, Docker)
- [ ] La cobertura de pruebas se mantiene ≥ 70 %
- [ ] No se agregan secretos, contraseñas ni tokens al código (Gitleaks)
- [ ] Los cambios en `k8s/` mantienen límites de recursos, usuario no root y probes
- [ ] Se actualizó la documentación si cambia el comportamiento
- [ ] Revisado por la otra persona del equipo
