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
| `get` | `/gtasa get [param]` | Consulta o valor atual de um parâmetro específico ou lista todos os 12 parâmetros com suas faixas permitidas | `/gtasa get traffic_density` |
| `set` | `/gtasa set <param> <valor>` | Altera um parâmetro em tempo real, valida tipo/faixa e emite `gtasa:onConfigChanged` para todos os resources | `/gtasa set traffic_density 0.5` |
| `wanted` | `/gtasa wanted <jogador> <0-6>` | Ajusta manualmente o nível de procurado (estrelas) de um jogador (`0` limpa, `1` a `6` ativa polícia) | `/gtasa wanted Bob 4` |
| `weather` | `/gtasa weather <0-255>` | Altera imediatamente o ID do clima do mundo | `/gtasa weather 8` |
| `time` | `/gtasa time <hora> <minuto>` | Altera imediatamente o relógio do servidor (`0–23` e `0–59`) | `/gtasa time 22 30` |
| `givemoney` | `/gtasa givemoney <jogador> <valor>` | Ajusta o saldo em dinheiro de um jogador (aceita valores positivos ou negativos dentro do saldo) | `/gtasa givemoney Alice 5000` |
| `saveall` | `/gtasa saveall` | Força o salvamento imediato no banco SQLite de todos os jogadores conectados | `/gtasa saveall` |

### 2.2 Parâmetros Configuráveis ao Vivo (12 parâmetros)

Cada alteração feita via `/gtasa set <param> <valor>` é validada pelo schema de `gtasa_core` e propagada em tempo real pelo evento `gtasa:onConfigChanged(key, newValue)`:

| Parâmetro | Tipo | Faixa Permitida | Padrão | Efeito Imediato em Tempo Real |
| --- | --- | --- | --- | --- |
| `traffic_density` | `number` | `0.0` – `1.0` | `1.0` | Escala a cota alvo de veículos civis por cluster (até 35 veículos em `1.0`; `0.0` suspende novos spawns de tráfego) |
| `ped_density` | `number` | `0.0` – `1.0` | `1.0` | Escala a cota alvo de pedestres nas calçadas por cluster (até 35 peds em `1.0`; `0.0` suspende novos spawns) |
| `angry_ped_chance` | `number` | `0.0` – `1.0` | `0.35` | Probabilidade (`0%–100%`) de novos pedestres nascerem com temperamento `"angry"` (revidam socos ao serem agredidos) |
| `armed_ped_chance` | `number` | `0.0` – `1.0` | `0.12` | Probabilidade (`0%–100%`) de novos pedestres civis nascerem armados (arma oculta que sacam ao sofrerem agressão ou atropelamento) |
| `angry_driver_chance` | `number` | `0.0` – `1.0` | `0.30` | Probabilidade (`0%–100%`) de motoristas NPC reagirem com `"fight_melee"` ao sofrerem carjacking |
| `keep_weapons_on_wasted` | `boolean` | `true` / `false` | `false` | Define se o jogador mantém suas armas ao morrer (`Wasted`) ou se elas são removidas no hospital |
| `friendly_fire` | `boolean` | `true` / `false` | `true` | Habilita ou desabilita fogo amigo entre jogadores do time coop (`Coop`) e sincroniza imediatamente nos clientes |
| `enable_army_rhino` | `boolean` | `true` / `false` | `true` | Permite incluir tanques Rhino (modelo `432`) na força do Exército ao atingir `6★` de procurado |
| `minute_duration_ms` | `number` | `1000` – `60000` | `60000` | Duração de 1 minuto de jogo em milissegundos (ex.: `60000` = 1 min real; `2000` = ciclo dia/noite acelerado) |
| `robbery_cooldown_sec` | `number` | `30` – `1800` | `300` | Tempo de espera em segundos após um assalto antes que a mesma loja possa ser assaltada novamente |
| `ragdoll_knockback` | `boolean` | `true` / `false` | `true` | Liga/desliga o impulso físico em mortes de NPCs que o servidor confirma como causadas por shotgun, explosão ou headshot de alto calibre (também alternável no ModMenu) |
| `police_radar_cones` | `boolean` | `true` / `false` | `true` | Exibe ou oculta os cones de visão (`120°`) das unidades policiais no radar nativo e no mapa `M` (também alternável em `Caos / Extras` do ModMenu) |

---

## 3. Comandos e Mecânicas de Jogador (Coop)

> Para a tabela completa de atalhos de **Teclado/Mouse e Controle Xbox (`LB+RB`, Mapa, Drive-By, 1ª Pessoa, Lojas e Superman)**, consulte [`docs/KEYBINDINGS.md`](KEYBINDINGS.md).

### 3.1 Comandos do Jogador

