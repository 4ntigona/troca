# troca — plano de melhorias (a partir da v0.0.1)

Estado atual: app de barra de menu, 1 arquivo Swift. Quando K860/Lift conectam ou desconectam, ele roda um atalho do app Atalhos, e o atalho roda uma receita do Lunar. As trocas funcionam.

Melhorias pedidas:
1. Trocar a entrada do monitor por conta própria, sem Lunar e sem Atalhos.
2. "Periféricos-irmãos": se um periférico troca de canal, o outro troca junto.
3. Painel de configurações, além do menu.
4. Tradução para inglês.
5. Ícone do app.

---

## 0. Evidências levantadas neste Mac mini (M4)

| Fato | Fonte |
|---|---|
| O Lunar troca a entrada por DDC, usando a API privada `IOAVService` (`IOAVServiceCreateWithService`, `IOAVServiceWriteI2C`, `IOAVServiceReadI2C`) | `nm -u` no binário do Lunar |
| O monitor é um **LG ULTRAFINE** (6720×3780) | `system_profiler SPDisplaysDataType` |
| O Lunar guarda as entradas `208` (`0xD0`) e `144` (`0x90`) para esse monitor. Esses valores são os **códigos específicos da LG**: `0xD0` = DisplayPort 1, `0x90` = HDMI 1 (o Lunar mostra "DisplayPort 1 (LG specific)" e "HDMI 1 (LG specific)") | `defaults read fyi.lunar.Lunar` + strings do Lunar |
| K860 e Lift expõem, via Bluetooth LE, a coleção HID **`0xFF43 / 0x0202`**, que é o canal HID++ 2.0 da Logitech (relatório "long", ID `0x11`) | `ioreg` (`DeviceUsagePairs`) |
| O OpenLogi (Rust, Apache-2.0/MIT) troca o canal Easy-Switch pela feature HID++ **`0x1814` Change Host** e lista os canais pela **`0x1815` Hosts Info**. A CLI é `openlogi diag host-switch --device … --host N`. O app pede permissão de Acessibilidade e Monitoramento de Entrada | README/USAGE do repositório |
| Hoje o Mac mini troca o monitor nas duas direções, inclusive para voltar à DP quando o monitor está mostrando o HDMI. Ou seja, o DDC pela DP funciona mesmo com a entrada inativa | uso real da v0.0.1 |

Ainda **não confirmado**:
- O comando LG exato. A LG costuma usar o VCP `0xF4` em vez do `0x60` padrão, enviado no endereço I²C `0x50` em vez de `0x51`.
- Se o macOS exige permissão de Monitoramento de Entrada para escrever HID++ num teclado.
- Se o K860 tem a feature `0x1815`.

Cada um desses pontos é resolvido por um spike curto (marcados abaixo).

---

## 1. Troca de entrada nativa (sem Lunar, sem Atalhos)

**Objetivo:** o `troca` escreve o comando DDC direto no monitor. O Atalhos continua disponível como ação opcional.

**Como:**
- Novo `DDC.swift` (~120 linhas), usando as mesmas funções que o Lunar e o MonitorControl já usam no Apple Silicon:
  - Localizar o serviço: percorrer o IORegistry até `DCPAVServiceProxy` (o nó ligado à `AppleCLCD2` do monitor) e chamar `IOAVServiceCreateWithService`.
  - Escrever: `IOAVServiceWriteI2C(service, 0x37, 0x51, pacote)`. O pacote é `[0x84, 0x03, vcp, valor>>8, valor&0xFF, checksum]`. O checksum é o XOR de `0x6E ^ 0x51 ^ bytes`.
  - Ler (para descobrir a entrada atual): enviar `[0x82, 0x01, vcp, checksum]`, esperar ~50 ms e chamar `IOAVServiceReadI2C`.
  - Repetir 2–3 vezes com um pequeno intervalo, porque DDC perde comandos.
  - As funções privadas são declaradas com `@_silgen_name`. Não precisa de framework extra, mas isso impede publicar na Mac App Store (o que não é o objetivo).
