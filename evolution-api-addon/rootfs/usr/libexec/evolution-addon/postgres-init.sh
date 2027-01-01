#!/command/with-contenv bash
set -euo pipefail
source /usr/libexec/evolution-addon/lib.sh
load_env

if [ "${EMBEDDED_DATABASE}" != "true" ]; then
  exit 0
fi

PGDATA_DIR="/data/postgresql"
mkdir -p "${PGDATA_DIR}" /run/postgresql
chown -R postgres:postgres /run/postgresql

# Remove stale lock/PID files from an unclean previous stop.
if [ -f "${PGDATA_DIR}/postmaster.pid" ]; then
  OLD_PID=$(head -n 1 "${PGDATA_DIR}/postmaster.pid" 2>/dev/null || true)
  if [ -z "${OLD_PID}" ] || ! ps -p "${OLD_PID}" >/dev/null 2>&1; then
    echo "Removendo postmaster.pid órfão do PostgreSQL." >&2
    rm -f "${PGDATA_DIR}/postmaster.pid"
  fi
fi

if [ ! -f "${PGDATA_DIR}/PG_VERSION" ]; then
  echo "Inicializando cluster PostgreSQL 17 em ${PGDATA_DIR}..." >&2
  chown -R postgres:postgres "${PGDATA_DIR}"
  chmod 0700 "${PGDATA_DIR}"
  su-exec postgres initdb -D "${PGDATA_DIR}" \
    --encoding=UTF8 \
    --locale=C.UTF-8 \
    --auth-local=trust \
    --auth-host=scram-sha-256 2>&1 | tail -n 8
fi

chown -R postgres:postgres "${PGDATA_DIR}"
chmod 0700 "${PGDATA_DIR}"
exit 0
