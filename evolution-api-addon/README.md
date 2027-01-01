# Evolution API 2.4.0 para Home Assistant

> [!CAUTION]
> ## ⚠️ NÃO ATUALIZE ESTE ADD-ON EM PRODUÇÃO!
> **Esta versão é experimental / de testes — não é recomendada para ambientes em produção com automações que não podem parar.**
>
> **Se você realmente decidir atualizar por conta e risco:**
> 1. **Faça um backup completo do Home Assistant ANTES** (ex.: **Configurações → Sistema → Backups → Fazer backup completo**, incluindo **dados dos add-ons** deste add-on e da configuração do HA).
> 2. **Baixe e guarde uma cópia do backup fora da máquina do HA** (se der errado e precisar restaurar do zero, você precisa do arquivo em outro lugar).
> 3. **Teste preferencialmente num ambiente separado / instância não produtiva** ou aceite o risco de parada de WhatsApp, recriação do banco ou reconfiguração manual das opções.

Add-on completo para rodar a **Evolution API 2.4.0** dentro do Home Assistant OS / Supervised.

## Destaques desta reconstrução

- **Base oficial Home Assistant Community Apps (`s6-overlay` + `bashio`)**: supervisão real de processos, reinício automático se qualquer serviço travar e encerramento limpo no sinal do Supervisor (nada de script manual com armadilhas `trap`/`wait -n`).
- **Três processos bem separados sob supervisão do `s6`**: PostgreSQL 17, Redis 8 e Node.js, além de `oneshots` ordenados para init, criação do banco e migrations Prisma.
- **Versão 2.4.0 sem exigência de licença**: o Dockerfile pega o commit exato da tag `2.4.0` oficial e aplica um patch que remove o middleware de gate e o cliente de licenciamento (`LICENSE_REQUIRED`). A API serve as rotas imediatamente e `/license/status` informa `{ "status": "active" }`.
- **Zero configuração de URLs cruzadas de banco**: no modo embutido, a URI do PostgreSQL é montada automaticamente com URL-encoding seguro da senha (nunca mais "mudei a senha e quebrou o banco").
- **Backups consistentes (`backup: cold`)**: o Supervisor para o add-on antes de coletar os arquivos de `/data`, garantindo que o diretório do PostgreSQL não seja copiado com WAL aberto.
- **Segurança nos logs e na UI**: senha do banco e `api_key` usam tipo `password` no `config.yaml` (ocultados no painel e no Supervisor) e nenhuma variável é despejada no log. PostgreSQL e Redis só escutam em `127.0.0.1` (não expõem portas no host).
- **Custom do WhatsApp corrigida**: integração `whatsapp` com `config_flow` funcional (pela interface do HA, sem precisar editar `configuration.yaml`), cliente `aiohttp` assíncrono e instalação opcional automática em `/homeassistant/custom_components/whatsapp`.
- **Compatibilidade estrutural para quem vinha da versão 2.3.8-1** (REVEJA O AVISO ACIMA ANTES): mesmo `slug` (`evolutionapi`), mesmo diretório salvo do Postgres (`/data/postgresql`, PostgreSQL 17) e banco `evolution`/`schema=public`. Variáveis antigas em MAIÚSCULAS são lidas como fallback.

Veja o guia completo em [DOCS.md](./DOCS.md).
