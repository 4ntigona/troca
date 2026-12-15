# Teste 2 — trocar o canal Easy-Switch por HID++ (Swift, sem OpenLogi)

Objetivo: confirmar que o `troca` consegue mandar um periférico Logitech para outro canal Easy-Switch. Essa é a base dos periféricos-irmãos (item 2 do [plano](02-plano-melhorias.md)).

## Ferramenta
Script Swift de teste (fora do repositório):
- `IOHIDManager` com matching `DeviceUsagePage 0xFF43`, `DeviceUsage 0x0202`, `VendorID 1133`. Essa é a interface HID++ da Logitech, que o K860 e o Lift expõem pelo Bluetooth LE.
- `IOHIDDeviceOpen` e `IOHIDDeviceRegisterInputReportCallback` para as respostas.
- Pedido HID++ 2.0 "long": 20 bytes `[0x11, 0xFF, featureIndex, (função<<4)|0x0A, parâmetros…]`, enviado com `IOHIDDeviceSetReport(…, kIOHIDReportTypeOutput, 0x11, …)`. `0xFF` é o índice usado para dispositivos Bluetooth conectados diretamente; `0x0A` é o ID de software.
- Sequência:
  1. `IRoot(0x0000).getFeature(id)` → índice da feature.
  2. `ChangeHost(0x1814).getHostInfo` (função 0) → número de canais e canal atual.
  3. `HostsInfo(0x1815).getHostInfo(h)` (função 1) e `getHostFriendlyName(h, offset)` (função 3) → nome de cada canal.
  4. `ChangeHost.setCurrentHost(n)` (função 1, `n` começa em 0) → troca de canal; não há resposta, porque o dispositivo sai do Mac.

## Resultados (Mac mini M4)

| | LIFT | ERGO K860 |
|---|---|---|
| `IOHIDDeviceOpen` | sucesso | sucesso |
| Protocolo | HID++ 4.5 | HID++ 4.5 |
| Índice da `0x1814` | 10 | 8 |
| Canais / atual | 3 / canal 1 | 3 / canal 1 |
| Canal 1 | "Mac mini de Pedro" (BLE) | "Mac mini de Pedro" (BLE) |
| Canal 2 | "MacBook Pro de Pedro" (BLE) | "MacBook Pro de Pedro" (BLE) |
| Canal 3 | "Logitech Bolt receiver" | "DESKTOP-PQSN65F" (USB) |

- O macOS não pediu permissão (Monitoramento de Entrada) para abrir a interface HID++ nem para escrever nela.
  - Ressalva: o teste rodou a partir do terminal. O app `troca` instalado precisa confirmar isso por conta própria.
- `setCurrentHost(1)` no LIFT: o mouse **sumiu do Mac mini** em menos de 4 s (0 entradas "LIFT" no `ioreg`).
- O LIFT **apareceu e funcionou no MacBook Pro** (confirmado pelo usuário). Para voltar, o usuário apertou o botão Easy-Switch do mouse.

## Conclusões
- Dá para implementar os irmãos direto em Swift, sem depender do OpenLogi.
- Os nomes dos canais vêm do próprio dispositivo (`0x1815`). A configuração pode mostrar "MacBook Pro de Pedro" em vez de "canal 2", e encontrar sozinha o canal do outro Mac.
- O índice das features muda de um dispositivo para outro (10 no Lift, 8 no K860). Por isso o app sempre pergunta o índice com `getFeature`, em vez de usar um valor fixo.
- O `troca` precisa rodar nos dois Macs. Exemplo: quando o teclado volta do MBP para o mini, o mouse ainda está no MBP, e só o MBP consegue mandá-lo trocar de canal.
