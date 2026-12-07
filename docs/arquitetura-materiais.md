# Arquitetura de materiais

Proposta para o sistema de materiais no estilo Noita, encaixada na simulação que já existe. Este texto decide o modelo. Não altera `scripts/sim/` nem os testes.

A grade tem 320×180, chunks de 20, `y + 1` para baixo. Cada `step()` corre uma das quatro cores de chunk (`(cx & 1) | ((cy & 1) << 1)`), só nos chunks acordados. Dentro do chunk a varredura é de baixo para cima, da esquerda para a direita. O chunk escreve as próprias células e apenas lê o vizinho. Travessia de fronteira entra no buffer `_outgoing` e só é aplicada na transferência serial do fim da fase. Célula não vazia escrita no tick fica em `last_updated_tick` e não anda de novo. `extra` é um byte por célula.

## Decisões

- Há duas categorias: **imóvel** e **móvel**. O móvel é **grão** ou **fluido**. Fogo, fumaça e lava são comportamentos em cima desses subtipos.
- A gravidade é **acumulação de velocidade em ponto fixo**, gasta numa **marcha célula a célula para baixo**, no único update daquele pixel. A marcha para na primeira célula que não pode entrar e na fronteira do chunk. Subida e lado continuam em um passo.
- Densidade, atrito, escala de gravidade, velocidade terminal, ângulo de repouso e elasticidade são campos do material. No fluido entram também viscosidade e spread. Coeficiente de desmoronamento, spread do grão, vazão e distância de fluxo são derivados. Velocidade lateral é estado da célula.
- A troca por densidade substitui os `if` de pares. Só o móvel mais denso inicia a troca. O chunk de destino resolve o conflito no commit serial, com o desempate que já existe. Um pixel que entrou neste tick não atualiza de novo.
- A primeira fatia é a tabela de definição mais essa regra de densidade, ainda com um passo por update e sem canal de velocidade.

## Categorias

`VAZIO` é ausência de material, não uma categoria.

**Imóvel.** Pedra, tijolo e, com o mesmo encaixe, metal, concreto e madeira estrutural. Ocupa a célula e bloqueia quem se move. A varredura não integra imóvel: o `match` de hoje que ignora pedra e tijolo continua certo. Um evento posterior (fogo, lava, quebra) troca o id por um móvel pela escrita normal. Essa escrita carimba `last_updated_tick` e acorda o chunk; o pixel novo espera a próxima visita do chunk. Corpo rígido que cai inteiro fica na ponte de física já prevista (`wake_rect` / `set_cell`), fora do autômato.

**Móvel.** Há dois subtipos e só esses dois.

- **Grão.** Areia e neve. Cai, empilha, desmorona na diagonal quando a pilha passa do repouso. Não escorre na horizontal por cima de um piso.
- **Fluido.** Água, e no mesmo subtipo os gases e a lava. Cai ou sobe conforme o sinal da gravidade, depois tenta diagonal e um passo lateral.

Fogo, fumaça e lava não abrem categoria nem subtipo. Fogo e fumaça são fluidos com gravidade negativa e um comportamento. Lava é fluido viscoso com um comportamento de solidificar. Vapor, que já existe, é fluido com o comportamento de condensar.

| Id atual | Categoria | Subtipo | Comportamento |
| --- | --- | --- | --- |
| Pedra, tijolo | imóvel | — | nenhum |
| Areia, neve | móvel | grão | nenhum |
| Água | móvel | fluido | nenhum |
| Fogo | móvel | fluido | fogo |
| Vapor | móvel | fluido | condensar |

Metal, concreto e madeira estrutural entram depois como ids imóveis, sem código de movimento novo. Fumaça e lava entram depois como fluidos com comportamento.

## Gravidade

**Método:** acumulação de velocidade em ponto fixo e marcha célula a célula para baixo, dentro da única visita daquele pixel.

Há uma gravidade global `g` (eixo +y) e uma `gravity_scale` por material. Na visita:

1. `vy += g * gravity_scale`, no mesmo ponto fixo.
2. Cortar `vy` na velocidade terminal do material, com sinal.
3. Gastar a parte inteira de `vy` para baixo, um célula por vez, no máximo `MAX_FALL_STEPS` (4).
4. Cada passo olha só a próxima célula. Imóvel barra. Vazio aceita. Móvel mais leve aceita troca. Qualquer outra célula para a marcha.
5. Na fronteira do chunk a marcha para e enfileira **um** passo. O resto da velocidade vai com o pixel e só é gasto quando o chunk de destino correr a própria cor.

