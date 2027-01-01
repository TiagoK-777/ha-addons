# Changelog — Evolution API Add-on

> ⚠️ **AVISO IMPORTANTE — NÃO ATUALIZE EM PRODUÇÃO!**
> A versão **`2.4.0-1`** é **experimental**, com reconstrução completa da arquitetura. **Não é recomendada para produção.** Se mesmo assim optar por atualizar, **faça um backup completo do Home Assistant (incluindo dados do add-on e configuração do HA) e guarde uma cópia fora do servidor antes**. O Supervisor está configurado com `stage: experimental` e `breaking_versions` para não atualizar automaticamente.

## 2.4.0-1

Reconstrução completa do add-on ("do jeito certo"):

- **Evolution API atualizada para a versão 2.4.0** (commit oficial `43079e42`), compilada do código-fonte no estágio `builder` do Dockerfile.
- **Verificação de licença removida por design**, através do arquivo versionado `patches/remove-license.patch` aplicado durante o build.
- **Substituído `run.sh` monolítico por `s6-overlay` v3 + `bashio`** (`ghcr.io/hassio-addons/base:22.0.1`), com serviços supervisionados e dependências ordenadas (`addon-config` → `postgres-init` → `postgres`/`redis` → `database-setup` → `evolution-api`).
- **Backups seguros do PostgreSQL** via `backup: cold` (o add-on pausa por ~20-40s durante o snapshot do Home Assistant).
- **Novas opções amigáveis em `snake_case`** (`api_key`, `embedded_database`, `database_user`, `database_password`, `timezone`, `server_url`, `embedded_redis`, `redis_uri`, `custom_env`). Todas aceitam os nomes antigos com MAIÚSCULAS de forma automática.
- Porta interna fixa `49152`, exposta e configurável pela aba **Rede** do Add-on.
- **Integração `whatsapp` atualizada (`1.1.0`)**: agora possui `config_flow.py` para configurar pela interface gráfica do Home Assistant (`Configurações > Dispositivos e serviços`), funciona também com o bloco YAML legado, valida conexões e usa `aiohttp` sem bloquear o loop de eventos do HA.
- Corrigido local de instalação da integração: `custom_components/whatsapp` (antes instalava em pasta `evolution_api` com `domain: whatsapp`, causando conflito no Home Assistant).
- Tipos `password` na senha do banco e `api_key`; remoção do vazamento de variáveis de ambiente nos logs.
