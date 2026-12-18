# syntax=docker/dockerfile:1
# Build multi-stage : les dépendances sont installées dans un venv au stage builder,
# l'image finale ne reçoit que ce venv et app.py.
# Doc : https://docs.docker.com/build/building/multi-stage/

# ---- Stage builder : venv /opt/venv avec les dépendances Python ----
FROM python:3.12.16-slim-trixie AS builder
WORKDIR /build
COPY requirements.txt .
# venv sans pip (inutile à l'exécution, 13 Mo) : le pip de la base installe dedans
RUN python -m venv --without-pip /opt/venv \
    && pip --python /opt/venv/bin/python install --no-cache-dir -r requirements.txt

# ---- Stage final : base slim, utilisateur non-root ----
FROM python:3.12.16-slim-trixie
# UID/GID fixes 10001 : identiques à `user: "10001"` dans compose.yml et stack.yml
RUN groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app
# Pas de .pyc écrits au démarrage (système de fichiers en lecture seule), logs non bufferisés.
# GUNICORN_CMD_ARGS : gunicorn 27 ouvre par défaut un socket de contrôle dans $HOME, impossible
# en lecture seule et inutile dans un conteneur ; on le désactive sans toucher au CMD.
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    GUNICORN_CMD_ARGS="--no-control-socket"
WORKDIR /app
# Fichiers laissés à root : l'utilisateur 10001 peut les lire, pas les modifier
COPY --from=builder /opt/venv /opt/venv
COPY app.py .
# Version affichée par /healthz (rolling update) ; déclarée tard pour garder le cache des couches
ARG APP_VERSION=1.0.0
ENV APP_VERSION=$APP_VERSION
USER 10001
EXPOSE 8000
# Pas de curl dans l'image slim : le healthcheck passe par Python (urlopen échoue si le code n'est pas 2xx)
HEALTHCHECK --interval=10s --timeout=3s --start-period=15s --start-interval=2s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"]
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "1", "--threads", "4", "--access-logfile", "-", "app:app"]
