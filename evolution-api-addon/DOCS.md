## 📦 Guia do Add-on Evolution API

> [!CAUTION]
> **⚠️ NÃO ATUALIZE EM PRODUÇÃO SEM BACKUP — ESTA VERSÃO É EXPERIMENTAL.**
> Se você já tem um add-on deste repositório rodando envios/recebimentos de WhatsApp em uso crítico ou comercial, **não clique em "Atualizar" só por atualizar**.
> Antes de qualquer atualização manual consciente:
> - **Faça um BACKUP COMPLETO do Home Assistant** em **Configurações → Sistema → Backups**: use a opção de **backup completo**, incluindo a configuração do HA **e os dados dos Add-ons** (principalmente os dados de `Evolution API`, onde ficam PostgreSQL e sessões).
> - **Confira que o backup terminou com sucesso e baixe o arquivo** para o seu computador / NAS / outro local. Guardar apenas no disco do HA não protege em caso de falha de disco ou reinstalação.
> - Guarde ciência de que o **QR Code pode pedir novo emparelhamento** em alguns casos de sessão corrompida (WhatsApp → Configurações → Aparelhos conectados).
> - Se estava usando o antigo `custom_component` empacotado pelo add-on, lembre que o **Código do HA é tocado** (`custom_components/whatsapp`), e uma reversão exige restaurar também o backup da configuração do HA.

### 0. Por que há bloqueios contra atualização silenciosa

- `stage: experimental` e `breaking_versions: ["2.4.0-1"]` em `config.yaml` impedem que a atualização automática do Supervisor cruze essa versão sem intervenção direta sua. A ideia é te obrigar a ler o aviso e fazer backup antes.

### 1. Primeiros passos

Após instalar e iniciar o add-on, aguarde ~40 segundos na primeira inicialização (o PostgreSQL e as migrations são inicializados automaticamente). A aplicação estará disponível em:

- **API e Manager:** `http://IP_DO_HOME_ASSISTANT:49152` (ou `http://homeassistant` se o navegador estiver na mesma LAN local — neste caso o botão **Open Web UI** da página do add-on abre direto `/manager/`).
- No painel do Manager, informe **a URL base** e a **`api_key`** configurada nos **Ajustes** do add-on (o valor padrão nos options é `EvoKey-...`, **troque para uma senha forte!**).

> A autenticação da API (`header: apikey`) continua funcionando normalmente. A remoção da licença **não** desativa a senha da sua própria API. Para enviar mensagens via REST de outro dispositivo na rede, informe a porta `49152` (liberada via `ports`).

---

### 2. Opções de configuração (`Ajustes`)

| Opção | Tipo | Padrão | Descrição |
|---|---|---|---|
| `timezone` | string | `America/Sao_Paulo` | Fuso horário usado nos logs e na Evolution API. |
| `api_key` | password | `EvoKey-...` | Chave global exigida no header `apikey` da Evolution API (mínimo 8 caracteres). **Altere!** |
| `embedded_database` | bool | `true` | Quando `true`, roda PostgreSQL 17 embutido numerado em `/data/postgresql`. |
| `database_user` | string | `evolution` | Usuário do PostgreSQL embutido (letras, números, `_`, sem espaços hífens). |
| `database_password` | password | `DbPass-...` | Senha do usuário PostgreSQL embutido (mínimo 8 caracteres). **Altere!** |
| `database_provider` | `postgresql` ou `mysql` | `postgresql` | Usado **somente** quando `embedded_database` é `false`. |
| `database_connection_uri` | string | vazio | Obrigatório **somente** quando `embedded_database` é `false`. Ex: `postgresql://user:senha@192.168.1.50:5432/evolution?schema=public`. Caracteres especiais da senha precisam estar encoded na URI. |
| `embedded_redis` | bool | `true` | Roda Redis embutido para cache (`/data/redis`). Se `false`, ver `redis_uri`. |
| `redis_uri` | string | vazio | URI de um Redis externo (`redis://host:6379/0`). Se `embedded_redis` for `false` e `redis_uri` estiver vazio, o add-on usa cache em memória local do Node. |
| `server_url` | string | vazio | URL pública/rede base da API (ex: `http://192.168.1.78:49152` ou domínio `https://evo.meudominio.com`). Importante para links que a API devolve (QR, webhooks estáticos). Se vazio, detecta automaticamente o IP interno do container. |
| `ha_integration` | bool | `false` | Se `true`, instala/atualiza automaticamente a integração `whatsapp` dentro de `/config/custom_components/whatsapp` do seu Home Assistant. Reinicie o **Home Assistant Core** após habilitar. |
| `custom_env` | string | vazio | Variáveis extras da Evolution (`CHAVE=VALOR` separados por **espaço**, sem espaços dentro dos valores). Veja exemplos abaixo. |

