# tarea-argocd · rama `blue-green` · Despliegue progresivo Canary y Blue-Green con Argo Rollouts

Liberación gradual de **Red Hat Developer Hub** en Kubernetes con **Argo Rollouts** (estrategia Canary),
gestionada por **Argo CD** con este repositorio como fuente de verdad.
Cada versión nueva recibe primero el 20 % del tráfico y avanza en incrementos de 20 % con pausas para validarla;
si algo falla, se aborta y el tráfico vuelve entero a la versión estable.

> La rama `main` contiene la tarea anterior (Deployment + HPA con Argo CD) y `argo-rollouts` la entrega con Canary.
> Esta rama añade la estrategia **Blue-Green** (carpeta `bluegreen/`) junto al Canary.

## Estructura

```
manifests/            ← Canary: carpeta que sincroniza la Application developer-hub
  rollout.yml         Rollout Canary (reemplaza al Deployment): 5 réplicas, pasos de 20 %, pausas
  service.yml         NodePort 30700 → targetPort 7007 (reparte el tráfico entre Pods estables y canary)
  configmap.yml       app-config de Developer Hub; el título muestra la versión (APP_VERSION)
  postgres.yml        PostgreSQL compartido por todas las versiones
  postgres-sealedsecret.yml   credenciales de PostgreSQL cifradas con Sealed Secrets
bluegreen/            ← Blue-Green: carpeta que sincroniza la Application developer-hub-bluegreen
  rollout.yml         Rollout Blue-Green: 2 réplicas, promoción manual, el azul sigue 2 min tras promover
  service.yml         Services active (NodePort 30800) y preview (NodePort 30801)
  configmap.yml       sobrescribe solo las URL del app-config del Canary
argocd/
  application.yml     Application del Canary (Automated Sync con prune y selfHeal)
  application-bluegreen.yml   Application del Blue-Green (mismo namespace: comparte PostgreSQL)
  argo-rollouts.yml   Application que instala el controlador de Argo Rollouts y su dashboard
  sealed-secrets.yml  Application del controlador de Sealed Secrets
scripts/
  trafico.sh          mide qué porcentaje de peticiones atiende cada versión
```

## Entorno

| Elemento | Valor |
|---|---|
| Clúster | Talos Linux v1.14.7 sobre QEMU (1 control plane + 1 worker de 4 CPU y 6 GiB, arm64) |
| Kubernetes | v1.37.1 |
| GitOps | Argo CD v3.6.4 (`argocd`) |
| Despliegue progresivo | Argo Rollouts v1.10.2 (`argo-rollouts`), dashboard en `http://10.5.0.3:31000` |
| Aplicación | Developer Hub: Canary en `http://10.5.0.3:30700`; Blue-Green en `:30800` (active) y `:30801` (preview) |

## Estrategia Canary

```yaml
strategy:
  canary:
    maxSurge: 1          # primero se crea el Pod nuevo...
    maxUnavailable: 0    # ...y solo cuando está listo se retira uno estable
    steps:
      - setWeight: 20
      - pause: {}               # promoción manual
      - setWeight: 40
      - pause: {duration: 2m}   # ventana de validación
      - setWeight: 60
      - pause: {duration: 2m}
      - setWeight: 80
      - pause: {}               # última aprobación manual
```

Con 5 réplicas cada 20 % equivale a 1 Pod. Sin service mesh, Argo Rollouts consigue el peso con el número de Pods
de cada versión detrás del mismo Service.

| Versión | Imagen | `APP_VERSION` | Resultado |
|---|---|---|---|
| v1 | `quay.io/rhdh-community/rhdh:1.10.6` | v1 | Versión inicial estable |
| v2 | `quay.io/rhdh-community/rhdh:1.10.7` | v2 | Canary completo 20 → 100 % con promoción manual |
| v3 | `quay.io/rhdh-community/rhdh:1.10.8` | v3 | Fallo simulado (usuario de BD inexistente) → abortada y revertida |

## Estrategia Blue-Green

```yaml
strategy:
  blueGreen:
    activeService: developer-hub-bg           # usuarios (NodePort 30800): versión azul
    previewService: developer-hub-bg-preview  # pruebas (NodePort 30801): versión verde
    autoPromotionEnabled: false               # promoción manual
    scaleDownDelaySeconds: 120                # el azul sigue encendido 2 min tras promover
```

