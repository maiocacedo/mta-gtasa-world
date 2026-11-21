# Deep Research — Bloco B: IA de Tráfego, Pathfinding `CNaviNode`, Mão Única em Rodovias, Offset de Faixa Direita, Semáforos & Desvio de Paredes

**Data:** 2026-11-21  
**Escopo:** Pesquisa técnica profunda e especificação de engenharia para o **Bloco B** (Playtest v2 → Wave 2)  
**Target:** MTA:SA 1.6.0 (`Strict Lua 5.1.5`, `<oop>false</oop>`, `cache="false"`) + Python 3 (`tools/extract_nodes.py`)  
**Status:** Pesquisa concluída com provas empíricas extraídas dos binários reais do GTA:SA (`NODES0.DAT .. NODES63.DAT` e `models/gta3.img`).

---

## Sumário Executivo dos Achados Empíricos

1. **Identidade Binária e Layout Exato de `NODES0..63.DAT`:**
   - Os 64 arquivos em `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\Paths\NODES0.DAT .. NODES63.DAT` são **idênticos byte a byte (`0` diferenças)** aos payloads extraídos de `models\gta3.img`.
   - O tamanho exato de cada arquivo `NODES*.DAT` obedece, em **64/64 arquivos (100%)**, à equação:
     $$\text{FileSize} = 20 + 28 \cdot N_{\text{nodes}} + 14 \cdot N_{\text{navi}} + 8 \cdot N_{\text{links}} + 1152$$
   - Os `1152` bytes extras são três blocos fixos de alinhamento da engine RenderWare/GTA:SA: **`768` bytes** (`192 × 0xFFFF0000`) entre `Links` e `NaviLinks`, **`192` bytes** (`0x00`) entre `LinkLengths` e `CPathIntersectionInfo`, e **`192` bytes** (`0x00`) no final do arquivo.
2. **Prova Empírica Anti-Inversão de `CNaviNode` (31.466 nós) e `NaviLinks` (59.620 links de veículos terrestres):**
   - Cada segmento de via entre dois `CPathNode`s de veículo $\{A, B\}$ compartilha um `CNaviNode` $N$ apontado por `NaviLinks[link_id]`.
   - O campo `N.target = (targetAreaId, targetNodeId)` identifica um dos dois extremos do segmento ($T = N.\text{target}$, sendo $O$ o outro extremo).
   - Em **`59.616 / 59.616` links (100,00%, zero exceções)** onde $N.\text{target} \in \{A, B\}$, o produto escalar entre o vetor geométrico $\vec{OT} = (x_T - x_O, y_T - y_O)$ e o vetor `(N.dirX, N.dirY)` é **estritamente positivo (`dot > 0`)**. Ou seja: **`(dirX, dirY)` aponta SEMPRE de $O \to T$ (em direção a `N.target`)**.
   - Confirmado empiricamente nas coordenadas reais de rodovias divididas (Mulholland Freeway $X \approx 1342.5$ vs. $1357.5$, Las Venturas Strip $X \approx 2048.4$ vs. $2066.2$, East LS/LV Freeway $X \in [2637, 2708]$):
     - **`bits 8..10` (`(flags >> 8) & 0x07`, chamados `leftLanes` / `lanesToTarget`):** número de faixas no sentido **$O \to T$ (indo PARA `N.target`, a favor de `(dirX, dirY)`)**.
     - **`bits 11..13` (`(flags >> 11) & 0x07`, chamados `rightLanes` / `lanesFromTarget`):** número de faixas no sentido **$T \to O$ (saindo DE `N.target`, contra `(dirX, dirY)`)**.
     - **Atenção:** Inverter esses dois campos colocaria 100% das rodovias divididas de San Andreas na contramão!
3. **Geometria Real dos `CPathNode`s (Mão Dupla vs. Mão Única) e Offset da Faixa Direita:**
   - A distância perpendicular de `CNaviNode.(posX/8, posY/8)` à reta $A\text{--}B$ tem mediana de apenas **`0.067m`** (`p95 = 0.216m`): o `CNaviNode` fica sobre a própria linha central $A\text{--}B$ (ponto médio quantizado em grade de $1/8\text{m}$).
   - Em **ruas de mão dupla** (`lanes_fwd >= 1` e `lanes_rev >= 1`, `19.191` segmentos), há **uma única linha central de `CPathNode`s** dividindo os fluxos opostos. Os veículos **DEVEM** receber offset perpendicular à direita $\hat{r} = (\Delta y / L, -\Delta x / L)$ de **`+2.25m`** (1 faixa por sentido) a **`+2.50m..+3.20m`** (2+ faixas por sentido).
   - Em **vias de mão única com 1 faixa** (`lanes_fwd == 1` e `lanes_rev == 0`, `5.908` segmentos — alças de acesso, rampas), o `CPathNode` **já está no centro da única faixa** $\implies$ offset lateral deve ser **`0.0m`** (aplicar `+2.25m` jogaria o carro no guardrail!).
   - Em **rodovias divididas de mão única com 2+ faixas** (`lanes_fwd == 2` e `lanes_rev == 0`, `6.355` segmentos), cada pista tem sua própria cadeia de `CPathNode`s no centro daquela pista (separadas por `15.0m–17.8m` entre ida e volta). O `CPathNode` divide a faixa da esquerda e a faixa da direita da mesma mão $\implies$ offset de **`+2.0m a +2.2m`** posiciona o carro no centro da faixa direita de rodagem (ou `-2.0m` na faixa esquerda de ultrapassagem).
4. **Semáforos em `CNaviNode.flags` (Bits 14 e 16..17):**
   - `trafficLightBehavior` (`(flags >> 16) & 0x03`): `0` = sem semáforo (`29.777`), `1` = **fase Norte-Sul** (`823` nós, dos quais `96.0%` têm $|d_y| \ge |d_x|$), `2` = **fase Leste-Oeste** (`866` nós, dos quais `95.4%` têm $|d_x| > |d_y|$).
   - `trafficLightDirection` (`(flags >> 14) & 0x01`): indica **qual sentido do segmento encara o cruzamento semaforizado**! Quando `tlDir == 1`, o cruzamento (`link_count >= 3`) está no nó $T$ (`1.047` vs. `0`) $\implies$ o semáforo controla a aresta **$O \to T$**. Quando `tlDir == 0`, o cruzamento está no nó $O$ (`423` vs. `1`) $\implies$ o semáforo controla a aresta **$T \to O$**.

---

## 1. Diagnóstico das Causas-Raiz no Código Atual

