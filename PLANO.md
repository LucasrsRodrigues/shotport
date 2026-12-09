# Shotport — plano

> **Nome fechado em 08 dez 2026: Shotport** (família Shellport, Keyport, Pocketport, Wireport, Meetport, Clipport). Bundle id `app.shotport.mac`, dados em `~/Library/Application Support/Shotport`.

Captura de tela e gravação de tela nativas para macOS: captura de área, janela e rolagem, anotação, OCR, pin, gravação com webcam e um editor de vídeo com zoom automático. É a resposta da família Port ao **CleanShot X** (US$ 35 ou US$ 10/mês), ao Shottr e ao Cap. Usa o **Capso** (MIT, Swift 6) como referência técnica.

Mesmo stack da família: Swift 6, SwiftUI + AppKit, SwiftPM + XcodeGen, certificado local estável (permissão de Gravação de Tela precisa sobreviver aos builds). Design no Figma antes do código.

## Por que fazer (e não só usar o Capso)

| Capso hoje | Shotport |
|---|---|
| Coordinators gigantes no app (`CaptureCoordinator` 2,5 mil linhas, `RecordingCoordinator` 1,6 mil, `CaptureAllInOneToolbarWindow` 1,9 mil) | App fino; lógica em pacotes pequenos com testes, como nos outros Ports |
| Sem spotlight de tela, lupa, régua, URL scheme e Atalhos (estão no roadmap deles) | URL scheme + App Intents desde a v1; lupa e régua na captura |
| Nuvem só com bucket próprio (R2/S3/OSS/COS) | Sem nuvem no MVP; depois, S3/R2 próprio ou pasta sincronizada |
| Visual e marca próprios, banner de patrocínio | Visual da família Port, integrado com Clipport (capturas no histórico) e Meetport (capturar slide durante reunião) |
| macOS 15+ | macOS 26+ (ver decisões) |

O diferencial não é ter mais recursos que o CleanShot; é **leveza, acabamento da família e integração entre os Ports**, sem assinatura.

## Decisões fechadas (08 dez 2026)

- **Design aprovado** (Figma, 08 dez 2026) → Fase 0 começou no mesmo dia.

- **Nome:** Shotport.
- **Caminho:** app próprio no padrão Port, reaproveitando código do Capso de forma seletiva e com atribuição MIT. Não é um fork.

## Decisões em aberto

1. **macOS mínimo** — sugestão **26+** (Liquid Glass como nos irmãos, Foundation Models para nomear arquivos e texto alternativo); alternativa 15+ (paridade com o Capso, `SCRecordingOutput` já existe no 15).
2. **Editor de vídeo (Studio)** no MVP ou só na v1? Sugestão: v1, pois é a parte maior.
3. **Nuvem** — fora do MVP; decidir na v1 entre bucket próprio (S3/R2) e "salvar em pasta sincronizada" (iCloud Drive/Dropbox) gerando link.
4. ~~**Formato de projeto editável**~~ — **decidido na Onda 3:** sim, guardado no histórico (`History/projects/<id>.json` + `<id>-original.png`); reabrir pelo Histórico traz as anotações editáveis. Exportar como pacote `.shotport` fica para a v1.

## Arquitetura

```
Atalho global / barra de menu / URL scheme / App Intents
        │
        ▼
 CaptureHUD (All-in-One) ──► Seleção (área · janela · tela · rolagem · timer)
        │                                │
        │                   ScreenCaptureKit (SCScreenshotManager / SCStream)
        ▼                                ▼
 Gravação (SCStream + AVAssetWriter,   Imagem ──► Quick Access (miniatura flutuante)
 mic, áudio do sistema, webcam,                      │
 cliques e teclas)                    ┌──────────────┼───────────────┬────────────┐
        │                             ▼              ▼               ▼            ▼
        ▼                        Anotação        OCR / QR       Pin flutuante   Histórico
 Editor (corte, zoom automático, (+ fundo,       (Vision)                        (SQLite)
 cursor suave, fundo) ──► Export  beautify)
 MP4 / GIF
```

