# GTA:SA Open World Coop para MTA:SA 1.6.0

Recriação modular do mundo aberto do **GTA: San Andreas** para jogar em coop privado com amigos (1 a 16 jogadores) via **Radmin VPN**, construído em **Lua 5.1.5 procedural estrito** (`<oop>false</oop>`) com suíte automatizada de testes em Docker.

---

## Visão Geral e Arquitetura

O projeto é dividido em **6 resources desacoplados** sob `resources/[gtasa-world]/`, com lógica pura isolada em módulos `*_logic.lua` e adaptadores finos de engine em `s_main.lua` / `c_*.lua`:

| Resource | Prioridade | Dependências | Responsabilidade |
| --- | --- | --- | --- |
| `gtasa_core` | `30` | — | Orçamento centralizado de pools, clustering espacial (`200m`), regiões (`LS`/`SF`/`LV`/`COUNTRYSIDE`), persistência SQLite (`:/gtasa_world.db`), economia e comandos `/gtasa` / `/ajuda` |
| `gtasa_nav` | `20` | `gtasa_core` | Grafo de ruas e calçadas indexado em grid `24×24`, consultas por anel, A* limitado e fallback automático de Los Santos |
| `gtasa_world` | `10` | `gtasa_core` | Clima/relógio, interiores compartilhados (`dimension = 0`), Ammu-Nation, Fast-Food, Safehouses (`/salvar`), assaltos a lojas, Pay 'n' Spray, Wasted/Busted e veículos estacionados |
| `gtasa_traffic` | `10` | `gtasa_core`, `gtasa_nav` | Tráfego civil Syncer-aware (`80–160m` spawn / `>190m` despawn), promoção de veículos roubados e motoristas bravos (`fight_melee`) |
| `gtasa_peds` | `10` | `gtasa_core`, `gtasa_nav` | Pedestres nas calçadas, skins regionais, pânico por tiros/explosões e pedestres bravos que revidam socos |
| `gtasa_police` | `10` | `gtasa_core`, `gtasa_nav`, `gtasa_world` | Sistema de procurado `1–6★` (LSPD/SFPD/LVPD/Ranger → SWAT → FBI → Exército), regra de cúmplice em veículos, interceptação, Busted e decaimento por fuga |

### Limites da Engine e Orçamento de Pools

O cliente GTA:SA suporta no máximo **140 peds** e **110 veículos** streamed-in simultaneamente. Para evitar estouro de pool e manter margem para jogadores, lojistas e veículos estacionados:

- **Teto por cluster (raio 200m):** até **47 veículos NPC** (`35 traffic` + `12 police`, teto local 70) e **94 peds NPC** (`35 traffic` + `35 peds` + `24 police`, teto local 100).
- **Prioridade de pool:** civis usam prioridade `1`; polícia usa prioridade `10` e solicita evicção automática de entidades civis distantes (`gtasa:onPoolEvictRequest`) quando o cluster está lotado.
- **Syncer-aware:** o servidor é autoritativo sobre spawn, estado, crimes e dinheiro; apenas o jogador `isElementSyncer(ped)` executa controle local de direção/caminhada/combate sem spam de `setElementData`.

---

## Quickstart Passo a Passo

### 1. Extrair o grafo completo de navegação do GTA:SA (opcional, recomendado)

> **Nota:** Se você não rodar o extrator, o `gtasa_nav` ativa automaticamente o **grafo fallback de Los Santos** embutido (`resources/[gtasa-world]/gtasa_nav/server/s_fallback_graph.lua`), permitindo jogar imediatamente em Los Santos sem nenhum arquivo externo.

Para cobrir **toda San Andreas** (Los Santos, San Fierro, Las Venturas e interior/rodovias), execute o extrator Python em modo **somente leitura** apontando para sua instalação local do GTA:SA:

```powershell
python tools/extract_nodes.py --gta-dir "D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas" --output "resources/[gtasa-world]/gtasa_nav/assets/nav_graph.dat"
```

O arquivo gerado (`nav_graph.dat`) é lido apenas no servidor (0 MB extras baixados pelos clientes) e já está listado no `.gitignore`.

### 2. Subir o servidor MTA:SA com Docker

```powershell
docker compose up -d mta-server
```

