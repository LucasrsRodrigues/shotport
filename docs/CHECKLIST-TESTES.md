# Shotport — checklist de testes (v1, Ondas 5–10)

Tudo aqui foi feito em código e passa nos testes automáticos (108 testes), mas **ainda não foi usado à mão**. Marque `[x]` conforme for testando; anote o que falhar logo abaixo do item.

**Antes de começar**
- Use o build de desenvolvimento (`./build.sh` e abrir `build/Build/Products/Debug/Shotport.app`). Ele fecha a cópia de `/Applications` (mesmo bundle id).
- Permissões: Gravação de Tela (obrigatória); Microfone, Câmera e Acessibilidade só para os itens marcados com 🔐.
- ⚠️ **Barulho e piscadas:** captura faz som de obturador (desligue em Ajustes › Captura › Som) e a seleção escurece a tela; gravação com câmera acende a luz da webcam.
- Tenha à mão: uma página longa (Safari), uma página larga com rolagem lateral (planilha no Numbers ou Google Sheets), um texto em inglês, um vídeo do YouTube tocando (para áudio do sistema).

---

## 1. Básico de captura (regressão rápida)
- [ ] ⌘⇧4 área → miniatura no Quick Access, arquivo na pasta, copiado.
- [ ] Arrastar a seleção **da direita para a esquerda**: a lupa **não** aparece na imagem (bug da 0.1.1).
- [ ] ⌘⇧3 tela cheia, captura de janela, Timer 5 s.
- [ ] ⌘⇧O texto (OCR): copia o texto; área sem texto → toast "Nenhum texto encontrado".
- [ ] Quick Access: deslizar com dois dedos dispensa; toast "Desfazer" volta a miniatura; menu › "Reabrir última miniatura".
- [ ] Histórico: Espaço abre o Quick Look; ⌫ manda para o Lixo.

## 2. Gravação (Onda 5 + 7)
- [ ] ⌘⇧2 grava área; ⌘⇧2 de novo para. Prévia abre com ▶ no cartão do Quick Access.
- [ ] Modo GIF pela tecla **G** na seleção de gravação; resultado é `.gif`.
- [ ] Teclas de mídia: ⏯ pausa/retoma, ⏭ para e salva (testar **com** e **sem** Acessibilidade 🔐).
- [ ] Pausar e retomar: o vídeo final não tem o trecho pausado.
- [ ] Microfone 🔐 e áudio do sistema saem no vídeo.
- [ ] **Anéis nos cliques**: aparecem na tela e no vídeo (âmbar; botão direito azul).
- [ ] **Teclas na tela** 🔐: ⌘⇧K aparece embaixo da área e some em ~1 s; com "Todas as teclas" aparece digitação comum.
- [ ] **Câmera** 🔐: bolha aparece já na contagem; arrastar encaixa no canto; clique alterna modo apresentação; botão na barra esconde/mostra; os 4 formatos (Ajustes › Gravação › Câmera e efeitos).
- [ ] Câmera/cliques/teclas **entram** no vídeo de área e de tela; na gravação de **janela** só a janela aparece (esperado).
- [ ] Gravação longa (10 min) sem travar; 2 monitores; app em tela cheia / outro Space.

## 3. Studio (Onda 8)
- [ ] Abrir: ✨ no cartão de vídeo do Quick Access e "Editar no Studio" na prévia.
- [ ] Gravação feita **depois** da Onda 7 com vários cliques → zoom automático aparece nos cliques; mexer em Intensidade e Suavidade muda a prévia.
- [ ] Gravação antiga (sem telemetria) abre sem zoom automático; **Z** adiciona zoom manual.
- [ ] Faixa de zoom: arrastar move, bordas esticam, duplo clique muda intensidade, ⌫ apaga.
- [ ] **S** divide; duplo clique/⌫ marca "Cortado"; o play pula o trecho cortado.
- [ ] Espaço, J/K/L, ←/→ (⇧ = 10 quadros), ⌘Z/⇧⌘Z.
- [ ] Formatos Paisagem / Quadrado / Vertical e fundos.
- [ ] Exportar MP4 e GIF (⌘E): progresso, arquivo "<nome> (Studio)" na pasta e no Quick Access; vídeo bate com a prévia.
- [ ] Fechar e reabrir o mesmo vídeo no Studio: edição continua lá.