Pacotes SwiftPM previstos (nomes da família, não os do Capso):
- `DesignSystem` — tokens do Figma, componentes.
- `Capture` — telas, janelas, seleção, captura de rolagem, multi-monitor.
- `Recording` — gravação, áudio, webcam, telemetria de cursor/cliques/teclas.
- `Annotate` — documento de anotação, objetos, renderização, crop, beautify.
- `Studio` — projeto de gravação, zoom automático, cursor, compositor, export MP4/GIF.
- `Recognize` — OCR, QR, tradução.
- `Library` — histórico (SQLite/GRDB ou SwiftData), miniaturas, retenção.
- `AppUI` — janelas, HUD, Quick Access, ajustes.

## O que aproveitar do Capso (MIT — manter atribuição)

Clone em `reference/capso` (commit `c78c73d`, 07 dez 2026). Copiar arquivos com o cabeçalho de licença e citar em `THIRD_PARTY.md`; estudar o resto:

| Área | Arquivos no Capso | Uso |
|---|---|---|
| Captura com rolagem | `Packages/CaptureKit/Sources/CaptureKit/Scrolling/*` (deslocamento por Vision, junção, header e footer fixos) | **Copiar e adaptar**: é o maior risco técnico |
| Captura e janelas | `ScreenCaptureManager`, `WindowInfo`, `MultiWindowCompositor`, `CaptureSelectionGeometry`, `CaptureDisplayGeometry` | Estudar; reescrever com a nossa API |
| Gravação | `RecordingKit/ScreenRecorder`, `AudioActivityMonitor`, `InterruptedRecording`, `DiskSpace` | Copiar a parte de AVAssetWriter e recuperação de gravação interrompida |
| Efeitos | `EffectsKit/ClickMonitor`, `KeyPressMonitor`, `KeystrokeFormatter`, `CursorTelemetry` | Copiar (mais testes) |
| Editor | `EditorKit/AutoZoomDetector`, `ZoomInterpolator`, `SpringSimulator`, `CursorSmoother`, `FrameCompositor` | Estudar a fundo; base do Studio |
| Export | `ExportKit/GIFExporter`, `MP4Exporter`, `CompositorExporter` | Copiar e adaptar |
| Anotação | `AnnotationKit/Objects/*`, `BezierSmoothing`, `CropSnap`, `AnnotationRenderer` | Estudar; o editor e a UI são nossos |
| OCR | `OCRKit/TextRecognizer` | Pequeno; reescrever |
| Testes | 128 arquivos (~18,7 mil linhas) | Usar como lista de casos de borda |

Não aproveitar: a UI, a marca, a janela de ajustes, o assistente de nuvem e os destinos AliyunOSS/TencentCOS.

## Escopo

Referência de recursos: CleanShot X (cleanshot.com/features, lido em 08 dez 2026).

**MVP**
- Barra de menu + atalhos globais configuráveis (área, janela, tela, rolagem, timer, OCR, gravar, All-in-One).
- Seleção com mira, lupa, dimensões, proporção fixa e tamanhos fixos (tecla **R** para alternar), memória da última área.
- Captura de janela com fundo (cor, papel de parede, transparente) e sombra.
- Captura com rolagem vertical.
- **Quick Access:** miniatura flutuante com copiar, salvar, anotar, pin, OCR e arrastar para outro app; fechar automático configurável; restaurar a última fechada.
- **Anotação:** seta, retângulo, elipse, linha, texto, lápis, marca-texto, contador, pixelizar/desfocar, spotlight, crop; cores, espessura, desfazer.
- **Beautify:** fundo, padding, cantos, sombra, presets.
- **OCR** de área (Vision, no Mac) + leitura de QR.
- **Pin** flutuante com opacidade, setas para mover e modo click-through.
- **Gravação** MP4/GIF de área, janela ou tela; mic + áudio do sistema; cursor sim/não; contagem 3-2-1; pausar/parar/reiniciar; tempo na barra de menu; Não Perturbe automático.
- Histórico (30 dias por padrão) com filtro por tipo.
- Esconder ícones da área de trabalho durante captura/gravação.
- Onboarding de permissões (Gravação de Tela, Microfone, Câmera, Acessibilidade para teclas).

