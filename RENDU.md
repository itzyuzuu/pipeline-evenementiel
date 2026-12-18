# 📝 Rendu de l'équipe

> Chaque section est rédigée par le(s) titulaire(s) du rôle, **dans une PR relue par un autre
> membre**. Réponses courtes et précises : 3 à 6 lignes, avec une commande ou un extrait de
> code quand c'est utile. Le post-mortem est rédigé ensemble.

**Équipe** : … · **Dépôt** : … · **Release** : `v1.0.0`

---

## 1. Rôle API — @Maxence-Neveu

**Q1.** Pourquoi `POST /upload` renvoie-t-il `202 Accepted` et pas `200 OK` ? Que doit faire le client ensuite ?

> `202` veut dire « demande acceptée, traitement pas encore fait ». Quand l'API répond, le fichier
> est dans S3 et le job `PENDING` dans DynamoDB, mais le comptage sera fait plus tard par le worker,
> via SQS. Un `200` laisserait croire que le résultat est dans la réponse, qui ne contient que
> `{"job_id": "<uuid>"}` ; et l'API répond vite même au pic de la date limite, sans attendre le worker.
> Le client garde le `job_id` et interroge `GET /status/<job_id>` jusqu'à `DONE` ou `FAILED` :
>
> ```bash
> job=$(curl -s -F file=@rapport.txt localhost:8000/upload | jq -r .job_id)
> while [ "$(curl -s localhost:8000/status/$job | jq -r .status)" = PENDING ]; do sleep 1; done
> curl -s localhost:8000/status/$job   # DONE : lines, words, bytes, sha256 ; FAILED : error
> ```

**Q2.** Dans quel ordre l'API écrit-elle dans S3, DynamoDB et SQS ? Que se passerait-il si on envoyait le message SQS **avant** d'écrire `PENDING` ?

> Dans `upload()` : `put_object` (S3), puis `put_item` de l'item `PENDING` avec `submitted_at` (DynamoDB),
> puis `send_message` (SQS), et `202` seulement après les trois. SQS en dernier, car un worker en long
> polling peut recevoir le message dès sa publication. Envoyé avant `PENDING`, il ouvre une course : un
> worker rapide écrit `DONE` par `update_item` (qui crée l'item s'il manque) et supprime le message,
> puis le `put_item` de l'API remplace tout l'item. Le job reste `PENDING` pour toujours, ses résultats
> sont perdus et plus aucun message ne permet de le retraiter.

**Q3.** Comment l'API obtient-elle ses identifiants AWS en compose, puis en Swarm ? Pourquoi garder un « repli » sur les variables d'environnement ?

