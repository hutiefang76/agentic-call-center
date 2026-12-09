#!/bin/sh
set -eu

cd /app
python -m alembic -c backend/migrations/alembic.ini upgrade head

if [ "${SEED_DEMO:-false}" = "true" ] && [ ! -f /app/backend/data/.demo_seeded ]; then
  echo "[entrypoint] seeding demo catalog..."
  python backend/tools/seed_demo.py --missing-only
  touch /app/backend/data/.demo_seeded
fi

cd /app/backend
exec python -m uvicorn agentic_call_center.main:app --host 0.0.0.0 --port 8000 --workers 1
