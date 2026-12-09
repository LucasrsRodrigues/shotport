<p align="center">
  <img src="docs/images/banner.png" alt="Shotport, captura e gravação de tela para macOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/LucasrsRodrigues/shotport/releases/latest"><b>Baixar o .dmg</b></a> ·
  macOS 15 ou mais novo · Apple silicon e Intel · GPL-3.0
</p>

O **Shotport** é um app de captura e gravação de tela para macOS escrito em Swift, SwiftUI e ScreenCaptureKit. Mora na barra de menus, responde a atalhos globais e deixa cada captura num cartão flutuante para copiar, salvar, anotar ou fixar na tela. Funciona offline, sem conta e sem assinatura.

<p align="center">
  <img src="docs/images/screens/05-editor-claro.png" alt="Editor de anotação com setas, texto e fundo" width="80%">
</p>

## O que ele faz

- **Capturas:** área (⌘⇧4), tela cheia (⌘⇧3), janela (Espaço na seleção) e tudo-em-um (⌘⇧5). A lupa e as medidas aparecem enquanto você arrasta.
- **Quick Access:** cada captura vira um cartão no canto da tela. Dá para copiar, salvar, arrastar para outro app, abrir no editor, extrair o texto ou fixar.
- **Editor de anotação:** setas, retângulos, texto, destaque, desfoque/pixelização, números e recorte. Também tem fundo com degradê, margem e sombra para posts e documentação. A imagem continua editável depois de salva.
- **Fixar na tela (pin):** a captura fica flutuando por cima das janelas, com opacidade ajustável e modo que deixa o clique passar.
- **Texto da tela (OCR, ⌘⇧O):** selecione uma área e o texto vai para a área de transferência. QR codes e códigos de barras também são lidos.
- **Captura com rolagem (⌘⇧6):** costura páginas longas numa imagem só, rolando sozinho ou com você rolando.
- **Gravação de tela (⌘⇧2):** grava em MP4 com microfone e som do sistema, pausa sem buraco no vídeo, contagem regressiva e Não Perturbe opcional. Aperte **G** na seleção para gravar em GIF. Durante a gravação, as teclas de mídia funcionam: ⏯ pausa e ⏭ para e salva.
- **Histórico (⌘⇧H):** todas as capturas e gravações, com busca inclusive pelo texto dentro das imagens.

<p align="center">
  <img src="docs/images/screens/04-quick-access-claro.png" alt="Cartão do Quick Access" width="48%">
  <img src="docs/images/screens/10-historico-claro.png" alt="Histórico com busca" width="48%">
</p>

## Instalação

1. Baixe o `Shotport-<versão>.dmg` na página de [Releases](https://github.com/LucasrsRodrigues/shotport/releases/latest).
2. Abra o `.dmg` e arraste o **Shotport** para **Aplicativos**.
3. Na primeira vez, o macOS bloqueia a abertura (veja abaixo).
4. Libere **Gravação de Tela** quando o Shotport pedir. **Acessibilidade** é opcional: serve para a rolagem automática e para as teclas de mídia não acionarem o Música durante uma gravação.

### Por que o macOS avisa na primeira vez

O Shotport ainda não é assinado com um certificado Developer ID nem notarizado pela Apple (isso exige a conta paga do Apple Developer Program). O app é assinado localmente (“ad-hoc”), então o Gatekeeper mostra que não consegue verificá-lo. Para liberar:

1. Abra o Shotport uma vez e feche o aviso.
2. Vá em **Ajustes do Sistema → Privacidade e Segurança**, role até o aviso sobre o Shotport e clique em **Abrir Mesmo Assim**.

Ou, pelo Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Shotport.app
```

Confira o arquivo baixado com o `.sha256` publicado junto:

```bash
shasum -a 256 -c Shotport-0.1.0.dmg.sha256
```

Com a assinatura ad-hoc, o macOS pode pedir de novo a permissão de Gravação de Tela depois de cada atualização.

## Compilar

Precisa do Xcode 26 e do [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
swift test                 # testes dos módulos
scripts/release.sh         # dist/Shotport-<versão>.dmg (universal, ad-hoc)
swift run Snapshots docs/images/screens   # telas claras/escuras para comparar com o Figma
```

O `build.sh` é o build de desenvolvimento: assina com um certificado local para a permissão de Gravação de Tela não se perder a cada build.

## Código

| Módulo | O que faz |
|---|---|
| `Capture` | ScreenCaptureKit, OCR (Vision), costura da rolagem |
| `Recording` | gravação em AVAssetWriter, pausa, mistura do áudio |
| `Studio` | GIF, mola e zoom (base do futuro Studio) |
| `Annotation` | modelo e renderização das anotações |
| `DesignSystem` | cores, tipografia e componentes |
| `AppUI` | barra de menus, overlay, Quick Access, editor, histórico, ajustes |

O plano completo, com as decisões e as próximas ondas (Studio, webcam, tradução, automação), está em [PLANO.md](PLANO.md).

## Licença

GPL-3.0. Partes da rolagem e do GIF derivam do [Capso](https://github.com/lzhgus/Capso) (MIT), com a atribuição em [THIRD_PARTY.md](THIRD_PARTY.md).