Formato, quando o canal existir: `vx` e `vy` em dezesseis avos de célula, inteiros de 8 bits com sinal (cabe ±7 células; o teto de 4 fica folgado). Dois bytes por célula, cerca de 115 KB na grade atual. Não usar o byte `extra`: ele já guarda vida, direção ou espera. Imóvel e vazio ficam com velocidade zero. `BorderMove` carrega `vx` e `vy` junto com id e `extra`.

A marcha para baixo casa com a varredura de baixo para cima. O de baixo já andou; o de cima cai no espaço que ficou. Um salto até o destino furaria piso de uma célula e canto. Por isso a marcha visita cada célula do segmento reto. O passo diagonal de deslizamento continua a ser um único passo, como hoje, e não uma reta longa.

Subir e andar para o lado ficam em **um** passo por visita. A varredura ainda não passou pela célula de cima nem pela da direita. Uma marcha nessas direções apagaria pixels que ainda não atualizaram, ou dependeria de ignorar `last_updated_tick`. Gás com terminal alto sobe um célula por visita, não quatro. A velocidade alta, nesse caso, significa subir em toda visita do chunk, não atravessar o chunk.

O chunk do pixel só é visitado uma vez a cada quatro quadros. A aceleração soma nessa visita, não nos quadros em que outra cor corre. Somar `g` todo quadro deixaria a velocidade quatro vezes à frente dos passos que o pixel realmente pode dar. Terminal padrão dos materiais atuais é **1 célula por visita**, para a queda continuar com o ritmo de hoje. O teto 4 existe para uma queda longa futura. Esse teto também limita o custo: no pior caso, uma cor inteira acordada faz dezenas de milhares de sondagens, baratas perto da chamada GDScript que a varredura já paga. A marcha interna não aloca `BorderMove`. Objeto novo só na travessia de fronteira, como hoje.

Pixel apoiado, com elasticidade zero, zera `vy` e não reescreve a célula. Chunk apoiado continua podendo dormir quando a própria cor corre e nada muda. Reescrever velocidade parada manteria a grade acordada para sempre.

A limpeza antecipada da origem continua só na descida reta para vazio, que já permite à coluna de cima cair no mesmo passe e que a rejeição devolve se a origem ainda está vazia. Troca e diagonal esperam o commit. A marcha dentro do chunk limpa a origem uma vez, no destino final interno, para a coluna de cima ver o vazio. Não limpa um caminho que entra noutro chunk.

O pull da primeira linha (`_maybe_pull` / `_departed`) permanece: um móvel com `gravity_scale` positiva, copiado uma célula para baixo, solto só quando a cor de origem corre. A marcha não cruza a fronteira com mais de um passo, então a janela de massa continua de um pixel (os testes da coluna murada aceitam 15 ou 16 grãos enquanto o pull está pendente).

## Grão

Campos guardados na definição do material, iguais para todos os pixels daquele id:

| Campo | Papel |
| --- | --- |
| `density` | Inteiro. Quem é mais denso pode trocar com quem é mais leve. |
| `friction` | 0 a 100. Freia `vx` e entra no desmoronamento. |
| `gravity_scale` | Multiplica `g`. Areia e neve usam 1. |
| `terminal_velocity` | Teto de `\|vy\|` em células por visita. |
| `angle_of_repose` | Inclinação estável, em células de altura por célula de largura. 1 é a diagonal de 45° que a areia já faz. |
| `elasticity` | Fração de `vy` devolvida no impacto. Areia e neve ficam em 0. |

Derivados, sem campo próprio:

- **Coeficiente de desmoronamento.** Se a queda local passa de `angle_of_repose`, a chance de escorregar na diagonal é `100 - friction`. Areia com atrito 0 escorrega sempre. Neve com atrito 70 escorrega 30% do tempo, no lugar de `SNOW_SLIDE_PERCENT`. Abaixo do ângulo, a chance é zero.
- **Spread do grão.** É o alcance dessa diagonal, uma célula enquanto o repouso for ≥ 1. Grão não anda na horizontal sobre piso: embaixo e nas diagonais de baixo ocupadas, ele para. Isso é o que a areia já faz.

Estado da célula, não do material:

- **Velocidade lateral** (`vx`). Nasce no escorregamento e, se um dia a elasticidade for maior que zero, no quique. O atrito a reduz na visita. Não há um `vx` fixo na definição.

