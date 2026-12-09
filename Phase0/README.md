# Shotport — Fase 0 (provas técnicas)

Provas pedidas no PLANO.md. O código que vale para o app já está no pacote da raiz
(`Sources/Capture`, `Recording`, `Studio`); aqui ficam a CLI de provas (`shot`) e o app Lab.

Rodado em 08 dez 2026 · MacBook Pro M4 Pro · macOS 27.2.1 · Xcode 27.2 · um monitor (Retina 3024×1964).

## Como rodar

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd ~/Developer/playground/shotport && swift test           # geometria, rolagem, zoom
cd Phase0 && swift build -c release
.build/release/shot scroll-sim 12                           # junção: rows × vision × auto
.build/release/shot offset-check                            # erro do Vision por tamanho de passo
.build/release/shot demo out/demo.mov 30                    # "gravação" sintética 1080p60 + eventos
.build/release/shot gif out/demo.mov out/demo.gif social
.build/release/shot zoom out/demo.mov out/demo.json out/demo-zoom.mp4
.build/release/shot sync <gravacao.mov> <x> <y>               # sincronia A/V da gravação do Lab (o Lab imprime x y)
cd Lab && ./build.sh                                        # app assinado com o certificado local
open "build.noindex/Build/Products/Release/Shotport Lab.app"
# ou sozinho: open -g -n "…/Shotport Lab.app" --args --run capture|scroll|autoscroll|record15|record600|overlay|signature --quit
```

Resultados do Lab vão para `~/Library/Application Support/Shotport-Lab/results.log` (imagens e vídeos em `out/`).

## Resultados

| Prova | Resultado |
|---|---|
| 1. Captura de área, pixel exato, < 150 ms | ✅ **clique → miniatura visível em 39 ms** (p95 46). Captura em si: `filter` 12 ms, `rect` 5 ms; tela toda 3024×1964 em 13 ms. Tamanho em pixels exato inclusive com seleção fracionária; área × recorte da tela toda feitos em seguida: **0 % de diferença**. ⚠️ `captureImage(in:)` (`rect`) arredonda para pontos inteiros (1 linha a mais com seleção em meio ponto) → padrão `filter`. `SCShareableContent` custa 41 ms e fica fora do clique. Só um monitor aqui: 2 monitores com escalas diferentes coberto só pelos testes de geometria. |
| 2. Captura com rolagem | ✅ no simulador: **12/12 páginas idênticas pixel a pixel** (1× e 2×, cabeçalho e rodapé fixos, passos de 2 % a 85 %) com a busca por linhas, 5,4 ms/quadro. O método do Capso (só Vision) acertou **0/12**: é exato até ~50 % de passo, mas a 85 % erra em média 518 px **sem avisar**. ⏳ Safari/Chrome/Slack/Xcode/Mail reais pedem a permissão (`--run autoscroll` com Acessibilidade, ou `scroll` rolando à mão). |
| 3. Gravação 1080p60 10 min, mic + áudio do sistema | ✅ 15 s: 57 quadros/s, **0 perdidos**, maior intervalo 33 ms, **18 % de um núcleo**, 18,7 MB. Sincronia (flash + bipe, correlação com o som): **áudio do sistema 0 ms** (−6 a +8), sem deriva; **microfone +48 ms constante** (latência de entrada; compensar com deslocamento fixo). 10 min interrompido aos 3 min a pedido (o teste pisca e bipa): até ali 0 quadros e 0 áudios perdidos. ⏳ Refazer os 10 min num modo silencioso. |
| 4. GIF de 30 s | ✅ vídeo sintético 1080p60: `social` (1080 px, 20 fps) **4,7 MB em 5,6 s**; `web` (720 px, 15 fps) 2,0 MB em 2,8 s; `maximum` (1920 px, 25 fps) 9,6 MB em 15 s. ⚠️ Comparação com o CleanShot não feita (não está instalado); ficar de olho em gifski depois se o tamanho incomodar. |
| 5. Zoom automático | ✅ 6 cliques → 2 trechos; molas criticamente amortecidas: **balanço 0**, panorâmica máx 1,1 recorte/s, escala máx 1,8×/s; render **3,9× mais rápido que o tempo real** (1800 quadros 1080p em 7,6 s, 52 MB de RAM). Conferido numa folha de contato (`out/zoom-sheet.png`). |
| 6. Overlay acima de tudo, sem roubar foco | ✅ parcial: painel `.screenSaver` não ativador visível em **20 ms**; com o Finder na frente, o Finder continua na frente. ⏳ Tela cheia, Mission Control, menu aberto e outro Space: testar à mão com o atalho **⌃⌥⌘S**. |
| 7. Certificado local + Gravação de Tela entre builds | ✅ permissão concedida continuou valendo depois de `./build.sh` (requisito `identifier "app.shotport.lab" and certificate root = H"3a7b0a2f…"`). |

## Achados

- **Rolagem: trocar o Vision por busca de linhas, com Vision só de reserva.** Conteúdo de tela rolado é idêntico pixel a pixel, então uma assinatura por linha (256 colunas amostradas, linhas lisas não contam como prova) e a melhor sobreposição dão o deslocamento exato. O `VNTranslationalImageRegistrationRequest` do Capso devolve um valor errado com confiança quando o passo passa de ~70 % da área, o que acontece num trackpad rápido com captura a cada 150 ms. O modo `auto` usa linhas e cai para o Vision só quando nada bate (vídeo, animação).
- O cabeçalho fixo não precisa de tratamento na junção: o corpo cresce pela parte de baixo de cada quadro novo, então o cabeçalho só aparece uma vez (o do primeiro quadro). O rodapé fixo sim (já tratado pelo código do Capso).
- Microfone chega ~48 ms depois do vídeo e do áudio do sistema, de forma constante: o Studio desloca a faixa do mic por esse valor (medir por aparelho na hora de gravar).
- O teste de gravação do Lab pisca e toca um bipe a cada 2 s: avisar antes de rodar e preferir um modo silencioso para durações longas.
- `SCShareableContent` é a parte lenta da captura; o `AreaCapturer` o lê ao abrir o overlay, não no clique.
- GIF: o encoder do ImageIO quantiza todos os quadros no fim; o Capso já resolve com cópia própria de cada quadro e limite de 600 quadros (reaproveitado).