**v1**
- **Studio:** cortar, zoom automático que segue o cursor, cursor suavizado, fundo e sombra, formatos paisagem/quadrado/vertical, motion blur.
- Destaque de cliques e teclas pressionadas na gravação.
- Webcam (círculo, quadrado, retrato, paisagem; arrastar e redimensionar; modo apresentação).
- Captura com rolagem horizontal; combinar várias capturas numa só.
- Tradução de área (Translation da Apple).
- Arquivo de projeto editável (`.shotport`).
- URL scheme + App Intents (Atalhos, Spotlight, Raycast).
- Integração com a família: captura vai para o histórico do Clipport; Meetport pode pedir captura de slide.
- Lupa, régua e medida de pixels na anotação.

**v2**
- Compartilhamento por link (bucket próprio S3/R2 ou pasta sincronizada), com expiração.
- Transcrição da gravação (SpeechAnalyzer, reaproveitando o Meetport) e legendas no export.
- Gravação de iPhone conectado por cabo.

## Fase 0 — provas técnicas

| Prova | Critério |
|---|---|
| Captura de área com `SCScreenshotManager` em 2 monitores com escalas diferentes | pixel exato (Retina e não Retina), < 150 ms do clique à miniatura |
| Captura com rolagem (código do Capso adaptado) | Safari, Chrome, Slack, Xcode e Mail sem costuras visíveis; header fixo tratado |
| Gravação 1080p60 de 10 min com mic + áudio do sistema | sem quadros perdidos, áudio sincronizado, CPU razoável num M1 |
| Export GIF de 30 s | tamanho e qualidade comparáveis ao CleanShot |
| Zoom automático (Studio) num vídeo de teste | movimento suave, sem enjoo, render < tempo real |
| Overlay de seleção acima de tudo (tela cheia, Mission Control, menu aberto, Spaces) | aparece em < 100 ms e não rouba o foco do app capturado |
| Certificado local + permissão de Gravação de Tela | sobrevive entre builds (lição do Meetport) |

**Resultados (08 dez 2026, detalhes em `Phase0/README.md`):** rolagem ✅ no simulador com busca por linhas (12/12 páginas idênticas; o Vision do Capso, 0/12, erra calado com passos > 70 %) · GIF 30 s ✅ 4,7 MB (social) em 5,6 s · zoom automático ✅ sem balanço, 3,9× tempo real · overlay ✅ 20 ms sem roubar foco · captura de área ✅ 39 ms clique → miniatura, pixel exata · gravação ✅ 0 quadros perdidos, 18 % de CPU, áudio do sistema sincronizado (0 ms), microfone +48 ms constante · permissão sobrevive ao rebuild ✅ · ⏳ 10 min completos (parado aos 3 min sem perdas), rolagem em apps reais (falta Acessibilidade no Lab), overlay em tela cheia/Mission Control/Spaces, 2 monitores.

Código: `Package.swift` na raiz (`Capture`, `Recording`, `Studio` + testes), `Phase0/` (CLI `shot` e app Lab, `./build.sh`). Atribuição do Capso em `THIRD_PARTY.md`.

## Ondas (depois da Fase 0)

1. **Fundação** — pacotes, DesignSystem, barra de menu, atalhos globais, ajustes, onboarding de permissões. **Feita em 08 dez 2026** (Fase 0 encerrada antes por decisão do dono: ficaram pendentes os 10 min de gravação, rolagem em apps reais, overlay em tela cheia/Spaces e 2 monitores).
   - `DesignSystem` (31 cores Light/Dark, espaços, raios, fontes, motion; botões, Kbd, FormGroup/FormRow, toggle âmbar, ícone da barra desenhado do Figma 7:471) · `AppUI` (`AppController`, `StatusItemController` com menu da tela 01 e faixa Recentes, `Preferences`, `FileNameTemplate`, `Permissions`, `CaptureService`, `DesktopCurtain`, Ajustes com 8 seções, Boas-vindas em 2 passos) · atalhos com KeyboardShortcuts 2.4 · `App/` mínimo + `project.yml` + `./build.sh` (assinado, `app.shotport.mac`, LSUIElement, pt-BR).
   - Funciona na Onda 1: tela cheia (salva com o nome do modelo, copia, som, Recentes), esconder ícones da mesa, ajustes aplicando na hora, abrir ao iniciar sessão, redefinir permissões. As outras ações aparecem desabilitadas no menu com a onda em que chegam.
   - `swift run Snapshots` gera as telas em `docs/images/screens` (claro/escuro) para comparar com o Figma; 6 testes novos (nome de arquivo e ajustes).
