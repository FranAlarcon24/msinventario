# Guía de contribución

Convenciones y buenas prácticas del repositorio **msinventario**. La estrategia de ramas completa (modelos comparados, propósito de cada rama y comandos) está en [docs/ESTRATEGIA-RAMAS.md](docs/ESTRATEGIA-RAMAS.md).

## Resumen

1. Toma (o crea) un *issue* en GitHub y asígnatelo.
2. Crea una rama `feature/<descripcion>` desde `develop` (o `hotfix/<descripcion>` desde `main` si es urgente).
3. Haz commits pequeños con **Conventional Commits** y un cuerpo que explique el porqué.
4. Abre un Pull Request, completa la plantilla y enlaza el issue (`Closes #n`).
5. Espera el pipeline en verde y la revisión de la otra persona del equipo.
6. Fusiona con *merge commit* y borra la rama.

---

## 1. Ramas

| Prefijo | Desde | Hacia | Ejemplo |
|---|---|---|---|
| `feature/` | `develop` | `develop` | `feature/gobernanza-git` |
| `hotfix/` | `main` | `main` y luego `develop` | `hotfix/stock-obligatorio` |
| `docs/`, `fix/`, `ci/` | `develop` | `develop` | `docs/evidencias` |

Reglas del nombre:

- Minúsculas, en español, palabras separadas por guiones: `feature/alertas-cloudwatch`, no `Feature/AlertasCloudwatch`.
- Describe **el cambio**, no a la persona: `feature/pruebas-aceptacion`, no `feature/rama-jaime`.
- Una rama = un objetivo. Si el trabajo crece, se divide en varias ramas y PRs.
- Ramas cortas: se fusionan en días, no en semanas, para evitar conflictos grandes.
- Nunca se trabaja directamente sobre `main` ni `develop` (los *rulesets* lo bloquean).

---

## 2. Commits: Conventional Commits

Formato:

```
<tipo>(<alcance opcional>): <resumen en imperativo, minúsculas, sin punto final>

<cuerpo: qué cambia y POR QUÉ; decisiones y configuración relevante>

<pie opcional: Closes #12, BREAKING CHANGE: ...>
```

| Tipo | Cuándo se usa | Efecto en la versión |
|---|---|---|
| `feat` | Funcionalidad nueva | MENOR |
| `fix` | Corrección de un error | PARCHE |
| `docs` | Solo documentación | — |
| `test` | Agregar o corregir pruebas | — |
| `ci` | Pipeline de GitHub Actions | — |
| `build` | Dockerfile, Maven, dependencias de compilación | — |
| `deps` | Actualización de dependencias (Dependabot) | PARCHE |
| `refactor` | Cambio de código sin cambiar comportamiento | — |
| `perf` | Mejora de rendimiento | PARCHE |
| `chore` | Mantenimiento (sincronizar ramas, limpieza) | — |

Alcances usados en el proyecto: `api`, `k8s`, `aws`, `docker`, `ci`, `seguridad`, `observabilidad`, `cumplimiento`, `git`, `readme`.

**El cuerpo es obligatorio en cambios no triviales.** La pauta exige que cada paso, decisión y configuración quede documentado en los commits. Un buen cuerpo responde: ¿qué problema había?, ¿qué se cambió?, ¿qué alternativa se descartó?

Ejemplo:

```
fix(api): stock obligatorio al crear un producto

Un POST /api/productos sin el campo "stock" se aceptaba con 201 y el
producto quedaba con stock 0, porque el campo era un int primitivo y
Jackson deja el valor por defecto. Se cambia a Integer con @NotNull:
ahora responde 400 y el inventario no registra un stock que nadie informó.

Se agrega una prueba de contrato que reproduce el error.
```

Otras reglas:

- Un commit = un cambio lógico. No mezclar, por ejemplo, un cambio del pipeline con uno de la API.
- No subir secretos, tokens, `.env` ni kubeconfigs. **Gitleaks** los detecta en el pipeline y bloquea el PR; los secretos van en *Settings → Secrets and variables → Actions*.
- No subir artefactos generados (`target/`, reportes); están en `.gitignore`.

---

