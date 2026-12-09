# Estrategia de ramas y control de versiones

**Responsable:** Francisca Alarcón · **Indicadores:** IE1 (modelos de ramificación), IE2 (repositorio con ramas estructuradas), IE3 (flujo colaborativo y trazabilidad)

Convenciones de commits, nombres de ramas y Pull Requests: [CONTRIBUTING.md](../CONTRIBUTING.md).

---

## 1. Modelos de ramificación evaluados

| | **Git Flow** | **GitHub Flow** | **Trunk-based development** | **GitLab Flow** |
|---|---|---|---|---|
| Ramas permanentes | `main` y `develop` | Solo `main` | Solo `main` (el *trunk*) | `main` + ramas de entorno (`staging`, `production`) |
| Ramas temporales | `feature/*`, `release/*`, `hotfix/*` | Una rama corta por cambio | Ramas de horas (o commits directos) | `feature/*` hacia `main` |
| Cómo llega a producción | `release/*` o PR `develop` → `main`, con *tag* de versión | Cada PR fusionado a `main` se despliega | Cada commit a `main` se despliega; lo inacabado se oculta con *feature flags* | Se promueve `main` → `staging` → `production` con merges |
| Correcciones urgentes | `hotfix/*` desde `main`, vuelve a `main` y a `develop` | Un PR más a `main` | Un commit más a `main` | Se corrige en `main` y se hace *cherry-pick* a los entornos |
| Ventajas | Separa lo integrado (`develop`) de lo liberado (`main`); versiones claras; los hotfix no arrastran trabajo a medio terminar | Simple, poca burocracia, ideal para despliegue continuo | Integración constante: casi no hay conflictos ni ramas largas; máxima velocidad | Refleja los entornos en ramas; trazable qué versión está en cada entorno |
| Desventajas | Más ramas que mantener; hay que sincronizar `develop` tras cada hotfix | No hay un lugar para integrar y probar varias funcionalidades juntas antes de producción | Exige pruebas automatizadas muy confiables, *feature flags* y disciplina de equipo | Ramas de entorno que pueden desalinearse; merges extra |
| Encaja mejor en | Equipos que liberan por versiones y tienen entorno de integración/staging | Equipos pequeños con despliegue continuo a un solo entorno | Equipos grandes y maduros que despliegan muchas veces al día | Organizaciones con varios entornos y aprobaciones por entorno |

**En equipos colaborativos en la nube**, todos los modelos se apoyan en lo mismo: un repositorio remoto (GitHub) como fuente de verdad, Pull Requests como punto de revisión, un pipeline de CI que valida cada cambio antes de fusionarlo y reglas de protección que impiden saltarse ese proceso. Lo que cambia entre modelos es **cuántas ramas permanentes hay y en qué momento se despliega**.

---

## 2. Modelo elegido: Git Flow simplificado

Usamos Git Flow **sin ramas `release/*`**: el Pull Request de `develop` a `main` cumple el rol de la *release*.

```mermaid
gitGraph
    commit id: "v0 base"
    branch develop
    checkout develop
    branch feature/gobernanza-git
    checkout feature/gobernanza-git
    commit id: "docs: estrategia"
    commit id: "docs: contributing"
    checkout develop
    merge feature/gobernanza-git id: "PR a develop"
    checkout main
    merge develop id: "PR release" tag: "v1.0.0"
    branch hotfix/stock-obligatorio
    checkout hotfix/stock-obligatorio
    commit id: "fix: stock obligatorio"
    checkout main
    merge hotfix/stock-obligatorio id: "PR hotfix" tag: "v1.0.1"
    checkout develop
    merge main id: "back-merge"
```

### Justificación de la elección

> **Pendiente: redactar por el equipo, sin apoyo de IA** (la pauta prohíbe usar IA para las justificaciones técnicas).

Datos del proyecto que pueden servir para argumentarla:

- El pipeline trata distinto a cada rama: un push a `develop` despliega solo en **staging**, mientras que un push a `main` despliega en **staging → Kubernetes → nube (AWS)** (`.github/workflows/ci-cd.yml`).
- La pauta pide que el pipeline se dispare en cada push a `develop` y en cada PR a `main`, y que exista un flujo de *feature* y de *hotfix*.
- Somos un equipo de 2 personas que entrega por evaluaciones (EP1, EP2, EP3, EFT), con versiones identificables.
- Los environments `production` y `nube` exigen aprobación manual; `staging` no.
- En la EP1–EP3 varias ramas `feature/*` se fusionaron directamente a `main` y tuvimos conflictos por trabajar en la misma rama (ver *Conclusiones del equipo* en el README).

---

## 3. Propósito y uso de cada rama

| Rama | Propósito | Se crea desde | Se fusiona en | Protección (ruleset) | Qué hace el pipeline | Entorno |
|---|---|---|---|---|---|---|
| `main` | Código **en producción**. Cada commit es una versión liberable y se etiqueta (`vX.Y.Z`) | — | — | `proteger-main`: solo por PR, **1 aprobación** de la otra persona, conversaciones resueltas, 7 checks obligatorios en verde y al día con `main`, sin force push ni borrado, sin bypass | Todo: pruebas, Snyk, SonarCloud, auditoría, imagen (GHCR + Docker Hub, etiqueta `latest`) y despliegues | staging → `production` (kind) → `nube` (AWS k3s), con **aprobación manual** |
| `develop` | **Integración**: reúne las funcionalidades terminadas antes de liberarlas | `main` (una vez) | `main` mediante PR de *release* | `proteger-develop`: solo por PR, conversaciones resueltas, sin force push ni borrado | Pruebas, seguridad, calidad, imagen (etiqueta `develop`) y despliegue a staging | `staging` (Docker Compose) |
| `feature/<descripcion>` | Una funcionalidad o mejora, aislada hasta que esté lista | `develop` | `develop` (PR) | Temporal; se borra al fusionar | Se valida al llegar a `develop` | — |
| `hotfix/<descripcion>` | Corrección **urgente** de un error en producción, sin arrastrar lo que está en `develop` | `main` | `main` (PR, nuevo *tag* PATCH) y luego `main` → `develop` | Temporal; se borra al fusionar | El PR a `main` pasa todos los checks obligatorios | Llega a producción tras la aprobación |
| `dependabot/*` | Actualizaciones de dependencias abiertas automáticamente por Dependabot | `main` | `main` (PR) | Igual que cualquier PR a `main` | Todos los checks obligatorios | — |

