# Changelog — Evolution API Add-on

> ⚠️ **AVISO IMPORTANTE — NÃO ATUALIZE EM PRODUÇÃO!**
> A versão **`2.4.0-1`** é **experimental**, com reconstrução completa da arquitetura. **Não é recomendada para produção.** Se mesmo assim optar por atualizar, **faça um backup completo do Home Assistant (incluindo dados do add-on e configuração do HA) e guarde uma cópia fora do servidor antes**. O Supervisor está configurado com `stage: experimental` e `breaking_versions` para não atualizar automaticamente.

## 2.4.0-3

- **Compatibilidade multi-tenant com bases antigas (`clientName`):** o arquivo `.env` original oficial da Evolution fixa `DATABASE_CONNECTION_CLIENT_NAME=evolution_exchange`, gravando esse valor nas instâncias antigas. Sem esse `.env` o lFallback da imagem virava `'evolution'`, e o `fetchInstances`/`loadInstance` filtra agora por `clientName` ("WHERE clientName = ..."), escondendo instâncias antigas mesmo com banco importado.
  - Novo industrial conjunto `client_name` default `"evolution_exchange"` (igual oficial) exportada como `DATABASE_CONNECTION_CLIENT_NAME` sob `env.sh` (ainda overrideable via `custom_env`).
  - `database-setup` alinha linhas divergentes/NULL em `"Instance"."clientName"` para o `client_name` atual ativo para que instâncias antigas migradas e instâncias criadas no interim apareçam juntas. Executa todo boot (não depende do import legado/sentinel).
- Também corrige convenções de namespace para quem redefine `DATABASE_CONNECTION_CLIENT_NAME` em `custom_env` ou quiser mudar `client_name` manualmente nas Ajustes.

## 2.4.0-2

- **Migração one-shot automática de base antiga** (default servido pelo path `/homeassistant/addons_config/evolution-api`):
  - Puxa `migrate_legacy_data: true` (padrão) e `legacy_data_path` configuáveis. Procuram `<legacy_data_path>/postgresql/PG_VERSION` (PostgreSQL 17). Se já começou banco novo em `/data/postgresql`, ele é preservado em `/data/postgresql.before-import-<timestamp>` (não é apagado).
  - A pasta de origem legada não é movida nem apagada (fica de backup intocada).
  - Mescla arquivos antigos de `instances/` para `/data/instances/` via `rsync -a --ignore-existing` (preserva arquivos novos e copia subpastas inteiras sem falha do BusyBox `cp -n`).
  - Registra o sentinel `/data/.legacy-db-import-done` — reinícios futuros jamais repetem a importação.
- Corrigido **`database-setup.sh` para bases recém-migradas ou com mudança original de `database_user`**: antes de rodar migrations, transfere `OWNER` de cluster/tabelas/sequences/views do `public` para o usuário `DB_USER` configurado no banco (via socket Unix superuser `postgres`), resolvendo `must be owner of table` em `ALTER TABLE` do Prisma.
- Empacota `rsync` na imagem final.

## 2.4.0-1

Reconstrução completa do add-on ("do jeito certo"):

- **Evolution API atualizada para a versão 2.4.0** (commit oficial `43079e42`), compilada do código-fonte no estágio `builder` do Dockerfile.
- **Verificação de licença removida por design**, através do arquivo versionado `patches/remove-license.patch` aplicado durante o build.
- **Substituído `run.sh` monolítico por `s6-overlay` v3 + `bashio`** (`ghcr.io/hassio-addons/base:22.0.1`), com serviços supervisionados e dependências ordenadas (`addon-config` → `legacy-db-import` (quando aplicável) → `postgres-init` → `postgres`/`redis` → `database-setup` → `evolution-api`).
- **Backups seguros do PostgreSQL** via `backup: cold` (o add-on pausa por ~20-40s durante o snapshot do Home Assistant).
- **Novas opções amigáveis em `snake_case`** (`api_key`, `embedded_database`, `database_user`, `database_password`, `timezone`, `server_url`, `embedded_redis`, `redis_uri`, `custom_env`). Todas aceitam os nomes antigos com MAIÚSCULAS de forma automática.
- Porta interna fixa `49152`, exposta e configurável pela aba **Rede** do Add-on.
- **Integração `whatsapp` atualizada (`1.1.0`)**: agora possui `config_flow.py` para configurar pela interface gráfica do Home Assistant (`Configurações > Dispositivos e serviços`), funciona também com o bloco YAML legado, valida conexões e usa `aiohttp` sem bloquear o loop de eventos do HA.
- Corrigido local de instalação da integração: `custom_components/whatsapp` (antes instalava em pasta `evolution_api` com `domain: whatsapp`, causando conflito no Home Assistant).
- Tipos `password` na senha do banco e `api_key`; remoção do vazamento de variáveis de ambiente nos logs.
