#!/command/with-contenv bashio
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
source /usr/libexec/evolution-addon/lib.sh
load_env

cd /evolution

# -------------------------------------------------------------------------
# Prepare embedded PostgreSQL role/database, if internal PG is enabled
# -------------------------------------------------------------------------
if [ "${EMBEDDED_DATABASE}" = "true" ]; then
  bashio::log.info "Aguardando PostgreSQL embutido responder em 127.0.0.1:5432..."
  ready=false
  for _ in $(seq 1 60); do
    if su-exec postgres pg_isready -h 127.0.0.1 -p 5432 -U postgres >/dev/null 2>&1; then
      ready=true
      break
    fi
    sleep 1
  done
  if [ "${ready}" != "true" ]; then
    bashio::log.fatal "PostgreSQL embutido não aceitou conexões após 60 segundos."
    exit 1
  fi

  ESC_USER=$(sql_str "${DB_USER}")
  ESC_PASS=$(sql_str "${DB_PASS}")
  Q_IDENT=$(sql_ident "${DB_USER}")

  ROLE_EXISTS=$(su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -tAc \
    "SELECT 1 FROM pg_roles WHERE rolname='${ESC_USER}'")
  if [ "${ROLE_EXISTS}" != "1" ]; then
    su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -v ON_ERROR_STOP=1 -c \
      "CREATE ROLE ${Q_IDENT} LOGIN PASSWORD '${ESC_PASS}';" >/dev/null
  else
    su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -v ON_ERROR_STOP=1 -c \
      "ALTER ROLE ${Q_IDENT} WITH LOGIN PASSWORD '${ESC_PASS}';" >/dev/null
  fi

  DB_EXISTS=$(su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -tAc \
    "SELECT 1 FROM pg_database WHERE datname='evolution'")
  if [ "${DB_EXISTS}" != "1" ]; then
    su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -v ON_ERROR_STOP=1 -c \
      "CREATE DATABASE evolution OWNER ${Q_IDENT} ENCODING 'UTF8';" >/dev/null
  fi

  # Ensure the configured DB_USER owns database & every table/sequence/view in public.
  # Without this, migrating a database formerly owned by a different user fails with
  # "must be owner of table ..." when Prisma runs ALTER TABLE on newer migrations.
  su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -v ON_ERROR_STOP=1 -c \
    "ALTER DATABASE evolution OWNER TO ${Q_IDENT}; GRANT ALL PRIVILEGES ON DATABASE evolution TO ${Q_IDENT};" >/dev/null

  OWNERSHIP_SQL=$(su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -d evolution -At -c \
    "SELECT line FROM (
       SELECT 'ALTER TABLE public.' || quote_ident(tablename) || ' OWNER TO ${Q_IDENT};' AS line FROM pg_tables WHERE schemaname='public'
       UNION ALL SELECT 'ALTER SEQUENCE public.' || quote_ident(sequencename) || ' OWNER TO ${Q_IDENT};' FROM pg_sequences WHERE schemaname='public'
       UNION ALL SELECT 'ALTER VIEW public.' || quote_ident(viewname) || ' OWNER TO ${Q_IDENT};' FROM pg_views WHERE schemaname='public'
     ) q;")

  {
    echo "GRANT ALL PRIVILEGES ON SCHEMA public TO ${Q_IDENT};"
    if [ -n "${OWNERSHIP_SQL}" ]; then
      printf '%s\n' "${OWNERSHIP_SQL}"
    fi
  } > /tmp/evolution-owner-grants.sql

  su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -d evolution \
    -v ON_ERROR_STOP=1 -f /tmp/evolution-owner-grants.sql >/dev/null
  rm -f /tmp/evolution-owner-grants.sql
  bashio::log.info "Permissões e proprietário do schema 'public' sincronizados para '${DB_USER}'."
fi

# -------------------------------------------------------------------------
# Apply Prisma migrations (retries cover external DB cold start)
# -------------------------------------------------------------------------
MIGRATIONS_DIR="prisma/postgresql-migrations"
SCHEMA_NAME="postgresql-schema.prisma"
if [ "${DATABASE_PROVIDER}" = "mysql" ]; then
  MIGRATIONS_DIR="prisma/mysql-migrations"
  SCHEMA_NAME="mysql-schema.prisma"
elif [ "${DATABASE_PROVIDER}" = "psql_bouncer" ]; then
  MIGRATIONS_DIR="prisma/postgresql-migrations"
  SCHEMA_NAME="psql_bouncer-schema.prisma"
fi

bashio::log.info "Aplicando migrations do banco (${DATABASE_PROVIDER})..."
migrated=false
for attempt in $(seq 1 18); do
  rm -rf ./prisma/migrations
  cp -r "${MIGRATIONS_DIR}" ./prisma/migrations
  if npx prisma migrate deploy --schema "./prisma/${SCHEMA_NAME}"; then
    migrated=true
    break
  fi
  bashio::log.warning "Falha ao aplicar migrations (tentativa ${attempt}/18). Aguardando 5s..."
  sleep 5
done

if [ "${migrated}" != "true" ]; then
  bashio::log.fatal "Não foi possível aplicar as migrations no banco. Verifique a URI/permissões do banco e reinicie o add-on."
  exit 1
fi

# Prisma Client pre-generated in builder for postgresql; regenerate only if
# provider switched between sqlite/postgres/mysql (persist marker in /data).
MARKER="/data/.prisma-client-provider"
PREVIOUS_PROVIDER=$(cat "${MARKER}" 2>/dev/null || echo "postgresql")
if [ "${PREVIOUS_PROVIDER}" != "${DATABASE_PROVIDER}" ]; then
  bashio::log.info "Trocando provider do Prisma (${PREVIOUS_PROVIDER} -> ${DATABASE_PROVIDER}); gerando novo client..."
  if npx prisma generate --schema "./prisma/${SCHEMA_NAME}"; then
    echo "${DATABASE_PROVIDER}" > "${MARKER}" || true
  else
    bashio::log.warning "Não conseguiu gravar marcador em /data; seguindo com client gerado."
  fi
fi

# Align Instance.clientName namespace for embedded migrated databases so both
# legacy rows (e.g. 'evolution_exchange' or NULL) and freshly created rows ('evolution')
# show up under the active DATABASE_CONNECTION_CLIENT_NAME used by client queries.
if [ "${EMBEDDED_DATABASE}" = "true" ] && [ -n "${DATABASE_CONNECTION_CLIENT_NAME:-}" ]; then
  ESC_CLIENT_NAME=$(sql_str "${DATABASE_CONNECTION_CLIENT_NAME}")
  Q_INSTANCE_TBL="\"Instance\""
  # Check table exists on postgres-installed schemas before running UPDATE
  HAS_INSTANCE=$(su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -d evolution -At -c \
    "SELECT to_regclass('public.\"Instance\"') IS NOT NULL")
  if [ "${HAS_INSTANCE}" = "t" ]; then
    bashio::log.info "Normalizando namespace clientName da tabela Instance para '${DATABASE_CONNECTION_CLIENT_NAME}'..."
    su-exec postgres psql -h /run/postgresql -p 5432 -U postgres -d evolution \
      -v ON_ERROR_STOP=1 -c \
      "UPDATE public.\"Instance\" SET \"clientName\" = '${ESC_CLIENT_NAME}' WHERE \"clientName\" IS NULL OR \"clientName\" <> '${ESC_CLIENT_NAME}';" >/dev/null
  fi
fi

bashio::log.info "Migrations concluídas com sucesso."
exit 0