- **Modo LG** (ligado por padrão quando o EDID do monitor indicar LG): VCP `0xF4`, endereço `0x50`, valores `0xD0` (DP1) e `0x90` (HDMI1). Modo padrão: VCP `0x60`, com os valores MCCS `0x0F` (DP1) e `0x11` (HDMI1).
- **Ação por regra** passa a ser um destes tipos:
  - `input(monitor, valor)` (nativa);
  - `shortcut(nome)` (como hoje).
- Monitor identificado por fabricante + produto + serial do EDID, com o nome como reserva caso o identificador mude.
- **Botão "Aprender entrada"**: o app lê o VCP atual e salva o valor como "a entrada deste Mac". Isso serve de ajuste para monitores que não seguem o padrão.

**Spike 1 (fazer primeiro, ~1 h):**
1. Um script Swift de teste que lista os serviços AV.
2. Ler `0x60` e `0xF4` do LG.
3. Escrever `0xF4 = 0x90` e confirmar que o monitor vai para o HDMI.
4. Escrever `0xD0` e confirmar que volta para a DP.

Se a escrita na `0xF4` não funcionar, testar `0x60` com o endereço `0x51`.

**Riscos:**
- A porta HDMI embutida de alguns Macs não aceita DDC. Não afeta este caso, porque quem comanda o monitor é o Mac mini, pela DP.
- No MacBook com tampa fechada não há problema: ele não precisa mandar nada para o monitor.

---

## 2. Periféricos-irmãos (Easy-Switch em grupo)

**Objetivo:** num grupo K860 + Lift, quando um deles sai do Mac (desconectou), o `troca` manda os outros do grupo para o mesmo canal. O monitor troca junto, pela regra do item 1.

**Como (HID++ 2.0 nativo em Swift, sem depender do OpenLogi):**
- Novo `HIDPP.swift` (~150 linhas). O `IOHIDManager` que já existe passa a guardar também a interface com `UsagePage 0xFF43`.
- Formato do relatório long (20 bytes): `[0x11, 0xFF, featureIndex, (função<<4)|swID, parâmetros…]`. `0xFF` é o índice usado para dispositivos Bluetooth conectados diretamente. A resposta chega pelo callback de input report (`IOHIDDeviceRegisterInputReportCallback`).
- Passos:
  1. `IRoot (0x0000).getFeature(0x1814)` → índice da feature.
  2. `ChangeHost.getHostInfo()` (função 0) → quantos canais existem e qual é o canal atual.
  3. `ChangeHost.setCurrentHost(n)` (função 1, parâmetro `n` começa em 0) → o dispositivo troca de canal e desconecta deste Mac.
  4. Opcional: `0x1815 HostsInfo` → nome de cada canal, para mostrar "Canal 2 — MacBook Pro" na interface.
- **Canal de cada Mac:**
  - O canal *deste* Mac é aprendido sozinho com `getHostInfo` enquanto o dispositivo está conectado.
  - O canal do *outro* Mac é escolhido uma vez na configuração (lista vinda do `0x1815` ou "Canal 1/2/3").
  - Com só dois Macs, o padrão é "o outro canal pareado".
- **Simetria:** o `troca` precisa rodar **nos dois Macs**. O motivo: quando você volta o teclado do MBP para o mini, o mouse ainda está conectado ao MBP. Só o MBP consegue mandá-lo trocar de canal.
  - No MBP, a regra é apenas "irmãos", sem ação de monitor.
  - O monitor fica a cargo do mini, que enxerga a desconexão e a reconexão do teclado.
- **Evitar loop:** quando o `troca` manda o mouse trocar de canal, a desconexão do mouse que vem em seguida é marcada como "provocada por nós" e não dispara regras (janela de ~5 s por dispositivo). O cooldown que já existe cobre o monitor.
- **Reserva:** se o HID++ direto esbarrar em permissão ou instabilidade, usar a CLI do OpenLogi (`openlogi diag host-switch`) como ação. O custo é depender do agente dele rodando e das permissões de Acessibilidade e Monitoramento de Entrada.

**Spike 2 (~2 h):**
1. Um script Swift de teste: abrir a interface `0xFF43` do Lift.
2. Perguntar o índice da feature `0x1814` e ler `getHostInfo`.
3. Chamar `setCurrentHost` para o canal do MBP e confirmar que o mouse aparece no MBP.
4. Repetir com o K860 e anotar se o macOS pede Monitoramento de Entrada.

