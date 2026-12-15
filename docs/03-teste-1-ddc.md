# Teste 1 — troca de entrada por DDC sem Lunar

Objetivo: confirmar que o `troca` consegue trocar a entrada do LG ULTRAFINE sozinho, pela mesma API que o Lunar usa. Plano em [02-plano-melhorias.md](02-plano-melhorias.md), item 1.

## Ponto de partida
- O Lunar importa as funções privadas `IOAVServiceCreateWithService`, `IOAVServiceWriteI2C` e `IOAVServiceReadI2C` (verificado com `nm -u`).
- As preferências do Lunar guardam as entradas `208` (`0xD0`) e `144` (`0x90`) para o monitor. Nas strings do Lunar, esses valores aparecem como "DisplayPort 1 (LG specific)" e "HDMI 1 (LG specific)".

## Ferramenta
Script Swift de teste (fora do repositório). Ele:
- localiza o nó `DCPAVServiceProxy` com `Location = External` e chama `IOAVServiceCreateWithService`;
- escreve com `IOAVServiceWriteI2C(serviço, 0x37, endereço, pacote)`. O pacote é `[0x80|len, 0x03, vcp, valor_hi, valor_lo, checksum]`, e o checksum é o XOR de `0x6E`, do endereço e de todos os bytes;
- lê enviando `[0x82, 0x01, vcp, checksum]`, esperando 40 ms e chamando `IOAVServiceReadI2C(serviço, 0x37, 0x51, 12 bytes)`.

## Resultados (Mac mini M4 → LG ULTRAFINE pela DisplayPort)

| Teste | Resultado |
|---|---|
| Ler VCP `0x10` (brilho) | `0x64` (100), max `0x64`: leitura DDC funciona |
| Ler VCP `0x60` (entrada, padrão MCCS) | sem resposta |
| Ler VCP `0xF4` (entrada, LG) | sem resposta |
| Escrever `0xF4 = 0x90`, endereço `0x50` | sucesso; **monitor foi para o HDMI** (confirmado visualmente) |
| Ler brilho com o monitor no HDMI | respondeu: o DDC pela DP continua ativo com a entrada inativa |
| Escrever `0xF4 = 0xD0`, endereço `0x50` | sucesso; **monitor voltou para a DP** (confirmado visualmente) |
| macOS durante a troca | o LG continua "Online" o tempo todo: o macOS não percebe a troca de entrada |

## Conclusões
- A troca nativa funciona. No LG o comando é VCP `0xF4` no endereço `0x50`; os códigos são `0xD0` (DP1) e `0x90` (HDMI1).
- O LG não informa a entrada atual, então o "aprender entrada" previsto no plano não funciona nele. Os valores ficam configuráveis.
- Como o macOS não percebe a troca, o app não tem como confirmar que ela aconteceu: confia no retorno da escrita.