> **Por segurança**, PostgreSQL e Redis não têm porta mapeada para fora do container. Só o próprio add-on (e quem estiver executando comandos dentro dele) consegue acessá-los.
> **Map de configuração (`/homeassistant`)**: o add-on monta a pasta de configuração do Home Assistant para conseguir instalar a `custom_component` em `custom_components/whatsapp` quando `ha_integration: true` (leitura/escrita apenas usada pelo script de instalação). Se não quiser esse acesso, desative `ha_integration`, ou edite o `map` do add-on no modo desenvolvedor.

---

### 3. Persistência, versões antigas e Backups

- **Os dados ficam em `/data`** do próprio add-on:
  - `/data/postgresql`: dados do PostgreSQL 17 (compatível com dados antigos do addon 2.3.x).
  - `/data/instances`: sessões/arquivos de instância (`/evolution/instances` aponta para cá).
  - `/data/redis`: dumps de cache do Redis.
- **Atualizando de `v2.3.8-1`:** o Supervisor descarta opções de `options.json` que não existem mais no schema novo (por exemplo `AUTHENTICATION_API_KEY`). Então a `api_key` global volta à default do `config.yaml` até você alterá-la nos **Ajustes**.
- **Migração one-shot de banco antigo em `addons_config/evolution-api` (`migrate_legacy_data: true` por padrão):**
  - Se existir `/homeassistant/addons_config/evolution-api/postgresql/PG_VERSION` (PostgreSQL 17) e ainda não houver o marcador `/data/.legacy-db-import-done`, o primeiro boot anterior à criação do Postgres faz: move `/data/postgresql` atual para `/data/postgresql.before-import-<timestamp>`, copia o cluster legado para `/data/postgresql` (não apaga nem move os arquivos de origem), mescla `instances` com `rsync -a --ignore-existing` e sincroniza `OWNER` do schema `public` para o `database_user` configurado antes do Prisma rodar as migrations.
  - Reinícios subsequentes leem o marcador (`sentinel`) e repetem zero vezes. Para desativar a lógica completamente basta colocar `migrate_legacy_data: false` nos Ajustes.
- **Backups (`backup: cold`)**: durante um snapshot do Home Assistant, o Supervisor **para este add-on**, salva `/data` de forma consistente e sobe novamente. Não é mais usada a pasta antiga `/config/addons_config/evolution-api` (essa ACL/mount legado foi substituído pelo padrão `/data` do addon).

---

### 4. Conectar à IA / Automações do Home Assistant

#### 4.1 Pela integração custom `whatsapp` (recomendado para serviços prontos no HA)

1. Habilite `ha_integration: true` nas Ajustes do add-on, salve e reinicie o add-on.
2. **Reinicie o Home Assistant Core** (`Configurações > Sistema > ⋮ > Reiniciar`).
3. Vá em **Configurações > Dispositivos e serviços > + Adicionar núcleo/integração** e procure por **WhatsApp** (ou `Evolution API WhatsApp`).
4. Preencha o Host com um endereço que o **Home Assistant Core** consiga acessar! Se o Core está na mesma máquina / rede Docker do Supervisor, use:
   - O IP interno indicado no log do add-on (`SERVER_URL = http://172.30.xx.xx:49152`), **ou**
   - O IP da máquina host (`http://192.168.x.x:49152`).
