# syntax=docker/dockerfile:1
FROM python:3.12-slim AS runtime

ARG INSTALL_AI=false
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

COPY requirements/base.lock requirements/ai.txt ./requirements/
RUN python -m pip install --upgrade pip \
    && pip install -r requirements/base.lock \
    && if [ "$INSTALL_AI" = "true" ]; then pip install -r requirements/ai.txt; fi

COPY LICENSE ./
COPY src/agentic_call_center ./src/agentic_call_center
COPY migrations ./migrations
COPY tools/seed_demo.py tools/rebuild_vector_store.py ./tools/
COPY data/samples ./data/samples
COPY deploy/docker/entrypoint.sh /usr/local/bin/docker-entrypoint.sh

RUN chmod +x /usr/local/bin/docker-entrypoint.sh \
    && useradd --create-home --uid 10001 appuser \
    && mkdir -p /app/data/runtime /app/.run /app/backend \
    && ln -s /app/data/runtime /app/backend/data \
    && chown -R appuser:appuser /app

USER appuser
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=45s --retries=5 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/v1/health', timeout=3)"

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
