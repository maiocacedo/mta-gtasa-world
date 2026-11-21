# Glossário de Comandos e Mecânicas — GTA:SA Open World (MTA:SA 1.6.0)

Referência rápida para administração do servidor MTA:SA, ajuste de parâmetros em tempo real (`/gtasa`) e mecânicas cooperativas para jogadores.

---

## 1. Comandos Nativos do MTA:SA (Console do Servidor e Cliente F8)

> **Onde executar:**
> - **Console do Servidor:** terminal anexado ao container (`docker attach mta-gtasa-world`), sem barra `/` inicial.
> - **Cliente F8 / Chat:** pressione **F8** no jogo (console do cliente) ou digite no chat com `/` na frente (ex.: `/login`, `/debugscript 3`). Comandos administrativos exigem conta autenticada no grupo `Admin` em `config/acl.xml`.

| Comando | Sintaxe | Permissão / Onde | Descrição | Exemplo Prático |
| --- | --- | --- | --- | --- |
| `refresh` | `refresh` | Console / Admin (F8) | Recarrega lista de resources novos ou modificados em `resources/` | `refresh` |
| `refreshall` | `refreshall` | Console / Admin (F8) | Faz varredura completa e recarrega todos os resources e configs | `refreshall` |
| `start` | `start <resource>` | Console / Admin (F8) | Inicia um resource específico | `start gtasa_police` |
| `stop` | `stop <resource>` | Console / Admin (F8) | Para um resource específico em execução | `stop gtasa_traffic` |
| `restart` | `restart <resource>` | Console / Admin (F8) | Reinicia um resource após alterações de código | `restart gtasa_world` |
| `debugscript` | `debugscript <0\|1\|2\|3>` | Cliente (F8/Chat) / Admin | Exibe erros e avisos Lua na tela (`0`=desliga, `1`=erros, `2`=erros+avisos, `3`=tudo) | `debugscript 3` |
| `addaccount` | `addaccount <user> <pass>` | Console / Admin | Cria uma conta de usuário no servidor MTA | `addaccount alice senha123` |
| `/login` | `/login <user> <pass>` | Cliente (Chat/F8) / Todos | Autentica o jogador na conta criada para liberar direitos de ACL | `/login alice senha123` |
| `aclrequest` | `aclrequest <list\|allow\|deny> <res> [all\|right]` | Console / Admin | Lista, aprova ou nega solicitações de permissão ACL de resources | `aclrequest list gtasa_core` |
| `reloadacl` | `reloadacl` | Console / Admin | Recarrega as permissões e grupos de `config/acl.xml` sem reiniciar o servidor | `reloadacl` |
| `connect` | `connect <ip>[:porta]` | Cliente (F8) / Todos | Conecta diretamente ao servidor MTA via IP (ex.: IP `26.x.x.x` do Radmin VPN) | `connect 26.10.20.30:22003` |
| `performancebrowser` / `ipb` | `start performancebrowser` / `ipb` | Console / Admin | Ativa o profiler de CPU/memória Lua via web (`http://127.0.0.1:22005/performancebrowser/`) ou painel in-game (`ipb`) | `start performancebrowser` |
| `openports` | `openports` | Console | Testa conectividade das portas UDP/TCP (`22003`, `22005`, `22126`) | `openports` |
| `sinfo` | `sinfo` | Console / Admin | Exibe informações gerais do servidor (nome, portas, versão, jogadores) | `sinfo` |
| `status` | `status` | Console / Admin | Lista jogadores conectados, IP/serial, ping e versão do cliente | `status` |
| `shutdown` | `shutdown [motivo]` | Console / Admin | Encerra o servidor MTA:SA com segurança salvando estado | `shutdown Manutencao` |
| `whois` | `whois <nick>` | Console / Admin | Mostra IP, serial e conta vinculada de um jogador | `whois Alice` |
| `kick` | `kick <nick> [motivo]` | Console / Admin / Mod | Desconecta um jogador da sessão atual | `kick Bob AFK` |
| `ban` | `ban <nick> [motivo]` | Console / Admin / SuperMod | Bane um jogador da sessão por serial/IP | `ban Griefing` |

---

## 2. Comandos Administrativos e Tuning em Tempo Real (`/gtasa`)

Todos os subcomandos `/gtasa` exigem que o jogador esteja autenticado em uma conta pertencente ao grupo `Admin` ou possua o direito `general.adminpanel` na ACL. Todas as alterações em `set` têm efeito imediato sem reiniciar o servidor.

### 2.1 Subcomandos `/gtasa`

