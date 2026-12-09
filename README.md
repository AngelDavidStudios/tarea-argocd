# tarea-argocd · rama `blue-green` · Despliegue Blue-Green con Argo Rollouts

Liberación de **Red Hat Developer Hub** en Kubernetes con **Argo Rollouts** (estrategia Blue-Green),
gestionada por **Argo CD** con este repositorio como fuente de verdad.
La versión nueva (verde) se levanta completa junto a la actual (azul), se prueba por un Service de preview
y, al promoverla, todo el tráfico pasa a ella de golpe.

> Ramas: `main` = tarea anterior (Deployment + HPA con Argo CD) · `argo-rollouts` = estrategia **Canary** ·
> `blue-green` = estrategia **Blue-Green** (esta). Cada estrategia tiene su Application, su namespace y su PostgreSQL.

## Estructura

```
bluegreen/            ← carpeta que sincroniza Argo CD (rama blue-green, namespace developer-hub-bg)
  rollout.yml         Rollout Blue-Green: 2 réplicas, promoción manual, el azul sigue 2 min tras promover
  service.yml         Services active (NodePort 30800) y preview (NodePort 30801)
  configmap.yml       app-config de Developer Hub; el título muestra la versión (APP_VERSION)
  postgres.yml        PostgreSQL de Blue-Green (lo comparten azul y verde)
  postgres-sealedsecret.yml   credenciales de PostgreSQL cifradas con Sealed Secrets
argocd/
  application-bluegreen.yml   Application de Blue-Green (Automated Sync con prune y selfHeal)
  argo-rollouts.yml   Application que instala el controlador de Argo Rollouts y su dashboard
  sealed-secrets.yml  Application del controlador de Sealed Secrets
scripts/
  trafico.sh          mide qué versión responde en el Service active o en el preview
  trafico-vivo.sh     lo mismo en vivo (active y preview a la vez) hasta Ctrl+C
```

## Entorno

| Elemento | Valor |
|---|---|
| Clúster | Talos Linux v1.14.7 sobre QEMU (1 control plane + 1 worker de 4 CPU y 6 GiB, arm64) |
| Kubernetes | v1.37.1 |
| GitOps | Argo CD v3.6.4 (`argocd`) |
| Despliegue progresivo | Argo Rollouts v1.10.2 (`argo-rollouts`), dashboard en `http://10.5.0.3:31000` |
| Aplicación | Developer Hub: active `http://10.5.0.3:30800`, preview `http://10.5.0.3:30801` |

## Estrategia Blue-Green

```yaml
strategy:
  blueGreen:
    activeService: developer-hub-bg           # usuarios (NodePort 30800): versión azul
    previewService: developer-hub-bg-preview  # pruebas (NodePort 30801): versión verde
    autoPromotionEnabled: false               # promoción manual
    scaleDownDelaySeconds: 120                # el azul sigue encendido 2 min tras promover
```

1. El **azul** (versión actual) atiende por el Service active.
2. Un commit cambia la imagen: Argo Rollouts crea el ReplicaSet **verde** con todas sus réplicas
   y apunta a él el Service preview. Los usuarios siguen en el azul.
3. Con `autoPromotionEnabled: false` el Rollout queda en pausa para probar el verde por el preview.
4. **Promote**: Argo Rollouts cambia la etiqueta `rollouts-pod-template-hash` del selector del Service active
   y todo el tráfico pasa al verde de golpe.
5. El azul sigue encendido `scaleDownDelaySeconds` por si hay que volver atrás; después se apaga.

Si el verde nunca está listo (readiness), no se puede promover: el Service active nunca deja el azul.

| | Canary (rama `argo-rollouts`) | Blue-Green (esta rama) |
|---|---|---|
| Tráfico | Progresivo (20 → 40 → 60 → 80 → 100 %) | Todo o nada, en un solo cambio |
| Pods durante el cambio | réplicas + 1 (`maxSurge`) | El doble: azul y verde completos |
| Services | 1 | 2 (active y preview) |
| Validación | Con una parte de los usuarios reales | En preview, sin usuarios reales |

| Versión | Imagen | `APP_VERSION` |
|---|---|---|
| v1 | `quay.io/rhdh-community/rhdh:1.10.6` | v1 |
| v2 | `quay.io/rhdh-community/rhdh:1.10.7` | v2 |

## Uso

```bash
# 1. Registrar las aplicaciones en Argo CD (una sola vez)
kubectl apply -f argocd/sealed-secrets.yml
kubectl apply -f argocd/argo-rollouts.yml
kubectl apply -f argocd/application-bluegreen.yml

# 2. Seguir el Rollout
kubectl argo rollouts get rollout developer-hub-bg -n developer-hub-bg --watch

# 3. Liberar una versión nueva: cambiar imagen y APP_VERSION en bluegreen/rollout.yml, commit y push.
#    El verde arranca completo y el Rollout queda en pausa.
bash scripts/trafico.sh 50 http://10.5.0.3:30800   # active: versión azul
bash scripts/trafico.sh 50 http://10.5.0.3:30801   # preview: versión verde
bash scripts/trafico-vivo.sh                       # en vivo: active y preview a la vez (Ctrl+C para salir)

# 4. Promover (o botón Promote del dashboard)
kubectl argo rollouts promote developer-hub-bg -n developer-hub-bg
```

### Rollback

- **Antes de promover**: `kubectl argo rollouts abort developer-hub-bg -n developer-hub-bg` descarta el verde;
  el Service active nunca se movió.
- **Después de promover**: `git revert` del commit de la versión y push. Mientras el azul siga encendido
  (`scaleDownDelaySeconds`) no hay que esperar a que arranquen Pods.

`kubectl argo rollouts undo` no se usa: cambia el spec en el clúster y el `selfHeal` de Argo CD lo devolvería
a lo que dice Git.

## Secretos con Sealed Secrets

Las credenciales de PostgreSQL se guardan cifradas (`bluegreen/postgres-sealedsecret.yml`).
Si se recrea el clúster, la clave del controlador cambia y hay que volver a cifrarlas:

```bash
kubectl -n developer-hub-bg create secret generic credenciales-postgres \
  --from-literal=POSTGRES_USER=rhdh --from-literal=POSTGRES_PASSWORD="$PG_PASSWORD" \
  --dry-run=client -o yaml | kubeseal --format yaml > bluegreen/postgres-sealedsecret.yml
```