| Comando / Tecla | Sintaxe | Onde usar | Descrição |
| --- | --- | --- | --- |
| `F1` ou `/menu` | `F1` / `/menu` | Qualquer lugar | Abre o **ModMenu Sandbox (`gtasa_freeroam`)**: Veículos & Oficina (Cores RGB, Rodas, Nitro/Hidráulica, Paintjobs, Placa, Farol/Motor/Trancar), Jogador (311 Skins com filtro + Roupas CJ + 20 Stats & Presets), Teleporte (inclui 3 Parques Stunt), Mundo & Polícia e Caos / Extras (Superman, 1ª Pessoa, Física Knockback, Cones Policiais no Radar, Gravidade) |
| `LB + RB` (ou `L3 + R3` / `F2`) | Controle / `F2` | Qualquer lugar | Abre o **ModMenu Sandbox para Controle** (7 abas incluindo **Oficina** e **Stats**; D-Pad/Analógico navega, `LB/RB` troca de aba, `A` confirma, `B` fecha) |
| `M` (ou `LB + Back` / `/mapa`) | `M` / `/mapa` | Qualquer lugar | Abre o **Mapa de Localização + GPS** com 53 POIs (8 categorias filtráveis), jogadores ao vivo e espelho tático da polícia (blips piscando, Zona de Busca e cones de visão). **Não teleporta ao clicar**; clique esquerdo ou `A` no controle marca um **Waypoint GPS** (bandeira quadriculada, removida ao chegar a `< 20m`) mantendo o veículo controlável (`F11` abre o radar nativo do MTA) |
| `F3` ou `/fp` | `F3` / `/fp` | A pé ou em veículo | Alterna a câmera em 1ª pessoa. A pé, mirar ou atirar mantém a 1ª pessoa com zoom suave (`72° → 54°`), personagem alinhado ao yaw da câmera e reticle projetado no ponto real de impacto (fallback central); armas com luneta (Sniper, RPG, HS Rocket, Câmera) usam a câmera óptica nativa. Em carros/caminhões, eleva e avança a câmera sobre o painel/capô (motos usam offset menor) com FOV dinâmico (`78° → 100°`) e motion blur por velocidade; no Drive-By, usa a câmera nativa de para-choque (modo 0). |
| `X` (teclado) / `Botão Direito` / `LB` (toque curto no controle) | Teclado / Mouse / Controle | Dentro de veículo | Ativa/desativa o **Drive-By** (motorista e passageiros). Troque de arma com `Q`/`E`, `Scroll` do mouse (sem alterar a rádio) ou `D-Pad Esq/Dir`. *Nota:* a tecla `X` é do **teclado** (não o botão `X`/`joy3` do controle Xbox; no controle, use toque curto em `LB`/`joy5`) |
| `/superman` (ou botão no `F1`/`LB+RB`) | `/superman` | Exterior (`int 0`), a pé | Ativa/desativa o **Modo Voar Superman** (pouso suave sem afetar a gravidade dos NPCs no coop; opção de duplo-pulo no ar desligada por padrão no menu) |
| `/salvar` | `/salvar` | Dentro de uma Safehouse | Salva manualmente posição, dinheiro, armas, vida, colete, skin, roupas do CJ e os 20 stats no banco SQLite (`gtasa_core`) |
| `/ajuda` | `/ajuda` | Qualquer lugar | Exibe no chat um resumo rápido dos comandos e mecânicas cooperativas |

### 3.2 Mecânicas de Mundo Aberto Coop

