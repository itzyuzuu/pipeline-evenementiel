# 📜 Contrat d'interface — v1

> Source de vérité partagée par l'API, le worker, la plateforme et la CI.
> À remplir **ensemble** en séquence 0, puis à valider dans l'issue « Contrat d'interface v1 »
> (template `📜 Contrat d'interface`). Toute modification ultérieure passe par une PR relue
> par les rôles concernés.
>
> Validé par : API ☑ · Worker ☑ · Plateforme ☑ · CI & Ops ☑

## Ressources AWS (Floci)

| Élément | Valeur |
|---|---|
| Endpoint (dans le réseau Docker) | `http://floci:4566` |
| Région | `us-east-1` |
| Bucket S3 | `uploads` |
| Queue SQS | `jobs` |
| Dead-letter queue | `jobs-dlq`, `maxReceiveCount=3` (`RedrivePolicy` de la queue `jobs`) |
| Table DynamoDB | `results`, clé de partition `job_id` (type `S`) |
| Clé S3 d'un fichier | `<job_id>/<filename>` (ex. `3f2b8c1e-9a4d-4e6f-8b7a-1c2d3e4f5a6b/rapport_stage.pdf`) |

## Message SQS (JSON, publié par l'API)

```json
{
  "job_id": "3f2b8c1e-9a4d-4e6f-8b7a-1c2d3e4f5a6b",
  "bucket": "uploads",
  "key": "3f2b8c1e-9a4d-4e6f-8b7a-1c2d3e4f5a6b/rapport_stage.pdf",
  "submitted_at": "2026-12-18T14:23:04.088136+00:00"
}
```

| Champ | Type | Remarque |
|---|---|---|
| `job_id` | string | UUID v4 (36 caractères), généré par l'API, identique à la clé de l'item DynamoDB |
| `bucket` | string | valeur de `BUCKET_NAME` (`uploads`) |
| `key` | string | `<job_id>/<filename>` ; `filename` = tout ce qui suit le premier `/` (il ne contient jamais de `/`) |
| `submitted_at` | string | date du dépôt, ISO 8601 en UTC au format `datetime.now(UTC).isoformat()` (suffixe `+00:00`, pas `Z`) ; même valeur que dans l'item DynamoDB |

**Attribut de message SQS** (`MessageAttributes`, hors du corps JSON, qui ne change pas ; bonus Traces) :

| Attribut | DataType | Remarque |
|---|---|---|
| `traceparent` | `String` | contexte de trace W3C `00-<trace-id, 32 hex>-<parent-id, 16 hex>-<flags, 2 hex>`, injecté depuis le span `SQS.SendMessage` de l'API ; présent **seulement** si les traces de l'API sont actives (`OTEL_EXPORTER_OTLP_ENDPOINT` défini) |

Le worker le demande explicitement (`MessageAttributeNames=["traceparent"]` dans `receive_message`,
sinon SQS ne le renvoie pas) et en fait le parent de son span de traitement. Attribut absent ou
illisible : nouvelle trace, jamais une erreur (le message est traité normalement).

Le message est publié **après** l'écriture S3 et l'item `PENDING` : quand le worker le reçoit,
le fichier et l'item existent déjà.

## Item DynamoDB (`results`)