## 3. Pull Requests

**Plantilla:** al abrir un PR se carga [`.github/pull_request_template.md`](.github/pull_request_template.md). Hay que completar la descripción y el checklist.

| Regla | PR a `develop` | PR a `main` |
|---|---|---|
| Título con formato Conventional Commits | ✔ | ✔ |
| Enlazar el issue (`Closes #n`) | ✔ | ✔ |
| Aprobaciones requeridas | 0 (se recomienda 1) | **1, de la otra persona** (no se puede autoaprobar) |
| Aprobación se descarta si llegan commits nuevos | ✔ | ✔ |
| Conversaciones resueltas antes de fusionar | ✔ | ✔ |
| Checks obligatorios en verde y rama al día | Se validan en el push a `develop` | **7 checks**: Run Tests, Snyk, SonarCloud, Auditoría de Cumplimiento, Validar Monitoreo, Build Jar y Docker Image |
| Revisores sugeridos automáticamente | `CODEOWNERS` | `CODEOWNERS` |

**Tamaño:** se prefieren PRs pequeños (idealmente menos de 400 líneas cambiadas), que se revisan mejor y antes.

**Método de fusión:** *merge commit*. Conserva cada commit con su explicación y deja un commit de merge `Merge pull request #n` que identifica el PR en el historial.

### Qué revisa quien aprueba

- [ ] El cambio hace lo que dice el PR y nada más.
- [ ] Hay pruebas para el comportamiento nuevo o el error corregido, y la cobertura sigue ≥ 70 %.
- [ ] SonarCloud y Snyk no reportan problemas nuevos.
- [ ] Los manifiestos de `k8s/` mantienen límites de recursos, usuario no root y *probes*.
- [ ] La documentación se actualizó si cambia el comportamiento.
- [ ] Los commits siguen la convención y explican el porqué.

---

## 4. Flujo ágil del equipo

Trabajamos con iteraciones cortas (una por evaluación) y un tablero simple:

| Columna | Qué significa |
|---|---|
| *Por hacer* | Issue creado, con criterio de aceptación |
| *En curso* | Tiene responsable y rama `feature/*` |
| *En revisión* | PR abierto, pipeline corriendo |
| *Listo* | PR fusionado y desplegado en staging |

**Historias como issues:** cada issue describe el objetivo y su criterio de aceptación (por ejemplo: "un producto sin stock debe rechazarse con 400").

**Definición de terminado (DoD):** un cambio está terminado cuando:

1. Está fusionado en `develop` mediante PR.
2. El pipeline está en verde: pruebas, cobertura ≥ 70 %, Snyk, SonarCloud y auditoría de cumplimiento.
3. Está desplegado en staging y pasa las pruebas de aceptación (`scripts/smoke-test.sh`).
4. La documentación está actualizada.

**Liberación:** al cerrar la iteración se abre el PR `develop` → `main`. Al fusionarlo, el pipeline despliega en producción (con aprobación manual en los environments `production` y `nube`) y se crea el *tag* `vX.Y.Z`.

---

## 5. Gobernanza automatizada

| Control | Dónde | Qué impide |
|---|---|---|
| Ruleset `proteger-main` | GitHub → *Settings → Rules* | Push directo, force push, borrar `main`, fusionar sin aprobación o con checks en rojo |
| Ruleset `proteger-develop` | GitHub → *Settings → Rules* | Push directo, force push y borrar `develop` |
| Environments `production` y `nube` | GitHub → *Settings → Environments* | Desplegar a producción sin aprobación de un revisor, o desde una rama distinta de `main` |
| `CODEOWNERS` | `.github/CODEOWNERS` | Que un cambio no tenga revisor asignado |
| Dependabot | `.github/dependabot.yml` | Dependencias desactualizadas (abre PRs semanales) |
| Gitleaks, Snyk, SonarCloud, Hadolint, auditoría propia | `.github/workflows/ci-cd.yml` | Secretos, vulnerabilidades, código de baja calidad y configuración insegura |

La configuración de rulesets y environments está versionada en [`scripts/configurar-proteccion-main.sh`](scripts/configurar-proteccion-main.sh).
