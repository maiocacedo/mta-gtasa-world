# Deep Research — Inteligência de NPCs e Sistema Policial (GTA:SA / Estado da Arte) para MTA:SA 1.6

**Data:** 2026-11-24  
**Contexto do Repositório:** `gtasa_police`, `gtasa_nav`, `gtasa_traffic` (`MTA:SA 1.6.0` · Strict Lua 5.1.5 · `<oop>false</oop>`, `cache="false"`)  
**Objetivo:** Diagnosticar as limitações atuais da IA policial/veicular no servidor, mapear algoritmos de referência (GTA:SA, GTA IV/V, NFS Most Wanted, Driver, Watch Dogs e literatura *Game AI Pro* / GDC), avaliar viabilidade técnica e custo de CPU no MTA:SA 1.6, e fornecer um esqueleto de prompt pronto para orientar a próxima etapa de implementação.

---

## Sumário Executivo — Diagnóstico do Sistema Atual

Antes de propor algoritmos novos, a leitura cruzada do código atual em `resources/[gtasa-world]/gtasa_police/` e `gtasa_nav/` revelou **5 causas-raiz concretas** que explicam exatamente cada sintoma observado nos testes:

1. **Loop infinito "ré curta → frente → muro → ré curta":**
   - Em [c_police_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua#L162-L239) e [g_police_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua#L47-L52), a percepção usa apenas **3 raios binários** (`true/false`), descartando a distância exata do impacto (`hitX, hitY, hitZ`) e a normal da superfície (`normalX, normalY`) que `processLineOfSight` já retorna.
   - Em [g_police_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua#L545-L572), a ré dura um tempo fixo curto (`POLICE_REVERSE_DURATION_MS = 1350ms`) sem checar obstáculo traseiro, sem exigir distância mínima de recuo e sem fase de realinhamento (*pivot/exit*). Em `1.35s` saindo do zero, a viatura recua só ~2–3m (insuficiente para o raio de giro), volta para `drive` apontando de novo para o mesmo muro e repete o ciclo.
2. **Policiais "perdidos" quando o jogador se afasta:**
   - Em [g_police_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua#L61), `INTERCEPT_MAX_STEPS = 16` limita o A* em [s_nav_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua#L778-L781) a **16 expansões de nó** — e quando estoura o limite, `findPath` retorna `{}` (vazio!). No grafo rodoviário do GTA:SA (`NODES*.DAT`), 16 expansões mal cobrem ~2 quarteirões. Sem waypoints, a viatura tenta ir em linha reta atravessando quarteirões e prédios.
   - Em [c_police_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua#L604-L607), `useWaypoints` é desligado abaixo de `38m` mesmo **sem LOS**, fazendo o carro tentar atravessar paredes quando o alvo está atrás de um prédio próximo.
3. **Modo de Busca praticamente inexistente:**
   - Em [s_police_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_police_logic.lua#L302), a fase `"search"` dura apenas `LOS_EXPIRE_MS = 2000ms` (2 segundos!) antes de cair em `"evading"`.
   - Em [c_police_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua#L508-L511), ao chegar no `LKP` (*Last Known Position*) sem ver o jogador, a viatura não tem rotina de varredura/patrulha: o alvo continua travado na mesma coordenada fixa.
4. **Spawns injustos fora da perseguição (e um bug oculto de raio):**
   - Em [s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1480-L1502), mesmo em modo `"evading"`, os candidatos de spawn são buscados ao redor de `cluster.cx, cluster.cy` — a **posição real atual do jogador**, e não do `LKP`. Por isso, mesmo saindo da cidade, o servidor spawna polícia na estrada à sua frente.
   - Além disso, existe um conflito numérico em [g_police_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua#L11-L13): `EVASION_SPAWN_MIN_RADIUS = 180`, `EVASION_SPAWN_MAX_RADIUS = 300`, mas `DESPAWN_RADIUS = 190`! Qualquer viatura que nasça entre `191m` e `300m` é destruída no `policeTick` seguinte (`500ms` depois) em [s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/server/s_main.lua#L1314).
5. **Detecção 360° "psíquica" e zero leitura tática no radar:**
   - [c_police_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_police/client/c_police_sync.lua#L80-L103) valida apenas distância `<= 70m` + `isLineOfSightClear`, sem cone de visão (*FOV*), permitindo que policiais detectem o jogador de costas. E sem blips/zona de busca no minimapa, o jogador não tem como planejar desvios ou furtividade.

---

## 1. Como o GTA:SA Original (e Outros Jogos de Referência) Resolvem Isso

### 1.1. Arquitetura Nativa do GTA:SA (RenderWare — `re3`/`reVC`/`gta-reversed`)
A análise das reconstruções de código-fonte do motor RenderWare (`gta-reversed` para GTA:SA e `re3`/`reVC` para a base herdada de GTA III/VC) mostra que o GTA:SA **não** tenta resolver tudo com um único algoritmo; ele separa **estratégia**, **navegação em grafo** e **física local** em subsistemas distintos:

- **`CWanted` (Diretor de Procurado):** Controla estrelas (`1★–6★`), cooldown/decay por tempo fora de visão, orçamento máximo de policiais/viaturas/helicópteros (`NumOfHelisRequired`) e spawn fora do *frustum* da câmera.
- **`CAutoPilot` + `eCarMission` (Estados de Missão do Veículo):** Separa explicitamente perseguição à distância de combate veicular próximo:
  - `MISSION_RAMPLAYER_FARAWAY` / `MISSION_BLOCKPLAYER_FARAWAY`: segue a malha de nós `CPathFind` (`NODES0.DAT..NODES63.DAT`) em alta velocidade até encurtar a distância.
  - `MISSION_RAMPLAYER_CLOSE` / `MISSION_BLOCKPLAYER_CLOSE`: desliga a amarra rígida dos nós e usa interceptação física direta (empurrão/PIT/bloqueio frontal).
- **`CCarAI::UpdateCarAI` e `CCarCtrl::SteerAICarWithPhysics`:** Aplicam controle de velocidade proporcional à curvatura, desaceleração para carros à frente (`SlowCarDownForOtherCar`) e rotinas dedicadas de desbloqueio (*stuck timers* com manobra de ré).
- **`ROADBLOX.DAT` (325 pontos nativos já presentes no jogo):** Em `3★+`, o GTA:SA usa pontos pré-marcados de bloqueio viário à frente do vetor de deslocamento do jogador, em vez de apenas teletransportar carros aleatoriamente.

> **Limitação crucial no MTA:SA 1.6:** O MTA não expõe `CAutoPilot` nem as tasks nativas `CTaskComplexCarDrive*` para peds criados no servidor; todo controle de direção precisa passar por `setPedAnalogControlState` / `setPedControlState` executados pelo **Syncer** no cliente, enquanto o servidor coordena o estado global e o grafo `gtasa_nav`. Por isso, precisamos adaptar algoritmos modernos de Game AI para essa divisão **Servidor (Macro) + Cliente Syncer (Micro)**.

### 1.2. Comparativo de Referência da Indústria (Fuga, Busca e Pressão)

| Jogo de Referência | Como trata a perda de LOS | Como busca o jogador | Como evita spawns injustos / mantém pressão | Lição principal para o MTA:SA |
| :--- | :--- | :--- | :--- | :--- |
| **GTA:SA (2004)** | Decay por tempo fora de LOS + distância; helicóptero revela posição em `3★+`. | Patrulha simples + spawn fora da câmera à frente do vetor do jogador. | Pouco filtro (famoso por spawnar atrás de esquinas); compensa com Pay 'n' Spray. | Bom ritmo arcade, mas spawn centrado no jogador frustra fugas longas. |
| **GTA IV (2008)** | Cria um **Raio de Busca circular** no radar centrado no **LKP**; estrelas piscam. | Viaturas varrem ruas *dentro* do círculo de busca com cones de visão. | **Modelo mais justo:** se o jogador sai do círculo sem ser visto, entra em cooldown limpo e não nasce polícia na frente dele. | **Padrão-ouro de legibilidade:** blips + zona de busca tornam a fuga tática e justa. |
| **GTA V (2013)** | Estrelas piscam; polícia corre para o LKP e ativa **Cones de Visão** desenhados no minimapa. | Varredura com alto viés preditivo em direção ao jogador (frequentemente criticada por parecer "psíquica"). | Spawna patrulhas em estradas próximas e fora da câmera; trocar de carro fora de visão reduz detecção. | Cones no minimapa + troca de veículo são ótimos; **evitar** o viés "psíquico" de spawn no deserto. |
| **Need for Speed: Most Wanted (2005)** | Transição explícita **Pursuit → Evade → Cooldown** com barra visível. | Viaturas espalham-se por cruzamentos e pontos de estrangulamento (*choke points*) ao redor do LKP. | Esconderijos (*Cooldown Spots*) aceleram o timer se o jogador reduzir velocidade/parar escondido. | Separar `SEARCH` (ativo no LKP) de `COOLDOWN` (escondido/distante) dá ritmo cinematográfico. |
| **Watch Dogs / Sleeping Dogs** | Zona de busca no mapa + possibilidade de se esconder (becos, desligar motor do carro). | Patrulhas seguem rotas de busca no grafo viário; unidades não se empilham no mesmo ponto. | Feedback visual claro de quem está te procurando e para onde está olhando. | Desligar motor / ficar parado fora de visão reduz raio de detecção e cria momentos de tensão incríveis em coop. |

---

## 2. Soluções Algorítmicas para Cada Ponto Levantado

### 2.1. Direção Inteligente com Percepção Espacial e Manobra de Ré Real (K-Turn)

A causa de o carro ficar "vai e volta" no muro é misturar **desvio de obstáculo** com **recuperação de travamento** usando sensores binários e tempo fixo. O estado da arte divide a direção em **3 camadas independentes**:

#### Camada A — Context Steering (*Game AI Pro 2*, Cap. 18 — Andrew Fray)
Em vez das forças somadas de Craig Reynolds (que sofrem de cancelamento de vetores — o objetivo empurra para frente, o muro empurra para trás e o carro trava), o **Context Steering** avalia um **leque discreto de direções** ao redor da frente do carro (ex.: **7 ou 9 raios** cobrindo `-75°` a `+75°`: `0°, ±18°, ±38°, ±60°, ±78°`).

1. **Mapa de Interesse (`Interest[i]`):** Para cada direção unitária $\vec{d}_i$, mede o alinhamento com a direção desejada até o alvo/lookahead $\vec{g}$:
   $$\text{Interest}[i] = \max\big(0,\; \vec{d}_i \cdot \vec{g}\big)$$
2. **Mapa de Perigo (`Danger[i]`):** Lança `processLineOfSight` em cada raio (ignorando o próprio veículo, o alvo/veículo do alvo para manter Ramming/PIT, e superfícies com `normalZ >= 0.75` para não confundir ladeira com muro). Em vez de booleano, usa a **distância real do impacto** $d_{\text{hit}}$:
   $$\text{Danger}[i] = \text{clamp}\left(1.0 - \frac{d_{\text{hit}} - d_{\text{start}}}{L_i - d_{\text{start}}},\; 0,\; 1\right)$$
   - **Margem de largura do chassi (*Danger Bleed*):** Como um carro tem ~2.0m de largura (não é um ponto), um perigo alto no raio `i` propaga `0.45 * Danger[i]` para os vizinhos `i-1` e `i+1`. Isso impede o carro de raspar o para-lama em quinas de prédios!
   - **Leitura adaptativa com velocidade:** Comprimento dos raios escala com a velocidade: $L_{\text{center}} = \text{clamp}(8.0 + 0.16 \cdot v_{\text{km/h}},\; 8.0,\; 24.0)$.
3. **Resolução:** Mascara direções bloqueadas (`score[i] = Interest[i] * (1 - Danger[i])`, zerando qualquer raio com `Danger[i] > 0.75`). O volante aponta para a média ponderada do melhor raio e seus vizinhos livres.
   - **Bônus:** Se o jogador está logo à frente e `hitElement == targetVeh`, aquele raio recebe `Danger = 0` e `Interest = 1.0` — a viatura desvia de postes e muros, mas **continua acertando o PIT/Ramming em cheio!**

#### Camada B — Seguimento de Rota com Pure Pursuit (R. Craig Coulter, 1992)
Seguir waypoints um por um (`atan2` até `wps[idx]`) gera curvas quadradas e ziguezague em alta velocidade. Com **Pure Pursuit**:
- Projeta-se um ponto de mira (*Lookahead Point*) sobre a polilinha de waypoints a uma distância adaptativa:
  $$L_d = \text{clamp}(8.0 + 0.22 \cdot v_{\text{km/h}},\; 8.0,\; 26.0)$$
- No referencial local do veículo (`right`, `forward`), a curvatura do arco até o ponto $(x_{\text{local}}, y_{\text{local}})$ é $\kappa = \frac{2 \cdot x_{\text{local}}}{L_d^2}$.
- **Controle de velocidade preditivo em curva:** Olha-se a curvatura dos próximos 2 segmentos de waypoint; quanto mais fechada a curva à frente, mais cedo reduz `targetKmh` **antes** de entrar na esquina — evitando que a viatura entre a 125 km/h numa rua de 90° e estampe o muro do outro lado!

#### Camada C — FSM de Recuperação (Unstuck K-Turn por Distância + Folga, não Tempo Fixo)
Substitui o `reverseUntilMs = 1350` por uma sub-máquina de estados explícita:

```mermaid
stateDiagram-v2
    [*] --> DRIVE
    DRIVE --> STUCK_CHECK: "deslocamento < 1.5m em 1.1s (ou todos os raios frontais > 0.85)"
    STUCK_CHECK --> DRIVE: "ganhou velocidade e deslocou >= 2.0m"
    STUCK_CHECK --> REVERSE_COMMIT: "confirmado travado (0.9-1.2s)"
    REVERSE_COMMIT --> PIVOT_EXIT: "recuou >= 6.5m OU leque frontal abriu folga >= 7.5m OU parede atras (< 2.5m) OU timeout 3.2s"
    PIVOT_EXIT --> DRIVE: "avancou >= 4.5m OU alinhou <= 25 deg com saida OU timeout 1.4s"
    PIVOT_EXIT --> REVERSE_COMMIT: "travou novamente (escalona tentativa + inverte lado / pede replan A*)"
```

Regras críticas para a manobra funcionar de verdade:
1. **Detecção por deslocamento real (*Progress Anchor*):** Comparar posição atual contra posição salva há `1.1s` (se `< 1.5m` enquanto quer acelerar → travado). Isso pega carros "patinando" ou presos em quina onde a velocidade oscila acima de `3.5 km/h`.
2. **Escolha inteligente do lado da ré (volante invertido):**
   - Na ré, virar o volante para a **esquerda** joga o **nariz** do carro para a **direita**.
   - Se a normal da parede frontal (ou o lado com menos `Danger` nos raios de `±60° / ±78°`) indica mais espaço à **direita**, o carro dá ré com volante para a **esquerda** (`steer = +1.0`) — assim, ao recuar `6.5–8.0m`, o nariz já fica apontado para o espaço aberto!
3. **Sensor traseiro obrigatório (`rearRay`, 1 raio para trás de `6.0m`):** Só é disparado **durante `REVERSE_COMMIT`**. Se detectar muro a `< 2.5m` atrás, encerra a ré imediatamente e passa para `PIVOT_EXIT` em vez de ficar 3 segundos batendo a traseira na parede.
4. **Comprometimento de saída (`PIVOT_EXIT`):** Durante `0.8–1.4s` após terminar a ré, o carro acelera moderadamente (`35–45 km/h`) seguindo a direção de escape escolhida (sem deixar o alvo puxar o volante imediatamente de volta para o muro).
5. **Escalonamento:** Se `unstuckAttempts >= 2` em menos de `12s`, solicita novo caminho A* ao servidor pulando o nó problemático (ou se estiver a `> 120m` fora da tela de todos os jogadores, recicla a unidade silenciosamente).

#### Viabilidade e Custo de CPU no MTA:SA 1.6
- **Tráfego Civil (`gtasa_traffic`):** Manter **3 raios** leves (com *round-robin* já existente) — carros civis só precisam seguir faixas e frear.
- **Polícia (`gtasa_police`):** Aplicar **Context Steering (7 raios)** + **K-Turn FSM** apenas nas viaturas policiais!
  - Cálculo de custo: em um cluster típico há **3 a 7 viaturas policiais**. Rodando no `syncTick` de **`100–120ms`** (`~8.3–10 Hz`, jamais em `onClientRender` a 60Hz!), `7 raios × 6 viaturas = 42` chamadas de `processLineOfSight` por tick de `120ms` (em média `< 6` raycasts por frame se distribuídos, ou `< 1ms` de CPU no frame do tick).
  - **Otimização extra (*Dynamic LOD*):** Viaturas a `> 100m` do Syncer ou em reta livre (`centerRay` limpo por 3 ticks seguidos) podem rodar em **3 raios**; quando `centerRay` bate em algo ou a viatura está a `< 90m`, expande para **7–9 raios**! Isso reduz o custo médio em ~50% mantendo inteligência máxima perto do jogador e perto de obstáculos.

---

### 2.2. Perseguição Híbrida: "Ir Com Tudo Quando Vê, Seguir Caminho Quando Não Vê"

A transição entre seguir a malha de ruas e atacar o jogador em linha reta precisa obedecer a dois princípios: **A* robusto que nunca retorna vazio à toa** e **Critério de Driveable LOS** (não apenas visão de olho-a-olho).

#### 1. Consertar o Pathfinding Global (`gtasa_nav`)
- **Elevar orçamento de expansões e implementar *Partial Path A*** em [s_nav_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua#L757-L822):
  - Aumentar `INTERCEPT_MAX_STEPS` de `16` para **`180–250`** (com o Min-Heap $O(\log N)$ já pronto em `s_nav_logic.lua`, 200 expansões em Lua 5.1 levam `< 0.5ms` no servidor!).
  - **Best-So-Far Fallback (Partial Path):** Rastrear durante o loop A* o nó `bestPartialId` com menor `h(node, goal)` (distância até o destino). Se `expansions > stepLimit`, **retornar o caminho até `bestPartialId`** em vez de `{}`! Assim, mesmo que o jogador esteja a 500m do outro lado da cidade, o policial sempre recebe uma rota válida que o aproxima pelas ruas corretas.
- **Preservar progresso no refresh de waypoints:** Ao enviar novos waypoints a cada `2–3s`, só substituir se o destino mudou `> 20m` ou se a unidade desviou da rota atual; e usar `computeInitialWaypointIndex` filtrando nós atrás do carro.
- **Amortizar A* no servidor:** Limitar a no máximo `2–3` chamadas de `findPath` por tick de `500ms` (fila *round-robin* de unidades), garantindo zero picos de CPU mesmo com vários jogadores procurados.

#### 2. Critério de "Ir Direto Com Tudo" (*Driveable LOS* + *String Pulling*)
Olhar só `isLineOfSightClear(olhoCop, olhoPlayer)` engana o carro (ele vê o jogador por cima de um muro de 1.2m, de uma mureta de viaduto ou por baixo de um guarda-corpo e se joga contra o obstáculo!).
O teste correto de **Direct Attack Eligibility** no cliente Syncer é:
1. **Percepção ativa:** `hasVision == true` (jogador dentro do cone visual + LOS limpa) **OU** o alvo está muito próximo (`dist <= 22m`) e recém-avistado (`< 1.5s`).
2. **Driveable Corridor Check (2 raios baixos paralelos + checagem de altura Z):**
   - $|\Delta z| = |t_z - v_z| \le 4.5\text{m}$ (impede viatura em cima de ponte/viaduto de tentar "pular" no jogador embaixo!).
   - Dois raios saindo dos cantos dianteiros do para-choque (`±0.95m` lateral, `z + 0.45m`) até o alvo, ignorando o carro do alvo e normais de chão (`normalZ >= 0.75`).
   - Se **ambos os raios estiverem livres** (e distância `<= 95m`, mesmo acima do raio de descoberta inicial — uma vez que já está em perseguição ativa!), a viatura entra em **`DIRECT_PURSUIT`**: abandona os waypoints, ativa interceptação preditiva (*Lead Vector* / *PIT* / *Ramming*) e pisa fundo!
3. **String Pulling (Corte de Esquina Inteligente) no modo `PATH_FOLLOW`:**
   - Quando **não** há Driveable LOS até o jogador (ex.: virou a esquina), a viatura segue a lista `waypoints` do A*, mas a cada tick testa se o waypoint `idx + 1` ou `idx + 2` tem linha limpa — se sim, avança direto para ele, cortando trajetórias robóticas.
   - Assim que dobrar a esquina e o **Driveable LOS** para o jogador abrir, transiciona instantaneamente de `PATH_FOLLOW` → `DIRECT_PURSUIT`!

---

### 2.3. Modo de Busca Real (LKP + Última Velocidade + Varredura Distribuída)

Hoje a polícia não tem um verdadeiro estado de busca. A arquitetura recomendada (inspirada em *GTA IV*, *NFS Most Wanted* e *Occupancy Maps* do *Game AI Pro*) divide a perseguição em **4 fases bem definidas por jogador procurado**:

```mermaid
flowchart LR
    A["ACTIVE_PURSUIT<br/>(Qualquer unidade com LOS)"] -- "Sem LOS por > 3.0s" --> B["SEARCH_INVESTIGATE<br/>(Zona de Busca ancorada no LKP)"]
    B -- "Unidade reavistou jogador" --> A
    B -- "Jogador saiu da Zona de Busca<br/>OU tempo de varredura expirou" --> C["COOLDOWN / EVADING<br/>(Estrelas piscando / caindo)"]
    C -- "Unidade reavistou jogador" --> A
    C -- "Timer de cooldown zerou" --> D["ESCAPED (0 estrelas)"]
```

#### Como funciona cada peça no Modo `SEARCH`:
1. **LKP + Extrapolação Curta (*Last Known Velocity*):**
   - No instante em que a última unidade perde visão, o servidor grava não só `(lkpX, lkpY, lkpZ)`, mas também o vetor velocidade `(lkvX, lkvY)` do jogador.
   - As 1–2 viaturas mais próximas vão até o **ponto extrapolado** `LKP + clamp(LKV * 2.5s, max 45m)` (projetado para o nó rodoviário mais próximo). Isso dá a sensação incrível de a polícia "virar a esquina onde você acabou de sumir" em vez de parar morta onde você estava 3 segundos atrás — **sem trapacear**, pois usa apenas o que ela realmente viu!
2. **Varredura Distribuída (*Graph Frontier Search*):**
   - O servidor mantém, para cada jogador em `SEARCH`, uma **Zona de Busca** centrada no LKP com raio proporcional às estrelas (ex.: `1★: 140m`, `2★: 170m`, `3★: 210m`, `4★–6★: 260m`).
   - Quando uma viatura chega a `< 18m` do seu ponto de busca (ou do LKP) e não encontra ninguém, ela **não fica parada**: o servidor escolhe o próximo nó rodoviário dentro da Zona de Busca que tenha o **menor número de visitas recentes** (`nodeLastSearchedAt`) e que esteja a `> 40m` dos pontos atribuídos a outras viaturas.
   - Resultado: 4 viaturas se dividem automaticamente por ruas diferentes ao redor do LKP, varrendo o bairro de forma coordenada e orgânica!
3. **Spawn durante `SEARCH`:**
   - Se a Zona de Busca ainda tem vagas (`activeUnits < searchCap`), novos reforços nascem **na borda da Zona de Busca ancorada no LKP** (anel `0.75 * R_search` a `1.15 * R_search` em torno do LKP, respeitando distância mínima de segurança e *off-screen* dos jogadores), entrando pelas ruas em direção à área onde o crime/último avistamento aconteceu.

---

### 2.4. Mantendo Pressão Sem Estragar a Fuga (Anti-Bullshit Spawning + Leitura no Minimapa)

Este é o ponto mais delicado de *game design*. O jogador precisa sentir **tensão e perseguição inteligente**, mas quando faz uma manobra genial para escapar da cidade, o jogo **precisa recompensar a fuga**, não puni-lo com dois carros materializados na frente dele no meio do nada.

#### A. Corrigir o Paradoxo de Spawn & Despawn
- **Regra de ouro de raios:** Sempre garanta `DESPAWN_RADIUS >= SPAWN_MAX_RADIUS + 80m` (histerese!).
  - Exemplo coerente:
    - `ACTIVE_PURSUIT`: spawn entre `90m–170m`, despawn a `> 280m` (ou se travado off-screen).
    - `SEARCH` (ancorado no LKP): spawn na borda do raio de busca (e sempre `>= 110m` de qualquer jogador), despawn se `> 340m` de todos os jogadores e fora da Zona de Busca.
    - `COOLDOWN / EVADING`: **desliga spawn ao redor do jogador!**

#### B. Como manter pressão SEM spawnar "polícia mágica" no meio do mato
Combine **3 mecanismos complementares**:

1. **Cones de Visão + Minimapa Tático (A sua ideia do minimapa está 100% alinhada com GTA IV/V!):**
   - **Mostrar viaturas policiais no minimapa** (blips azul/vermelho piscando, visíveis quando o jogador tem `>= 1★`, até `250m` de alcance — no MTA: `createBlipAttachedTo` com `visibleTo` filtrado apenas para jogadores procurados, ou desenho DX integrado ao radar).
   - **Mostrar a Zona de Busca no minimapa** durante `SEARCH` (círculo translúcido azul/vermelho centrado no LKP via `createRadarArea` ou overlay DX no radar), igual *GTA IV* / *Sleeping Dogs*.
   - **Substituir detecção 360° por Cone de Visão + Audição:**
     - **Cone Frontal:** FOV `±60°` (`120°` total), alcance `75m` (ou `40m` se o jogador estiver a pé escondido/agachado ou em carro parado com motor desligado).
     - **Periferia/Proximidade:** `360°` apenas até `16m` (ou `35m` se o jogador estiver acelerando/atirando/fazendo barulho!).
     - **Tempo de Reconhecimento (*Awareness Grace*):** A mais de `25m`, exigir `~0.4–0.7s` de LOS contínua antes de travar de volta em `ACTIVE_PURSUIT` — evita que 1 pixel de fresta entre dois muros estrague um esconderijo inteiro!
   - *Por que isso muda completamente o jogo:* Quando você vê os blips no minimapa se aproximando do seu beco, você **sente o coração acelerar** sem sentir injustiça — você pode escolher ficar quieto esperando a viatura passar, ou dar a partida e furar por outra rua!

2. **Spawn Ancorado no LKP (em `SEARCH`) e Zero Spawn "Mágico" no Campo (em `COOLDOWN`):**
   - Em `1★–2★`: se você fugiu para fora da Zona de Busca (saiu da cidade), **nenhuma** polícia nova spawna na sua frente. Você venceu a perseguição — agora é só segurar o cooldown sem bater em alguma patrulha remanescente.
   - Em `3★–6★` (opcional, configurável): se você quiser manter pressão em rodovias mesmo em fuga rápida, em vez de spawnar patrulha móvel colada no jogador, use **Bloqueios Rodoviários Previsíveis** (*Roadblocks* em nós de `ROADBLOX.DAT` ou rodovias `speed >= 2`) posicionados **muito à frente (`240–320m`)** na direção da rodovia, **fora da câmera** (`not isElementOnScreen` / atrás de curva ou horizonte) e **visíveis no minimapa com antecedência**.
     - Se você estiver na rodovia principal com 4 estrelas, vê no radar um bloqueio lá na frente e decide: *"furo o bloqueio na bala ou corto pela estrada de terra lateral?"*.
     - Se você **saiu da rodovia pelo mato/deserto**, não existe nó de rodovia `speed >= 2` à frente → **zero policiais mágicos nascendo nas montanhas!**

3. **Filtro Off-Screen / Anti-Pop-In no Spawn:**
   - Antes de confirmar um nó de spawn, validar no servidor (ou via ângulo de câmera/velocidade do jogador): nunca spawnar dentro do cone frontal curto (`< 140m` na direção em que o jogador está olhando/dirigindo em linha reta limpa). Em GTA:SA e Watch Dogs, spawns acontecem **atrás de esquinas/quarteirões** ou a distâncias acima do horizonte visual.

4. **Bônus de Fuga Inteligente (Coop-friendly):**
   - **Troca de veículo fora de LOS:** Se o jogador trocar de carro enquanto ninguém tem LOS, o raio de detecção frontal dos policiais cai pela metade (`75m → 35m`) até eles o reconhecerem de perto ou cometer novo crime.
   - **Aceleração de Cooldown escondido:** Se o jogador estiver parado / baixa velocidade (`< 10 km/h`) fora de LOS e fora de qualquer cone policial por `> 4s`, o timer de evasão corre `1.5x–2.0x` mais rápido (mecânica de *NFS Most Wanted*), recompensando esconder-se em becos, garagens e debaixo de pontes.

---

## 3. Panorama Geral e Estado da Arte em IA de Jogos

Para você ter uma visão macro do mercado e decidir até onde quer evoluir a arquitetura do servidor, eis como jogos AAA modernos (Rockstar, Ubisoft, Bungie, Monolith, Valve) estruturam NPCs e polícia:

### 3.1. As 3 Camadas da IA Moderna (Separação de Responsabilidades)

```mermaid
flowchart TD
    subgraph MACRO ["Camada 1 — Macro / Diretor (Servidor MTA - 500ms)"]
        D["AI Director & Wanted Manager<br/>(Fases, Orçamento de Unidades, Zona LKP, Cooldown)"]
        C["Tactical Coordinator / Blackboard<br/>(Papéis: Rammer / Flanker / Searcher / Roadblock,<br/>Orçamento de Atiradores, Grafo A* com Partial Path)"]
        D <--> C
    end
    subgraph MESO ["Camada 2 — Decisão do Agente (Híbrido Servidor + Syncer)"]
        BT["HFSM / Behavior Tree + Utility Scoring<br/>(Escolhe estado: PathFollow, DirectPursuit, PIT,<br/>SearchPatrol, Dismount, FootCombat, Unstuck)"]
    end
    subgraph MICRO ["Camada 3 — Locomoção & Sensores (Cliente Syncer - 100..120ms)"]
        S["Sensores: Cone FOV + LOS + Driveable Corridor + Memória"]
        L["Locomoção: Context Steering (7-9 raios) + Pure Pursuit + K-Turn FSM"]
        S --> BT
        BT --> L
    end
    C -- "Sync Payload (alvo, papel, waypoints, LKP, modo)" --> BT
    S -- "Telemetria validada (LOS, stuck crítico)" --> D
```

### 3.2. Comparativo das Arquiteturas de Decisão (Qual usar no MTA:SA?)

| Arquitetura | Como funciona | Pontos Fortes | Pontos Fracos | Veredito para MTA:SA (Lua 5.1) |
| :--- | :--- | :--- | :--- | :--- |
| **FSM (Máquina de Estados Finita)** | Estados + transições explícitas (`DRIVE → REVERSE → DRIVE`). | Simples, determinística, facílima de testar em unit tests. | Vira "espaguete" de transições se tentar colocar toda a IA num único grafo plano. | **Excelente** para micro-controles (ex.: K-Turn Unstuck FSM, fases de Wanted). |
| **HFSM (FSM Hierárquica)** | Estados que contêm sub-máquinas (ex.: `VEHICLE_PURSUIT` contém `PATH_FOLLOW`, `DIRECT_RAM`, `UNSTUCK`). | Mantém simplicidade da FSM sem explosão de transições; super leve em Lua puro. | Menos flexível que Utility quando há 15 decisões concorrentes com pesos contínuos. | **Melhor custo-benefício** como espinha dorsal do agente policial no MTA! |
| **Behavior Trees (BT)** | Árvore de `Selector` / `Sequence` / `Decorator` avaliada de cima para baixo (padrão *Halo*, Unreal). | Altamente modular, fácil de interromper tarefas e reaproveitar sub-árvores entre policiais e peds. | Exige runtime de nós/ticks e pode parecer rígida sem *Utility Selector*. | **Boa opção** se você quiser compartilhar sub-árvores entre `gtasa_police` e `gtasa_peds`. |
| **Utility AI (IAUS — Dave Mark)** | Cada ação calcula um score contínuo `0..1` via curvas de resposta (distância, vida, ângulo); vence o maior score. | Comportamento super orgânico; ótimo para escolher **papéis táticos** (quem flanqueia vs quem dá PIT vs quem desembarca). | Mais difícil de debugar sem HUD de debug mostrando os scores. | **Excelente como complemento** (scoring leve para escolha de papel/alvo/manobra dentro da HFSM). |
| **GOAP (F.E.A.R. — Jeff Orkin)** | Planejador busca em tempo real sequências de ações para atingir metas (*WorldState*). | Emergência tática incrível em tiroteios táticos fechados. | Overkill para perseguição veicular sandbox; mais caro de tunar e depurar. | **Não recomendado** para o escopo atual do MTA. |
| **AI Director + Blackboard (Left 4 Dead / Watch Dogs)** | Controlador global gerencia ritmo, spawns, zonas de busca e distribui papéis num estado compartilhado. | Impede "efeito trenzinho" (6 carros fazendo a mesma coisa), controla dificuldade justa e pacing. | Precisa de boa separação servidor/cliente. | **Obrigatório!** No MTA o servidor já é naturalmente o Director/Blackboard autoritativo. |

### 3.3. Coordenação Tática de Esquadrão (Eliminando o "Trenzinho de Viaturas")
Um grande salto de percepção de "inteligência" acontece quando os policiais **não perseguem todos exatamente o mesmo pixel**:
- **Papel `PURSUER` (1–2 unidades mais próximas):** Perseguição direta, PIT maneuver e contato traseiro/lateral.
- **Papel `INTERCEPTOR / FLANKER` (1–2 unidades mais rápidas ou à frente):** O servidor calcula um **ponto futuro no grafo rodoviário** à frente do vetor de velocidade do jogador (`playerPos + velocity * 4s..6s`, projetado no nó viário mais próximo) e manda o A* para lá! Em vez de seguir atrás do jogador, essa viatura **corta pelas ruas paralelas para fechar o cruzamento à frente**!
- **Papel `SEARCHER` (em modo `SEARCH`):** Cada unidade recebe um setor/nó diferente ao redor do LKP, sem sobreposição.
- **Separação entre viaturas aliadas:** No Context Steering, outras viaturas policiais entram no `Danger Map` normal — assim elas **não ficam batendo uma na traseira da outra** e naturalmente se espalham lado a lado para cercar o jogador (*Boxing In*, clássico de *NFS Most Wanted*!).

---

## 4. Avaliação de Viabilidade no MTA:SA 1.6 (O Que Dá vs. Limitações Reais)

| Funcionalidade | Viabilidade no MTA:SA 1.6 | Onde Roda | Risco / Cuidados Técnicos |
| :--- | :---: | :---: | :--- |
| **Context Steering (7–9 raios) só na Polícia** | **Alta** | Cliente Syncer (`100–120ms`) | Usar matriz 3D do carro (`getElementMatrix`), filtrar `normalZ >= 0.75` e excluir `target`/`targetVeh`. Aplicar LOD (3 raios longe/reta livre, 7–9 perto/obstáculo). |
| **Unstuck K-Turn por Distância + Sensor Traseiro** | **Alta** | Cliente Syncer | Nunca usar `brake_reverse` parado sem querer dar ré; preservar estado de ré entre refreshes de `policeSyncState` (já existe parcialmente em `c_police_sync.lua:1040`, mas precisa preservar a FSM toda!). |
| **Pure Pursuit + Freio Preditivo em Curva** | **Alta** | Cliente Syncer (função pura em `g_police_data.lua`) | 100% matemática pura em Lua 5.1; testável no harness de testes unitários! |
| **A* com `maxSteps = 200` + Partial Path** | **Alta** | Servidor (`gtasa_nav`) | `s_nav_logic.lua` já tem Min-Heap $O(\log N)$. Amortizar para max 2–3 recálculos por tick de `500ms`. |
| **Driveable LOS (2 raios paralelos + $\Delta Z$)** | **Alta** | Cliente Syncer | Custo irrisório (2 raycasts extras apenas quando já há visão visual). Evita viatura tentar atravessar mureta/viaduto. |
| **Cone de Visão (FOV) + Audição + Grace Timer** | **Alta** | Cliente Syncer + validação Servidor | Cálculo de produto escalar ($O(1)$) antes de chamar `isLineOfSightClear` — na verdade **economiza** raycasts quando o jogador está atrás do policial! |
| **Modo Busca (LKP + Extrapolação + Varredura em Nós)** | **Alta** | Servidor (`s_police_logic.lua` / `s_main.lua`) | Reaproveita `gtasa_nav:getNodesInRing` ao redor do LKP. |
| **Blips de Polícia + Zona de Busca no Minimapa** | **Alta** | Servidor (`createBlipAttachedTo` com `visibleTo`) ou Cliente (blips/DX locais) | **Dica MTA:** criar blips/radar area **client-side** a partir do estado enviado pelo servidor evita limites globais de elementos de blip e permite desenhar círculo perfeito + direção/cone no radar custom! |
| **Anti-Bullshit Spawn (Ancorado no LKP + Roadblocks em `3★+`)** | **Alta** | Servidor (`gtasa_police`) | Corrigir `DESPAWN_RADIUS` (`>= 320m`) para ser sempre maior que `SPAWN_MAX_RADIUS`. Opcionalmente carregar `ROADBLOX.DAT` via `tools/extract_nodes.py` ou filtrar nós de rodovia (`speed >= 2`). |
| **Navegação Off-Road complexa (florestas/montanhas)** | **Média** | Cliente Syncer | GTA:SA não expõe NavMesh 3D no MTA; fora das ruas, Context Steering (9 raios) resolve árvores e pedras muito bem, mas não planeja contornar penhascos de 300m. |
| **Sincronia entre múltiplos jogadores (Coop Handoff)** | **Atenção** | Servidor + Syncers | Quando o Syncer muda (`onElementStartSync`), o novo cliente não tem o estado interno local da K-Turn FSM; manter o estado de alto nível (`mode`, `role`, `waypoints`, `searchTarget`) no servidor garante transição limpa. |

---

## 5. Recomendações Priorizadas (Roadmap Sugerido em Ondas)

Se você quiser evoluir o sistema de forma incremental, segura e testável (seguindo o padrão do repositório com lógica pura + TDD):

1. **Onda 1 — Fim da "Burrice" na Direção e Perseguição (Impacto imediato):**
   - Subir `INTERCEPT_MAX_STEPS` (`16 → 200`) + **Partial Path A*** em `gtasa_nav`.
   - Implementar **Context Steering (7 raios)** + **Pure Pursuit** + **Unstuck K-Turn FSM** (com sensor traseiro e meta de distância) em `g_police_data.lua` / `c_police_sync.lua`.
   - Implementar **Driveable LOS** (2 raios paralelos + $\Delta Z \le 4.5\text{m}$) para transição fluida `PATH_FOLLOW ↔ DIRECT_PURSUIT`.
2. **Onda 2 — Busca Real, Cones de Visão e Fuga Justa:**
   - Separar explicitamente `ACTIVE_PURSUIT`, `SEARCH` (ancorado no LKP + última velocidade + varredura distribuída de nós) e `COOLDOWN` (`EVADING`).
   - Corrigir o bug `DESPAWN_RADIUS (190m) < EVASION_SPAWN_MAX_RADIUS (300m)` e trocar o spawn de `SEARCH` para ancorado no LKP (com spawn desligado em `COOLDOWN`, ou apenas bloqueios distantes em rodovias `3★+`).
   - Adicionar **Cone de Visão (FOV 120°)** + **detecção por proximidade/som** + **grace timer** (`~0.5s`) + **Blips policiais e Zona de Busca no minimapa**.
3. **Onda 3 — Coordenação Tática (Estado da Arte Coop):**
   - Papéis dinâmicos no servidor (`PURSUER` vs `INTERCEPTOR/FLANKER` cortando caminho à frente no grafo).
   - Opcional: bônus de furtividade (desligar motor/esconder acelera cooldown; trocar de veículo fora de LOS reduz raio de detecção) e uso de `ROADBLOX.DAT` em `3★+`.

---

## 6. Referências Técnicas (Fontes Primárias e Literatura)

1. **Andrew Fray**, *"Context Steering: Behavior-Driven Steering at the Macro Scale"*, em **Game AI Pro 2** (ed. Steve Rabin), Cap. 18 — base para o leque de direções `Interest`/`Danger` sem cancelamento de forças. ([gameaipro.com](http://www.gameaipro.com/))
2. **Craig W. Reynolds**, *"Steering Behaviors For Autonomous Characters"*, GDC 1999 — fundamentos de Seek, Pursuit (interceptação preditiva), Arrival e Obstacle Avoidance. ([red3d.com/cwr/steer](https://www.red3d.com/cwr/steer/))
3. **R. Craig Coulter**, *"Implementation of the Pure Pursuit Path Tracking Algorithm"*, CMU Robotics Institute Technical Report (CMU-RI-TR-92-01), 1992 — fórmula de curvatura $\kappa = 2 x / L_d^2$ com lookahead adaptativo.
4. **Game AI Pro (Vol. 1–3, ed. Steve Rabin):**
   - *"Escaping the Grid: Infinite-Resolution Influence Mapping"* e *"Possibility Maps for Opportunistic AI and Believable Worlds"* (Occupancy/Search Maps e LKP).
   - *"An Architecture Overview for AI in Racing Games"* e *"Racing Vehicle Control Systems using PID Controllers"* (curvatura, velocidade de curva e recuperação).
   - *"Behavior Trees"* / *"Utility-Driven Behavior Trees"* e palestras GDC de **Dave Mark** (Utility AI / IAUS) e **Jeff Orkin** (GOAP / F.E.A.R. Squad Coordination).
5. **Reconstrução do Motor GTA (RenderWare):**
   - **gta-reversed** ([github.com/gta-reversed/gta-reversed](https://github.com/gta-reversed/gta-reversed)): `CWanted`, `CCopPed`, `CAutoPilot` / `eCarMission`.
   - **re3 / reVC**: `CCarAI::UpdateCarAI`, `CCarCtrl::SteerAICarWithPhysics`, `SlowCarDownForOtherCar`, `MISSION_RAMPLAYER_FARAWAY` vs `MISSION_RAMPLAYER_CLOSE`.
   - Arquivos nativos verificados localmente: `data\Decision\Cop.ped`, `data\pedstats.dat`, `data\Paths\NODES*.DAT`, `data\Paths\ROADBLOX.DAT`.
6. **Documentação Oficial MTA:SA 1.6 Wiki:**
   - [processLineOfSight](https://wiki.multitheftauto.com/wiki/ProcessLineOfSight) (retorna `hitX, hitY, hitZ, hitElement, normalX, normalY, normalZ`), [isLineOfSightClear](https://wiki.multitheftauto.com/wiki/IsLineOfSightClear), [setPedAnalogControlState](https://wiki.multitheftauto.com/wiki/SetPedAnalogControlState), [createBlipAttachedTo](https://wiki.multitheftauto.com/wiki/CreateBlipAttachedTo), [createRadarArea](https://wiki.multitheftauto.com/wiki/CreateRadarArea).

---

## 7. Esqueleto de Prompt Otimizado para o Gemini 4 Neon (Antigravity)

> **Dica de como o Neon performa melhor:** Ele entrega resultados muito mais limpos, coesos e sem over-engineering quando recebe **(1) o documento de referência exato**, **(2) suas decisões explícitas de game design** (o que entra e o que fica de fora), **(3) restrições de arquitetura/performance** e **(4) critérios de aceitação verificáveis**. Evite pedir tudo de uma vez sem priorizar ondas — se preferir executar por fases, indique qual Onda quer construir agora.

Copie, preencha os campos entre `[ ... ]` com as suas preferências e envie para o Antigravity:

```markdown
Leia primeiro `AGENTS.md` e a pesquisa técnica em `docs/superpowers/research/2026-11-24-police-npc-ai-deep-research.md`.
Quero evoluir a IA policial (e o pathfinding em `gtasa_nav`) do nosso servidor MTA:SA 1.6 usando esses dois documentos como base.

### 1. Escopo desta Entrega
Quero implementar agora:
- [ ] Onda 1: Direção Inteligente (Context Steering 7 raios só na polícia + Pure Pursuit + Unstuck K-Turn por distância/folga) + Pathfinding robusto (`INTERCEPT_MAX_STEPS` + Partial Path A*) + Driveable LOS (`PATH_FOLLOW ↔ DIRECT_PURSUIT`).
- [ ] Onda 2: Modo de Busca real ancorado no LKP (extrapolação + varredura distribuída) + Cone de Visão (FOV + audição + grace timer) + Correção de spawn/despawn na fuga + Blips de polícia e Zona de Busca no minimapa.
- [ ] Onda 3: Coordenação tática (`PURSUER` vs `INTERCEPTOR/FLANKER`) + [outras mecânicas: ex. troca de carro / acelerar cooldown escondido / roadblocks 3★+].

### 2. Minhas Decisões de Game Design (preferências pessoais)
- **Direção inteligente no tráfego civil?** Por enquanto, não, aplicar Context Steering apenas em `gtasa_police` para economizar CPU 
- **Estilo de fuga preferido:** Estilo GTA IV — Zona de Busca ancorada no LKP visível no radar; se eu sair da área sem ser visto, não nasce polícia na minha frente
- **Visibilidade no minimapa:** Mostrar blips piscando das viaturas policiais até 250m + área circular de busca no LKP quando perderem LOS; cones de visão no radar: deixe habilitavel para eu testar
- **Sensação de dificuldade/caos desejada:** Ex.: Polícia bem agressiva na perseguição ativa (ramming/PIT sem dó), mas justa e despistável quando eu consigo quebrar visão e usar becos ou fugir da cidade
- **Ideias extras minhas:** A pé, evite que a polícia tente atropelar o jogador, deixe isso apenas para os tanques (estão sem poder atirar, então faz sentido ele atropelar). 

### 3. Restrições Técnicas e Orquestração (não negociáveis)
- Seguir estritamente `AGENTS.md`: Lua 5.1.5 (`<oop>false</oop>`, `cache="false"`), lógica pura em `shared/g_*` e `server/s_*_logic.lua`, wiring em `s_main.lua`, cliente Syncer em `client/c_*.lua`.
- Alocação de agentes na execução: usar **Hydrogen** como trabalhador de tarefas mais simples, **Neon** para tarefas complexas e **Claude** exclusivamente como crítico, revisor e advisor (somente leitura, sem implementar código).
- Manter o budget de CPU baixo no cliente Syncer (raycasts apenas no tick de ~100–120ms com LOD, nunca em `onClientRender`).
- Preservar comportamento existente de cúmplices coop, desembarque/reembarque autoritativo, drive-by `3★+` e Rhino `6★`.
- Manter os 3 portões obrigatórios 100% verdes (0 erros e 0 warnings) + novos testes unitários cobrindo cada estado novo.

### 4. Como quero prosseguir
1. Leia `AGENTS.md` e `docs/superpowers/research/2026-11-24-police-npc-ai-deep-research.md`, e valide minhas escolhas contra o código atual de `gtasa_police` e `gtasa_nav`.
2. Use `grill-with-docs` (skills `grilling` + `domain-modeling`) para tirar eventuais dúvidas de design, stress-testar trade-offs e documentar decisões/ADRs antes de fechar o desenho.
3. Só depois de alinharmos todas as decisões, escreva a spec + plano de implementação — não edite nenhum arquivo de código antes da minha aprovação.
```
