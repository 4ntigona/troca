# troca

[English](README.md)

<img src="docs/img/v0.4.0-icon-light.png" width="128" alt="ícone do troca">

Um pequeno app de barra de menu para macOS que troca a entrada do monitor quando o teclado ou o mouse vai para outro computador.

Dois Macs, um monitor e periféricos Logitech com Easy-Switch: aperte o botão Easy-Switch do teclado e o monitor acompanha, e o mouse também. Sem Lunar, sem Atalhos, sem Logi Options+.

## O que faz
- **Observa teclados e mouses** (USB, Bluetooth e Bluetooth LE) pelo `IOHIDManager`, com debounce, silêncio na abertura e no sono, e cooldown: uma troca dispara uma ação.
- **Troca a entrada do monitor por DDC/CI** no Apple Silicon, escrevendo direto no monitor (DisplayPort 1/2, HDMI 1/2). Tem um modo LG (VCP `0xF4`) para monitores LG que ignoram o comando padrão de entrada.
- **Periféricos-irmãos:** quando um Logitech troca de canal Easy-Switch, o troca manda os outros para o mesmo canal por HID++ 2.0. Os nomes dos canais vêm dos próprios dispositivos, então o destino é encontrado sozinho.
- **Modo companheiro:** instalado do zero no segundo Mac, o troca não precisa de configuração: trata todo Logitech com Easy-Switch como irmão e o traz de volta junto com o teclado.
- Também pode rodar um atalho do app **Atalhos** no lugar da troca nativa.
- Menu e configurações nativos em SwiftUI (Liquid Glass no macOS 26), em inglês e português do Brasil, com seletor de idioma no app.

## Exemplo de uso
- Mac mini na DisplayPort, MacBook Pro no HDMI, um monitor.
- Teclado e mouse Logitech pareados com os dois Macs nos canais Easy-Switch 1 e 2.
- No Mac mini: teclado **desconecta** → monitor para **HDMI 1**; teclado **conecta** → **DisplayPort 1**; teclado e mouse são irmãos.
- No MacBook Pro: instalação nova (modo companheiro), sem ação de monitor.

Aperte o Easy-Switch do teclado para o MacBook: o mini vê o teclado sair, manda o mouse para o MacBook e põe o monitor no HDMI. Aperte de novo para voltar: o MacBook devolve o mouse e o mini volta o monitor para a DisplayPort.

## Requisitos
- macOS 14 ou posterior, Apple Silicon.
- Um monitor que aceite DDC/CI pela conexão do Mac que faz a ação de monitor. A porta HDMI embutida de alguns Macs não passa DDC.
- Para os irmãos: periféricos Logitech com HID++ 2.0 conectados **direto por Bluetooth** (não pelo receptor Bolt/Unifying), e o troca rodando em todos os Macs envolvidos.
- Para compilar: ferramentas de linha de comando do Xcode 26 (`swift`, `actool`, `xcstringstool`).

## Compilar e instalar
```sh
./build.sh                      # gera build/troca.app e roda o autoteste
cp -R build/troca.app /Applications/
open /Applications/troca.app
```
O `build.sh` assina com o seu certificado "Apple Development", se houver, e ad-hoc caso contrário. Com assinatura ad-hoc, o macOS esquece a permissão de Monitoramento de Entrada a cada build.

O app não é notarizado. Para levar um build a outro Mac, compacte com `ditto -c -k --keepParent build/troca.app troca.zip`, descompacte lá em `/Applications` e rode `xattr -cr /Applications/troca.app`.

## Permissões
- **Monitoramento de Entrada** é necessário para conversar por HID++ com os Logitech (irmãos e nomes dos canais). O troca pede na primeira abertura; conceda em Ajustes do Sistema → Privacidade e Segurança → Monitoramento de Entrada e reabra o app.
- Detectar conexões e trocar o monitor funcionam sem ela.

## Configurações
- **Dispositivos:** todos os teclados e mouses, com seus canais Easy-Switch. *Troca o monitor* faz o dispositivo disparar a ação de monitor; *Irmão* o coloca no grupo que troca junto.
- **Monitor:** a ação ao desconectar e ao conectar (uma entrada do monitor, um atalho ou nada), códigos LG e botões para testar cada entrada.
- **Geral:** ativo, iniciar com o macOS, idioma, estado da permissão.
- **Eventos:** o log de eventos, gravado também em `~/Library/Logs/troca.log`.

## Limitações
- Um monitor externo só (o primeiro encontrado).
- Os códigos de DisplayPort 2 e HDMI 2 no modo LG não foram testados.
- Muitos monitores (o LG inclusive) não informam a entrada ativa, então o troca não tem como confirmar que a troca aconteceu.
- Usa a API privada `IOAVService`, então não pode ir para a Mac App Store.
- O destino dos irmãos é um por Mac, o que serve para dois computadores. Com três ou mais, escolha o destino à mão.

## Como foi feito
A pasta [`docs`](docs) registra cada etapa, da análise do app que serviu de inspiração a cada versão e teste no hardware:

0. [Análise do gatilho de dispositivos do Shortery](docs/00-analise-shortery.md)
1. [v0.0.1 — prova de conceito](docs/01-v0.0.1.md)
2. [Plano de melhorias](docs/02-plano-melhorias.md)
3. [Teste 1 — DDC sem Lunar](docs/03-teste-1-ddc.md)
4. [v0.1.0 — troca de entrada nativa](docs/04-v0.1.0.md)
5. [Teste 2 — Easy-Switch por HID++](docs/05-teste-2-hidpp.md)
6. [v0.2.0 — periféricos-irmãos](docs/06-v0.2.0.md)
7. [v0.2.1 — modo companheiro](docs/07-v0.2.1.md)
8. [v0.3.0 — painel de configurações](docs/08-v0.3.0.md)
9. [v0.4.0 — inglês e ícone](docs/09-v0.4.0.md)
10. [v0.4.1 — seletor de idioma](docs/10-v0.4.1.md)
11. [Publicação](docs/11-publicacao.md)
12. [v0.4.2 — o mouse que ficava para trás](docs/12-v0.4.2.md)
13. [v0.4.3 — canal sem nome e a regra de inatividade desfeita](docs/13-v0.4.3.md)

A versão em inglês está em [`docs/en`](docs/en).

## Créditos
- O [Shortery](https://www.numberfive.co/shortery) inspirou o gatilho de dispositivos.
- O [Lunar](https://lunar.fyi) e o [MonitorControl](https://github.com/MonitorControl/MonitorControl) mostraram o caminho do DDC no Apple Silicon.
- O [OpenLogi](https://github.com/aprilnea/openlogi) foi a referência para o HID++ Change Host e Hosts Info.

O troca não contém código desses projetos.

## Licença
[MIT](LICENSE).