`extra` no grão, enquanto não existe canal de velocidade, continua sendo a espera da neve. Essa espera é o substituto atual de uma `vy` fracionária: a neve anda, depois conta `SNOW_DELAY` visitas. A fatia da velocidade aposenta esse contador; a areia com terminal 1 e `g` que já completa uma célula na primeira visita preserva a queda de hoje.

Valores que mantêm os testes de areia e neve:

| | densidade | atrito | repouso | terminal | escala | elasticidade |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Areia | 40 | 0 | 1 | 1 | 1 | 0 |
| Neve | 20 | 70 | 1 | 1 | 1 | 0 |

Neve (20) não entra em água (30). Areia (40) entra. As duas entram em vapor (5).

## Fluido

Um fluido convincente nesta grade é o que a água já esboça, com números na definição: cai pela gravidade, lembra o lado em que escorre, espalha um passo quando a descida falha, e deixa o mais denso afundar. Isso nivela um lago em muitos ticks. Não faz tubo em U sob pressão nem gota redonda.

Campos guardados:

| Campo | Papel na primeira leitura |
| --- | --- |
| `density` | Troca e flutuação. |
| `viscosity` | 0 a 100. Segura o escorrimento. |
| `spread` | 0 a 100. Chance base de tentar o lateral quando descida e diagonal falharam. |
| `elasticity` | Existe no móvel. Líquido normal fica em 0. |
| `gravity_scale` | 1 na água, negativo no gás. |
| `terminal_velocity` | Teto da queda, como no grão. |

A chance efetiva do lateral é derivada: `spread * (100 - viscosity) / 100`. Água com spread 100 e viscosidade 0 tenta sempre, como hoje. Não há campo separado de vazão nem de distância de fluxo: a vazão é essa chance, e a distância é um célula. O bit de direção continua em `extra` (água já guarda isso).

Ficam de fora até uma fatia própria, porque cada um quebra o modelo ou não muda o aspecto desta primeira água:

- **Pressão.** Empurrão hidrostático e tubo em U pedem uma propagação que atravessa vários chunks no mesmo tick. Isso escreve fora do dono ou exige um segundo passe global. O xadrez não tem esse passe.
- **Compressibilidade.** A célula tem um material. Guardar compressão convida dois ocupantes ou uma densidade empilhada na mesma célula.
- **Tensão superficial.** Conta a vizinhança para segurar gota. É uma regra a mais, cara em leitura, e a água que escorre e assenta não depende dela.
- **Distância de fluxo maior que uma célula.** Para a direita a varredura ainda não visitou essas células; para o outro chunk a posse não é nossa.

| | densidade | viscosidade | spread | terminal | escala | elasticidade |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Água | 30 | 0 | 100 | 1 | 1 | 0 |
| Vapor | 5 | 0 | 70 | 1 | −1 | 0 |
| Fogo | 8 | 0 | 0 | 1 | −1 | 0 |
| Fumaça (futura) | 4 | 0 | 70 | 1 | −1 | 0 |
| Lava (futura) | 50 | 80 | 100 | 1 | 1 | 0 |

Spread 70 do vapor é o `VAPOR_SPREAD_PERCENT` atual. Fogo não escorre para o lado; só sobe e usa a diagonal de subida, como o update atual. Lava com viscosidade 80 e spread 100 escorre 20% das visitas.

## Comportamentos

Comportamento é uma etiqueta na definição mais regras de reação. O movimento não ganha um ramo por material. O update de um móvel faz, nesta ordem: reações do comportamento, integração do subtipo (grão ou fluido), e, se o pixel ainda está na célula, o decaimento da vida em `extra`.

**Fogo** (fluido, escala −1, densidade 8). `extra` é a vida, já sorteada na pintura (80 a 149). A cada visita a vida cai 1. Em zero, a célula volta a vazio e não sobe. Espalha por reação, não por categoria: na vizinhança de 4, água vira vapor e a vida do fogo perde 24, que é o fervura atual. Emissão de fumaça, quando o id existir, é outra reação que tenta uma célula vazia vizinha; o produto é carimbado e não anda neste tick. Subir é a gravidade negativa, um passo.

**Fumaça** (fluido, escala −1, densidade 4). O mesmo integrador do vapor. A vida em `extra` chega a zero e a célula vira vazio. Não condensa em água. Dissipar é a reação de fim de vida, distinta da do vapor.