Acompanhe os logs de inicialização para confirmar que os 6 resources subiram sem erros:

```powershell
docker logs -f mta-gtasa-world
```

### 3. Criar conta administrativa e configurar ACL

1. Anexe ao console interativo do servidor e crie sua conta:
   ```powershell
   docker attach mta-gtasa-world
   ```
   No console do MTA, digite:
   ```text
   addaccount seu_usuario sua_senha
   ```
   *(Para sair do `docker attach` sem desligar o servidor, pressione `Ctrl+P` seguido de `Ctrl+Q`.)*

2. Edite [config/acl.xml](config/acl.xml) e adicione `<object name="user.seu_usuario" />` dentro de `<group name="Admin">`:
   ```xml
   <group name="Admin">
       ...
       <object name="user.seu_usuario" />
   </group>
   ```
   No console do servidor, recarregue a ACL com `reloadacl` (ou reinicie o container `docker compose restart mta-server`).

3. Dentro do jogo (chat ou F8), faça login:
   ```text
   /login seu_usuario sua_senha
   ```
   A partir daí você terá acesso a `/gtasa ...`, `/debugscript 3` e comandos de gerenciamento (`refresh`, `restart`, etc.).

### 4. Jogar com amigos via Radmin VPN (Conexão Direta)

1. **Radmin VPN:** O host e todos os amigos devem criar/entrar na **mesma rede privada do Radmin VPN**.
2. **Liberar portas no Firewall do Windows (Host):**
   Abra um PowerShell **como Administrador** e libere as 3 portas do MTA:SA (`22003/udp` jogo, `22005/tcp` HTTP download, `22126/udp` ASE/LAN):
   ```powershell
   New-NetFirewallRule -DisplayName "MTA-SA Game UDP 22003" -Direction Inbound -Protocol UDP -LocalPort 22003 -Action Allow
   New-NetFirewallRule -DisplayName "MTA-SA HTTP TCP 22005" -Direction Inbound -Protocol TCP -LocalPort 22005 -Action Allow
   New-NetFirewallRule -DisplayName "MTA-SA Browse UDP 22126" -Direction Inbound -Protocol UDP -LocalPort 22126 -Action Allow
   ```
   > **Nota de segurança:** Como o `docker-compose.yml` expõe as portas em `0.0.0.0`, recomenda-se definir uma senha em `<password>` no arquivo [config/mtaserver.conf](config/mtaserver.conf) ou restringir as regras de firewall acima especificamente ao `-InterfaceAlias "Radmin VPN"` / faixa de IP da VPN.
3. **Conectar:**
   No cliente MTA:SA 1.6.0, vá em **Conexão Direta** (ou pressione **F8** → `connect <IP-do-Host-no-Radmin>:22003`) usando o IP `26.x.x.x` exibido no Radmin VPN do host.

---

## Testes e Validação Local

Execute toda a suíte de validação (sintaxe Lua 5.1.5, testes unitários e E2E cross-resource, validador de `meta.xml` e testes Python):

```powershell
# 1. Sintaxe Lua 5.1.5 (luac5.1 -p) + Suíte completa Lua 5.1.5 (unitários + integração E2E)
docker compose --profile test run --rm lua-test sh -c "find resources tests -name '*.lua' -print0 | xargs -0 -n1 luac5.1 -p && lua5.1 tests/run_tests.lua"

# 2. Validação estrita dos manifestos meta.xml e exports
python tools/validate_meta.py

# 3. Testes unitários Python (validate_meta + extract_nodes)
python -m unittest discover -s tests/python -v
```

---

## Referência de Comandos e Mecânicas

Consulte o glossário completo em [docs/COMMANDS.md](docs/COMMANDS.md) para ver:
- Comandos nativos do console/F8 (`refresh`, `restart`, `debugscript`, `performancebrowser`/`ipb`, `openports`, `aclrequest`, etc.)
- Todos os subcomandos `/gtasa` e a tabela dos 9 parâmetros configuráveis ao vivo
- Mecânicas cooperativas (`/salvar`, assaltos a restaurantes vs. Ammu-Nation, Pay 'n' Spray, cúmplices em veículos, Busted/Wasted e NPCs bravos)