La versión nueva (verde) se levanta **completa** junto a la actual (azul) y solo la ve el Service preview.
Al promover, Argo Rollouts cambia la etiqueta `rollouts-pod-template-hash` del selector del Service active
y **todo** el tráfico pasa al verde de golpe. Si el verde no llega a estar listo, no se puede promover:
los usuarios siguen en el azul.

| | Canary | Blue-Green |
|---|---|---|
| Tráfico | Progresivo (20 → 40 → 60 → 80 → 100 %) | Todo o nada, en un solo cambio |
| Pods durante el cambio | 5 + 1 (`maxSurge`) | El doble: azul y verde completos |
| Services | 1 | 2 (active y preview) |
| Validación | Con una parte de los usuarios reales | En preview, sin usuarios reales |

El Blue-Green usa 2 réplicas (4 Pods durante el cambio) para caber en el worker junto al Canary.
Comparte la base de datos y el `app-config` del Canary: un segundo `--config` cambia solo las URL al puerto 30800.

```bash
kubectl apply -f argocd/application-bluegreen.yml
kubectl argo rollouts get rollout developer-hub-bg -n developer-hub --watch
bash scripts/trafico.sh 50 http://10.5.0.3:30800   # active
bash scripts/trafico.sh 50 http://10.5.0.3:30801   # preview
kubectl argo rollouts promote developer-hub-bg -n developer-hub
```

## Uso

```bash
# 1. Registrar las aplicaciones en Argo CD (una sola vez)
kubectl apply -f argocd/sealed-secrets.yml
kubectl apply -f argocd/argo-rollouts.yml
kubectl apply -f argocd/application.yml
kubectl apply -f argocd/application-bluegreen.yml

# 2. Plugin de kubectl para Argo Rollouts
brew install argoproj/tap/kubectl-argo-rollouts
kubectl argo rollouts get rollout developer-hub -n developer-hub --watch

# 3. Liberar una versión nueva: cambiar imagen y APP_VERSION en manifests/rollout.yml, commit y push.
#    Argo CD sincroniza y el Rollout se detiene en el 20 %.

# 4. Medir el reparto de tráfico en cada etapa
bash scripts/trafico.sh 200
```

### Promoción manual

Desde el dashboard (`http://10.5.0.3:31000`, botón **Promote**) o desde la terminal:

```bash
kubectl argo rollouts promote developer-hub -n developer-hub          # avanza al siguiente paso
kubectl argo rollouts promote developer-hub -n developer-hub --full   # salta todos los pasos
```

### Rollback

1. **Abortar** (botón **Abort** o `kubectl argo rollouts abort developer-hub -n developer-hub`):
   el canary baja a 0 Pods y todo el tráfico vuelve a la versión estable al instante.
2. **Revertir en Git** (`git revert <commit>` y push): Argo CD vuelve a quedar Synced y el Rollout,
   al ver que el spec coincide con la versión estable, queda Healthy sin crear Pods nuevos.

`kubectl argo rollouts undo` no se usa aquí: cambia el spec en el clúster y el `selfHeal` de Argo CD
lo devolvería a lo que dice Git. En GitOps el rollback definitivo es un commit.

## Secretos con Sealed Secrets

Las credenciales de PostgreSQL se guardan cifradas (`manifests/postgres-sealedsecret.yml`).
Si se recrea el clúster, la clave del controlador cambia y hay que volver a cifrarlas:

```bash
brew install kubeseal
kubectl -n developer-hub create secret generic credenciales-postgres \
  --from-literal=POSTGRES_USER=rhdh --from-literal=POSTGRES_PASSWORD="$PG_PASSWORD" \
  --dry-run=client -o yaml | kubeseal --format yaml > manifests/postgres-sealedsecret.yml
```

## Problemas resueltos

| Síntoma | Causa | Solución |
|---|---|---|
| Primer despliegue: los 5 Pods con readiness 503 (`MigrationLocked`) | Arrancaron a la vez contra una base vacía y la carrera duplicó una fila de `knex_migrations_lock` en la base de `auth` | Borrar la fila duplicada y recrear los Pods de uno en uno. En el canary no ocurre: los Pods nuevos llegan de uno en uno |
| La pantalla de Developer Hub no indicaba qué versión respondía | Las versiones solo se distinguían por la imagen | Variable `APP_VERSION` en el Rollout, usada en `app.title` |