Ramas históricas (`feature/api-base`, `feature/docker`, `feature/k8s`, etc.) quedan en el repositorio como registro de las evaluaciones anteriores.

### Versionado

Se usa **SemVer** (`MAYOR.MENOR.PARCHE`) con *tags* anotados en `main`:

| Cambio | Ejemplo | Versión |
|---|---|---|
| PR de *release* `develop` → `main` con funcionalidades nuevas | gobernanza de Git, pipeline del examen | `v1.0.0` → `v1.1.0` |
| `hotfix/*` | stock obligatorio al crear un producto | `v1.0.0` → `v1.0.1` |
| Cambio incompatible en la API | cambiar el contrato de `/api/productos` | `v1.x` → `v2.0.0` |

---

## 4. Flujo de trabajo con comandos Git

### 4.1 Nueva funcionalidad (`feature/*` → `develop` → `main`)

```bash
# 1. Partir de develop actualizado
git switch develop
git pull --ff-only origin develop

# 2. Crear la rama de la funcionalidad
git switch -c feature/gobernanza-git

# 3. Trabajar con commits pequeños y descriptivos (Conventional Commits)
git add docs/ESTRATEGIA-RAMAS.md
git commit        # tipo(alcance): resumen + cuerpo con el porqué

# 4. Publicar la rama y abrir el PR hacia develop
git push -u origin feature/gobernanza-git
gh pr create --base develop --title "docs(git): estrategia de ramas y convenciones"

# 5. Al fusionar, el push a develop dispara el pipeline y despliega en staging.
#    Luego, el PR de release lleva develop a producción:
gh pr create --base main --head develop --title "release: v1.0.0"

# 6. Tras fusionar en main (1 aprobación + checks en verde), etiquetar la versión
git switch main && git pull --ff-only
git tag -a v1.0.0 -m "v1.0.0: <resumen de la versión>"
git push origin v1.0.0
```

### 4.2 Corrección urgente (`hotfix/*` → `main` → `develop`)

```bash
# 1. Partir de lo que está en producción
git switch main
git pull --ff-only origin main
git switch -c hotfix/stock-obligatorio

# 2. Corregir + prueba que reproduce el error
git commit        # fix(api): ...

# 3. PR directo a main (no pasa por develop)
git push -u origin hotfix/stock-obligatorio
gh pr create --base main --title "fix(api): stock obligatorio al crear un producto"

# 4. Fusionado el PR: tag PARCHE
git switch main && git pull --ff-only
git tag -a v1.0.1 -m "v1.0.1: stock obligatorio"
git push origin v1.0.1

# 5. Llevar la corrección de vuelta a develop (back-merge) para no perderla
gh pr create --base develop --head main --title "chore: sincroniza develop con main (v1.0.1)"
```

### 4.3 Mantener una rama al día y resolver conflictos

```bash
git fetch origin
git merge origin/develop          # o origin/main en un hotfix
# si hay conflictos: editar, luego
git add <archivo> && git commit
git push
```

Usamos `merge` (no `rebase`) sobre ramas publicadas para no reescribir historia compartida; el ruleset además bloquea el *force push* en `main` y `develop`.

---

## 5. Trazabilidad del código

Cada cambio puede seguirse desde el commit hasta lo que corre en producción:

| Paso | Dónde queda registrado | Cómo consultarlo |
|---|---|---|
| Commit con tipo, alcance y explicación | Historial de Git | `git log --oneline --graph --decorate` |
| Pull Request con descripción, checklist y revisión | GitHub → *Pull requests* | `gh pr view <n>` |
| Checks del pipeline (pruebas, Snyk, SonarCloud, auditoría, imagen) | GitHub → *Actions* y el PR | `gh pr checks <n>` |
| Imagen etiquetada con el commit | GHCR y Docker Hub: `sha-<commit>`, `develop`, `main`, `latest` | `docker pull ghcr.io/franalarcon24/msinventario:sha-<commit>` |
| Despliegue aprobado y su commit | GitHub → *Environments* (`staging`, `production`, `nube`) | `gh api repos/FranAlarcon24/msinventario/deployments` |
| Commit desplegado en el clúster | Panel *Commit desplegado* del dashboard Grafana | Grafana → *msinventario* |
| Versión liberada | *Tags* y *Releases* de GitHub | `git tag -n` · `git describe --tags` |

Consultas útiles para la presentación:

```bash
git log --oneline --graph --decorate --all -20   # forma del flujo (merges de PR, tags)
git log v1.0.0..v1.0.1 --oneline                 # qué cambió entre dos versiones
git branch -r --merged origin/main               # ramas ya integradas en producción
git log --merges --first-parent main --oneline   # PRs que llegaron a producción
```
