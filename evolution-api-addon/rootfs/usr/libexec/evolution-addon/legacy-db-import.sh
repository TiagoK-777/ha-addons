#!/command/with-contenv bashio
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
source /usr/libexec/evolution-addon/lib.sh
load_env

SENTINEL_FILE="/data/.legacy-db-import-done"

migrate_flag=$(get_opt migrate_legacy_data "" "true")
LEGACY_ROOT=$(get_opt legacy_data_path "" "/homeassistant/addons_config/evolution-api")
LEGACY_ROOT="${LEGACY_ROOT%/}"

# Inside this add-on container, HA's config folder is mounted at /homeassistant.
if [ ! -d "${LEGACY_ROOT}" ] && [[ "${LEGACY_ROOT}" == /config/* ]]; then
  alt_root="/homeassistant/${LEGACY_ROOT#/}"
  if [ -d "${alt_root}" ]; then
    LEGACY_ROOT="${alt_root}"
  fi
fi

if [ "${migrate_flag}" != "true" ]; then
  exit 0
fi

if [ "${EMBEDDED_DATABASE:-true}" != "true" ]; then
  bashio::log.info "Legacy import: ignorada (embedded_database=false)."
  exit 0
fi

if [ -f "${SENTINEL_FILE}" ]; then
  bashio::log.info "Legacy import: ja executado anteriormente ($(cat "${SENTINEL_FILE}" 2>/dev/null || echo ok)). Nada a repetir."
  exit 0
fi

SRC_PG="${LEGACY_ROOT}/postgresql"
if [ ! -f "${SRC_PG}/PG_VERSION" ]; then
  bashio::log.warning "Legacy import: nao encontrado '${SRC_PG}/PG_VERSION'. Seguindo sem importar (banco normal)."
  if [ -d "${LEGACY_ROOT}" ]; then
    bashio::log.warning "Conteudo de ${LEGACY_ROOT}: $(ls -1 "${LEGACY_ROOT}" 2>/dev/null | tr '\n' ' ')"
  else
    bashio::log.warning "Diretorio '${LEGACY_ROOT}' nao existe dentro do container (verifique map de homeassistant_config)."
  fi
  bashio::log.warning "Se o arquivo estiver em outro local, ajuste 'legacy_data_path' nos Ajustes e reinicie."
  exit 0
fi

PG_VER=$(cat "${SRC_PG}/PG_VERSION" 2>/dev/null || true)
if [ "${PG_VER}" != "17" ]; then
  bashio::exit.nok "Legacy import abortado: cluster origem e PostgreSQL versao '${PG_VER}', mas a base do addon tem PostgreSQL 17."
fi

# Never touch a live Postgres cluster
if [ -f /data/postgresql/postmaster.pid ]; then
  old_pid=$(head -n 1 /data/postgresql/postmaster.pid 2>/dev/null || true)
  if [ -n "${old_pid}" ] && ps -p "${old_pid}" >/dev/null 2>&1; then
    bashio::exit.nok "Legacy import: ja existe PostgreSQL em execucao (PID ${old_pid}); abortando para nao corromper arquivos."
  fi
fi

SRC_SIZE_KB=$(du -sk "${SRC_PG}" 2>/dev/null | awk '{print $1}')
SRC_SIZE_KB=${SRC_SIZE_KB:-0}
FREE_KB=$(df -Pk /data | awk 'NR==2 {print $4}')
REQUIRED_KB=$(( SRC_SIZE_KB + SRC_SIZE_KB / 3 + 524288 ))
bashio::log.info "Legacy import: fonte ${LEGACY_ROOT} (~$(( SRC_SIZE_KB / 1024 )) MB), espaco livre em /data ~$(( FREE_KB / 1024 )) MB."
if [ "${FREE_KB:-0}" -lt "${REQUIRED_KB}" ]; then
  bashio::exit.nok "Espaco livre insuficiente em /data para copia segura (precisa de ~${REQUIRED_KB} KB)."
fi

TS="$(date +%Y%m%d%H%M%S)"
BACKUP_CURRENT="/data/postgresql.before-import-${TS}"

# 1) Preserve current cluster in-place under a non-PG folder name (atomic rename)
if [ -d /data/postgresql ]; then
  bashio::log.info "Movendo banco atual intocado para '${BACKUP_CURRENT}' como backup de rollback..."
  mv /data/postgresql "${BACKUP_CURRENT}"
fi

# 2) Copy legacy cluster
bashio::log.info "Copiando cluster legado de '${SRC_PG}' para '/data/postgresql'..."
if ! cp -a "${SRC_PG}" /data/postgresql; then
  bashio::log.error "Copia falhou. Revertendo para o banco reservado anterior..."
  rm -rf /data/postgresql || true
  if [ -d "${BACKUP_CURRENT}" ]; then mv "${BACKUP_CURRENT}" /data/postgresql || true; fi
  exit 1
fi

COPY_VER=$(cat /data/postgresql/PG_VERSION 2>/dev/null || true)
if [ "${COPY_VER}" != "17" ]; then
  bashio::log.error "PG_VERSION invalido apos copia. Revertendo para o banco anterior..."
  rm -rf /data/postgresql || true
  if [ -d "${BACKUP_CURRENT}" ]; then mv "${BACKUP_CURRENT}" /data/postgresql || true; fi
  exit 1
fi

rm -f /data/postgresql/postmaster.pid
chown -R postgres:postgres /data/postgresql
find /data/postgresql -type d -exec chmod 0700 {} +
find /data/postgresql -type f -exec chmod 0600 {} +
rm -f /run/postgresql/.s.PGSQL* 2>/dev/null || true

# 3) Merge legacy on-disk instance folders (preserve dest files, never skip new subdirs)
LEGACY_INST="${LEGACY_ROOT}/instances"
if [ -d "${LEGACY_INST}" ]; then
  mkdir -p /data/instances
  rsync -a --ignore-existing "${LEGACY_INST}/" "/data/instances/"
  chown -R postgres:postgres /data/instances 2>/dev/null || true
  bashio::log.info "Pastas 'instances' legadas mescladas com rsync em /data/instances (preservando arquivos ja existentes)."
fi

printf '%s (origem: %s, backup banco anterior: %s)\n' "${TS}" "${LEGACY_ROOT}" "${BACKUP_CURRENT}" > "${SENTINEL_FILE}"
chmod 0644 "${SENTINEL_FILE}"

bashio::log.blue "======================================================================"
bashio::log.blue " LEGACY IMPORT OK — Banco antigo copiado para /data/postgresql!"
bashio::log.blue " Aplicando migrations do Prisma a seguir."
bashio::log.blue " Copias de seguranca preservadas (podem ser apagadas apos validar tudo):"
bashio::log.blue "   1) Banco novo anteriormente usado: ${BACKUP_CURRENT}"
bashio::log.blue "   2) Pasta de origem antiga intocada: ${SRC_PG}"
bashio::log.blue " Reinicios futuros nao repetem (bloqueado pelo arquivo sentinel)."
bashio::log.blue "======================================================================"
exit 0
