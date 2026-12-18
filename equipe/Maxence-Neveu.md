# Fiche individuelle — @Maxence-Neveu

## Rôle(s)

API

## Ce que j'ai livré

| PR | Titre | Issue fermée |
|---|---|---|
| #7 | `chore(team): ajoute Maxence-Neveu au rôle API` | aucune (`Refs #1`) |
| #13 | `docs(docs): rédige le contrat d'interface v1` | #12 |
| #14 | `feat(api): déclare les métriques Prometheus et compte les requêtes HTTP` | #2 |
| #15 | `feat(api): ajoute GET /status/<job_id> et GET /healthz` | #3 |
| #16 | `feat(api): Dockerfile multi-stage non-root avec healthcheck` | #5 |
| #18 | `feat(api): implémente POST /upload (S3, DynamoDB puis SQS)` | #4 |

## Les reviews que j'ai faites

| PR relue | Ce que j'ai vérifié / proposé |
|---|---|
| #8 | Relue après coup (mergée sans relecture, voir #9), diff vérifié fichier par fichier : dans `CODEOWNERS`, les trois `@LOGIN_INFRA` (`infra/`, `compose.yml`, `stack.yml`) remplacés par @Clem0974 sans autre bloc touché ; dans `EQUIPE.md`, seule la ligne Plateforme change, mais « Serveaux Clément » inverse l'ordre « Prénom Nom » attendu (à corriger dans une prochaine PR d'équipe) ; fiche présente avec le rôle, bloc de consigne « Copiez ce fichier… » resté en tête ; commit `chore(team)` conforme à hygiene. |
| #23 | Approuvée après avoir rejoué l'init deux fois contre Floci (`amazon/aws-cli:2.43.1`, script monté dans `/init`) : 1er passage, bucket `uploads`, DLQ `jobs-dlq`, queue `jobs` et table `results` créés, code 0 ; 2e passage, « déjà présent » pour le bucket et la table, `set-queue-attributes` rejoué sans erreur, code 0, donc idempotente. `RedrivePolicy` lue sur `jobs` : `jobs-dlq` avec `maxReceiveCount` 3, conforme au contrat ; table `results` clé `job_id` (S) en `PAY_PER_REQUEST` ; noms lus dans `BUCKET_NAME` / `QUEUE_NAME` / `TABLE_NAME` ; seul `infra/init/init-aws.sh` change, commit `feat(infra)`, `Closes #19`. |

## Une difficulté rencontrée et comment je l'ai résolue

Découper l'API en quatre PR (une par issue) alors que le code est lié : `api/tests/test_app.py` couvre
toutes les routes, donc les tests de `/status` et `/upload` restaient rouges dans #14 et #15, et `/upload`
a besoin des compteurs `uploads_total` et `upload_bytes` déclarés dans #14. J'ai écrit dans chaque PR
quels tests passeraient avec quelle autre (section « Pour le relecteur »), ouvert #14, #15 et #16 en
parallèle, puis attendu le merge de #14 pour rebaser `feat/api-upload` sur `main` et ouvrir #18, qui fait
passer les 9 tests de l'API.

## Ce que j'ai appris d'un autre rôle

Côté Plateforme (@Clem0974) : un Docker secret Swarm est un fichier monté dans `/run/secrets/` avec
son propre propriétaire et ses droits. J'avais demandé dans #12 qu'il reste lisible par l'utilisateur
10001 ; Plateforme a retenu `0400` avec `uid: "10001"`, lisible seulement par l'appli, ce qui impose un
uid fixe identique dans le Dockerfile et dans `stack.yml`. Côté Worker (@VVithushan), écrire avec
`update_item` plutôt que `put_item` ne touche qu'à ses attributs et conserve le `submitted_at` de l'API.

## Score `./scripts/check.sh <mon rôle>` en fin d'atelier

```text
━━ Rôle API (api/)
  ✅ Image localhost:5000/pipeline-api:1.0.0 construite
  ✅ L'image tourne avec un utilisateur non-root (USER 10001)
  ✅ Dockerfile multi-stage (≥ 2 FROM)
  ✅ Image < 200 Mo (actuellement 181 Mo)
  ✅ HEALTHCHECK présent dans l'image
  ✅ GET /healthz → 200 {"status": "ok"}
  ✅ POST /upload → 202 + job_id
  ✅ GET /status/<id> → 200 (et 404 si inconnu)
  ✅ GET /metrics expose uploads_total, http_requests_total, upload_bytes
  ✅ Tests unitaires api/ (pytest)

━━ Score
  api     10 / 10
```