| Attribut | Type | Écrit par | Remarque |
|---|---|---|---|
| `job_id` | S | API | clé de partition, UUID v4 (36 caractères) |
| `status` | S | API (création), Worker | `PENDING` (écrit par l'API à la création), `DONE` ou `FAILED` (écrits par le Worker) |
| `filename` | S | API, Worker | nom nettoyé par `secure_filename` (ex. `rapport été.pdf` devient `rapport_ete.pdf`), `fichier` s'il ne reste rien ; le Worker le réécrit à l'identique à partir de `key` (tout ce qui suit le premier `/`) |
| `submitted_at` | S | API | ISO 8601 UTC, même valeur que dans le message SQS ; jamais modifié par le Worker |
| `lines` | N | Worker | nombre de lignes (`str.splitlines`), présent une fois `DONE` |
| `words` | N | Worker | nombre de mots (`str.split`), présent une fois `DONE` |
| `bytes` | N | Worker | taille du fichier en octets, présent une fois `DONE` |
| `sha256` | S | Worker | empreinte SHA-256 en hexadécimal, calculée sur les octets bruts, présent une fois `DONE` |
| `processed_at` | S | Worker | ISO 8601 UTC, date de fin de traitement (`DONE` ou `FAILED`) |
| `error` | S | Worker | présent uniquement si `FAILED`, ex. `fichier introuvable : <key>` |

Le Worker écrit avec `update_item` (et non `put_item`) : il ne modifie que ses attributs, donc
`submitted_at` écrit par l'API est conservé.

## API HTTP (port 8000)

| Route | Requête | Réponses |
|---|---|---|
| `POST /upload` | `multipart/form-data`, champ `file` avec un nom de fichier ; corps de requête limité à 10 Mo (10 485 760 octets, `MAX_CONTENT_LENGTH`) | `202` `{"job_id": "<uuid>"}` après S3, puis DynamoDB `PENDING`, puis SQS (dans cet ordre) · `400` `{"error": "..."}` si le champ `file` est absent ou sans nom · `413` (page par défaut de Flask) si le corps dépasse 10 Mo · `503` `{"error": "..."}` si le stockage Floci (S3, DynamoDB ou SQS) est indisponible |
| `GET /status/<job_id>` | aucun corps | `200` l'item DynamoDB complet en JSON (nombres convertis en entiers), au moins `job_id` et `status`, plus `lines`, `words`, `bytes`, `sha256` une fois `DONE` · `404` `{"error": "..."}` si le job est inconnu (identifiant mal formé compris, pas de `400`) · `503` `{"error": "..."}` si le stockage est indisponible |
| `GET /healthz` | aucun corps | `200` `{"status": "ok", "version": "<APP_VERSION>"}` si Floci répond (`head_bucket` sur le bucket) · `503` `{"status": "error", "version": "<APP_VERSION>"}` sinon |
| `GET /metrics` | aucun corps | `200` texte au format Prometheus (`CONTENT_TYPE_LATEST`), voir « Métriques Prometheus » |

Toutes les réponses d'erreur de l'API sont en JSON avec une clé `error` (sauf `/healthz`, qui
garde la forme `{"status", "version"}`).

## Gestion des erreurs du worker

| Cas | Décision |
|---|---|
| Succès | item mis à jour en `DONE` avec `lines`, `words`, `bytes`, `sha256`, `filename`, `processed_at` ; `delete_message` ; `jobs_processed_total` +1 |
| Fichier S3 absent | erreur définitive (`PermanentError`) : item mis à jour en `FAILED` avec `error` (contient « introuvable ») et `processed_at` ; `delete_message` (inutile de réessayer) ; `jobs_failed_total` +1 |
| Message illisible | JSON invalide ou champ manquant : pas de suppression, `change_message_visibility(VisibilityTimeout=0)` pour un retry immédiat ; `jobs_failed_total` +1 ; après 3 réceptions, SQS l'envoie dans `jobs-dlq` |

Dans tous les cas, le worker ne s'arrête jamais à cause d'un message. Sur `SIGTERM`, il termine
le message en cours puis s'arrête (moins de 15 s). Long polling : `WaitTimeSeconds=10`,
`MaxNumberOfMessages=5`.

## Métriques Prometheus

| Service | Port | Métriques |
|---|---|---|
| API | 8000 (`/metrics`) | `uploads_total` (Counter : uploads acceptés en `202`) · `http_requests_total{route,code}` (Counter : `route` = règle Flask, ex. `/status/<job_id>`, ou `unknown` hors route ; `code` = code HTTP en texte) · `upload_bytes` (Histogram : taille des fichiers acceptés, buckets de 100 o à 10 Mo, exposé en `upload_bytes_bucket`, `_sum`, `_count`) |
| Worker | 9100 (`/metrics`) | `jobs_processed_total` (Counter) · `jobs_failed_total` (Counter) · `job_processing_seconds` (Histogram, pour la latence p95 dans Grafana) |

Prometheus lit l'API sur `api:8000/metrics` et le worker sur `worker:9100/metrics` (en Swarm : `tasks.api` et `tasks.worker`, une cible par replica).

## Configuration commune

| Variable | Défaut |
|---|---|
| `AWS_ENDPOINT_URL` | aucun dans le code ; `http://floci:4566` dans `compose.yml` et `stack.yml` |
| `AWS_DEFAULT_REGION` | `us-east-1` |
| `BUCKET_NAME` | `uploads` |
| `QUEUE_NAME` | `jobs` |
| `TABLE_NAME` | `results` |
| `SECRETS_DIR` | `/run/secrets` |
| `AWS_ACCESS_KEY_ID` | aucun (repli si le secret `aws_access_key_id` est absent) ; `test` dans `compose.yml` |
| `AWS_SECRET_ACCESS_KEY` | aucun (repli si le secret `aws_secret_access_key` est absent) ; `test` dans `compose.yml` |
| `APP_VERSION` (API seulement) | `dev` dans le code ; `1.0.0` dans l'image (`ARG APP_VERSION`, `TAG` dans `compose.yml`) |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | aucun : traces désactivées (aucun export, pas d'attribut `traceparent`) ; à fixer par Plateforme dans `compose.yml` avec le service Jaeger (OTLP en HTTP, port 4318) |
| `OTEL_SERVICE_NAME` | `api` dans le code de l'API, `worker` dans celui du worker (nom affiché par Jaeger) |
| … | |

**Secrets** : Docker secrets `aws_access_key_id` et `aws_secret_access_key`, lus dans
`/run/secrets/<nom>` (dossier réglable par `SECRETS_DIR`), espaces et fin de ligne retirés.
Fichier absent : repli sur `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` (cas de compose, où les
secrets n'existent pas). Ni secret ni variable : les appels à Floci échouent, `/healthz` répond
`503` et `/upload`, `/status` répondent `503`.