5. A integração testa a conexão na hora e cria três ações prontas para automações (em **Ferramentas de Desenvolvedor > Ações**):
   - `whatsapp.send_message` → envia texto (`to`, `message`)
   - `whatsapp.send_media` → envia mídia (`to`, `media`, `mediatype`, `mimetype`, `caption`)
   - `whatsapp.send_audio` → envia nota de voz (`to`, `audio`)

Exemplo de ação em automação:
```yaml
action: whatsapp.send_message
data:
  to: "5511999999999@s.whatsapp.net"
  message: "Sensor da garagem aberto há 10 minutos"
```
> As três também aceitam `clientId` (instância diferente) ou `apikey` específicos por chamada.

**Modo YAML clássico** (opcional, se preferir editar o arquivo): alternativamente à instalação via UI, adicione no `configuration.yaml`:
```yaml
whatsapp:
  host: "http://172.30.x.x:49152"  # Use um IP que o Home Assistant consiga alcançar diretamente
  api_key: "sua-api-key-aqui"
  clientId: "nome_da_sua_instancia"
```
(Se usar YAML, ative antes `ha_integration: true` e reinicie o HA para que os arquivos Python existam em `/config/custom_components/whatsapp`.)

#### 4.2 Via `rest_command` (sem custom integration ou para integrar com outros endpoints da API)

Exemplo para `configuration.yaml` (ou em arquivo incluído `rest_command: !include rest_commands.yaml`):
```yaml
rest_command:
  whatsapp_enviar_texto:
    url: "http://IP_ACESSIVEL:49152/message/sendText/minha-instancia"
    method: POST
    headers:
      apikey: "sua-api-key-aqui"
      Content-Type: "application/json"
    payload: '{"number": "{{ numero }}", "text": "{{ texto }}", "linkPreview": true}'
```

#### 4.3 Usando o seu Node-RED / n8n

- O teste de integração continua compatível com fluxos legados salvos neste repositório: [exemplo_node-red.json](https://github.com/TiagoK-777/ha-addons/blob/main/documentos/exemplos/evolution-api/exemplo_node-red.json).
- n8n: pacote `n8n-nodes-evolution-api` (configure o host com o Ip do host:porta).

---

### 5. `custom_env` — personalizações avançadas

Coloque pares `CHAVE=VALOR` sem espaços no valor, separados por espaço na string única. Exemplos:

Desativar salvar histórico de mensagens e limitar dias de consulta "on WhatsApp":
```
DATABASE_SAVE_DATA_HISTORIC=false DATABASE_SAVE_IS_ON_WHATSAPP_DAYS=1
```
Forçar versão do WhatsApp Web (quando necessário — veja número em WhatsApp Web > Configurações > Ajuda):
```
CONFIG_SESSION_PHONE_VERSION=2.3000.1023249347
```

> Revise outras envs na referência oficial: https://github.com/evolution-foundation/evolution-api/blob/2.4.0/.env.example

---

### 6. Solução de Problemas

- **API não inicia:** abra a aba **Log**. Se o erro citar `database_connection_uri`, confira se `embedded_database: false` exige uma URI válida começando com `postgresql://` ou `mysql://`.
- **O Manager abre a tela de login, mas fica carregando dados:** confira se em `server_url` ou no campo da tela de login você informou uma URL que o **navegador que abriu o Manager** também consegue acessar (ex: `http://IP_DO_HOST:49152`, e não somente `172.30.x.x` que só existe na rede interna do Docker/supervisor).

### 7. Publicando / Testando este pacote

Com `image: "ghcr.io/tiagok-777/evolution-api-addon"`, o Supervisor baixa a imagem pronta daquele registry com o tag `version`. O workflow `.github/workflows/docker-evolution-api-addon.yml` publica no GHCR automaticamente ao fazer push para a branch `main` com mudanças em `evolution-api-addon/` (rodando também checagem de scripts Bash e compilação Python antes de publicar).

Para uma versão manual local do Docker esta imagem gerada no diretório já se chama `evolution-api-addon:2.4.0-1`, gerada durante o teste originário.

Contribuições são bem-vindas em: https://github.com/TiagoK-777/ha-addons
