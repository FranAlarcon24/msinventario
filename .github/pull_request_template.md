## Descripción del cambio

<!-- Qué cambia y por qué -->

## Checklist de cumplimiento

- [ ] El pipeline está en verde (pruebas, Snyk, SonarCloud, Auditoría de Cumplimiento, Build, Docker)
- [ ] La cobertura de pruebas se mantiene ≥ 70 %
- [ ] No se agregan secretos, contraseñas ni tokens al código (Gitleaks)
- [ ] Los cambios en `k8s/` mantienen límites de recursos, usuario no root y probes
- [ ] Se actualizó la documentación si cambia el comportamiento
- [ ] Revisado por la otra persona del equipo
