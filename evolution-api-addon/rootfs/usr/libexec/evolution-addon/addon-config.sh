#!/command/with-contenv bashio
set -euo pipefail
source /usr/libexec/evolution-addon/lib.sh

mkdir -p "${RUN_ENV_DIR}" /data/instances /data/redis /data/postgresql /run/postgresql /run/redis
chmod 0700 "${RUN_ENV_DIR}"

TMP_ENV="$(mktemp)"
trap 'rm -f "${TMP_ENV}"' EXIT

put() {
  local key="$1" value="$2"
  if [[ "${key}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    printf 'export %q=%q\n' "${key}" "${value}" >> "${TMP_ENV}"
  fi
}

timezone=$(get_opt timezone TZ "America/Sao_Paulo")
api_key=$(get_opt api_key AUTHENTICATION_API_KEY "EvoKey-3f9a8c2e7d1b4f609a5c83d7")
embedded_db=$(get_opt embedded_database "" "true")
embedded_redis=$(get_opt embedded_redis "" "true")

if [ "${embedded_db}" != "true" ] && [ "${embedded_db}" != "false" ] && [ "${embedded_db}" != "1" ]; then
  embedded_db="true"
fi
if [ "${embedded_redis}" != "true" ] && [ "${embedded_redis}" != "false" ] && [ "${embedded_redis}" != "1" ]; then
  embedded_redis="true"
fi
[ "${embedded_db}" = "1" ] && embedded_db="true"
[ "${embedded_redis}" = "1" ] && embedded_redis="true"

# Timezone symlink into zoneinfo
if [ -f "/usr/share/zoneinfo/${timezone}" ]; then
  ln -snf "/usr/share/zoneinfo/${timezone}" /etc/localtime
  echo "${timezone}" > /etc/timezone
else
  bashio::log.warning "Fuso horário '${timezone}' inválido; usando TZ padrão do container."
  timezone="America/Sao_Paulo"
fi

# -------------------------------------------------------------------------
# Database connection derivation
# -------------------------------------------------------------------------
export DB_USER DB_PASS DATABASE_PROVIDER DATABASE_CONNECTION_URI EMBEDDED_DATABASE
EMBEDDED_DATABASE="${embedded_db}"
if [ "${EMBEDDED_DATABASE}" = "true" ]; then
  DB_USER=$(get_opt database_user DATABASE_USER "evolution")
  DB_PASS=$(get_opt database_password DATABASE_PASSWORD "DbPass-8734ac91f2e6458bd09c")
  if ! [[ "${DB_USER}" =~ ^[A-Za-z_][A-Za-z0-9_-]*$ ]]; then
    bashio::exit.nok "database_user inválido: use apenas letras ASCII, números e '_' (sem espaços nem hífens)."
  fi
  DATABASE_PROVIDER="postgresql"
  ENC_USER=$(url_encode "${DB_USER}")
  ENC_PASS=$(url_encode "${DB_PASS}")
  # Keep database name "evolution" and schema "public" for compatibility with v2.3.x data.
  DATABASE_CONNECTION_URI="postgresql://${ENC_USER}:${ENC_PASS}@127.0.0.1:5432/evolution?schema=public"
  bashio::log.info "Banco de dados: PostgreSQL embutido (127.0.0.1:5432/evolution, schema public)."
else
  DATABASE_PROVIDER=$(get_opt database_provider DATABASE_PROVIDER "postgresql")
  DB_USER=""
  DB_PASS=""
  DATABASE_CONNECTION_URI=$(get_opt database_connection_uri DATABASE_CONNECTION_URI "" | tr -d '\r\n' | sed -e "s/^'//" -e "s/'$//" -e 's/^"//' -e 's/"$//')
  if [[ "${DATABASE_CONNECTION_URI}" != postgresql://* && "${DATABASE_CONNECTION_URI}" != mysql://* ]]; then
    bashio::exit.nok "embedded_database=false exige database_connection_uri válido começando com postgresql:// ou mysql://."
  fi
  bashio::log.info "Banco de dados: externo (${DATABASE_PROVIDER})."
fi

# -------------------------------------------------------------------------
# Redis cache configuration
# -------------------------------------------------------------------------
export EMBEDDED_REDIS CACHE_REDIS_ENABLED CACHE_REDIS_URI CACHE_LOCAL_ENABLED
EMBEDDED_REDIS="${embedded_redis}"
REDIS_URI_OPTION=$(get_opt redis_uri "" "")
if [ "${EMBEDDED_REDIS}" = "true" ]; then
  REDIS_URI="redis://127.0.0.1:6379/6"
  CACHE_REDIS_ENABLED="true"
  CACHE_LOCAL_ENABLED="false"
  CACHE_REDIS_URI="${REDIS_URI}"
  bashio::log.info "Cache: Redis embutido (127.0.0.1:6379)."
elif [ -n "${REDIS_URI_OPTION}" ]; then
  CACHE_REDIS_ENABLED="true"
  CACHE_LOCAL_ENABLED="false"
  CACHE_REDIS_URI="${REDIS_URI_OPTION}"
  bashio::log.info "Cache: Redis externo configure via redis_uri."
else
  CACHE_REDIS_ENABLED="false"
  CACHE_LOCAL_ENABLED="true"
  CACHE_REDIS_URI=""
  bashio::log.info "Cache: memória local do Node (Redis desativado)."
fi

# -------------------------------------------------------------------------
# Address URLs and base environment
# -------------------------------------------------------------------------
server_url=$(get_opt server_url SERVER_URL "")
if [ -z "${server_url}" ]; then
  # 127.0.0.1 does not work for external HTTP callbacks nor for HA Core, so find eth0 IP.
  ADDON_IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)
  server_url="http://${ADDON_IP:-localhost}:49152"
fi
server_url="${server_url%/}"

# Compose clean overlay for /evolution/.env. We keep /evolution free of static
# .env files so stale dotenv configs never override runtime settings.
put "TZ" "${timezone}"
put "DOCKER_ENV" "true"
put "SERVER_TYPE" "http"
put "SERVER_PORT" "49152"
put "SERVER_URL" "${server_url}"
put "DB_USER" "${DB_USER}"
put "DB_PASS" "${DB_PASS}"
put "EMBEDDED_DATABASE" "${EMBEDDED_DATABASE}"
put "EMBEDDED_REDIS" "${EMBEDDED_REDIS}"
put "DATABASE_PROVIDER" "${DATABASE_PROVIDER}"
put "DATABASE_CONNECTION_URI" "${DATABASE_CONNECTION_URI}"
put "DATABASE_SAVE_DATA_INSTANCE" "true"
put "AUTHENTICATION_API_KEY" "${api_key}"
put "AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES" "true"
put "CACHE_REDIS_ENABLED" "${CACHE_REDIS_ENABLED}"
put "CACHE_LOCAL_ENABLED" "${CACHE_LOCAL_ENABLED}"
put "CACHE_REDIS_URI" "${CACHE_REDIS_URI}"
put "LOG_LEVEL" "ERROR,WARN,DEBUG,INFO"
put "TELEMETRY_ENABLED" "false"
put "DATABASE_CONNECTION_CLIENT_NAME" "$(get_opt client_name "" "evolution_exchange")"

# -------------------------------------------------------------------------
# Apply custom_env last (user overrides), safely without eval
# -------------------------------------------------------------------------
custom_env=$(get_opt custom_env CUSTOM_ENV "")
if [ -n "${custom_env}" ]; then
  bashio::log.info "Aplicando variáveis de custom_env:"
  for token in ${custom_env}; do
    if [[ "${token}" == *=* ]]; then
      k="${token%%=*}"
      v="${token#*=}"
      if [[ "${k}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        printf 'export %q=%q\n' "${k}" "${v}" >> "${TMP_ENV}"
        # Avoid logging passwords/tokens casually via custom_env
        case "${k}" in *PASS*|*KEY*|*SECRET*|*TOKEN*) bashio::log.info "  - ${k}=***" ;; *) bashio::log.info "  - ${k}=${v}" ;; esac
      else
        bashio::log.warning "Nome de variável inválido em custom_env (ignorado): ${k}"
      fi
    else
      bashio::log.warning "Entrada inválida em custom_env (esperado CHAVE=VALOR): '${token}'"
    fi
  done
fi

mv "${TMP_ENV}" "${RUN_ENV_FILE}"
chmod 0600 "${RUN_ENV_FILE}"

# -------------------------------------------------------------------------
# Optional Home Assistant custom component auto-installation
# -------------------------------------------------------------------------
ha_integration=$(get_opt ha_integration HA_INTEGRATION "false")
if [ "${ha_integration}" = "true" ]; then
  TARGET_DIR="/homeassistant/custom_components/whatsapp"
  LEGACY_DIR="/homeassistant/custom_components/evolution_api"
  SRC_DIR="/usr/share/whatsapp-custom-component"

  mkdir -p /homeassistant/custom_components

  # Previous versions placed a domain "whatsapp" integration inside an
  # "evolution_api" folder, which Home Assistant refuses to load correctly.
  # Move it to an addon backup folder instead of deleting it.
  if [ -f "${LEGACY_DIR}/manifest.json" ]; then
    legacy_domain=$(jq -r '.domain // ""' "${LEGACY_DIR}/manifest.json" 2>/dev/null || true)
    if [ "${legacy_domain}" = "whatsapp" ]; then
      BACKUP_BASE="/data/legacy-custom-components"
      mkdir -p "${BACKUP_BASE}"
      dest="${BACKUP_BASE}/evolution_api.$(date +%s)"
      mv "${LEGACY_DIR}" "${dest}" || true
      bashio::log.warning "Integração antiga encontrada em ${LEGACY_DIR} — movida para backup em ${dest}."
    fi
  fi

  mkdir -p "${TARGET_DIR}"
  cp -rf "${SRC_DIR}/." "${TARGET_DIR}/"
  find "${TARGET_DIR}" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
  bashio::log.info "Integração WhatsApp instalada em ${TARGET_DIR}"
  bashio::log.info "Reinicie o Home Assistant se instalar/atualizar esta integração e configure-a em Dispositivos e Serviços."
fi

bashio::log.info "Configuração inicial concluída. URL do Manager/API (${server_url}/manager/)."
exit 0