**Lava** (fluido, densidade 50, viscosidade alta). Cai e escorre pouco pelo integrador de fluido. `extra` guarda calor. A reação de solidificar, ao lado de água ou quando o calor acaba, troca o id por pedra. Pedra é imóvel: a escrita carimba, e ela não cai na mesma visita. Lava é mais densa que areia, então afunda na areia e na água pela regra geral.

**Vapor** permanece o comportamento de condensar: vida zero vira água, com o bit de direção `x & 1`, como hoje. O movimento de subir é a escala negativa, compartilhada com fogo e fumaça.

Reação que acerta outra célula do mesmo chunk usa a escrita local e carimba o produto. Reação que acerta outro chunk entra no buffer como `CONVERT`. O destino só aceita se o id ainda é o esperado (hoje, água no fervura). Ordem no commit: a conversão perde para descida reta, para o outro vertical e para a diagonal, que é o rank 3 já usado.

A lista de reações fica indexada pelo id que está atualizando, com poucos vizinhos. O pixel não percorre uma matriz de todos os pares. Acrescentar lava é uma linha nessa lista e um `MaterialDef`, sem um `if` novo dentro de `_try_move`.

## Interações

A entrada numa célula deixa de ser a lista de pares em `_enter_mode`. A pergunta é só categoria e densidade:

1. Destino vazio: entra.
2. Destino imóvel: bloqueia. Queimar ou derreter é reação, e o móvel não "entra" no imóvel.
3. Destino móvel mais leve: troca. O deslocado volta para a origem com o `extra` e a velocidade dele, e fica carimbado.
4. Destino da mesma densidade ou mais denso: bloqueia. Dois grãos iguais empilham. O mais leve não inicia troca.

A flutuação é essa regra mais a escala negativa. O gás sobe para o vazio. Quem empurra um gás para cima, na prática, é o líquido ou o grão mais denso caindo nele na visita do mais denso. O gás não troca ao subir contra água ou areia. Os dois lados de um par são cores de chunk diferentes, ou, no mesmo chunk, o de baixo corre primeiro. Se o leve também trocasse, o par trocaria duas vezes e voltaria ao lugar.

Isso alarga o que os pares atuais permitem, de propósito. Areia, neve e água passam a trocar com fogo (densidade 8). Água passa a trocar com vapor (densidade 5). Neve continua em cima da água. Areia continua afundando na água. Fogo continua entrando no vapor. Imóvel continua bloqueando tudo.

Não há cadeia de deslocamento. Areia que cai na água troca com aquela água e para. A água não é empurrada para o lado no mesmo tick. Uma cadeia escreveria várias células, algumas noutro chunk, e furaria o "um ocupante, resolvido pelo destino".

Um material por célula. Troca é a única forma de dois pixels mudarem de lugar. Falha de commit não deixa os dois no destino.

O buffer continua a transferência serial no fim da fase. O agrupamento lógico é por chunk de destino: aquele chunk é o dono da célula disputada e aceita no máximo um pixel (`claimed`). O desempate não muda: descida reta, depois outro vertical, depois diagonal, depois conversão; no mesmo rank, origem mais baixa (y maior), depois x menor. Densidade não reordena a fila. Ela só decide se a proposta pode ser feita. Dois pedidos válidos para a mesma célula seguem esse rank, já coberto pelos testes de diagonal e de descida contra diagonal.

Pixel escrito neste tick, inclusive o que acabou de chegar no commit e o que a troca devolveu à origem, não corre de novo. A marca é `last_updated_tick`.

Threads ficam para depois. A primeira etapa do commit continua serial e de uma thread só. O xadrez já separa o trabalho: chunks da mesma cor não compartilham aresta (o vizinho imediato tem outra cor; a mesma cor está a pelo menos dois chunks, 40 pixels). Uma varredura paralela futura só é válida se cada chunk tiver a própria lista de saída e o próprio sorteio, e se ninguém escrever `_departed`, `last_updated_tick` ou célula alheia antes do commit. O pull grava `_departed` na origem durante o commit; isso tem de continuar depois que todos os scans da cor terminaram.

## O que quebra o xadrez e a posse

Estas mudanças desfazem o que a varredura, o buffer e os testes de fronteira garantem.