- **Interiores Compartilhados (`dimension = 0`):**
  Todos os jogadores entram na mesma dimensão (`0`) nos interiores de **Ammu-Nation** (9 unidades em LS, SF, LV e Interior), **Lojas de Roupa** (Binco, Sub Urban, ProLaps, ZIP, Victim e Didier Sachs — customização de roupas para a skin `0` do CJ com persistência SQLite), restaurantes **Fast-Food** (Burger Shot, Cluckin' Bell, Well Stacked Pizza) e **Safehouses** (Grove Street, Doherty SF, Redsands LV), permitindo cooperação ou cobertura no mesmo ambiente. Menus de lojas também funcionam no controle (`D-Pad` navega, `A` compra/equipa, `B` fecha).
- **Assalto a Restaurantes vs. Assalto à Ammu-Nation:**
  - **Restaurantes:** entre com uma arma de fogo equipada e mire no atendente. O atendente congela com as mãos para o alto (`SHP_HandsUp_Scr`) e dispara grito 3D sincronizado na sala, a polícia é acionada com **`2★`** e o saque é concluído em **6 segundos** rendendo **`$250` a `$800`**. Sair da loja antes de completar cancela o pagamento e libera a animação; abater o atendente antes do fim libera saque reduzido (`$100`–`$250`).
  - **Ammu-Nation (Alto Risco):** mirar ou atirar no atendente coloca o vendedor armado em estado **`combat`** (ele revida com shotgun/pistola) e aciona a polícia com **`3★`**. Após neutralizar o atendente, aproxime-se do balcão dentro da janela de **20 segundos** para saquear **`$600` a `$1.500`** antes do cooldown da loja.
- **Pay 'n' Spray:**
  Dirija qualquer veículo civil até um marcador do Pay 'n' Spray (**`$100`**, cobrado do motorista). O veículo é reparado para **`1000`**, recebe nova pintura e **todos os ocupantes** do veículo têm as estrelas de procurado zeradas (`0★`). Veículos de emergência/polícia não são atendidos.
- **Mecânica de Cúmplice em Veículos:**
  - Ao entrar como passageiro em um veículo onde outro ocupante já está procurado, você recebe imediatamente o maior nível de estrelas do veículo (`Cúmplice`).
  - Se qualquer ocupante (motorista ou passageiro em drive-by) cometer um crime de dentro do carro, todos os ocupantes compartilham o novo nível de procurado.
  - Passar juntos pelo Pay 'n' Spray limpa as estrelas de todos os ocupantes; ao desembarcar, cada jogador passa a ter ciclo independente de escalada e fuga.
- **Polícia Agressiva & Despiste (sem Busted):**
  - **Curva oficial `maxVehicles` por cluster:** `1★: 2`, `2★: 3`, `3★: 4`, `4★: 5` (SWAT Enforcer + viatura regional), `5★: 6` (FBI Rancher), `6★: 7` (Exército: Patriot/Barracks e tanque **Rhino `432`** quando `enable_army_rhino` está `true`).
  - **Fases estilo GTA IV por jogador:**
    - **`ACTIVE_PURSUIT`:** ativada sob detecção confirmada ou ao subir estrelas (com **carência de `10s`** antes de cair para busca). Reforços nascem no anel `90m–170m` (preferencialmente fora do cone frontal `< 140m`) e despawnam acima de `300m` de todos os jogadores.
    - **`SEARCH`:** iniciada após `> 3s` sem detecção (passada a carência de `10s`). Trava uma **Zona de Busca** circular no último ponto conhecido (**LKP**) com raio de **`220–450m`** (`1★: 220m`, `2★: 260m`, `3★: 320m`, `4★: 380m`, `5★: 420m`, `6★: 450m`) e timeout de varredura (`25–45s`). A polícia extrapola a velocidade do LKP (`LKV × 2.5s`, máx. `45m`), faz varredura distribuída entre nós de estrada não visitados (`> 40m` entre unidades, renovando ao chegar a `< 22m`) e spawna reforços **na borda** da Zona de Busca (`0.75×R` a `1.15×R`, sempre `110–250m` dos jogadores para nascer dentro do `ped_syncer_distance = 260m`, cota `max(2, ceil(maxVehicles × 0.6))`), sem despawnar unidades dentro de `420m`.
    - **`COOLDOWN`:** iniciada ao sair da Zona de Busca sem detecção ou ao expirar o timeout de busca. **Patrulha de Evasão (`COOLDOWN_SCOUT`):** quando não há nenhuma unidade policial ativa dentro de `260m` do cluster, spawna no máximo **1 viatura** `SEARCHER` à frente da direção de deslocamento (`160–230m`, sempre `140–250m` dos jogadores) seguindo uma rota de patrulha pelas ruas próximas (sem conhecer a posição real do jogador) para criar um caminho a evitar no radar; se já houver `>= 1` unidade próxima (`<= 260m`), nenhuma nova nasce, e unidades ativas só despawnam acima de `420m`. A **limpeza total** (`N★ → 0★` de uma vez ao zerar) ocorre em **`20–70s`** (`1★: 20s`, `2★: 30s`, `3★: 40s`, `4★: 50s`, `5★: 60s`, `6★: 70s`). Permanecer fora de LOS, fora de todos os cones de visão e parado/devagar (`< 10 km/h`) por **`> 4s`** acelera o cooldown em **`1.75x`** (`(ESCONDIDO)`).
  - **Percepção & Vehicle Swap Stealth:** cone de visão frontal de **`120° / 75m`** (**`40m`** quando agachado, em veículo parado com motor desligado ou sob **Vehicle Swap Stealth** ao trocar de veículo fora de visão), audição **`360°`** (**`16m`** silencioso / **`35m`** barulhento em tiros, buzina ou aceleração forte) e **grace de `0.5s`** acima de `25m` (reconhecimento instantâneo a `<= 25m`).
  - **Direção, tática & combate:** **Context Steering de 7 raios** (`0°, ±18°, ±42°, ±78°`, alcance `8–24m`) com **LOD dinâmico** (3 raios acima de `100m` ou após 3 ticks limpos; volta a 7 abaixo de `90m` ou diante de obstáculos), **Pure Pursuit** (`8–26m`) com frenagem preditiva em curvas, **K-Turn Unstuck FSM** (`DRIVE → STUCK_CHECK → REVERSE_COMMIT → PIVOT_EXIT`, raio traseiro de `6m` apenas na ré) e **Driveable LOS** (`|ΔZ| <= 4.5m`, `<= 95m`). Unidades recebem papéis **`PURSUER`** (perseguição direta/PIT), **`INTERCEPTOR`** (corte via A* `5s` à frente, máx. `140m`) e **`SEARCHER`** (varredura da Zona de Busca). **Proteção anti-atropelamento a pé:** viaturas normais freiam a `<= 35m` e param entre **`14–22m`** para desembarcar policiais; **apenas o Rhino (`432`)** atropela alvos a pé. A prisão automática (`Busted`) foi removida; há **drive-by** a partir de `3★` e disparos do canhão do **Rhino** em `6★`.
  - **Minimapa tático:** blips policiais piscando (azul/vermelho) até **`250m`**, círculo pulsante da Zona de Busca durante `SEARCH` e cones de visão habilitáveis (`police_radar_cones`, padrão `true`) tanto no radar nativo quanto espelhados no mapa **`M`**.
  - **Wasted:** ao morrer, você paga taxa hospitalar de **`$100`** (limitada ao saldo disponível, nunca deixando saldo negativo), perde as armas (salvo se `keep_weapons_on_wasted` estiver `true`) e respawna no hospital mais próximo.
- **Combate (Headshots, Stagger Melee & Física Knockback):**
  - **Headshots:** headshots em NPCs utilizam o dano nativo do GTA:SA/MTA (relatos customizados do cliente para ped ficam desativados no servidor). Entre jogadores com `friendly_fire` ativo, acertos de arma de fogo na cabeça (`bodypart 9`) aplicam bônus server-side de **`+50%`** do dano base (máx. **`+50` HP** extras).
  - **Briga corpo-a-corpo (Melee):** civis nascem com vida realista (`65 HP` civil / `70 HP` motorista / `80 HP` armado), sofrem **stagger real (`700–750ms`)** ao levar golpe e atacam com cadência humana (`650–700ms`).
  - **Física Knockback (`ragdoll_knockback`, padrão ligado):** aplica impulso às mortes de NPCs que `onPedWasted` confirma como shotgun, explosão ou headshot de alto calibre. O servidor não aplica dano de headshot nem knockback não letal a partir de relatos do cliente, pois MTA não fornece atribuição server-side para dano não letal a ped; atropelamentos também não geram knockback personalizado.
- **NPCs Bravos, Atropelamentos & Pedestres Armados:**
  - Agressões corpo-a-corpo e atropelamentos (`>= 20 km/h` ou dano `>= 10`) são reportados ao servidor: atropelar gera `1★` (`ped_assault`) e coloca civis num raio de `25m` em fuga.
  - Pedestres gerados com temperamento `"angry"` (padrão `35%`, ajustável via `angry_ped_chance`) têm alta chance (`80%`) de revidar no braço ao sofrerem soco/agressão.
  - Pedestres civis gerados como `"armed"` (padrão `12%`, ajustável via `armed_ped_chance`) carregam uma arma oculta e a sacam para contra-atacar ao serem agredidos/atropelados (com até 2 atiradores simultâneos por alvo); abater um ped armado hostil conta como legítima defesa e não gera crime `kill_civilian`.
  - Motoristas retirados do carro via carjacking têm chance configurável (`angry_driver_chance`, padrão `30%`) de perseguir o jogador no braço por até `30s` (ou `45m` de distância), além de gerar crime `carjacking` (`1★`).
- **Parques Stunt & Megarampas (Bloco G):**
  3 arenas leves espalhadas em áreas vazias de San Andreas (74 objetos no total, marcadas com ícone de bandeira `53` no mapa e acessíveis pela aba **Teleporte** do `F1`/`LB+RB` com 3 pads alternados e proteção anti-queda):
  - **Verdant Meadows Megaramp** — deserto ao norte do aeroporto abandonado (pista de pouso principal mantida totalmente livre).
  - **Santa Maria Pier Stunt Park** — costa oeste de Los Santos, com rampas, loops e plataformas.
  - **Mount Chiliad Skyramp** — salto de alta altitude a partir do cume do Monte Chiliad.
- **Velocímetro Minimalista:**
  Exibido automaticamente no canto inferior direito ao embarcar em qualquer veículo, mostrando velocidade em **KM/H**, nome do veículo e barra de integridade (ou destaque `[INDESTRUTIVEL]` quando ativo).