2. **Captura** — **construída em 08 dez 2026, falta teste manual.**
   - Overlay (tela 02): um painel por monitor, seleção com 8 alças (⇧ trava proporção, ⌥ cresce do centro, Espaço segurado move, setas movem 1/10 pt), medida em pt (⌥ = px), proporção com R (Livre → 1:1 → 4:3 → 16:9 → 1280×720 → 1920×1080), lupa 11×11 px a 12× com hex (C copia), modo Janela com Espaço (realce da janela, captura com ou sem sombra), modo Tela, congelar a tela (Ajustes › Captura).
   - ⌘⇧4 captura ao soltar; ⌘⇧5 abre o HUD All-in-One (modos 1–7, proporção, Cursor · Sombra, Capturar ↩, lembra o último modo e a seleção). Timer: contagem de 5 s sem som.
   - Quick Access (tela 04): até 3 miniaturas no canto + "+N · Fechar todas"; hover com Copiar/Salvar como…, fechar (⌥ fecha todas), fixar, arrastar o arquivo para outro app, duplo clique abre; fecha sozinho pelo tempo dos Ajustes. Toast de 1,6 s.
   - Histórico (tela 10, ⌘⇧H): cópias e miniaturas em ~/Library/Application Support/Shotport/History com `index.json`; filtros, apps, busca (nome, app, modo, sem acento), seções Hoje/Ontem/data, ações no hover, ⌫ manda para o Lixo, retenção diária.
   - Decisões desta onda: o overlay ativa o app (teclas e cursor confiáveis) e devolve o foco ao app anterior; sem o flash branco de 80 ms (evita piscar); a captura sempre salva na pasta escolhida e "Salvar" no Quick Access vira "Salvar como…"; a mais nova fica no canto, as outras sobem.
   - Ficou para depois: ⌘Z para restaurar miniatura fechada, deslizar para dispensar, Quick Look com Espaço no Histórico (hoje abre no app padrão), busca por texto com OCR + GRDB/FTS5 (Onda 4), editor (Onda 3; o lápis abre no app padrão).
   - 33 testes passando (geometria da seleção, histórico, nome de arquivo); snapshots 02, 04 e 10 em `docs/images/screens`.
2. **Captura** — HUD All-in-One, área/janela/tela/timer, lupa e mira, multi-monitor, Quick Access, histórico básico.
3. **Anotação** — **construída em 08 dez 2026, falta teste manual.**
   - Módulo `Annotation` (CoreGraphics puro, testável): modelo `Markup` em pixels da imagem, `Renderer` único para o canvas e a exportação, geometria/alças. 9 testes.
   - Editor (tela 05, ~1240×780): 14 ferramentas com tecla (V A R E L T P H N X U S C B), seta clássica/aberta/curva/dupla, 7 estilos de texto, contador que se numera, pixelar, desfocar (modo seguro = cor média), spotlight, recorte (↩ aplica), cor (7 + conta-gotas), espessura, sombra; estilo lembrado por ferramenta; ⇧ = 45°/quadrado, ⌘D duplica, setas movem, ⌫ apaga, texto editado no lugar (↩ confirma, ⇧↩ quebra linha); desfazer/refazer sem limite; ⌘C copia, ⌘S salva (sobrescreve o arquivo e atualiza o histórico), compartilhar, fechar com mudanças pergunta.
   - Fundo (tela 06, tecla B): 8 predefinições + as suas, proporção Auto/16:9/1:1/4:3/9:16, margem, cantos, sombra, alinhamento 3×3, equilíbrio automático; o último fundo é lembrado.
   - Pin (tela 07): abre no lugar exato da captura, sempre no topo e em todas as Spaces; HUD após 300 ms (fechar, copiar, anotar, opacidade 20–100%, bloquear, zoom); ⌘1…⌘9 opacidade, ⌘ rolagem/pinça = zoom, setas movem, Esc fecha; bloqueado = 60% + "Click-through" e os cliques atravessam (⌥ clique ou menu › Pins desbloqueia); ⌥⌘P mostra/oculta todos.
   - Ligações: lápis/duplo clique no Quick Access e duplo clique no Histórico abrem o editor; o alfinete do Quick Access vira pin; ⌘P no editor fixa a imagem anotada.
   - Snapshots 05, 06 e 07 em `docs/images/screens`; 43 testes passando.