- Escrever, durante o scan, uma célula de outro chunk. O `_write` já recusa isso. Continuar a marcha do outro lado da fronteira no mesmo tick é esse erro.
- Ignorar `last_updated_tick` e deixar o pixel que entrou andar de novo. Para cima e para a direita, o destino ainda será visitado neste scan.
- Voltar o xadrez para a paridade do pixel. A cor é do chunk. Os dois paridades dentro do chunk de 20 andam na mesma cor; os testes de `(11, 10)` e `(30, 10)` fixam isso.
- Varrer de cima para baixo. A coluna deixa o grão de cima preso e o de baixo anda duas vezes no tick seguinte.
- Soltar mais de um passo para fora do chunk, ou esvaziar várias linhas do topo sem o pull de uma célula. Abre um buraco na costura ou duplica massa além da janela de um grão.
- Limpar a origem antes do commit em troca, diagonal ou lateral. A rejeição só devolve a descida reta se a origem ainda está vazia. Outro pixel ocupa o lugar e a massa some.
- Deixar o leve e o denso iniciarem a troca. O par desfaz o movimento.
- Empurrar uma cadeia de fluidos para abrir espaço.
- Somar gravidade nos quadros em que o chunk não corre, ou mover um pixel cuja cor não é a da fase.
- Tratar pressão, fluxo longo ou corpo rígido como movimento celular. Os três escrevem fora do dono no mesmo tick.
- Converter imóvel em móvel e integrá-lo na mesma visita, sem carimbo.
- Pintar ou apagar a origem de um pull sem `forget_cell`. A limpeza tardia de `_departed` apaga o que o jogador colocou.
- Paralelizar o commit com RNG global, um `_outgoing` compartilhado e dois destinos aceitando o mesmo pixel. O scan paralelo, se vier, continua entregando propostas; quem aceita é o destino, em série, até essa parte ser desenhada de novo.
- Acordar velocidade reescrevendo a célula parada. O chunk nunca dorme, e o custo deixa de seguir a região suja.

## Desempenho, concorrência e consistência

**Desempenho.** O custo que importa continua sendo visitar cada célula acordada da cor em GDScript, uma vez por fase. A definição do material é um índice por id, não uma busca. A reação é uma lista curta daquele id sobre quatro vizinhos. A marcha multiplica sondagens pelo terminal, com teto 4, e não aloca. Pressão e uma segunda varredura da grade ficam de fora. Dormir o chunk quando a própria cor não mudou nada continua obrigatório: uma pilha apoiada não pode pagar as quatro cores.

**Concorrência.** Não há thread nesta fatia. O ponto seguro para paralelizar depois é o scan dos chunks da mesma cor, porque eles não se tocam. O ponto inseguro é o commit: disputa por célula, `_departed` na origem alheia, carimbo e o sorteio xorshift único. Proposta duplicada do mesmo pixel (dois `_try_move` bem-sucedidos) também embaralha o dono; o update continua saindo no primeiro passo aceito.

**Consistência.** Um ocupante por célula. Troca simétrica proibida. Massa na costura com folga de um pixel, fechada pelo `_departed` na cor de origem. Rejeição não pisa em pintura (`forget_cell`). Marca de tick em toda escrita não vazia, inclusive commit, troca e produto de reação. Velocidade zerada quando o pixel está apoiado e a elasticidade é zero, para o sono bater com o que está na tela. Gravidade integrada só na visita. Imóvel que virou móvel espera o próximo tick.

## Primeira fatia

A menor mudança depois deste texto, ainda sem canal de velocidade e sem marcha de várias células:

1. Tabela `MaterialDef` para os oito ids atuais, com categoria, subtipo, comportamento e os campos guardados deste documento. Cor continua em `Materials.color_of`; a regra não lê cor.
2. `_enter_mode` passa a usar categoria e densidade. `_falls` passa a ser móvel com `gravity_scale` positiva, para o pull não puxar fogo nem vapor.
3. Os updates por id (areia, neve, água, fogo, vapor) ficam no lugar, ainda com um passo. `extra` guarda o mesmo que guarda hoje.
4. Testes novos para o que a densidade muda de verdade: areia afunda no fogo, água afunda no vapor, neve continua sobre a água, areia continua afundando na água, fogo continua entrando no vapor, pedra e tijolo continuam bloqueando. As asserções já existentes em `scripts/self_check.gd` permanecem.

Fora desta fatia: `vx`/`vy`, marcha, teto de 4 passos, fumaça, lava, metal, concreto, madeira, tabela de reações no lugar do fervura escrito à mão, e qualquer thread. O passo seguinte, quando esta fatia estiver verde, é o canal de velocidade e a marcha para baixo dentro do chunk, com terminal 1 nos materiais atuais e o mesmo commit serial.