## 4. Capturas extras (Onda 9)
- [ ] **Rolagem vertical** (⌘⇧6) em Safari, Chrome, Slack, Mail, Xcode; com Auto 🔐.
- [ ] **Rolagem horizontal**: seletor ↔ na barra, rolar para a direita numa planilha; com Auto 🔐; barras fixas laterais não se repetem.
- [ ] **Tradução** (⌘⇧7 ou tecla 8 no HUD) num texto em inglês:
  - [ ] primeira vez pede para baixar o idioma; depois traduz por cima da área;
  - [ ] segurar ⌥ mostra o original; trocar o idioma no menu refaz a tradução e fica lembrado;
  - [ ] Copiar tradução (⌘C), Fixar (vira pin), Esc e clique fora fecham;
  - [ ] área já em português → toast "O texto já está em Português".
- [ ] **Combinar**: Histórico, ⌘ clique em 2–3 imagens → "Combinar" / ⌘J / menu de contexto; Linha/Coluna/Grade, espaço, alinhamento, margem, fundo transparente; arrastar chips e ⌘←/→; Salvar cria captura "Combinado" e abre no editor.
- [ ] **Editor › Medir (M)**: caixa com L × A; ⇧ linha reta; ⌥ mostra distâncias; lupa segue o cursor e **C** copia o hex; ⌘R réguas; arrastar da régua cria guia, de volta apaga; px/pt; **salvar a imagem não leva medidas nem guias**.

## 5. Automação (Onda 10)
No Terminal (cada linha é um teste):
- [ ] `open "shotport://capture/area"` abre a seleção.
- [ ] `open "shotport://capture/fullscreen"`, `.../window`, `.../text`, `.../translate`, `.../scrolling`.
- [ ] `open "shotport://record/screen"` e depois `open "shotport://record/stop"`.
- [ ] `open "shotport://open/history"`, `open "shotport://open/settings"`, `open "shotport://all-in-one"`.
- [ ] Retorno: `open "shotport://capture/fullscreen?x-success=raycast://confetti"` (com Raycast instalado) ou qualquer app com esquema próprio — o app de retorno abre. `x-success=https://…` é **ignorado** (proposital).
- [ ] Esc na seleção com `x-cancel=…` chama o x-cancel.
- [ ] Ajustes › Avançado: desligar "Comandos por link" → link só mostra o toast; "Copiar lista" copia os links; status Clipport/Meetport correto.
- [ ] App **Atalhos**: as ações "Capturar área / tela cheia / janela / texto", "Gravar a tela", "Parar gravação", "Abrir o Histórico" aparecem; um atalho "Capturar tela cheia → Mostrar resultado" mostra a imagem.
- [ ] Spotlight: digitar "Capturar área no Shotport" acha a ação.
- [ ] Clipport aberto: captura copiada aparece no histórico do Clipport.

## 6. Instalação e permissões
- [ ] DMG da próxima release instala, abre e pede Gravação de Tela uma vez.
- [ ] Ajustes › Avançado › Redefinir permissões funciona e o app pede de novo.
- [ ] Ícones da mesa escondidos durante a captura (se ligado) voltam depois, inclusive cancelando.

---

**Pendências conhecidas (não são bugs):** soltar miniatura sobre outra no Quick Access para combinar; criar zoom arrastando no palco do Studio; câmera e cursor do Studio não são editáveis depois (já vêm no vídeo); o lado do Meetport (pedir captura de slide) é trabalho no repositório dele.