4. **OCR e rolagem** — **construída em 08 dez 2026, falta teste manual.**
   - OCR (⌘⇧2 ou modo Texto no HUD): Vision no Mac (pt-BR + inglês, nível preciso com queda para o rápido), junta colunas da mesma altura numa linha; QR e códigos de barras vêm primeiro. Copia e mostra "Texto copiado · N linhas" / "QR copiado"; sem texto: toast informativo e a área de transferência fica como estava (tela 13 C).
   - Quick Access: o canto da nuvem (v2) virou "Copiar texto (OCR)".
   - Rolagem (⌘⇧6 ou modo Rolagem): seleciona a área, o resto escurece com borda accent tracejada; a pessoa rola o app de baixo (o painel não pega cliques) e a imagem cresce na prévia ao lado (≈8 quadros/s, prévia ≤ 10 Hz, viewport accent, "N telas · L × A"). Dicas: "Role devagar — ou ative Auto", "Volte para baixo" (rolagem reversa ignorada), "Role mais devagar". Auto: rolagem sintética de ½ tela a cada 250 ms (pede Acessibilidade), para com 2 quadros parados ou 20 telas. ↩ conclui → Quick Access; Esc cancela. Falha de alinhamento: toast persistente com "Tentar de novo" (tela 13 B). Junção = busca por linhas da Fase 0 com Vision de reserva, cabeçalho/rodapé fixos sem repetir, limite 30 mil linhas.
   - Histórico: cada imagem nova tem o texto lido em segundo plano e a busca acha pelo texto; capturas antigas são lidas ao abrir o app (50 por vez). Decisão: o texto fica no `index.json` (sem GRDB/FTS5 por enquanto — 30 dias de capturas cabem bem); migrar se a busca ficar lenta.
   - Limitação: ↩/Esc só valem enquanto o Shotport está na frente; se clicar no app de baixo, use os botões da barra.
   - Snapshots 03 e 13 em `docs/images/screens`; 48 testes passando (4 novos de OCR/QR, 1 de busca por texto).
5. **Gravação** — **construída em 08 dez 2026, falta teste manual.**
   - ⌘⇧2 grava vídeo, ⌥⌘⇧2 grava GIF (ou modo Gravar no All-in-One): arrastar = área, clique = tela inteira daquele monitor, Espaço = janela (segue a janela). Contagem 3-2-1 desligável ("Antes de gravar · Esc cancela"; Esc vira atalho só durante a contagem).
   - Durante: fora da área escurece 18% com contorno vermelho tracejado (o Shotport inteiro fica fora do vídeo); barra com tempo, pausar/continuar, parar, reiniciar, descartar + fontes (mic e áudio do sistema com mudo; câmera, cliques/teclas desabilitados até a v1) e medidor de nível. Barra de menu vira "● 02:14" (pulsa 1 Hz, amarelo pausado); clique ou ⌘⇧2 de novo para e salva.
   - Gravador: pausa sem buraco no vídeo (`PauseClock` desloca o tempo), mudo descarta as amostras, até 4K, 30/60 fps. Ao parar: `MovieFinalizer` copia o vídeo sem recomprimir e mistura mic + áudio do sistema numa faixa AAC (.mp4); se falhar, guarda o .mov. GIF: exportador da Fase 0 (social), com "Exportando GIF · N%".
   - Entrega: pasta de capturas, histórico (vídeo/GIF com duração), Quick Access com selo "MP4 · 0:12" (duplo clique abre no app padrão; o Studio é v1).
   - Disco: para com < 500 MB livres, guarda o que gravou e avisa (tela 13 E).
   - Não Perturbe: o macOS não tem API pública para o Foco; o Shotport roda os atalhos "Shotport Não Perturbe Ligar/Desligar" se a pessoa criar no app Atalhos (explicado em Ajustes › Gravação).
   - Snapshot 08 em `docs/images/screens`; 51 testes passando (relógio de pausa, mistura de áudio em .mp4).
   - Ajustes depois do 1º teste do dono (08 dez): GIF virou a tecla **G** no modo Gravar (a dica no topo mostra "Gravando vídeo · G = GIF"; ⌥⌘⇧2 continua como atalho opcional). Teclas de mídia durante a gravação: ⏯ pausa/continua, ⏭ para e salva (⏮ não faz nada, para não apagar sem querer); com Acessibilidade um event tap engole a tecla (o Música não toca), sem ela o Shotport vira o "Tocando Agora". Prévia: ▶ e duplo clique no Quick Access e duplo clique no Histórico abrem uma janela com o vídeo tocando (GIF animado), com Copiar, Salvar como…, Abrir no QuickTime e Mostrar no Finder.