| Subcomando | Sintaxe | Descrição | Exemplo |
| --- | --- | --- | --- |
| `status` | `/gtasa status` | Exibe clusters espaciais ativos, uso de pools (`Vehicles: X/70`, `Peds: Y/100`) por categoria (`traffic`, `peds`, `police`) e origem do grafo de navegação (`file` ou `fallback`) | `/gtasa status` |
| `get` | `/gtasa get [param]` | Consulta o valor atual de um parâmetro específico ou lista todos os 9 parâmetros com suas faixas permitidas | `/gtasa get traffic_density` |
| `set` | `/gtasa set <param> <valor>` | Altera um parâmetro em tempo real, valida tipo/faixa e emite `gtasa:onConfigChanged` para todos os resources | `/gtasa set traffic_density 0.5` |
| `wanted` | `/gtasa wanted <jogador> <0-6>` | Ajusta manualmente o nível de procurado (estrelas) de um jogador (`0` limpa, `1` a `6` ativa polícia) | `/gtasa wanted Bob 4` |
| `weather` | `/gtasa weather <0-255>` | Altera imediatamente o ID do clima do mundo | `/gtasa weather 8` |
| `time` | `/gtasa time <hora> <minuto>` | Altera imediatamente o relógio do servidor (`0–23` e `0–59`) | `/gtasa time 22 30` |
| `givemoney` | `/gtasa givemoney <jogador> <valor>` | Ajusta o saldo em dinheiro de um jogador (aceita valores positivos ou negativos dentro do saldo) | `/gtasa givemoney Alice 5000` |
| `saveall` | `/gtasa saveall` | Força o salvamento imediato no banco SQLite de todos os jogadores conectados | `/gtasa saveall` |

### 2.2 Parâmetros Configuráveis ao Vivo (9 parâmetros)

Cada alteração feita via `/gtasa set <param> <valor>` é validada pelo schema de `gtasa_core` e propagada em tempo real pelo evento `gtasa:onConfigChanged(key, newValue)`:

| Parâmetro | Tipo | Faixa Permitida | Padrão | Efeito Imediato em Tempo Real |
| --- | --- | --- | --- | --- |
| `traffic_density` | `number` | `0.0` – `1.0` | `1.0` | Escala a cota alvo de veículos civis por cluster (até 35 veículos em `1.0`; `0.0` suspende novos spawns de tráfego) |
| `ped_density` | `number` | `0.0` – `1.0` | `1.0` | Escala a cota alvo de pedestres nas calçadas por cluster (até 35 peds em `1.0`; `0.0` suspende novos spawns) |
| `angry_ped_chance` | `number` | `0.0` – `1.0` | `0.35` | Probabilidade (`0%–100%`) de novos pedestres nascerem com temperamento `"angry"` (revidam socos ao serem agredidos) |
| `angry_driver_chance` | `number` | `0.0` – `1.0` | `0.30` | Probabilidade (`0%–100%`) de motoristas NPC reagirem com `"fight_melee"` ao sofrerem carjacking |
| `keep_weapons_on_wasted` | `boolean` | `true` / `false` | `false` | Define se o jogador mantém suas armas ao morrer (`Wasted`) ou se elas são removidas no hospital |
| `friendly_fire` | `boolean` | `true` / `false` | `true` | Habilita ou desabilita fogo amigo entre jogadores do time coop (`Coop`) e sincroniza imediatamente nos clientes |
| `enable_army_rhino` | `boolean` | `true` / `false` | `true` | Permite incluir tanques Rhino (modelo `432`) na força do Exército ao atingir `6★` de procurado |
| `minute_duration_ms` | `number` | `1000` – `60000` | `60000` | Duração de 1 minuto de jogo em milissegundos (ex.: `60000` = 1 min real; `2000` = ciclo dia/noite acelerado) |
| `robbery_cooldown_sec` | `number` | `30` – `1800` | `300` | Tempo de espera em segundos após um assalto antes que a mesma loja possa ser assaltada novamente |

---

## 3. Comandos e Mecânicas de Jogador (Coop)

### 3.1 Comandos do Jogador