> En compose, pas de secrets (ils n'existent qu'en Swarm) : l'ancre `x-aws-env` de `compose.yml` passe
> `AWS_ACCESS_KEY_ID: test` et `AWS_SECRET_ACCESS_KEY: test`. En Swarm, `swarm-up.sh` crée les secrets
> (`docker secret create`), `stack.yml` les déclare `external`, ils sont montés dans `/run/secrets/`
> (uid `10001`, mode `0400`, convenu avec Plateforme dans #12) et `read_secret` lit le fichier en premier :
>
> ```python
> def read_secret(name, env_var):
>     try:
>         with open(os.path.join(SECRETS_DIR, name), encoding="utf-8") as f:
>             return f.read().strip()
>     except FileNotFoundError:
>         return os.environ.get(env_var)
> ```
>
> Le repli permet à la même image de tourner en compose, en Swarm, dans les tests pytest et en CI. Il
> ne joue que si le fichier manque : un secret présent mais illisible pour l'uid 10001 lève
> `PermissionError` au lieu de retomber en silence sur la variable (mon point sur les droits dans #12).

**Q4.** Comparez `docker history` de votre image avant / après le multi-stage. Qu'est-ce qui a disparu de l'image finale, et pourquoi la taille ne baisse-t-elle pas autant qu'espéré ?

> `docker history localhost:5000/pipeline-api:1.0.0` : 1282 Mo avant (`python:3.12.16-trixie`, un stage),
> 181 Mo après (`python:3.12.16-slim-trixie`, `USER 10001`). Ont disparu la base complète (gcc/g++, `-dev`,
> imagemagick, git, curl : plus de 950 Mo), le cache pip, `requirements.txt` et le stage builder. Mais le gain
> vient de la base slim, pas du multi-stage : nos dépendances sont des wheels pur Python, le builder n'a rien
> compilé à laisser (79 Mo avant, 48 Mo de venv après). Restent 134 Mo de base slim et un venv dominé par
> `botocore/data` (29 Mo de modèles pour tous les services AWS, alors qu'on en utilise 3).

## 2. Rôle Worker — @…

**Q1.** Que se passe-t-il si le worker plante **entre** `receive_message` et `delete_message` ? Le fichier est-il perdu ? Peut-il être traité deux fois ?

> …

**Q2.** Quelle différence faites-vous entre une erreur « définitive » (→ `FAILED`) et une erreur « passagère » (→ retry puis DLQ) ? Donnez un exemple de chaque.

> …

**Q3.** Pourquoi un long polling (`WaitTimeSeconds=10`) plutôt qu'une boucle `receive_message` + `sleep(1)` ?

> …

**Q4.** Avec 2 replicas du worker en Swarm, comment SQS évite-t-il qu'un même message soit traité par les deux en même temps ? Montrez-le avec une requête PromQL.

> …

## 3. Rôle Plateforme — @Clem0974

**Q1.** Pourquoi le worker n'est-il **pas** sur le réseau `front` ? Quel risque concret cela évite-t-il ?

> Le worker n'a aucun client : il lit SQS et écrit dans Floci, et seul Prometheus vient lire ses
> métriques `:9100`, sans authentification. Sur `back` uniquement, un service exposé de `front` qui
> serait compromis (Grafana par exemple) n'a aucune route vers lui ni vers Floci, qui détient les
> fichiers et les résultats. Vérifié dans la stack : depuis Grafana, `wget http://floci:4566` échoue,
> alors que Prometheus (sur les deux réseaux) joint `worker:9100/metrics`. Seuls `api` et `prometheus`
> font le pont (#35).

**Q2.** Named volume ou bind mount : lequel avez-vous utilisé pour quoi, et pourquoi ?

> Named volumes pour les **données** : `floci-data` (S3, SQS, DynamoDB, avec `FLOCI_STORAGE_MODE=persistent`),
> `prometheus-data` et `grafana-data`. Docker les gère, ils survivent à `docker compose down` et ne
> dépendent pas d'un chemin ni des droits de l'hôte (testé : un job déposé est toujours là après
> `down` puis `up`, #36). Bind mounts `:ro` pour la **configuration versionnée** (`prometheus.yml`,
> provisioning Grafana, `infra/init`) : on l'édite dans le dépôt, le conteneur ne peut pas la modifier.
> En Swarm, ces bind mounts deviennent des `configs`.

**Q3.** Pourquoi `docker stack deploy` a-t-il besoin d'une registry, alors que `docker compose` non ?

> `docker compose` construit l'image (`build:`) et la lance sur la même machine : l'image est déjà
> dans le cache local. `docker stack deploy` ignore `build:` : le manager ne fait que planifier des
> tâches, et chaque nœud qui en reçoit une doit **tirer** l'image par son nom. Il faut donc une source
> commune, ici `localhost:5000` (`swarm-up.sh` fait `build` puis `push`). C'est aussi ce qui permet
> le rolling update : `docker service update --image …:1.1.0` fait tirer la nouvelle version.

**Q4.** Les Docker secrets n'existent qu'en mode Swarm. Où se trouve le secret dans le conteneur, et en quoi est-ce mieux qu'une variable d'environnement ?

> Dans un fichier `/run/secrets/<nom>`, monté en mémoire (tmpfs), uniquement dans les services qui
> le déclarent, avec `uid: "10001"` et `mode: 0400` (convenu dans #12) :
> `docker exec $(docker ps -qf name=pipeline_api | head -1) ls -l /run/secrets`. Une variable
> d'environnement apparaît dans `docker inspect`, dans `/proc/<pid>/environ`, est héritée par les
> processus enfants et finit souvent dans les logs. Le secret est chiffré dans le Raft du Swarm,
> jamais écrit sur le disque du nœud, et lisible seulement par l'utilisateur de l'appli.

## 4. Rôle CI & Ops — @…

**Q1.** Pourquoi scanner l'image **avant** de la pousser sur GHCR, et pas après ?

> …

**Q2.** Pourquoi la protection de `main` exige-t-elle le job `ci-ok` plutôt que directement `e2e` ? (Indice : que vaut un job *sauté* pour GitHub ?)

> …

**Q3.** Pourquoi Prometheus utilise-t-il `tasks.api` en Swarm et pas `api` ?

> …

**Q4.** Collez une capture (ou la requête PromQL) du panel Grafana le plus utile pendant `./scripts/load.sh`, et expliquez ce qu'il montre.

> …

## 5. Questions d'équipe

**E1.** Décrivez le rolling update de l'API (version affichée par `/healthz` avant/après) et le rollback sur l'image cassée : commandes, durée, y a-t-il eu une coupure ?

> …

**E2.** Quelle modification du contrat (`docs/CONTRAT.md`) avez-vous dû négocier entre rôles ? Lien vers l'issue ou la PR.

> …

**E3.** Quelle review vous a fait trouver un vrai problème ? Lien vers le commentaire.

> …

**E4.** Si vous deviez passer de 1 à 3 nœuds Swarm, que faudrait-il changer (registry, volumes, Floci…) ?

> …

## 6. Post-mortem d'incident (séquence 4)

| | |
|---|---|
| Issue | #… |
| PR de correction | #… |
| Détecté à / résolu à | … / … |

**Résumé** (2 lignes, compréhensible par un non-technicien) :

> …

**Chronologie** :

| Heure | Événement |
|---|---|
| | |

**Cause racine** (les « 5 pourquoi ») :

> …

**Ce qui a bien marché / ce qui a mal marché** :

> …

**Actions pour que ça ne se reproduise pas** (avec un responsable chacune) :

- [ ] …