## v1 — plano (08 dez 2026)

Ordem pensada por dependência: o Studio precisa do que a gravação registra (cliques, cursor, teclas, câmera), então isso vem antes. Cada onda passa pelo Figma antes do código quando tem tela nova.

| Onda | O quê | Figma | Tamanho |
|---|---|---|---|
| **6 — Estabilizar e publicar o MVP** | `git init` + repositório no GitHub (como os irmãos), DMG assinado e notarizado, atualização automática (Sparkle). Fechar as pendências: testes da Fase 0 que ficaram (gravação de 10 min, 2 monitores, tela cheia/Spaces, rolagem em Safari/Chrome/Slack/Xcode/Mail), teclas de mídia sem Acessibilidade, ⌘Z para reabrir a última miniatura fechada, deslizar para dispensar, Espaço = Quick Look no Histórico. | já existe (01–13) | M |
| **7 — Gravação rica** | Telemetria durante a gravação (cursor 60 Hz, cliques, teclas) num `.json` ao lado do vídeo. Ao vivo: anel nos cliques (accent 0→44 pt; botão direito azul), teclas com modificador (some 1,2 s depois), webcam (círculo/arredondado/quadrado/retrato, encaixa nos cantos, clique = modo apresentação). Câmera e efeitos ficam em janelas que **entram** no vídeo (hoje o app todo é excluído). | 08 itens 5–7 | M |
| **8 — Studio** | Editor de gravação (tela 09): prévia composta (fundo + vídeo + zoom + cursor suavizado + câmera), zoom automático a partir dos cliques e da digitação (mola já provada na Fase 0), segmentos de zoom editáveis (Z adiciona), cortes (S divide, crossfade 80 ms), J/K/L e setas por quadro, formatos paisagem/quadrado/vertical, export MP4/GIF em segundo plano com progresso no Quick Access. Projeto `.shotport` (vídeo original + JSON) reabre editável; o mesmo pacote passa a valer para as imagens anotadas. | 09 | G |
| **9 — Capturas extras** | Rolagem horizontal (mesmo pipeline, eixo trocado), combinar várias capturas numa só (lado a lado/empilhado), tradução de área (Translation da Apple, no Mac), lupa, régua e medida de pixels no editor de anotação. | **novas:** 14 Tradução, 15 Combinar, 16 Régua/lupa | M |
| **10 — Automação e família** | URL scheme (`shotport://capture/area`…), App Intents (Atalhos, Spotlight, Raycast), integração com Clipport (captura vai para o histórico dele) e Meetport (pedir captura de slide). | sem tela nova (só Ajustes) | P |

**Decisões (08 dez 2026, dono aceitou as três sugestões):** publicar o MVP antes; Studio só por botão; tradução só a da Apple.