| Comando / Tecla | Sintaxe | Onde usar | Descrição |
| --- | --- | --- | --- |
| `F1` ou `/menu` | `F1` / `/menu` | Qualquer lugar | Abre o **ModMenu Sandbox (`gtasa_freeroam`)** com mouse/teclado (Veículos, Jogador & Roupas CJ, Teleporte, Mundo & Polícia, Caos) |
| `LB + RB` (ou `L3 + R3` / `F2`) | Controle / `F2` | Qualquer lugar | Abre o **ModMenu Sandbox para Controle** (D-Pad/Analógico navega, `LB/RB` troca de aba, `A` confirma, `B` fecha) |
| `M` (ou `LB + Back` / `/mapa`) | `M` / `/mapa` | Qualquer lugar | Abre o **Mapa Interativo de San Andreas** com jogadores ao vivo; clique esquerdo ou `A` no controle teleporta levando o carro (`F11` abre o radar nativo do MTA) |
| `/salvar` | `/salvar` | Dentro de uma Safehouse | Salva manualmente posição, dinheiro, armas, vida, colete, skin e roupas do CJ no banco SQLite (`gtasa_core`) |
| `/ajuda` | `/ajuda` | Qualquer lugar | Exibe no chat um resumo rápido dos comandos e mecânicas cooperativas |

### 3.2 Mecânicas de Mundo Aberto Coop

- **Interiores Compartilhados (`dimension = 0`):**
  Todos os jogadores entram na mesma dimensão (`0`) nos interiores de **Ammu-Nation** (9 unidades em LS, SF, LV e Interior), **Lojas de Roupa** (Binco, Sub Urban, ProLaps, ZIP, Victim e Didier Sachs — customização de roupas para a skin `0` do CJ com persistência SQLite), restaurantes **Fast-Food** (Burger Shot, Cluckin' Bell, Well Stacked Pizza) e **Safehouses** (Grove Street, Doherty SF, Redsands LV), permitindo cooperação ou cobertura no mesmo ambiente. Menus de lojas também funcionam no controle (`D-Pad` navega, `A` compra/equipa, `B` fecha).
- **Assalto a Restaurantes vs. Assalto à Ammu-Nation:**
  - **Restaurantes:** entre com uma arma de fogo equipada e mire no atendente. O atendente levanta as mãos, a polícia é acionada com **`2★`** e o saque é concluído em **6 segundos** rendendo **`$250` a `$800`**. Sair da loja antes de completar cancela o pagamento; abater o atendente antes do fim libera saque reduzido (`$100`–`$250`).
  - **Ammu-Nation (Alto Risco):** mirar ou atirar no atendente coloca o vendedor armado em estado **`combat`** (ele revida com shotgun/pistola) e aciona a polícia com **`3★`**. Após neutralizar o atendente, aproxime-se do balcão dentro da janela de **20 segundos** para saquear **`$600` a `$1.500`** antes do cooldown da loja.
- **Pay 'n' Spray:**
  Dirija qualquer veículo civil até um marcador do Pay 'n' Spray (**`$100`**, cobrado do motorista). O veículo é reparado para **`1000`**, recebe nova pintura e **todos os ocupantes** do veículo têm as estrelas de procurado zeradas (`0★`). Veículos de emergência/polícia não são atendidos.
- **Mecânica de Cúmplice em Veículos:**
  - Ao entrar como passageiro em um veículo onde outro ocupante já está procurado, você recebe imediatamente o maior nível de estrelas do veículo (`Cúmplice`).
  - Se qualquer ocupante (motorista ou passageiro em drive-by) cometer um crime de dentro do carro, todos os ocupantes compartilham o novo nível de procurado.
  - Passar juntos pelo Pay 'n' Spray limpa as estrelas de todos os ocupantes; ao desembarcar, cada jogador passa a ter ciclo independente de escalada e fuga.
- **Busted & Wasted:**
  - **Busted:** se você tiver `>= 1★`, estiver a pé ou em veículo a `< 5 km/h` e um policial vivo mantiver linha de visão a `< 3.5 m` por **2,5 segundos** contínuos, você é preso (`Busted`), perde as armas, paga fiança de `estrelas × $100` (nunca deixando saldo negativo) e respawna na delegacia mais próxima.
  - **Wasted:** ao morrer, você paga taxa hospitalar de **`$100`** (limitada ao saldo disponível), perde as armas (salvo se `keep_weapons_on_wasted` estiver `true`) e respawna no hospital mais próximo.
- **NPCs Bravos que Revidam (`fight_melee`):**
  - Pedestres gerados com temperamento `"angry"` (padrão `35%`, ajustável via `angry_ped_chance`) revidam com socos ao sofrerem agressão não-fatal em vez de fugir.
  - Motoristas retirados do carro via carjacking têm chance configurável (`angry_driver_chance`, padrão `30%`) de perseguir o jogador no braço por até `30s` (ou `45m` de distância), além de gerar crime `carjacking` (`1★`).
