# Wave Warp para Aseprite

Extensão para o Aseprite que cria **animações de distorção em onda com sombreamento**
a partir de um único sprite: bandeiras, cordas, cabelo, capas, fogo, fantasmas,
reflexos na água, calor... Inspirada no efeito *Wave Warp* do After Effects e com as
mesmas funcionalidades da extensão Wave Warp do Devkidd, mais algumas que os usuários
dela pediram.

![demo](docs/demo.gif)

> Projeto independente, escrito do zero. Não é afiliado ao Devkidd nem à Adobe.

## Instalação

1. Baixe `dist/wave-warp.aseprite-extension` (ou gere com `./build.sh`).
2. No Aseprite: **Edit > Preferences > Extensions > Add Extension** e escolha o arquivo
   (ou dê dois cliques no arquivo).
3. Requer Aseprite **1.3** ou mais novo.

## Como usar

1. Selecione uma ou mais camadas (grupos também funcionam) e vá até o frame de origem.
2. Abra **Edit > FX > Wave Warp...**
3. Ajuste os parâmetros nas abas **Wave**, **Edges**, **Light**, **Frames** e **Presets**,
   acompanhando a **prévia animada ao vivo**. Use a rolagem quando o conteúdo
   ultrapassar o espaço disponível.
4. Clique em **Generate**. Tudo é feito em uma única transação: um `Ctrl+Z` desfaz.
5. **Reset** restaura os parâmetros padrão.

## Funcionalidades

| Grupo | Controles |
|---|---|
| **Tipos de onda** | Sine, Square, Triangle, Sawtooth, Circle, Semicircle, Uncircle, Noise, Smooth Noise |
| **Onda** | Wave Height (amplitude em px), Wave Width (comprimento em px), Direction (0° = cima, 90° = direita), Wave Speed (ciclos por loop; negativo inverte), Phase, Noise Seed |
| **Pinning** | None, All Edges, Center, Horizontal Edges, Vertical Edges, Top / Bottom / Left / Right Edge + **Pin Falloff** (quão rápido a onda ganha força a partir do ponto fixo) |
| **Renderização** | Bordas: Transparent / Clamp / **Wrap** (sem buracos em sprites de tela cheia); Anti-aliasing opcional (amostragem bilinear) |
| **Sombreamento** | Luz e sombra em tempo real calculadas pela inclinação da onda; modos **Smooth** e **Detailed** (faixas quantizadas, estilo pixel art); Light Angle, Highlight %, Shadow %, Detail Bands, cor da luz e da sombra |
| **Animação** | Número de frames, duração (ms); **Source**: *Generate from current cel* (cria a animação a partir de um frame) ou *Apply to existing frames* (aplica sobre uma animação existente, permitindo **empilhar efeitos**) |
| **Presets** | Prontos (Flag, Rope, Hair/Cape, Fire, Ghost tail, Water reflection, Heat haze, Jelly wobble, Glitch) e presets do usuário (Save / Load / Delete), salvos nas preferências do Aseprite |
| **Prévia** | Animada, com Play/Pause, frame anterior/próximo, zoom (Fit, 1x–8x), fundo xadrez |

Outros detalhes:

- **Loop perfeito**: com Wave Speed inteiro, o último frame emenda no primeiro, inclusive
  com os tipos Noise/Smooth Noise (o ruído evolui de forma periódica no tempo).
- Funciona em **RGB, Grayscale e Indexed** (no modo indexado as cores são mapeadas para
  a paleta mais próxima).
- Várias camadas selecionadas ficam **sincronizadas** (a onda é calculada em coordenadas
  do sprite), e a opacidade de cada cel é preservada.
- Começa no frame atual: frames anteriores não são tocados; frames que faltarem são criados.

### Dicas

- **Direction** é a direção em que a onda *viaja*; os pixels se deslocam perpendicularmente
  a ela. 90° = onda horizontal com deslocamento vertical (bandeira); 0°/180° = deslocamento
  horizontal (fogo, cabelo, reflexo).
- Para empilhar dois efeitos: gere o primeiro normalmente, depois troque **Source** para
  *Apply to existing frames* e gere o segundo.

## Desenvolvimento

```
src/core.lua      matemática das ondas, pinning, amostragem e sombreamento (Lua puro)
src/plugin.lua    comando do menu, diálogo, prévia e geração dos frames
tests/            mock da API do Aseprite + testes (lua5.4 tests/run.lua)
build.sh          gera dist/wave-warp.aseprite-extension
```

```bash
lua5.4 tests/run.lua
```

```bash
./build.sh
```