**Onda 6 — andamento (08 dez):** repositório público https://github.com/LucasrsRodrigues/shotport (GPL-3.0) e release **v0.1.0** com `Shotport-0.1.0.dmg` universal ad-hoc (`scripts/release.sh`, fundo do DMG desenhado no Figma, página 03). Sem notarização nem Sparkle: exigem a conta paga (mesma situação dos irmãos). Na v0.1.1 (mesmo dia): deslizar com dois dedos para dispensar a miniatura; toast "Miniatura fechada · Desfazer" (5 s) e "Reabrir última miniatura" no menu — no lugar do ⌘Z global, que roubaria o desfazer do app em uso; Espaço no Histórico abre o Quick Look do sistema; corrigido bug da lupa saindo no print (o filtro usava a lista de janelas antiga, sem o overlay). Falta: testes da Fase 0 (10 min, 2 monitores, Spaces, rolagem em apps reais) e teclas de mídia sem Acessibilidade.

**Onda 7 — feita em código (08 dez, falta teste do dono):** `InputMonitor` grava cursor (60 Hz), cliques e teclas com o relógio do vídeo (pausas descontadas, `TelemetryClock`) em `Application Support/Shotport/Telemetry/<arquivo>.json` (`RecordingTelemetry`, para o Studio). Janelas que entram no vídeo via `RecordingConfig.includedWindowIDs` (o resto do app continua fora): anéis nos cliques (âmbar, direito azul, 0→44 pt em 400 ms), teclas embaixo da área (só com ⌘/⌃/⌥ ou todas; some 1,2 s depois; precisa de Acessibilidade) e câmera (círculo/arredondado/quadrado/retrato, espelhada, arrasta e encaixa no canto, clique = modo apresentação 300 ms; aparece já na contagem para posicionar; botão da câmera na barra esconde/mostra). Ajustes › Gravação ganhou o grupo "Câmera e efeitos" (ainda não desenhado no Figma, tela 11). Gravação de janela não leva efeitos (o filtro de janela única não aceita outras janelas).

**Onda 8 — Studio feito em código (08 dez, falta teste do dono):** módulo Studio ganhou `StudioProject` (formato paisagem/quadrado/vertical, fundo das predefinições do editor com margem/cantos/sombra, zoom automático dos cliques e da digitação com intensidade e suavidade, seguir o cursor, segmentos manuais, divisões e cortes com mapa de tempo, salvo em `Application Support/Shotport/Studio/<vídeo>.shotport`) e `StudioRender` (compositor Core Image em `AVVideoComposition`: fundo + vídeo com zoom pela câmera de molas + anéis nos cliques; mesma composição na prévia e na exportação; MP4 por `AVAssetExportSession`, GIF pelo GIFExporter). Janela 1320×830 como a tela 09: prévia, inspetor Fundo/Cursor/Zoom/Câmera, linha do tempo com régua, clipe/cortado, faixas de zoom (arrasta, estica, duplo clique = intensidade), onda do áudio e playhead; Espaço, J/K/L, ←/→ (⇧ = 10 quadros), S, Z, ⌫, ⌘Z/⇧⌘Z, ⌘E. Exportar roda em segundo plano e entrega no Quick Access como "<nome> (Studio)". Entradas: ✨ no cartão de vídeo do Quick Access e "Editar no Studio" na prévia. Limitações: câmera e cursor já vêm gravados no vídeo (a aba Câmera só explica); arrastar no palco para criar zoom ficou de fora; zoom manual segue o cursor como os automáticos. 9 testes novos (mapa de tempo, cortes, zoom, quadro, exportação de ponta a ponta).