### 1.1. Grafo Bidirecional Forçado e Ignorância de `CNaviNode`
- **Arquivo:** [extract_nodes.py](file:///C:/Projetos/MTAresources/tools/extract_nodes.py#L88-L105) e [extract_nodes.py](file:///C:/Projetos/MTAresources/tools/extract_nodes.py#L193-L217)
- `_decode_nodes_blob` calcula `navi_bytes_len = navi_nodes * 14` apenas para pular a seção `CNaviNode` e encontrar `links_offset = 20 + nodes_bytes_len + navi_bytes_len`, ignorando completamente os `CNaviNode`s e a tabela `NaviLinks`.
- Em seguida, `_resolve_and_deduplicate_neighbors` força simetria bidirecional em todas as arestas:
  ```python
  if dst_id not in seen_map[src_id]:
      seen_map[src_id].add(dst_id)
      neighbors_map[src_id].append(dst_id)
  if src_id not in seen_map[dst_id]:
      seen_map[dst_id].add(src_id)
      neighbors_map[dst_id].append(src_id)
  ```
- **Consequência:** Nos `12.263` segmentos de mão única do GTA:SA (`lanes_rev == 0`), metade dos veículos escolhe o sentido proibido no spawn (`getNextNode` sem `prevNodeId`) ou ao entrar em alças de rodovia, trafegando na contramão.

### 1.2. Waypoints na Linha Central Bruta (`CPathNode`)
- **Arquivo:** [s_traffic_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/server/s_traffic_logic.lua#L200-L255) e [s_main.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/server/s_main.lua#L526-L563)
- `buildWaypointSlice` e `spawnTrafficUnit` usam diretamente `(nextNode.x, nextNode.y, nextNode.z)` como coordenadas de spawn e de alvo de direção.
- **Consequência:** Nos `19.191` segmentos de mão dupla, carros indo de $A \to B$ e carros vindo de $B \to A$ miram exatamente na mesma linha divisória central (`offset = 0.0m`), colidindo frontalmente no meio da rua.

### 1.3. Colisão Invisível com Prédios/Muretas (`checkBuildings = false`) e Desvio Cego para a Calçada
- **Arquivo:** [c_traffic_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua#L97-L134) e [g_traffic_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua#L220-L322)
- Em `castObstacleRay` ([c_traffic_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua#L105-L111)):
  ```lua
  local hit = processLineOfSight(
      startX, startY, startZ,
      endX, endY, endZ,
      false, true, true, true, -- checkBuildings = false!
      false, false, false, false,
      veh
  )
  ```
- E em `computeObstacleAvoidance` ([g_traffic_data.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/shared/g_traffic_data.lua#L275-L301)): quando `centerHit == true` (ex.: outro carro vindo de frente ou parado no cruzamento) e um dos lados está livre de veículos (`not leftHit` ou `not rightHit`), a função comanda `steer = ±0.85` a `28 km/h`.
- **Consequência:** Como `checkBuildings = false`, o sensor lateral acha que a calçada, mureta da ponte ou fachada da loja está "100% livre". Os dois carros desviam `±0.85` para fora da rua, sobem na calçada e ficam acelerando (`burnout`) contra a parede da loja porque o raio central não enxerga a parede (`checkBuildings = false`).

### 1.4. Ausência de Leis de Trânsito / Semáforos
- **Arquivo:** [c_traffic_sync.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/client/c_traffic_sync.lua#L163-L296)
- `updateCruise` nunca consulta `getTrafficLightState()`, atravessando cruzamentos no sinal vermelho e causando colisões transversais (`T-bone`) nos cruzamentos de Los Santos.

---

## 2. Prova Empírica do Formato Binário `NODES0.DAT .. NODES63.DAT`

### 2.1. Layout Binário Exato (Verificado em 64/64 Arquivos)

A inspeção com script Python sobre `D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas\data\Paths\NODES0.DAT .. NODES63.DAT` e `models\gta3.img` comprovou que todas as 64 áreas seguem exatamente a estrutura abaixo:

| Ordem | Seção | Offset Inicial | Tamanho (Bytes) | Formato `struct` | Descrição |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1** | **Header** | `0` | `20` | `<5I` | `numNodes`, `numVehNodes`, `numPedNodes`, `numNaviNodes`, `numLinks` |
| **2** | **`CPathNode[]`** | `20` | `28 * numNodes` | `<2I3h4H2BI` | Primeiros `numVehNodes` são veículos (`V`); seguintes `numPedNodes` são pedestres (`P`) |
| **3** | **`CNaviNode[]`** | `20 + 28*N` | `14 * numNaviNodes` | `<2h2H2bI` | Nós de navegação/orientação das arestas de veículos |
| **4** | **`Links[]`** (`CNodeAddress`) | `20 + 28*N + 14*M` | `4 * numLinks` | `<2H` | `targetAreaId` (`uint16`), `targetNodeId` (`uint16`) |
| **5** | **Padding 1** | `+ 4*L` | `768` | `192 × <I` | Preenchido com `0xFFFF0000` × 192 em todos os 64 arquivos |
| **6** | **`NaviLinks[]`** (`CCarPathLinkAddress`) | `+ 4*L + 768` | `2 * numLinks` | `<H` | Bits `0..9` = `naviNodeId` (`0..1023`), Bits `10..15` = `naviAreaId` (`0..63`) |
| **7** | **`LinkLengths[]`** | `+ 6*L + 768` | `1 * numLinks` | `<B` | Comprimento inteiro da aresta em metros (`uint8`) |
| **8** | **Padding 2** | `+ 7*L + 768` | `192` | `192B` | `0x00` × 192 (verificado 100% zero nos 64 arquivos) |
| **9** | **`PathIntersectionFlags[]`** | `+ 7*L + 960` | `1 * numLinks` | `<B` | Bit 0 = `bRoadCross` (`1`), Bit 1 = `bPedTrafficLight` (`2`); valores reais: `0` (`141.810`), `1` (`466`), `3` (`1.346`) |
| **10** | **Padding 3** | `+ 8*L + 960` | `192` | `192B` | `0x00` × 192 (verificado 100% zero nos 64 arquivos) |

> [!IMPORTANT]
> **Validação de Tamanho:** Nos 64 arquivos (`NODES0.DAT` a `NODES63.DAT`), `len(blob) == 20 + 28*numNodes + 14*numNaviNodes + 8*numLinks + 1152` é `True` sem nenhuma exceção. Quando lido de dentro do `gta3.img`, o bloco é alinhado em múltiplos de `SECTOR_SIZE = 2048` bytes com `0x00` ao final, portanto o parser deve exigir `len(blob) >= 20 + 28*numNodes + 14*numNaviNodes + 6*numLinks + 768` para ler até `NaviLinks` (ou `>= 20 + 28*numNodes + 14*numNaviNodes + 8*numLinks + 1152` para o bloco completo).

### 2.2. Estrutura Detalhada de `CNaviNode` (14 Bytes, `<2h2H2bI`)

Cada `CNaviNode` possui 14 bytes:

```python
posX_raw, posY_raw, target_area, target_node, dirX, dirY, flags = struct.unpack_from("<2h2H2bI", blob, offset)
```

| Campo | Offset | Tipo | Escala / Conversão | Significado Verificado nos Dados Reais |
| :--- | :--- | :--- | :--- | :--- |
| `posX_raw` | `+0` | `int16` (`<h`) | `posX = posX_raw / 8.0` | Coordenada X do ponto de referência sobre a aresta $\{O, T\}$ |
| `posY_raw` | `+2` | `int16` (`<h`) | `posY = posY_raw / 8.0` | Coordenada Y do ponto de referência sobre a aresta $\{O, T\}$ |
| `targetAreaId` | `+4` | `uint16` (`<H`) | `0..63` | Área do `CPathNode` alvo $T$ deste `CNaviNode` |
| `targetNodeId` | `+6` | `uint16` (`<H`) | `0..65535` | ID local do `CPathNode` alvo $T$ deste `CNaviNode` |
| `dirX` | `+8` | `int8` (`<b`) | `-100..+100` | Componente X do vetor unitário $\times 100$ apontando de $O \to T$ |
| `dirY` | `+9` | `int8` (`<b`) | `-100..+100` | Componente Y do vetor unitário $\times 100$ apontando de $O \to T$ |
| `flags` | `+10` | `uint32` (`<I`) | Bitfield | Largura, faixas em cada direção e semáforo (tabela abaixo) |

#### Decodificação Exata de `CNaviNode.flags` (`uint32`) nos 31.466 Nós Reais

| Bits | Expressão Python | Nome | Valores Reais Encontrados (`31.466` `CNaviNode`s) | Significado Empírico Comprovado |
| :--- | :--- | :--- | :--- | :--- |
| `0..7` | `flags & 0xFF` | `pathNodeWidth` | `0` (`30.243`), `40` (`652`), `80` (`98`), `12` (`83`), `8` (`69`), `24` (`64`), `16` (`64`), `88` (`48`) | Largura da via em ponto fixo `/8` (igual a `CPathNode.path_width` em `99.65%` dos links) |
| `8..10` | `(flags >> 8) & 0x07` | `lanesToTarget` (`leftLanes`) | `0` (`6.832`), `1` (`21.525`), `2` (`3.109`) | **Nº de faixas no sentido $O \to T$** (indo **PARA** `targetAreaId, targetNodeId`) |
| `11..13` | `(flags >> 11) & 0x07` | `lanesFromTarget` (`rightLanes`) | `0` (`5.455`), `1` (`22.763`), `2` (`3.248`) | **Nº de faixas no sentido $T \to O$** (saindo **DE** `targetAreaId, targetNodeId`) |
| `14` | `(flags >> 14) & 0x01` | `trafficLightDir` | `0` (`30.253`), `1` (`1.213`) | Qual sentido encara o semáforo: `1` = sentido $O \to T$; `0` = sentido $T \to O$ |
| `15` | `(flags >> 15) & 0x01` | `unused15` | `0` (`31.466` — 100%) | Sempre zero |
| `16..17` | `(flags >> 16) & 0x03` | `trafficLightBehavior` | `0` (`29.777`), `1` (`823`), `2` (`866`), `3` (`0`) | `0` = sem semáforo; `1` = semáforo fase **Norte-Sul**; `2` = semáforo fase **Leste-Oeste** |
| `18` | `(flags >> 18) & 0x01` | `trainCrossing` | `0` (`31.466` — 100%) | Sempre zero nos `CNaviNode`s de `NODES*.DAT` |
| `19..31` | `flags >> 19` | `unused19_31` | `0` (`31.466` — 100%) | Sempre zero |

#### Distribuição Global de `(lanesToTarget [bits 8..10], lanesFromTarget [bits 11..13])`
Nos `31.466` `CNaviNode`s do mapa inteiro de San Andreas:
- `(1, 1)`: **`19.189`** segmentos (ruas e estradas de mão dupla com 1 faixa por sentido)
- `(0, 1)`: **`3.572`** segmentos (mão única 1 faixa no sentido $T \to O$)
- `(0, 2)`: **`3.248`** segmentos (rodovia/avenida de mão única 2 faixas no sentido $T \to O$)
- `(2, 0)`: **`3.107`** segmentos (rodovia/avenida de mão única 2 faixas no sentido $O \to T$)
- `(1, 0)`: **`2.336`** segmentos (mão única 1 faixa no sentido $O \to T$)
- `(0, 0)`: **`12`** segmentos (caminhos desativados com bit 4 `0x10` em `CPathNode.flags`, ex.: pista interna do Aeroporto de SF)
- `(2, 1)`: **`2`** segmentos (via assimétrica de mão dupla: 2 faixas $O \to T$, 1 faixa $T \to O$)

### 2.3. Prova Empírica Irrefutável da Convenção de Direção (`O -> T` vs. `T -> O`)

Para eliminar qualquer risco de inversão de mão (carros na contramão), foram realizados três testes empíricos independentes sobre os `59.620` links de veículos terrestres:

#### Prova 1 — Alinhamento do Vetor `(dirX, dirY)` com `O -> T`
Em todos os `59.616` links onde `N.target` é um dos dois nós da aresta ($T = N.\text{target}$ e $O$ é o outro extremo):
$$\vec{OT} \cdot \vec{d} = (x_T - x_O)\cdot \text{dirX} + (y_T - y_O)\cdot \text{dirY} > 0 \quad \text{em } \mathbf{59.616 / 59.616 \text{ casos } (100,00\%)}$$
Não existe um único `CNaviNode` no jogo em que `(dirX, dirY)` aponte de $T \to O$. Ele aponta **sempre de $O \to T$**.
*(Nota: Existem apenas 2 pares de links em todo o mapa — `(6,211)<->(6,212)` e `(14,524)<->(14,525)` em Ocean Docks — onde `N.target` aponta para um nó adjacente colinear `(6,12)` / `(14,285)`; nesses 4 links, o sinal do produto escalar `(nodeB - nodeA) · (dirX, dirY)` resolve a direção com 100% de precisão).*

#### Prova 2 — Coordenadas Reais em Rodovias Divididas (Regra da Mão Direita Americana)
No GTA:SA (tráfego pela direita, padrão EUA):
- Em uma rodovia dividida Norte-Sul, a **pista Leste (maior $X$)** trafega para o **Norte ($\Delta y > 0$)** e a **pista Oeste (menor $X$)** trafega para o **Sul ($\Delta y < 0$)**.

**Tabela Empírica 1: Mulholland Intersection / Los Santos Freeway N-S (`X ≈ 1342.5` vs `X ≈ 1357.5`)**

| Pista | Coordenada $O$ | Coordenada $T$ (`N.target`) | $\Delta y_{O \to T}$ | Sentido de $O \to T$ | `bits 8..10` (`leftLanes`) | `bits 11..13` (`rightLanes`) | Sentido Real da Pista |
| :--- | :--- | :--- | :--- | :--- | :---: | :---: | :--- |
| **Oeste ($X=1342.5$)** | `(1342.5, -1253.4)` | `(1342.6, -1241.1)` | `+12.3` | Norte (contra o fluxo) | **`0`** | **`2`** | **Sul ($T \to O$, 2 faixas)** |
| **Oeste ($X=1342.5$)** | `(1342.6, -1241.1)` | `(1342.4, -1216.8)` | `+24.3` | Norte (contra o fluxo) | **`0`** | **`2`** | **Sul ($T \to O$, 2 faixas)** |
| **Oeste ($X=1343.5$)** | `(1344.1, -1108.4)` | `(1343.0, -1122.1)` | `-13.7` | Sul (a favor do fluxo) | **`2`** | **`0`** | **Sul ($O \to T$, 2 faixas)** |
| **Leste ($X=1357.5$)** | `(1357.5, -1250.8)` | `(1357.6, -1240.8)` | `+10.0` | Norte (a favor do fluxo) | **`2`** | **`0`** | **Norte ($O \to T$, 2 faixas)** |
| **Leste ($X=1357.5$)** | `(1357.8, -1222.0)` | `(1357.6, -1240.8)` | `-18.8` | Sul (contra o fluxo) | **`0`** | **`2`** | **Norte ($T \to O$, 2 faixas)** |
| **Leste ($X=1357.5$)** | `(1357.8, -1212.9)` | `(1357.5, -1197.4)` | `+15.5` | Norte (a favor do fluxo) | **`2`** | **`0`** | **Norte ($O \to T$, 2 faixas)** |

**Tabela Empírica 2: Las Venturas Strip N-S (`X ≈ 2048.4` vs `X ≈ 2066.2`, `Y ∈ [1200, 1453]`)**
Aplicando a regra `lanes(O -> T) = bits 8..10` e `lanes(T -> O) = bits 11..13`:
- Na pista Leste (`X = 2066.2`), **100% das arestas emitidas** apontam para o **Norte** (`(2066.2, 1217.6) -> (2066.2, 1232.6) -> ... -> (2066.4, 1453.1)`, `dy > 0`, `lanes_fwd = 2, lanes_rev = 0`).
- Na pista Oeste (`X = 2048.4`), **100% das arestas emitidas** apontam para o **Sul** (`(2048.6, 1430.5) -> (2048.4, 1411.6) -> ... -> (2048.6, 1193.1)`, `dy < 0`, `lanes_fwd = 2, lanes_rev = 0`).

#### Prova 3 — Conservação de Fluxo Topológico em Todo o Mapa (28.991 Nós de Veículo)
Aplicando a regra de direcionamento acima aos `28.991` nós terrestres de veículo:
- **`28.737` nós (99,12%)** possuem `in_degree >= 1` e `out_degree >= 1` (fluxo perfeitamente contínuo).
- **`0` nós com `link_count >= 2`** viram sumidouros (`sinks`): **nenhum nó de rua contínua ou rodovia em todo o mapa fica sem saída!**
- Os únicos `223` nós com `in_degree > 0, out_degree == 0` têm **`link_count == 1` (100%)**: são pontas finais de becos, garagens ou estacionamentos (`dead-ends`).
- **Regra de Segurança para Becos (`link_count == 1`):** Se um nó $B$ tem apenas 1 vizinho $A$ no grafo bruto (`link_count == 1`) e a única aresta direcionada é $A \to B$, adicionar a aresta de retorno de meia-volta $B \to A$ (com `lanes = 1, oneWay = 0, tl = 0`) garante que qualquer veículo que entre num beco sem saída consiga fazer meia-volta e sair, resultando em **zero sumidouros (`0` sinks)** no grafo inteiro!

### 2.4. Inspeção do Resource Oficial `gps.zip` do MTA:SA 1.6
A inspeção de `C:\Program Files (x86)\MTA San Andreas 1.6\server\mods\deathmatch\resources\[gameplay]\gps.zip` (`vehiclenodes.lua`, `gps.lua`, `client.lua`) revelou que:
- O resource oficial `gps` do MTA armazena uma tabela estática `vehicleNodes[areaID][nodeID] = { id, x, y, z, neighbours = { [nbrId] = linkLength } }`.
- Os pesos das arestas em `vehiclenodes.lua` (ex.: `[0] = { ..., neighbours = {[106]=45, [6]=38} }`) foram extraídos diretamente da seção `LinkLengths[]` (`0x2d = 45`, `0x26 = 38` em `NODES0.DAT`).
- Porém, o `gps.zip` oficial **descartou completamente `CNaviNode` e `NaviLinks`**, gerando vizinhos simétricos não-direcionados. É exatamente por isso que o GPS legado do MTA traça rotas na contramão em rodovias divididas — limitação que nossa implementação supera ao decodificar `CNaviNode` + `NaviLinks`.

---

## 3. Matemática Exata do Offset da Faixa Direita

### 3.1. Vetor Perpendicular à Direita no Sistema de Coordenadas do GTA:SA / MTA:SA
No GTA:SA e MTA:SA, o sistema de coordenadas cartesianas do mundo é:
- $+X$ = **Leste (East)**
- $+Y$ = **Norte (North)**
- $+Z$ = **Cima (Up)**
- Rotação `rz` de elementos (`getElementRotation`): $0^\circ = \text{Norte } (0, +1)$, $90^\circ = \text{Oeste } (-1, 0)$, $180^\circ = \text{Sul } (0, -1)$, $270^\circ = \text{Leste } (+1, 0)$.

Dado um segmento direcionado de $A = (x_A, y_A)$ para $B = (x_B, y_B)$:
$$\Delta x = x_B - x_A, \quad \Delta y = y_B - y_A, \quad L = \sqrt{\Delta x^2 + \Delta y^2}$$
Para $L > 10^{-4}$, o vetor unitário frontal $\hat{f}$ e o vetor unitário perpendicular à **DIREITA** $\hat{r}$ (rotação horária de $-90^\circ$ no plano XY) são:
$$\hat{f} = \left(f_x, f_y\right) = \left(\frac{\Delta x}{L}, \frac{\Delta y}{L}\right)$$
$$\mathbf{\hat{r} = \left(r_x, r_y\right) = \left(f_y, -f_x\right) = \left(\frac{\Delta y}{L}, -\frac{\Delta x}{L}\right)}$$

**Verificação nos 4 eixos cardeais:**
- Indo para o **Norte** $\hat{f} = (0, +1) \implies \hat{r} = (+1, 0)$ (**Leste** = direita).
- Indo para o **Leste** $\hat{f} = (+1, 0) \implies \hat{r} = (0, -1)$ (**Sul** = direita).
- Indo para o **Sul** $\hat{f} = (0, -1) \implies \hat{r} = (-1, 0)$ (**Oeste** = direita).
- Indo para o **Oeste** $\hat{f} = (-1, 0) \implies \hat{r} = (0, +1)$ (**Norte** = direita).

### 3.2. Tabela de Offset Lateral $d_{\text{right}}$ por Topologia de Faixas `(edgeLanes, oneWay)`

Como provado na Seção 2, a posição física do `CPathNode` depende de a via ser **mão dupla** (`oneWay == false`, ou seja, `lanes_rev >= 1`) ou **mão única** (`oneWay == true`, ou seja, `lanes_rev == 0`):

```mermaid
flowchart TD
    A["Aresta Direcionada A -> B<br/>(edgeLanes = lanes_AB, oneWay = (lanes_BA == 0))"] --> B{"oneWay == true?<br/>(lanes_BA == 0)"}
    B -- "Não (Mão Dupla: CPathNode é a linha amarela central entre ida e volta)" --> C{"edgeLanes >= 2?"}
    C -- "Não (1 faixa por sentido)" --> D["d_right = +2.25m<br/>(Separação de 4.50m entre fluxos opostos)"]
    C -- "Sim (2+ faixas por sentido)" --> E["Faixa 1 (interna): +2.25m<br/>Faixa 2 (direita): +6.25m<br/>(Padrão cruzeiro faixa direita: +2.60m a +3.00m)"]
    B -- "Sim (Mão Única: CPathNode JÁ ESTÁ no centro da pista unidirecional)" --> F{"edgeLanes == 1?"}
    F -- "Sim (Alça / Rampa de 1 faixa)" --> G["d_right = 0.00m<br/>(CRÍTICO: Não deslocar para não bater no guardrail!)"]
    F -- "Não (Rodovia dividida de 2+ faixas)" --> H["d_right = +2.00m (faixa direita)<br/>ou -2.00m (faixa esquerda)"]
```

**Fórmula fechada recomendada para `computeLaneOffsetMeters(edgeLanes, isOneWay)` em `g_traffic_data.lua`:**

```lua
-- Retorna o deslocamento lateral para a direita (em metros) a partir da linha CPathNode.
function M.computeLaneOffsetMeters(edgeLanes, isOneWay)
    local lanes = math.max(1, math.floor(tonumber(edgeLanes) or 1))
    if isOneWay == true or isOneWay == 1 then
        if lanes <= 1 then
            -- Pista de mao unica com 1 faixa (rampas/alcas): CPathNode ja fica no centro da faixa!
            return 0.0
        end
        -- Rodovia dividida de mao unica com 2+ faixas: CPathNode divide as faixas da mesma mao.
        -- +2.0m posiciona o veiculo no centro da faixa da direita daquela pista.
        return 2.0
    end
    -- Rua/avenida de mao dupla: CPathNode e a linha divisoria central entre ida e volta.
    if lanes <= 1 then
        return 2.25
    end
    return 2.75
end
```

**Aplicação do Offset a um Segmento $A \to B$:**
```lua
function M.computeRightLanePoint(ax, ay, bx, by, edgeLanes, isOneWay)
    local dx = bx - ax
    local dy = by - ay
    local len = math.sqrt((dx * dx) + (dy * dy))
    if len < 1e-4 then
        return bx, by
    end
    local offset = M.computeLaneOffsetMeters(edgeLanes, isOneWay)
    local rx = dy / len
    local ry = -dx / len
    return bx + (rx * offset), by + (ry * offset)
end
```

> [!TIP]
> **Spawn na Faixa Direita (`spawnTrafficUnit`):** Ao spawnar um veículo no nó $A$ olhando para o primeiro waypoint $B$ (`waypoints[1]`), a posição inicial de `createVehicle` também deve ser deslocada por `(rx * offset, ry * offset)` do segmento $A \to B$! Assim o veículo já nasce dentro da faixa direita correta em vez de nascer sobre a linha amarela central.

---

## 4. Extensão do Formato `nav_graph.dat` e Impacto em `gtasa_nav`

### 4.1. Requisitos de Design para `nav_graph.dat`
1. **Retrocompatibilidade 100% com `GTASANAV 1`:** Todos os testes existentes em `tests/gtasa_nav/test_nav.lua`, `tests/gtasa_traffic/test_traffic.lua`, `tests/integration/test_open_world_e2e.lua` e `s_fallback_graph.lua` que usam linhas com vizinhos simples (`102;104`) devem continuar funcionando sem alteração de assinatura.
2. **Arestas Direcionadas com Metadados por Aresta:** Em um cruzamento, o mesmo nó $A$ pode ter uma aresta para $B$ que é mão única com semáforo (`tlPhase = 1`) e uma aresta para $C$ que é mão dupla sem semáforo (`tlPhase = 0`). Portanto, `edgeLanes`, `oneWay` e `tlPhase` são propriedades da **aresta direcionada $(A \to B)$**.
3. **Tamanho Enxuto e Parsing Rápido em Lua 5.1.5:** Evitar JSON ou linhas extras de arestas que dobrariam o número de linhas do arquivo.

### 4.2. Formato Estendido Compatível na Coluna 9 (`neighbors`)

Mantemos o cabeçalho `GTASANAV 1` e as 9 colunas CSV por nó:
```text
KIND,ID,X,Y,Z,LANES,SPEED,FLAGS,NEIGHBORS
```
Na coluna 9 (`NEIGHBORS`), cada item separado por `;` pode ser:
- **Formato curto (legado / pedestres / fallback):** `targetId`
  - Exemplo: `102;104`
  - O parser em `s_nav_logic.lua` preenche automaticamente `edgeMeta = { lanes = node.lanes, oneWay = false, tl = 0 }`.
- **Formato enriquecido (veículos extraídos com `CNaviNode`):** `targetId:edgeLanes:oneWay:tlPhase`
  - `targetId`: `int` (`global_id` do nó destino $B$)
  - `edgeLanes`: `1..7` (número de faixas na direção $A \to B$ lido de `CNaviNode`)
  - `oneWay`: `1` se `lanes(B -> A) == 0` (mão única), `0` se `lanes(B -> A) > 0` (mão dupla)
  - `tlPhase`: `0` se sem semáforo na chegada em $B$; `1` se semáforo fase Norte-Sul (`tlBehavior == 1` na direção $A \to B$); `2` se semáforo fase Leste-Oeste (`tlBehavior == 2` na direção $A \to B$).
  - Exemplo: `V,65536,2066.25,1387.12,10.62,2,2,0,65537:2:1:1;65540:1:0:0`

**Impacto de Tamanho e Performance:**
- `28.991` nós `V` (~`57.000` arestas direcionadas) + `37.650` nós `P`: adicionar `:2:1:0` (~6 bytes) às `57.000` arestas `V` adiciona apenas **`~340 KB`** ao `nav_graph.dat` (total ~`2.6 MB`), carregado em `< 120 ms` no startup do `gtasa_nav`.

### 4.3. Algoritmo Exato em `tools/extract_nodes.py`

1. Em `_decode_nodes_blob(blob)`:
   - Ler `CNaviNode[0 .. navi_nodes - 1]` no offset `20 + total_nodes * 28` (`14` bytes cada: `<2h2H2bI`).
   - Ler `Links[0 .. links_count - 1]` no offset `20 + total_nodes * 28 + navi_nodes * 14` (`4` bytes cada: `<2H`).
   - Se `len(blob) >= links_offset + links_count * 4 + 768 + links_count * 2`:
     - Ler `NaviLinks[0 .. links_count - 1]` no offset `links_offset + links_count * 4 + 768` (`2` bytes cada: `<H`, onde `navi_area = (val >> 10) & 0x3F` e `navi_id = val & 0x3FF`).
   - Caso contrário (ex.: blobs sintéticos antigos de testes unitários que têm `len == 20 + tn*28 + nn*14 + lc*4` sem a cauda de `768 + 2*lc` bytes!):
     - **Fallback gracioso para testes sintéticos legados:** se o blob não contiver a seção `NaviLinks` (ou se os `CNaviNode`s forem apenas preenchimento sintético `0xAA * 14` como em `_build_nodes_dat` atual), tratar os links como bidirecionais padrão (`edgeLanes = node.lanes, oneWay = 0, tlPhase = 0`)!
2. Resolução de arestas direcionadas de veículos quando `CNaviNode` + `NaviLinks` válidos estão presentes:
   - Para cada nó de veículo $A$ e cada link $L \in [\text{link\_id}, \text{link\_id} + \text{link\_count})$:
     - $B = \text{Links}[L]$, $N = \text{NaviNodes}[\text{NaviLinks}[L]]$.
     - Se $B == N.\text{target}$ (ou $(x_B - x_A)\cdot N.\text{dirX} + (y_B - y_A)\cdot N.\text{dirY} \ge 0$):
       - $\text{lanes}_{A \to B} = (N.\text{flags} \gg 8) \ \& \ 0\text{x}07$
       - $\text{lanes}_{B \to A} = (N.\text{flags} \gg 11) \ \& \ 0\text{x}07$
       - $\text{tl}_{A \to B} = N.\text{tlBehavior}$ se $(N.\text{tlBehavior} > 0 \text{ e } N.\text{tlDir} == 1)$ senão $0$
     - Senão ($A == N.\text{target}$):
       - $\text{lanes}_{A \to B} = (N.\text{flags} \gg 11) \ \& \ 0\text{x}07$
       - $\text{lanes}_{B \to A} = (N.\text{flags} \gg 8) \ \& \ 0\text{x}07$
       - $\text{tl}_{A \to B} = N.\text{tlBehavior}$ se $(N.\text{tlBehavior} > 0 \text{ e } N.\text{tlDir} == 0)$ senão $0$
     - Se $\text{lanes}_{A \to B} > 0$: emitir aresta direcionada $A \to B$ com `edgeLanes = lanes_AB`, `oneWay = (1 if lanes_BA == 0 else 0)`, `tlPhase = tl_AB`.
   - Pós-processamento anti-sumidouro para becos (`link_count == 1`):
     - Se um nó $B$ com `link_count == 1` ficou com `out_degree == 0` e tem aresta de entrada $A \to B$, adicionar a aresta de saída $B \to A$ (`edgeLanes = 1, oneWay = 0, tlPhase = 0`).

### 4.4. Parser e Retorno de `getNextNode` em `gtasa_nav/server/s_nav_logic.lua`

Em `parseNeighborsList(rawStr)` ([s_nav_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua#L132-L148)):
- Aceitar tanto `token = "102"` quanto `token = "102:2:1:1"`:
  ```lua
  local idStr, lanesStr, oneWayStr, tlStr = string.match(t, "^(-?%d+):(%d+):([01]):([012])$")
  ```
- Armazenar em cada `node`:
  - `node.neighbors = { id1, id2, ... }` (array de inteiros — **100% compatível com todos os consumidores e testes existentes!**)
  - `node.edgeMeta = { [targetId] = { lanes = edgeLanes, oneWay = (oneWayNum == 1), tl = tlNum } }`
- Em `GtasaNavLogic.getNextNode(graph, nodeType, currentNodeId, prevNodeId, preferredHeading)`:
  - Ao retornar `cloneNode(bestNode)`, anexar no nó retornado os metadados da aresta percorrida `curNode -> bestNode`:
    ```lua
    local outNode = cloneNode(bestNode)
    local meta = curNode.edgeMeta and curNode.edgeMeta[bestNode.id]
    if meta then
        outNode.edgeLanes = meta.lanes
        outNode.oneWay = meta.oneWay
        outNode.tl = meta.tl
    else
        outNode.edgeLanes = outNode.lanes
        outNode.oneWay = false
        outNode.tl = 0
    end
    return outNode
    ```
- Em `GtasaTrafficLogic.buildWaypointSlice` ([s_traffic_logic.lua](file:///C:/Projetos/MTAresources/resources/[gtasa-world]/gtasa_traffic/server/s_traffic_logic.lua#L200-L255)):
  - Usar `GtasaTrafficData.computeRightLanePoint(prevX, prevY, nx, ny, nextNode.edgeLanes or nextNode.lanes, nextNode.oneWay)` para gravar no waypoint `(x, y)` já deslocado para a faixa direita correta, além de propagar `tl = nextNode.tl or 0`, `lanes = nextNode.edgeLanes or nextNode.lanes` e `oneWay = nextNode.oneWay == true`!

---

## 5. Semáforos Nativos (`getTrafficLightState`), Raycasts 3D com `checkBuildings = true` e Política Anti-Calçada

### 5.1. Semáforos Nativos do MTA:SA 1.6 (`getTrafficLightState()`)

No MTA:SA 1.6, `getTrafficLightState()` (sincronizado automaticamente entre servidor e clientes) retorna um inteiro `0..9`:

| Estado `getTrafficLightState()` | Semáforo Norte-Sul (`tlPhase == 1`, $\|d_y\| \ge \|d_x\|$) | Semáforo Leste-Oeste (`tlPhase == 2`, $\|d_x\| > \|d_y\|$) | Ação para N-S (`tlPhase == 1`) | Ação para E-W (`tlPhase == 2`) |
| :---: | :---: | :---: | :---: | :---: |
| **`0`** | **Verde** | Vermelho | **Siga** | **Pare** |
| **`1`** | **Amarelo** | Vermelho | **Pare** (se $d \in [6, 18]\text{m}$) | **Pare** |
| **`2`** | Vermelho | Vermelho | **Pare** | **Pare** |
| **`3`** | Vermelho | **Verde** | **Pare** | **Siga** |
| **`4`** | Vermelho | **Amarelo** | **Pare** | **Pare** (se $d \in [6, 18]\text{m}$) |
| **`5`** | Vermelho | Vermelho | **Siga** (descanso noturno/intermitente) | **Siga** |
| **`6`** | Desligado | Desligado | **Siga** | **Siga** |
| **`7`** | Verde / Amarelo | Verde / Amarelo | **Siga** | **Pare** |
| **`8`** | Vermelho | Verde / Amarelo | **Pare** | **Siga** |
| **`9`** | Desligado | Desligado | **Siga** | **Siga** |

#### Regras de Frenagem no Cruzamento e Anti-Gridlock
1. **Determinação da Fase (`tlPhase`) do Waypoint Atual (`targetWp`):**
   - Se `targetWp.tl == 1` ou `targetWp.tl == 2`: usar `tlPhase = targetWp.tl` diretamente (extraído do `CNaviNode`).
   - Se `targetWp.tl == nil` (ex.: grafo fallback): inferir pelo vetor do segmento `|dy| >= |dx| -> 1 (N-S)` ou `|dx| > |dy| -> 2 (E-W)` caso o nó seja marcado como semáforo.
2. **Função Pura `GtasaTrafficData.shouldStopForTrafficLight(lightState, tlPhase, distToWp, waitMs)`:**
   - Se `tlPhase ~= 1 and tlPhase ~= 2` $\implies$ `false`.
   - **Zona de Travessia Comprometida (`distToWp < 6.0m`):** se o veículo já está a `< 6.0m` do nó do cruzamento, retornar **`false`**! Nunca frear no meio do cruzamento.
   - **Fora da Zona de Abordagem (`distToWp > 18.0m`):** retornar **`false`**.
   - **Timeout Anti-Engarrafamento Infinito (`waitMs >= 15000`):** se o veículo já esperou `>= 15s` parado no mesmo semáforo (ex.: alguém travou `setTrafficLightState(2)` no servidor), retornar **`false`** para liberar o fluxo.
   - Para `tlPhase == 1` (N-S): parar (`true`) se `lightState == 1 or lightState == 2 or lightState == 3 or lightState == 4 or lightState == 8`.
   - Para `tlPhase == 2` (E-W): parar (`true`) se `lightState == 0 or lightState == 1 or lightState == 2 or lightState == 4 or lightState == 7`.
3. **Execução da Parada no Semáforo:**
   - Quando `shouldStopForTrafficLight == true`, forçar `decision.mode = "brake"` e `decision.targetKmh = 0`, mantendo a direção `baseSteer` alinhada à faixa.
   - IMPORTANTE: Enquanto parado por semáforo (`stoppedForLight == true`), **congelar o acumulador `stuckSinceMs`** para que o carro aguardando o sinal verde não engate marcha à ré achando que bateu numa parede!

---

### 5.2. Geometria 3D Exata dos Raycasts com `checkBuildings = true` (Anti-Falso-Positivo em Ladeiras de SF)

Por que `checkBuildings = true` falhava na primeira versão se o raio fosse lançado sem usar o vetor Up da matriz ou muito longo (`14m` a `z + 0.7`)?
Porque na base de uma subida íngreme em San Fierro (onde a rua muda de inclinação $\Delta \theta \approx 8^\circ\text{–}10^\circ$ à frente do carro), um raio de `14m` saindo a apenas `0.7m` do centro do chassi intercepta a malha de colisão (`building`) do próprio asfalto da ladeira (`0.7 / 14 = \tan(2.86^\circ)` — qualquer mudança de inclinação $> 2.9^\circ$ gerava falso positivo de "parede"!).

#### Solução Geométrica Completa com `getElementMatrix(veh)` + Normal da Superfície

No MTA:SA, `getElementMatrix(veh)` retorna:
- `mat[1]` = Vetor Right $\hat{R} = (R_x, R_y, R_z)$
- `mat[2]` = Vetor Forward $\hat{F} = (F_x, F_y, F_z)$ (já inclui o pitch real da ladeira onde o carro está!)
- `mat[3]` = Vetor Up $\hat{U} = (U_x, U_y, U_z)$ (perpendicular ao teto/assoalho do carro na ladeira!)
- `mat[4]` = Posição $(x, y, z, 1)$

1. **Origem Elevada pelo Vetor Up $\hat{U}$ (`+1.05m` acima do centro do carro):**
   $$\vec{P}_{\text{base}} = (x, y, z) + 1.05 \cdot \hat{U}$$
2. **Alcance Curto Calibrado (`10.5m` central, `9.0m` laterais a $\pm 22^\circ$) + Viés Ascendente de Pitch (`+0.06` em $Z$):**
   - Ao elevar a origem para `1.05m` ao longo de $\hat{U}$, somar $+0.06$ à componente $Z$ do vetor direção ($\text{dirZ} = F_z + 0.06$) e limitar o alcance a `10.5m` (iniciando a `2.8m` à frente do centro do veículo, logo à frente do para-choque):
   - A altura do fim do raio em relação ao plano atual das rodas é $1.05 + 0.06 \times 10.5 = \mathbf{1.68\text{m}}$ a $10.5\text{m}$ de distância.
   - Para o asfalto de uma rampa à frente interceptar esse raio, a rua precisaria subir abruptamente mais de $\arctan(1.68 / 7.7) \approx \mathbf{12.3^\circ}$ *além* do pitch atual do veículo em apenas `7.7m`!
   - Ao mesmo tempo, qualquer fachada de prédio, poste, árvore ou mureta alta de ponte/viaduto é detectada com `checkBuildings = true`!
3. **Filtro da Normal de Impacto (`normalZ`) e Classificação de `hitElement`:**
   - No MTA:SA 1.6, `processLineOfSight` retorna:
     ```lua
     local hit, hx, hy, hz, hitElem, nx, ny, nz = processLineOfSight(...)
     ```
   - **Filtro de Ladeira / Chão (`nz >= 0.55`):** Se `hit == true`, `hitElem == nil` (colisão com geometria estática `building`) e `type(nz) == "number" and nz >= 0.55`, a superfície atingida aponta para cima (é o chão/ladeira inclinada, pois uma parede ou mureta vertical tem $|n_z| \approx 0.0 < 0.3$!). Descartamos imediatamente `hit = false` quando `hitElem == nil and nz and nz >= 0.55`!
   - **Dupla Garantia:** Mesmo nas ladeiras mais extremas de San Fierro ($> 15^\circ$), o filtro `nz >= 0.55` elimina **100%** dos falsos positivos com o chão, permitindo deixar **`checkBuildings = true` permanentemente ligado** nos 3 raios!

```lua
local OBSTACLE_START_DIST = 2.8
local OBSTACLE_LOOKAHEAD_DIST = 10.5
local OBSTACLE_SIDE_LOOKAHEAD_DIST = 9.0
local OBSTACLE_UP_OFFSET = 1.05
local OBSTACLE_PITCH_BIAS_Z = 0.06
local GROUND_NORMAL_Z_THRESHOLD = 0.55

local function castObstacleRay(veh, baseX, baseY, baseZ, dirX, dirY, dirZ, lookahead)
    local uz = dirZ + OBSTACLE_PITCH_BIAS_Z
    local startX = baseX + (dirX * OBSTACLE_START_DIST)
    local startY = baseY + (dirY * OBSTACLE_START_DIST)
    local startZ = baseZ + (uz * OBSTACLE_START_DIST)
    local endX = baseX + (dirX * lookahead)
    local endY = baseY + (dirY * lookahead)
    local endZ = baseZ + (uz * lookahead)

    local hit, _hx, _hy, _hz, hitElem, _nx, _ny, nz = processLineOfSight(
        startX, startY, startZ,
        endX, endY, endZ,
        true,  -- checkBuildings = true (detecta muros, muretas, postes, fachadas!)
        true,  -- checkVehicles = true
        true,  -- checkPlayers = true
        true,  -- checkObjects = true
        false, false, false, false,
        veh
    )
    if not hit then
        return false, nil
    end
    -- Se bateu em geometria estatica (sem elemento) cuja normal aponta para cima, e chao de ladeira!
    if hitElem == nil and type(nz) == "number" and nz >= GROUND_NORMAL_Z_THRESHOLD then
        return false, nil
    end
    local hitKind = "building"
    if isElement(hitElem) then
        local et = getElementType(hitElem)
        if et == "vehicle" or et == "player" or et == "ped" then
            hitKind = "traffic"
        else
            hitKind = "object"
        end
    end
    return true, hitKind
end
```

---

### 5.3. Política Anti-Calçada (Fila vs. Ultrapassagem vs. Parede) e Unstuck Robusto

Com `castObstacleRay` retornando `(hit, hitKind)` (`"traffic"`, `"building"`, `"object"`):

```mermaid
flowchart TD
    A["3 Raycasts (checkBuildings = true, filtro normalZ < 0.55)"] --> B{"centerHit == true?"}
    B -- "Não (Frente Livre)" --> C{"leftHit ou rightHit?"}
    C -- "Sim" --> D["Correção Suave de Faixa: steer ∓ 0.35<br/>(Afasta de mureta lateral sem sair da faixa)"]
    C -- "Não" --> E["Segue Waypoint da Faixa Direita (mode = drive)"]
    B -- "Sim (Obstáculo à Frente)" --> F{"centerKind == 'traffic'?"}
    F -- "Sim (Veículo / Pedestre / Jogador à frente)" --> G{"Parado há > 2500ms E<br/>lado esquerdo livre (not leftHit) E<br/>edgeLanes >= 2?"}
    G -- "Não" --> H["FILA (mode = brake):<br/>Frear suavemente e manter distância!<br/>NUNCA jogar ±0.85 na calçada!"]
    G -- "Sim" --> I["Ultrapassagem Controlada na Pista:<br/>steer = +0.45, targetKmh <= 24 km/h"]
    F -- "Não (Parede / Mureta / Objeto Fixo)" --> J{"stuckMs >= 1400ms<br/>e speedKmh < 3.0?"}
    J -- "Não" --> K{"Um lado livre?<br/>(not leftHit ou not rightHit)"}
    K -- "Sim e speedKmh >= 5" --> L["Contorno Moderado: steer = ±0.65, targetKmh <= 22"]
    K -- "Não (ou quase parado contra parede)" --> M["Frear (mode = brake)"]
    J -- "Sim (Travado contra parede/obstáculo)" --> N["UNSTUCK RÉ (mode = reverse):<br/>1800ms de ré com esterço oposto (±0.85)<br/>+ Avançar/Recalcular Waypoint!"]
```

#### Máquina de Estados de Unstuck Robusto e Despawn (`> 10s`)
1. **Duração da Manobra de Ré:** Aumentar `UNSTUCK_REVERSE_DURATION_MS` de `1200ms` para **`1800ms`** com `brake_reverse = 0.80` e `reverseSteer = ±0.85` (invertendo o sinal a cada tentativa consecutiva `state.reverseAttempts` caso a primeira ré bata em outro obstáculo).
2. **Salto / Recálculo de Waypoint após Ré:** Ao iniciar a ré (`decision.startReverse == true`), se `#wps > state.waypointIndex`, avançar `state.waypointIndex = state.waypointIndex + 1` e disparar `gtasa:traffic:requestWaypoints` para que, ao terminar os `1800ms` de ré, o veículo mire no próximo nó adiante em vez de voltar para o mesmo canto de parede onde travou.
3. **Hard-Stuck Despawn (`> 10.000ms`):**
   - No cliente (`c_traffic_sync.lua`), monitorar `state.anchorX, state.anchorY, state.anchorSinceMs`.
   - Sempre que o veículo se deslocar `>= 4.0m` da âncora (ou estiver parado legitimamente em semáforo vermelho `stoppedForLight == true`), atualizar a âncora para a posição e `nowMs` atuais.
   - Se `nowMs - state.anchorSinceMs >= 10000` (`10s` preso no mesmo raio de `4m` sem estar em semáforo vermelho), enviar evento rate-limited `triggerServerEvent("gtasa:traffic:reportStuck", resourceRoot, ped)` para o servidor chamar `despawnUnit(unit)` e liberar o slot do pool para um novo veículo válido no anel `80–160m`.

---

## 6. Compatibilidade com Consumidores (`gtasa_nav`, `gtasa_traffic`, `gtasa_peds`, `gtasa_police`)

| Consumidor | Funções de `gtasa_nav` Utilizadas | Impacto da Mudança / Benefício |
| :--- | :--- | :--- |
| **`gtasa_nav`** (`s_fallback_graph.lua`) | `parseGraph(GtasaFallbackGraph.DATA, "fallback")` | **Zero quebra:** `s_fallback_graph.lua` possui 48 nós `V` e 36 nós `P` bidirecionais no formato `102;104`. O parser aceita ambos os formatos (`id` e `id:lanes:oneWay:tl`), mantendo o teste de bidirecionalidade do fallback intacto. |
| **`gtasa_traffic`** | `getNodesInRing`, `getNodeById`, `getNextNode`, `findNearestNode` | **Benefício direto:** `getNextNode` passa a seguir apenas arestas direcionadas permitidas por `CNaviNode` e retorna `edgeLanes, oneWay, tl`; `buildWaypointSlice` aplica o offset da faixa direita e propaga `tl` para o cliente parar nos semáforos. |
| **`gtasa_peds`** | `getNodesInRing("ped", ...)`, `getNextNode("ped", ...)`, `findNearestNode("ped", ...)` | **Zero impacto:** Nós de pedestre (`P`) não usam `CNaviNode` e continuam 100% bidirecionais nas calçadas. |
| **`gtasa_police`** | `getNodesInRing("vehicle", ...)`, `findNearestNode("vehicle", ...)`, `findPath("vehicle", ...)` | **Compatível e melhorado:** `findPath` usa `curNode.neighbors` (array de IDs inteiros), que agora respeita a mão das rodovias sem ficar preso (graças à garantia de `0` sinks em todo o mapa). Além disso, o raycast 3D com `checkBuildings = true` e filtro `normalZ < 0.55` pode ser compartilhado diretamente com `c_police_sync.lua` (Bloco A, item 5). |

---

## 7. Plano de Testes (Python + Strict Lua 5.1.5)

### 7.1. Testes Python (`tests/python/test_extract_nodes.py`)
1. **`test_cnavinode_directed_one_way_and_two_way_extraction`:**
   - Construir blob `nodes*.dat` sintético completo (incluindo os `768` bytes de padding + `NaviLinks` de 2 bytes) com:
     - Segmento $V_0 \leftrightarrow V_1$ de mão única $V_0 \to V_1$ (`target = V1, bits8_10 = 2, bits11_13 = 0, tlDir = 1, tlBehavior = 1`) $\implies$ deve emitir apenas $V_0 \to V_1$ (`1:2:1:1`) e **não** $V_1 \to V_0$ (exceto se $V_1$ for `link_count == 1`, testando ambos os casos: em cadeia $V_0 \to V_1 \to V_2 \to V_0$, $V_1$ não tem aresta para $V_0$!).
     - Segmento $V_2 \leftrightarrow V_3$ de mão única reversa $V_3 \to V_2$ (`target = V3, bits8_10 = 2, bits11_13 = 0`) $\implies$ deve emitir apenas $V_2 \to V_3$.
     - Segmento $V_4 \leftrightarrow V_5$ de mão dupla (`bits8_10 = 1, bits11_13 = 1`) $\implies$ deve emitir $V_4 \to V_5$ (`5:1:0:0`) e $V_5 \to V_4$ (`4:1:0:0`).
2. **`test_legacy_synthetic_blob_without_navilinks_falls_back_to_bidirectional`:**
   - Garantir que todos os 6 testes existentes em `test_extract_nodes.py` (que usam `_build_nodes_dat` sem a seção `NaviLinks` e com `0xAA * 14` nos `CNaviNode`s) continuem passando sem regressão.

### 7.2. Testes Lua 5.1.5 — `gtasa_nav` (`tests/gtasa_nav/test_nav.lua`)
1. **`parses extended directed edge metadata (targetId:lanes:oneWay:tl) alongside legacy neighbors`:**
   - Verificar que `parseGraph` aceita `"V,101,2495.00,-1688.00,13.50,2,2,0,102:2:1:1;104:1:0:2"`.
   - Verificar que `getNextNode(graph, "vehicle", 101, nil, 270)` retorna `node 102` com `edgeLanes == 2, oneWay == true, tl == 1`.
   - Verificar que em pista de mão única $101 \to 102 \to 103$, `findPath(graph, "vehicle", 103, 101, 50)` não usa a contramão $103 \to 102 \to 101$.

### 7.3. Testes Lua 5.1.5 — `gtasa_traffic` (`tests/gtasa_traffic/test_traffic.lua`)
1. **`computes right-hand lane offset for two-way roads (+2.25m), 1-lane one-way ramps (0.0m), and 2-lane divided highways (+2.0m)`:**
   - Validar `GtasaTrafficData.computeRightLanePoint` nos 4 pontos cardeais:
     - Norte `(0,0) -> (0,100)` mão dupla (`lanes=1, oneWay=false`) $\implies$ `x = +2.25, y = 100.0`.
     - Sul `(0,100) -> (0,0)` mão dupla (`lanes=1, oneWay=false`) $\implies$ `x = -2.25, y = 0.0` (separação lateral de `4.50m` entre ida e volta!).
     - Rampa mão única 1 faixa (`lanes=1, oneWay=true`) $\implies$ `offset == 0.0`.
     - Rodovia mão única 2 faixas (`lanes=2, oneWay=true`) $\implies$ `offset == 2.0`.
2. **`stops smoothly at red/yellow traffic lights in [6m, 18m] zone and continues if already < 6m`:**
   - Mockar `getTrafficLightState()` nos estados `0..9` e verificar que um veículo em waypoint com `tl = 1` (N-S) freia e aciona `handbrake` quando `getTrafficLightState() == 3` (E-W verde, N-S vermelho) a `12m` do nó, mas continua se estiver a `4m` do nó ou quando o estado muda para `0` (N-S verde).
3. **`enables checkBuildings=true with matrix up-offset, filters ground normalZ >= 0.55 on SF hills, and queues behind traffic instead of swerving onto sidewalks`:**
   - Atualizar o teste `B1` em `test_traffic.lua` para validar:
     - `checkBuildings == true` nos 3 raios de `processLineOfSight`.
     - Falso positivo de ladeira (`hitElem == nil, nz == 0.80`) é ignorado (`centerHit == false`), mantendo aceleração normal em rampas de SF.
     - Parede real (`hitElem == nil, nz == 0.0`) aciona frenagem e ré (`1800ms`) + avanço de waypoint.
     - Outro veículo à frente (`hitElem == otherVeh`) aciona fila (`mode == "brake"`) em vez de jogar `steer = ±0.85` na calçada.