Se pedir, a permissão entra no fluxo de primeira execução.

---

## 3. Painel de configurações

**Objetivo:** uma janela de verdade; o menu fica só com status e atalhos rápidos.

**Como:**
- Janela SwiftUI hospedada em `NSWindow` (`NSHostingController`), aberta por "Configurações…" (⌘,) no menu. Continua sendo app de barra de menu (`LSUIElement`).
- Abas:
  - **Dispositivos:** lista ao vivo, com estado e canal atual; marcar como vigiado; montar grupos de irmãos.
  - **Monitor:** monitor detectado; entrada deste Mac e do outro Mac; botões "Aprender" e "Testar".
  - **Regras:** ao desconectar / ao conectar → ação (entrada nativa, atalho ou nada); cooldown e tempo de estabilização como ajustes avançados, com os valores de hoje como padrão.
  - **Geral:** iniciar com o macOS, idioma, log de eventos (o mesmo do menu, com botão de copiar).
- **Configuração:** sai das chaves soltas do `UserDefaults` para um único `Config: Codable`, guardado em JSON no `UserDefaults`. Na primeira execução, migra as chaves da v0.0.1 (`devices`, `onConnect`, `onDisconnect`, `enabled`).
- **Menu:** ativo/pausado, os últimos eventos, "Trocar agora para…" (DP/HDMI), Configurações…, Sair.

---

## 4. Tradução para inglês

- Inglês como idioma base, português do Brasil como segunda língua.
- Textos com `String(localized:)` e um `Localizable.xcstrings`. O `build.sh` compila o catálogo com `xcrun xcstringstool compile` para `en.lproj` / `pt-BR.lproj` dentro do `.app` (a ferramenta existe nesta instalação do Xcode).
- O log interno continua em texto simples, sem tradução.

---

## 5. Ícone do app

- Fazer no **Icon Composer**: arquivo `.icon` com o estilo Liquid Glass do macOS 26+. Sugestão de desenho: duas telas com uma seta de troca, coerente com o símbolo da barra de menu.
- O `build.sh` gera `Assets.car` + `AppIcon.icns` com `xcrun actool`. O `Info.plist` recebe `CFBundleIconName`/`CFBundleIconFile`.
- A barra de menu continua usando um SF Symbol (template). Opcional: um símbolo próprio que indique qual entrada está ativa.

---

## 6. Estrutura e build

- O arquivo único vira `Package.swift` (executável) + `Sources/troca/` dividido em:
  - `App.swift`
  - `Engine.swift` (o debounce atual, sem mudanças)
  - `HIDWatcher.swift`
  - `DDC.swift`
  - `HIDPP.swift`
  - `Config.swift`
  - `Settings/*.swift`
- `swift build` serve para desenvolver; o `build.sh` continua montando o `.app` (Info.plist, ícone, traduções, `codesign` ad-hoc).
- Xcode project só se a assinatura com Developer ID e a notarização forem necessárias para levar o app ao MBP sem `xattr -cr`. Nesse caso, entram juntos atualizações automáticas (Sparkle) e binário universal.
- O `--selftest` continua, com mais verificações:
  - montagem e checksum do pacote DDC;
  - montagem e leitura dos relatórios HID++;
  - migração da configuração.

---

## Ordem sugerida

| Versão | Conteúdo | Por quê |
|---|---|---|
| **0.1.0** | Spike 1 → DDC nativo + reestruturação em pacote + `Config` | Maior ganho (tira Lunar e Atalhos); a reestruturação é necessária para o resto |
| **0.2.0** | Spike 2 → periféricos-irmãos (HID++), app nos dois Macs | Maior risco técnico; ganha uma versão só para ele |
| **0.3.0** | Painel de configurações | Já com tudo o que ele precisa configurar |
| **0.4.0** | Inglês + ícone | Acabamento; as strings só se estabilizam depois do painel |

## Fora do escopo por enquanto
- Comunicação entre os dois `troca` pela rede (Bonjour). Seria útil se o MBP também precisasse comandar o monitor; hoje o mini resolve sozinho.
- Brilho, volume e outros comandos DDC (o Lunar continua para isso).
- Outros fabricantes além da Logitech nos irmãos (o HID++ é só da Logitech).