**Onda 9 — feita em código (08 dez, falta teste do dono):** telas 14–16 desenhadas no Figma antes. **Rolagem horizontal:** seletor ↕/↔ na barra da rolagem; a `ScrollSession(axis: .horizontal)` transpõe cada quadro (vImage), junta com o motor vertical e transpõe o resultado de volta (barras laterais fixas viram "cabeçalho"); Auto rola de lado. **Tradução de área** (⌘⇧7 ou tecla 8 no HUD; ⌘⇧T roubaria o "reabrir aba" dos navegadores): Vision lê blocos com posição, `TranslationLayout` agrupa em parágrafos e redesenha cada bloco com a cor de fundo amostrada e a fonte encolhida se precisar; a Translation da Apple roda no `.translationTask` do painel (macOS 15 não tem sessão fora do SwiftUI; idioma novo = o macOS pede download). Barra: origem detectada → destino (lembrado), Ver original (⌥), Fixar (vira pin), Copiar tradução ⌘C; Esc ou clique fora fecha. **Combinar:** no Histórico, ⌘ clique em 2+ imagens → botão "Combinar N" / menu / ⌘J; janela da tela 15 com ordem arrastável (⌘←/→), Linha/Coluna/Grade, espaço, alinhamento, margem e fundos do editor; Salvar entrega como captura "Combinado" e abre no editor. Ficou de fora: soltar miniatura sobre outra no Quick Access. **Régua/medida no editor:** ferramenta Medir (M) com caixa L × A (⇧ linha reta), ⌥ mostra distâncias até a borda ou guia, lupa 8× com hex (C copia), ⌘R réguas, guias arrastadas da régua (de volta apaga), unidade px/pt; nada entra na imagem. A lupa vem com Medir porque L já é Linha. 13 testes novos (transposição e junção horizontal, agrupamento/fonte/cor da tradução, layout do combinar, medidas).

**Onda 10 — feita em código (08 dez, falta teste do dono):** tela 11d (Ajustes › Avançado: Automação + Família Port) desenhada no Figma antes. Links `shotport://capture/area|window|fullscreen|scrolling|timer|text|translate`, `record/screen|gif|stop`, `open/history|settings`, `all-in-one`, com x-callback-url: `x-success` recebe `?file=` (ou `?text=` no OCR), `x-cancel`/`x-error?errorMessage=`; só esquemas de app (http/https/file recusados, para nenhum site receber caminhos). Ajustes: ligar/desligar links e retorno, "Copiar lista", "Abrir Atalhos". App Intents no alvo do app (Capturar área/janela/tela cheia devolvem o arquivo, Capturar texto devolve texto, Gravar, Parar, Abrir Histórico) + frases do Spotlight. Família: o Clipport já recebe o que o Shotport copia (lê a área de transferência, sem protocolo novo); o Meetport ganha o contrato `shotport://capture/area?x-success=meetport://…`, o lado dele fica para o repositório do Meetport. Checklist de testes de tudo que falta testar à mão: `docs/CHECKLIST-TESTES.md`.

Decisões pedidas ao dono antes da Onda 6 (respondidas):
1. Publicar o MVP (repositório + DMG) antes de começar a v1? **Sugestão: sim** — o resto da v1 é grande e vale ter uma versão usável instalada.
2. Studio: abrir sozinho ao parar a gravação ou só por um botão "Editar no Studio" no Quick Access/prévia? **Sugestão: botão** (gravações rápidas não precisam de edição).
3. Tradução: só a da Apple (no Mac, sem conta) ou também provedores externos? **Sugestão: só Apple.**

v2 continua igual (link compartilhável, transcrição/legendas, iPhone por cabo).

## Design

Arquivo Figma: [Shotport — Design](https://www.figma.com/design/qoQDFwFD95qKndDlzAbv4C) (criado em 08 dez 2026, aguardando aprovação).

- 10 páginas padrão (00 Cover … 09 Approval).
- Marca em 03: ícone âmbar/amarelo (#FDE047→#B45309) com ponto vermelho, para não colidir com o laranja do Wireport.
- Design system em 07: 31 cores Light/Dark, dimensões, tipografia, sombras, 71 ícones, 22 componentes.
- 13 telas em `06 — Website Design`, cada uma em Light e Dark com painel "Spec — Interações & Animações" e anotações Dev Mode:
  01 barra de menu · 02 seleção e HUD All-in-One · 03 captura com rolagem · 04 Quick Access · 05 editor de anotação · 06 fundo e beautify · 07 pin flutuante · 08 gravando · 09 Studio · 10 histórico · 11 ajustes · 12 primeiro uso · 13 estados.
- Resumo técnico (stack, pacotes, tokens→Swift, motion, janelas, permissões, bibliotecas, atribuição Capso) em 08; checklist e decisões abertas em 09.
